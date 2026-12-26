# Offline unit tests (mock provider — no AWS credentials needed).
#   terraform -chdir=modules/network/aws init -backend=false && terraform -chdir=modules/network/aws test

mock_provider "aws" {
  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

variables {
  cluster_name         = "test"
  vpc_cidr             = "10.20.0.0/16"
  availability_zones   = ["us-east-1a", "us-east-1b", "us-east-1c"]
  public_subnet_cidrs  = ["10.20.0.0/24", "10.20.1.0/24", "10.20.2.0/24"]
  private_subnet_cidrs = ["10.20.16.0/20", "10.20.32.0/20", "10.20.48.0/20"]
}

run "prod_profile_is_ha_and_private" {
  command = plan

  variables {
    single_nat_gateway   = false
    enable_vpc_endpoints = true
    enable_flow_logs     = true
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 3 && length(aws_route_table.private) == 3
    error_message = "Expected one NAT gateway and private route table per AZ."
  }

  assert {
    condition     = alltrue([for s in aws_subnet.public : s.map_public_ip_on_launch == false])
    error_message = "Public subnets must not auto-assign public IPs."
  }

  assert {
    condition     = contains(keys(aws_vpc_endpoint.interface), "ecr.dkr") && contains(keys(aws_vpc_endpoint.interface), "ssm")
    error_message = "ECR and SSM interface endpoints are required."
  }

  assert {
    condition     = aws_vpc_endpoint.interface["sts"].service_name == "com.amazonaws.us-east-1.sts"
    error_message = "Endpoint service names must be region-qualified."
  }

  assert {
    condition     = length(aws_vpc_endpoint.s3) == 1 && length(aws_flow_log.this) == 1
    error_message = "S3 gateway endpoint and flow logs must be enabled."
  }
}

run "dev_profile_is_cheap" {
  command = plan

  variables {
    single_nat_gateway = true
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 1 && length(aws_vpc_endpoint.interface) == 0 && length(aws_flow_log.this) == 0
    error_message = "Defaults must stay low-cost: single NAT, no endpoints, no flow logs."
  }
}

run "rejects_mismatched_subnet_count" {
  command = plan

  variables {
    private_subnet_cidrs = ["10.20.16.0/20"]
  }

  expect_failures = [var.private_subnet_cidrs]
}
