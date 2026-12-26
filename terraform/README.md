# Terraform

AWS infrastructure for the self-managed Kubernetes cluster: networking, nodes, load balancers, IAM, state and CI roles. Terraform stops at the cluster boundary; the control plane installs ArgoCD, which delivers everything else from [`gitops/`](../gitops/README.md).

To deploy or access the cluster, follow the [root README](../README.md#deploy). This page covers how the code is organised and operated.

## Layout

```
environments/<env>/<cloud>/<stack>/   # root stacks: one state file each
modules/<capability>/<cloud>/         # reusable modules, no provider or backend config
```

A second cloud gets a parallel directory (for example `modules/network/gcp/`) with the same outputs.

### Stacks

| Stack | Purpose | Depends on |
|---|---|---|
| `prod/aws/bootstrap` | State bucket, KMS key, ECR repositories, GitHub OIDC roles. Starts on local state, then migrates to S3 (see its `backend.tf`) | none |
| `prod/aws/network` | VPC across 3 AZs, NAT, VPC endpoints, flow logs | `bootstrap` (state bucket) |
| `prod/aws/k8s` | Cluster, load balancers, backups, platform secrets | `network` (remote state), `bootstrap` (KMS key) |
| `dev/aws/k8s` | Scratch cluster in a single stack: internet-facing API, one NAT gateway | none |
| `dev/aws/ec2` | Standalone EC2 demo, unrelated to the cluster | none |

### Modules

| Module | Provides |
|---|---|
| `tfstate` | KMS key and a versioned, TLS-only state bucket |
| `github-oidc` | IAM roles that GitHub Actions assumes without static keys |
| `ecr` | Image repositories: immutable tags, scan on push, KMS encryption |
| `network` | VPC, subnets, NAT gateways, VPC endpoints, flow logs |
| `kubernetes` | Control plane, worker ASG, API and ingress NLBs, IAM, etcd backups |

`network` and `kubernetes` have `terraform test` suites in `tests/`. Node bootstrap scripts are in `modules/kubernetes/aws/templates/`.

## Cluster lifecycle

1. The control plane instance runs `kubeadm init`, installs Calico and publishes a join command to SSM as a SecureString.
2. It signals `READY` through SSM. Terraform waits up to 10 minutes for that signal before it creates the worker ASG.
3. Workers read the join command from SSM and join.
4. In the background, the control plane installs ArgoCD and applies the root application.

These units then keep the control plane running:

| systemd unit | Schedule | Purpose |
|---|---|---|
| `k8s-join-refresh` | 12h | Reissues the join command (24h token) |
| `k8s-node-janitor` | 10m | Deletes Node objects whose EC2 instance is gone |
| `etcd-backup` | 6h | Uploads an etcd snapshot and the PKI to S3, kept for 30 days |
| `argocd-bootstrap` | Once | Retries until it succeeds, then skips itself while `/var/lib/argocd-bootstrap.done` exists |

Inspect them with `systemctl list-timers` and `journalctl -u <unit>`. The node bootstrap log is `/var/log/init.log`.

## Operations

- **Change workers** (instance type, AMI, bootstrap script): apply creates a new launch template version and the ASG rolls the nodes. Nodes are replaced, not drained, so protect workloads with multiple replicas.
- **Change the control plane:** AMI and bootstrap changes are ignored on the running instance. Replacing it creates an empty cluster, so follow the [etcd restore runbook](../docs/runbooks/etcd-restore.md).
- **Add an image repository:** add its name to `ecr_repositories` in `environments/prod/aws/bootstrap/terraform.tfvars`.

Verification commands and known pitfalls are in [CLAUDE.md](../CLAUDE.md#verify).
