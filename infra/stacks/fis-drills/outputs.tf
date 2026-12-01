output "region_drill_template_id" {
  value = var.enabled ? module.fis[0].region_drill_template_id : ""
}

output "lambda_errors_template_id" {
  value = var.enabled ? module.fis[0].lambda_errors_template_id : ""
}
