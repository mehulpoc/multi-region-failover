variable "name_prefix" {
  type = string
}

variable "ssm_prefix" {
  type = string
}

variable "public_domain" {
  type = string
}

variable "peer_region" {
  type    = string
  default = "us-west-2"
}

variable "kms_key_arn" {
  type = string
}

variable "guardrail_id" {
  type = string
}

variable "knowledge_base_id" {
  type = string
}

variable "memory_id" {
  type = string
}

variable "agent_image_uri" {
  type = string
}

variable "agent_tools_source_dir" {
  type = string
}

variable "chat_bridge_source_dir" {
  type = string
}

variable "peer_runtime_endpoint" {
  type    = string
  default = ""
}

variable "log_retention_days" {
  type    = number
  default = 7
}
