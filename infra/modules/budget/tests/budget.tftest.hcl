mock_provider "aws" {}

run "creates_monthly_cost_budget" {
  command = plan

  variables {
    name              = "acme-app1-dev-monthly"
    monthly_limit_usd = 200
    alert_emails      = ["sre-alerts+dev@example.com"]
  }

  assert {
    condition     = aws_budgets_budget.monthly.limit_amount == "200" && aws_budgets_budget.monthly.time_unit == "MONTHLY"
    error_message = "Expected monthly cost budget of 200 USD."
  }
}
