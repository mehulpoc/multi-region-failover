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

variable "env_prefix" {
  description = "Environment naming prefix (<org>-<app>-<env>)."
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

variable "primary_kms_key_arn" {
  description = "Primary Region KMS MRK ARN."
  type        = string
}

variable "standby_kms_key_arn" {
  description = "Standby Region KMS MRK replica ARN."
  type        = string
}
