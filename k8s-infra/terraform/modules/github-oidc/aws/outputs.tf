output "oidc_provider_arn" {
  description = "ARN of the GitHub Actions OIDC provider"
  value       = local.oidc_provider_arn
}

output "role_arns" {
  description = "Map of role name → ARN (set these as GitHub repo/environment variables)"
  value       = { for k, r in aws_iam_role.this : k => r.arn }
}
