output "cluster_name" {
  description = "ECS cluster name for on-demand DNS probes."
  value       = aws_ecs_cluster.probe.name
}

output "cluster_arn" {
  description = "ECS cluster ARN."
  value       = aws_ecs_cluster.probe.arn
}

output "task_definition_arn" {
  description = "ECS task definition ARN for DNS probes."
  value       = aws_ecs_task_definition.probe.arn
}

output "security_group_id" {
  description = "Security group ID for DNS probe tasks."
  value       = aws_security_group.probe.id
}

output "log_group_name" {
  description = "CloudWatch log group name for DNS probe task output."
  value       = aws_cloudwatch_log_group.probe.name
}
