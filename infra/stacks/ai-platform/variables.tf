variable "region" {
  type = string
}

variable "primary_region" {
  type    = string
  default = "us-east-1"
}

variable "standby_region" {
  type    = string
  default = "us-west-2"
}

variable "peer_region" {
  type    = string
  default = null
}

variable "org" {
  type = string
}

variable "app_short" {
  type = string
}

variable "env" {
  type = string
}

variable "name_prefix" {
  type = string
}

variable "ssm_prefix" {
  type = string
}

variable "enabled" {
  type    = bool
  default = false
}

variable "is_primary" {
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

variable "svc_api_log_group" {
  type = string
}

variable "log_retention_days" {
  type    = number
  default = 7
}
