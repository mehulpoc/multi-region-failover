output "vpc_id" {
  description = "Regional VPC ID."
  value       = module.network.vpc_id
}

output "vpc_cidr" {
  description = "Regional VPC CIDR block."
  value       = module.network.vpc_cidr
}

output "public_subnet_ids" {
  description = "Public subnet IDs."
  value       = module.network.public_subnet_ids
}

output "private_subnet_ids" {
  description = "Private application subnet IDs."
  value       = module.network.private_subnet_ids
}

output "db_subnet_ids" {
  description = "Isolated database subnet IDs."
  value       = module.network.db_subnet_ids
}

output "private_route_table_ids" {
  description = "Private route table IDs."
  value       = module.network.private_route_table_ids
}

output "kms_key_arn" {
  description = "Regional KMS MRK (primary or replica) ARN."
  value       = module.kms.key_arn
}

output "paging_topic_arn" {
  description = "Regional SNS paging topic ARN."
  value       = aws_sns_topic.paging.arn
}

output "ecr_repository_urls" {
  description = "Map of service name to ECR repository URL (populated in primary Region)."
  value       = var.is_primary_region ? module.ecr[0].repository_urls : {}
}

output "service_log_group_names" {
  description = "Pre-created CloudWatch log group names for all 6 microservices."
  value       = { for k, lg in aws_cloudwatch_log_group.services : k => lg.name }
}

output "dns_probe_cluster_name" {
  description = "ECS cluster name for regional DNS vantage point probes."
  value       = module.dns_probe.cluster_name
}

output "dns_probe_task_definition_arn" {
  description = "ECS task definition ARN for regional DNS vantage point probes."
  value       = module.dns_probe.task_definition_arn
}
