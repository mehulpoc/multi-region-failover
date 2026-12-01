output "lake_bucket_name" {
  value = aws_s3_bucket.lake.id
}

output "lake_bucket_arn" {
  value = aws_s3_bucket.lake.arn
}

output "glue_database_name" {
  value = aws_glue_catalog_database.lake.name
}

output "athena_workgroup_name" {
  value = aws_athena_workgroup.lake.name
}

output "flink_app_name" {
  value = aws_kinesisanalyticsv2_application.booking_lake.name
}

output "flink_app_arn" {
  value = aws_kinesisanalyticsv2_application.booking_lake.arn
}
