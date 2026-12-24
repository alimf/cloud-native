# Bucket is supplied at init time so no account ID is hard-coded:
#   terraform init -backend-config="bucket=$(terraform -chdir=../bootstrap output -raw state_bucket_name)"
terraform {
  backend "s3" {
    key          = "prod/aws/network/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
  }
}
