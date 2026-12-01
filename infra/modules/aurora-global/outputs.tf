output "global_cluster_id" {
  description = "Aurora Global Cluster identifier."
  value       = var.is_primary ? aws_rds_global_cluster.this[0].id : var.global_cluster_identifier
}

output "cluster_id" {
  description = "Regional Aurora cluster identifier."
  value       = aws_rds_cluster.this.id
}

output "cluster_arn" {
  description = "Regional Aurora cluster ARN."
  value       = aws_rds_cluster.this.arn
}

output "cluster_endpoint" {
  description = "Regional Aurora cluster writer endpoint."
  value       = aws_rds_cluster.this.endpoint
}

output "reader_endpoint" {
  description = "Regional Aurora cluster reader endpoint."
  value       = aws_rds_cluster.this.reader_endpoint
}

output "proxy_endpoint" {
  description = "Regional RDS Proxy endpoint."
  value       = aws_db_proxy.this.endpoint
}

output "security_group_id" {
  description = "Aurora security group ID."
  value       = aws_security_group.aurora.id
}

output "write_path_ssm_parameter" {
  description = "SSM parameter controlling proxy vs cluster write path."
  value       = aws_ssm_parameter.write_path.name
}

output "runbook_secret_arn" {
  description = "Secrets Manager ARN pattern for the read-only runbook heartbeat probe user."
  value       = local.secret_arn_patterns["runbook"]
}

output "service_wiring" {
  description = "Decoupled per-service wiring contract (managed policy ARNs, env vars, secret ARNs) for 40-application."
  value       = local.service_wiring
}
