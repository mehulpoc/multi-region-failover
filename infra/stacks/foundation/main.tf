# Layer 00 Foundation Stack (per-Region):
#   - VPC (public, private, isolated DB subnets + NAT + S3 Gateway Endpoint)
#   - Multi-Region KMS Key (primary in us-east-1, replica in us-west-2)
#   - Replicated admin fault-injection secret (primary -> standby)
#   - Immutable ECR repositories + cross-Region replication (primary -> standby)
#   - Regional DNS vantage point ECS probe
#   - Regional SNS paging topic
#   - Pre-created CloudWatch log groups for all 6 microservices (breaks ai-platform <-> application cycle)

locals {
  ecr_repositories = concat(var.services, ["booking-agent"])
  single_nat       = var.env != "prod"
}

module "network" {
  source = "../../modules/network"

  name               = var.name_prefix
  cidr               = var.vpc_cidr
  single_nat_gateway = local.single_nat
}

module "kms" {
  source = "../../modules/kms-mrk"

  alias_name      = var.name_prefix
  description     = "${var.name_prefix} multi-Region platform encryption key"
  is_primary      = var.is_primary_region
  primary_key_arn = var.primary_kms_key_arn
}

module "admin_token" {
  source = "../../modules/secrets-replica"
  count  = var.is_primary_region ? 1 : 0

  name                    = "${var.org}/${var.app_short}/${var.env}/admin-token"
  description             = "Shared admin token for test-only fault injection endpoints"
  kms_key_arn             = module.kms.key_arn
  replica_region          = var.standby_region
  recovery_window_in_days = contains(["stage", "prod"], var.env) ? 30 : 0
}

module "ecr" {
  source = "../../modules/ecr-replication"
  count  = var.is_primary_region ? 1 : 0

  prefix              = var.env_prefix
  repositories        = local.ecr_repositories
  kms_key_arn         = module.kms.key_arn
  replicate_to_region = var.replicate_ecr_to
  force_delete        = !contains(["stage", "prod"], var.env)
}

module "dns_probe" {
  source = "../../modules/dns-probe"

  name               = var.name_prefix
  vpc_id             = module.network.vpc_id
  kms_key_arn        = module.kms.key_arn
  log_retention_days = var.log_retention_days
}

resource "aws_sns_topic" "paging" {
  name              = "${var.name_prefix}-paging"
  kms_master_key_id = module.kms.key_arn
}

resource "aws_sns_topic_subscription" "paging_email" {
  count = var.alert_email != "" ? 1 : 0

  topic_arn = aws_sns_topic.paging.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# Section 3.3 #2: Pre-create all 6 microservice log groups in Layer 00 so 35-ai-platform can
# attach the bedrock_errors log metric filter on /svc-api before 40-application runs.
resource "aws_cloudwatch_log_group" "services" {
  for_each = toset(var.services)

  name              = "/${var.org}/${var.app_short}/${var.env}/${each.key}"
  retention_in_days = var.log_retention_days
  kms_key_id        = module.kms.key_arn
}

# SSM Contract Namespace publications (Section 2.2)
resource "aws_ssm_parameter" "vpc_id" {
  name  = "${var.ssm_prefix}/foundation/vpc-id"
  type  = "String"
  value = module.network.vpc_id
}

resource "aws_ssm_parameter" "kms_key_arn" {
  name  = "${var.ssm_prefix}/foundation/kms-key-arn"
  type  = "String"
  value = module.kms.key_arn
}

resource "aws_ssm_parameter" "paging_topic_arn" {
  name  = "${var.ssm_prefix}/foundation/paging-topic-arn"
  type  = "String"
  value = aws_sns_topic.paging.arn
}
