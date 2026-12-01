mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { name = "us-east-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

mock_provider "archive" {
  mock_data "archive_file" {
    defaults = {
      output_path         = "/tmp/mock-agent.zip"
      output_base64sha256 = "47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="
    }
  }
}

run "creates_agent_tools_chat_bridge_connect_and_lex" {
  command = plan

  variables {
    name_prefix            = "acme-app1-qa-use1"
    ssm_prefix             = "/acme/app1/qa/us-east-1"
    public_domain          = "qa.example.com"
    peer_region            = "us-west-2"
    kms_key_arn            = "arn:aws:kms:us-east-1:111122223333:key/mrk-00000001"
    guardrail_id           = "gr-123"
    knowledge_base_id      = "kb-123"
    memory_id              = "mem-123"
    agent_image_uri        = "111122223333.dkr.ecr.us-east-1.amazonaws.com/acme-app1-qa/booking-agent:sha-test"
    agent_tools_source_dir = "../../../lambdas/agent-tools"
    chat_bridge_source_dir = "../../../lambdas/chat-bridge"
  }

  assert {
    condition     = aws_lambda_function.agent_tools.environment[0].variables["PUBLIC_API_BASE_URL"] == "https://svc-api.qa.example.com"
    error_message = "agent-tools Lambda MUST target the public failover URL."
  }

  assert {
    condition     = aws_lambda_function.chat_bridge.runtime == "python3.13" && contains(aws_lambda_function.chat_bridge.architectures, "arm64")
    error_message = "chat-bridge Lambda MUST use Python 3.13 on arm64."
  }

  assert {
    condition     = aws_connect_instance.this.inbound_calls_enabled == true && aws_lexv2models_bot.booking.name == "acme-app1-qa-use1-booking-bot"
    error_message = "Expected Amazon Connect instance and Lex V2 booking bot."
  }
}
