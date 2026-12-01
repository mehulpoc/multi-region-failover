output "composite_alarm_name" {
  value = module.detection.composite_alarm_name
}

output "failover_lambda_name" {
  value = module.runbook.failover_lambda_name
}

output "failover_lambda_arn" {
  value = module.runbook.failover_lambda_arn
}

output "failback_lambda_name" {
  value = module.runbook.failback_lambda_name
}

output "auto_failover_ssm_param" {
  value = module.runbook.auto_failover_ssm_param
}
