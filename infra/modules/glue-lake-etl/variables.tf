variable "name_prefix" {
  type = string
}

variable "ssm_prefix" {
  type = string
}

variable "lake_bucket_name" {
  type = string
}

variable "lake_bucket_arn" {
  type = string
}

variable "glue_database_name" {
  type = string
}

variable "kms_key_arn" {
  type = string
}

variable "script_source_path" {
  description = "Local path to glue/booking-daily/booking_daily.py."
  type        = string
}

variable "enable_schedule" {
  description = "Enable Glue native SCHEDULED trigger (true in primary, false/paused in standby; NO EventBridge)."
  type        = bool
  default     = false
}

variable "schedule_cron" {
  description = "Glue native cron schedule for daily curated MERGE INTO ETL."
  type        = string
  default     = "cron(15 2 * * ? *)"
}
