variable "name_prefix" {
  type = string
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

variable "notices_lambda_role_arn" {
  type    = string
  default = null
}

variable "ecs_cluster_arn" {
  type = string
}
