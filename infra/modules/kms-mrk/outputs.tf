output "key_arn" {
  description = "ARN of the primary or replica multi-Region KMS key."
  value       = var.is_primary ? aws_kms_key.primary[0].arn : aws_kms_replica_key.replica[0].arn
}

output "key_id" {
  description = "ID of the primary or replica multi-Region KMS key."
  value       = var.is_primary ? aws_kms_key.primary[0].key_id : aws_kms_replica_key.replica[0].key_id
}

output "alias_arn" {
  description = "ARN of the KMS alias."
  value       = aws_kms_alias.this.arn
}
