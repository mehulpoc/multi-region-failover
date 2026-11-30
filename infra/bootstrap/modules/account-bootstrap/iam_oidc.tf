# -----------------------------------------------------------------------------
# 3. Per-Team Permission Boundaries (Section 5.1 Guardrails)
#    - booking & ai teams MUST NEVER modify VPC, KMS, switch buckets, Route 53,
#      or failover runbook IAM policies.
#    - sre team MUST NEVER mutate Route 53 (static stability).
# -----------------------------------------------------------------------------

data "aws_iam_policy_document" "boundary_app_ai" {
  statement {
    sid       = "AllowScopedAccountActions"
    effect    = "Allow"
    actions   = ["*"]
    resources = ["*"]
  }

  statement {
    sid    = "DenyCoreNetworkMutations"
    effect = "Deny"
    actions = [
      "ec2:*Vpc*",
      "ec2:*Subnet*",
      "ec2:*Route*",
      "ec2:*NatGateway*",
      "ec2:*InternetGateway*",
      "ec2:*NetworkAcl*",
      "ec2:*Peering*",
      "ec2:*TransitGateway*",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "DenyKmsAdminMutations"
    effect = "Deny"
    actions = [
      "kms:Create*",
      "kms:Delete*",
      "kms:Disable*",
      "kms:Enable*",
      "kms:PutKeyPolicy",
      "kms:Revoke*",
      "kms:ScheduleKeyDeletion",
      "kms:Update*",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "DenySwitchBucketAccess"
    effect = "Deny"
    actions = [
      "s3:PutObject*",
      "s3:Delete*",
      "s3:PutBucket*",
    ]
    resources = [
      "arn:${local.partition}:s3:::${local.prefix}-*-switches-*",
      "arn:${local.partition}:s3:::${local.prefix}-*-switches-*/*",
    ]
  }

  statement {
    sid    = "DenyRoute53AndArc"
    effect = "Deny"
    actions = [
      "route53:*",
      "route53domains:*",
      "route53-recovery-control-config:*",
      "route53-recovery-cluster:*",
      "route53-recovery-readiness:*",
      "globalaccelerator:*",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "DenyFailoverRunbookIamMutations"
    effect = "Deny"
    actions = [
      "iam:Create*",
      "iam:Delete*",
      "iam:Put*",
      "iam:Attach*",
      "iam:Detach*",
      "iam:Update*",
    ]
    resources = [
      "arn:${local.partition}:iam::${local.account_id}:role/${local.prefix}-*failover*",
      "arn:${local.partition}:iam::${local.account_id}:role/${local.prefix}-*failback*",
      "arn:${local.partition}:iam::${local.account_id}:role/${local.prefix}-*runbook*",
      "arn:${local.partition}:iam::${local.account_id}:role/${local.prefix}-*break-glass*",
      "arn:${local.partition}:iam::${local.account_id}:role/${local.prefix}-ci-*",
      "arn:${local.partition}:iam::${local.account_id}:policy/${local.prefix}-*failover*",
      "arn:${local.partition}:iam::${local.account_id}:policy/${local.prefix}-*runbook*",
      "arn:${local.partition}:iam::${local.account_id}:policy/${local.prefix}-ci-*",
    ]
  }
}

data "aws_iam_policy_document" "boundary_data" {
  statement {
    sid       = "AllowScopedAccountActions"
    effect    = "Allow"
    actions   = ["*"]
    resources = ["*"]
  }

  statement {
    sid    = "DenyCoreNetworkAndDns"
    effect = "Deny"
    actions = [
      "ec2:*Vpc*",
      "ec2:*Subnet*",
      "ec2:*Route*",
      "ec2:*NatGateway*",
      "ec2:*InternetGateway*",
      "ec2:*Peering*",
      "route53:*",
      "route53domains:*",
      "route53-recovery-control-config:*",
      "route53-recovery-cluster:*",
      "route53-recovery-readiness:*",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "DenySwitchBucketsAndFailoverIam"
    effect = "Deny"
    actions = [
      "s3:PutObject*",
      "s3:Delete*",
      "s3:PutBucket*",
      "iam:Put*",
      "iam:Delete*",
      "iam:Attach*",
      "iam:Detach*",
      "iam:Update*",
    ]
    resources = [
      "arn:${local.partition}:s3:::${local.prefix}-*-switches-*",
      "arn:${local.partition}:s3:::${local.prefix}-*-switches-*/*",
      "arn:${local.partition}:iam::${local.account_id}:role/${local.prefix}-*failover*",
      "arn:${local.partition}:iam::${local.account_id}:role/${local.prefix}-*failback*",
      "arn:${local.partition}:iam::${local.account_id}:role/${local.prefix}-*runbook*",
      "arn:${local.partition}:iam::${local.account_id}:role/${local.prefix}-ci-*",
    ]
  }
}

data "aws_iam_policy_document" "boundary_sre" {
  statement {
    sid       = "AllowScopedAccountActions"
    effect    = "Allow"
    actions   = ["*"]
    resources = ["*"]
  }

  statement {
    sid    = "DenyRoute53MutationsStaticStability"
    effect = "Deny"
    actions = [
      "route53:Change*",
      "route53:Create*",
      "route53:Delete*",
      "route53:Update*",
      "route53domains:*",
      "route53-recovery-control-config:*",
      "route53-recovery-cluster:*",
      "route53-recovery-readiness:*",
      "globalaccelerator:*",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "DenyCiBootstrapTampering"
    effect = "Deny"
    actions = [
      "iam:Delete*",
      "iam:Put*",
      "iam:Attach*",
      "iam:Detach*",
      "iam:Update*",
    ]
    resources = [
      "arn:${local.partition}:iam::${local.account_id}:role/${local.prefix}-ci-*",
      "arn:${local.partition}:iam::${local.account_id}:policy/${local.prefix}-ci-*",
    ]
  }
}

data "aws_iam_policy_document" "boundary_platform" {
  statement {
    sid       = "AllowPlatformAccountActions"
    effect    = "Allow"
    actions   = ["*"]
    resources = ["*"]
  }

  statement {
    sid    = "DenyForbiddenTrafficSteering"
    effect = "Deny"
    actions = [
      "route53-recovery-control-config:*",
      "route53-recovery-cluster:*",
      "route53-recovery-readiness:*",
      "globalaccelerator:*",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "DenyAccountOrgEscalation"
    effect = "Deny"
    actions = [
      "organizations:*",
      "account:*",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "boundary_app_ai" {
  name        = "${local.prefix}-ci-boundary-app-ai"
  description = "Permission boundary for booking and ai CI/CD roles"
  policy      = data.aws_iam_policy_document.boundary_app_ai.json
}

resource "aws_iam_policy" "boundary_data" {
  name        = "${local.prefix}-ci-boundary-data"
  description = "Permission boundary for data platform CI/CD role"
  policy      = data.aws_iam_policy_document.boundary_data.json
}

resource "aws_iam_policy" "boundary_sre" {
  name        = "${local.prefix}-ci-boundary-sre"
  description = "Permission boundary for SRE CI/CD role"
  policy      = data.aws_iam_policy_document.boundary_sre.json
}

resource "aws_iam_policy" "boundary_platform" {
  name        = "${local.prefix}-ci-boundary-platform"
  description = "Permission boundary for Platform & Network CI/CD role"
  policy      = data.aws_iam_policy_document.boundary_platform.json
}

locals {
  team_boundary_arns = {
    platform = aws_iam_policy.boundary_platform.arn
    data     = aws_iam_policy.boundary_data.arn
    booking  = aws_iam_policy.boundary_app_ai.arn
    ai       = aws_iam_policy.boundary_app_ai.arn
    sre      = aws_iam_policy.boundary_sre.arn
  }
}

# -----------------------------------------------------------------------------
# 4. OIDC Trust Policies (Plan vs Apply)
# -----------------------------------------------------------------------------

data "aws_iam_policy_document" "oidc_assume_plan" {
  statement {
    sid     = "GitHubActionsOidcPlan"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.plan_subjects
    }
  }
}

data "aws_iam_policy_document" "oidc_assume_apply" {
  statement {
    sid     = "GitHubActionsOidcApply"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.apply_subjects
    }
  }
}

# -----------------------------------------------------------------------------
# 5. Per-Team Plan Roles (ReadOnly + Native S3 State Lockfile Access)
# -----------------------------------------------------------------------------

resource "aws_iam_role" "ci_plan" {
  for_each = local.teams

  name                 = "${local.prefix}-ci-${each.key}-plan"
  description          = "GitHub Actions OIDC plan role for ${each.key}: ${each.value.description}"
  assume_role_policy   = data.aws_iam_policy_document.oidc_assume_plan.json
  permissions_boundary = local.team_boundary_arns[each.key]
  max_session_duration = var.max_session_duration_seconds
}

resource "aws_iam_role_policy_attachment" "ci_plan_readonly" {
  for_each = local.teams

  role       = aws_iam_role.ci_plan[each.key].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "tfstate_plan" {
  count = var.iac_state_backend == "s3-native" ? 1 : 0

  statement {
    sid       = "ListStateBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.tfstate[0].arn]
  }

  statement {
    sid       = "ReadAllStateForDependencies"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.tfstate[0].arn}/*"]
  }

  statement {
    sid    = "ManageNativeLockfilesOnly"
    effect = "Allow"
    actions = [
      "s3:PutObject",
      "s3:DeleteObject",
    ]
    resources = ["${aws_s3_bucket.tfstate[0].arn}/*.tflock"]
  }

  statement {
    sid    = "UseStateKmsKey"
    effect = "Allow"
    actions = [
      "kms:Decrypt",
      "kms:GenerateDataKey",
      "kms:DescribeKey",
    ]
    resources = [aws_kms_key.tfstate[0].arn]
  }
}

resource "aws_iam_policy" "tfstate_plan" {
  count = var.iac_state_backend == "s3-native" ? 1 : 0

  name        = "${local.prefix}-ci-tfstate-plan"
  description = "Read-only Terraform state plus native .tflock lockfile permissions"
  policy      = data.aws_iam_policy_document.tfstate_plan[0].json
}

resource "aws_iam_role_policy_attachment" "ci_plan_tfstate" {
  for_each = var.iac_state_backend == "s3-native" ? local.teams : {}

  role       = aws_iam_role.ci_plan[each.key].name
  policy_arn = aws_iam_policy.tfstate_plan[0].arn
}

# -----------------------------------------------------------------------------
# 6. Per-Team Apply Roles (Least-Privilege Team Scope + Permission Boundary)
# -----------------------------------------------------------------------------

resource "aws_iam_role" "ci_apply" {
  for_each = local.teams

  name                 = "${local.prefix}-ci-${each.key}-apply"
  description          = "GitHub Actions OIDC apply role for ${each.key}: ${each.value.description}"
  assume_role_policy   = data.aws_iam_policy_document.oidc_assume_apply.json
  permissions_boundary = local.team_boundary_arns[each.key]
  max_session_duration = var.max_session_duration_seconds
}

data "aws_iam_policy_document" "tfstate_apply" {
  for_each = var.iac_state_backend == "s3-native" ? local.teams : {}

  statement {
    sid       = "ListStateBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.tfstate[0].arn]
  }

  statement {
    sid       = "ReadCrossStackStateOutputs"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.tfstate[0].arn}/*"]
  }

  statement {
    sid    = "WriteOwnedTeamStatePrefixesOnly"
    effect = "Allow"
    actions = [
      "s3:PutObject",
      "s3:DeleteObject",
    ]
    resources = [
      for p in each.value.state_prefixes : "${aws_s3_bucket.tfstate[0].arn}/${p}"
    ]
  }

  statement {
    sid    = "UseStateKmsKey"
    effect = "Allow"
    actions = [
      "kms:Decrypt",
      "kms:GenerateDataKey",
      "kms:DescribeKey",
    ]
    resources = [aws_kms_key.tfstate[0].arn]
  }
}

resource "aws_iam_policy" "tfstate_apply" {
  for_each = var.iac_state_backend == "s3-native" ? local.teams : {}

  name        = "${local.prefix}-ci-${each.key}-tfstate-apply"
  description = "Scoped Terraform state write access for team ${each.key}"
  policy      = data.aws_iam_policy_document.tfstate_apply[each.key].json
}

resource "aws_iam_role_policy_attachment" "ci_apply_tfstate" {
  for_each = var.iac_state_backend == "s3-native" ? local.teams : {}

  role       = aws_iam_role.ci_apply[each.key].name
  policy_arn = aws_iam_policy.tfstate_apply[each.key].arn
}

# Domain-scoped service permissions per team (further constrained by permission boundaries).
data "aws_iam_policy_document" "team_apply_permissions" {
  for_each = {
    platform = [
      "ec2:*",
      "kms:*",
      "ecr:*",
      "ecs:*",
      "route53:*",
      "s3:*",
      "sns:*",
      "logs:*",
      "ssm:*",
      "cloudwatch:*",
      "budgets:*",
      "iam:*",
      "secretsmanager:*",
      "servicequotas:Get*",
    ]
    data = [
      "rds:*",
      "secretsmanager:*",
      "s3:*",
      "kafka:*",
      "kafka-cluster:*",
      "es:*",
      "aoss:*",
      "elasticache:*",
      "kinesisanalytics:*",
      "glue:*",
      "athena:*",
      "lambda:*",
      "ec2:CreateSecurityGroup",
      "ec2:DeleteSecurityGroup",
      "ec2:AuthorizeSecurityGroup*",
      "ec2:RevokeSecurityGroup*",
      "ec2:Describe*",
      "ec2:CreateTags",
      "ec2:DeleteTags",
      "logs:*",
      "ssm:*",
      "cloudwatch:*",
      "kms:Decrypt",
      "kms:Encrypt",
      "kms:GenerateDataKey*",
      "kms:DescribeKey",
      "kms:CreateGrant",
      "iam:CreateRole",
      "iam:DeleteRole",
      "iam:Get*",
      "iam:List*",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:CreatePolicy",
      "iam:DeletePolicy",
      "iam:CreatePolicyVersion",
      "iam:DeletePolicyVersion",
      "iam:PassRole",
      "iam:Tag*",
      "iam:Untag*",
    ]
    booking = [
      "ecs:*",
      "ecr:Get*",
      "ecr:Batch*",
      "ecr:Describe*",
      "ecr:PutImage",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "elasticloadbalancing:*",
      "acm:*",
      "sns:*",
      "sqs:*",
      "lambda:*",
      "application-autoscaling:*",
      "ec2:CreateSecurityGroup",
      "ec2:DeleteSecurityGroup",
      "ec2:AuthorizeSecurityGroup*",
      "ec2:RevokeSecurityGroup*",
      "ec2:Describe*",
      "ec2:CreateTags",
      "ec2:DeleteTags",
      "logs:*",
      "ssm:*",
      "cloudwatch:*",
      "secretsmanager:GetSecretValue",
      "secretsmanager:DescribeSecret",
      "kms:Decrypt",
      "kms:GenerateDataKey*",
      "kms:DescribeKey",
      "iam:CreateRole",
      "iam:DeleteRole",
      "iam:Get*",
      "iam:List*",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:CreatePolicy",
      "iam:DeletePolicy",
      "iam:CreatePolicyVersion",
      "iam:DeletePolicyVersion",
      "iam:PassRole",
      "iam:Tag*",
      "iam:Untag*",
    ]
    ai = [
      "bedrock:*",
      "bedrock-agentcore:*",
      "s3vectors:*",
      "s3:*",
      "kinesis:*",
      "connect:*",
      "lex:*",
      "lambda:*",
      "ecr:Get*",
      "ecr:Batch*",
      "ecr:Describe*",
      "ecr:PutImage",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ec2:CreateVpcEndpoint",
      "ec2:DeleteVpcEndpoints",
      "ec2:ModifyVpcEndpoint",
      "ec2:CreateSecurityGroup",
      "ec2:DeleteSecurityGroup",
      "ec2:AuthorizeSecurityGroup*",
      "ec2:RevokeSecurityGroup*",
      "ec2:Describe*",
      "ec2:CreateTags",
      "ec2:DeleteTags",
      "logs:*",
      "ssm:*",
      "cloudwatch:*",
      "kms:Decrypt",
      "kms:GenerateDataKey*",
      "kms:DescribeKey",
      "iam:CreateRole",
      "iam:DeleteRole",
      "iam:Get*",
      "iam:List*",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:CreatePolicy",
      "iam:DeletePolicy",
      "iam:CreatePolicyVersion",
      "iam:DeletePolicyVersion",
      "iam:PassRole",
      "iam:Tag*",
      "iam:Untag*",
    ]
    sre = [
      "cloudwatch:*",
      "synthetics:*",
      "fis:*",
      "airflow:*",
      "lambda:*",
      "sns:*",
      "sqs:*",
      "ssm:*",
      "logs:*",
      "s3:*",
      "ec2:CreateSecurityGroup",
      "ec2:DeleteSecurityGroup",
      "ec2:AuthorizeSecurityGroup*",
      "ec2:RevokeSecurityGroup*",
      "ec2:Describe*",
      "ec2:CreateTags",
      "ec2:DeleteTags",
      "kms:Decrypt",
      "kms:GenerateDataKey*",
      "kms:DescribeKey",
      "iam:CreateRole",
      "iam:DeleteRole",
      "iam:Get*",
      "iam:List*",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:CreatePolicy",
      "iam:DeletePolicy",
      "iam:CreatePolicyVersion",
      "iam:DeletePolicyVersion",
      "iam:PassRole",
      "iam:Tag*",
      "iam:Untag*",
    ]
  }

  statement {
    sid       = "TeamDomainPermissions"
    effect    = "Allow"
    actions   = each.value
    resources = ["*"]
  }
}

resource "aws_iam_policy" "team_apply" {
  for_each = local.teams

  name        = "${local.prefix}-ci-${each.key}-apply"
  description = "Least-privilege apply permissions for team ${each.key}"
  policy      = data.aws_iam_policy_document.team_apply_permissions[each.key].json
}

resource "aws_iam_role_policy_attachment" "ci_apply_domain" {
  for_each = local.teams

  role       = aws_iam_role.ci_apply[each.key].name
  policy_arn = aws_iam_policy.team_apply[each.key].arn
}
