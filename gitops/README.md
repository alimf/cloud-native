# gitops

ArgoCD app-of-apps for the cluster. Git is the source of truth: after the one-time bootstrap, nothing in the cluster is changed by hand.

## Bootstrap (automatic)

1. `terraform apply` of `k8s-infra/terraform/environments/prod/aws/k8s` brings up the cluster.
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
| -10 | AppProjects | — | everything else references them |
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

## CI (`.github/workflows/gitops-ci.yml`)

Every PR touching `gitops/` runs:

1. **yamllint**
2. **Policy checks** (`scripts/gitops_render.py`): each Application's project exists, its repos and namespace are allowed, and every `$values/...` file exists. This catches what ArgoCD would otherwise reject only at sync time.
3. **Render**: `helm template` of every pinned chart with its real values. Invalid values fail here, not in the cluster.
4. **kubeconform** (strict) against Kubernetes 1.37.4 schemas plus the CRD catalog.

Run it locally:

```bash
python3 scripts/gitops_render.py /tmp/rendered && \
kubeconform -strict -summary -ignore-missing-schemas -kubernetes-version 1.37.4 \
  -schema-location default \
  -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
  gitops/apps gitops/bootstrap gitops/manifests /tmp/rendered
```

## Adding a component

1. Add `apps/<area>/<name>.yaml`, following an existing Application. Pin `targetRevision`, set `project` and a sync wave.
2. Add `values/<name>/values.yaml`.
3. If its chart repo or namespace is new, add it to the AppProject.
4. Open a PR. CI renders it, and after merge `root` picks it up.

## Access

The cluster is internal-only. To reach the ArgoCD UI:

```bash
scripts/kubeconfig.sh prod-k8s us-east-1 tunnel   # separate shell
kubectl -n argocd port-forward svc/argocd-server 8443:443
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
```

An ingress with internal TLS is added with cert-manager in the platform add-ons step.

## Secrets (External Secrets Operator)

- No secret values are stored in Git. ESO syncs them from AWS into Kubernetes Secrets.
- Backends: `ClusterSecretStore` `aws-parameter-store` (SSM) and `aws-secrets-manager`.
- Credentials: the worker instance profile. Terraform (`enable_external_secrets`) scopes it **read-only** to:
  - SSM: `/k8s/<cluster>/external-secrets/*`
  - Secrets Manager: `<cluster>/external-secrets/*`
  - nothing else under `/k8s/<cluster>/*` (join command, encryption key)
- Store `conditions` list which namespaces may use each store. Today that is only `observability`.
- Grafana admin:
  - Terraform generates the password ephemerally and writes it with SSM `value_wo`, so it is never in Terraform state
  - SSM key: `/k8s/prod-k8s/external-secrets/observability/grafana-admin-password`
  - `ExternalSecret` `grafana-admin` creates the Secret that `grafana.admin.existingSecret` points to
- Read the Grafana password: `kubectl -n observability get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d`
- Rotate:
  - `aws ssm put-parameter --overwrite --type SecureString --name <key> --value <new>`, or bump `value_wo_version` in `prod/aws/k8s`
  - ESO refreshes within 1h; force it with `kubectl -n observability annotate externalsecret grafana-admin force-sync=$(date +%s) --overwrite`
  - restart Grafana afterwards
- Add a secret:
  1. Store it under the prefix.
  2. Add an `ExternalSecret` in `manifests/<area>/`.
  3. Add its namespace to the store's `conditions`.
- CI checks that every ExternalSecret references an existing ClusterSecretStore that admits its namespace.
- If the SSM parameter is missing, `observability-secrets` stays Degraded and wave 10 waits.
- Caveat: any pod on a worker can use the instance profile, so scoping relies on the IAM prefixes. Pod-level credentials are a listed next step.

## Known gaps

- **Promtail is deprecated** in favour of Grafana Alloy, and the otel-collector `loki` exporter is deprecated. Both are replaced in the observability step.
- **Chart versions** are pinned by hand. Dependabot can't see ArgoCD Applications; Renovate's `argocd` manager can.
