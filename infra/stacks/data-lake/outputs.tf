output "lake_bucket_name" {
  value = var.enabled ? module.flink_lake[0].lake_bucket_name : ""
}

output "glue_database_name" {
  value = var.enabled ? module.flink_lake[0].glue_database_name : ""
}

output "athena_workgroup_name" {
  value = var.enabled ? module.flink_lake[0].athena_workgroup_name : ""
}

output "flink_app_name" {
  value = var.enabled ? module.flink_lake[0].flink_app_name : ""
}

output "glue_job_name" {
  value = var.enabled ? module.glue_etl[0].glue_job_name : ""
}

output "glue_trigger_name" {
  value = var.enabled ? module.glue_etl[0].glue_trigger_name : ""
}
