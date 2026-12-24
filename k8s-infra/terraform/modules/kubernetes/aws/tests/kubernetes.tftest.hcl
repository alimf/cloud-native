# Offline unit tests (mock providers — no AWS credentials needed).

mock_provider "aws" {
  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "111111111111"
    }
  }

  mock_data "aws_ami" {
    defaults = {
      id = "ami-0123456789abcdef0"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  mock_resource "aws_s3_bucket" {
    defaults = {
      arn = "arn:aws:s3:::prod-k8s-etcd-backup"
    }
  }

  mock_resource "aws_iam_instance_profile" {
    defaults = {
      arn = "arn:aws:iam::111111111111:instance-profile/test"
    }
  }
}

mock_provider "null" {}

variables {
  cluster_name             = "prod-k8s"
  vpc_id                   = "vpc-123"
  private_subnet_ids       = ["subnet-a", "subnet-b", "subnet-c"]
  api_server_allowed_cidrs = ["10.20.0.0/16"]
  ingress_allowed_cidrs    = ["10.20.0.0/16"]
  nodeport_allowed_cidrs   = ["10.20.0.0/16"]
}

run "prod_defaults_are_private_and_hardened" {
  command = plan

  assert {
    condition     = aws_lb.api_server.internal && aws_lb.api_server.enable_cross_zone_load_balancing
    error_message = "API NLB must be internal and cross-zone (single CP lives in one AZ)."
  }

  assert {
    condition     = aws_lb_target_group.api_server.preserve_client_ip == "false"
    error_message = "API target group must not preserve client IP (NLB hairpin from the CP)."
  }

  assert {
    condition     = aws_instance.control_plane[0].metadata_options[0].http_tokens == "required"
    error_message = "Control plane must require IMDSv2."
  }

  assert {
    condition     = aws_launch_template.worker.metadata_options[0].http_tokens == "required"
    error_message = "Workers must require IMDSv2."
  }

  assert {
    condition     = aws_instance.control_plane[0].root_block_device[0].encrypted && aws_launch_template.worker.block_device_mappings[0].ebs[0].encrypted == "true"
    error_message = "All node volumes must be encrypted."
  }

  assert {
    condition     = length(aws_lb.ingress) == 1 && aws_lb.ingress[0].internal
    error_message = "Ingress NLB must exist and be internal."
  }

  assert {
    condition     = toset([for tg in aws_lb_target_group.ingress : tg.port]) == toset([30080, 30443])
    error_message = "Ingress target groups must point at the fixed ingress NodePorts."
  }

  assert {
    condition     = length(aws_s3_bucket.etcd_backup) == 1
    error_message = "etcd backups are on by default."
  }

  assert {
    condition = contains([for st in data.aws_iam_policy_document.worker.statement : st.sid], "GetJoinCommand") && alltrue([
      for st in data.aws_iam_policy_document.worker.statement :
      alltrue([for r in st.resources : !strcontains(r, "secrets-encryption-key") && !endswith(r, "/*")])
      if st.sid == "GetJoinCommand"
    ])
    error_message = "Workers may read only the join command, never the encryption key."
  }
}

run "external_secrets_read_is_scoped" {
  command = plan

  variables {
    enable_external_secrets = true
  }

  assert {
    condition = alltrue([
      for st in data.aws_iam_policy_document.worker.statement :
      alltrue([for r in st.resources : endswith(r, ":parameter/k8s/prod-k8s/external-secrets/*")])
      if st.sid == "ExternalSecretsParameterStore"
    ]) && contains([for st in data.aws_iam_policy_document.worker.statement : st.sid], "ExternalSecretsParameterStore")
    error_message = "ESO may read only /k8s/<cluster>/external-secrets/* in SSM (never the encryption key or join command)."
  }

  assert {
    condition = alltrue([
      for st in data.aws_iam_policy_document.worker.statement :
      alltrue([for r in st.resources : endswith(r, ":secret:prod-k8s/external-secrets/*")])
      if st.sid == "ExternalSecretsSecretsManager"
    ]) && contains([for st in data.aws_iam_policy_document.worker.statement : st.sid], "ExternalSecretsSecretsManager")
    error_message = "ESO may read only <cluster>/external-secrets/* in Secrets Manager."
  }

  assert {
    condition = alltrue(flatten([
      for st in data.aws_iam_policy_document.worker.statement :
      [for a in st.actions : !can(regex("^(ssm:Put|ssm:Delete|secretsmanager:(Put|Create|Delete|Update))", a))]
      if startswith(st.sid, "ExternalSecrets")
    ]))
    error_message = "ESO access must be read-only."
  }
}

run "external_secrets_off_by_default" {
  command = plan

  assert {
    condition     = !anytrue([for st in data.aws_iam_policy_document.worker.statement : startswith(st.sid, "ExternalSecrets")])
    error_message = "ESO permissions must be opt-in."
  }
}

run "dev_profile_public_api" {
  command = plan

  variables {
    api_server_internal      = false
    public_subnet_ids        = ["subnet-pa", "subnet-pb"]
    api_server_allowed_cidrs = ["0.0.0.0/0"]
    enable_etcd_backup       = false
  }

  assert {
    condition     = !aws_lb.api_server.internal && toset(aws_lb.api_server.subnets) == toset(["subnet-pa", "subnet-pb"])
    error_message = "Dev API NLB should be internet-facing in public subnets."
  }

  assert {
    condition     = length(aws_s3_bucket.etcd_backup) == 0
    error_message = "Backup bucket must not be created when disabled."
  }
}

run "rejects_open_nodeports" {
  command = plan

  variables {
    nodeport_allowed_cidrs = ["0.0.0.0/0"]
  }

  expect_failures = [var.nodeport_allowed_cidrs]
}

run "rejects_ha_until_supported" {
  command = plan

  variables {
    control_plane_count = 3
  }

  expect_failures = [var.control_plane_count]
}
