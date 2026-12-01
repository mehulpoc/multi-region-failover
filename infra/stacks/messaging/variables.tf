variable "region" {
  type = string
}

variable "name_prefix" {
  type = string
}

variable "ssm_prefix" {
  type = string
}

variable "is_primary" {
  type = bool
}

variable "enable_notices_esm" {
  type = bool
}

variable "vpc_id" {
  type = string
}

variable "private_subnet_ids" {
  type = list(string)
}

variable "kms_key_arn" {
  type = string
}

variable "paging_topic_arn" {
  type = string
}

variable "ledger_bucket_name" {
  type = string
}

variable "ledger_bucket_arn" {
  type = string
}

variable "log_retention_days" {
  type    = number
  default = 7
}
