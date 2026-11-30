variable "org" {
  description = "Organization short prefix."
  type        = string
}

variable "app_short" {
  description = "Short application identifier."
  type        = string
}

variable "env" {
  description = "Environment name (dev|test|qa|stage|prod)."
  type        = string
}

variable "region" {
  description = "Target AWS Region for this foundation stack."
  type        = string
}

variable "primary_region" {
  description = "Primary AWS Region (us-east-1)."
  type        = string
  default     = "us-east-1"
}

variable "standby_region" {
  description = "Standby AWS Region (us-west-2)."
  type        = string
  default     = "us-west-2"
}

variable "name_prefix" {
  description = "Regional naming prefix (<org>-<app>-<env>-<region_short>)."
  type        = string
}

variable "env_prefix" {
  description = "Environment naming prefix (<org>-<app>-<env>)."
  type        = string
}

variable "ssm_prefix" {
  description = "Regional SSM Parameter Store prefix (/<org>/<app>/<env>/<region>)."
  type        = string
}

variable "services" {
  description = "List of the 6 core microservices (used to pre-create CloudWatch log groups and ECR repos)."
  type        = list(string)
}

variable "vpc_cidr" {
  description = "IPv4 CIDR block for this Region's VPC."
  type        = string
}

variable "log_retention_days" {
  description = "CloudWatch Logs retention in days."
  type        = number
  default     = 7
}

variable "alert_email" {
  description = "Optional email address subscribed to this Region's SNS paging topic."
  type        = string
  default     = ""
}

variable "is_primary_region" {
  description = "True in primary Region (creates primary KMS MRK, ECR repos+replication, admin token secret)."
  type        = bool
  default     = true
}

variable "primary_kms_key_arn" {
  description = "Primary KMS MRK ARN passed into standby Region to create the regional replica key."
  type        = string
  default     = null
}

variable "replicate_ecr_to" {
  description = "Destination Region for ECR cross-Region replication (primary Region only)."
  type        = string
  default     = null
}
