output "booking_topic_arn" {
  value = module.messaging.booking_topic_arn
}

output "notices_queue_url" {
  value = module.messaging.notices_queue_url
}

output "notices_dlq_url" {
  value = module.messaging.notices_dlq_url
}

output "notices_lambda_arn" {
  value = module.messaging.notices_lambda_arn
}

output "notices_esm_uuid" {
  value = module.messaging.notices_esm_uuid
}

output "service_wiring" {
  value = module.messaging.service_wiring
}
