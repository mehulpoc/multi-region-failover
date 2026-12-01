variable "region" {
  type = string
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

variable "env_prefix" {
  type = string
}

variable "ssm_prefix" {
  type = string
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

variable "aurora_min_acu" {
  type    = number
  default = 0.5
}

variable "aurora_max_acu" {
  type    = number
  default = 2
}

variable "aurora_deletion_protection" {
  type    = bool
  default = false
}

variable "aurora_backup_retention" {
  type    = number
  default = 1
}

variable "enable_write_forwarding" {
  type    = bool
  default = false
}

variable "log_retention_days" {
  type    = number
  default = 7
}
