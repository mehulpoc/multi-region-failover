variable "org" {
  description = "Organization short prefix."
  type        = string
}

variable "app_short" {
  description = "Short application identifier."
  type        = string
}

variable "env" {
  description = "Environment name (dev|test|qa|stage|prod)."
  type        = string
}

variable "env_prefix" {
  description = "Environment naming prefix (<org>-<app>-<env>)."
  type        = string
}

variable "primary_region" {
  description = "Primary serving AWS Region (us-east-1)."
  type        = string
  default     = "us-east-1"
}

variable "standby_region" {
  description = "Standby / control-plane AWS Region (us-west-2)."
  type        = string
  default     = "us-west-2"
}

variable "public_domain" {
  description = "Public DNS zone domain (e.g., dev.example.com)."
  type        = string
}

variable "private_domain" {
  description = "Private DNS zone domain (e.g., hotel-booking.dev.internal)."
  type        = string
}

variable "services" {
  description = "List of the 6 application microservices."
  type        = list(string)
}

variable "primary_vpc_id" {
  description = "Primary Region VPC ID associated with the private Route 53 hosted zone."
  type        = string
}

variable "standby_vpc_id" {
  description = "Standby Region VPC ID associated with the private Route 53 hosted zone."
  type        = string
}

variable "primary_paging_topic_arn" {
  description = "Primary Region (us-east-1) SNS paging topic ARN for Route 53 sentinel readability alarms."
  type        = string
  default     = ""
}

variable "standby_paging_topic_arn" {
  description = "Standby Region SNS paging topic ARN for standby alerts and Phase 2 alarm child."
  type        = string
}

variable "enable_application_dns" {
  description = "When true, reads NLB/ALB endpoints from SSM and creates application failover records + travel CNAME."
  type        = bool
  default     = false
}
