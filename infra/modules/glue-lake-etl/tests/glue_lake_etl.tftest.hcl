mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

run "creates_glue_50_job_with_native_scheduled_trigger_paused_in_standby" {
  command = plan

  variables {
    name_prefix        = "acme-app1-dev-usw2"
    ssm_prefix         = "/acme/app1/dev/us-west-2"
    lake_bucket_name   = "acme-app1-dev-usw2-lake-111122223333"
    lake_bucket_arn    = "arn:aws:s3:::acme-app1-dev-usw2-lake-111122223333"
    glue_database_name = "acme_app1_dev_usw2_lake"
    kms_key_arn        = "arn:aws:kms:us-west-2:111122223333:key/mrk-00000001"
    script_source_path = "../../../glue/booking-daily/booking_daily.py"
    enable_schedule    = false
  }

  assert {
    condition     = aws_glue_job.booking_daily.glue_version == "5.0"
    error_message = "Curated ETL MUST run Glue 5.0."
  }

  assert {
    condition     = aws_glue_trigger.booking_daily_schedule.type == "SCHEDULED" && aws_glue_trigger.booking_daily_schedule.enabled == false
    error_message = "Glue trigger MUST be native SCHEDULED (no EventBridge) and paused in warm standby."
  }
}
