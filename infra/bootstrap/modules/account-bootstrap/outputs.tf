output "state_bucket_name" {
  description = "Name of the S3 bucket storing Terraform remote state (empty when using hcp-terraform)."
  value       = var.iac_state_backend == "s3-native" ? aws_s3_bucket.tfstate[0].id : ""
}

output "state_bucket_arn" {
  description = "ARN of the S3 bucket storing Terraform remote state."
  value       = var.iac_state_backend == "s3-native" ? aws_s3_bucket.tfstate[0].arn : ""
}

output "state_kms_key_arn" {
  description = "ARN of the KMS CMK encrypting Terraform remote state."
  value       = var.iac_state_backend == "s3-native" ? aws_kms_key.tfstate[0].arn : ""
}

output "oidc_provider_arn" {
  description = "ARN of the GitHub Actions OIDC provider."
  value       = local.oidc_provider_arn
}

output "ci_plan_role_arns" {
  description = "Map of team name to GitHub Actions OIDC plan IAM role ARN."
  value       = { for k, r in aws_iam_role.ci_plan : k => r.arn }
}

output "ci_apply_role_arns" {
  description = "Map of team name to GitHub Actions OIDC apply IAM role ARN."
  value       = { for k, r in aws_iam_role.ci_apply : k => r.arn }
}

output "permission_boundary_arns" {
  description = "Map of team name to IAM permission boundary ARN."
  value       = local.team_boundary_arns
}
