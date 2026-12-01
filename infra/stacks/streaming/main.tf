# Layer 20 Streaming Stack:
#   - MSK Kafka cluster (IAM auth port 9098, 7-day retention)
#   - Cross-Region peer discovery via SSM without circular stack dependencies (Section 3.3 #3)
#   - MSK Replicator (enabled automatically once peer MSK cluster ARN exists in peer SSM)
#   - OpenSearch regional domain + ElastiCache Global Datastore
#   - Decoupled managed IAM policies & service_wiring for svc-booking, svc-worker, svc-quote

locals {
  peer_ssm_path = var.peer_region != null ? "/${var.org}/${var.app_short}/${var.env}/${var.peer_region}/streaming" : ""
}

data "aws_ssm_parameters_by_path" "peer_from_primary" {
  provider = aws.standby
  count    = var.enabled && var.is_primary && var.peer_region != null ? 1 : 0
  path     = local.peer_ssm_path
}

data "aws_ssm_parameters_by_path" "peer_from_standby" {
  provider = aws.primary
  count    = var.enabled && !var.is_primary && var.peer_region != null ? 1 : 0
  path     = local.peer_ssm_path
}

locals {
  peer_params = var.enabled ? (
    var.is_primary
    ? (length(data.aws_ssm_parameters_by_path.peer_from_primary) > 0
      ? zipmap(data.aws_ssm_parameters_by_path.peer_from_primary[0].names, data.aws_ssm_parameters_by_path.peer_from_primary[0].values)
    : {})
    : (length(data.aws_ssm_parameters_by_path.peer_from_standby) > 0
      ? zipmap(data.aws_ssm_parameters_by_path.peer_from_standby[0].names, data.aws_ssm_parameters_by_path.peer_from_standby[0].values)
    : {})
  ) : {}

  peer_msk_bootstrap     = lookup(local.peer_params, "${local.peer_ssm_path}/msk-bootstrap-iam", "")
  peer_msk_cluster_arn   = lookup(local.peer_params, "${local.peer_ssm_path}/msk-cluster-arn", "")
  peer_global_cache_id   = lookup(local.peer_params, "${local.peer_ssm_path}/elasticache-global-id", "")
  peer_msk_subnet_csv    = lookup(local.peer_params, "${local.peer_ssm_path}/msk-subnet-ids", "")
  peer_msk_sg_id         = lookup(local.peer_params, "${local.peer_ssm_path}/msk-sg-id", "")
  can_create_replicator  = var.enabled && local.peer_msk_cluster_arn != "" && local.peer_msk_subnet_csv != "" && local.peer_msk_sg_id != ""
  can_join_standby_cache = var.enabled && !var.is_primary && local.peer_global_cache_id != ""
}

module "msk" {
  source = "../../modules/msk-cluster"
  count  = var.enabled ? 1 : 0

  name_prefix        = var.name_prefix
  ssm_prefix         = var.ssm_prefix
  vpc_id             = var.vpc_id
  subnet_ids         = var.private_subnet_ids
  kms_key_arn        = var.kms_key_arn
  log_retention_days = var.log_retention_days
}

resource "aws_ssm_parameter" "msk_subnets" {
  count = var.enabled ? 1 : 0
  name  = "${var.ssm_prefix}/streaming/msk-subnet-ids"
  type  = "String"
  value = join(",", var.private_subnet_ids)
}

resource "aws_ssm_parameter" "msk_sg" {
  count = var.enabled ? 1 : 0
  name  = "${var.ssm_prefix}/streaming/msk-sg-id"
  type  = "String"
  value = module.msk[0].security_group_id
}

module "msk_replicator" {
  source = "../../modules/msk-replicator"
  count  = local.can_create_replicator ? 1 : 0

  name                      = "${var.name_prefix}-to-peer-repl"
  source_cluster_arn        = module.msk[0].cluster_arn
  source_subnet_ids         = var.private_subnet_ids
  source_security_group_ids = [module.msk[0].security_group_id]
  target_cluster_arn        = local.peer_msk_cluster_arn
  target_subnet_ids         = split(",", local.peer_msk_subnet_csv)
  target_security_group_ids = [local.peer_msk_sg_id]
}

module "opensearch" {
  source = "../../modules/opensearch-domain"
  count  = var.enabled ? 1 : 0

  domain_name    = "${var.app_short}-${var.env}-${var.region_short}-os"
  vpc_id         = var.vpc_id
  subnet_ids     = var.private_subnet_ids
  kms_key_arn    = var.kms_key_arn
  instance_count = var.env == "prod" ? 2 : 1
}

module "cache" {
  source = "../../modules/elasticache-global"
  count  = var.enabled && (var.is_primary || local.can_join_standby_cache) ? 1 : 0

  name_prefix                          = var.name_prefix
  global_replication_group_id_suffix   = "${var.app_short}-${var.env}"
  existing_global_replication_group_id = local.peer_global_cache_id
  is_primary                           = var.is_primary
  vpc_id                               = var.vpc_id
  subnet_ids                           = var.private_subnet_ids
  kms_key_arn                          = var.kms_key_arn
}

resource "aws_ssm_parameter" "cache_global_id" {
  count = var.enabled && var.is_primary ? 1 : 0
  name  = "${var.ssm_prefix}/streaming/elasticache-global-id"
  type  = "String"
  value = module.cache[0].global_replication_group_id
}

# Section 2.2: Standby Kafka failback-ready gate set by tools/kafka-failback.sh
resource "aws_ssm_parameter" "kafka_failback_ready" {
  count = var.enabled && !var.is_primary ? 1 : 0

  name  = "${var.ssm_prefix}/kafka/failback-ready"
  type  = "String"
  value = "false"

  lifecycle {
    ignore_changes = [value]
  }
}

# -----------------------------------------------------------------------------
# Decoupled Per-Service Managed IAM Policies & Wiring (Section 3.3 #1)
# -----------------------------------------------------------------------------

data "aws_iam_policy_document" "svc_booking_kafka" {
  count = var.enabled ? 1 : 0

  statement {
    sid    = "ProduceBookingEventsIam"
    effect = "Allow"
    actions = [
      "kafka-cluster:Connect",
      "kafka-cluster:DescribeCluster",
      "kafka-cluster:DescribeTopic",
      "kafka-cluster:CreateTopic",
      "kafka-cluster:WriteData",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "svc_booking_kafka" {
  count = var.enabled ? 1 : 0

  name        = "${var.name_prefix}-svc-booking-kafka-policy"
  description = "MSK IAM producer permissions for svc-booking"
  policy      = data.aws_iam_policy_document.svc_booking_kafka[0].json
}

data "aws_iam_policy_document" "svc_worker_streaming" {
  count = var.enabled ? 1 : 0

  statement {
    sid    = "ConsumeRegionalMskIam"
    effect = "Allow"
    actions = [
      "kafka-cluster:Connect",
      "kafka-cluster:DescribeCluster",
      "kafka-cluster:DescribeTopic",
      "kafka-cluster:ReadData",
      "kafka-cluster:DescribeGroup",
      "kafka-cluster:AlterGroup",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "IndexRegionalOpenSearch"
    effect    = "Allow"
    actions   = ["es:ESHttpGet", "es:ESHttpPut", "es:ESHttpPost"]
    resources = ["${module.opensearch[0].domain_arn}/*"]
  }
}

resource "aws_iam_policy" "svc_worker_streaming" {
  count = var.enabled ? 1 : 0

  name        = "${var.name_prefix}-svc-worker-streaming-policy"
  description = "MSK IAM consumer and regional OpenSearch indexing permissions for svc-worker"
  policy      = data.aws_iam_policy_document.svc_worker_streaming[0].json
}

locals {
  service_wiring = var.enabled ? {
    "svc-booking" = {
      managed_policy_arns = [aws_iam_policy.svc_booking_kafka[0].arn]
      environment = {
        KAFKA_LOCAL_BOOTSTRAP = module.msk[0].bootstrap_brokers_sasl_iam
        KAFKA_PEER_BOOTSTRAP  = local.peer_msk_bootstrap
        KAFKA_BOOKING_TOPIC   = "booking.events"
      }
      secrets = {}
    }
    "svc-worker" = {
      managed_policy_arns = [aws_iam_policy.svc_worker_streaming[0].arn]
      environment = {
        KAFKA_LOCAL_BOOTSTRAP = module.msk[0].bootstrap_brokers_sasl_iam
        KAFKA_CONSUMER_GROUP  = "svc-worker-${var.region}"
        OPENSEARCH_ENDPOINT   = module.opensearch[0].domain_endpoint
      }
      secrets = {}
    }
    "svc-quote" = {
      managed_policy_arns = []
      environment = {
        CACHE_ENDPOINT = length(module.cache) > 0 ? module.cache[0].primary_endpoint_address : ""
        CACHE_PORT     = "6379"
        CACHE_TLS      = "true"
      }
      secrets = {}
    }
  } : {}
}

resource "aws_ssm_parameter" "service_wiring" {
  for_each = local.service_wiring

  name  = "${var.ssm_prefix}/service-wiring/streaming/${each.key}"
  type  = "String"
  value = jsonencode(each.value)
}
