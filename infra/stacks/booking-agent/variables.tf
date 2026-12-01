variable "region" {
  type = string
}

variable "peer_region" {
  type    = string
  default = "us-west-2"
}

variable "env_prefix" {
  type = string
}

variable "name_prefix" {
  type = string
}

variable "ssm_prefix" {
  type = string
}

variable "public_domain" {
  type = string
}

variable "enabled" {
  type    = bool
  default = false
}

variable "is_primary" {
  type = bool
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

variable "ecr_repository_urls" {
  type    = map(string)
  default = {}
}

variable "image_tag" {
  type    = string
  default = "sha-bootstrap"
}

variable "guardrail_id" {
  type    = string
  default = ""
}

variable "knowledge_base_id" {
  type    = string
  default = ""
}

variable "memory_id" {
  type    = string
  default = ""
}

variable "log_retention_days" {
  type    = number
  default = 7
}
