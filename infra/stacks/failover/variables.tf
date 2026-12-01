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

variable "org" {
  type = string
}

variable "app_short" {
  type = string
}

variable "env" {
  type = string
}

variable "env_prefix" {
  type = string
}

variable "ssm_prefix" {
  type = string
}

variable "public_domain" {
  type = string
}

variable "services" {
  type = list(string)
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

variable "global_cluster_id" {
  type = string
}

variable "standby_db_cluster_arn" {
  type = string
}

variable "standby_rds_proxy_endpoint" {
  type = string
}

variable "notices_esm_uuid" {
  type = string
}

variable "ecs_cluster_name" {
  type = string
}

variable "ecs_active_desired" {
  type = number
}

variable "ecs_standby_desired" {
  type = number
}

variable "primary_switch_bucket_name" {
  type = string
}

variable "primary_switch_bucket_arn" {
  type = string
}

variable "auto_failover_armed" {
  type    = bool
  default = false
}

variable "log_retention_days" {
  type    = number
  default = 7
}
