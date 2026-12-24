output "bucket_name" {
  description = "Terraform state bucket name"
  value       = aws_s3_bucket.state.id
}

output "bucket_arn" {
  description = "Terraform state bucket ARN"
  value       = aws_s3_bucket.state.arn
}

output "kms_key_arn" {
  description = "ARN of the platform KMS key (state, ECR, backups)"
  value       = aws_kms_key.this.arn
}

output "kms_key_alias" {
  description = "Alias of the platform KMS key"
  value       = aws_kms_alias.this.name
}
