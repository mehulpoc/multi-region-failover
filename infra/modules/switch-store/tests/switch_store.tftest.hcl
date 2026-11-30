mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

run "creates_cross_region_switch_bucket_and_seeds_all_switches" {
  command = plan

  variables {
    bucket_name          = "acme-app1-dev-usw2-switches-111122223333"
    app_short            = "app1"
    target_region        = "us-east-1"
    services             = ["svc-api", "svc-availability", "svc-quote", "svc-tax", "svc-booking", "svc-worker"]
    ssm_prefix           = "/acme/app1/dev/us-west-2"
    seed_control_objects = true
  }

  assert {
    condition     = aws_s3_object.app_switch.key == "switch/app1/us-east-1"
    error_message = "Expected APP switch key switch/app1/us-east-1."
  }

  assert {
    condition     = length(aws_s3_object.service_switch) == 6
    error_message = "Expected 6 microservice switch objects."
  }

  assert {
    condition     = aws_s3_object.sentinel.content == "SENTINEL=OK"
    error_message = "Expected sentinel object content SENTINEL=OK."
  }

  assert {
    condition     = length(aws_s3_object.latch) == 1 && length(aws_s3_object.active_region) == 1
    error_message = "Expected latch and active-region objects when seed_control_objects is true."
  }
}
