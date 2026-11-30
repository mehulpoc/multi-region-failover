variable "project" {
  description = "Project tag value."
  type        = string
  default     = "multi-region-failover"
}

variable "org" {
  description = "Organization short prefix (lowercase alphanumeric)."
  type        = string
  default     = "acme"
}

variable "app" {
  description = "Application identifier."
  type        = string
  default     = "hotel-booking"
}

variable "app_short" {
  description = "Short application identifier used in resource names."
  type        = string
  default     = "app1"
}

variable "state_region" {
  description = "AWS Region hosting the Terraform state bucket (standby/control-plane Region)."
  type        = string
  default     = "us-west-2"
}

variable "github_org" {
  description = "GitHub organization or user owning this repository."
  type        = string
  default     = "acme"
}

variable "github_repo" {
  description = "GitHub repository name."
  type        = string
  default     = "multi-region-failover"
}

variable "iac_state_backend" {
  description = "Remote state backend: s3-native or hcp-terraform."
  type        = string
  default     = "s3-native"
}

variable "create_oidc_provider" {
  description = "Create the GitHub Actions OIDC provider (set false if one already exists in this AWS account)."
  type        = bool
  default     = true
}

variable "existing_oidc_provider_arn" {
  description = "ARN of existing GitHub Actions OIDC provider when create_oidc_provider is false."
  type        = string
  default     = ""
}
