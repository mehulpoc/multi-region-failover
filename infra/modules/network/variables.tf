variable "name" {
  description = "Resource name prefix for VPC and networking resources."
  type        = string
}

variable "cidr" {
  description = "IPv4 CIDR block for the VPC (e.g., 10.10.0.0/16)."
  type        = string

  validation {
    condition     = can(cidrhost(var.cidr, 0))
    error_message = "cidr must be a valid IPv4 CIDR block."
  }
}

variable "az_count" {
  description = "Number of Availability Zones to span (minimum 2 for Aurora & ALB/NLB)."
  type        = number
  default     = 2

  validation {
    condition     = var.az_count >= 2 && var.az_count <= 3
    error_message = "az_count must be 2 or 3."
  }
}

variable "single_nat_gateway" {
  description = "Use a single NAT Gateway to reduce cost in non-prod (set false for multi-AZ HA in prod)."
  type        = bool
  default     = true
}

variable "enable_s3_gateway_endpoint" {
  description = "Create an S3 Gateway VPC Endpoint attached to private and DB route tables."
  type        = bool
  default     = true
}
