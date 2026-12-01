variable "name_prefix" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "private_subnet_ids" {
  type = list(string)
}

variable "kms_key_arn" {
  type = string
}

variable "paging_topic_arn" {
  type = string
}

variable "primary_switch_bucket_arn" {
  description = "Standby-Region switch bucket ARN (MWAA gets READ-ONLY access + explicit Deny on writes)."
  type        = string
}

variable "dags_source_dir" {
  description = "Path to airflow/dags/ directory."
  type        = string
}

variable "airflow_version" {
  type    = string
  default = "2.10.3"
}

variable "force_destroy" {
  type    = bool
  default = true
}
