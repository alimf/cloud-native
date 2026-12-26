output "vpc_id" {
  description = "ID of the VPC"
  value       = aws_vpc.this.id
}

output "vpc_cidr" {
  description = "CIDR block of the VPC"
  value       = aws_vpc.this.cidr_block
}

output "public_subnet_ids" {
  description = "IDs of the public subnets"
  value       = aws_subnet.public[*].id
}

output "private_subnet_ids" {
  description = "IDs of the private subnets"
  value       = aws_subnet.private[*].id
}

output "nat_gateway_public_ips" {
  description = "Elastic IPs of the NAT gateways"
  value       = aws_eip.nat[*].public_ip
}

output "private_route_table_ids" {
  description = "IDs of the private route tables"
  value       = aws_route_table.private[*].id
}

output "availability_zones" {
  description = "AZs the subnets span (index-aligned with subnet ID lists)"
  value       = var.availability_zones
}

output "vpc_endpoint_security_group_id" {
  description = "Security group attached to interface endpoints (null when disabled)"
  value       = try(aws_security_group.endpoints[0].id, null)
}

output "vpc_endpoint_ids" {
  description = "Map of service → interface endpoint ID"
  value       = { for k, e in aws_vpc_endpoint.interface : k => e.id }
}
