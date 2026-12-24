# Chicken-and-egg: this stack CREATES the state bucket.
#
# 1. First run uses local state:   terraform init && terraform apply
# 2. Capture the bucket name BEFORE touching the backend:
#      BUCKET=$(terraform output -raw state_bucket_name)
# 3. Uncomment the block below, then:
#      terraform init -migrate-state -backend-config="bucket=$BUCKET"
# 4. Delete the local terraform.tfstate* files.
# 5. Set GitHub repo variable TF_STATE_BUCKET=$BUCKET (CI passes it to init).
#
# terraform {
#   backend "s3" {
#     key          = "prod/aws/bootstrap/terraform.tfstate"
#     region       = "us-east-1"
#     use_lockfile = true
#     encrypt      = true
#   }
# }
