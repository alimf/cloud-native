aws_region   = "us-east-1"
environment  = "prod"
project      = "k8s"
cluster_name = "prod-k8s"

# 10.20/16 avoids overlap with dev (10.0/16), Calico pods (192.168/16) and
# services (10.96/12), so VPCs can be peered later.
vpc_cidr           = "10.20.0.0/16"
availability_zones = ["us-east-1a", "us-east-1b", "us-east-1c"]

# Public: NAT gateways only.
public_subnet_cidrs = [
  "10.20.0.0/24",
  "10.20.1.0/24",
  "10.20.2.0/24",
]

# Private: nodes, internal NLBs, endpoints — /20 leaves room for growth.
private_subnet_cidrs = [
  "10.20.16.0/20",
  "10.20.32.0/20",
  "10.20.48.0/20",
]

single_nat_gateway   = false # one NAT per AZ → no cross-AZ egress SPOF
enable_vpc_endpoints = true
enable_flow_logs     = true
