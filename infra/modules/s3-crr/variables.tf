variable "name_prefix" {
  description = "Naming prefix for IAM replication roles (e.g., acme-app1-dev)."
  type        = string
}

variable "primary_bucket_name" {
  description = "Globally unique S3 bucket name in primary Region."
  type        = string
}

variable "standby_bucket_name" {
  description = "Globally unique S3 bucket name in standby Region."
  type        = string
}

variable "primary_kms_key_arn" {
  description = "Primary Region KMS MRK ARN."
  type        = string
}

variable "standby_kms_key_arn" {
  description = "Standby Region KMS MRK replica ARN."
  type        = string
}

variable "enable_rtc" {
  description = "Enable S3 Replication Time Control (15-minute SLA) on both replication directions."
  type        = bool
  default     = false
}

variable "force_destroy" {
  description = "Allow destroying non-empty buckets (false for stage/prod)."
  type        = bool
  default     = false
}
