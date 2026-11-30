output "fqdn" {
  description = "FQDN of the failover record pair."
  value       = aws_route53_record.primary.fqdn
}

output "primary_record_name" {
  description = "Primary record name."
  value       = aws_route53_record.primary.name
}

output "secondary_record_name" {
  description = "Secondary record name."
  value       = aws_route53_record.secondary.name
}
