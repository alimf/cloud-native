# Chicken-and-egg: this stack CREATES the state bucket.
#
# 1. First run uses local state:   terraform init && terraform apply
# 2. Uncomment the block below (bucket = output `state_bucket_name`), then:
#                                  terraform init -migrate-state
# 3. Delete the local terraform.tfstate* files.
#
# terraform {
#   backend "s3" {
#     bucket       = "prod-k8s-tfstate-<account-id>-us-east-1"
#     key          = "prod/aws/bootstrap/terraform.tfstate"
#     region       = "us-east-1"
#     use_lockfile = true
#     encrypt      = true
#   }
# }
