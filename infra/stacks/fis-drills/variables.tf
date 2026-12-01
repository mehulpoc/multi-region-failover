variable "region" {
  type = string
}

variable "name_prefix" {
  type = string
}

variable "enabled" {
  type    = bool
  default = true
}

variable "vpc_id" {
  type = string
}

variable "private_subnet_ids" {
  type = list(string)
}

variable "db_cluster_arn" {
  type = string
}

variable "notices_lambda_arn" {
  type = string
}

variable "ecs_cluster_arn" {
  type = string
}
