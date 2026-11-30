# Environment & Account Matrix configuration for dev (Section 2.1).
# Never commit real AWS account IDs; supply AWS_ACCOUNT_ID_DEV via CI secrets or shell env.
locals {
  env        = "dev"
  account_id = get_env("AWS_ACCOUNT_ID_DEV", "000000000000")

  public_domain  = "dev.example.com"
  private_domain = "hotel-booking.dev.internal"
  alert_email    = get_env("ALERT_EMAIL_DEV", "sre-alerts+dev@example.com")

  vpc_cidrs = {
    "us-east-1" = "10.10.0.0/16"
    "us-west-2" = "10.11.0.0/16"
    "us-east-2" = "10.12.0.0/16"
  }

  # Aurora Serverless v2 sizing & protection
  aurora_min_acu               = 0.5
  aurora_max_acu               = 2
  aurora_deletion_protection   = false
  aurora_backup_retention_days = 1

  # ECS task counts (Primary / Standby / Active after failover)
  ecs_primary_desired = 1
  ecs_standby_desired = 1
  ecs_active_desired  = 1

  # Feature toggles
  enable_streaming       = false
  enable_data_lake       = false
  enable_ai_platform     = false
  enable_booking_agent   = false
  enable_temporal        = false
  enable_mwaa            = false
  enable_fis_drills      = true
  enable_loadgen         = true
  enable_application_dns = false # Set true after 40-application is applied in both Regions (Section 3.3 step 10)

  # Governance & security
  stripe_allow_live_keys      = false
  operator_mfa_required       = false
  log_retention_days          = 3
  auto_failover_armed_default = false
  monthly_budget_usd          = 200
}
