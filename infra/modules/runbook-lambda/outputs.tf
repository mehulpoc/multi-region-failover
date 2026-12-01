output "failover_lambda_name" {
  value = aws_lambda_function.failover.function_name
}

output "failover_lambda_arn" {
  value = aws_lambda_function.failover.arn
}

output "failback_lambda_name" {
  value = aws_lambda_function.failback.function_name
}

output "failback_lambda_arn" {
  value = aws_lambda_function.failback.arn
}

output "runbook_role_arn" {
  value = aws_iam_role.runbook.arn
}

output "auto_failover_ssm_param" {
  value = aws_ssm_parameter.auto_failover.name
}
