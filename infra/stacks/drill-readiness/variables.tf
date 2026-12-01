variable "region" {
  type = string
}

variable "env" {
  type = string
}

variable "name_prefix" {
  type = string
}

variable "enabled" {
  type    = bool
  default = false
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

variable "primary_switch_bucket_arn" {
  type = string
}

variable "log_retention_days" {
  type    = number
  default = 7
}
