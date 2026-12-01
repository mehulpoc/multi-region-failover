data "aws_secretsmanager_secret" "stripe" {
  count = var.payments.enabled ? 1 : 0
  name  = coalesce(var.payments.secret_name, "${var.org}/${var.app_short}/${var.env}/stripe")
}

data "aws_secretsmanager_secret" "temporal" {
  count = var.temporal.enabled ? 1 : 0
  name  = coalesce(var.temporal.secret_name, "${var.org}/${var.app_short}/${var.env}/temporal")
}

module "certificate" {
  source = "../../modules/acm-certificate"

  domain_name    = var.public_domain
  hosted_zone_id = var.public_zone_id
}

module "ecs_application" {
  source = "../../modules/ecs-application"

  name_prefix                = var.name_prefix
  env_prefix                 = var.env_prefix
  org                        = var.org
  app_short                  = var.app_short
  env                        = var.env
  region_short               = var.region_short
  ssm_prefix                 = var.ssm_prefix
  is_primary                 = var.is_primary
  vpc_id                     = var.vpc_id
  public_subnet_ids          = var.public_subnet_ids
  private_subnet_ids         = var.private_subnet_ids
  kms_key_arn                = var.kms_key_arn
  certificate_arn            = module.certificate.certificate_arn
  public_domain              = var.public_domain
  private_domain             = var.private_domain
  services                   = var.services
  ecr_repository_urls        = var.ecr_repository_urls
  image_tag                  = var.image_tag
  service_log_group_names    = var.service_log_group_names
  desired_count              = var.desired_count
  active_desired_count       = var.active_desired_count
  primary_switch_bucket_name = var.primary_switch_bucket_name
  standby_switch_bucket_name = var.standby_switch_bucket_name
  capability_wiring          = var.capability_wiring
  stripe_secret_arn          = var.payments.enabled ? data.aws_secretsmanager_secret.stripe[0].arn : null
  stripe_allow_live_keys     = var.stripe_allow_live_keys
  temporal_secret_arn        = var.temporal.enabled ? data.aws_secretsmanager_secret.temporal[0].arn : null
  enable_temporal            = var.enable_temporal
}
