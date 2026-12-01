output "ecs_cluster_name" {
  description = "ECS cluster name."
  value       = aws_ecs_cluster.this.name
}

output "ecs_cluster_arn" {
  description = "ECS cluster ARN."
  value       = aws_ecs_cluster.this.arn
}

output "nlb_dns_name" {
  description = "Public NLB DNS name."
  value       = aws_lb.public_nlb.dns_name
}

output "nlb_zone_id" {
  description = "Public NLB canonical hosted zone ID."
  value       = aws_lb.public_nlb.zone_id
}

output "alb_dns_name" {
  description = "Internal ALB DNS name."
  value       = aws_lb.internal_alb.dns_name
}

output "alb_zone_id" {
  description = "Internal ALB canonical hosted zone ID."
  value       = aws_lb.internal_alb.zone_id
}

output "service_names" {
  description = "List of deployed ECS service names."
  value       = sort(keys(aws_ecs_service.service))
}

output "task_role_arns" {
  description = "Map of service name to ECS task IAM role ARN."
  value       = { for k, r in aws_iam_role.task : k => r.arn }
}
