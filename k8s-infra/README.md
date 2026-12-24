# Terraform Infrastructure

Self-managed Kubernetes on AWS EC2 (kubeadm). It's structured for multi-cloud growth: modules are namespaced by capability and provider (`modules/<capability>/aws/`), so adding GCP or Azure means a parallel directory.

## Repository layout

```
modules/
  tfstate/aws        # KMS key + versioned, TLS-only state bucket
  github-oidc/aws    # GitHub Actions → AWS roles (no static keys)
  ecr/aws            # image repos: immutable tags, scan on push, KMS
  network/aws        # VPC, subnets, NAT per AZ, VPC endpoints, flow logs
  kubernetes/aws     # control plane, worker ASG, API + ingress NLBs, IAM, backups
    templates/       # cloud-init bootstrap (control_plane / worker)
    tests/           # terraform test (mock providers) + template renderer
environments/
  prod/aws/
    bootstrap/       # 1. state bucket, KMS, ECR, CI roles
    network/         # 2. VPC (3 AZ)
    k8s/             # 3. cluster (reads network via remote state)
  dev/aws/
    k8s/             # all-in-one scratch cluster (public API, single NAT)
    ec2/             # standalone EC2 demo
```

Cluster add-ons are not installed by Terraform. The control plane bootstraps **ArgoCD**, which then syncs everything from [`gitops/`](../gitops/README.md).

## What gets deployed (`environments/prod/aws/*`)

| Component | Detail |
|---|---|
| VPC | `10.20.0.0/16`, 3 AZs, NAT gateway per AZ, flow logs, default SG deny-all |
| Private AWS access | Interface endpoints (SSM, EC2, ECR, STS, Logs, KMS, ELB, ASG) + S3 gateway |
| API server | **Internal** NLB on 6443 with its own SG; cross-zone; reached via SSM port-forward |
| Ingress | **Internal** NLB 80/443 → worker NodePorts 30080/30443 (ingress controller) |
| Control plane | 1 × t3.medium, Ubuntu 24.04, IMDSv2, encrypted gp3, private subnet |
| Workers | ASG of 3–6 × t3.large across 3 AZs, launch template, rolling instance refresh |
| CNI | Calico (NetworkPolicy capable) |
| Hardening | Secrets encrypted at rest (secretbox, key in SSM), API audit log, kubelet webhook authn/authz, serving-cert bootstrap, profiling off |
| Join flow | kubeadm join command in SSM SecureString, re-issued every 12h (24h tokens) |
| Node hygiene | Janitor timer deletes Node objects of terminated instances (no CCM needed) |
| Backups | etcd snapshot + PKI every 6h → S3 (KMS, versioned, 30-day retention) |
| GitOps hand-off | CP installs ArgoCD (pinned chart, checksum-verified Helm) and applies the root app |
| Node access | SSM Session Manager only — no bastion, no SSH, no public IPs |

## Stack versions

| Component  | Version | Verified |
|------------|---------|----------|
| Kubernetes | 1.37.4  | 2026-12-24 |
| Calico     | 3.33.1  | 2026-12-24 |
| etcdctl    | 3.6.18  | 2026-12-24 |
| Terraform  | 1.17.3  | 2026-12-24 |
| AWS provider | ~> 6.56 | 2026-12-24 |

## Deploy (prod)

```bash
cd environments/prod/aws

# 1. Bootstrap (once; local state first, then migrate — see bootstrap/backend.tf)
terraform -chdir=bootstrap init && terraform -chdir=bootstrap apply
export TF_STATE_BUCKET=$(terraform -chdir=bootstrap output -raw state_bucket_name)

# 2. Network
terraform -chdir=network init -backend-config="bucket=$TF_STATE_BUCKET"
terraform -chdir=network apply

# 3. Cluster (≈10 min: waits for the control plane READY signal, then starts workers)
export TF_VAR_state_bucket=$TF_STATE_BUCKET
terraform -chdir=k8s init -backend-config="bucket=$TF_STATE_BUCKET"
terraform -chdir=k8s apply
```

After this, CI plans every PR (`.github/workflows/infra-ci.yml`).

## Access (internal-only cluster)

Requires the AWS CLI v2, the [session-manager-plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html), and kubectl.

```bash
scripts/kubeconfig.sh prod-k8s us-east-1 fetch     # → ~/.kube/prod-k8s.conf (server 127.0.0.1:16443)
scripts/kubeconfig.sh prod-k8s us-east-1 tunnel    # keep running
export KUBECONFIG=~/.kube/prod-k8s.conf
kubectl get nodes

scripts/kubeconfig.sh prod-k8s us-east-1 ingress   # ingress → http://127.0.0.1:8080, https://127.0.0.1:8443
```

TLS stays fully verified, because the API certificate includes `127.0.0.1`. Bootstrap logs are on each node at `/var/log/init.log`.

## Operations

- **Worker changes** (instance type, AMI, bootstrap script) create a new launch template version, and the ASG then rolls workers. Nodes are replaced, not drained, so run stateless workloads with PDBs.
- **Control plane changes** are deliberately ignored after creation (`ignore_changes`). To rebuild, run `terraform apply -replace='module.kubernetes.aws_instance.control_plane[0]'`, then restore etcd: [runbook](docs/runbooks/etcd-restore.md).
- **Maintenance timers** run on the control plane (`systemctl list-timers`): `k8s-join-refresh`, `k8s-node-janitor`, `etcd-backup`.
- **ArgoCD bootstrap** is a one-shot unit that retries until it succeeds: `journalctl -u argocd-bootstrap`. It skips itself once `/var/lib/argocd-bootstrap.done` exists.

## Notable engineering challenges

30+ real production issues encountered and root-caused while building this: Terraform templating bugs, AWS service limits, breaking API changes across Kubernetes versions, and more.

→ [Full challenge log](docs/challenges/README.md)

## Next steps

- [ ] **HA control plane** — 3 CP across AZs, secondary CP join via `--certificate-key` (the `control_plane_count` validation blocks >1 until then)
- [ ] **Cluster Autoscaler** — ASG is already tagged and nodes carry `providerID`
- [ ] **Pod-level AWS credentials** — replace instance-profile access (EBS CSI) with a pod identity webhook, then set IMDS hop limit 1
- [ ] **KMS v2 encryption provider** — swap the static secretbox key for AWS KMS envelope encryption
- [ ] **Multi-cloud** — `modules/{network,kubernetes}/gcp/` with the same output interface
