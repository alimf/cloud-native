# cloud-native

[![infra-ci](https://github.com/alimf/cloud-native/actions/workflows/infra-ci.yml/badge.svg?branch=main)](https://github.com/alimf/cloud-native/actions/workflows/infra-ci.yml)
[![gitops-ci](https://github.com/alimf/cloud-native/actions/workflows/gitops-ci.yml/badge.svg?branch=main)](https://github.com/alimf/cloud-native/actions/workflows/gitops-ci.yml)
[![security](https://github.com/alimf/cloud-native/actions/workflows/security.yml/badge.svg?branch=main)](https://github.com/alimf/cloud-native/actions/workflows/security.yml)

A self-managed Kubernetes platform on AWS EC2, built with kubeadm rather than EKS. Terraform provisions the infrastructure, and ArgoCD delivers everything that runs in the cluster.

- **Private by default:** no public endpoints, bastion or SSH. Operators connect through AWS SSM.
- **No static credentials:** GitHub Actions uses OIDC, and secret values never enter Git.
- **Checked before merge:** every chart is rendered and schema-validated, and security guarantees are covered by `terraform test`.

**Status:** the infrastructure, GitOps, observability and secrets layers are written and covered by CI. Live validation on AWS is the next milestone, and there is no ingress controller yet. See the [roadmap](#roadmap).

## Architecture

```mermaid
flowchart LR
  operator["Operator"] -->|"SSM port-forward"| cp
  gha["GitHub Actions"] -->|"OIDC"| aws["AWS APIs"]
  git["This repo: gitops/"] -->|"pulled by"| argo

  subgraph vpc["VPC 10.20.0.0/16, private subnets, 3 AZs"]
    api["Internal NLB :6443"] --> cp["Control plane<br/>1 x t3.medium"]
    ing["Internal NLB :80/:443"] --> workers["Worker ASG<br/>3-6 x t3.large"]
    workers --> api
    argo["ArgoCD"] -.->|"runs on"| workers
  end

  cp -->|"etcd + PKI every 6h"| s3["S3 backups"]
  ssm["SSM / Secrets Manager"] -->|"External Secrets"| workers
```

| Area | Design |
|---|---|
| Network | One NAT gateway per AZ, VPC endpoints for AWS APIs, flow logs, default security group denies all |
| Load balancing | Terraform-owned internal NLBs (no cloud controller manager); ingress goes to NodePorts `30080`/`30443` |
| Nodes | Ubuntu 24.04, IMDSv2 only, encrypted gp3, no public IPs; workers replaced by rolling instance refresh |
| Cluster security | Secrets encrypted at rest, API audit log, kubelet webhook authn/authz, CA-signed kubelet certificates |
| CNI and storage | Calico; EBS CSI with an encrypted default `gp3` StorageClass |
| Secrets | External Secrets Operator with read-only IAM access to dedicated prefixes |
| Observability | Prometheus, Grafana, Loki, Tempo, OpenTelemetry Collector |
| Self-maintenance | Timers for join-token refresh (12h), stale-node cleanup (10m) and etcd backup (6h) |

The control plane is a single node by design until the full platform cycle works end to end.

### Versions

| Kubernetes | Calico | etcdctl | ArgoCD chart | Helm | Terraform | AWS provider |
|---|---|---|---|---|---|---|
| `1.37.4` | `3.33.1` | `3.6.18` | `10.20.14` | `4.3.3` | `1.17.3` | `~> 6.56` |

## Repository layout

| Path | Contents |
|---|---|
| [`terraform/modules/`](terraform/modules) | Reusable AWS modules: `tfstate`, `github-oidc`, `ecr`, `network`, `kubernetes` |
| [`terraform/environments/`](terraform/environments) | Root stacks: `prod/aws/{bootstrap,network,k8s}`; `dev/` is scratch |
| [`gitops/`](gitops) | ArgoCD app-of-apps: Applications, AppProjects, Helm values, manifests |
| [`scripts/`](scripts) | `kubeconfig.sh` (cluster access), `gitops_render.py` (policy checks and chart rendering) |
| [`docs/`](docs) | Runbooks and the engineering challenge log |
| [`.github/`](.github) | CI workflows, Dependabot, CODEOWNERS |
| [`.claude/`](.claude) | Shared Claude Code permissions and the `verify` skill |

## Deploy

**You need** Terraform 1.11 or later (CI uses the version above), AWS CLI v2 and AWS credentials for the target account. These commands create billable resources.

```bash
cd terraform/environments/prod/aws

# 1. State bucket, KMS, ECR and CI roles (once, starting from local state)
terraform -chdir=bootstrap init
terraform -chdir=bootstrap apply
export TF_STATE_BUCKET=$(terraform -chdir=bootstrap output -raw state_bucket_name)
# Now migrate this stack's state to S3: steps in bootstrap/backend.tf

# 2. Network
terraform -chdir=network init -backend-config="bucket=$TF_STATE_BUCKET"
terraform -chdir=network apply

# 3. Cluster; the control plane then installs ArgoCD, which syncs gitops/
export TF_VAR_state_bucket=$TF_STATE_BUCKET
terraform -chdir=k8s init -backend-config="bucket=$TF_STATE_BUCKET"
terraform -chdir=k8s apply
```

Then configure GitHub, using the role ARNs from `terraform -chdir=bootstrap output github_role_arns`:

- **Repository variables:** `AWS_PLAN_ROLE_ARN`, `AWS_ECR_PUSH_ROLE_ARN`, `AWS_REGION`, `TF_STATE_BUCKET`
- **`production` environment:** required reviewers, plus the variable `AWS_APPLY_ROLE_ARN`
- **`main`:** branch protection

## Access

**You need** AWS CLI v2, [`session-manager-plugin`](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html) and `kubectl`. Run from the repository root:

```bash
scripts/kubeconfig.sh prod-k8s us-east-1 fetch    # writes ~/.kube/prod-k8s.conf
scripts/kubeconfig.sh prod-k8s us-east-1 tunnel   # keep running; use a second shell below

export KUBECONFIG=~/.kube/prod-k8s.conf
kubectl get nodes
kubectl -n argocd get applications
```

| Target | How |
|---|---|
| ArgoCD UI | `kubectl -n argocd port-forward svc/argocd-server 8444:443`, then `https://127.0.0.1:8444` |
| Ingress | `scripts/kubeconfig.sh prod-k8s us-east-1 ingress`, then `http://127.0.0.1:8080` or `https://127.0.0.1:8443` |
| Node shell | `aws ssm start-session --target <instance-id>` |
| Bootstrap logs (on the node) | `/var/log/init.log`; ArgoCD install: `journalctl -u argocd-bootstrap` on the control plane |

## CI and supply chain

| Workflow | Checks |
|---|---|
| `infra-ci` | Terraform fmt, validate and test; tflint; shellcheck on rendered bootstrap scripts; Trivy (blocks on HIGH/CRITICAL); plan posted to the PR once the AWS variables are set |
| `gitops-ci` | yamllint, AppProject policy, ArgoCD version parity, `helm template` of every chart, strict kubeconform |
| `security` | gitleaks on PRs, `main` and weekly |

Actions are pinned by commit SHA. The three CI roles are separate: plan is read-only, apply works only from the `production` environment, and ECR push works only from `main`.

## Documentation

- [Terraform](terraform/README.md): stacks, modules, cluster lifecycle and operations
- [GitOps](gitops/README.md): sync order, adding a component, managing secrets
- [etcd restore runbook](docs/runbooks/etcd-restore.md)
- [Engineering challenge log](docs/challenges/README.md): problems hit during the build and their root causes
- [CLAUDE.md](CLAUDE.md): contributor rules, verification commands and known pitfalls, for people and coding agents

## Roadmap

**Done:** steps 1–4 (AWS foundation, network, cluster, GitOps), cluster hardening and External Secrets Operator.

- [ ] **Live validation:** apply all three stacks; confirm nodes are Ready, ArgoCD apps are Synced/Healthy and the first etcd backup reaches S3
- [ ] **Step 5, platform add-ons**
  - ingress-nginx on NodePorts `30080`/`30443`; cert-manager with an internal CA `ClusterIssuer`
  - Kyverno: Pod Security `restricted`, required requests and limits, no `:latest`, ECR-only images, cosign verification
  - default-deny NetworkPolicies per workload namespace; Trivy Operator (Falco optional); Velero backups to S3
- [ ] **Step 6, observability hardening**
  - upgrade charts; replace Promtail with Grafana Alloy; send logs to Loki's native OTLP endpoint
  - set requests, limits, retention and PVC sizes; route Alertmanager; add ServiceMonitors for ArgoCD and the control plane
- [ ] **Step 7, service delivery**
  - reusable `service-build.yml`: test → build → SBOM (syft) → Trivy scan → ECR push (tag = git SHA) → cosign keyless signature and SLSA provenance → GitOps tag-bump PR
  - `microservice` Helm chart: Deployment, Service, Ingress, HPA, PDB, ServiceMonitor, NetworkPolicy, ExternalSecret
  - `workloads` AppProject, ApplicationSet (git-files generator) for services in this or external repos, onboarding guide
- [ ] **Step 8, end-to-end proof:** a sample `hello` service returns 200 through the ingress; Kyverno rejects unsigned and `:latest` images
- [ ] **Automation:** `infra-cd.yml` applies the reviewed plan behind the `production` environment; Renovate updates ArgoCD chart pins; `.terraform.lock.hcl` files are committed
- [ ] **Later:** three-node control plane, Cluster Autoscaler, pod-level AWS credentials (then IMDS hop limit 1), KMS v2 encryption provider, ArgoCD SSO, multi-cloud modules
