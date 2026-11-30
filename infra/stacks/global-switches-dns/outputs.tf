output "public_zone_id" {
  description = "Public Route 53 Hosted Zone ID."
  value       = aws_route53_zone.public.zone_id
}

output "public_zone_name_servers" {
  description = "Authoritative name servers for parent domain delegation."
  value       = aws_route53_zone.public.name_servers
}

output "private_zone_id" {
  description = "Private Route 53 Hosted Zone ID."
  value       = aws_route53_zone.private.zone_id
}

output "primary_switch_bucket_name" {
  description = "S3 switch bucket holding us-east-1 switches (located in us-west-2)."
  value       = module.primary_switches_bucket.bucket_name
}

output "primary_switch_bucket_arn" {
  description = "ARN of S3 switch bucket holding us-east-1 switches (located in us-west-2)."
  value       = module.primary_switches_bucket.bucket_arn
}

output "standby_switch_bucket_name" {
  description = "S3 switch bucket holding us-west-2 switches (located in us-east-1)."
  value       = module.standby_switches_bucket.bucket_name
}

output "standby_switch_bucket_arn" {
  description = "ARN of S3 switch bucket holding us-west-2 switches (located in us-east-1)."
  value       = module.standby_switches_bucket.bucket_arn
}

output "phase2_alarm_name" {
  description = "Standby-Region CloudWatch alarm name used for Phase 2 alarm-child verification."
  value       = aws_cloudwatch_metric_alarm.phase2_drill_child.alarm_name
}

output "primary_service_calc_check_ids" {
  description = "Map of service name to primary calculated health check ID."
  value       = module.application_dns.primary_service_calc_check_ids
}
