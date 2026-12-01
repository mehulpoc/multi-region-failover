data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

data "aws_region" "current" {}

locals {
  service_set = toset(var.services)
  account_id  = data.aws_caller_identity.current.account_id
  region      = data.aws_region.current.name
  partition   = data.aws_partition.current.partition

  # Length-safe short names (AWS ALB/NLB/TG names max 32 chars, Section 2.2).
  nlb_name = substr("${var.app_short}-${var.env}-${var.region_short}-nlb", 0, 32)
  alb_name = substr("${var.app_short}-${var.env}-${var.region_short}-alb", 0, 32)

  tg_names = {
    for svc in var.services :
    svc => substr("${var.app_short}-${var.env}-${var.region_short}-${replace(svc, "svc-", "")}", 0, 32)
  }

  # Flatten capability_wiring maps across database, messaging, streaming, ai_platform per service.
  merged_policy_arns = {
    for svc in var.services : svc => distinct(flatten([
      for _cap, svc_map in var.capability_wiring :
      try(svc_map[svc].managed_policy_arns, [])
    ]))
  }

  merged_env_vars = {
    for svc in var.services : svc => merge(
      {
        SPRING_APPLICATION_NAME = svc
        SERVER_PORT             = "8080"
        AWS_REGION              = local.region
        APP_ENV                 = var.env
        APP_SHORT               = var.app_short
        REGION_ROLE             = var.is_primary ? "primary" : "standby"
        PUBLIC_DOMAIN           = var.public_domain
        PRIVATE_DOMAIN          = var.private_domain
        PRIMARY_SWITCH_BUCKET   = var.primary_switch_bucket_name
        STANDBY_SWITCH_BUCKET   = var.standby_switch_bucket_name
        BOOKING_SAGA_ENGINE     = var.enable_temporal ? "temporal" : "local"
        STRIPE_ALLOW_LIVE_KEYS  = tostring(var.stripe_allow_live_keys)
        TEMPORAL_WORKERS_PARAM  = "${var.ssm_prefix}/workers/temporal"
        AVAILABILITY_BASE_URL   = "http://svc-availability.${var.private_domain}:8080"
        QUOTE_BASE_URL          = "http://svc-quote.${var.private_domain}:8080"
        TAX_BASE_URL            = "http://svc-tax.${var.private_domain}:8080"
        BOOKING_BASE_URL        = "http://svc-booking.${var.private_domain}:8080"
      },
      [
        for _cap, svc_map in var.capability_wiring :
        try(svc_map[svc].environment, {})
      ]...
    )
  }

  merged_secrets = {
    for svc in var.services : svc => merge(
      merge(
        var.stripe_secret_arn != null && contains(["svc-api", "svc-booking"], svc) ? { STRIPE_SECRET_JSON = var.stripe_secret_arn } : {},
        var.temporal_secret_arn != null && contains(["svc-booking", "svc-worker"], svc) ? { TEMPORAL_SECRET_JSON = var.temporal_secret_arn } : {}
      ),
      [
        for _cap, svc_map in var.capability_wiring :
        try(svc_map[svc].secrets, {})
      ]...
    )
  }

  # Flatten policy attachments into a map keyed by "<svc>|<idx>" for static for_each keys.
  policy_attachment_pairs = merge([
    for svc in var.services : {
      for idx, arn in local.merged_policy_arns[svc] :
      "${svc}|${idx}" => {
        service    = svc
        policy_arn = arn
      }
    }
  ]...)

  service_images = {
    for svc in var.services :
    svc => "${lookup(var.ecr_repository_urls, svc, "${local.account_id}.dkr.ecr.${local.region}.amazonaws.com/${var.env_prefix}/${svc}")}:${var.image_tag}"
  }

  service_log_groups = {
    for svc in var.services :
    svc => lookup(var.service_log_group_names, svc, "/${var.org}/${var.app_short}/${var.env}/${svc}")
  }

  service_priority = {
    for idx, svc in var.services : svc => (idx + 1) * 10
  }
}

# -----------------------------------------------------------------------------
# 1. ECS Cluster & Security Groups
# -----------------------------------------------------------------------------

resource "aws_ecs_cluster" "this" {
  name = "${var.name_prefix}-cluster"

  setting {
    name  = "containerInsights"
    value = "enabled"
  }
}

resource "aws_security_group" "alb" {
  name        = "${var.name_prefix}-alb-sg"
  description = "Internal ALB security group accepting traffic from public NLB and VPC/peered clients"
  vpc_id      = var.vpc_id

  ingress {
    description = "HTTP ingress from VPC and NLB"
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/8"]
  }

  ingress {
    description = "HTTPS ingress from NLB/VPC"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Allow forwarding to ECS tasks"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_security_group" "ecs_tasks" {
  name        = "${var.name_prefix}-ecs-tasks-sg"
  description = "ECS Fargate tasks security group"
  vpc_id      = var.vpc_id

  ingress {
    description     = "Application traffic from internal ALB"
    from_port       = 8080
    to_port         = 8080
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  egress {
    description = "Allow outbound to Aurora, MSK, AWS APIs, and Stripe"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# -----------------------------------------------------------------------------
# 2. Internal ALB + Public NLB (Ingress Tier)
# -----------------------------------------------------------------------------

resource "aws_lb" "internal_alb" {
  name               = local.alb_name
  internal           = true
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = var.private_subnet_ids
}

resource "aws_lb_target_group" "service" {
  for_each = local.service_set

  name        = local.tg_names[each.key]
  port        = 8080
  protocol    = "HTTP"
  target_type = "ip"
  vpc_id      = var.vpc_id

  health_check {
    path                = "/health/ingress"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_listener" "alb_http" {
  load_balancer_arn = aws_lb.internal_alb.arn
  port              = 8080
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.service["svc-api"].arn
  }
}

resource "aws_lb_listener_rule" "service_host" {
  for_each = local.service_set

  listener_arn = aws_lb_listener.alb_http.arn
  priority     = local.service_priority[each.key]

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.service[each.key].arn
  }

  condition {
    host_header {
      values = [
        "${each.key}.${var.public_domain}",
        "${each.key}.${var.private_domain}",
        "${each.key}.${var.region_short}-probe.${var.public_domain}",
      ]
    }
  }
}

resource "aws_lb" "public_nlb" {
  name               = local.nlb_name
  internal           = false
  load_balancer_type = "network"
  subnets            = var.public_subnet_ids
}

resource "aws_lb_target_group" "nlb_to_alb" {
  name        = substr("${var.app_short}-${var.env}-${var.region_short}-nlb-tg", 0, 32)
  port        = 8080
  protocol    = "TCP"
  target_type = "alb"
  vpc_id      = var.vpc_id

  health_check {
    protocol = "HTTP"
    path     = "/health/ingress"
    port     = "8080"
    matcher  = "200"
  }
}

resource "aws_lb_target_group_attachment" "nlb_to_alb" {
  target_group_arn = aws_lb_target_group.nlb_to_alb.arn
  target_id        = aws_lb.internal_alb.arn
  port             = 8080

  depends_on = [aws_lb_listener.alb_http]
}

resource "aws_lb_listener" "nlb_tls" {
  load_balancer_arn = aws_lb.public_nlb.arn
  port              = 443
  protocol          = "TLS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = var.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.nlb_to_alb.arn
  }
}

# -----------------------------------------------------------------------------
# 3. IAM Execution Role & Per-Service Task Roles (Decoupled Wiring)
# -----------------------------------------------------------------------------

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

resource "aws_iam_role" "execution" {
  name               = "${var.name_prefix}-ecs-exec-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json
}

resource "aws_iam_role_policy_attachment" "execution_default" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "execution_secrets" {
  statement {
    sid       = "ReadInjectedSecrets"
    effect    = "Allow"
    actions   = ["secretsmanager:GetSecretValue", "kms:Decrypt"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "execution_secrets" {
  name   = "${var.name_prefix}-ecs-exec-secrets"
  role   = aws_iam_role.execution.id
  policy = data.aws_iam_policy_document.execution_secrets.json
}

resource "aws_iam_role" "task" {
  for_each = local.service_set

  name               = "${var.name_prefix}-${each.key}-task-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json
}

# Base read-only switch-bucket & SSM operational flag access for svc-api (status panel) and svc-booking (active-region).
data "aws_iam_policy_document" "base_task" {
  for_each = local.service_set

  statement {
    sid    = "ReadSwitchBucketsAndOperationalFlags"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "ssm:GetParameter",
    ]
    resources = [
      "arn:${local.partition}:s3:::${var.primary_switch_bucket_name}/*",
      "arn:${local.partition}:s3:::${var.standby_switch_bucket_name}/*",
      "arn:${local.partition}:ssm:${local.region}:${local.account_id}:parameter${var.ssm_prefix}/*",
    ]
  }
}

resource "aws_iam_role_policy" "base_task" {
  for_each = local.service_set

  name   = "${var.name_prefix}-${each.key}-base"
  role   = aws_iam_role.task[each.key].id
  policy = data.aws_iam_policy_document.base_task[each.key].json
}

resource "aws_iam_role_policy_attachment" "capability_wiring" {
  for_each = local.policy_attachment_pairs

  role       = aws_iam_role.task[each.value.service].name
  policy_arn = each.value.policy_arn
}

# -----------------------------------------------------------------------------
# 4. Six ARM64 ECS Fargate Services with Circuit Breaker & Automatic Rollback (T1)
# -----------------------------------------------------------------------------

resource "aws_ecs_task_definition" "service" {
  for_each = local.service_set

  family                   = "${var.name_prefix}-${each.key}"
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = var.task_cpu
  memory                   = var.task_memory
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.task[each.key].arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  container_definitions = jsonencode([
    {
      name      = each.key
      image     = local.service_images[each.key]
      essential = true
      portMappings = [
        {
          containerPort = 8080
          protocol      = "tcp"
        }
      ]
      environment = [
        for k in sort(keys(local.merged_env_vars[each.key])) : {
          name  = k
          value = local.merged_env_vars[each.key][k]
        }
      ]
      secrets = [
        for k in sort(keys(local.merged_secrets[each.key])) : {
          name      = k
          valueFrom = local.merged_secrets[each.key][k]
        }
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = local.service_log_groups[each.key]
          "awslogs-region"        = local.region
          "awslogs-stream-prefix" = each.key
        }
      }
    }
  ])
}

resource "aws_ecs_service" "service" {
  for_each = local.service_set

  name                              = each.key
  cluster                           = aws_ecs_cluster.this.id
  task_definition                   = aws_ecs_task_definition.service[each.key].arn
  desired_count                     = var.desired_count
  launch_type                       = "FARGATE"
  health_check_grace_period_seconds = 60

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  network_configuration {
    subnets          = var.private_subnet_ids
    security_groups  = [aws_security_group.ecs_tasks.id]
    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.service[each.key].arn
    container_name   = each.key
    container_port   = 8080
  }

  lifecycle {
    ignore_changes = [desired_count]
  }

  depends_on = [aws_lb_listener.alb_http]
}

# -----------------------------------------------------------------------------
# 5. SSM Contract Publications (Breaks 10-switches-dns <-> 40-application Cycle)
# -----------------------------------------------------------------------------

resource "aws_ssm_parameter" "nlb_dns_name" {
  name  = "${var.ssm_prefix}/application/nlb-dns-name"
  type  = "String"
  value = aws_lb.public_nlb.dns_name
}

resource "aws_ssm_parameter" "nlb_zone_id" {
  name  = "${var.ssm_prefix}/application/nlb-zone-id"
  type  = "String"
  value = aws_lb.public_nlb.zone_id
}

resource "aws_ssm_parameter" "alb_dns_name" {
  name  = "${var.ssm_prefix}/application/alb-dns-name"
  type  = "String"
  value = aws_lb.internal_alb.dns_name
}

resource "aws_ssm_parameter" "alb_zone_id" {
  name  = "${var.ssm_prefix}/application/alb-zone-id"
  type  = "String"
  value = aws_lb.internal_alb.zone_id
}

resource "aws_ssm_parameter" "ecs_cluster_name" {
  name  = "${var.ssm_prefix}/application/ecs-cluster-name"
  type  = "String"
  value = aws_ecs_cluster.this.name
}

resource "aws_ssm_parameter" "active_desired_count" {
  name  = "${var.ssm_prefix}/application/active-desired-count"
  type  = "String"
  value = tostring(var.active_desired_count)
}
