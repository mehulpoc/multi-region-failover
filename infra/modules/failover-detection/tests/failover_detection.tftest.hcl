mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
  mock_data "aws_region" {
    defaults = { name = "us-west-2" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

mock_provider "archive" {
  mock_data "archive_file" {
    defaults = {
      output_path         = "/tmp/mock-canary.zip"
      output_base64sha256 = "47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="
    }
  }
}

run "creates_2_of_3_composite_alarm_with_direct_lambda_action" {
  command = plan

  variables {
    org                 = "acme"
    app_short           = "app1"
    env                 = "dev"
    env_prefix          = "acme-app1-dev"
    public_domain       = "dev.example.com"
    canary_source_dir   = "../../../canaries/probe"
    services            = ["svc-api", "svc-availability", "svc-quote", "svc-tax", "svc-booking", "svc-worker"]
    kms_key_arn         = "arn:aws:kms:us-west-2:111122223333:key/mrk-00000001"
    paging_topic_arn    = "arn:aws:sns:us-west-2:111122223333:acme-app1-dev-usw2-paging"
    failover_lambda_arn = "arn:aws:lambda:us-west-2:111122223333:function:acme-app1-dev-failover"
  }

  assert {
    condition     = contains(aws_cloudwatch_composite_alarm.region_impaired.alarm_actions, var.failover_lambda_arn)
    error_message = "Composite alarm MUST directly invoke the standby failover Lambda."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.s1.treat_missing_data == "notBreaching" && aws_cloudwatch_metric_alarm.s2.treat_missing_data == "notBreaching"
    error_message = "Detection alarms MUST treat missing data as notBreaching so telemetry gaps never trigger failover."
  }

  assert {
    condition     = length(aws_cloudwatch_metric_alarm.canary_silent) == 3
    error_message = "Expected separate *-silent paging alarms for all 3 Synthetics canaries."
  }
}
