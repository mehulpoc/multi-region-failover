variable "bucket_name" {
  description = "Globally unique S3 bucket name for this Region's switch store."
  type        = string
}

variable "app_short" {
  description = "Short application identifier (e.g., app1) used in switch object key prefixes."
  type        = string
}

variable "target_region" {
  description = "AWS Region whose traffic switches are stored in THIS bucket (cross-Region placement: us-east-1 switches live in us-west-2 bucket)."
  type        = string
}

variable "services" {
  description = "List of microservice names to seed per-service switches for."
  type        = list(string)
}

variable "ssm_prefix" {
  description = "SSM Parameter Store prefix for publishing bucket discovery contract (/<org>/<app>/<env>/<bucket_region>)."
  type        = string
}

variable "seed_control_objects" {
  description = "When true (standby control-plane bucket), seed latch/<app> and active-region/<app>."
  type        = bool
  default     = false
}

variable "initial_active_region" {
  description = "Initial active Region written to active-region/<app> when seed_control_objects is true."
  type        = string
  default     = "us-east-1"
}

variable "force_destroy" {
  description = "Allow destroying non-empty switch bucket (false for stage/prod)."
  type        = bool
  default     = false
}
