# CLAUDE.md

Working rules for this repository, for coding agents and human contributors. Architecture, deployment, access and roadmap are in [`README.md`](README.md); GitOps details are in [`gitops/README.md`](gitops/README.md).

## Project constraints

- Self-managed Kubernetes (kubeadm) on AWS EC2. Terraform owns AWS; ArgoCD owns everything in the cluster.
- `environments/prod/aws/*` is the only real environment and is prod-grade. `dev/` is scratch.
- Internal-only: no public endpoints and no domain. Access is through SSM only (`scripts/kubeconfig.sh`).
- Single control plane by decision. Do not add HA work unless asked (`control_plane_count` validation enforces 1).
- The repo (`alimf/cloud-native`) is public, and ArgoCD pulls it without credentials. Treat everything committed as published.

## Where to change things

Terraform paths are relative to `k8s-infra/terraform/`.

| To change | Edit |
|---|---|
| AWS resources | `modules/<capability>/aws/`; a new cloud gets a parallel directory |
| Prod settings | `environments/prod/aws/{bootstrap,network,k8s}`, applied in that order |
| Node bootstrap (cloud-init) | `modules/kubernetes/aws/templates/*.sh.tftpl` |
| Module tests | `modules/*/aws/tests/` (`terraform test` with mock providers, plus the template renderer) |
| Cluster add-on | `gitops/apps/<area>/<name>.yaml` and `gitops/values/<name>/values.yaml` |
| Plain manifests | `gitops/manifests/<area>/` |
| Allowed chart repos and namespaces | `gitops/apps/projects/` |

## Workflow

- Commit or push only when asked. Never commit secrets, kubeconfigs or `*.tfstate`.
- One PR per roadmap step, based on `main` once the previous step is merged. The user merges quickly, so check `gh pr list` first.
- Run the checks below before every commit.

## Verify

Run from the repository root. If a tool is missing, download a pinned binary into a scratch directory; do not install it locally.

**Terraform and scripts**

```bash
terraform fmt -check -recursive k8s-infra/terraform
terraform -chdir=<stack> init -backend=false && terraform -chdir=<stack> validate   # every stack under environments/
terraform -chdir=k8s-infra/terraform/modules/<m>/aws init -backend=false
terraform -chdir=k8s-infra/terraform/modules/<m>/aws test                           # modules with tests/
tflint --chdir=k8s-infra/terraform --init --config=$PWD/k8s-infra/terraform/.tflint.hcl
tflint --chdir=k8s-infra/terraform --recursive --config=$PWD/k8s-infra/terraform/.tflint.hcl
python3 k8s-infra/terraform/modules/kubernetes/aws/tests/render_templates.py /tmp/r && shellcheck -S warning /tmp/r/*.sh scripts/*.sh
trivy config --severity HIGH,CRITICAL --ignorefile .trivyignore --exit-code 1 k8s-infra/terraform
```

**GitOps and workflows**

```bash
yamllint -s gitops .github .yamllint.yaml
actionlint .github/workflows/*.yml
python3 scripts/gitops_render.py /tmp/rendered
kubeconform -strict -summary -ignore-missing-schemas -kubernetes-version 1.37.4 \
  -schema-location default \
  -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
  gitops/apps gitops/bootstrap gitops/manifests /tmp/rendered
```

## Conventions

- **Pin everything:** Terraform providers, Helm charts (`targetRevision`), tool versions, and GitHub Actions by commit SHA with a `# vX.Y.Z` comment.
- **Look up versions, don't guess:** use git tags or the chart's `index.yaml`. Run `helm show values` before writing chart values.
- **Verify downloads by checksum** (Helm, kubeconform), in CI and in node bootstrap.
- **Feature flags** default to the cheap, dev-safe value; prod stacks opt in explicitly.
- **Security guarantees need a test:** add a `terraform test` assertion for each one (IMDSv2, internal NLBs, IAM scoping, no `0.0.0.0/0` NodePorts).
- **Security exceptions need a reason:** a `.trivyignore` entry or an inline `#trivy:ignore:<ID>` comment.

## Terraform pitfalls

- In `*.tftpl`, write shell variables as `$${VAR}`; `${var}` is a Terraform template variable.
- A new template variable must be passed in `nodes.tf` and added to `SAMPLE` in `tests/render_templates.py`.
- The control plane ignores changes to `ami`, `user_data` and `user_data_base64`, so template edits only reach new instances (`terraform apply -replace=…`). Replacing it means restoring etcd: see [the runbook](k8s-infra/docs/runbooks/etcd-restore.md).
- Worker launch-template changes trigger a rolling ASG refresh. Nodes are replaced, not drained.
- Adding security groups to an existing NLB forces replacement, which changes the API endpoint DNS name.
- Backends take the bucket at init: `-backend-config="bucket=$TF_STATE_BUCKET"`. `prod/aws/k8s` also needs `TF_VAR_state_bucket`.

## Node bootstrap pitfalls

- Use `set -Eeuo pipefail` everywhere. Never write `cmd | grep -q` (SIGPIPE race); use `grep -q … <<<"$(cmd)"`.
- Kubelet extra args go in `/etc/default/kubelet`; that EnvironmentFile overrides `Environment=` in systemd drop-ins.
- Only IMDSv2 works: fetch a token before any metadata call.
- Guard cleanup variables: `rm -rf -- "$${work:?}"`.
- Destructive automation acts only on explicit signals. For example, the node janitor deletes only on `InvalidInstanceID.NotFound`.
- kubeadm config is `v1beta4`: `extraArgs` is a list of `{name, value}` with string values.

## GitOps pitfalls

- Every Application needs `namespace: argocd`, a `project` (`default` is only for `root`), a sync-wave annotation and `CreateNamespace=true`.
- Add a new chart repo or namespace to its AppProject first, or CI fails.
- The `argo-cd` chart version must match `argocd_chart_version` in `modules/kubernetes/aws/variables.tf` (enforced by CI).
- Sync waves only wait because of the Application health check in `gitops/values/argocd/values.yaml`. Keep it.
- Apps that need storage go in a wave after `aws-ebs-csi-driver` (-2).
- Do not add ServiceMonitors or PrometheusRules to apps that sync before the kube-prometheus-stack CRDs exist (wave 10).
- Charts with large CRDs need `ServerSideApply=true`.

## Secrets

- Never put secret values in Git. Store them in SSM at `/k8s/<cluster>/external-secrets/<area>/<name>` or in Secrets Manager under `<cluster>/external-secrets/`.
- To expose one in the cluster, add an `ExternalSecret` in `gitops/manifests/<area>/` and its namespace to the store's `conditions`.
- Use the `external-secrets.io/v1` API (chart 3.x) and full keys; do not rely on the store's `prefix` field.
- For Terraform-generated secrets, use `ephemeral "random_password"` with `value_wo` and `value_wo_version`, which keeps them out of state.

## Known limitations

- Promtail and the otel-collector `loki` exporter are deprecated; roadmap step 6 replaces them.
- EBS CSI uses the worker instance profile, so the IMDS hop limit must stay at 2 until pod-level credentials exist.
