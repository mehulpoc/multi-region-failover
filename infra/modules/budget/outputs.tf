output "budget_id" {
  description = "AWS Budgets budget ID."
  value       = aws_budgets_budget.monthly.id
}

output "budget_arn" {
  description = "AWS Budgets budget ARN."
  value       = aws_budgets_budget.monthly.arn
}
