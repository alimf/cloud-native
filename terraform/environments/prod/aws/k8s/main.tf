locals {
  common_tags = merge(var.tags, {
    Environment = var.environment
    Project     = var.project
    Cluster     = var.cluster_name
    ManagedBy   = "terraform"
    Stack       = "k8s"
  })

  network = data.terraform_remote_state.network.outputs

  # Internal-only cluster: the VPC (SSM port-forwards originate inside it)
  # plus any VPN/office ranges.
  internal_cidrs = distinct(concat([local.network.vpc_cidr], var.operator_cidrs))
}

data "terraform_remote_state" "network" {
  backend = "s3"

  config = {
    bucket = var.state_bucket
    key    = "prod/aws/network/terraform.tfstate"
    region = var.aws_region
  }
}

data "aws_kms_alias" "platform" {
  count = var.kms_key_alias == null ? 0 : 1
  name  = var.kms_key_alias
}

module "kubernetes" {
  source = "../../../../modules/kubernetes/aws"

  cluster_name       = var.cluster_name
  kubernetes_version = var.kubernetes_version
  calico_version     = var.calico_version

  vpc_id             = local.network.vpc_id
  private_subnet_ids = local.network.private_subnet_ids

  api_server_internal      = true
  api_server_allowed_cidrs = local.internal_cidrs
  ingress_allowed_cidrs    = local.internal_cidrs
  nodeport_allowed_cidrs   = local.internal_cidrs

  control_plane_count         = 1 # HA deferred until the full platform cycle works
  control_plane_instance_type = var.control_plane_instance_type
  control_plane_volume_size   = var.control_plane_volume_size

  worker_count         = var.worker_count
  worker_min_size      = var.worker_min_size
  worker_max_size      = var.worker_max_size
  worker_instance_type = var.worker_instance_type
  worker_volume_size   = var.worker_volume_size

  enable_etcd_backup  = true
  backup_kms_key_arn  = try(data.aws_kms_alias.platform[0].target_key_arn, null)
  deletion_protection = var.deletion_protection

  # GitOps hand-off: ArgoCD is installed once, then manages the cluster.
  gitops_repo_url = var.gitops_repo_url
  gitops_revision = var.gitops_revision

  # External Secrets Operator reads /k8s/<cluster>/external-secrets/* only.
  enable_external_secrets = true

  tags = local.common_tags
}

# ──────────────────────────────────────────────────────────────
# Platform secrets consumed in-cluster via External Secrets
#
# The value is generated ephemerally and sent through the write-only
# `value_wo` argument: it never appears in plan output or Terraform state.
# Rotate: bump `value_wo_version` (or `aws ssm put-parameter --overwrite`);
# ESO picks the new value up within its refresh interval.
# ──────────────────────────────────────────────────────────────

ephemeral "random_password" "grafana_admin" {
  length           = 32
  special          = true
  override_special = "-_.~"
}

resource "aws_ssm_parameter" "grafana_admin_password" {
  name             = "${module.kubernetes.external_secrets_ssm_prefix}/observability/grafana-admin-password"
  description      = "Grafana admin password (synced to observability/grafana-admin by External Secrets)"
  type             = "SecureString"
  value_wo         = ephemeral.random_password.grafana_admin.result
  value_wo_version = 1
  tags             = local.common_tags
}
