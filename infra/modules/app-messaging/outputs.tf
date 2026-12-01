output "booking_topic_arn" {
  description = "Regional SNS booking events topic ARN."
  value       = aws_sns_topic.booking_events.arn
}

output "notices_queue_arn" {
  description = "Regional SQS notices queue ARN."
  value       = aws_sqs_queue.notices.arn
}

output "notices_queue_url" {
  description = "Regional SQS notices queue URL."
  value       = aws_sqs_queue.notices.url
}

output "notices_dlq_url" {
  description = "Regional SQS notices DLQ URL."
  value       = aws_sqs_queue.notices_dlq.url
}

output "notices_parked_url" {
  description = "Regional SQS notices parked queue URL."
  value       = aws_sqs_queue.notices_parked.url
}

output "notices_lambda_arn" {
  description = "Notices Lambda function ARN."
  value       = aws_lambda_function.notices.arn
}

output "notices_esm_uuid" {
  description = "Notices Lambda SQS Event Source Mapping UUID."
  value       = aws_lambda_event_source_mapping.notices_sqs.uuid
}

output "service_wiring" {
  description = "Decoupled per-service wiring contract for 40-application."
  value       = local.service_wiring
}
