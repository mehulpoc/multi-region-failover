variable "name" {
  description = "Lambda function and IAM role naming prefix."
  type        = string
}

variable "source_dir" {
  description = "Path to the switch-guard Lambda Python source directory."
  type        = string
}

variable "local_switch_bucket_name" {
  description = "Name of the S3 switch bucket in this Region watched by this switch-guard Lambda."
  type        = string
}

variable "local_switch_bucket_arn" {
  description = "ARN of the S3 switch bucket in this Region."
  type        = string
}

variable "peer_switch_bucket_name" {
  description = "Name of the peer Region S3 switch bucket inspected read-only."
  type        = string
}

variable "peer_switch_bucket_arn" {
  description = "ARN of the peer Region S3 switch bucket."
  type        = string
}

variable "local_bucket_region" {
  description = "AWS Region where local_switch_bucket_name and this Lambda reside."
  type        = string
}

variable "peer_bucket_region" {
  description = "AWS Region where peer_switch_bucket_name resides."
  type        = string
}

variable "local_target_region" {
  description = "Region whose switches live in local_switch_bucket_name (cross-Region placement)."
  type        = string
}

variable "peer_target_region" {
  description = "Region whose switches live in peer_switch_bucket_name."
  type        = string
}

variable "paging_topic_arn" {
  description = "SNS paging topic ARN alerted immediately if both Regions are STATE=OFF."
  type        = string
}

variable "log_retention_days" {
  description = "CloudWatch log retention in days."
  type        = number
  default     = 14
}
