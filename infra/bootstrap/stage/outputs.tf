output "state_bucket_name" {
  description = "S3 bucket name for Terraform remote state."
  value       = module.bootstrap.state_bucket_name
}

output "state_kms_key_arn" {
  description = "KMS key ARN encrypting Terraform remote state."
  value       = module.bootstrap.state_kms_key_arn
}

output "oidc_provider_arn" {
  description = "GitHub Actions OIDC provider ARN."
  value       = module.bootstrap.oidc_provider_arn
}

output "ci_plan_role_arns" {
  description = "Per-team GitHub Actions OIDC plan role ARNs."
  value       = module.bootstrap.ci_plan_role_arns
}

output "ci_apply_role_arns" {
  description = "Per-team GitHub Actions OIDC apply role ARNs."
  value       = module.bootstrap.ci_apply_role_arns
}
