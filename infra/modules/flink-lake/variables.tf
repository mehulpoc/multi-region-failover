variable "name_prefix" {
  type = string
}

variable "ssm_prefix" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  type = list(string)
}

variable "msk_security_group_id" {
  type = string
}

variable "msk_bootstrap_brokers_sasl_iam" {
  type = string
}

variable "msk_cluster_arn" {
  type = string
}

variable "kms_key_arn" {
  type = string
}

variable "start_application" {
  description = "Start Managed Flink on create (true in primary, false in warm standby)."
  type        = bool
  default     = false
}

variable "force_destroy" {
  type    = bool
  default = true
}

variable "log_retention_days" {
  type    = number
  default = 7
}
