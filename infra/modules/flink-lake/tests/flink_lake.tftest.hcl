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

run "standby_creates_flink_120_stopped_with_region_consumer_group" {
  command = plan

  variables {
    name_prefix                    = "acme-app1-dev-usw2"
    ssm_prefix                     = "/acme/app1/dev/us-west-2"
    vpc_id                         = "vpc-00000002"
    subnet_ids                     = ["subnet-10000001", "subnet-10000002"]
    msk_security_group_id          = "sg-10000001"
    msk_bootstrap_brokers_sasl_iam = "b-1.usw2.kafka:9098"
    msk_cluster_arn                = "arn:aws:kafka:us-west-2:111122223333:cluster/mock/1"
    kms_key_arn                    = "arn:aws:kms:us-west-2:111122223333:key/mrk-00000001"
    start_application              = false
  }

  assert {
    condition     = aws_kinesisanalyticsv2_application.booking_lake.runtime_environment == "FLINK-1_20"
    error_message = "Managed Flink MUST run FLINK-1_20 (Section 4.4)."
  }

  assert {
    condition     = aws_kinesisanalyticsv2_application.booking_lake.start_application == false
    error_message = "Standby Flink lake app MUST be created stopped (Section 1.5 & 4.4)."
  }
}
