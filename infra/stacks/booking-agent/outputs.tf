output "agent_tools_lambda_arn" {
  value = var.enabled ? module.booking_agent[0].agent_tools_lambda_arn : ""
}

output "chat_bridge_lambda_arn" {
  value = var.enabled ? module.booking_agent[0].chat_bridge_lambda_arn : ""
}

output "connect_instance_id" {
  value = var.enabled ? module.booking_agent[0].connect_instance_id : ""
}

output "lex_bot_id" {
  value = var.enabled ? module.booking_agent[0].lex_bot_id : ""
}

output "runtime_endpoint" {
  value = var.enabled ? module.booking_agent[0].runtime_endpoint : ""
}
