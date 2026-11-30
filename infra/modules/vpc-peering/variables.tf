variable "name" {
  description = "Name prefix for the cross-Region VPC peering connection."
  type        = string
}

variable "primary_vpc_id" {
  description = "Primary Region (us-east-1) VPC ID."
  type        = string
}

variable "primary_vpc_cidr" {
  description = "Primary Region VPC CIDR block."
  type        = string
}

variable "primary_route_table_ids" {
  description = "Primary Region private route table IDs receiving routes to standby VPC."
  type        = list(string)
}

variable "standby_vpc_id" {
  description = "Standby Region (us-west-2) VPC ID."
  type        = string
}

variable "standby_vpc_cidr" {
  description = "Standby Region VPC CIDR block."
  type        = string
}

variable "standby_route_table_ids" {
  description = "Standby Region private route table IDs receiving routes to primary VPC."
  type        = list(string)
}
