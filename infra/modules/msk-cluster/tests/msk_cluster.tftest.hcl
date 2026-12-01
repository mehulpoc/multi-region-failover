mock_provider "aws" {}

run "creates_iam_auth_kms_encrypted_msk_cluster" {
  command = plan

  variables {
    name_prefix = "acme-app1-dev-use1"
    ssm_prefix  = "/acme/app1/dev/us-east-1"
    vpc_id      = "vpc-00000001"
    subnet_ids  = ["subnet-00000001", "subnet-00000002"]
    kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/mrk-00000001"
  }

  assert {
    condition     = aws_msk_cluster.this.client_authentication[0].sasl[0].iam == true
    error_message = "MSK cluster MUST enforce SASL/IAM authentication on port 9098."
  }

  assert {
    condition     = aws_msk_cluster.this.encryption_info[0].encryption_in_transit[0].client_broker == "TLS"
    error_message = "MSK client-broker traffic MUST use TLS."
  }
}
