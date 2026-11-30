variable "zone_id" {
  description = "Route 53 Hosted Zone ID (public or private)."
  type        = string
}

variable "name" {
  description = "DNS record name (FQDN)."
  type        = string
}

variable "record_type" {
  description = "DNS record type (A, CNAME, or TXT)."
  type        = string
  default     = "A"

  validation {
    condition     = contains(["A", "CNAME", "TXT"], var.record_type)
    error_message = "record_type must be A, CNAME, or TXT."
  }
}

variable "use_alias" {
  description = "True for ALB/NLB alias failover records; false for explicit TTL/records (e.g., Phase 2 probes)."
  type        = bool
  default     = true
}

variable "ttl" {
  description = "TTL in seconds for non-alias records."
  type        = number
  default     = 10
}

variable "primary_health_check_id" {
  description = "Route 53 health check ID attached to the PRIMARY failover record."
  type        = string
}

variable "secondary_health_check_id" {
  description = "Optional Route 53 health check ID attached to the SECONDARY failover record."
  type        = string
  default     = null
}

variable "primary_alias_name" {
  description = "Primary target DNS name when use_alias is true."
  type        = string
  default     = null
}

variable "primary_alias_zone_id" {
  description = "Primary target hosted zone ID when use_alias is true."
  type        = string
  default     = null
}

variable "secondary_alias_name" {
  description = "Secondary target DNS name when use_alias is true."
  type        = string
  default     = null
}

variable "secondary_alias_zone_id" {
  description = "Secondary target hosted zone ID when use_alias is true."
  type        = string
  default     = null
}

variable "primary_records" {
  description = "Primary record values when use_alias is false."
  type        = list(string)
  default     = []
}

variable "secondary_records" {
  description = "Secondary record values when use_alias is false."
  type        = list(string)
  default     = []
}
