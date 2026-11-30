output "lambda_arn" {
  description = "ARN of the switch-guard Lambda function."
  value       = aws_lambda_function.this.arn
}

output "lambda_name" {
  description = "Name of the switch-guard Lambda function."
  value       = aws_lambda_function.this.function_name
}

output "role_arn" {
  description = "IAM role ARN of the switch-guard Lambda (read-only S3 + SNS)."
  value       = aws_iam_role.this.arn
}
