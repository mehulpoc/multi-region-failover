variable "name" {
  description = "MSK Replicator name."
  type        = string
}

variable "source_cluster_arn" {
  description = "Source MSK cluster ARN."
  type        = string
}

variable "source_subnet_ids" {
  description = "Source VPC subnet IDs."
  type        = list(string)
}

variable "source_security_group_ids" {
  description = "Source VPC security group IDs."
  type        = list(string)
}

variable "target_cluster_arn" {
  description = "Target MSK cluster ARN (in peer Region)."
  type        = string
}

variable "target_subnet_ids" {
  description = "Target VPC subnet IDs."
  type        = list(string)
}

variable "target_security_group_ids" {
  description = "Target VPC security group IDs."
  type        = list(string)
}

variable "topics_to_replicate" {
  description = "List of topic regexes to replicate."
  type        = list(string)
  default     = ["booking\\.events"]
}
