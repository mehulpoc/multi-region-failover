variable "alias_name" {
  description = "KMS key alias without the 'alias/' prefix."
  type        = string
}

variable "description" {
  description = "Human-readable description of the multi-Region KMS key."
  type        = string
}

variable "is_primary" {
  description = "True to create the primary multi-Region key; false to create a regional replica key."
  type        = bool
  default     = true
}

variable "primary_key_arn" {
  description = "ARN of the primary multi-Region KMS key (required when is_primary is false)."
  type        = string
  default     = null

  validation {
    condition     = var.is_primary || (var.primary_key_arn != null && var.primary_key_arn != "")
    error_message = "primary_key_arn must be provided when is_primary is false."
  }
}

variable "deletion_window_in_days" {
  description = "Waiting period in days before key deletion."
  type        = number
  default     = 14
}
