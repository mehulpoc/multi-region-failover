mock_provider "aws" {
  mock_data "aws_region" {
    defaults = {
      name = "us-east-1"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

run "creates_arm64_fargate_dns_probe" {
  command = plan

  variables {
    name   = "acme-app1-dev-use1"
    vpc_id = "vpc-00000001"
  }

  assert {
    condition     = aws_ecs_cluster.probe.name == "acme-app1-dev-use1-dns-probe"
    error_message = "Expected probe ECS cluster name."
  }

  assert {
    condition     = aws_ecs_task_definition.probe.runtime_platform[0].cpu_architecture == "ARM64"
    error_message = "Expected ARM64 Fargate task definition."
  }
}
