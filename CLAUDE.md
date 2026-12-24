# CLAUDE.md

## Project

- Self-managed Kubernetes (kubeadm) on AWS EC2, Terraform for infra, ArgoCD for everything in-cluster.
- One prod-grade environment (`environments/prod/aws/*`); `dev/` is scratch.
- Internal-only: no public endpoints, no domain; access only via SSM (`scripts/kubeconfig.sh`).
- Single control plane by decision; do not add HA work unless asked (`control_plane_count` validation enforces 1).
- Public repo `alimf/cloud-native` → ArgoCD pulls it without credentials.

## Layout

- `k8s-infra/terraform/modules/<capability>/aws/` — reusable modules; new clouds go in parallel dirs.
- `k8s-infra/terraform/environments/prod/aws/{bootstrap,network,k8s}` — apply in that order.
- `k8s-infra/terraform/modules/kubernetes/aws/templates/*.sh.tftpl` — node bootstrap (cloud-init).
- `k8s-infra/terraform/modules/*/aws/tests/` — `terraform test` (mock providers) + template renderer.
- `gitops/bootstrap/root-app.yaml` → `gitops/apps/**` (Applications, AppProjects) → `gitops/values/<component>/values.yaml`.
- `scripts/` — `kubeconfig.sh` (SSM access), `gitops_render.py` (GitOps policy + render).
- `.github/workflows/` — `infra-ci.yml`, `gitops-ci.yml`, `security.yml`.

## Verify before every commit

- `terraform fmt -check -recursive k8s-infra/terraform`
- `terraform -chdir=<stack> init -backend=false && terraform -chdir=<stack> validate` for every stack under `environments/`
- `terraform -chdir=k8s-infra/terraform/modules/<m>/aws test` for modules with `tests/`
- `tflint --chdir=k8s-infra/terraform --recursive --config=$PWD/k8s-infra/terraform/.tflint.hcl`
- `python3 k8s-infra/terraform/modules/kubernetes/aws/tests/render_templates.py /tmp/r && shellcheck -S warning /tmp/r/*.sh scripts/*.sh`
- `trivy config --severity HIGH,CRITICAL --ignorefile .trivyignore --exit-code 1 k8s-infra/terraform`
- `python3 scripts/gitops_render.py /tmp/rendered` then `kubeconform -strict -ignore-missing-schemas -kubernetes-version 1.37.4 …` (full command in `gitops/README.md`)
- `yamllint -s gitops .github .yamllint.yaml`
- `actionlint .github/workflows/*.yml`
- No local tool installs: download pinned binaries into a scratch dir if missing.

## Conventions

- Pin everything: Terraform providers, Helm charts (`targetRevision`), tool versions, GitHub Actions by commit SHA (with `# vX.Y.Z` comment).
- Verify downloads by checksum (Helm, kubeconform) — in CI and in node bootstrap.
- Look up current versions (git tags, chart `index.yaml`) instead of guessing; check chart keys with `helm show values` before writing values.
- New feature flags default to the cheap/dev-safe value; prod stacks opt in explicitly.
- Every security exception needs a reason: `.trivyignore` entry or inline `#trivy:ignore:<ID>` comment.
- Add a `terraform test` assertion for every security guarantee (IMDSv2, internal NLBs, IAM scoping, no `0.0.0.0/0` NodePorts).
- One PR per plan step; base on `main` once the previous step is merged (user merges quickly — check `gh pr list`).
- Commit/push only when asked; never commit secrets, kubeconfigs, `*.tfstate`.

## Terraform gotchas

- In `*.tftpl`, shell variables must be written `$${VAR}`; `${var}` is a Terraform template variable.
- Template variables must be passed in `nodes.tf` and added to `SAMPLE` in `tests/render_templates.py`.
- Control plane has `ignore_changes = [ami, user_data, user_data_base64]` — template edits only affect new instances (`terraform apply -replace=…`).
- Worker launch-template changes trigger an ASG rolling refresh (nodes replaced, not drained).
- Backends take the bucket at init: `-backend-config="bucket=$TF_STATE_BUCKET"`; `prod/aws/k8s` also needs `TF_VAR_state_bucket`.
- Adding security groups to an existing NLB forces replacement (API endpoint DNS changes).

## Bootstrap script gotchas

- `set -Eeuo pipefail` everywhere; never `cmd | grep -q` (SIGPIPE race) — use `grep -q … <<<"$(cmd)"`.
- Kubelet extra args go in `/etc/default/kubelet` (EnvironmentFile overrides systemd drop-in `Environment=`).
- IMDSv2 only: fetch a token before metadata calls.
- Temp cleanup: `rm -rf -- "$${work:?}"` (never an unguarded variable).
- Destructive automation must act only on explicit signals (e.g. janitor deletes only on `InvalidInstanceID.NotFound`).
- kubeadm config is `v1beta4`: `extraArgs` is a list of `{name, value}` with string values.

## GitOps gotchas

- Every Application: `namespace: argocd`, a `project` (never `default` except `root`), a sync-wave annotation, `CreateNamespace=true`.
- Large-CRD charts need `ServerSideApply=true`.
- New chart repo or namespace → add it to the AppProject first (CI fails otherwise).
- `argo-cd` chart version must match `argocd_chart_version` in `modules/kubernetes/aws/variables.tf` (CI enforces).
- Waves only order because of the Application health check in `gitops/values/argocd/values.yaml` — keep it.
- Storage-dependent apps must be in a wave after `aws-ebs-csi-driver` (-2).
- Don't add ServiceMonitors/PrometheusRules to apps that sync before kube-prometheus-stack CRDs exist.
- Secrets: never put values in Git.
  - Store them in SSM `/k8s/<cluster>/external-secrets/<area>/<name>` (or Secrets Manager `<cluster>/external-secrets/...`).
  - Add an `ExternalSecret` in `gitops/manifests/<area>/` and the namespace to the store's `conditions`.
- Terraform-generated secrets: use `ephemeral "random_password"` + `value_wo` / `value_wo_version` (keeps them out of state).
- ESO API is `external-secrets.io/v1` (chart 3.x); don't rely on the store `prefix` field, use full keys.

## Known open items

- Promtail and the otel `loki` exporter are deprecated (step 6).
- EBS CSI uses the worker instance profile; IMDS hop limit is 2 for that reason.
- Remaining plan: see "Next steps" in `README.md`.
