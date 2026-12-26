# GitOps

Everything that runs in the cluster, delivered by ArgoCD using the app-of-apps pattern. Git is the source of truth: after the one-time bootstrap, nothing in the cluster is changed by hand.

## Bootstrap (automatic)

1. `terraform apply` of `terraform/environments/prod/aws/k8s` brings up the cluster.
2. The control plane's `argocd-bootstrap` service clones this repo and runs `helm install argo-cd` with [`values/argocd/values.yaml`](values/argocd/values.yaml). It then applies [`bootstrap/root-app.yaml`](bootstrap/root-app.yaml). Its log: `journalctl -u argocd-bootstrap` on the control plane.
3. `root` syncs everything under `apps/`, including ArgoCD itself, which manages itself from that point on.

To bootstrap by hand on an existing cluster with ArgoCD installed: `kubectl apply -f gitops/bootstrap/root-app.yaml`.

## Layout

```
bootstrap/root-app.yaml            # the only manifest applied outside GitOps
apps/                              # watched recursively by `root`
  projects/                        # AppProjects (wave -10)
  platform/                        # cluster add-ons
  observability/                   # metrics / logs / traces (waves 5–10)
values/<component>/values.yaml     # Helm values, referenced as $values/gitops/values/...
manifests/<area>/                  # plain manifests (ClusterSecretStores, ExternalSecrets)
```

Each Helm-based Application uses the **multi-source** pattern. One source is the pinned upstream chart, and the other (`ref: values`) is this repo, which supplies the values file. Chart pins and overrides are versioned together, without vendoring charts.

## Sync order

ArgoCD normally reports no health for `Application` resources, so app-of-apps waves wouldn't wait for one another. A Lua health check in `values/argocd/values.yaml` restores it, so each wave below is **Healthy** before the next one starts.

| Wave | Application | Project | Why here |
|---:|---|---|---|
| -10 | AppProjects | n/a | everything else references them |
| -5 | `argocd` | platform | self-management |
| -3 | `kubelet-csr-approver` | platform | kubelets use CA-signed serving certs; `logs`, `exec` and metrics need them |
| -2 | `aws-ebs-csi-driver` (+ default `gp3` StorageClass, encrypted) | platform | PVCs below need storage |
| -1 | `external-secrets` | platform | operator + CRDs |
| 0 | `metrics-server` | platform | `kubectl top`, HPAs (kubelet TLS verified) |
| 0 | `external-secrets-stores` | platform | `aws-parameter-store` and `aws-secrets-manager` ClusterSecretStores |
| 5 | `observability-secrets` | observability | ExternalSecrets (Grafana admin) exist before the charts start |
| 10 | kube-prometheus-stack, loki, tempo, promtail, otel-collector | observability | needs storage + secrets |

## AppProjects

Projects limit each Application to approved **source repos** and **destination namespaces**. The `default` project is used only by `root`.

| Project | Sources | Namespaces |
|---|---|---|
| `platform` | this repo, argo-helm, kubelet-csr-approver, metrics-server, aws-ebs-csi-driver, external-secrets | `argocd`, `kube-system`, `external-secrets` |
| `observability` | this repo, prometheus-community, grafana, open-telemetry | `observability`, `kube-system` |

A new chart repo or namespace has to be added to its project first. CI fails otherwise.

## Checks

[`gitops-ci`](../.github/workflows/gitops-ci.yml) runs on every PR that touches `gitops/`:

1. **yamllint**
2. **Policy checks** ([`scripts/gitops_render.py`](../scripts/gitops_render.py)): projects allow each Application's repos and namespace, referenced files exist, the ArgoCD chart version matches Terraform, and each ExternalSecret uses a store that admits its namespace.
3. **Render:** `helm template` of every pinned chart with its real values.
4. **kubeconform** (strict) against the Kubernetes and CRD schemas. Resources without a published schema are skipped.

To run them locally, see [CLAUDE.md](../CLAUDE.md#verify).

## Adding a component

1. Add `apps/<area>/<name>.yaml`, following an existing Application. Pin `targetRevision`, set `project` and a sync wave.
2. Add `values/<name>/values.yaml`.
3. If its chart repo or namespace is new, add it to the AppProject.
4. Open a PR. CI renders it, and after merge `root` picks it up.

## ArgoCD access

Open the API tunnel and the UI as described in the [root README](../README.md#access), then log in as `admin` with:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
```

## Secrets

External Secrets Operator (ESO) copies values from AWS into Kubernetes Secrets, so none are stored in Git.

| `ClusterSecretStore` | Backend | Readable prefix |
|---|---|---|
| `aws-parameter-store` | SSM Parameter Store | `/k8s/<cluster>/external-secrets/` |
| `aws-secrets-manager` | Secrets Manager | `<cluster>/external-secrets/` |

ESO authenticates with the worker instance profile, which has read-only access to these prefixes. Any pod on a worker can use the same profile, so the IAM prefixes are the real boundary until pod-level credentials exist. Each store's `conditions` also limit which namespaces may use it; today that is only `observability`.

**Add a secret**

1. Store the value in AWS under one of the prefixes.
2. Add an `ExternalSecret` in `manifests/<area>/`.
3. Add its namespace to the store's `conditions`.

**Grafana admin password**

Terraform generates it and writes it to SSM without storing it in state. If the parameter is missing, `observability-secrets` stays Degraded and wave 10 does not start.

```bash
# Read
kubectl -n observability get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d

# Rotate: bump value_wo_version in prod/aws/k8s and apply, then sync now instead of within 1h
kubectl -n observability annotate externalsecret grafana-admin force-sync=$(date +%s) --overwrite
```

Grafana applies the admin password only when its database is first created. After rotating, also run `grafana cli admin reset-admin-password` in the Grafana pod.

## Known gaps

- **Promtail is deprecated** in favour of Grafana Alloy, and the otel-collector `loki` exporter is deprecated. Both are replaced in roadmap step 6.
- **Chart versions** are pinned by hand. Dependabot can't see ArgoCD Applications; Renovate's `argocd` manager can.
