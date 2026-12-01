output "certificate_arn" {
  description = "Regional ACM certificate ARN (validated when create_validation_records = true)."
  value       = var.create_validation_records ? aws_acm_certificate_validation.this[0].certificate_arn : aws_acm_certificate.this.arn
}

output "domain_name" {
  description = "Primary domain name on the certificate."
  value       = aws_acm_certificate.this.domain_name
}
