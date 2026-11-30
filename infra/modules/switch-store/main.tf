locals {
  app_switch_key = "switch/${var.app_short}/${var.target_region}"
  service_switch_keys = {
    for svc in var.services : svc => "switch/${var.app_short}/${svc}/${var.target_region}"
  }
  sentinel_key       = "sentinel"
  latch_key          = "latch/${var.app_short}"
  active_region_key  = "active-region/${var.app_short}"
  initial_switch_val = "STATE=ON;v=1;by=terraform;at=init;reason=bootstrap"
}

resource "aws_s3_bucket" "switches" {
  bucket        = var.bucket_name
  force_destroy = var.force_destroy
}

resource "aws_s3_bucket_versioning" "switches" {
  bucket = aws_s3_bucket.switches.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "switches" {
  bucket = aws_s3_bucket.switches.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Route 53 HTTPS_STR_MATCH health checkers read switch/* and sentinel over public HTTPS.
# Only bucket policy grants read access strictly to switch/* and sentinel; latch/* and runs/* remain private.
resource "aws_s3_bucket_public_access_block" "switches" {
  bucket                  = aws_s3_bucket.switches.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = false
  restrict_public_buckets = false
}

data "aws_iam_policy_document" "switches_policy" {
  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.switches.arn,
      "${aws_s3_bucket.switches.arn}/*",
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
    sid     = "AllowHttpsHealthCheckReadSwitchesAndSentinelOnly"
    effect  = "Allow"
    actions = ["s3:GetObject"]
    resources = [
      "${aws_s3_bucket.switches.arn}/switch/*",
      "${aws_s3_bucket.switches.arn}/${local.sentinel_key}",
    ]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["true"]
    }
  }
}

resource "aws_s3_bucket_policy" "switches" {
  bucket = aws_s3_bucket.switches.id
  policy = data.aws_iam_policy_document.switches_policy.json

  depends_on = [aws_s3_bucket_public_access_block.switches]
}

resource "aws_s3_object" "sentinel" {
  bucket        = aws_s3_bucket.switches.id
  key           = local.sentinel_key
  content       = "SENTINEL=OK"
  content_type  = "text/plain; charset=utf-8"
  cache_control = "no-store"
}

resource "aws_s3_object" "app_switch" {
  bucket        = aws_s3_bucket.switches.id
  key           = local.app_switch_key
  content       = local.initial_switch_val
  content_type  = "text/plain; charset=utf-8"
  cache_control = "no-store"

  lifecycle {
    ignore_changes = [content, etag]
  }
}

resource "aws_s3_object" "service_switch" {
  for_each = local.service_switch_keys

  bucket        = aws_s3_bucket.switches.id
  key           = each.value
  content       = local.initial_switch_val
  content_type  = "text/plain; charset=utf-8"
  cache_control = "no-store"

  lifecycle {
    ignore_changes = [content, etag]
  }
}

resource "aws_s3_object" "latch" {
  count = var.seed_control_objects ? 1 : 0

  bucket        = aws_s3_bucket.switches.id
  key           = local.latch_key
  content       = "CLEAR"
  content_type  = "text/plain; charset=utf-8"
  cache_control = "no-store"

  lifecycle {
    ignore_changes = [content, etag]
  }
}

resource "aws_s3_object" "active_region" {
  count = var.seed_control_objects ? 1 : 0

  bucket        = aws_s3_bucket.switches.id
  key           = local.active_region_key
  content       = var.initial_active_region
  content_type  = "text/plain; charset=utf-8"
  cache_control = "no-store"

  lifecycle {
    ignore_changes = [content, etag]
  }
}

resource "aws_ssm_parameter" "bucket_name" {
  name  = "${var.ssm_prefix}/switches/bucket-name"
  type  = "String"
  value = aws_s3_bucket.switches.id
}

resource "aws_ssm_parameter" "bucket_arn" {
  name  = "${var.ssm_prefix}/switches/bucket-arn"
  type  = "String"
  value = aws_s3_bucket.switches.arn
}
