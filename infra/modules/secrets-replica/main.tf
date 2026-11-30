data "aws_secretsmanager_random_password" "this" {
  count = var.seed_random_secret ? 1 : 0

  password_length     = 32
  exclude_punctuation = true
}

resource "aws_secretsmanager_secret" "this" {
  name                    = var.name
  description             = var.description
  kms_key_id              = var.kms_key_arn
  recovery_window_in_days = var.recovery_window_in_days

  dynamic "replica" {
    for_each = var.replica_region != null ? [var.replica_region] : []
    content {
      region     = replica.value
      kms_key_id = var.replica_kms_key_arn
    }
  }
}

resource "aws_secretsmanager_secret_version" "initial" {
  count = var.seed_random_secret || var.initial_secret_string != null ? 1 : 0

  secret_id     = aws_secretsmanager_secret.this.id
  secret_string = var.seed_random_secret ? data.aws_secretsmanager_random_password.this[0].random_password : var.initial_secret_string

  lifecycle {
    ignore_changes = [secret_string]
  }
}
