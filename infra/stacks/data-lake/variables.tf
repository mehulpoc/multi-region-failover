variable "region" {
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

variable "start_flink_on_create" {
  type    = bool
  default = false
}

variable "enable_glue_schedule" {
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

variable "msk_bootstrap_brokers_sasl_iam" {
  type    = string
  default = ""
}

variable "msk_cluster_arn" {
  type    = string
  default = ""
}

variable "msk_security_group_id" {
  type    = string
  default = ""
}

variable "log_retention_days" {
  type    = number
  default = 7
}
