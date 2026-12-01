output "composite_alarm_name" {
  value = aws_cloudwatch_composite_alarm.region_impaired.alarm_name
}

output "composite_alarm_arn" {
  value = aws_cloudwatch_composite_alarm.region_impaired.arn
}

output "deploy_guard_alarm_name" {
  value = aws_cloudwatch_metric_alarm.deploy_guard.alarm_name
}

output "self_canary_alarm_name" {
  value = aws_cloudwatch_metric_alarm.self_canary.alarm_name
}

output "canary_names" {
  value = { for k, c in aws_synthetics_canary.probe : k => c.name }
}
