mock_provider "aws" {
  alias = "primary"

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

mock_provider "aws" {
  alias = "standby"

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

run "creates_two_way_kms_encrypted_s3_crr" {
  command = plan

  providers = {
    aws.primary = aws.primary
    aws.standby = aws.standby
  }

  variables {
    name_prefix         = "acme-app1-dev"
    primary_bucket_name = "acme-app1-dev-use1-docs-111122223333"
    standby_bucket_name = "acme-app1-dev-usw2-docs-111122223333"
    primary_kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/mrk-0000"
    standby_kms_key_arn = "arn:aws:kms:us-west-2:111122223333:key/mrk-0000"
    enable_rtc          = true
  }

  assert {
    condition     = aws_s3_bucket.primary.bucket == "acme-app1-dev-use1-docs-111122223333" && aws_s3_bucket.standby.bucket == "acme-app1-dev-usw2-docs-111122223333"
    error_message = "Expected both primary and standby buckets."
  }

  assert {
    condition     = aws_s3_bucket_public_access_block.primary.block_public_policy == true && aws_s3_bucket_public_access_block.standby.block_public_policy == true
    error_message = "Documents/ledger buckets must block all public access."
  }
}
