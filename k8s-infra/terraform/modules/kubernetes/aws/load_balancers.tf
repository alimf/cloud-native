# ──────────────────────────────────────────────────────────────
# API server NLB — stable endpoint (kubeadm controlPlaneEndpoint)
# ──────────────────────────────────────────────────────────────

# Internet-facing only when api_server_internal = false (dev); access is
# still limited by the NLB security group. Prod internality is enforced by
# tests/kubernetes.tftest.hcl.
#trivy:ignore:AWS-0053
resource "aws_lb" "api_server" {
  name               = "${var.cluster_name}-api"
  internal           = var.api_server_internal
  load_balancer_type = "network"
  subnets            = local.api_subnet_ids
  security_groups    = [aws_security_group.api_nlb.id]

  # Required with a single control plane: NLB nodes in AZs without a
  # target must still forward to the CP in its AZ.
  enable_cross_zone_load_balancing = true
  enable_deletion_protection       = var.deletion_protection

  tags = merge(var.tags, {
    Name = "${var.cluster_name}-api-nlb"
  })
}

resource "aws_lb_target_group" "api_server" {
  name     = "${var.cluster_name}-api-tg"
  port     = 6443
  protocol = "TCP"
  vpc_id   = var.vpc_id

  # A control plane node calling the API through the NLB would otherwise
  # be routed back to itself with its own source IP and be dropped
  # (NLB hairpinning). Source becomes the NLB ENI; access control is
  # enforced on the NLB security group instead.
  preserve_client_ip   = "false"
  deregistration_delay = 30

  health_check {
    enabled             = true
    protocol            = "HTTPS"
    path                = "/readyz"
    port                = "6443"
    healthy_threshold   = 2
    unhealthy_threshold = 2
    interval            = 10
  }

  tags = var.tags
}

resource "aws_lb_listener" "api_server" {
  load_balancer_arn = aws_lb.api_server.arn
  port              = 6443
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.api_server.arn
  }
}

resource "aws_lb_target_group_attachment" "control_plane" {
  count = var.control_plane_count

  target_group_arn = aws_lb_target_group.api_server.arn
  target_id        = aws_instance.control_plane[count.index].id
  port             = 6443
}

# ──────────────────────────────────────────────────────────────
# Ingress NLB — internal entry point for HTTP(S) workloads
#
# Terraform owns the LB (no cloud-controller-manager needed); the ingress
# controller runs as a NodePort Service on the fixed ports below and the
# worker ASG registers itself in the target groups.
# ──────────────────────────────────────────────────────────────

locals {
  ingress_ports = var.enable_ingress_nlb ? {
    http  = { port = 80, node_port = var.ingress_http_node_port }
    https = { port = 443, node_port = var.ingress_https_node_port }
  } : {}
}

resource "aws_security_group" "ingress_nlb" {
  count = var.enable_ingress_nlb ? 1 : 0

  name        = "${var.cluster_name}-ingress-nlb"
  description = "Internal ingress load balancer"
  vpc_id      = var.vpc_id

  tags = merge(var.tags, {
    Name = "${var.cluster_name}-ingress-nlb-sg"
  })
}

resource "aws_vpc_security_group_ingress_rule" "ingress_nlb_clients" {
  for_each = {
    for pair in setproduct(keys(local.ingress_ports), var.ingress_allowed_cidrs) :
    "${pair[0]}-${pair[1]}" => { port = local.ingress_ports[pair[0]].port, cidr = pair[1] }
  }

  security_group_id = aws_security_group.ingress_nlb[0].id
  description       = "Ingress clients"
  ip_protocol       = "tcp"
  from_port         = each.value.port
  to_port           = each.value.port
  cidr_ipv4         = each.value.cidr
}

resource "aws_vpc_security_group_egress_rule" "ingress_nlb_to_workers" {
  for_each = local.ingress_ports

  security_group_id            = aws_security_group.ingress_nlb[0].id
  description                  = "Forward + health checks to ingress NodePort (${each.key})"
  ip_protocol                  = "tcp"
  from_port                    = each.value.node_port
  to_port                      = each.value.node_port
  referenced_security_group_id = aws_security_group.worker.id
}

resource "aws_vpc_security_group_ingress_rule" "worker_from_ingress_nlb" {
  for_each = local.ingress_ports

  security_group_id            = aws_security_group.worker.id
  description                  = "Ingress controller NodePort (${each.key}) via NLB"
  ip_protocol                  = "tcp"
  from_port                    = each.value.node_port
  to_port                      = each.value.node_port
  referenced_security_group_id = aws_security_group.ingress_nlb[0].id
}

resource "aws_lb" "ingress" {
  count = var.enable_ingress_nlb ? 1 : 0

  name               = "${var.cluster_name}-ingress"
  internal           = true
  load_balancer_type = "network"
  subnets            = var.private_subnet_ids
  security_groups    = [aws_security_group.ingress_nlb[0].id]

  enable_cross_zone_load_balancing = true
  enable_deletion_protection       = var.deletion_protection

  tags = merge(var.tags, {
    Name = "${var.cluster_name}-ingress-nlb"
  })
}

resource "aws_lb_target_group" "ingress" {
  for_each = local.ingress_ports

  name                 = "${var.cluster_name}-ing-${each.key}"
  port                 = each.value.node_port
  protocol             = "TCP"
  vpc_id               = var.vpc_id
  preserve_client_ip   = "false"
  deregistration_delay = 30

  health_check {
    enabled             = true
    protocol            = "TCP"
    port                = "traffic-port"
    healthy_threshold   = 2
    unhealthy_threshold = 2
    interval            = 10
  }

  tags = var.tags
}

resource "aws_lb_listener" "ingress" {
  for_each = local.ingress_ports

  load_balancer_arn = aws_lb.ingress[0].arn
  port              = each.value.port
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.ingress[each.key].arn
  }
}
