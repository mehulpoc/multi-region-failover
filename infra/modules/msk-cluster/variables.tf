variable "name_prefix" {
  description = "Regional naming prefix (<org>-<app>-<env>-<region_short>)."
  type        = string
}

variable "ssm_prefix" {
  description = "Regional SSM Parameter Store prefix."
  type        = string
}

variable "vpc_id" {
  description = "Regional VPC ID."
  type        = string
}

variable "subnet_ids" {
  description = "Private subnet IDs for MSK brokers (2+ AZs)."
  type        = list(string)
}

variable "allowed_cidr_blocks" {
  description = "CIDR blocks allowed to connect to MSK IAM port 9098."
  type        = list(string)
  default     = ["10.0.0.0/8"]
}

variable "kms_key_arn" {
  description = "Regional KMS MRK ARN for at-rest broker encryption."
  type        = string
}

variable "kafka_version" {
  description = "Apache Kafka version on MSK."
  type        = string
  default     = "3.7.x"
}

variable "broker_instance_type" {
  description = "MSK broker instance type."
  type        = string
  default     = "kafka.t3.small"
}

variable "number_of_broker_nodes" {
  description = "Total MSK broker nodes (must be a multiple of subnet count)."
  type        = number
  default     = 2
}

variable "ebs_volume_size_gb" {
  description = "EBS storage per broker in GiB."
  type        = number
  default     = 20
}

variable "log_retention_days" {
  description = "CloudWatch log retention in days."
  type        = number
  default     = 7
}
