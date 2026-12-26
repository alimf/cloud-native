variable "cluster_name" {
  description = "Name of the Kubernetes cluster"
  type        = string
}

variable "kubernetes_version" {
  description = "Kubernetes version (x.y.z) — must exist in pkgs.k8s.io"
  type        = string
  default     = "1.37.4"
}

variable "calico_version" {
  description = "Calico CNI version"
  type        = string
  default     = "3.33.1"
}

variable "etcd_version" {
  description = "etcdctl client version used for backups (match the cluster's etcd minor)"
  type        = string
  default     = "3.6.18"
}

variable "ubuntu_release" {
  description = "Ubuntu LTS release for node AMIs"
  type        = string
  default     = "24.04"

  validation {
    condition     = contains(["22.04", "24.04"], var.ubuntu_release)
    error_message = "ubuntu_release must be 22.04 or 24.04."
  }
}

# --- Network ---------------------------------------------------------

variable "vpc_id" {
  description = "ID of the VPC to deploy cluster nodes into"
  type        = string
}

variable "private_subnet_ids" {
  description = "Private subnet IDs for nodes and internal load balancers"
  type        = list(string)
}

variable "public_subnet_ids" {
  description = "Public subnet IDs (only used when the API NLB is internet-facing)"
  type        = list(string)
  default     = []
}

variable "pod_cidr" {
  description = "CIDR block for Kubernetes pods (must not overlap VPC CIDR)"
  type        = string
  default     = "192.168.0.0/16"
}

variable "service_cidr" {
  description = "CIDR block for Kubernetes services"
  type        = string
  default     = "10.96.0.0/12"
}

# --- API server ------------------------------------------------------

variable "api_server_internal" {
  description = "Place the API NLB in private subnets (reach it via VPN / SSM port-forward)"
  type        = bool
  default     = true
}

variable "api_server_allowed_cidrs" {
  description = "CIDRs allowed to reach the API NLB on 6443 (nodes are always allowed)"
  type        = list(string)
  default     = []

  validation {
    condition     = !contains(var.api_server_allowed_cidrs, "0.0.0.0/0") || length(var.api_server_allowed_cidrs) == 1
    error_message = "If 0.0.0.0/0 is used it must be the only entry (and never in production)."
  }
}

# --- Ingress ---------------------------------------------------------

variable "enable_ingress_nlb" {
  description = "Create the internal ingress NLB forwarding 80/443 to the ingress controller NodePorts"
  type        = bool
  default     = true
}

variable "ingress_allowed_cidrs" {
  description = "CIDRs allowed to reach the ingress NLB (typically the VPC CIDR and VPN ranges)"
  type        = list(string)
  default     = []
}

variable "ingress_http_node_port" {
  description = "Fixed NodePort of the ingress controller's HTTP port"
  type        = number
  default     = 30080
}

variable "ingress_https_node_port" {
  description = "Fixed NodePort of the ingress controller's HTTPS port"
  type        = number
  default     = 30443
}

variable "nodeport_allowed_cidrs" {
  description = "CIDRs allowed to reach any NodePort directly (testing by node IP)"
  type        = list(string)
  default     = []

  validation {
    condition     = !contains(var.nodeport_allowed_cidrs, "0.0.0.0/0")
    error_message = "NodePorts must never be open to 0.0.0.0/0."
  }
}

# --- Control plane ---------------------------------------------------

variable "control_plane_count" {
  description = "Number of control plane nodes. Only 1 is bootstrapped today; HA joins are a later step."
  type        = number
  default     = 1

  validation {
    condition     = var.control_plane_count == 1
    error_message = "Only a single control plane is supported until HA control-plane join is implemented."
  }
}

variable "control_plane_instance_type" {
  description = "EC2 instance type for control plane nodes"
  type        = string
  default     = "t3.medium"
}

variable "control_plane_volume_size" {
  description = "Root EBS volume size (GiB) for control plane nodes"
  type        = number
  default     = 50
}

# --- Workers ---------------------------------------------------------

variable "worker_count" {
  description = "Initial desired number of workers (ASG desired capacity)"
  type        = number
  default     = 2
}

variable "worker_min_size" {
  description = "ASG minimum size"
  type        = number
  default     = 1
}

variable "worker_max_size" {
  description = "ASG maximum size"
  type        = number
  default     = 6
}

variable "worker_instance_type" {
  description = "EC2 instance type for worker nodes"
  type        = string
  default     = "t3.medium"
}

variable "worker_volume_size" {
  description = "Root EBS volume size (GiB) for worker nodes"
  type        = number
  default     = 30
}

variable "enable_ebs_csi_permissions" {
  description = "Attach AmazonEBSCSIDriverPolicy to the worker role (EBS CSI uses the instance profile)"
  type        = bool
  default     = true
}

variable "enable_external_secrets" {
  description = "Let External Secrets Operator (on workers) read SSM /k8s/<cluster>/external-secrets/* and Secrets Manager <cluster>/external-secrets/*"
  type        = bool
  default     = false
}

variable "worker_extra_policy_json" {
  description = "Optional extra inline IAM policy for workers (e.g. Velero access)"
  type        = string
  default     = null
}

# --- Data protection -------------------------------------------------

variable "ebs_kms_key_arn" {
  description = "KMS key for node root volumes (null = AWS-managed aws/ebs key)"
  type        = string
  default     = null
}

variable "enable_etcd_backup" {
  description = "Create the backup bucket and enable the 6-hourly etcd + PKI snapshot timer"
  type        = bool
  default     = true
}

variable "etcd_backup_retention_days" {
  description = "Days to keep etcd backups"
  type        = number
  default     = 30
}

variable "backup_kms_key_arn" {
  description = "KMS key for etcd backups (null = SSE-S3). Key policy must allow the account root (default)."
  type        = string
  default     = null
}

variable "deletion_protection" {
  description = "Protect load balancers and the control plane from deletion; keep backup bucket on destroy"
  type        = bool
  default     = false
}

# --- GitOps hand-off ---------------------------------------------------

variable "gitops_repo_url" {
  description = "Git repo ArgoCD bootstraps from (must contain gitops/values/argocd/values.yaml and gitops/bootstrap/root-app.yaml). null = skip."
  type        = string
  default     = null
}

variable "gitops_revision" {
  description = "Branch or tag of the GitOps repo used for the bootstrap"
  type        = string
  default     = "main"
}

variable "argocd_chart_version" {
  description = "argo-cd Helm chart version — keep equal to gitops/apps/platform/argocd.yaml"
  type        = string
  default     = "10.20.14"
}

variable "helm_version" {
  description = "Helm CLI version used for the one-time ArgoCD install"
  type        = string
  default     = "4.3.3"
}

variable "helm_sha256" {
  description = "sha256 of helm-v<helm_version>-linux-amd64.tar.gz (from get.helm.sh/<tarball>.sha256sum)"
  type        = string
  default     = "6cdf79e68da335e67f615c89c9ff090ff4733dbfef5ee8fd5f93ffbdd7460656"
}

# --- Access ----------------------------------------------------------

variable "key_name" {
  description = "EC2 key pair for SSH (optional; SSM Session Manager is the supported access path)"
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags to apply to all resources"
  type        = map(string)
  default     = {}
}
