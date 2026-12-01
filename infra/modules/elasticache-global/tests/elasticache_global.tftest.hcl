mock_provider "aws" {}

run "primary_creates_global_datastore_with_tls_and_kms" {
  command = plan

  variables {
    name_prefix                        = "acme-app1-dev-use1"
    global_replication_group_id_suffix = "app1-dev"
    is_primary                         = true
    vpc_id                             = "vpc-00000001"
    subnet_ids                         = ["subnet-00000001", "subnet-00000002"]
    kms_key_arn                        = "arn:aws:kms:us-east-1:111122223333:key/mrk-00000001"
  }

  assert {
    condition     = length(aws_elasticache_global_replication_group.this) == 1
    error_message = "Primary Region MUST create ElastiCache Global Datastore."
  }

  assert {
    condition     = aws_elasticache_replication_group.primary[0].kms_key_id == var.kms_key_arn && aws_elasticache_replication_group.primary[0].automatic_failover_enabled == true && aws_elasticache_replication_group.primary[0].multi_az_enabled == true
    error_message = "ElastiCache primary MUST use KMS MRK with multi-AZ automatic failover."
  }
}

run "standby_joins_existing_global_datastore" {
  command = plan

  variables {
    name_prefix                          = "acme-app1-dev-usw2"
    global_replication_group_id_suffix   = "app1-dev"
    existing_global_replication_group_id = "app1-dev-global"
    is_primary                           = false
    vpc_id                               = "vpc-00000002"
    subnet_ids                           = ["subnet-10000001", "subnet-10000002"]
    kms_key_arn                          = "arn:aws:kms:us-west-2:111122223333:key/mrk-00000001"
  }

  assert {
    condition     = length(aws_elasticache_replication_group.secondary) == 1
    error_message = "Standby Region MUST create secondary replication group joining global datastore."
  }
}
