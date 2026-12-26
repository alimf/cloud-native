variable "name_prefix" {
  description = "Prefix used for the KMS alias and descriptions (e.g. prod-k8s)"
  type        = string
}

variable "bucket_name" {
  description = "Globally unique name of the Terraform state bucket"
  type        = string
}

variable "noncurrent_version_retention_days" {
  description = "Days to keep non-current state object versions (rollback window)"
  type        = number
  default     = 90
}

variable "tags" {
  description = "Tags to apply to all resources"
  type        = map(string)
  default     = {}
}
