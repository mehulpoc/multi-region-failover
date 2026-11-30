output "peering_connection_id" {
  description = "Inter-Region VPC peering connection ID."
  value       = module.vpc_peering.peering_connection_id
}

output "break_glass_operator_role_arn" {
  description = "Break-glass operator IAM role ARN (pinned to standby Region with explicit Route 53 Deny)."
  value       = aws_iam_role.break_glass_operator.arn
}

output "budget_id" {
  description = "Account monthly cost budget ID."
  value       = module.budget.budget_id
}
