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

variable "public_domain" {
  type = string
}

variable "canary_source_dir" {
  description = "Path to canaries/probe/ directory."
  type        = string
}

variable "services" {
  type = list(string)
}

variable "kms_key_arn" {
  type = string
}

variable "paging_topic_arn" {
  type = string
}

variable "failover_lambda_arn" {
  type = string
}

variable "canary_period_seconds" {
  type    = number
  default = 60
}

variable "hold_time_seconds" {
  type    = number
  default = 180
}

variable "force_destroy" {
  type    = bool
  default = true
}
