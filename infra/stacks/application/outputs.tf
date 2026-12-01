output "certificate_arn" {
  value = module.certificate.certificate_arn
}

output "ecs_cluster_name" {
  value = module.ecs_application.ecs_cluster_name
}

output "ecs_cluster_arn" {
  value = module.ecs_application.ecs_cluster_arn
}

output "nlb_dns_name" {
  value = module.ecs_application.nlb_dns_name
}

output "nlb_zone_id" {
  value = module.ecs_application.nlb_zone_id
}

output "alb_dns_name" {
  value = module.ecs_application.alb_dns_name
}

output "alb_zone_id" {
  value = module.ecs_application.alb_zone_id
}

output "service_names" {
  value = module.ecs_application.service_names
}

output "task_role_arns" {
  value = module.ecs_application.task_role_arns
}
