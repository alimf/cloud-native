output "api_server_endpoint" {
  description = "HTTPS endpoint of the Kubernetes API server"
  value       = "https://${aws_lb.api_server.dns_name}:6443"
}

output "api_server_nlb_dns" {
  description = "DNS name of the API server NLB"
  value       = aws_lb.api_server.dns_name
}

output "ingress_nlb_dns" {
  description = "DNS name of the internal ingress NLB (null when disabled)"
  value       = try(aws_lb.ingress[0].dns_name, null)
}

output "control_plane_instance_ids" {
  description = "EC2 instance IDs of control plane nodes"
  value       = aws_instance.control_plane[*].id
}

output "control_plane_private_ips" {
  description = "Private IPs of control plane nodes"
  value       = aws_instance.control_plane[*].private_ip
}

output "worker_asg_name" {
  description = "Name of the worker Auto Scaling group"
  value       = aws_autoscaling_group.worker.name
}

output "control_plane_security_group_id" {
  description = "ID of the control plane security group"
  value       = aws_security_group.control_plane.id
}

output "worker_security_group_id" {
  description = "ID of the worker security group"
  value       = aws_security_group.worker.id
}

output "worker_role_name" {
  description = "IAM role name of the workers (attach add-on policies here)"
  value       = aws_iam_role.worker.name
}

output "ssm_join_command_path" {
  description = "SSM Parameter Store path that holds the kubeadm worker join command"
  value       = local.ssm_join_command_path
}

output "ssm_encryption_key_path" {
  description = "SSM path of the secrets-encryption key (needed for etcd restore)"
  value       = local.ssm_encryption_key_path
}

output "external_secrets_ssm_prefix" {
  description = "SSM path prefix readable by External Secrets Operator"
  value       = local.external_secrets_ssm_prefix
}

output "external_secrets_secrets_manager_prefix" {
  description = "Secrets Manager name prefix readable by External Secrets Operator"
  value       = local.secrets_manager_prefix
}

output "etcd_backup_bucket" {
  description = "S3 bucket holding etcd + PKI backups (empty when disabled)"
  value       = local.etcd_backup_bucket
}
