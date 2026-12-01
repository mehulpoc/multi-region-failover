variable "domain_name" {
  description = "OpenSearch domain name (max 28 lowercase chars)."
  type        = string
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

variable "engine_version" {
  type    = string
  default = "OpenSearch_2.15"
}

variable "instance_type" {
  type    = string
  default = "t3.small.search"
}

variable "instance_count" {
  type    = number
  default = 1
}

variable "ebs_volume_size_gb" {
  type    = number
  default = 20
}
