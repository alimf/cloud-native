aws_region   = "us-east-1"
environment  = "prod"
project      = "k8s"
cluster_name = "prod-k8s"

# state_bucket is passed as TF_VAR_state_bucket (CI) or -var (local).
kms_key_alias = "alias/prod-k8s-platform"

kubernetes_version = "1.37.4"
calico_version     = "3.33.1"

control_plane_instance_type = "t3.medium"
control_plane_volume_size   = 50

# Platform add-ons (ArgoCD, Prometheus, Loki, Tempo, Kyverno, …) need
# ~6–8 GiB in total; t3.large × 3 leaves headroom for workloads.
worker_instance_type = "t3.large"
worker_volume_size   = 50
worker_count         = 3
worker_min_size      = 3
worker_max_size      = 6

# VPN / office CIDRs allowed in addition to the VPC (none: SSM port-forward only).
operator_cidrs = []

deletion_protection = true

# ArgoCD bootstraps from this repo's gitops/ tree, then owns the cluster.
gitops_repo_url = "https://github.com/alimf/cloud-native.git"
gitops_revision = "main"
