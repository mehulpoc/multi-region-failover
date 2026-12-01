mock_provider "aws" {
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

mock_provider "archive" {
  mock_data "archive_file" {
    defaults = {
      output_path         = "/tmp/mock-notices.zip"
      output_base64sha256 = "47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="
    }
  }
}

variables {
  name_prefix        = "acme-app1-dev-use1"
  ssm_prefix         = "/acme/app1/dev/us-east-1"
  source_dir         = "../../../lambdas/notices"
  kms_key_arn        = "arn:aws:kms:us-east-1:111122223333:key/mrk-00000001"
  paging_topic_arn   = "arn:aws:sns:us-east-1:111122223333:acme-app1-dev-use1-paging"
  ledger_bucket_name = "acme-app1-dev-use1-docs-111122223333"
  ledger_bucket_arn  = "arn:aws:s3:::acme-app1-dev-use1-docs-111122223333"
}

run "primary_enables_notices_esm_and_creates_t6_alarm" {
  command = plan

  variables {
    enable_notices_esm = true
  }

  assert {
    condition     = aws_lambda_event_source_mapping.notices_sqs.enabled == true
    error_message = "Primary Region MUST enable notices Lambda SQS trigger."
  }

  assert {
    condition     = aws_lambda_function.notices.runtime == "python3.13" && contains(aws_lambda_function.notices.architectures, "arm64")
    error_message = "Notices Lambda MUST run Python 3.13 on arm64."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.notices_queue_age.metric_name == "ApproximateAgeOfOldestMessage"
    error_message = "Expected T6 queue-age paging alarm on notices SQS queue."
  }
}

run "standby_disables_notices_esm_for_warm_standby" {
  command = plan

  variables {
    name_prefix        = "acme-app1-dev-usw2"
    ssm_prefix         = "/acme/app1/dev/us-west-2"
    enable_notices_esm = false
  }

  assert {
    condition     = aws_lambda_event_source_mapping.notices_sqs.enabled == false
    error_message = "Warm-standby Region MUST keep notices Lambda SQS trigger disabled until failover."
  }

  assert {
    condition     = aws_ssm_parameter.worker_sqs_fallback.value == "off"
    error_message = "SQS fallback parameter must default to 'off'."
  }
}
