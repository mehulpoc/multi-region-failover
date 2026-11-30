# Mandatory Constraint #1 (Section 1.1):
#   - Switch checks use inverted HTTPS_STR_MATCH looking for "STATE=OFF".
#     If S3 returns 403/404/timeout, the string does NOT match -> inverted check stays HEALTHY (fail-safe).
#     Only an explicit readable "STATE=OFF" transitions the check to UNHEALTHY and triggers failover.
#   - Sentinel checks use non-inverted HTTPS_STR_MATCH looking for "SENTINEL=OK" to page operators if
#     the switch bucket ever becomes unreadable.
#   - Calculated checks combine APP + service switches (threshold = count(children)) so flipping either moves traffic.

resource "aws_route53_health_check" "switch" {
  count = var.mode == "switch" ? 1 : 0

  type               = "HTTPS_STR_MATCH"
  fqdn               = var.bucket_regional_domain_name
  port               = 443
  resource_path      = "/${var.object_key}"
  search_string      = "STATE=OFF"
  invert_healthcheck = true
  request_interval   = var.request_interval
  failure_threshold  = var.failure_threshold
  enable_sni         = true
  regions            = var.regions

  tags = {
    Name = var.name
    Kind = "inverted-s3-switch"
  }
}

resource "aws_route53_health_check" "sentinel" {
  count = var.mode == "sentinel" ? 1 : 0

  type               = "HTTPS_STR_MATCH"
  fqdn               = var.bucket_regional_domain_name
  port               = 443
  resource_path      = "/${var.object_key}"
  search_string      = "SENTINEL=OK"
  invert_healthcheck = false
  request_interval   = 30
  failure_threshold  = 3
  enable_sni         = true
  regions            = var.regions

  tags = {
    Name = var.name
    Kind = "switch-bucket-sentinel"
  }
}

resource "aws_route53_health_check" "calculated" {
  count = var.mode == "calculated" ? 1 : 0

  type                   = "CALCULATED"
  child_health_threshold = length(var.child_health_check_ids)
  child_healthchecks     = var.child_health_check_ids
  invert_healthcheck     = false

  tags = {
    Name = var.name
    Kind = "calculated-switch-and"
  }
}
