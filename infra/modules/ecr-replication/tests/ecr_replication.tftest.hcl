mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "111122223333"
    }
  }
}

run "creates_immutable_repos_with_replication" {
  command = plan

  variables {
    prefix              = "acme-app1-dev"
    repositories        = ["svc-api", "svc-booking", "booking-agent"]
    kms_key_arn         = "arn:aws:kms:us-east-1:111122223333:key/mrk-0000"
    replicate_to_region = "us-west-2"
  }

  assert {
    condition     = length(aws_ecr_repository.this) == 3
    error_message = "Expected 3 immutable ECR repositories."
  }

  assert {
    condition     = aws_ecr_repository.this["svc-api"].image_tag_mutability == "IMMUTABLE"
    error_message = "Expected IMMUTABLE image tags."
  }

  assert {
    condition     = length(aws_ecr_replication_configuration.this) == 1
    error_message = "Expected ECR replication configuration when replicate_to_region is set."
  }
}
