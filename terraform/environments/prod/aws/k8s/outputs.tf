output "api_server_endpoint" {
  description = "Internal API endpoint (reach it with scripts/kubeconfig.sh)"
  value       = module.kubernetes.api_server_endpoint
}

output "api_server_nlb_dns" {
  description = "API NLB DNS name"
  value       = module.kubernetes.api_server_nlb_dns
}

output "ingress_nlb_dns" {
  description = "Internal ingress NLB DNS name"
  value       = module.kubernetes.ingress_nlb_dns
}

output "control_plane_instance_ids" {
  description = "Control plane instance IDs (SSM targets)"
  value       = module.kubernetes.control_plane_instance_ids
}

output "worker_asg_name" {
  description = "Worker ASG"
  value       = module.kubernetes.worker_asg_name
}

output "worker_role_name" {
  description = "Worker IAM role (add-on policies attach here)"
  value       = module.kubernetes.worker_role_name
}

output "etcd_backup_bucket" {
  description = "etcd + PKI backup bucket"
  value       = module.kubernetes.etcd_backup_bucket
}

output "ssm_encryption_key_path" {
  description = "SSM path of the secrets-encryption key (needed for etcd restore)"
  value       = module.kubernetes.ssm_encryption_key_path
}

output "kubeconfig_command" {
  description = "Fetch kubeconfig and open the API tunnel"
  value       = "scripts/kubeconfig.sh ${var.cluster_name} ${var.aws_region}"
}
