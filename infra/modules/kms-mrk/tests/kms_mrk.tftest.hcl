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
}

run "creates_primary_mrk" {
  command = plan

  variables {
    alias_name  = "acme-app1-dev"
    description = "Primary multi-Region key"
    is_primary  = true
  }

  assert {
    condition     = length(aws_kms_key.primary) == 1 && aws_kms_key.primary[0].multi_region == true
    error_message = "Expected primary key with multi_region = true."
  }

  assert {
    condition     = length(aws_kms_replica_key.replica) == 0
    error_message = "Expected no replica key when is_primary is true."
  }
}

run "creates_replica_mrk" {
  command = plan

  variables {
    alias_name      = "acme-app1-dev"
    description     = "Standby multi-Region key"
    is_primary      = false
    primary_key_arn = "arn:aws:kms:us-east-1:111122223333:key/mrk-1234567890abcdef"
  }

  assert {
    condition     = length(aws_kms_replica_key.replica) == 1 && length(aws_kms_key.primary) == 0
    error_message = "Expected replica key when is_primary is false."
  }
}
