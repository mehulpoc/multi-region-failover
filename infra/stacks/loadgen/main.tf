# Ephemeral us-east-2 Load Generator & Third DNS Vantage Point (Section 2.1 & 3.2).

module "network" {
  source = "../../modules/network"
  count  = var.enabled ? 1 : 0

  name               = "${var.name_prefix}-loadgen"
  cidr               = var.vpc_cidr
  single_nat_gateway = true
}

resource "aws_kms_key" "loadgen" {
  count = var.enabled ? 1 : 0

  description             = "KMS key for ${var.name_prefix} loadgen logs"
  deletion_window_in_days = 7
  enable_key_rotation     = true
}

module "dns_probe" {
  source = "../../modules/dns-probe"
  count  = var.enabled ? 1 : 0

  name               = "${var.name_prefix}-loadgen"
  vpc_id             = module.network[0].vpc_id
  kms_key_arn        = aws_kms_key.loadgen[0].arn
  log_retention_days = var.log_retention_days
}

resource "aws_cloudwatch_log_group" "k6" {
  count = var.enabled ? 1 : 0

  name              = "/${var.name_prefix}/k6-loadgen"
  retention_in_days = var.log_retention_days
  kms_key_id        = aws_kms_key.loadgen[0].arn
}

data "aws_iam_policy_document" "ecs_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "k6_exec" {
  count = var.enabled ? 1 : 0

  name               = "${var.name_prefix}-k6-exec-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json
}

resource "aws_iam_role_policy_attachment" "k6_exec" {
  count = var.enabled ? 1 : 0

  role       = aws_iam_role.k6_exec[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_ecs_cluster" "k6" {
  count = var.enabled ? 1 : 0

  name = "${var.name_prefix}-k6-cluster"
}

resource "aws_security_group" "k6" {
  count = var.enabled ? 1 : 0

  name        = "${var.name_prefix}-k6-sg"
  description = "Egress-only security group for k6 load generator tasks"
  vpc_id      = module.network[0].vpc_id

  egress {
    description = "Allow outbound HTTPS and DNS to public failover endpoints"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_ecs_task_definition" "k6" {
  count = var.enabled ? 1 : 0

  family                   = "${var.name_prefix}-k6-journey"
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = "1024"
  memory                   = "2048"
  execution_role_arn       = aws_iam_role.k6_exec[0].arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  container_definitions = jsonencode([
    {
      name      = "k6"
      image     = var.k6_image
      essential = true
      environment = [
        { name = "TARGET_BASE_URL", value = "https://svc-api.${var.public_domain}" },
        { name = "PUBLIC_DOMAIN", value = var.public_domain },
        { name = "PAID_MODE", value = "false" },
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.k6[0].name
          "awslogs-region"        = var.region
          "awslogs-stream-prefix" = "k6"
        }
      }
    }
  ])
}
