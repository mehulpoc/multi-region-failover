output "msk_bootstrap_brokers_sasl_iam" {
  value = var.enabled ? module.msk[0].bootstrap_brokers_sasl_iam : ""
}

output "msk_cluster_arn" {
  value = var.enabled ? module.msk[0].cluster_arn : ""
}

output "msk_security_group_id" {
  value = var.enabled ? module.msk[0].security_group_id : ""
}

output "opensearch_endpoint" {
  value = var.enabled ? module.opensearch[0].domain_endpoint : ""
}

output "cache_global_replication_group_id" {
  value = length(module.cache) > 0 ? module.cache[0].global_replication_group_id : ""
}

output "service_wiring" {
  value = local.service_wiring
}
