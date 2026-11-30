locals {
  service_set = toset(var.services)
}

# -----------------------------------------------------------------------------
# Per-Service CALCULATED Health Checks (Section 1.1):
#   Each microservice's primary health check combines BOTH the APP switch AND
#   that service's switch (threshold = 2) so flipping either moves that service.
# -----------------------------------------------------------------------------

module "primary_service_calc_check" {
  source   = "../r53-switch-check"
  for_each = local.service_set

  name = "${var.name_prefix}-${each.key}-primary-calc"
  mode = "calculated"
  child_health_check_ids = [
    var.primary_app_switch_check_id,
    var.primary_service_switch_check_ids[each.key],
  ]
}

module "standby_service_calc_check" {
  source   = "../r53-switch-check"
  for_each = local.service_set

  name = "${var.name_prefix}-${each.key}-standby-calc"
  mode = "calculated"
  child_health_check_ids = [
    var.standby_app_switch_check_id,
    var.standby_service_switch_check_ids[each.key],
  ]
}

# Optional Phase 2 calculated check combining APP switch + CloudWatch alarm child
module "phase2_alarm_calc_check" {
  source = "../r53-switch-check"
  count  = var.enable_phase2_probes && var.phase2_alarm_child_check_id != null ? 1 : 0

  name = "${var.name_prefix}-phase2-alarm-calc"
  mode = "calculated"
  child_health_check_ids = [
    var.primary_app_switch_check_id,
    var.phase2_alarm_child_check_id,
  ]
}

# -----------------------------------------------------------------------------
# Phase 2 Verification Probe Records (Public + Private, TXT TTL=10s)
# -----------------------------------------------------------------------------

module "phase2_public_app_probe" {
  source = "../r53-failover-record"
  count  = var.enable_phase2_probes ? 1 : 0

  zone_id                   = var.public_zone_id
  name                      = "probe.${var.public_domain}"
  record_type               = "TXT"
  use_alias                 = false
  ttl                       = 10
  primary_health_check_id   = var.primary_app_switch_check_id
  secondary_health_check_id = var.standby_app_switch_check_id
  primary_records           = ["\"region=us-east-1;scope=app\""]
  secondary_records         = ["\"region=us-west-2;scope=app\""]
}

module "phase2_private_app_probe" {
  source = "../r53-failover-record"
  count  = var.enable_phase2_probes ? 1 : 0

  zone_id                   = var.private_zone_id
  name                      = "probe.${var.private_domain}"
  record_type               = "TXT"
  use_alias                 = false
  ttl                       = 10
  primary_health_check_id   = var.primary_app_switch_check_id
  secondary_health_check_id = var.standby_app_switch_check_id
  primary_records           = ["\"region=us-east-1;scope=app\""]
  secondary_records         = ["\"region=us-west-2;scope=app\""]
}

module "phase2_public_service_probe" {
  source   = "../r53-failover-record"
  for_each = var.enable_phase2_probes ? local.service_set : toset([])

  zone_id                   = var.public_zone_id
  name                      = "${each.key}-probe.${var.public_domain}"
  record_type               = "TXT"
  use_alias                 = false
  ttl                       = 10
  primary_health_check_id   = module.primary_service_calc_check[each.key].health_check_id
  secondary_health_check_id = module.standby_service_calc_check[each.key].health_check_id
  primary_records           = ["\"region=us-east-1;service=${each.key}\""]
  secondary_records         = ["\"region=us-west-2;service=${each.key}\""]
}

module "phase2_alarm_probe" {
  source = "../r53-failover-record"
  count  = var.enable_phase2_probes && var.phase2_alarm_child_check_id != null ? 1 : 0

  zone_id                   = var.public_zone_id
  name                      = "alarm-probe.${var.public_domain}"
  record_type               = "TXT"
  use_alias                 = false
  ttl                       = 10
  primary_health_check_id   = module.phase2_alarm_calc_check[0].health_check_id
  secondary_health_check_id = var.standby_app_switch_check_id
  primary_records           = ["\"region=us-east-1;scope=alarm-child\""]
  secondary_records         = ["\"region=us-west-2;scope=alarm-child\""]
}

# -----------------------------------------------------------------------------
# Application Failover Records (enabled once 40-application is deployed)
# -----------------------------------------------------------------------------

module "public_service_record" {
  source   = "../r53-failover-record"
  for_each = var.enable_application_dns ? local.service_set : toset([])

  zone_id                   = var.public_zone_id
  name                      = "${each.key}.${var.public_domain}"
  record_type               = "A"
  use_alias                 = true
  primary_health_check_id   = module.primary_service_calc_check[each.key].health_check_id
  secondary_health_check_id = module.standby_service_calc_check[each.key].health_check_id
  primary_alias_name        = var.primary_nlb_dns_name
  primary_alias_zone_id     = var.primary_nlb_zone_id
  secondary_alias_name      = var.standby_nlb_dns_name
  secondary_alias_zone_id   = var.standby_nlb_zone_id
}

module "private_service_record" {
  source   = "../r53-failover-record"
  for_each = var.enable_application_dns ? local.service_set : toset([])

  zone_id                   = var.private_zone_id
  name                      = "${each.key}.${var.private_domain}"
  record_type               = "A"
  use_alias                 = true
  primary_health_check_id   = module.primary_service_calc_check[each.key].health_check_id
  secondary_health_check_id = module.standby_service_calc_check[each.key].health_check_id
  primary_alias_name        = var.primary_alb_dns_name
  primary_alias_zone_id     = var.primary_alb_zone_id
  secondary_alias_name      = var.standby_alb_dns_name
  secondary_alias_zone_id   = var.standby_alb_zone_id
}

# User-facing booking UI CNAME: https://travel.<env-domain> -> svc-api.<env-domain>
resource "aws_route53_record" "travel_cname" {
  count = var.enable_application_dns ? 1 : 0

  zone_id = var.public_zone_id
  name    = "travel.${var.public_domain}"
  type    = "CNAME"
  ttl     = 60
  records = ["svc-api.${var.public_domain}"]
}

# Direct regional probe endpoints for Synthetics canaries S1/S2/Self (bypass failover steering)
resource "aws_route53_record" "primary_direct_probe" {
  for_each = var.enable_application_dns ? local.service_set : toset([])

  zone_id = var.public_zone_id
  name    = "${each.key}.use1-probe.${var.public_domain}"
  type    = "A"

  alias {
    name                   = var.primary_nlb_dns_name
    zone_id                = var.primary_nlb_zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "standby_direct_probe" {
  for_each = var.enable_application_dns ? local.service_set : toset([])

  zone_id = var.public_zone_id
  name    = "${each.key}.usw2-probe.${var.public_domain}"
  type    = "A"

  alias {
    name                   = var.standby_nlb_dns_name
    zone_id                = var.standby_nlb_zone_id
    evaluate_target_health = false
  }
}
