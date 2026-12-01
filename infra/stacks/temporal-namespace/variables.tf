variable "region" {
  type    = string
  default = "us-west-2"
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

variable "enabled" {
  description = "Provision Temporal Cloud multi-region namespace and regional SSM worker polling flags."
  type        = bool
  default     = false
}

variable "retention_days" {
  description = "Temporal workflow history retention in days."
  type        = number
  default     = 7
}

variable "create_temporal_secret" {
  description = "Create placeholder Secrets Manager replica (<org>/<app>/<env>/temporal) for API key / namespace config."
  type        = bool
  default     = true
}
