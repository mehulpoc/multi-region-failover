mock_provider "aws" {}

run "inverted_switch_check_enforces_state_off_match" {
  command = plan

  variables {
    name                        = "acme-app1-dev-use1-app-switch"
    mode                        = "switch"
    bucket_regional_domain_name = "acme-app1-dev-usw2-switches.s3.us-west-2.amazonaws.com"
    object_key                  = "switch/app1/us-east-1"
  }

  assert {
    condition     = aws_route53_health_check.switch[0].invert_healthcheck == true
    error_message = "Switch health check MUST be inverted."
  }

  assert {
    condition     = aws_route53_health_check.switch[0].search_string == "STATE=OFF"
    error_message = "Switch health check MUST search for STATE=OFF."
  }

  assert {
    condition     = aws_route53_health_check.switch[0].type == "HTTPS_STR_MATCH"
    error_message = "Switch health check MUST be HTTPS_STR_MATCH."
  }
}

run "sentinel_check_is_non_inverted" {
  command = plan

  variables {
    name                        = "acme-app1-dev-usw2-sentinel"
    mode                        = "sentinel"
    bucket_regional_domain_name = "acme-app1-dev-usw2-switches.s3.us-west-2.amazonaws.com"
    object_key                  = "sentinel"
  }

  assert {
    condition     = aws_route53_health_check.sentinel[0].invert_healthcheck == false && aws_route53_health_check.sentinel[0].search_string == "SENTINEL=OK"
    error_message = "Sentinel check MUST be non-inverted SENTINEL=OK."
  }
}

run "calculated_check_requires_all_children_healthy" {
  command = plan

  variables {
    name                   = "acme-app1-dev-svc-booking-primary"
    mode                   = "calculated"
    child_health_check_ids = ["hc-app", "hc-svc-booking"]
  }

  assert {
    condition     = aws_route53_health_check.calculated[0].type == "CALCULATED" && aws_route53_health_check.calculated[0].child_health_threshold == 2
    error_message = "Calculated check MUST require both APP and service switches to be healthy."
  }
}
