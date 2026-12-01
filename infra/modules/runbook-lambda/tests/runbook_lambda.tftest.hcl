mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

mock_provider "archive" {
  mock_data "archive_file" {
    defaults = {
      output_path         = "/tmp/mock-runbook.zip"
      output_base64sha256 = "47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="
    }
  }
}

run "creates_arm64_python313_failover_and_failback_with_static_stability_iam" {
  command = plan

  variables {
    org                        = "acme"
    app_short                  = "app1"
    env                        = "dev"
    env_prefix                 = "acme-app1-dev"
    ssm_prefix                 = "/acme/app1/dev/us-west-2"
    source_dir                 = "../../../lambdas/runbook"
    kms_key_arn                = "arn:aws:kms:us-west-2:111122223333:key/mrk-00000001"
    paging_topic_arn           = "arn:aws:sns:us-west-2:111122223333:acme-app1-dev-usw2-paging"
    primary_switch_bucket_name = "acme-app1-dev-usw2-switches-111122223333"
    primary_switch_bucket_arn  = "arn:aws:s3:::acme-app1-dev-usw2-switches-111122223333"
    global_cluster_id          = "acme-app1-dev-aurora-global"
    standby_db_cluster_arn     = "arn:aws:rds:us-west-2:111122223333:cluster:acme-app1-dev-usw2-aurora"
    standby_rds_proxy_endpoint = "proxy.us-west-2.rds.amazonaws.com"
    notices_esm_uuid           = "00000000-0000-0000-0000-000000000000"
    ecs_cluster_name           = "acme-app1-dev-usw2-cluster"
    ecs_active_desired         = 2
    ecs_standby_desired        = 1
    services                   = ["svc-api", "svc-availability", "svc-quote", "svc-tax", "svc-booking", "svc-worker"]
    auto_failover_armed        = false
  }

  assert {
    condition     = aws_lambda_function.failover.runtime == "python3.13" && contains(aws_lambda_function.failover.architectures, "arm64")
    error_message = "Failover Lambda MUST run Python 3.13 on arm64."
  }

  assert {
    condition     = aws_lambda_function.failback.handler == "failback.lambda_handler"
    error_message = "Failback Lambda must use failback.lambda_handler."
  }

  assert {
    condition     = aws_lambda_permission.allow_cloudwatch_alarm.principal == "lambda.alarms.cloudwatch.amazonaws.com"
    error_message = "CloudWatch composite alarm MUST invoke failover Lambda directly (no EventBridge)."
  }

  assert {
    condition     = aws_ssm_parameter.auto_failover.value == "false"
    error_message = "Dev auto-failover kill switch MUST default to false."
  }
}
