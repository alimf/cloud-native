variable "aws_region" {
  description = "AWS region"
  type        = string
}

variable "environment" {
  description = "Environment name"
  type        = string
}

variable "project" {
  description = "Project name used in tags"
  type        = string
}

variable "cluster_name" {
  description = "Cluster name; used as prefix for state, KMS alias, ECR and IAM roles"
  type        = string
}

variable "github_repository" {
  description = "Infra repository allowed to plan/apply, as <org>/<repo>"
  type        = string
}

variable "github_apply_environment" {
  description = "GitHub Environment (with required reviewers) gating terraform apply"
  type        = string
  default     = "production"
}

variable "create_oidc_provider" {
  description = "Create the GitHub OIDC provider (false if one already exists in the account)"
  type        = bool
  default     = true
}

variable "apply_role_policy_arns" {
  description = "Managed policies for the apply role. Narrow this once the resource set stabilises."
  type        = list(string)
  default     = ["arn:aws:iam::aws:policy/AdministratorAccess"]
}

variable "ecr_repositories" {
  description = "Microservice image repositories to create (<cluster_name>/<name>)"
  type        = list(string)
  default     = []
}

variable "image_push_repositories" {
  description = "GitHub repos (<org>/<repo>) whose main branch may push images to ECR — this repo and any external microservice repos"
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Extra tags"
  type        = map(string)
  default     = {}
}
