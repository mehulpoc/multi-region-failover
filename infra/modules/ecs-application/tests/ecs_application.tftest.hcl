mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "111122223333"
    }
  }
  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }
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

run "creates_six_arm64_services_with_circuit_breaker_and_capability_wiring" {
  command = plan

  variables {
    name_prefix                = "acme-app1-dev-use1"
    env_prefix                 = "acme-app1-dev"
    org                        = "acme"
    app_short                  = "app1"
    env                        = "dev"
    region_short               = "use1"
    ssm_prefix                 = "/acme/app1/dev/us-east-1"
    is_primary                 = true
    vpc_id                     = "vpc-00000001"
    public_subnet_ids          = ["subnet-10000001", "subnet-10000002"]
    private_subnet_ids         = ["subnet-00000001", "subnet-00000002"]
    kms_key_arn                = "arn:aws:kms:us-east-1:111122223333:key/mrk-00000001"
    certificate_arn            = "arn:aws:acm:us-east-1:111122223333:certificate/00000001"
    public_domain              = "dev.example.com"
    private_domain             = "hotel-booking.dev.internal"
    services                   = ["svc-api", "svc-availability", "svc-quote", "svc-tax", "svc-booking", "svc-worker"]
    primary_switch_bucket_name = "acme-app1-dev-usw2-switches-111122223333"
    standby_switch_bucket_name = "acme-app1-dev-use1-switches-111122223333"
    desired_count              = 2
    active_desired_count       = 2
    capability_wiring = {
      database = {
        "svc-booking" = {
          managed_policy_arns = ["arn:aws:iam::111122223333:policy/acme-app1-dev-use1-svc-booking-db-policy"]
          environment         = { DB_SCHEMA = "booking" }
          secrets             = { DB_CREDENTIALS_JSON = "arn:aws:secretsmanager:us-east-1:111122223333:secret:db/booking" }
        }
      }
      messaging = {
        "svc-booking" = {
          managed_policy_arns = ["arn:aws:iam::111122223333:policy/acme-app1-dev-use1-svc-booking-messaging-policy"]
          environment         = { BOOKING_EVENTS_TOPIC_ARN = "arn:aws:sns:us-east-1:111122223333:events" }
          secrets             = {}
        }
      }
    }
  }

  assert {
    condition     = length(aws_ecs_service.service) == 6
    error_message = "Expected all 6 microservices to be created."
  }

  assert {
    condition     = aws_ecs_service.service["svc-booking"].deployment_circuit_breaker[0].enable == true && aws_ecs_service.service["svc-booking"].deployment_circuit_breaker[0].rollback == true
    error_message = "ECS deployment circuit breaker with automatic rollback MUST be enabled (T1)."
  }

  assert {
    condition     = aws_ecs_task_definition.service["svc-api"].runtime_platform[0].cpu_architecture == "ARM64"
    error_message = "ECS tasks MUST target ARM64 architecture."
  }

  assert {
    condition     = length(aws_iam_role_policy_attachment.capability_wiring) == 2
    error_message = "Expected capability wiring managed policies to attach to svc-booking task role."
  }
}
