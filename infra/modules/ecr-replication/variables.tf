variable "prefix" {
  description = "Repository name prefix (e.g., acme-app1-dev)."
  type        = string
}

variable "repositories" {
  description = "List of container image repository base names to create."
  type        = list(string)
}

variable "kms_key_arn" {
  description = "KMS key ARN for ECR repository encryption."
  type        = string
}

variable "replicate_to_region" {
  description = "Optional destination AWS Region for cross-Region ECR replication (set on primary only)."
  type        = string
  default     = null
}

variable "max_tagged_images" {
  description = "Maximum number of tagged images to retain per repository."
  type        = number
  default     = 30
}

variable "force_delete" {
  description = "Allow deleting non-empty repositories (set false for stage/prod)."
  type        = bool
  default     = false
}
