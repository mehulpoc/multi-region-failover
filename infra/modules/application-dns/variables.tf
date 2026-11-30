variable "name_prefix" {
  description = "Naming prefix for health checks and DNS resources (e.g., acme-app1-dev)."
  type        = string
}

variable "public_zone_id" {
  description = "Public Route 53 Hosted Zone ID."
  type        = string
}

variable "private_zone_id" {
  description = "Private Route 53 Hosted Zone ID."
  type        = string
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

variable "primary_app_switch_check_id" {
  description = "Inverted Route 53 health check ID for primary Region APP switch (switch/<app>/us-east-1)."
  type        = string
}

variable "primary_service_switch_check_ids" {
  description = "Map of service name to inverted Route 53 health check ID for primary Region service switch."
  type        = map(string)
}

variable "standby_app_switch_check_id" {
  description = "Inverted Route 53 health check ID for standby Region APP switch (switch/<app>/us-west-2)."
  type        = string
}

variable "standby_service_switch_check_ids" {
  description = "Map of service name to inverted Route 53 health check ID for standby Region service switch."
  type        = map(string)
}

variable "enable_phase2_probes" {
  description = "Create Phase 2 DNS failover TXT probe records (APP, service, and CW-alarm-child probes)."
  type        = bool
  default     = true
}

variable "phase2_alarm_child_check_id" {
  description = "Optional CloudWatch-alarm Route 53 health check ID combined with APP switch for Phase 2 alarm-child verification."
  type        = string
  default     = null
}

variable "enable_application_dns" {
  description = "Create full public/private NLB/ALB failover records and travel CNAME (set true after 40-application applies)."
  type        = bool
  default     = false
}

variable "primary_nlb_dns_name" {
  description = "Primary Region public NLB DNS name."
  type        = string
  default     = null
}

variable "primary_nlb_zone_id" {
  description = "Primary Region public NLB hosted zone ID."
  type        = string
  default     = null
}

variable "primary_alb_dns_name" {
  description = "Primary Region internal ALB DNS name."
  type        = string
  default     = null
}

variable "primary_alb_zone_id" {
  description = "Primary Region internal ALB hosted zone ID."
  type        = string
  default     = null
}

variable "standby_nlb_dns_name" {
  description = "Standby Region public NLB DNS name."
  type        = string
  default     = null
}

variable "standby_nlb_zone_id" {
  description = "Standby Region public NLB hosted zone ID."
  type        = string
  default     = null
}

variable "standby_alb_dns_name" {
  description = "Standby Region internal ALB DNS name."
  type        = string
  default     = null
}

variable "standby_alb_zone_id" {
  description = "Standby Region internal ALB hosted zone ID."
  type        = string
  default     = null
}
