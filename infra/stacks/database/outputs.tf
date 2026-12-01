output "global_cluster_id" {
  value = module.aurora.global_cluster_id
}

output "cluster_id" {
  value = module.aurora.cluster_id
}

output "cluster_arn" {
  value = module.aurora.cluster_arn
}

output "cluster_endpoint" {
  value = module.aurora.cluster_endpoint
}

output "reader_endpoint" {
  value = module.aurora.reader_endpoint
}

output "proxy_endpoint" {
  value = module.aurora.proxy_endpoint
}

output "rds_proxy_endpoint" {
  value = module.aurora.proxy_endpoint
}

output "write_path_ssm_parameter" {
  value = module.aurora.write_path_ssm_parameter
}

output "runbook_secret_arn" {
  value = module.aurora.runbook_secret_arn
}

output "service_wiring" {
  value = module.aurora.service_wiring
}
