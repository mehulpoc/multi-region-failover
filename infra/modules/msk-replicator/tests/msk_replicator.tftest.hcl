mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

run "creates_identical_topic_msk_replicator" {
  command = plan

  variables {
    name                      = "acme-app1-dev-use1-to-usw2-repl"
    source_cluster_arn        = "arn:aws:kafka:us-east-1:111122223333:cluster/src/1"
    source_subnet_ids         = ["subnet-00000001", "subnet-00000002"]
    source_security_group_ids = ["sg-00000001"]
    target_cluster_arn        = "arn:aws:kafka:us-west-2:111122223333:cluster/dst/2"
    target_subnet_ids         = ["subnet-10000001", "subnet-10000002"]
    target_security_group_ids = ["sg-10000001"]
  }

  assert {
    condition     = aws_msk_replicator.this.replication_info_list[0].topic_replication[0].topic_name_configuration[0].type == "IDENTICAL"
    error_message = "MSK Replicator MUST use IDENTICAL topic naming for booking.events."
  }
}
