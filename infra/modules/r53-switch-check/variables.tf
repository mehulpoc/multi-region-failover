variable "name" {
  description = "Human-readable tag name for the Route 53 health check."
  type        = string
}

variable "mode" {
  description = "Health check mode: 'switch' (inverted STATE=OFF), 'sentinel' (non-inverted SENTINEL=OK), or 'calculated' (AND of child checks)."
  type        = string
  default     = "switch"

  validation {
    condition     = contains(["switch", "sentinel", "calculated"], var.mode)
    error_message = "mode must be one of: switch, sentinel, calculated."
  }
}

variable "bucket_regional_domain_name" {
  description = "Regional S3 bucket domain name (required for switch and sentinel modes)."
  type        = string
  default     = null
}

variable "object_key" {
  description = "S3 object key without leading slash (required for switch and sentinel modes)."
  type        = string
  default     = null
}

variable "child_health_check_ids" {
  description = "Child health check IDs for 'calculated' mode (all must be healthy)."
  type        = list(string)
  default     = []
}

variable "request_interval" {
  description = "Route 53 probe interval in seconds (10 or 30)."
  type        = number
  default     = 10

  validation {
    condition     = contains([10, 30], var.request_interval)
    error_message = "request_interval must be 10 or 30."
  }
}

variable "failure_threshold" {
  description = "Number of consecutive failures before health check changes state."
  type        = number
  default     = 2
}

variable "regions" {
  description = "Route 53 checker Regions (minimum 3; defaults avoid primary us-east-1 for static stability)."
  type        = list(string)
  default     = ["us-west-2", "us-west-1", "eu-west-1"]
}
