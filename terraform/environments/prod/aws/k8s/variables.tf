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
  description = "Cluster name — must match the network stack"
  type        = string
}

variable "state_bucket" {
  description = "Terraform state bucket (to read the network stack). CI sets TF_VAR_state_bucket."
  type        = string
}

variable "kms_key_alias" {
  description = "Platform KMS key alias from the bootstrap stack (encrypts etcd backups)"
  type        = string
  default     = null
}

variable "kubernetes_version" {
  description = "Kubernetes version (x.y.z)"
  type        = string
}

variable "calico_version" {
  description = "Calico version"
  type        = string
}

variable "control_plane_instance_type" {
  description = "Control plane instance type"
  type        = string
}

variable "control_plane_volume_size" {
  description = "Control plane root volume (GiB)"
  type        = number
}

variable "worker_instance_type" {
  description = "Worker instance type"
  type        = string
}

variable "worker_volume_size" {
  description = "Worker root volume (GiB)"
  type        = number
}

variable "worker_count" {
  description = "Initial worker count"
  type        = number
}

variable "worker_min_size" {
  description = "Worker ASG minimum"
  type        = number
}

variable "worker_max_size" {
  description = "Worker ASG maximum"
  type        = number
}

variable "operator_cidrs" {
  description = "Extra CIDRs (VPN / office) allowed to reach the API and ingress NLBs, in addition to the VPC"
  type        = list(string)
  default     = []
}

variable "deletion_protection" {
  description = "Protect LBs / control plane / backups from deletion"
  type        = bool
  default     = true
}

variable "gitops_repo_url" {
  description = "Repo ArgoCD bootstraps from (gitops/ tree)"
  type        = string
}

variable "gitops_revision" {
  description = "GitOps branch/tag"
  type        = string
  default     = "main"
}

variable "tags" {
  description = "Extra tags"
  type        = map(string)
  default     = {}
}
