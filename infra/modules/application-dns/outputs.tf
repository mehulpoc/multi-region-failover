output "primary_service_calc_check_ids" {
  description = "Map of service name to primary CALCULATED (APP + service) Route 53 health check ID."
  value       = { for k, m in module.primary_service_calc_check : k => m.health_check_id }
}

output "standby_service_calc_check_ids" {
  description = "Map of service name to standby CALCULATED (APP + service) Route 53 health check ID."
  value       = { for k, m in module.standby_service_calc_check : k => m.health_check_id }
}

output "public_service_fqdns" {
  description = "Map of service name to public failover FQDN (when enable_application_dns is true)."
  value       = { for k, m in module.public_service_record : k => m.fqdn }
}

output "private_service_fqdns" {
  description = "Map of service name to private failover FQDN (when enable_application_dns is true)."
  value       = { for k, m in module.private_service_record : k => m.fqdn }
}

output "travel_fqdn" {
  description = "Booking web UI CNAME FQDN (empty until enable_application_dns is true)."
  value       = var.enable_application_dns ? aws_route53_record.travel_cname[0].fqdn : ""
}
