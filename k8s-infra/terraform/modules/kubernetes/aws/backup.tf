# ──────────────────────────────────────────────────────────────
# etcd + PKI backups (written every 6h by the control plane)
# ──────────────────────────────────────────────────────────────

resource "aws_s3_bucket" "etcd_backup" {
  count = var.enable_etcd_backup ? 1 : 0

  bucket        = "${var.cluster_name}-etcd-backup-${local.account_id}-${local.region}"
  force_destroy = !var.deletion_protection
  tags          = var.tags
}

resource "aws_s3_bucket_ownership_controls" "etcd_backup" {
  count  = var.enable_etcd_backup ? 1 : 0
  bucket = aws_s3_bucket.etcd_backup[0].id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "etcd_backup" {
  count  = var.enable_etcd_backup ? 1 : 0
  bucket = aws_s3_bucket.etcd_backup[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "etcd_backup" {
  count  = var.enable_etcd_backup ? 1 : 0
  bucket = aws_s3_bucket.etcd_backup[0].id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "etcd_backup" {
  count  = var.enable_etcd_backup ? 1 : 0
  bucket = aws_s3_bucket.etcd_backup[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = var.backup_kms_key_arn == null ? "AES256" : "aws:kms"
      kms_master_key_id = var.backup_kms_key_arn
    }
    bucket_key_enabled = var.backup_kms_key_arn != null
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "etcd_backup" {
  count  = var.enable_etcd_backup ? 1 : 0
  bucket = aws_s3_bucket.etcd_backup[0].id

  rule {
    id     = "expire-old-backups"
    status = "Enabled"

    filter {}

    expiration {
      days = var.etcd_backup_retention_days
    }

    noncurrent_version_expiration {
      noncurrent_days = 7
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

data "aws_iam_policy_document" "etcd_backup" {
  count = var.enable_etcd_backup ? 1 : 0

  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]

    resources = [
      aws_s3_bucket.etcd_backup[0].arn,
      "${aws_s3_bucket.etcd_backup[0].arn}/*",
    ]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "etcd_backup" {
  count  = var.enable_etcd_backup ? 1 : 0
  bucket = aws_s3_bucket.etcd_backup[0].id
  policy = data.aws_iam_policy_document.etcd_backup[0].json

  depends_on = [aws_s3_bucket_public_access_block.etcd_backup]
}
