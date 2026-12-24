locals {
  common_tags = merge(var.tags, {
    Environment = var.environment
    Project     = var.project
    Cluster     = var.cluster_name
    ManagedBy   = "terraform"
    Stack       = "network"
  })
}

module "network" {
  source = "../../../../modules/network/aws"

  cluster_name         = var.cluster_name
  vpc_cidr             = var.vpc_cidr
  availability_zones   = var.availability_zones
  public_subnet_cidrs  = var.public_subnet_cidrs
  private_subnet_cidrs = var.private_subnet_cidrs
  single_nat_gateway   = var.single_nat_gateway

  enable_vpc_endpoints     = var.enable_vpc_endpoints
  enable_flow_logs         = var.enable_flow_logs
  flow_logs_retention_days = var.flow_logs_retention_days

  # default_tags on the provider already apply common_tags; pass them too so
  # module-level merges (Name, kubernetes.io/*) stay consistent.
  tags = local.common_tags
}
