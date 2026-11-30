variable "env_prefix" {
  description = "Environment naming prefix (<org>-<app>-<env>)."
  type        = string
}

variable "primary_region" {
  description = "Primary serving AWS Region (us-east-1)."
  type        = string
  default     = "us-east-1"
}

variable "standby_region" {
  description = "Standby / control-plane AWS Region (us-west-2)."
  type        = string
  default     = "us-west-2"
}

variable "primary_vpc_id" {
  description = "Primary Region VPC ID."
  type        = string
}

variable "primary_vpc_cidr" {
  description = "Primary Region VPC CIDR."
  type        = string
}

variable "primary_private_route_table_ids" {
  description = "Primary Region private route table IDs."
  type        = list(string)
}

variable "standby_vpc_id" {
  description = "Standby Region VPC ID."
  type        = string
}

variable "standby_vpc_cidr" {
  description = "Standby Region VPC CIDR."
  type        = string
}

variable "standby_private_route_table_ids" {
  description = "Standby Region private route table IDs."
  type        = list(string)
}

variable "operator_mfa_required" {
  description = "Require MFA when assuming the break-glass failover operator role (true in qa/stage/prod)."
  type        = bool
  default     = true
}

variable "monthly_budget_usd" {
  description = "Monthly account AWS cost budget threshold in USD."
  type        = number
  default     = 500
}

variable "alert_email" {
  description = "Email notified by AWS Budget threshold alarms."
  type        = string
}
