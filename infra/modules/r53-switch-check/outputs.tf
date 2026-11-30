output "health_check_id" {
  description = "Route 53 health check ID."
  value = (
    var.mode == "switch" ? aws_route53_health_check.switch[0].id :
    var.mode == "sentinel" ? aws_route53_health_check.sentinel[0].id :
    aws_route53_health_check.calculated[0].id
  )
}

output "health_check_arn" {
  description = "Route 53 health check ARN."
  value = (
    var.mode == "switch" ? aws_route53_health_check.switch[0].arn :
    var.mode == "sentinel" ? aws_route53_health_check.sentinel[0].arn :
    aws_route53_health_check.calculated[0].arn
  )
}
