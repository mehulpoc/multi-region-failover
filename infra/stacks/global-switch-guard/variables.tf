variable "env_prefix" {
  description = "Environment naming prefix (<org>-<app>-<env>)."
  type        = string
}

variable "primary_region" {
  description = "Primary serving AWS Region (us-east-1)."
  type        = string
  default     = "us-east-1"
}

variable "standby_region" {
  description = "Standby / control-plane AWS Region (us-west-2)."
  type        = string
  default     = "us-west-2"
}

variable "primary_switch_bucket_name" {
  description = "Name of the S3 switch bucket holding us-east-1 switches (located in us-west-2)."
  type        = string
}

variable "primary_switch_bucket_arn" {
  description = "ARN of the S3 switch bucket holding us-east-1 switches (located in us-west-2)."
  type        = string
}

variable "standby_switch_bucket_name" {
  description = "Name of the S3 switch bucket holding us-west-2 switches (located in us-east-1)."
  type        = string
}

variable "standby_switch_bucket_arn" {
  description = "ARN of the S3 switch bucket holding us-west-2 switches (located in us-east-1)."
  type        = string
}

variable "primary_paging_topic_arn" {
  description = "Primary Region (us-east-1) SNS paging topic ARN."
  type        = string
}

variable "standby_paging_topic_arn" {
  description = "Standby Region (us-west-2) SNS paging topic ARN."
  type        = string
}

variable "log_retention_days" {
  description = "CloudWatch log retention in days."
  type        = number
  default     = 14
}
