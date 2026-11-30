mock_provider "aws" {}

run "alias_failover_pair_enforces_evaluate_target_health_false" {
  command = plan

  variables {
    zone_id                   = "Z0000000000PUBLIC"
    name                      = "svc-api.dev.example.com"
    record_type               = "A"
    use_alias                 = true
    primary_health_check_id   = "hc-primary-calc"
    secondary_health_check_id = "hc-secondary-calc"
    primary_alias_name        = "primary-nlb.elb.us-east-1.amazonaws.com"
    primary_alias_zone_id     = "Z1111111111NLB"
    secondary_alias_name      = "standby-nlb.elb.us-west-2.amazonaws.com"
    secondary_alias_zone_id   = "Z2222222222NLB"
  }

  assert {
    condition     = aws_route53_record.primary.failover_routing_policy[0].type == "PRIMARY"
    error_message = "Expected PRIMARY failover routing policy."
  }

  assert {
    condition     = aws_route53_record.secondary.failover_routing_policy[0].type == "SECONDARY"
    error_message = "Expected SECONDARY failover routing policy."
  }

  assert {
    condition     = aws_route53_record.primary.alias[0].evaluate_target_health == false && aws_route53_record.secondary.alias[0].evaluate_target_health == false
    error_message = "evaluate_target_health MUST be false on both PRIMARY and SECONDARY records."
  }
}

run "non_alias_phase2_probe_pair" {
  command = plan

  variables {
    zone_id                 = "Z0000000000PUBLIC"
    name                    = "probe.dev.example.com"
    record_type             = "TXT"
    use_alias               = false
    ttl                     = 10
    primary_health_check_id = "hc-app-primary"
    primary_records         = ["\"region=us-east-1\""]
    secondary_records       = ["\"region=us-west-2\""]
  }

  assert {
    condition     = aws_route53_record.primary.ttl == 10 && aws_route53_record.secondary.ttl == 10
    error_message = "Expected 10s TTL on Phase 2 probe records."
  }
}
