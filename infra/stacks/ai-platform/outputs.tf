output "guardrail_id" {
  value = var.enabled ? module.ai_region[0].guardrail_id : ""
}

output "knowledge_base_id" {
  value = var.enabled ? module.ai_region[0].knowledge_base_id : ""
}

output "memory_id" {
  value = var.enabled ? module.ai_region[0].memory_id : ""
}

output "bedrock_vpce_id" {
  value = var.enabled ? module.ai_region[0].bedrock_vpce_id : ""
}

output "service_wiring" {
  value = var.enabled ? module.ai_region[0].service_wiring : {}
}
