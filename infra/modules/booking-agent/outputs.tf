output "agent_runtime_role_arn" {
  value = aws_iam_role.agent_runtime.arn
}

output "agent_tools_lambda_arn" {
  value = aws_lambda_function.agent_tools.arn
}

output "chat_bridge_lambda_arn" {
  value = aws_lambda_function.chat_bridge.arn
}

output "connect_instance_id" {
  value = aws_connect_instance.this.id
}

output "lex_bot_id" {
  value = aws_lexv2models_bot.booking.id
}

output "runtime_endpoint" {
  value = local.local_runtime_endpoint
}
