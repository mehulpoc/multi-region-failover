mock_provider "aws" {}

variables {
  name_prefix                 = "acme-app1-dev"
  public_zone_id              = "Z0000000000PUBLIC"
  private_zone_id             = "Z0000000000PRIVATE"
  public_domain               = "dev.example.com"
  private_domain              = "hotel-booking.dev.internal"
  services                    = ["svc-api", "svc-availability", "svc-quote", "svc-tax", "svc-booking", "svc-worker"]
  primary_app_switch_check_id = "hc-app-primary"
  standby_app_switch_check_id = "hc-app-standby"
  primary_service_switch_check_ids = {
    "svc-api"          = "hc-p-api"
    "svc-availability" = "hc-p-avail"
    "svc-quote"        = "hc-p-quote"
    "svc-tax"          = "hc-p-tax"
    "svc-booking"      = "hc-p-booking"
    "svc-worker"       = "hc-p-worker"
  }
  standby_service_switch_check_ids = {
    "svc-api"          = "hc-s-api"
    "svc-availability" = "hc-s-avail"
    "svc-quote"        = "hc-s-quote"
    "svc-tax"          = "hc-s-tax"
    "svc-booking"      = "hc-s-booking"
    "svc-worker"       = "hc-s-worker"
  }
}

run "phase2_creates_probes_and_six_calculated_checks" {
  command = plan

  variables {
    enable_phase2_probes        = true
    enable_application_dns      = false
    phase2_alarm_child_check_id = "hc-cw-alarm"
  }

  assert {
    condition     = length(module.primary_service_calc_check) == 6 && length(module.standby_service_calc_check) == 6
    error_message = "Expected 6 primary and 6 standby calculated health checks."
  }

  assert {
    condition     = length(module.phase2_public_app_probe) == 1 && length(module.phase2_alarm_probe) == 1
    error_message = "Expected Phase 2 APP and alarm-child probes."
  }

  assert {
    condition     = length(aws_route53_record.travel_cname) == 0
    error_message = "travel CNAME should not exist until enable_application_dns is true."
  }
}

run "application_dns_enabled_creates_public_private_and_direct_probes" {
  command = plan

  variables {
    enable_application_dns = true
    primary_nlb_dns_name   = "p-nlb.elb.us-east-1.amazonaws.com"
    primary_nlb_zone_id    = "Z111111NLB"
    primary_alb_dns_name   = "p-alb.us-east-1.elb.amazonaws.com"
    primary_alb_zone_id    = "Z111111ALB"
    standby_nlb_dns_name   = "s-nlb.elb.us-west-2.amazonaws.com"
    standby_nlb_zone_id    = "Z222222NLB"
    standby_alb_dns_name   = "s-alb.us-west-2.elb.amazonaws.com"
    standby_alb_zone_id    = "Z222222ALB"
  }

  assert {
    condition     = length(module.public_service_record) == 6 && length(module.private_service_record) == 6
    error_message = "Expected 6 public and 6 private failover service records."
  }

  assert {
    condition     = length(aws_route53_record.travel_cname) == 1
    error_message = "Expected travel CNAME when enable_application_dns is true."
  }

  assert {
    condition     = length(aws_route53_record.primary_direct_probe) == 6 && length(aws_route53_record.standby_direct_probe) == 6
    error_message = "Expected direct regional probe records for Synthetics canaries."
  }
}
