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
  description = "Cluster name (resource naming + kubernetes.io/cluster tags)"
  type        = string
}

variable "vpc_cidr" {
  description = "VPC CIDR (must not overlap pod/service CIDRs or other VPCs you may peer with)"
  type        = string
}

variable "availability_zones" {
  description = "AZs to span — use 3 for HA etcd quorum"
  type        = list(string)
}

variable "public_subnet_cidrs" {
  description = "Public subnet CIDRs (NAT gateways only), one per AZ"
  type        = list(string)
}

variable "private_subnet_cidrs" {
  description = "Private subnet CIDRs (all nodes, internal NLBs, endpoints), one per AZ"
  type        = list(string)
}

variable "single_nat_gateway" {
  description = "Share one NAT gateway (cheaper, but an AZ outage cuts egress for all AZs)"
  type        = bool
  default     = false
}

variable "enable_vpc_endpoints" {
  description = "Create interface + S3 gateway endpoints"
  type        = bool
  default     = true
}

variable "enable_flow_logs" {
  description = "Enable VPC flow logs"
  type        = bool
  default     = true
}

variable "flow_logs_retention_days" {
  description = "Flow log retention (days)"
  type        = number
  default     = 90
}

variable "tags" {
  description = "Extra tags"
  type        = map(string)
  default     = {}
}
