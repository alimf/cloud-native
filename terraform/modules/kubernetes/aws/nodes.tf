# ──────────────────────────────────────────────────────────────
# Control plane
# ──────────────────────────────────────────────────────────────

resource "aws_instance" "control_plane" {
  count = var.control_plane_count

  ami                     = data.aws_ami.ubuntu.id
  instance_type           = var.control_plane_instance_type
  subnet_id               = var.private_subnet_ids[count.index % length(var.private_subnet_ids)]
  vpc_security_group_ids  = [aws_security_group.control_plane.id]
  iam_instance_profile    = aws_iam_instance_profile.control_plane.name
  key_name                = var.key_name
  disable_api_termination = var.deletion_protection

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 2
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.control_plane_volume_size
    delete_on_termination = true
    encrypted             = true
    kms_key_id            = var.ebs_kms_key_arn
  }

  user_data_base64 = base64gzip(templatefile("${path.module}/templates/control_plane.sh.tftpl", {
    cluster_name            = var.cluster_name
    kubernetes_version      = var.kubernetes_version
    calico_version          = var.calico_version
    api_server_endpoint     = aws_lb.api_server.dns_name
    pod_cidr                = var.pod_cidr
    service_cidr            = var.service_cidr
    aws_region              = local.region
    ssm_join_command_path   = local.ssm_join_command_path
    ssm_encryption_key_path = local.ssm_encryption_key_path
    etcd_backup_bucket      = local.etcd_backup_bucket
    etcd_version            = var.etcd_version
    backup_kms_key_arn      = var.backup_kms_key_arn == null ? "" : var.backup_kms_key_arn
    gitops_repo_url         = var.gitops_repo_url == null ? "" : var.gitops_repo_url
    gitops_revision         = var.gitops_revision
    argocd_chart_version    = var.argocd_chart_version
    helm_version            = var.helm_version
    helm_sha256             = var.helm_sha256
  }))

  tags = merge(var.tags, {
    Name                                        = "${var.cluster_name}-control-plane-${count.index + 1}"
    "kubernetes.io/cluster/${var.cluster_name}" = "owned"
    "k8s.io/role/control-plane"                 = "1"
  })

  lifecycle {
    # Bootstrap is first-boot only; changing it must not silently replace
    # the (single) control plane. Use `terraform apply -replace` deliberately.
    ignore_changes = [ami, user_data, user_data_base64]
  }
}

resource "aws_ssm_parameter" "cp_init_status" {
  name      = "${local.ssm_join_command_path}_status"
  type      = "String"
  value     = "NOT_READY"
  overwrite = true

  lifecycle {
    # Reset to NOT_READY whenever the control plane instance is replaced.
    replace_triggered_by = [aws_instance.control_plane]

    # The control plane script flips it to READY; don't revert that.
    ignore_changes = [value]
  }
}

resource "null_resource" "wait_for_control_plane" {
  depends_on = [aws_instance.control_plane, aws_ssm_parameter.cp_init_status]

  triggers = {
    control_plane_ids = join(",", aws_instance.control_plane[*].id)
  }

  provisioner "local-exec" {
    command = <<EOT
      STATUS_PATH="${local.ssm_join_command_path}_status"
      MAX_ATTEMPTS=60     # 60 attempts * 10s = 10 minutes
      ATTEMPT=1

      echo "Waiting for control plane readiness signal at $STATUS_PATH"

      while [ $ATTEMPT -le $MAX_ATTEMPTS ]; do
        STATUS=$(aws ssm get-parameter --name "$STATUS_PATH" --region "${local.region}" --query 'Parameter.Value' --output text 2>/dev/null || echo "NOT_FOUND")

        if [ "$STATUS" = "READY" ]; then
          echo "Control plane is READY — provisioning workers"
          exit 0
        fi

        echo "Control plane status: '$STATUS' [Attempt $ATTEMPT/$MAX_ATTEMPTS]"
        sleep 10
        ATTEMPT=$((ATTEMPT + 1))
      done

      echo "[ERROR] Timed out waiting for control plane signal at $STATUS_PATH after $((MAX_ATTEMPTS * 10)) seconds." >&2
      exit 1
    EOT
  }
}

# ──────────────────────────────────────────────────────────────
# Workers — launch template + ASG (self-healing; autoscaler-ready)
# ──────────────────────────────────────────────────────────────

resource "aws_launch_template" "worker" {
  name_prefix            = "${var.cluster_name}-worker-"
  image_id               = data.aws_ami.ubuntu.id
  instance_type          = var.worker_instance_type
  key_name               = var.key_name
  vpc_security_group_ids = [aws_security_group.worker.id]
  update_default_version = true

  iam_instance_profile {
    arn = aws_iam_instance_profile.worker.arn
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 2          # pods (e.g. EBS CSI) can reach IMDS
  }

  block_device_mappings {
    device_name = "/dev/sda1"

    ebs {
      volume_type           = "gp3"
      volume_size           = var.worker_volume_size
      delete_on_termination = true
      encrypted             = true
      kms_key_id            = var.ebs_kms_key_arn
    }
  }

  user_data = base64gzip(templatefile("${path.module}/templates/worker.sh.tftpl", {
    kubernetes_version    = var.kubernetes_version
    aws_region            = local.region
    ssm_join_command_path = local.ssm_join_command_path
  }))

  tag_specifications {
    resource_type = "instance"

    tags = merge(var.tags, {
      Name                                        = "${var.cluster_name}-worker"
      "kubernetes.io/cluster/${var.cluster_name}" = "owned"
      "k8s.io/role/worker"                        = "1"
    })
  }

  tag_specifications {
    resource_type = "volume"
    tags          = merge(var.tags, { Name = "${var.cluster_name}-worker-root" })
  }

  tags = var.tags
}

resource "aws_autoscaling_group" "worker" {
  name                      = "${var.cluster_name}-workers"
  depends_on                = [null_resource.wait_for_control_plane]
  vpc_zone_identifier       = var.private_subnet_ids
  min_size                  = var.worker_min_size
  max_size                  = var.worker_max_size
  desired_capacity          = var.worker_count
  health_check_type         = "EC2"
  health_check_grace_period = 300
  target_group_arns         = [for tg in aws_lb_target_group.ingress : tg.arn]
  wait_for_capacity_timeout = "15m"

  launch_template {
    id      = aws_launch_template.worker.id
    version = aws_launch_template.worker.latest_version
  }

  # Launch-template changes roll workers one at a time. Nodes are replaced
  # (not drained) — fine for stateless pods with PDBs; see README runbook.
  instance_refresh {
    strategy = "Rolling"

    preferences {
      min_healthy_percentage = 66
      instance_warmup        = 300
    }
  }

  dynamic "tag" {
    for_each = merge(var.tags, {
      "kubernetes.io/cluster/${var.cluster_name}"     = "owned"
      "k8s.io/cluster-autoscaler/enabled"             = "true"
      "k8s.io/cluster-autoscaler/${var.cluster_name}" = "owned"
    })

    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = false # instance tags come from the launch template
    }
  }

  lifecycle {
    # Leave room for cluster-autoscaler / manual scaling.
    ignore_changes = [desired_capacity]
  }
}
