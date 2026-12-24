resource "aws_ecr_repository" "this" {
  for_each = toset(var.repositories)

  name         = "${var.name_prefix}/${each.value}"
  force_delete = false

  # Release tags (git SHAs) are immutable. cosign signatures/attestations are
  # stored as `sha256-<digest>.sig|.att` tags and must be re-writable, so they
  # are the only exclusion.
  image_tag_mutability = "IMMUTABLE_WITH_EXCLUSION"

  image_tag_mutability_exclusion_filter {
    filter      = "sha256-*"
    filter_type = "WILDCARD"
  }

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "KMS"
    kms_key         = var.kms_key_arn
  }

  tags = var.tags
}

resource "aws_ecr_lifecycle_policy" "this" {
  for_each   = aws_ecr_repository.this
  repository = each.value.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Expire untagged images (incl. orphaned signature/attestation layers)"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = var.untagged_retention_days
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Keep the most recent N tagged images"
        selection = {
          tagStatus      = "tagged"
          tagPatternList = ["*"]
          countType      = "imageCountMoreThan"
          countNumber    = var.max_tagged_images
        }
        action = { type = "expire" }
      },
    ]
  })
}

# Account-level enhanced scanning (Amazon Inspector) — continuous re-scan
# of images already in the registry as new CVEs are published.
resource "aws_ecr_registry_scanning_configuration" "this" {
  count     = var.enable_enhanced_scanning ? 1 : 0
  scan_type = "ENHANCED"

  rule {
    scan_frequency = "CONTINUOUS_SCAN"

    repository_filter {
      filter      = "${var.name_prefix}/*"
      filter_type = "WILDCARD"
    }
  }
}
