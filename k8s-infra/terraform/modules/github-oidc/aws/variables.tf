variable "create_oidc_provider" {
  description = "Create the GitHub OIDC provider (false if it already exists in the account)"
  type        = bool
  default     = true
}

variable "roles" {
  description = <<-EOT
    IAM roles assumable from GitHub Actions, keyed by role name.
    subjects: OIDC `sub` claims allowed, e.g.
      "repo:ORG/REPO:pull_request"
      "repo:ORG/REPO:ref:refs/heads/main"
      "repo:ORG/REPO:environment:production"
  EOT
  type = map(object({
    description              = optional(string, "Assumed by GitHub Actions via OIDC")
    subjects                 = list(string)
    managed_policy_arns      = optional(list(string), [])
    inline_policy_json       = optional(string)
    permissions_boundary_arn = optional(string)
    max_session_duration     = optional(number, 3600)
  }))

  validation {
    condition = alltrue([
      for r in values(var.roles) : alltrue([
        for s in r.subjects : can(regex("^repo:[^/*]+/[^:]+:.+$", s))
      ])
    ])
    error_message = "Every subject must be scoped to a repo: 'repo:<org>/<repo>:<qualifier>' (no org-wide wildcards)."
  }
}

variable "tags" {
  description = "Tags to apply to all resources"
  type        = map(string)
  default     = {}
}
