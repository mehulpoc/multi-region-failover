output "primary_bucket_name" {
  description = "Primary Region booking documents & notice ledger S3 bucket name."
  value       = aws_s3_bucket.primary.id
}

output "primary_bucket_arn" {
  description = "Primary Region S3 bucket ARN."
  value       = aws_s3_bucket.primary.arn
}

output "standby_bucket_name" {
  description = "Standby Region booking documents & notice ledger S3 bucket name."
  value       = aws_s3_bucket.standby.id
}

output "standby_bucket_arn" {
  description = "Standby Region S3 bucket ARN."
  value       = aws_s3_bucket.standby.arn
}

output "replication_role_arn" {
  description = "IAM role ARN performing two-way S3 CRR."
  value       = aws_iam_role.replication.arn
}
