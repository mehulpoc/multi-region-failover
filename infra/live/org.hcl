# Project-wide defaults (Section 0 Placeholders).
# Customize these values once to rebrand the entire multi-account platform.
locals {
  project           = "multi-region-failover"
  org               = "acme"
  app               = "hotel-booking"
  app_short         = "app1"
  root_domain       = "example.com"
  primary_region    = "us-east-1"
  standby_region    = "us-west-2"
  loadgen_region    = "us-east-2"
  iac_state_backend = "s3-native" # "s3-native" or "hcp-terraform"
  hcp_organization  = "acme"      # Used only when iac_state_backend == "hcp-terraform"
  ci_platform       = "github-actions"
  github_org        = "acme"
  github_repo       = "multi-region-failover"

  # 6 core microservices (Section 1 & 4.1)
  services = [
    "svc-api",
    "svc-availability",
    "svc-quote",
    "svc-tax",
    "svc-booking",
    "svc-worker",
  ]
}
