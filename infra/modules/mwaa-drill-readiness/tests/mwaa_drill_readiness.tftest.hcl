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

run "creates_airflow_210_mwaa_with_readonly_switch_access" {
  command = plan

  variables {
    name_prefix               = "acme-app1-qa-usw2"
    vpc_id                    = "vpc-00000002"
    private_subnet_ids        = ["subnet-10000001", "subnet-10000002"]
    kms_key_arn               = "arn:aws:kms:us-west-2:111122223333:key/mrk-00000001"
    paging_topic_arn          = "arn:aws:sns:us-west-2:111122223333:acme-app1-qa-usw2-paging"
    primary_switch_bucket_arn = "arn:aws:s3:::acme-app1-qa-usw2-switches-111122223333"
    dags_source_dir           = "../../../airflow/dags"
  }

  assert {
    condition     = startswith(aws_mwaa_environment.this.airflow_version, "2.10")
    error_message = "MWAA environment MUST run Airflow 2.10 (Section 4.4)."
  }

  assert {
    condition     = aws_mwaa_environment.this.webserver_access_mode == "PRIVATE_ONLY"
    error_message = "MWAA webserver should remain PRIVATE_ONLY."
  }
}
