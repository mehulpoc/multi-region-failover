data "aws_region" "current" {}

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

resource "aws_ecs_cluster" "probe" {
  name = "${var.name}-dns-probe"

  setting {
    name  = "containerInsights"
    value = "disabled"
  }
}

resource "aws_cloudwatch_log_group" "probe" {
  name              = "/${var.name}/dns-probe"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
}

resource "aws_iam_role" "execution" {
  name               = "${var.name}-dns-probe-exec"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json
}

resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_security_group" "probe" {
  name        = "${var.name}-dns-probe-sg"
  description = "Egress-only security group for regional DNS vantage point probes"
  vpc_id      = var.vpc_id

  egress {
    description = "Allow DNS and HTTPS egress for probe resolution"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.name}-dns-probe-sg"
  }
}

resource "aws_ecs_task_definition" "probe" {
  family                   = "${var.name}-dns-probe"
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = "256"
  memory                   = "512"
  execution_role_arn       = aws_iam_role.execution.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  container_definitions = jsonencode([
    {
      name      = "dns-probe"
      image     = var.probe_image
      essential = true
      command   = ["sh", "-c", "nslookup \"${"$"}{PROBE_HOST:-example.com}\""]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.probe.name
          "awslogs-region"        = data.aws_region.current.name
          "awslogs-stream-prefix" = "probe"
        }
      }
    }
  ])
}
