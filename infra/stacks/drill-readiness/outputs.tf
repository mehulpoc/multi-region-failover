output "mwaa_environment_arn" {
  value = var.enabled ? module.mwaa[0].mwaa_environment_arn : ""
}

output "mwaa_environment_name" {
  value = var.enabled ? module.mwaa[0].mwaa_environment_name : ""
}

output "dags_bucket_name" {
  value = var.enabled ? module.mwaa[0].dags_bucket_name : ""
}
