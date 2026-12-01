data "aws_caller_identity" "current" {}

locals {
  account_id    = data.aws_caller_identity.current.account_id
  force_destroy = !contains(["stage", "prod"], var.env)
  service_set   = toset(var.services)

  primary_ssm_prefix = "/${var.org}/${var.app_short}/${var.env}/${var.primary_region}"
  standby_ssm_prefix = "/${var.org}/${var.app_short}/${var.env}/${var.standby_region}"
}

# -----------------------------------------------------------------------------
# 1. Cross-Region S3 Switch Stores (Section 1.1)
#    - us-east-1 switches live in the us-west-2 bucket (standby control plane)
#    - us-west-2 switches live in the us-east-1 bucket
# -----------------------------------------------------------------------------

module "primary_switches_bucket" {
  source    = "../../modules/switch-store"
  providers = { aws = aws.standby }

  bucket_name           = "${var.env_prefix}-usw2-switches-${local.account_id}"
  app_short             = var.app_short
  target_region         = var.primary_region
  services              = var.services
  ssm_prefix            = local.standby_ssm_prefix
  seed_control_objects  = true
  initial_active_region = var.primary_region
  force_destroy         = local.force_destroy
}

module "standby_switches_bucket" {
  source    = "../../modules/switch-store"
  providers = { aws = aws.primary }

  bucket_name           = "${var.env_prefix}-use1-switches-${local.account_id}"
  app_short             = var.app_short
  target_region         = var.standby_region
  services              = var.services
  ssm_prefix            = local.primary_ssm_prefix
  seed_control_objects  = false
  initial_active_region = var.primary_region
  force_destroy         = local.force_destroy
}

# -----------------------------------------------------------------------------
# 2. Inverted S3 Switch Health Checks & Fail-Safe Sentinels
# -----------------------------------------------------------------------------

module "primary_app_switch_check" {
  source = "../../modules/r53-switch-check"

  name                        = "${var.env_prefix}-${var.primary_region}-app-switch"
  mode                        = "switch"
  bucket_regional_domain_name = module.primary_switches_bucket.bucket_regional_domain_name
  object_key                  = module.primary_switches_bucket.app_switch_key
}

module "primary_service_switch_check" {
  source   = "../../modules/r53-switch-check"
  for_each = local.service_set

  name                        = "${var.env_prefix}-${var.primary_region}-${each.key}-switch"
  mode                        = "switch"
  bucket_regional_domain_name = module.primary_switches_bucket.bucket_regional_domain_name
  object_key                  = module.primary_switches_bucket.service_switch_keys[each.key]
}

module "primary_bucket_sentinel" {
  source = "../../modules/r53-switch-check"

  name                        = "${var.env_prefix}-usw2-bucket-sentinel"
  mode                        = "sentinel"
  bucket_regional_domain_name = module.primary_switches_bucket.bucket_regional_domain_name
  object_key                  = module.primary_switches_bucket.sentinel_key
}

module "standby_app_switch_check" {
  source = "../../modules/r53-switch-check"

  name                        = "${var.env_prefix}-${var.standby_region}-app-switch"
  mode                        = "switch"
  bucket_regional_domain_name = module.standby_switches_bucket.bucket_regional_domain_name
  object_key                  = module.standby_switches_bucket.app_switch_key
}

module "standby_service_switch_check" {
  source   = "../../modules/r53-switch-check"
  for_each = local.service_set

  name                        = "${var.env_prefix}-${var.standby_region}-${each.key}-switch"
  mode                        = "switch"
  bucket_regional_domain_name = module.standby_switches_bucket.bucket_regional_domain_name
  object_key                  = module.standby_switches_bucket.service_switch_keys[each.key]
}

module "standby_bucket_sentinel" {
  source = "../../modules/r53-switch-check"

  name                        = "${var.env_prefix}-use1-bucket-sentinel"
  mode                        = "sentinel"
  bucket_regional_domain_name = module.standby_switches_bucket.bucket_regional_domain_name
  object_key                  = module.standby_switches_bucket.sentinel_key
}

# Sentinel readability alarms (Route 53 emits HealthCheckStatus in us-east-1;
# additionally, Phase 2 CloudWatch-alarm child lives in standby Region us-west-2).
resource "aws_cloudwatch_metric_alarm" "primary_bucket_sentinel_unreadable" {
  provider = aws.primary

  alarm_name          = "${var.env_prefix}-usw2-switch-bucket-sentinel-unreadable"
  alarm_description   = "Pages operators if the us-west-2 switch bucket sentinel becomes unreadable (inverted checks remain fail-safe healthy)."
  namespace           = "AWS/Route53"
  metric_name         = "HealthCheckStatus"
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = var.primary_paging_topic_arn != "" ? [var.primary_paging_topic_arn] : []

  dimensions = {
    HealthCheckId = module.primary_bucket_sentinel.health_check_id
  }
}

resource "aws_cloudwatch_metric_alarm" "standby_bucket_sentinel_unreadable" {
  provider = aws.primary

  alarm_name          = "${var.env_prefix}-use1-switch-bucket-sentinel-unreadable"
  alarm_description   = "Pages operators if the us-east-1 switch bucket sentinel becomes unreadable."
  namespace           = "AWS/Route53"
  metric_name         = "HealthCheckStatus"
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = var.primary_paging_topic_arn != "" ? [var.primary_paging_topic_arn] : []

  dimensions = {
    HealthCheckId = module.standby_bucket_sentinel.health_check_id
  }
}

# Phase 2 CW-alarm child health check (standby Region) for proving CW-alarm + S3 switch calculated health check
resource "aws_cloudwatch_metric_alarm" "phase2_drill_child" {
  provider = aws.standby

  alarm_name          = "${var.env_prefix}-phase2-cw-alarm-child"
  alarm_description   = "Phase 2 test-only CloudWatch alarm used as a child of alarm-probe calculated health check."
  namespace           = "${var.org}/${var.app_short}/${var.env}/Phase2"
  metric_name         = "SyntheticAlarmChild"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.standby_paging_topic_arn]
}

resource "aws_route53_health_check" "phase2_alarm_child" {
  type                            = "CLOUDWATCH_METRIC"
  cloudwatch_alarm_name           = aws_cloudwatch_metric_alarm.phase2_drill_child.alarm_name
  cloudwatch_alarm_region         = var.standby_region
  insufficient_data_health_status = "Healthy"

  tags = {
    Name = "${var.env_prefix}-phase2-alarm-child"
    Kind = "cw-alarm-child"
  }
}

# -----------------------------------------------------------------------------
# 3. Public & Private Route 53 Hosted Zones
# -----------------------------------------------------------------------------

resource "aws_route53_zone" "public" {
  name    = var.public_domain
  comment = "Public failover zone for ${var.env_prefix}"
}

resource "aws_route53_zone" "private" {
  name    = var.private_domain
  comment = "Private service-to-service failover zone for ${var.env_prefix}"

  vpc {
    vpc_id     = var.primary_vpc_id
    vpc_region = var.primary_region
  }

  vpc {
    vpc_id     = var.standby_vpc_id
    vpc_region = var.standby_region
  }
}

# -----------------------------------------------------------------------------
# 4. SSM Discovery of NLB/ALB Endpoints (only when enable_application_dns = true)
#    Breaks the Terragrunt 10-switches-dns <-> 40-application cycle cleanly.
# -----------------------------------------------------------------------------

data "aws_ssm_parameter" "primary_nlb_dns" {
  provider = aws.primary
  count    = var.enable_application_dns ? 1 : 0
  name     = "${local.primary_ssm_prefix}/application/nlb-dns-name"
}

data "aws_ssm_parameter" "primary_nlb_zone" {
  provider = aws.primary
  count    = var.enable_application_dns ? 1 : 0
  name     = "${local.primary_ssm_prefix}/application/nlb-zone-id"
}

data "aws_ssm_parameter" "primary_alb_dns" {
  provider = aws.primary
  count    = var.enable_application_dns ? 1 : 0
  name     = "${local.primary_ssm_prefix}/application/alb-dns-name"
}

data "aws_ssm_parameter" "primary_alb_zone" {
  provider = aws.primary
  count    = var.enable_application_dns ? 1 : 0
  name     = "${local.primary_ssm_prefix}/application/alb-zone-id"
}

data "aws_ssm_parameter" "standby_nlb_dns" {
  provider = aws.standby
  count    = var.enable_application_dns ? 1 : 0
  name     = "${local.standby_ssm_prefix}/application/nlb-dns-name"
}

data "aws_ssm_parameter" "standby_nlb_zone" {
  provider = aws.standby
  count    = var.enable_application_dns ? 1 : 0
  name     = "${local.standby_ssm_prefix}/application/nlb-zone-id"
}

data "aws_ssm_parameter" "standby_alb_dns" {
  provider = aws.standby
  count    = var.enable_application_dns ? 1 : 0
  name     = "${local.standby_ssm_prefix}/application/alb-dns-name"
}

data "aws_ssm_parameter" "standby_alb_zone" {
  provider = aws.standby
  count    = var.enable_application_dns ? 1 : 0
  name     = "${local.standby_ssm_prefix}/application/alb-zone-id"
}

# -----------------------------------------------------------------------------
# 5. Application & Phase 2 Failover DNS Records
# -----------------------------------------------------------------------------

module "application_dns" {
  source = "../../modules/application-dns"

  name_prefix                      = var.env_prefix
  public_zone_id                   = aws_route53_zone.public.zone_id
  private_zone_id                  = aws_route53_zone.private.zone_id
  public_domain                    = var.public_domain
  private_domain                   = var.private_domain
  services                         = var.services
  primary_app_switch_check_id      = module.primary_app_switch_check.health_check_id
  primary_service_switch_check_ids = { for k, m in module.primary_service_switch_check : k => m.health_check_id }
  standby_app_switch_check_id      = module.standby_app_switch_check.health_check_id
  standby_service_switch_check_ids = { for k, m in module.standby_service_switch_check : k => m.health_check_id }
  enable_phase2_probes             = true
  phase2_alarm_child_check_id      = aws_route53_health_check.phase2_alarm_child.id
  enable_application_dns           = var.enable_application_dns
  primary_nlb_dns_name             = var.enable_application_dns ? data.aws_ssm_parameter.primary_nlb_dns[0].value : null
  primary_nlb_zone_id              = var.enable_application_dns ? data.aws_ssm_parameter.primary_nlb_zone[0].value : null
  primary_alb_dns_name             = var.enable_application_dns ? data.aws_ssm_parameter.primary_alb_dns[0].value : null
  primary_alb_zone_id              = var.enable_application_dns ? data.aws_ssm_parameter.primary_alb_zone[0].value : null
  standby_nlb_dns_name             = var.enable_application_dns ? data.aws_ssm_parameter.standby_nlb_dns[0].value : null
  standby_nlb_zone_id              = var.enable_application_dns ? data.aws_ssm_parameter.standby_nlb_zone[0].value : null
  standby_alb_dns_name             = var.enable_application_dns ? data.aws_ssm_parameter.standby_alb_dns[0].value : null
  standby_alb_zone_id              = var.enable_application_dns ? data.aws_ssm_parameter.standby_alb_zone[0].value : null
}

# -----------------------------------------------------------------------------
# 6. SSM Contract Publications in Standby Control-Plane Region (Section 2.2)
# -----------------------------------------------------------------------------

resource "aws_ssm_parameter" "public_zone_id" {
  provider = aws.standby
  name     = "${local.standby_ssm_prefix}/dns/public-zone-id"
  type     = "String"
  value    = aws_route53_zone.public.zone_id
}

resource "aws_ssm_parameter" "private_zone_id" {
  provider = aws.standby
  name     = "${local.standby_ssm_prefix}/dns/private-zone-id"
  type     = "String"
  value    = aws_route53_zone.private.zone_id
}

resource "aws_ssm_parameter" "phase2_alarm_name" {
  provider = aws.standby
  name     = "${local.standby_ssm_prefix}/switches/phase2-alarm-name"
  type     = "String"
  value    = aws_cloudwatch_metric_alarm.phase2_drill_child.alarm_name
}
