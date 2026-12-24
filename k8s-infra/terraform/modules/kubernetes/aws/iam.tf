# ──────────────────────────────────────────────────────────────
# Node IAM — least privilege per role
# ──────────────────────────────────────────────────────────────

data "aws_iam_policy_document" "ec2_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

# --- Control plane ------------------------------------------------

data "aws_iam_policy_document" "control_plane" {
  statement {
    sid       = "ClusterParameters"
    effect    = "Allow"
    actions   = ["ssm:GetParameter", "ssm:PutParameter"]
    resources = ["${local.ssm_param_arn_prefix}/*"]
  }

  # Node janitor: map NotReady nodes back to (terminated) instances.
  statement {
    sid       = "DescribeInstances"
    effect    = "Allow"
    actions   = ["ec2:DescribeInstances"]
    resources = ["*"]
  }

  dynamic "statement" {
    for_each = var.enable_etcd_backup ? [1] : []

    content {
      sid       = "EtcdBackupWrite"
      effect    = "Allow"
      actions   = ["s3:PutObject"]
      resources = ["${aws_s3_bucket.etcd_backup[0].arn}/${var.cluster_name}/*"]
    }
  }

  dynamic "statement" {
    for_each = var.enable_etcd_backup && var.backup_kms_key_arn != null ? [1] : []

    content {
      sid       = "EtcdBackupKms"
      effect    = "Allow"
      actions   = ["kms:GenerateDataKey", "kms:Encrypt"]
      resources = [var.backup_kms_key_arn]
    }
  }
}

resource "aws_iam_role" "control_plane" {
  name               = "${var.cluster_name}-control-plane"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume_role.json
  tags               = var.tags
}

resource "aws_iam_role_policy" "control_plane" {
  name   = "${var.cluster_name}-control-plane"
  role   = aws_iam_role.control_plane.id
  policy = data.aws_iam_policy_document.control_plane.json
}

resource "aws_iam_role_policy_attachment" "control_plane_ssm_core" {
  role       = aws_iam_role.control_plane.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "control_plane" {
  name = "${var.cluster_name}-control-plane"
  role = aws_iam_role.control_plane.name
  tags = var.tags
}

# --- Workers --------------------------------------------------------

data "aws_iam_policy_document" "worker" {
  # Only the join command — NOT the secrets-encryption key under the same prefix.
  statement {
    sid       = "GetJoinCommand"
    effect    = "Allow"
    actions   = ["ssm:GetParameter"]
    resources = ["arn:aws:ssm:${local.region}:${local.account_id}:parameter${local.ssm_join_command_path}"]
  }

  statement {
    sid    = "EcrPull"
    effect = "Allow"
    actions = [
      "ecr:GetAuthorizationToken",
      "ecr:BatchCheckLayerAvailability",
      "ecr:GetDownloadUrlForLayer",
      "ecr:BatchGetImage",
    ]
    resources = ["*"]
  }

  # External Secrets Operator (runs on workers, uses the instance profile).
  # Read-only, and only under dedicated prefixes — never the rest of
  # /k8s/<cluster>/* (join command, secrets-encryption key).
  dynamic "statement" {
    for_each = var.enable_external_secrets ? [1] : []

    content {
      sid    = "ExternalSecretsParameterStore"
      effect = "Allow"
      actions = [
        "ssm:GetParameter",
        "ssm:GetParameters",
        "ssm:GetParametersByPath",
      ]
      resources = ["${local.ssm_param_arn_prefix}/external-secrets/*"]
    }
  }

  dynamic "statement" {
    for_each = var.enable_external_secrets ? [1] : []

    content {
      sid    = "ExternalSecretsSecretsManager"
      effect = "Allow"
      actions = [
        "secretsmanager:GetSecretValue",
        "secretsmanager:DescribeSecret",
      ]
      resources = ["arn:aws:secretsmanager:${local.region}:${local.account_id}:secret:${local.secrets_manager_prefix}/*"]
    }
  }
}

resource "aws_iam_role" "worker" {
  name               = "${var.cluster_name}-worker"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume_role.json
  tags               = var.tags
}

resource "aws_iam_role_policy" "worker" {
  name   = "${var.cluster_name}-worker"
  role   = aws_iam_role.worker.id
  policy = data.aws_iam_policy_document.worker.json
}

resource "aws_iam_role_policy_attachment" "worker_ssm_core" {
  role       = aws_iam_role.worker.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# EBS CSI controller runs on workers and uses the instance profile
# (self-managed cluster: no EKS Pod Identity / IRSA yet).
resource "aws_iam_role_policy_attachment" "worker_ebs_csi" {
  count = var.enable_ebs_csi_permissions ? 1 : 0

  role       = aws_iam_role.worker.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
}

resource "aws_iam_role_policy" "worker_extra" {
  count = var.worker_extra_policy_json != null ? 1 : 0

  name   = "${var.cluster_name}-worker-extra"
  role   = aws_iam_role.worker.id
  policy = var.worker_extra_policy_json
}

resource "aws_iam_instance_profile" "worker" {
  name = "${var.cluster_name}-worker"
  role = aws_iam_role.worker.name
  tags = var.tags
}
