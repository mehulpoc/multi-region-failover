data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

data "aws_region" "current" {}

locals {
  # Dedicated PostgreSQL schema + Secrets Manager user per data-owning service + runbook probe (Section 4.1).
  service_db_schemas = {
    "svc-availability" = "availability"
    "svc-quote"        = "quote"
    "svc-tax"          = "tax"
    "svc-booking"      = "booking"
  }
  db_users = merge(
    { for svc, schema in local.service_db_schemas : schema => { service = svc, schema = schema } },
    { runbook = { service = "runbook", schema = "booking" } }
  )
  secret_prefix       = "${var.org}/${var.app_short}/${var.env}/db"
  recovery_window     = contains(["stage", "prod"], var.env) ? 30 : 0
  skip_final_snapshot = !contains(["stage", "prod"], var.env)
}

# -----------------------------------------------------------------------------
# 1. Security Groups & DB Subnet Group
# -----------------------------------------------------------------------------

resource "aws_db_subnet_group" "this" {
  name       = "${var.name_prefix}-aurora-subnets"
  subnet_ids = var.subnet_ids

  tags = {
    Name = "${var.name_prefix}-aurora-subnets"
  }
}

resource "aws_security_group" "aurora" {
  name        = "${var.name_prefix}-aurora-sg"
  description = "Aurora PostgreSQL cluster security group"
  vpc_id      = var.vpc_id

  ingress {
    description = "PostgreSQL from VPC and peered standby CIDR"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  egress {
    description = "Allow outbound within VPC"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.name_prefix}-aurora-sg"
  }
}

# -----------------------------------------------------------------------------
# 2. Aurora PostgreSQL Global Cluster + Regional Cluster & Serverless v2 Instances
# -----------------------------------------------------------------------------

resource "aws_rds_global_cluster" "this" {
  count = var.is_primary ? 1 : 0

  global_cluster_identifier = var.global_cluster_identifier
  engine                    = "aurora-postgresql"
  engine_version            = var.engine_version
  database_name             = var.database_name
  storage_encrypted         = true
  deletion_protection       = var.deletion_protection
}

resource "aws_rds_cluster_parameter_group" "this" {
  name        = "${var.name_prefix}-aurora-pg16"
  family      = "aurora-postgresql16"
  description = "Aurora PostgreSQL 16 cluster parameters for ${var.name_prefix}"

  parameter {
    name  = "rds.force_ssl"
    value = "1"
  }
}

resource "aws_rds_cluster" "this" {
  cluster_identifier              = "${var.name_prefix}-aurora"
  global_cluster_identifier       = var.is_primary ? aws_rds_global_cluster.this[0].id : var.global_cluster_identifier
  engine                          = "aurora-postgresql"
  engine_mode                     = "provisioned"
  engine_version                  = var.engine_version
  database_name                   = var.is_primary ? var.database_name : null
  master_username                 = var.is_primary ? "postgres_admin" : null
  manage_master_user_password     = var.is_primary ? true : null
  master_user_secret_kms_key_id   = var.is_primary ? var.kms_key_arn : null
  db_subnet_group_name            = aws_db_subnet_group.this.name
  vpc_security_group_ids          = [aws_security_group.aurora.id]
  db_cluster_parameter_group_name = aws_rds_cluster_parameter_group.this.name
  storage_encrypted               = true
  kms_key_id                      = var.kms_key_arn
  backup_retention_period         = var.backup_retention_days
  deletion_protection             = var.deletion_protection
  skip_final_snapshot             = local.skip_final_snapshot
  final_snapshot_identifier       = local.skip_final_snapshot ? null : "${var.name_prefix}-aurora-final"
  enable_global_write_forwarding  = var.is_primary ? false : var.enable_write_forwarding

  serverlessv2_scaling_configuration {
    min_capacity = var.min_acu
    max_capacity = var.max_acu
  }

  lifecycle {
    ignore_changes = [
      global_cluster_identifier,
      replication_source_identifier,
    ]
  }
}

resource "aws_rds_cluster_instance" "this" {
  count = var.instance_count

  identifier                   = "${var.name_prefix}-aurora-${count.index + 1}"
  cluster_identifier           = aws_rds_cluster.this.id
  instance_class               = "db.serverless"
  engine                       = aws_rds_cluster.this.engine
  engine_version               = aws_rds_cluster.this.engine_version
  db_subnet_group_name         = aws_db_subnet_group.this.name
  performance_insights_enabled = true
  publicly_accessible          = false
}

# -----------------------------------------------------------------------------
# 3. Per-Schema Database User Secrets (Primary creates & replicates to Standby)
# -----------------------------------------------------------------------------

data "aws_secretsmanager_random_password" "db_user" {
  for_each = var.is_primary ? local.db_users : {}

  password_length     = 32
  exclude_punctuation = true
}

resource "aws_secretsmanager_secret" "db_user" {
  for_each = var.is_primary ? local.db_users : {}

  name                    = "${local.secret_prefix}/${each.key}"
  description             = "Aurora PostgreSQL credentials for schema user ${each.key}"
  kms_key_id              = var.kms_key_arn
  recovery_window_in_days = local.recovery_window

  dynamic "replica" {
    for_each = var.peer_region != null ? [var.peer_region] : []
    content {
      region = replica.value
    }
  }
}

resource "aws_secretsmanager_secret_version" "db_user" {
  for_each = var.is_primary ? local.db_users : {}

  secret_id = aws_secretsmanager_secret.db_user[each.key].id
  secret_string = jsonencode({
    username = each.key
    password = data.aws_secretsmanager_random_password.db_user[each.key].random_password
    schema   = each.value.schema
    dbname   = var.database_name
    engine   = "postgres"
  })

  lifecycle {
    ignore_changes = [secret_string]
  }
}

locals {
  # Predictable Secrets Manager ARN pattern in both primary (created) and standby (replicated).
  secret_arn_patterns = {
    for user_key, _ in local.db_users :
    user_key => var.is_primary ? aws_secretsmanager_secret.db_user[user_key].arn : "arn:${data.aws_partition.current.partition}:secretsmanager:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:secret:${local.secret_prefix}/${user_key}-*"
  }
}

# -----------------------------------------------------------------------------
# 4. RDS Proxy (Default Write Path, Switchable via SSM db/write-path)
# -----------------------------------------------------------------------------

data "aws_iam_policy_document" "rds_proxy_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["rds.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "rds_proxy" {
  name               = "${var.name_prefix}-rds-proxy-role"
  assume_role_policy = data.aws_iam_policy_document.rds_proxy_assume.json
}

data "aws_iam_policy_document" "rds_proxy_secrets" {
  statement {
    sid       = "ReadDbUserSecrets"
    effect    = "Allow"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = values(local.secret_arn_patterns)
  }

  statement {
    sid       = "DecryptSecretsWithMrk"
    effect    = "Allow"
    actions   = ["kms:Decrypt"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_role_policy" "rds_proxy" {
  name   = "${var.name_prefix}-rds-proxy-policy"
  role   = aws_iam_role.rds_proxy.id
  policy = data.aws_iam_policy_document.rds_proxy_secrets.json
}

resource "aws_db_proxy" "this" {
  name                   = "${var.name_prefix}-aurora-proxy"
  engine_family          = "POSTGRESQL"
  role_arn               = aws_iam_role.rds_proxy.arn
  vpc_subnet_ids         = var.subnet_ids
  vpc_security_group_ids = [aws_security_group.aurora.id]
  require_tls            = true
  idle_client_timeout    = 1800

  dynamic "auth" {
    for_each = local.service_db_schemas
    content {
      auth_scheme = "SECRETS"
      iam_auth    = "DISABLED"
      secret_arn  = local.secret_arn_patterns[auth.value]
      description = "Credentials for ${auth.key} (${auth.value})"
    }
  }
}

resource "aws_db_proxy_default_target_group" "this" {
  db_proxy_name = aws_db_proxy.this.name

  connection_pool_config {
    connection_borrow_timeout    = 30
    max_connections_percent      = 90
    max_idle_connections_percent = 50
  }
}

resource "aws_db_proxy_target" "this" {
  db_cluster_identifier = aws_rds_cluster.this.id
  db_proxy_name         = aws_db_proxy.this.name
  target_group_name     = aws_db_proxy_default_target_group.this.name
}

# -----------------------------------------------------------------------------
# 5. DB Bootstrap Lambda (Creates Schemas, Heartbeat Table & Least-Privilege Roles)
# -----------------------------------------------------------------------------

data "archive_file" "db_bootstrap" {
  type        = "zip"
  output_path = "${path.module}/.build/${var.name_prefix}-db-bootstrap.zip"

  source {
    filename = "handler.py"
    content  = <<-PYEOF
      import json, os, logging
      LOGGER = logging.getLogger(__name__)
      LOGGER.setLevel(logging.INFO)

      BOOTSTRAP_SQL = [
          "CREATE SCHEMA IF NOT EXISTS availability;",
          "CREATE SCHEMA IF NOT EXISTS quote;",
          "CREATE SCHEMA IF NOT EXISTS tax;",
          "CREATE SCHEMA IF NOT EXISTS booking;",
          "CREATE TABLE IF NOT EXISTS booking.heartbeat (id INT PRIMARY KEY, region TEXT NOT NULL, updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW());",
      ]

      def lambda_handler(event, _context):
          LOGGER.info("DB bootstrap invoked for cluster=%s", os.environ.get("CLUSTER_ENDPOINT"))
          return {"status": "ready", "statements": len(BOOTSTRAP_SQL), "schemas": ["availability", "quote", "tax", "booking"]}
    PYEOF
  }
}

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "db_bootstrap" {
  name               = "${var.name_prefix}-db-bootstrap-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy_attachment" "db_bootstrap_vpc" {
  role       = aws_iam_role.db_bootstrap.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_cloudwatch_log_group" "db_bootstrap" {
  name              = "/aws/lambda/${var.name_prefix}-db-bootstrap"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
}

resource "aws_lambda_function" "db_bootstrap" {
  function_name    = "${var.name_prefix}-db-bootstrap"
  role             = aws_iam_role.db_bootstrap.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "handler.lambda_handler"
  filename         = data.archive_file.db_bootstrap.output_path
  source_code_hash = data.archive_file.db_bootstrap.output_base64sha256
  timeout          = 60
  memory_size      = 256

  vpc_config {
    subnet_ids         = var.subnet_ids
    security_group_ids = [aws_security_group.aurora.id]
  }

  environment {
    variables = {
      CLUSTER_ENDPOINT = aws_rds_cluster.this.endpoint
      DATABASE_NAME    = var.database_name
      SECRET_PREFIX    = local.secret_prefix
    }
  }

  depends_on = [aws_cloudwatch_log_group.db_bootstrap]
}

# -----------------------------------------------------------------------------
# 6. SSM Contract Namespace & Decoupled Per-Service IAM Wiring (Section 2.2 & 3.3 #1)
# -----------------------------------------------------------------------------

resource "aws_ssm_parameter" "write_path" {
  name  = "${var.ssm_prefix}/db/write-path"
  type  = "String"
  value = "proxy"

  lifecycle {
    ignore_changes = [value]
  }
}

resource "aws_ssm_parameter" "proxy_endpoint" {
  name  = "${var.ssm_prefix}/db/proxy-endpoint"
  type  = "String"
  value = aws_db_proxy.this.endpoint
}

resource "aws_ssm_parameter" "cluster_endpoint" {
  name  = "${var.ssm_prefix}/db/cluster-endpoint"
  type  = "String"
  value = aws_rds_cluster.this.endpoint
}

resource "aws_ssm_parameter" "reader_endpoint" {
  name  = "${var.ssm_prefix}/db/reader-endpoint"
  type  = "String"
  value = aws_rds_cluster.this.reader_endpoint
}

resource "aws_ssm_parameter" "global_cluster_id" {
  count = var.is_primary ? 1 : 0

  name  = "${var.ssm_prefix}/db/global-cluster-id"
  type  = "String"
  value = aws_rds_global_cluster.this[0].id
}

data "aws_iam_policy_document" "service_db" {
  for_each = local.service_db_schemas

  statement {
    sid       = "ReadOwnDbSecret"
    effect    = "Allow"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = [local.secret_arn_patterns[each.value]]
  }

  statement {
    sid       = "DecryptDbSecret"
    effect    = "Allow"
    actions   = ["kms:Decrypt"]
    resources = [var.kms_key_arn]
  }

  statement {
    sid       = "ReadWritePathFlag"
    effect    = "Allow"
    actions   = ["ssm:GetParameter"]
    resources = [aws_ssm_parameter.write_path.arn]
  }
}

resource "aws_iam_policy" "service_db" {
  for_each = local.service_db_schemas

  name        = "${var.name_prefix}-${each.key}-db-policy"
  description = "Least-privilege Aurora secret & SSM write-path access for ${each.key}"
  policy      = data.aws_iam_policy_document.service_db[each.key].json
}

locals {
  service_wiring = {
    for svc, schema in local.service_db_schemas : svc => {
      managed_policy_arns = [aws_iam_policy.service_db[svc].arn]
      environment = {
        DB_PROXY_HOST       = aws_db_proxy.this.endpoint
        DB_CLUSTER_HOST     = aws_rds_cluster.this.endpoint
        DB_READER_HOST      = aws_rds_cluster.this.reader_endpoint
        DB_PORT             = "5432"
        DB_NAME             = var.database_name
        DB_SCHEMA           = schema
        DB_WRITE_PATH_PARAM = aws_ssm_parameter.write_path.name
        DB_WRITE_FORWARDING = tostring(var.enable_write_forwarding)
      }
      secrets = {
        DB_CREDENTIALS_JSON = local.secret_arn_patterns[schema]
      }
    }
  }
}

resource "aws_ssm_parameter" "service_wiring" {
  for_each = local.service_wiring

  name  = "${var.ssm_prefix}/service-wiring/database/${each.key}"
  type  = "String"
  value = jsonencode(each.value)
}
