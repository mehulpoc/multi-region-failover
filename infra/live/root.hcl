# Root Terragrunt configuration shared by every <env>/<region>/<service> unit.
# Guarantees:
#   - Isolated state file per directory (zero state contention across teams)
#   - S3 remote state in standby/control-plane Region (us-west-2) with Terraform >= 1.11 native lockfile
#   - Mandatory AWS default_tags on every provider (Section 2.2)
#   - Centralized naming & SSM Parameter Store contract namespace

locals {
  org_vars    = read_terragrunt_config(find_in_parent_folders("org.hcl"))
  env_vars    = read_terragrunt_config(find_in_parent_folders("env.hcl"))
  region_vars = read_terragrunt_config(find_in_parent_folders("region.hcl"))

  project           = local.org_vars.locals.project
  org               = local.org_vars.locals.org
  app               = local.org_vars.locals.app
  app_short         = local.org_vars.locals.app_short
  primary_region    = local.org_vars.locals.primary_region
  standby_region    = local.org_vars.locals.standby_region
  loadgen_region    = local.org_vars.locals.loadgen_region
  iac_state_backend = local.org_vars.locals.iac_state_backend
  hcp_organization  = local.org_vars.locals.hcp_organization
  hcp_hostname      = local.org_vars.locals.hcp_hostname

  env        = local.env_vars.locals.env
  account_id = local.env_vars.locals.account_id

  aws_region   = local.region_vars.locals.region
  region_short = local.region_vars.locals.region_short
  region_role  = local.region_vars.locals.region_role
  peer_region  = try(local.region_vars.locals.peer_region, null)

  # Owner team can be overridden per stack via _envcommon/*.hcl -> locals.owner_team
  stack_path = path_relative_to_include()
  owner_team = (
    can(regex("(00-foundation|00-peering-iam|10-switches-dns|loadgen)", local.stack_path)) ? "platform" :
    can(regex("(10-database|20-streaming|25-data-lake|15-documents-crr)", local.stack_path)) ? "data" :
    can(regex("(30-messaging|40-application|temporal/namespace)", local.stack_path)) ? "booking" :
    can(regex("(35-ai-platform|45-booking-agent)", local.stack_path)) ? "ai-cx" :
    "sre"
  )

  # Relative key inside the environment account: <region>/<service>/terraform.tfstate
  stack_rel_path     = replace(local.stack_path, "${local.env}/", "")
  state_key          = "${local.stack_rel_path}/terraform.tfstate"
  hcp_workspace_name = "${local.org}-${local.app_short}-${local.env}-${replace(local.stack_rel_path, "/", "-")}"

  # State bucket lives in standby/control-plane Region (us-west-2) for static stability (s3-native mode).
  state_bucket = "${local.org}-${local.app_short}-${local.env}-tfstate-${local.account_id}"

  # Naming & SSM contract conventions (Section 2.2)
  name_prefix = "${local.org}-${local.app_short}-${local.env}-${local.region_short}"
  env_prefix  = "${local.org}-${local.app_short}-${local.env}"
  ssm_prefix  = "/${local.org}/${local.app_short}/${local.env}/${local.aws_region}"
}

# Dual-backend generator supporting both:
#   1. s3-native (default): per-account S3 bucket in us-west-2 with Terraform >= 1.11 native lockfile
#   2. hcp-terraform (optional): HCP Terraform / Terraform Cloud workspace per <env>/<region>/<service>
# Switch at deploy time via IAC_STATE_BACKEND=hcp-terraform (or org.hcl).
generate "backend" {
  path      = "backend.tf"
  if_exists = "overwrite_terragrunt"
  contents = local.iac_state_backend == "hcp-terraform" ? <<-EOF
    terraform {
      cloud {
        hostname     = "${local.hcp_hostname}"
        organization = "${local.hcp_organization}"

        workspaces {
          name = "${local.hcp_workspace_name}"
        }
      }
    }
  EOF
  : <<-EOF
    terraform {
      backend "s3" {
        bucket       = "${local.state_bucket}"
        key          = "${local.state_key}"
        region       = "${local.standby_region}"
        encrypt      = true
        use_lockfile = true
      }
    }
  EOF
}

generate "versions" {
  path      = "versions_override.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<-EOF
    terraform {
      required_version = ">= 1.11.0"
    }
  EOF
}

generate "provider" {
  path      = "provider.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<-EOF
    provider "aws" {
      region = "${local.aws_region}"

      allowed_account_ids = "${local.account_id}" == "000000000000" ? null : ["${local.account_id}"]

      default_tags {
        tags = {
          project     = "${local.project}"
          app         = "${local.app_short}"
          env         = "${local.env}"
          team        = "${local.owner_team}"
          region-role = "${local.region_role}"
          managed-by  = "terraform"
        }
      }
    }

    provider "aws" {
      alias  = "primary"
      region = "${local.primary_region}"

      allowed_account_ids = "${local.account_id}" == "000000000000" ? null : ["${local.account_id}"]

      default_tags {
        tags = {
          project     = "${local.project}"
          app         = "${local.app_short}"
          env         = "${local.env}"
          team        = "${local.owner_team}"
          region-role = "primary"
          managed-by  = "terraform"
        }
      }
    }

    provider "aws" {
      alias  = "standby"
      region = "${local.standby_region}"

      allowed_account_ids = "${local.account_id}" == "000000000000" ? null : ["${local.account_id}"]

      default_tags {
        tags = {
          project     = "${local.project}"
          app         = "${local.app_short}"
          env         = "${local.env}"
          team        = "${local.owner_team}"
          region-role = "standby"
          managed-by  = "terraform"
        }
      }
    }
  EOF
}

# Common inputs available to every stack (stacks declare the variables they consume).
inputs = {
  project        = local.project
  org            = local.org
  app            = local.app
  app_short      = local.app_short
  env            = local.env
  owner_team     = local.owner_team
  region         = local.aws_region
  region_short   = local.region_short
  region_role    = local.region_role
  primary_region = local.primary_region
  standby_region = local.standby_region
  peer_region    = local.peer_region
  name_prefix    = local.name_prefix
  env_prefix     = local.env_prefix
  ssm_prefix     = local.ssm_prefix
  public_domain  = local.env_vars.locals.public_domain
  private_domain = local.env_vars.locals.private_domain
  services       = local.org_vars.locals.services
}
