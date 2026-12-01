output "mwaa_environment_arn" {
  value = aws_mwaa_environment.this.arn
}

output "mwaa_environment_name" {
  value = aws_mwaa_environment.this.name
}

output "dags_bucket_name" {
  value = aws_s3_bucket.dags.id
}
