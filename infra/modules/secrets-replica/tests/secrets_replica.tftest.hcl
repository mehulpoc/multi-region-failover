mock_provider "aws" {
  mock_data "aws_secretsmanager_random_password" {
    defaults = {
      random_password = "MockGeneratedPassword1234567890AB"
    }
  }
}

run "creates_replicated_secret_with_seed" {
  command = plan

  variables {
    name                = "acme/app1/dev/admin-token"
    description         = "Admin fault-injection token"
    kms_key_arn         = "arn:aws:kms:us-east-1:111122223333:key/mrk-0000"
    replica_region      = "us-west-2"
    replica_kms_key_arn = "arn:aws:kms:us-west-2:111122223333:key/mrk-0000"
  }

  assert {
    condition     = aws_secretsmanager_secret.this.name == "acme/app1/dev/admin-token"
    error_message = "Expected secret name to match."
  }

  assert {
    condition     = length(aws_secretsmanager_secret_version.initial) == 1
    error_message = "Expected initial secret version to be seeded."
  }
}
