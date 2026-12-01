output "vpc_id" {
  value = var.enabled ? module.network[0].vpc_id : null
}

output "k6_cluster_name" {
  value = var.enabled ? aws_ecs_cluster.k6[0].name : null
}

output "k6_task_definition_arn" {
  value = var.enabled ? aws_ecs_task_definition.k6[0].arn : null
}

output "dns_probe_cluster_name" {
  value = var.enabled ? module.dns_probe[0].cluster_name : null
}
