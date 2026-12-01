output "guardrail_id" {
  value = aws_bedrock_guardrail.concierge.guardrail_id
}

output "guardrail_arn" {
  value = aws_bedrock_guardrail.concierge.guardrail_arn
}

output "knowledge_base_id" {
  value = local.knowledge_base_id
}

output "kb_bucket_name" {
  value = aws_s3_bucket.kb.id
}

output "memory_id" {
  value = local.memory_id
}

output "ltm_stream_arn" {
  value = aws_kinesis_stream.ltm.arn
}

output "bedrock_vpce_id" {
  value = aws_vpc_endpoint.bedrock_runtime.id
}

output "bedrock_errors_alarm_name" {
  value = aws_cloudwatch_metric_alarm.bedrock_errors.alarm_name
}

output "service_wiring" {
  value = local.service_wiring
}
