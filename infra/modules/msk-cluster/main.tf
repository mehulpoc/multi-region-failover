resource "aws_security_group" "msk" {
  name        = "${var.name_prefix}-msk-sg"
  description = "MSK Kafka IAM-auth security group (port 9098)"
  vpc_id      = var.vpc_id

  ingress {
    description = "Kafka SASL/IAM from regional and peered VPC CIDRs"
    from_port   = 9098
    to_port     = 9098
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  egress {
    description = "Allow outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_cloudwatch_log_group" "msk" {
  name              = "/${var.name_prefix}/msk"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
}

# 7-day retention (168 hours) aligns with weekly standby lake catch-up (Section 4.4).
resource "aws_msk_configuration" "this" {
  name           = "${var.name_prefix}-msk-cfg"
  kafka_versions = [var.kafka_version]

  server_properties = <<-PROPS
    auto.create.topics.enable=true
    default.replication.factor=2
    min.insync.replicas=1
    num.partitions=6
    log.retention.hours=168
  PROPS
}

resource "aws_msk_cluster" "this" {
  cluster_name           = "${var.name_prefix}-msk"
  kafka_version          = var.kafka_version
  number_of_broker_nodes = var.number_of_broker_nodes

  broker_node_group_info {
    instance_type   = var.broker_instance_type
    client_subnets  = var.subnet_ids
    security_groups = [aws_security_group.msk.id]

    storage_info {
      ebs_storage_info {
        volume_size = var.ebs_volume_size_gb
      }
    }
  }

  configuration_info {
    arn      = aws_msk_configuration.this.arn
    revision = aws_msk_configuration.this.latest_revision
  }

  client_authentication {
    sasl {
      iam = true
    }
  }

  encryption_info {
    encryption_at_rest_kms_key_arn = var.kms_key_arn
    encryption_in_transit {
      client_broker = "TLS"
      in_cluster    = true
    }
  }

  logging_info {
    broker_logs {
      cloudwatch_logs {
        enabled   = true
        log_group = aws_cloudwatch_log_group.msk.name
      }
    }
  }
}

# SSM Contract publications for cross-Region peer discovery (Section 3.3 #3)
resource "aws_ssm_parameter" "bootstrap_iam" {
  name  = "${var.ssm_prefix}/streaming/msk-bootstrap-iam"
  type  = "String"
  value = aws_msk_cluster.this.bootstrap_brokers_sasl_iam
}

resource "aws_ssm_parameter" "cluster_arn" {
  name  = "${var.ssm_prefix}/streaming/msk-cluster-arn"
  type  = "String"
  value = aws_msk_cluster.this.arn
}
