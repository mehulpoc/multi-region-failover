output "bucket_name" {
  description = "S3 switch bucket name."
  value       = aws_s3_bucket.switches.id
}

output "bucket_arn" {
  description = "S3 switch bucket ARN."
  value       = aws_s3_bucket.switches.arn
}

output "bucket_regional_domain_name" {
  description = "Regional S3 endpoint FQDN used by Route 53 HTTPS_STR_MATCH health checks."
  value       = aws_s3_bucket.switches.bucket_regional_domain_name
}

output "app_switch_key" {
  description = "S3 object key for the APP-scope switch."
  value       = local.app_switch_key
}

output "service_switch_keys" {
  description = "Map of microservice name to its S3 switch object key."
  value       = local.service_switch_keys
}

output "sentinel_key" {
  description = "S3 object key for the non-inverted SENTINEL=OK readability check."
  value       = local.sentinel_key
}

output "latch_key" {
  description = "S3 object key for the one-way failover latch."
  value       = local.latch_key
}

output "active_region_key" {
  description = "S3 object key for Kafka active-region discovery."
  value       = local.active_region_key
}
