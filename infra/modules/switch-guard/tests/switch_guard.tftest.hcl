mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

mock_provider "archive" {
  mock_data "archive_file" {
    defaults = {
      output_path         = "/tmp/mock-switch-guard.zip"
      output_base64sha256 = "47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="
    }
  }
}

run "creates_arm64_python313_readonly_switch_guard" {
  command = plan

  variables {
    name                     = "acme-app1-dev-usw2-switch-guard"
    source_dir               = "../../../lambdas/switch-guard"
    local_switch_bucket_name = "acme-app1-dev-usw2-switches-111122223333"
    local_switch_bucket_arn  = "arn:aws:s3:::acme-app1-dev-usw2-switches-111122223333"
    peer_switch_bucket_name  = "acme-app1-dev-use1-switches-111122223333"
    peer_switch_bucket_arn   = "arn:aws:s3:::acme-app1-dev-use1-switches-111122223333"
    local_bucket_region      = "us-west-2"
    peer_bucket_region       = "us-east-1"
    local_target_region      = "us-east-1"
    peer_target_region       = "us-west-2"
    paging_topic_arn         = "arn:aws:sns:us-west-2:111122223333:acme-app1-dev-usw2-paging"
  }

  assert {
    condition     = aws_lambda_function.this.runtime == "python3.13" && contains(aws_lambda_function.this.architectures, "arm64")
    error_message = "Switch-guard Lambda MUST use Python 3.13 on arm64."
  }

  assert {
    condition     = aws_s3_bucket_notification.switch_watch.lambda_function[0].filter_prefix == "switch/"
    error_message = "S3 notification MUST watch switch/ prefix directly without EventBridge."
  }
}
