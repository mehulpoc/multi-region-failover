variable "name_prefix" {
  description = "Regional naming prefix (<org>-<app>-<env>-<region_short>)."
  type        = string
}

variable "ssm_prefix" {
  description = "Regional SSM Parameter Store prefix (/<org>/<app>/<env>/<region>)."
  type        = string
}

variable "source_dir" {
  description = "Path to lambdas/notices/ Python source directory."
  type        = string
}

variable "kms_key_arn" {
  description = "Regional KMS MRK ARN for SNS, SQS, and CloudWatch Logs."
  type        = string
}

variable "paging_topic_arn" {
  description = "Regional SNS paging topic ARN for queue-age alarms (T6)."
  type        = string
}

variable "ledger_bucket_name" {
  description = "Regional CRR documents/ledger S3 bucket name for conditional-put notices/<eventId>."
  type        = string
}

variable "ledger_bucket_arn" {
  description = "Regional CRR documents/ledger S3 bucket ARN."
  type        = string
}

variable "enable_notices_esm" {
  description = "Whether the notices Lambda SQS Event Source Mapping starts enabled (true in primary, false in warm standby)."
  type        = bool
  default     = true
}

variable "log_retention_days" {
  description = "CloudWatch log retention in days."
  type        = number
  default     = 7
}

variable "queue_age_alarm_threshold_seconds" {
  description = "Queue oldest message age threshold in seconds that pages operators (T6)."
  type        = number
  default     = 120
}
