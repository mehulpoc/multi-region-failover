data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

data "aws_region" "current" {}

locals {
  prefix            = "${var.org}-${var.app_short}-${var.env}"
  account_id        = data.aws_caller_identity.current.account_id
  partition         = data.aws_partition.current.partition
  region            = data.aws_region.current.name
  state_bucket_name = "${local.prefix}-tfstate-${local.account_id}"
  github_repo_slug  = "${var.github_org}/${var.github_repo}"

  oidc_provider_arn = var.create_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : var.existing_oidc_provider_arn

  # Teams and the exact Terraform state key prefixes each team's apply role may write.
  teams = {
    platform = {
      description = "Platform & Network team (VPC, KMS, ECR, switches/DNS, peering, loadgen)"
      state_prefixes = [
        "*/00-foundation/*",
        "global/00-peering-iam/*",
        "global/10-switches-dns/*",
        "us-east-2/loadgen/*",
      ]
    }
    data = {
      description = "Data Platform team (Aurora Global, MSK, OpenSearch, ElastiCache, Flink, Glue, CRR)"
      state_prefixes = [
        "*/10-database/*",
        "*/20-streaming/*",
        "*/25-data-lake/*",
        "global/15-documents-crr/*",
      ]
    }
    booking = {
      description = "Core Booking Services team (SNS/SQS messaging, ECS application, Temporal)"
      state_prefixes = [
        "*/30-messaging/*",
        "*/40-application/*",
        "temporal/namespace/*",
      ]
    }
    ai = {
      description = "AI & Contact Center team (Bedrock, AgentCore, Connect, Lex)"
      state_prefixes = [
        "*/35-ai-platform/*",
        "*/45-booking-agent/*",
      ]
    }
    sre = {
      description = "SRE & Resiliency team (FIS, failover/failback, dashboard, MWAA, switch-guard)"
      state_prefixes = [
        "us-east-1/50-fis-drills/*",
        "us-west-2/50-failover/*",
        "us-west-2/55-dashboard/*",
        "us-west-2/60-drill-readiness/*",
        "global/25-switch-guard/*",
      ]
    }
  }

  # Plan subjects: PRs, main branch pushes, and <env>-plan GitHub Environment.
  plan_subjects = [
    "repo:${local.github_repo_slug}:pull_request",
    "repo:${local.github_repo_slug}:ref:refs/heads/main",
    "repo:${local.github_repo_slug}:environment:${var.env}-plan",
    "repo:${local.github_repo_slug}:environment:${var.env}",
  ]

  # Apply subjects: gated strictly by the target GitHub Environment (plus main in dev if enabled).
  apply_subjects = concat(
    ["repo:${local.github_repo_slug}:environment:${var.env}"],
    var.allow_main_branch_apply ? ["repo:${local.github_repo_slug}:ref:refs/heads/main"] : []
  )
}

# -----------------------------------------------------------------------------
# 1. Remote State Backend (S3-Native Lockfile in Standby/Control-Plane Region)
# -----------------------------------------------------------------------------

resource "aws_kms_key" "tfstate" {
  count = var.iac_state_backend == "s3-native" ? 1 : 0

  description             = "KMS key for ${local.prefix} Terraform remote state"
  deletion_window_in_days = var.kms_deletion_window_days
  enable_key_rotation     = true
}

resource "aws_kms_alias" "tfstate" {
  count = var.iac_state_backend == "s3-native" ? 1 : 0

  name          = "alias/${local.prefix}-tfstate"
  target_key_id = aws_kms_key.tfstate[0].key_id
}

resource "aws_s3_bucket" "tfstate" {
  count = var.iac_state_backend == "s3-native" ? 1 : 0

  bucket        = local.state_bucket_name
  force_destroy = var.state_force_destroy
}

resource "aws_s3_bucket_versioning" "tfstate" {
  count = var.iac_state_backend == "s3-native" ? 1 : 0

  bucket = aws_s3_bucket.tfstate[0].id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  count = var.iac_state_backend == "s3-native" ? 1 : 0

  bucket = aws_s3_bucket.tfstate[0].id
  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.tfstate[0].arn
      sse_algorithm     = "aws:kms"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate" {
  count = var.iac_state_backend == "s3-native" ? 1 : 0

  bucket                  = aws_s3_bucket.tfstate[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "tfstate" {
  count = var.iac_state_backend == "s3-native" ? 1 : 0

  bucket = aws_s3_bucket.tfstate[0].id

  rule {
    id     = "expire-noncurrent-state-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.state_noncurrent_retention_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

data "aws_iam_policy_document" "tfstate_bucket" {
  count = var.iac_state_backend == "s3-native" ? 1 : 0

  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.tfstate[0].arn,
      "${aws_s3_bucket.tfstate[0].arn}/*",
    ]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }

  statement {
    sid     = "DenyUnencryptedUploads"
    effect  = "Deny"
    actions = ["s3:PutObject"]
    resources = [
      "${aws_s3_bucket.tfstate[0].arn}/*",
    ]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "StringNotEquals"
      variable = "s3:x-amz-server-side-encryption"
      values   = ["aws:kms"]
    }
  }
}

resource "aws_s3_bucket_policy" "tfstate" {
  count = var.iac_state_backend == "s3-native" ? 1 : 0

  bucket = aws_s3_bucket.tfstate[0].id
  policy = data.aws_iam_policy_document.tfstate_bucket[0].json
}

# -----------------------------------------------------------------------------
# 2. GitHub Actions IAM OIDC Identity Provider
# -----------------------------------------------------------------------------

resource "aws_iam_openid_connect_provider" "github" {
  count = var.create_oidc_provider ? 1 : 0

  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
  # GitHub Actions OIDC root CA thumbprints (AWS natively validates GitHub's IdP CA too).
  thumbprint_list = [
    "6938fd4d98bab03faadb97b34396831e3780aea1",
    "1c58a3a8518e8759bf075b76b750d4f2df264fcd",
  ]
}
