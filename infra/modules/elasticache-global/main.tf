locals {
  rg_id = substr(lower(replace("${var.name_prefix}-cache", "_", "-")), 0, 40)
}

resource "aws_elasticache_subnet_group" "this" {
  name       = "${local.rg_id}-subnets"
  subnet_ids = var.subnet_ids
}

resource "aws_security_group" "cache" {
  name        = "${local.rg_id}-sg"
  description = "ElastiCache Global Datastore Redis/Valkey TLS ingress"
  vpc_id      = var.vpc_id

  ingress {
    description = "Redis TLS 6379 from VPC"
    from_port   = 6379
    to_port     = 6379
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_elasticache_replication_group" "primary" {
  count = var.is_primary ? 1 : 0

  replication_group_id       = local.rg_id
  description                = "Primary quote cache replication group for ${var.name_prefix}"
  engine                     = "redis"
  engine_version             = var.engine_version
  node_type                  = var.node_type
  num_cache_clusters         = 2
  automatic_failover_enabled = true
  multi_az_enabled           = true
  subnet_group_name          = aws_elasticache_subnet_group.this.name
  security_group_ids         = [aws_security_group.cache.id]
  at_rest_encryption_enabled = true
  kms_key_id                 = var.kms_key_arn
  transit_encryption_enabled = true
}

resource "aws_elasticache_global_replication_group" "this" {
  count = var.is_primary ? 1 : 0

  global_replication_group_id_suffix   = var.global_replication_group_id_suffix
  primary_replication_group_id         = aws_elasticache_replication_group.primary[0].id
  global_replication_group_description = "Global Datastore for quote cache (${var.name_prefix})"
}

resource "aws_elasticache_replication_group" "secondary" {
  count = var.is_primary ? 0 : 1

  replication_group_id        = local.rg_id
  description                 = "Warm-standby quote cache secondary for ${var.name_prefix}"
  global_replication_group_id = var.existing_global_replication_group_id
  subnet_group_name           = aws_elasticache_subnet_group.this.name
  security_group_ids          = [aws_security_group.cache.id]
  kms_key_id                  = var.kms_key_arn
}
