# Consumed by prod/aws/k8s via terraform_remote_state — treat as an interface.

output "vpc_id" {
  description = "VPC ID"
  value       = module.network.vpc_id
}

output "vpc_cidr" {
  description = "VPC CIDR"
  value       = module.network.vpc_cidr
}

output "availability_zones" {
  description = "AZs (index-aligned with subnet lists)"
  value       = module.network.availability_zones
}

output "public_subnet_ids" {
  description = "Public subnet IDs"
  value       = module.network.public_subnet_ids
}

output "private_subnet_ids" {
  description = "Private subnet IDs"
  value       = module.network.private_subnet_ids
}

output "private_route_table_ids" {
  description = "Private route table IDs"
  value       = module.network.private_route_table_ids
}

output "nat_gateway_public_ips" {
  description = "NAT egress IPs (allow-list these on external services if needed)"
  value       = module.network.nat_gateway_public_ips
}

output "vpc_endpoint_security_group_id" {
  description = "Interface endpoint SG"
  value       = module.network.vpc_endpoint_security_group_id
}
