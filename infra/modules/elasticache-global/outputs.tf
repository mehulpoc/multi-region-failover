output "global_replication_group_id" {
  value = var.is_primary ? aws_elasticache_global_replication_group.this[0].id : var.existing_global_replication_group_id
}

output "replication_group_id" {
  value = var.is_primary ? aws_elasticache_replication_group.primary[0].id : aws_elasticache_replication_group.secondary[0].id
}

output "primary_endpoint_address" {
  value = var.is_primary ? aws_elasticache_replication_group.primary[0].primary_endpoint_address : aws_elasticache_replication_group.secondary[0].primary_endpoint_address
}

output "reader_endpoint_address" {
  value = var.is_primary ? aws_elasticache_replication_group.primary[0].reader_endpoint_address : aws_elasticache_replication_group.secondary[0].reader_endpoint_address
}
