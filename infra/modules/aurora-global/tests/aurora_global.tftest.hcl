mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "111122223333"
    }
  }
  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }
  mock_data "aws_region" {
    defaults = {
      name = "us-east-1"
    }
  }
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
  mock_data "aws_secretsmanager_random_password" {
    defaults = {
      random_password = "MockSecurePassword1234567890abcd"
    }
  }
}

mock_provider "archive" {
  mock_data "archive_file" {
    defaults = {
      output_path         = "/tmp/mock-db-bootstrap.zip"
      output_base64sha256 = "47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="
    }
  }
}

variables {
  env_prefix                = "acme-app1-dev"
  org                       = "acme"
  app_short                 = "app1"
  env                       = "dev"
  global_cluster_identifier = "acme-app1-dev-global"
  vpc_id                    = "vpc-00000001"
  subnet_ids                = ["subnet-00000001", "subnet-00000002"]
  kms_key_arn               = "arn:aws:kms:us-east-1:111122223333:key/mrk-00000001"
}

run "primary_creates_global_cluster_secrets_and_wiring" {
  command = plan

  variables {
    name_prefix             = "acme-app1-dev-use1"
    ssm_prefix              = "/acme/app1/dev/us-east-1"
    is_primary              = true
    peer_region             = "us-west-2"
    enable_write_forwarding = false
    min_acu                 = 0.5
    max_acu                 = 2
  }

  assert {
    condition     = length(aws_rds_global_cluster.this) == 1
    error_message = "Primary Region MUST create aws_rds_global_cluster."
  }

  assert {
    condition     = aws_rds_cluster.this.enable_global_write_forwarding == false
    error_message = "Primary cluster should not enable write forwarding."
  }

  assert {
    condition     = length(aws_secretsmanager_secret.db_user) == 5
    error_message = "Expected 5 DB secrets (availability, quote, tax, booking, runbook)."
  }

  assert {
    condition     = length(aws_iam_policy.service_db) == 4
    error_message = "Expected 4 per-service managed DB IAM policies for decoupled wiring."
  }
}

run "standby_joins_global_cluster_with_write_forwarding" {
  command = plan

  variables {
    name_prefix             = "acme-app1-dev-usw2"
    ssm_prefix              = "/acme/app1/dev/us-west-2"
    is_primary              = false
    enable_write_forwarding = true
    min_acu                 = 0.5
    max_acu                 = 2
  }

  assert {
    condition     = length(aws_rds_global_cluster.this) == 0
    error_message = "Standby Region MUST join existing global cluster, not create one."
  }

  assert {
    condition     = aws_rds_cluster.this.enable_global_write_forwarding == true
    error_message = "Warm-standby cluster MUST enable global write forwarding for single-service failover."
  }

  assert {
    condition     = aws_ssm_parameter.write_path.value == "proxy"
    error_message = "Default DB write path SSM parameter should initialize to 'proxy'."
  }
}
