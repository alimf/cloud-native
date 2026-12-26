variable "name_prefix" {
  description = "Namespace prefix for repositories (e.g. prod-k8s → prod-k8s/<service>)"
  type        = string
}

variable "repositories" {
  description = "Repository (service) names to create under the prefix"
  type        = list(string)
  default     = []
}

variable "kms_key_arn" {
  description = "KMS key ARN used to encrypt images at rest"
  type        = string
}

variable "untagged_retention_days" {
  description = "Days before untagged images are expired"
  type        = number
  default     = 7
}

variable "max_tagged_images" {
  description = "Number of tagged images to retain per repository"
  type        = number
  default     = 50
}

variable "enable_enhanced_scanning" {
  description = "Enable Amazon Inspector continuous scanning for this prefix (extra cost)"
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags to apply to all resources"
  type        = map(string)
  default     = {}
}
