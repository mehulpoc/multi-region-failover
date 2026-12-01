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

variable "kms_key_arn" {
  type = string
}

variable "paging_topic_arn" {
  type = string
}

variable "svc_api_log_group" {
  description = "Pre-created Layer 00 CloudWatch log group for svc-api (eliminates ai-platform <-> application cycle)."
  type        = string
}

variable "kb_source_dir" {
  description = "Path to ai/kb/ Markdown documents."
  type        = string
}

variable "memory_replicator_source_dir" {
  description = "Path to lambdas/memory-replicator/ Python source."
  type        = string
}

variable "peer_region" {
  type    = string
  default = "us-west-2"
}

variable "peer_memory_id" {
  description = "Peer Region AgentCore Memory ID discovered via peer SSM (empty on first pass)."
  type        = string
  default     = ""
}

variable "log_retention_days" {
  type    = number
  default = 7
}

variable "force_destroy" {
  type    = bool
  default = true
}
