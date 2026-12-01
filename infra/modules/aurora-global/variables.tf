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

variable "ssm_prefix" {
  description = "Regional SSM Parameter Store prefix (/<org>/<app>/<env>/<region>)."
  type        = string
}

variable "is_primary" {
  description = "True in the primary serving Region (creates Global Cluster + writer + primary secrets)."
  type        = bool
}

variable "global_cluster_identifier" {
  description = "Aurora Global Cluster identifier. Created when is_primary = true, joined when false."
  type        = string
}

variable "peer_region" {
  description = "Peer AWS Region for Secrets Manager replication (standby Region when is_primary = true)."
  type        = string
  default     = null
}

variable "vpc_id" {
  description = "Regional VPC ID."
  type        = string
}

variable "subnet_ids" {
  description = "Subnet IDs for Aurora DB subnet group, RDS Proxy, and bootstrap Lambda."
  type        = list(string)
}

variable "allowed_cidr_blocks" {
  description = "VPC CIDR blocks allowed to connect to PostgreSQL (5432)."
  type        = list(string)
  default     = ["10.0.0.0/8"]
}

variable "kms_key_arn" {
  description = "Regional KMS MRK ARN for Aurora storage, Secrets Manager, and logs."
  type        = string
}

variable "engine_version" {
  description = "Aurora PostgreSQL engine version."
  type        = string
  default     = "16.4"
}

variable "database_name" {
  description = "Initial Aurora database name."
  type        = string
  default     = "hotel_booking"
}

variable "min_acu" {
  description = "Aurora Serverless v2 minimum ACU."
  type        = number
  default     = 0.5
}

variable "max_acu" {
  description = "Aurora Serverless v2 maximum ACU."
  type        = number
  default     = 2
}

variable "deletion_protection" {
  description = "Enable Aurora deletion protection (true for stage/prod)."
  type        = bool
  default     = false
}

variable "backup_retention_days" {
  description = "Automated backup retention period in days."
  type        = number
  default     = 1
}

variable "enable_write_forwarding" {
  description = "Enable Aurora Global Write Forwarding on secondary cluster (for single-service failover)."
  type        = bool
  default     = false
}

variable "instance_count" {
  description = "Number of Aurora Serverless v2 instances in this regional cluster."
  type        = number
  default     = 1
}

variable "log_retention_days" {
  description = "CloudWatch log retention in days."
  type        = number
  default     = 7
}
