mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
  mock_data "aws_region" {
    defaults = { name = "us-east-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

mock_provider "archive" {
  mock_data "archive_file" {
    defaults = {
      output_path         = "/tmp/mock-mem-repl.zip"
      output_base64sha256 = "47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="
    }
  }
}

run "creates_guardrail_vpce_ltm_replicator_and_t7_paging_alarm" {
  command = plan

  variables {
    name_prefix                  = "acme-app1-qa-use1"
    ssm_prefix                   = "/acme/app1/qa/us-east-1"
    vpc_id                       = "vpc-00000001"
    subnet_ids                   = ["subnet-00000001", "subnet-00000002"]
    kms_key_arn                  = "arn:aws:kms:us-east-1:111122223333:key/mrk-00000001"
    paging_topic_arn             = "arn:aws:sns:us-east-1:111122223333:acme-app1-qa-use1-paging"
    svc_api_log_group            = "/acme/app1/qa/svc-api"
    kb_source_dir                = "../../../ai/kb"
    memory_replicator_source_dir = "../../../lambdas/memory-replicator"
  }

  assert {
    condition     = aws_cloudwatch_log_metric_filter.bedrock_errors.log_group_name == "/acme/app1/qa/svc-api"
    error_message = "Bedrock error metric filter MUST attach to pre-created Layer 00 /svc-api log group."
  }

  assert {
    condition     = aws_ssm_parameter.bedrock_fault.value == "off"
    error_message = "T7 Bedrock fault injection flag MUST default to 'off'."
  }

  assert {
    condition     = aws_lambda_function.memory_replicator.runtime == "python3.13" && contains(aws_lambda_function.memory_replicator.architectures, "arm64")
    error_message = "memory-replicator Lambda MUST use Python 3.13 on arm64."
  }
}
