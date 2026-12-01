output "namespace_id" {
  description = "Temporal Cloud multi-region namespace ID."
  value       = var.enabled ? temporalcloud_namespace.this[0].id : ""
}

output "grpc_endpoint" {
  description = "Temporal Cloud multi-region gRPC endpoint."
  value       = var.enabled ? temporalcloud_namespace.this[0].endpoints.grpc_address : ""
}

output "temporal_secret_arn" {
  description = "Secrets Manager ARN for Temporal Cloud credentials."
  value       = var.enabled && var.create_temporal_secret ? aws_secretsmanager_secret.temporal[0].arn : ""
}

output "primary_worker_flag_param" {
  value = var.enabled ? aws_ssm_parameter.primary_workers_temporal[0].name : ""
}

output "standby_worker_flag_param" {
  value = var.enabled ? aws_ssm_parameter.standby_workers_temporal[0].name : ""
}
