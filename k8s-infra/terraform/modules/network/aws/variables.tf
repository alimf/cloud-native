variable "cluster_name" {
  description = "Cluster name used for resource naming and EKS/K8s subnet tags"
  type        = string
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0))
    error_message = "vpc_cidr must be a valid CIDR block."
  }
}

variable "availability_zones" {
  description = "Availability zones to deploy subnets into (minimum 2)"
  type        = list(string)

  validation {
    condition     = length(var.availability_zones) >= 2
    error_message = "At least 2 availability zones are required."
  }
}

variable "public_subnet_cidrs" {
  description = "CIDR blocks for public subnets, one per AZ"
  type        = list(string)

  validation {
    condition     = length(var.public_subnet_cidrs) == length(var.availability_zones)
    error_message = "public_subnet_cidrs must have exactly one CIDR per availability zone."
  }
}

variable "private_subnet_cidrs" {
  description = "CIDR blocks for private subnets, one per AZ"
  type        = list(string)

  validation {
    condition     = length(var.private_subnet_cidrs) == length(var.availability_zones)
    error_message = "private_subnet_cidrs must have exactly one CIDR per availability zone."
  }
}

variable "single_nat_gateway" {
  description = "Use a single shared NAT gateway instead of one per AZ (reduces cost for non-production)"
  type        = bool
  default     = false
}

variable "enable_vpc_endpoints" {
  description = "Create VPC endpoints so nodes reach AWS APIs (SSM, ECR, STS, ...) without traversing the NAT/internet"
  type        = bool
  default     = false
}

variable "interface_endpoint_services" {
  description = "AWS services to expose as interface endpoints (short names, e.g. ecr.dkr)"
  type        = list(string)
  default = [
    "ssm",
    "ssmmessages",
    "ec2messages",
    "ec2",
    "ecr.api",
    "ecr.dkr",
    "sts",
    "logs",
    "kms",
    "elasticloadbalancing",
    "autoscaling",
  ]
}

variable "enable_flow_logs" {
  description = "Ship VPC flow logs to CloudWatch Logs"
  type        = bool
  default     = false
}

variable "flow_logs_retention_days" {
  description = "Retention for the VPC flow log group"
  type        = number
  default     = 90
}

variable "flow_logs_kms_key_arn" {
  description = "Optional KMS key for the flow log group (key policy must allow logs.<region>.amazonaws.com)"
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags to apply to all resources"
  type        = map(string)
  default     = {}
}
