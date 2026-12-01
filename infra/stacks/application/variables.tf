variable "region" {
  type = string
}

variable "region_short" {
  type = string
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

variable "public_subnet_ids" {
  type = list(string)
}

variable "private_subnet_ids" {
  type = list(string)
}

variable "kms_key_arn" {
  type = string
}

variable "public_domain" {
  type = string
}

variable "private_domain" {
  type = string
}

variable "public_zone_id" {
  type = string
}

variable "private_zone_id" {
  type = string
}

variable "services" {
  type = list(string)
}

variable "ecr_repository_urls" {
  type    = map(string)
  default = {}
}

variable "image_tag" {
  type    = string
  default = "sha-bootstrap"
}

variable "service_log_group_names" {
  type    = map(string)
  default = {}
}

variable "primary_switch_bucket_name" {
  type = string
}

variable "standby_switch_bucket_name" {
  type = string
}

variable "desired_count" {
  type    = number
  default = 1
}

variable "active_desired_count" {
  type    = number
  default = 2
}

variable "stripe_allow_live_keys" {
  type    = bool
  default = false
}

variable "enable_temporal" {
  type    = bool
  default = false
}

# Section 3.3 #1: payments and temporal are optional input objects on 40-application
# looking up Secrets Manager replicas (<org>/<app>/<env>/stripe, <org>/<app>/<env>/temporal).
variable "payments" {
  description = "Optional Stripe payments wiring (looks up existing Secrets Manager replica when enabled)."
  type = object({
    enabled     = bool
    secret_name = optional(string)
  })
  default = {
    enabled = false
  }
}

variable "temporal" {
  description = "Optional Temporal Cloud wiring (looks up existing Secrets Manager replica when enabled)."
  type = object({
    enabled     = bool
    secret_name = optional(string)
  })
  default = {
    enabled = false
  }
}

variable "capability_wiring" {
  type = map(map(object({
    managed_policy_arns = optional(list(string), [])
    environment         = optional(map(string), {})
    secrets             = optional(map(string), {})
  })))
  default = {}
}
