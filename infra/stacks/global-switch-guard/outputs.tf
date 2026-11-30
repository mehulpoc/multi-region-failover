output "standby_guard_lambda_arn" {
  description = "ARN of the switch-guard Lambda in us-west-2 watching us-east-1 switches."
  value       = module.guard_standby_bucket.lambda_arn
}

output "primary_guard_lambda_arn" {
  description = "ARN of the switch-guard Lambda in us-east-1 watching us-west-2 switches."
  value       = module.guard_primary_bucket.lambda_arn
}
