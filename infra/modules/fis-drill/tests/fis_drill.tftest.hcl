mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { name = "us-east-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

run "creates_region_drill_and_lambda_error_fis_templates" {
  command = plan

  variables {
    name_prefix        = "acme-app1-dev-use1"
    vpc_id             = "vpc-00000001"
    private_subnet_ids = ["subnet-00000001", "subnet-00000002"]
    db_cluster_arn     = "arn:aws:rds:us-east-1:111122223333:cluster:mock"
    notices_lambda_arn = "arn:aws:lambda:us-east-1:111122223333:function:mock-notices"
    ecs_cluster_arn    = "arn:aws:ecs:us-east-1:111122223333:cluster/mock"
  }

  assert {
    condition     = aws_fis_experiment_template.region_drill.tags["Scenario"] == "T9-T10"
    error_message = "Expected T9-T10 region drill FIS experiment template."
  }

  assert {
    condition     = aws_fis_experiment_template.lambda_errors.tags["Scenario"] == "T6"
    error_message = "Expected T6 notices Lambda error FIS experiment template."
  }
}
