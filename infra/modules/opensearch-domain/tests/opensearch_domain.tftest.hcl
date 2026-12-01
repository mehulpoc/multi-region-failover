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

run "creates_encrypted_vpc_opensearch_domain" {
  command = plan

  variables {
    domain_name = "app1-dev-use1-os"
    vpc_id      = "vpc-00000001"
    subnet_ids  = ["subnet-00000001", "subnet-00000002"]
    kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/mrk-00000001"
  }

  assert {
    condition     = aws_opensearch_domain.this.encrypt_at_rest[0].enabled == true
    error_message = "OpenSearch domain MUST enable KMS encryption at rest."
  }

  assert {
    condition     = aws_opensearch_domain.this.domain_endpoint_options[0].enforce_https == true
    error_message = "OpenSearch domain MUST enforce HTTPS."
  }
}
