data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

locals {
  ubuntu_ami_names = {
    "22.04" = "ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"
    "24.04" = "ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"
  }

  region     = data.aws_region.current.region
  account_id = data.aws_caller_identity.current.account_id

  ssm_prefix              = "/k8s/${var.cluster_name}"
  ssm_join_command_path   = "${local.ssm_prefix}/worker-join-command"
  ssm_encryption_key_path = "${local.ssm_prefix}/secrets-encryption-key"
  ssm_param_arn_prefix    = "arn:aws:ssm:${local.region}:${local.account_id}:parameter${local.ssm_prefix}"

  # Secrets readable by External Secrets Operator (and nothing else).
  external_secrets_ssm_prefix = "${local.ssm_prefix}/external-secrets"
  secrets_manager_prefix      = "${var.cluster_name}/external-secrets"

  api_subnet_ids = var.api_server_internal ? var.private_subnet_ids : var.public_subnet_ids

  etcd_backup_bucket = var.enable_etcd_backup ? aws_s3_bucket.etcd_backup[0].id : ""
}

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = [local.ubuntu_ami_names[var.ubuntu_release]]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}
