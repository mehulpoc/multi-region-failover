# Optional HCP Terraform Project & Workspaces bootstrapper (used ONLY when IAC_STATE_BACKEND=hcp-terraform).
# Creates one isolated workspace per <env>/<region>/<layer> matching infra/live/root.hcl's
# deterministic hcp_workspace_name contract: <org>-<app_short>-<env>-<region>-<layer>.

locals {
  base_stack_slugs = [
    "global-00-peering-iam",
    "global-10-switches-dns",
    "global-15-documents-crr",
    "global-25-switch-guard",
    "temporal-namespace",
    "us-east-1-00-foundation",
    "us-east-1-10-database",
    "us-east-1-20-streaming",
    "us-east-1-25-data-lake",
    "us-east-1-30-messaging",
    "us-east-1-35-ai-platform",
    "us-east-1-40-application",
    "us-east-1-45-booking-agent",
    "us-east-1-50-fis-drills",
    "us-west-2-00-foundation",
    "us-west-2-10-database",
    "us-west-2-20-streaming",
    "us-west-2-25-data-lake",
    "us-west-2-30-messaging",
    "us-west-2-35-ai-platform",
    "us-west-2-40-application",
    "us-west-2-45-booking-agent",
    "us-west-2-50-failover",
    "us-west-2-55-dashboard",
    "us-west-2-60-drill-readiness",
  ]

  # prod omits us-east-2/loadgen (Section 2.1 guardrail)
  stack_slugs = var.env == "prod" ? local.base_stack_slugs : concat(local.base_stack_slugs, ["us-east-2-loadgen"])

  workspace_names = {
    for slug in local.stack_slugs :
    slug => "${var.org}-${var.app_short}-${var.env}-${slug}"
  }
}

resource "tfe_project" "env" {
  organization = var.hcp_organization
  name         = "${var.org}-${var.app_short}-${var.env}"
}

resource "tfe_workspace" "stack" {
  for_each = local.workspace_names

  organization      = var.hcp_organization
  project_id        = tfe_project.env.id
  name              = each.value
  terraform_version = var.terraform_version
  auto_apply        = false
  tag_names         = [var.org, var.app_short, var.env, each.key]
}

resource "tfe_workspace_settings" "stack" {
  for_each = tfe_workspace.stack

  workspace_id        = each.value.id
  execution_mode      = var.execution_mode
  global_remote_state = false
}
