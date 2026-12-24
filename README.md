# cloud-native

## Overview

- Self-managed Kubernetes platform on AWS EC2 (kubeadm). No EKS.
- Infrastructure as code with Terraform. Cluster add-ons delivered by GitOps (ArgoCD).
- CI on GitHub Actions; AWS access through OIDC only (no static keys).
- Internal-only cluster: no public endpoints; operator access through AWS SSM.
- Single environment, prod-grade (`prod`); `dev` is a scratch stack.
- Single control plane for now; HA is deferred until the full platform cycle works.
- Microservices can live in this repo or in external repos (onboarding in a later step).

## Repository layout

- `k8s-infra/terraform/modules/` holds reusable modules, one per capability and cloud:
  - `tfstate/aws`: KMS key, plus a versioned, TLS-only S3 state bucket
  - `github-oidc/aws`: GitHub Actions → AWS IAM roles, scoped per repo, branch or environment
  - `ecr/aws`: image repositories (immutable tags, scan on push, KMS)
  - `network/aws`: VPC, subnets, NAT per AZ, VPC endpoints, flow logs
  - `kubernetes/aws`: control plane, worker ASG, API and ingress NLBs, IAM, etcd backups, bootstrap templates
- `k8s-infra/terraform/environments/` holds the root stacks:
  - `prod/aws/bootstrap`: state bucket, KMS, ECR, CI roles
  - `prod/aws/network`: VPC (3 AZs)
  - `prod/aws/k8s`: cluster; reads network outputs through remote state
  - `dev/aws/k8s`: all-in-one scratch cluster
  - `dev/aws/ec2`: standalone EC2 demo
- `k8s-infra/docs/` holds the engineering challenge log and runbooks (etcd restore).
- `gitops/` is the ArgoCD app-of-apps:
  - `bootstrap/root-app.yaml`: the only manifest applied outside GitOps
  - `apps/projects`: AppProjects (allowed repos and namespaces)
  - `apps/platform`: argocd, kubelet-csr-approver, aws-ebs-csi-driver, metrics-server, external-secrets (+ stores)
  - `apps/observability`: kube-prometheus-stack, loki, tempo, promtail, otel-collector
  - `values/<component>/values.yaml`: Helm values
  - `manifests/<area>/`: plain manifests (ClusterSecretStores, ExternalSecrets)
- `scripts/`:
  - `kubeconfig.sh`: fetches the kubeconfig over SSM, and opens the API and ingress tunnels
  - `gitops_render.py`: GitOps policy checks plus `helm template` of every app
- `.github/`: CI workflows, Dependabot, CODEOWNERS

## Architecture

- Network:
  - VPC `10.20.0.0/16` across 3 AZs
  - public subnets hold only the NAT gateways
  - nodes sit in private subnets with no public IPs
  - one NAT gateway per AZ
  - interface endpoints for SSM, EC2, ECR, STS, Logs, KMS, ELB, ASG, plus an S3 gateway endpoint
  - VPC flow logs; the default security group denies everything
- API server:
  - internal NLB on `:6443` with its own security group, cross-zone
  - client IP is not preserved, which fixes NLB hairpinning
- Ingress:
  - internal NLB on `80/443` → worker NodePorts `30080/30443`
  - owned by Terraform (no cloud-controller-manager)
- Control plane:
  - 1 × t3.medium, Ubuntu 24.04
  - IMDSv2 only, encrypted gp3 volume
- Workers:
  - ASG of 3–6 × t3.large across 3 AZs, built from a launch template
  - rolling instance refresh
- CNI: Calico (NetworkPolicy-capable)
- Cluster hardening:
  - secrets encrypted at rest (secretbox; the key is kept in SSM)
  - API audit log
  - kubelet webhook authn/authz, anonymous auth off, read-only port off
  - kubelet serving certs signed by the cluster CA (auto-approved)
  - profiling disabled
- Control-plane timers:
  - join-token refresh in SSM (12h)
  - node janitor (10m)
  - etcd + PKI backup to S3 (6h)
- GitOps hand-off:
  - the control plane installs ArgoCD once (pinned chart, Helm checksum verified)
  - it then applies the root app; ArgoCD manages itself from there
- Storage: EBS CSI driver, with a default `gp3` StorageClass (encrypted, WaitForFirstConsumer)
- Secrets:
  - External Secrets Operator syncs from SSM and Secrets Manager
  - no secret values in Git
  - worker IAM is read-only, scoped to the `external-secrets` prefixes

## Versions

- Kubernetes `1.37.4`
- Calico `3.33.1`
- etcdctl `3.6.18`
- Terraform `1.17.3`, AWS provider `~> 6.56`
- ArgoCD chart `10.20.14` (app `v3.6.7`)
- Helm `4.3.3`

## CI / security

- `infra-ci.yml`:
  - `terraform fmt`, `validate`, `test`
  - tflint (AWS ruleset)
  - shellcheck on the rendered bootstrap scripts
  - Trivy config scan (blocking on HIGH/CRITICAL)
  - OIDC `terraform plan` posted as a PR comment
- `gitops-ci.yml`:
  - yamllint
  - AppProject and values policy checks
  - argo-cd pin parity between Terraform and GitOps
  - `helm template` of every chart
  - kubeconform strict
- `security.yml`: gitleaks secret scan (on PRs, `main`, and weekly)
- Supply chain:
  - actions pinned by commit SHA
  - least-privilege `permissions`
  - Dependabot for actions and Terraform
- IAM:
  - plan role: read-only
  - apply role: only from the `production` GitHub environment
  - ECR push role: only from `main`, only into the `prod-k8s/*` repos

## Deploy (prod)

- Bootstrap (once):
  - `terraform -chdir=k8s-infra/terraform/environments/prod/aws/bootstrap init && … apply`
  - migrate its state to S3 (steps in `bootstrap/backend.tf`)
- Network:
  - `terraform -chdir=…/prod/aws/network init -backend-config="bucket=$TF_STATE_BUCKET"`
  - then `apply`
- Cluster:
  - `export TF_VAR_state_bucket=$TF_STATE_BUCKET`
  - `terraform -chdir=…/prod/aws/k8s init -backend-config="bucket=$TF_STATE_BUCKET"`
  - then `apply`
- GitHub setup:
  - repo variables `AWS_PLAN_ROLE_ARN`, `AWS_ECR_PUSH_ROLE_ARN`, `AWS_REGION`, `TF_STATE_BUCKET`
  - a `production` environment with required reviewers, holding `AWS_APPLY_ROLE_ARN`
  - branch protection on `main`

## Access

- Requires the AWS CLI v2, `session-manager-plugin` and `kubectl`.
- `scripts/kubeconfig.sh prod-k8s us-east-1 fetch` → `~/.kube/prod-k8s.conf`
- `scripts/kubeconfig.sh prod-k8s us-east-1 tunnel` → API at `https://127.0.0.1:16443`, TLS verified
- `scripts/kubeconfig.sh prod-k8s us-east-1 ingress` → `http://127.0.0.1:8080` and `https://127.0.0.1:8443`
- ArgoCD UI: `kubectl -n argocd port-forward svc/argocd-server 8443:443`
- Node shell: `aws ssm start-session --target <instance-id>`
- Bootstrap logs:
  - `/var/log/init.log`
  - `journalctl -u argocd-bootstrap`

## Docs

- Infra details: `k8s-infra/README.md`
- GitOps details: `gitops/README.md`
- etcd restore runbook: `k8s-infra/docs/runbooks/etcd-restore.md`
- Engineering challenge log: `k8s-infra/docs/challenges/README.md`

## Next steps

- [ ] **Live validation of steps 1–4:**
  - apply bootstrap → network → k8s
  - check nodes are Ready
  - check ArgoCD apps are Synced/Healthy
  - check the first etcd backup reaches S3
- [x] **External Secrets Operator:** SSM and Secrets Manager stores, read-only IAM prefixes, Grafana admin password moved out of Git (ephemeral, never in Terraform state)
- [ ] **Step 5 — platform add-ons:**
  - ingress-nginx as NodePort 30080/30443 behind the internal NLB
  - cert-manager with an internal CA `ClusterIssuer`
  - Kyverno: Pod Security `restricted`, requests and limits required, no `:latest`, ECR-only images, cosign signature verification
  - default-deny NetworkPolicies per workload namespace
  - Trivy Operator (Falco optional)
  - Velero backups to S3
- [ ] **Step 6 — observability hardening:**
  - upgrade the pinned charts
  - set requests and limits on every component
  - replace Promtail with Grafana Alloy
  - send logs to Loki's native OTLP endpoint
  - set retention and PVC sizes
  - route Alertmanager alerts
  - add ServiceMonitors for ArgoCD and the control plane
- [ ] **Step 7 — service delivery:**
  - reusable `service-build.yml` workflow: test → build → SBOM (syft) → Trivy image scan → push to ECR (tag = git SHA) → cosign keyless sign + SLSA provenance → GitOps tag-bump PR
  - standard `microservice` Helm chart: Deployment, Service, Ingress, HPA, PDB, ServiceMonitor, NetworkPolicy, ExternalSecret
  - `workloads` AppProject, plus an ApplicationSet (git-files generator) for services from this repo or from external repos
  - onboarding doc
- [ ] **Step 8 — end-to-end proof:**
  - sample `hello` service: push → build → sign → deploy → `curl` through the ingress returns 200
  - Kyverno rejects unsigned and `:latest` images
- [ ] **`infra-cd.yml`:** `terraform apply` of the reviewed plan, gated by the `production` environment
- [ ] **Renovate:** keep the ArgoCD Application chart pins up to date (Dependabot can't see them)
- [ ] **Commit `.terraform.lock.hcl`:** remove it from `.gitignore` for reproducible provider versions
- [ ] **Later — HA and scale:**
  - 3 control-plane nodes (`--certificate-key` join)
  - Cluster Autoscaler (ASG tags and `providerID` are already in place)
  - pod-level AWS credentials instead of the instance profile, then IMDS hop limit 1
  - KMS v2 encryption provider
  - SSO for ArgoCD
  - multi-cloud modules
