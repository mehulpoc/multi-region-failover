mock_provider "aws" {}
mock_provider "aws" {
  alias = "primary"
}
mock_provider "aws" {
  alias = "standby"
}
mock_provider "temporalcloud" {}

run "creates_multi_region_namespace_with_standby_workers_suspended" {
  command = plan

  variables {
    org        = "acme"
    app_short  = "app1"
    env        = "qa"
    env_prefix = "acme-app1-qa"
    enabled    = true
  }

  assert {
    condition     = length(temporalcloud_namespace.this) == 1
    error_message = "Expected Temporal Cloud multi-region namespace when enabled = true."
  }

  assert {
    condition     = contains(temporalcloud_namespace.this[0].regions, "aws-us-east-1") && contains(temporalcloud_namespace.this[0].regions, "aws-us-west-2")
    error_message = "Temporal Cloud namespace MUST replicate across aws-us-east-1 and aws-us-west-2."
  }

  assert {
    condition     = aws_ssm_parameter.primary_workers_temporal[0].value == "on" && aws_ssm_parameter.standby_workers_temporal[0].value == "off"
    error_message = "Primary Temporal workers must start 'on' and warm-standby workers 'off' (suspendPolling)."
  }
}

run "disabled_creates_no_resources" {
  command = plan

  variables {
    org        = "acme"
    app_short  = "app1"
    env        = "dev"
    env_prefix = "acme-app1-dev"
    enabled    = false
  }

  assert {
    condition     = length(temporalcloud_namespace.this) == 0 && length(aws_ssm_parameter.standby_workers_temporal) == 0
    error_message = "Expected zero Temporal resources when enabled = false."
  }
}
