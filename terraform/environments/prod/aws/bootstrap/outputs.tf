output "state_bucket_name" {
  description = "S3 bucket for all stacks' Terraform state"
  value       = module.tfstate.bucket_name
}

output "kms_key_arn" {
  description = "Platform KMS key ARN"
  value       = module.tfstate.kms_key_arn
}

output "ecr_repository_urls" {
  description = "ECR repository URLs"
  value       = module.ecr.repository_urls
}

output "github_role_arns" {
  description = "Set as GitHub variables: AWS_PLAN_ROLE_ARN, AWS_APPLY_ROLE_ARN (production env), AWS_ECR_PUSH_ROLE_ARN"
  value       = module.github_oidc.role_arns
}
