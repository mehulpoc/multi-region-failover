variable "region" {
  type = string
}

variable "name_prefix" {
  type = string
}

variable "public_domain" {
  type = string
}

variable "ssm_prefix" {
  type = string
}

variable "enabled" {
  description = "Deploy ephemeral us-east-2 loadgen VPC, k6 ECS task, and third DNS vantage point (false in prod)."
  type        = bool
  default     = true
}

variable "vpc_cidr" {
  type = string
}

variable "log_retention_days" {
  type    = number
  default = 7
}

variable "k6_image" {
  description = "ARM64 k6 container image for load generation."
  type        = string
  default     = "grafana/k6:0.55.0"
}
