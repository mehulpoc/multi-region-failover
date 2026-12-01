variable "name_prefix" {
  description = "Regional naming prefix (<org>-<app>-<env>-<region_short>)."
  type        = string
}

variable "env_prefix" {
  description = "Environment naming prefix (<org>-<app>-<env>)."
  type        = string
}

variable "org" {
  description = "Organization short prefix."
  type        = string
}

variable "app_short" {
  description = "Short application identifier."
  type        = string
}

variable "env" {
  description = "Environment name (dev|test|qa|stage|prod)."
  type        = string
}

variable "region_short" {
  description = "Short Region code (use1|usw2) for length-safe ALB/TG naming."
  type        = string
}

variable "ssm_prefix" {
  description = "Regional SSM Parameter Store prefix (/<org>/<app>/<env>/<region>)."
  type        = string
}

variable "is_primary" {
  description = "True in primary Region, false in warm standby."
  type        = bool
}

variable "vpc_id" {
  description = "Regional VPC ID."
  type        = string
}

variable "public_subnet_ids" {
  description = "Public subnet IDs for public NLB."
  type        = list(string)
}

variable "private_subnet_ids" {
  description = "Private subnet IDs for internal ALB and ECS Fargate tasks."
  type        = list(string)
}

variable "kms_key_arn" {
  description = "Regional KMS MRK ARN."
  type        = string
}

variable "certificate_arn" {
  description = "Regional ACM certificate ARN for HTTPS ingress."
  type        = string
}

variable "public_domain" {
  description = "Public DNS zone domain (e.g., dev.example.com)."
  type        = string
}

variable "private_domain" {
  description = "Private DNS zone domain (e.g., hotel-booking.dev.internal)."
  type        = string
}

variable "services" {
  description = "List of the 6 core microservices."
  type        = list(string)
}

variable "ecr_repository_urls" {
  description = "Map of service name to ECR repository URL (fallback constructed from account/region when empty)."
  type        = map(string)
  default     = {}
}

variable "image_tag" {
  description = "Immutable image tag deployed across the 6 services."
  type        = string
  default     = "sha-bootstrap"
}

variable "service_log_group_names" {
  description = "Pre-created CloudWatch log group names per service from 00-foundation."
  type        = map(string)
  default     = {}
}

variable "desired_count" {
  description = "Initial ECS desired task count per service (primary or standby capacity)."
  type        = number
  default     = 1
}

variable "active_desired_count" {
  description = "Target ECS desired count when this Region becomes active after failover."
  type        = number
  default     = 2
}

variable "primary_switch_bucket_name" {
  description = "Standby-Region S3 switch bucket name (holding us-east-1 switches & active-region/<app>)."
  type        = string
}

variable "standby_switch_bucket_name" {
  description = "Primary-Region S3 switch bucket name (holding us-west-2 switches)."
  type        = string
}

variable "capability_wiring" {
  description = "Map of capability name (database|messaging|streaming|ai_platform) -> service name -> { managed_policy_arns, environment, secrets }."
  type = map(map(object({
    managed_policy_arns = optional(list(string), [])
    environment         = optional(map(string), {})
    secrets             = optional(map(string), {})
  })))
  default = {}
}

variable "stripe_secret_arn" {
  description = "Optional Secrets Manager ARN for Stripe keys (<org>/<app>/<env>/stripe)."
  type        = string
  default     = null
}

variable "stripe_allow_live_keys" {
  description = "Whether live Stripe keys are permitted in this environment (false outside prod)."
  type        = bool
  default     = false
}

variable "temporal_secret_arn" {
  description = "Optional Secrets Manager ARN for Temporal Cloud credentials (<org>/<app>/<env>/temporal)."
  type        = string
  default     = null
}

variable "enable_temporal" {
  description = "Whether Temporal booking saga & follow-up workers are enabled."
  type        = bool
  default     = false
}

variable "task_cpu" {
  description = "Fargate task CPU units."
  type        = string
  default     = "512"
}

variable "task_memory" {
  description = "Fargate task memory in MiB."
  type        = string
  default     = "1024"
}
