data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region

  common_tags = merge(var.tags, {
    Environment = var.environment
    Project     = var.project
    Cluster     = var.cluster_name
    ManagedBy   = "terraform"
    Stack       = "bootstrap"
  })

  state_bucket_name = "${var.cluster_name}-tfstate-${local.account_id}-${local.region}"
  ecr_repo_arn_glob = "arn:aws:ecr:${local.region}:${local.account_id}:repository/${var.cluster_name}/*"
}

# ──────────────────────────────────────────────────────────────
# Terraform state + platform KMS key
# ──────────────────────────────────────────────────────────────

module "tfstate" {
  source = "../../../../modules/tfstate/aws"

  name_prefix = var.cluster_name
  bucket_name = local.state_bucket_name
}

# ──────────────────────────────────────────────────────────────
# Container registry
# ──────────────────────────────────────────────────────────────

module "ecr" {
  source = "../../../../modules/ecr/aws"

  name_prefix  = var.cluster_name
  repositories = var.ecr_repositories
  kms_key_arn  = module.tfstate.kms_key_arn
}

# ──────────────────────────────────────────────────────────────
# GitHub Actions OIDC roles
# ──────────────────────────────────────────────────────────────

# Plan: read-only account access + write only the S3 lock file.
data "aws_iam_policy_document" "tf_plan" {
  statement {
    sid       = "StateLockFile"
    effect    = "Allow"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${module.tfstate.bucket_arn}/*.tflock"]
  }

  statement {
    sid       = "StateKms"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey"]
    resources = [module.tfstate.kms_key_arn]
  }
}

# Image push: scoped to this cluster's ECR namespace only.
data "aws_iam_policy_document" "ecr_push" {
  statement {
    sid       = "EcrAuth"
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid    = "EcrPush"
    effect = "Allow"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:DescribeImages",
      "ecr:DescribeImageScanFindings",
      "ecr:GetDownloadUrlForLayer",
      "ecr:InitiateLayerUpload",
      "ecr:ListImages",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
    ]
    resources = [local.ecr_repo_arn_glob]
  }
}

module "github_oidc" {
  source = "../../../../modules/github-oidc/aws"

  create_oidc_provider = var.create_oidc_provider

  roles = {
    "${var.cluster_name}-gha-tf-plan" = {
      description = "terraform plan from PRs / main (read-only)"
      subjects = [
        "repo:${var.github_repository}:pull_request",
        "repo:${var.github_repository}:ref:refs/heads/main",
      ]
      managed_policy_arns = ["arn:aws:iam::aws:policy/ReadOnlyAccess"]
      inline_policy_json  = data.aws_iam_policy_document.tf_plan.json
    }

    "${var.cluster_name}-gha-tf-apply" = {
      description         = "terraform apply — only from the protected GitHub environment"
      subjects            = ["repo:${var.github_repository}:environment:${var.github_apply_environment}"]
      managed_policy_arns = var.apply_role_policy_arns
    }

    "${var.cluster_name}-gha-ecr-push" = {
      description = "Push signed images to ECR from main branches of allowed repos"
      subjects = [
        for r in distinct(concat([var.github_repository], var.image_push_repositories)) :
        "repo:${r}:ref:refs/heads/main"
      ]
      inline_policy_json = data.aws_iam_policy_document.ecr_push.json
    }
  }
}
