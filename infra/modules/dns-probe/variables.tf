variable "name" {
  description = "Resource name prefix (e.g., acme-app1-dev-use1)."
  type        = string
}

variable "vpc_id" {
  description = "VPC ID where the DNS probe ECS task runs."
  type        = string
}

variable "kms_key_arn" {
  description = "KMS key ARN for CloudWatch log group encryption."
  type        = string
  default     = null
}

variable "log_retention_days" {
  description = "CloudWatch Logs retention in days."
  type        = number
  default     = 7
}

variable "probe_image" {
  description = "Lightweight container image used for on-demand Fargate DNS vantage probes."
  type        = string
  default     = "public.ecr.aws/docker/library/busybox:1.36"
}
