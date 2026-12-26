aws_region   = "us-east-1"
environment  = "prod"
project      = "k8s"
cluster_name = "prod-k8s"

github_repository        = "alimf/cloud-native"
github_apply_environment = "production"

# Microservice image repos (prod-k8s/<name>). Add one per service.
ecr_repositories = ["hello"]

# External microservice repos allowed to push images (main branch only).
image_push_repositories = []
