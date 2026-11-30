variable "name" {
  description = "Secrets Manager secret name."
  type        = string
}

variable "description" {
  description = "Human-readable description of the secret."
  type        = string
  default     = ""
}

variable "kms_key_arn" {
  description = "Primary Region KMS key ARN for secret encryption."
  type        = string
}

variable "replica_region" {
  description = "Optional peer AWS Region to replicate this secret into."
  type        = string
  default     = null
}

variable "replica_kms_key_arn" {
  description = "KMS key ARN in replica_region (defaults to primary MRK ARN pattern if omitted)."
  type        = string
  default     = null
}

variable "recovery_window_in_days" {
  description = "Recovery window in days on secret deletion (0 for immediate in ephemeral dev)."
  type        = number
  default     = 7
}

variable "seed_random_secret" {
  description = "When true, populates an initial random password version using AWS Secrets Manager random generator."
  type        = bool
  default     = true
}

variable "initial_secret_string" {
  description = "Optional explicit initial secret string (ignored if seed_random_secret is true; changes ignored after creation)."
  type        = string
  default     = null
  sensitive   = true
}
