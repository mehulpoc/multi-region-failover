variable "org" {
  description = "Organization short prefix (lowercase alphanumeric)."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.org))
    error_message = "org must be lowercase alphanumeric with optional hyphens."
  }
}

variable "app" {
  description = "Application identifier (e.g., hotel-booking)."
  type        = string
}

variable "app_short" {
  description = "Short application identifier used in resource names (e.g., app1)."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]+$", var.app_short)) && length(var.app_short) <= 12
    error_message = "app_short must be lowercase alphanumeric and at most 12 characters."
  }
}

variable "env" {
  description = "Target environment name (dev, test, qa, stage, prod)."
  type        = string

  validation {
    condition     = contains(["dev", "test", "qa", "stage", "prod"], var.env)
    error_message = "env must be one of: dev, test, qa, stage, prod."
  }
}

variable "github_org" {
  description = "GitHub organization or user owning the repository for OIDC trust."
  type        = string
}

variable "github_repo" {
  description = "GitHub repository name for OIDC trust."
  type        = string
}

variable "iac_state_backend" {
  description = "Remote state backend mode: s3-native or hcp-terraform."
  type        = string
  default     = "s3-native"

  validation {
    condition     = contains(["s3-native", "hcp-terraform"], var.iac_state_backend)
    error_message = "iac_state_backend must be s3-native or hcp-terraform."
  }
}

variable "create_oidc_provider" {
  description = "Whether to create the GitHub Actions IAM OIDC provider in this AWS account."
  type        = bool
  default     = true
}

variable "existing_oidc_provider_arn" {
  description = "Existing GitHub Actions OIDC provider ARN when create_oidc_provider is false."
  type        = string
  default     = ""
}

variable "allow_main_branch_apply" {
  description = "Allow apply roles to be assumed directly from refs/heads/main (enabled for dev only)."
  type        = bool
  default     = false
}

variable "state_force_destroy" {
  description = "Allow destroying non-empty Terraform state bucket (must be false for stage and prod)."
  type        = bool
  default     = false

  validation {
    condition     = !(contains(["stage", "prod"], var.env) && var.state_force_destroy)
    error_message = "state_force_destroy must be false for stage and prod environments."
  }
}

variable "state_noncurrent_retention_days" {
  description = "Number of days to retain noncurrent Terraform state object versions."
  type        = number
  default     = 30
}

variable "kms_deletion_window_days" {
  description = "KMS key deletion window in days."
  type        = number
  default     = 30
}

variable "max_session_duration_seconds" {
  description = "Maximum STS session duration in seconds for CI/CD OIDC roles."
  type        = number
  default     = 3600
}
