variable "name_prefix" {
  type = string
}

variable "global_replication_group_id_suffix" {
  description = "Suffix for ElastiCache Global Datastore (used when is_primary = true)."
  type        = string
}

variable "existing_global_replication_group_id" {
  description = "Existing ElastiCache Global Datastore ID to join when is_primary = false."
  type        = string
  default     = null
}

variable "is_primary" {
  type = bool
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  type = list(string)
}

variable "allowed_cidr_blocks" {
  type    = list(string)
  default = ["10.0.0.0/8"]
}

variable "kms_key_arn" {
  type = string
}

variable "node_type" {
  type    = string
  default = "cache.r6g.large"
}

variable "engine_version" {
  type    = string
  default = "7.1"
}
