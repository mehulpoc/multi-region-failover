variable "domain_name" {
  description = "Primary domain name for the regional ACM certificate (e.g., dev.example.com)."
  type        = string
}

variable "subject_alternative_names" {
  description = "Additional SANs (defaults to wildcard subdomain)."
  type        = list(string)
  default     = []
}

variable "hosted_zone_id" {
  description = "Public Route 53 Hosted Zone ID used for DNS validation."
  type        = string
}

variable "create_validation_records" {
  description = "Whether to create Route 53 DNS validation records and wait for validation."
  type        = bool
  default     = true
}
