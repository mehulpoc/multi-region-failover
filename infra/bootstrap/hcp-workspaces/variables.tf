variable "org" {
  description = "Organization short prefix (must match infra/live/org.hcl)."
  type        = string
  default     = "acme"
}

variable "app_short" {
  description = "Short application identifier (must match infra/live/org.hcl)."
  type        = string
  default     = "app1"
}

variable "env" {
  description = "Target environment name (dev, test, qa, stage, prod)."
  type        = string

  validation {
    condition     = contains(["dev", "test", "qa", "stage", "prod"], var.env)
    error_message = "env must be one of: dev, test, qa, stage, prod."
  }
}

variable "hcp_organization" {
  description = "HCP Terraform (Terraform Cloud) organization name."
  type        = string
}

variable "hcp_hostname" {
  description = "HCP Terraform hostname."
  type        = string
  default     = "app.terraform.io"
}

variable "execution_mode" {
  description = "Workspace execution mode: 'local' (recommended for Terragrunt + GitHub Actions OIDC) or 'remote'."
  type        = string
  default     = "local"

  validation {
    condition     = contains(["local", "remote"], var.execution_mode)
    error_message = "execution_mode must be 'local' or 'remote'."
  }
}

variable "terraform_version" {
  description = "Pinned Terraform version for HCP workspaces."
  type        = string
  default     = "1.11.4"
}
