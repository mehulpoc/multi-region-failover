mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "111122223333"
      arn        = "arn:aws:sts::111122223333:assumed-role/admin/test"
      user_id    = "AIDAEXAMPLE"
    }
  }

  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }

  mock_data "aws_region" {
    defaults = {
      name = "us-west-2"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

variables {
  org         = "acme"
  app         = "hotel-booking"
  app_short   = "app1"
  github_org  = "acme"
  github_repo = "multi-region-failover"
}

run "dev_creates_state_bucket_and_ten_team_roles" {
  command = plan

  variables {
    env                             = "dev"
    allow_main_branch_apply         = true
    state_force_destroy             = true
    state_noncurrent_retention_days = 7
  }

  assert {
    condition     = aws_s3_bucket.tfstate[0].bucket == "acme-app1-dev-tfstate-111122223333"
    error_message = "Expected S3 state bucket name to match naming convention."
  }

  assert {
    condition     = length(aws_iam_role.ci_plan) == 5 && length(aws_iam_role.ci_apply) == 5
    error_message = "Expected 5 plan roles and 5 apply roles (one pair per team)."
  }

  assert {
    condition     = aws_iam_role.ci_apply["booking"].name == "acme-app1-dev-ci-booking-apply"
    error_message = "Expected booking apply role naming convention."
  }

  assert {
    condition     = aws_iam_role.ci_apply["ai"].name == "acme-app1-dev-ci-ai-apply"
    error_message = "Expected ai apply role naming convention."
  }
}

run "prod_rejects_force_destroy" {
  command = plan

  variables {
    env                 = "prod"
    state_force_destroy = true
  }

  expect_failures = [
    var.state_force_destroy,
  ]
}

run "hcp_backend_skips_s3_state_bucket" {
  command = plan

  variables {
    env               = "stage"
    iac_state_backend = "hcp-terraform"
  }

  assert {
    condition     = length(aws_s3_bucket.tfstate) == 0
    error_message = "Expected no S3 state bucket when iac_state_backend is hcp-terraform."
  }

  assert {
    condition     = length(aws_iam_role.ci_apply) == 5
    error_message = "Expected OIDC team roles to still be created for hcp-terraform mode."
  }
}
