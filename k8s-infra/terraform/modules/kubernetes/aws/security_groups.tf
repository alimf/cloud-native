# ──────────────────────────────────────────────────────────────
# Security groups
#
#   clients ──▶ api NLB SG ──6443──▶ control plane SG
#   clients ──▶ ingress NLB SG ──30080/30443──▶ worker SG
#   control plane ◀──all──▶ workers (kubelet, CNI, metrics)
# ──────────────────────────────────────────────────────────────

resource "aws_security_group" "control_plane" {
  name        = "${var.cluster_name}-control-plane"
  description = "Kubernetes control plane nodes"
  vpc_id      = var.vpc_id

  tags = merge(var.tags, {
    Name = "${var.cluster_name}-control-plane-sg"
  })
}

resource "aws_security_group" "worker" {
  name        = "${var.cluster_name}-worker"
  description = "Kubernetes worker nodes"
  vpc_id      = var.vpc_id

  tags = merge(var.tags, {
    Name = "${var.cluster_name}-worker-sg"
  })
}

resource "aws_security_group" "api_nlb" {
  name        = "${var.cluster_name}-api-nlb"
  description = "Kubernetes API load balancer"
  vpc_id      = var.vpc_id

  tags = merge(var.tags, {
    Name = "${var.cluster_name}-api-nlb-sg"
  })
}

# --- API NLB --------------------------------------------------------

resource "aws_vpc_security_group_ingress_rule" "api_nlb_clients" {
  for_each = toset(var.api_server_allowed_cidrs)

  security_group_id = aws_security_group.api_nlb.id
  description       = "Kubernetes API clients"
  ip_protocol       = "tcp"
  from_port         = 6443
  to_port           = 6443
  cidr_ipv4         = each.value
}

# Nodes (kubelets, in-cluster clients) reach the API through the NLB too.
resource "aws_vpc_security_group_ingress_rule" "api_nlb_from_nodes" {
  for_each = {
    control_plane = aws_security_group.control_plane.id
    worker        = aws_security_group.worker.id
  }

  security_group_id            = aws_security_group.api_nlb.id
  description                  = "Kubernetes API from ${each.key} nodes"
  ip_protocol                  = "tcp"
  from_port                    = 6443
  to_port                      = 6443
  referenced_security_group_id = each.value
}

resource "aws_vpc_security_group_egress_rule" "api_nlb_to_control_plane" {
  security_group_id            = aws_security_group.api_nlb.id
  description                  = "Forward + health checks to API servers"
  ip_protocol                  = "tcp"
  from_port                    = 6443
  to_port                      = 6443
  referenced_security_group_id = aws_security_group.control_plane.id
}

# --- Control plane ---------------------------------------------------

resource "aws_vpc_security_group_ingress_rule" "cp_from_api_nlb" {
  security_group_id            = aws_security_group.control_plane.id
  description                  = "API server via NLB"
  ip_protocol                  = "tcp"
  from_port                    = 6443
  to_port                      = 6443
  referenced_security_group_id = aws_security_group.api_nlb.id
}

resource "aws_vpc_security_group_ingress_rule" "cp_self" {
  security_group_id            = aws_security_group.control_plane.id
  description                  = "All traffic between control plane nodes (etcd, API)"
  ip_protocol                  = "-1"
  referenced_security_group_id = aws_security_group.control_plane.id
}

resource "aws_vpc_security_group_ingress_rule" "cp_from_worker" {
  security_group_id            = aws_security_group.control_plane.id
  description                  = "All traffic from workers (API, CNI, metrics)"
  ip_protocol                  = "-1"
  referenced_security_group_id = aws_security_group.worker.id
}

resource "aws_vpc_security_group_egress_rule" "cp_all" {
  security_group_id = aws_security_group.control_plane.id
  description       = "All outbound (NAT / VPC endpoints)"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# --- Workers ---------------------------------------------------------

resource "aws_vpc_security_group_ingress_rule" "worker_self" {
  security_group_id            = aws_security_group.worker.id
  description                  = "All traffic between workers (pod networking)"
  ip_protocol                  = "-1"
  referenced_security_group_id = aws_security_group.worker.id
}

resource "aws_vpc_security_group_ingress_rule" "worker_from_cp" {
  security_group_id            = aws_security_group.worker.id
  description                  = "All traffic from control plane (kubelet, CNI)"
  ip_protocol                  = "-1"
  referenced_security_group_id = aws_security_group.control_plane.id
}

# Direct NodePort access for testing by IP (VPC / VPN only — never 0.0.0.0/0).
resource "aws_vpc_security_group_ingress_rule" "worker_nodeports" {
  for_each = toset(var.nodeport_allowed_cidrs)

  security_group_id = aws_security_group.worker.id
  description       = "NodePort services"
  ip_protocol       = "tcp"
  from_port         = 30000
  to_port           = 32767
  cidr_ipv4         = each.value
}

resource "aws_vpc_security_group_egress_rule" "worker_all" {
  security_group_id = aws_security_group.worker.id
  description       = "All outbound (NAT / VPC endpoints)"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}
