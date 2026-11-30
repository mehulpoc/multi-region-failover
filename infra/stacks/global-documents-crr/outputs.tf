output "primary_bucket_name" {
  description = "Primary Region booking documents & notice ledger bucket name."
  value       = module.documents_crr.primary_bucket_name
}

output "primary_bucket_arn" {
  description = "Primary Region booking documents & notice ledger bucket ARN."
  value       = module.documents_crr.primary_bucket_arn
}

output "standby_bucket_name" {
  description = "Standby Region booking documents & notice ledger bucket name."
  value       = module.documents_crr.standby_bucket_name
}

output "standby_bucket_arn" {
  description = "Standby Region booking documents & notice ledger bucket ARN."
  value       = module.documents_crr.standby_bucket_arn
}
