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

variable "primary_region" {
  type    = string
  default = "us-east-1"
}

variable "standby_region" {
  type    = string
  default = "us-west-2"
}

variable "ssm_prefix" {
  type = string
}

variable "source_dir" {
  description = "Path to lambdas/runbook/ directory."
  type        = string
}

variable "kms_key_arn" {
  type = string
}

variable "paging_topic_arn" {
  type = string
}

variable "primary_switch_bucket_name" {
  type = string
}

variable "primary_switch_bucket_arn" {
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

variable "services" {
  type = list(string)
}

variable "auto_failover_armed" {
  type    = bool
  default = false
}

variable "log_retention_days" {
  type    = number
  default = 7
}
