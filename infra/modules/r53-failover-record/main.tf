# Mandatory Constraint #1 (Section 1.1):
#   - Every public and private service name is a Route 53 PRIMARY/SECONDARY failover pair
#     with evaluate_target_health = false (hardcoded invariant).

resource "aws_route53_record" "primary" {
  zone_id         = var.zone_id
  name            = var.name
  type            = var.record_type
  set_identifier  = "primary"
  health_check_id = var.primary_health_check_id
  ttl             = var.use_alias ? null : var.ttl
  records         = var.use_alias ? null : var.primary_records

  failover_routing_policy {
    type = "PRIMARY"
  }

  dynamic "alias" {
    for_each = var.use_alias ? [1] : []
    content {
      name                   = var.primary_alias_name
      zone_id                = var.primary_alias_zone_id
      evaluate_target_health = false
    }
  }
}

resource "aws_route53_record" "secondary" {
  zone_id         = var.zone_id
  name            = var.name
  type            = var.record_type
  set_identifier  = "secondary"
  health_check_id = var.secondary_health_check_id
  ttl             = var.use_alias ? null : var.ttl
  records         = var.use_alias ? null : var.secondary_records

  failover_routing_policy {
    type = "SECONDARY"
  }

  dynamic "alias" {
    for_each = var.use_alias ? [1] : []
    content {
      name                   = var.secondary_alias_name
      zone_id                = var.secondary_alias_zone_id
      evaluate_target_health = false
    }
  }
}
