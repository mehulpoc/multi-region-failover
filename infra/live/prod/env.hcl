# Environment & Account Matrix configuration for prod (Section 2.1).
# Never commit real AWS account IDs; supply AWS_ACCOUNT_ID_PROD via CI secrets or shell env.
locals {
  env        = "prod"
  account_id = get_env("AWS_ACCOUNT_ID_PROD", "000000000000")

  public_domain  = "example.com"
  private_domain = "hotel-booking.prod.internal"
  alert_email    = get_env("ALERT_EMAIL_PROD", "sre-alerts+prod@example.com")

  vpc_cidrs = {
    "us-east-1" = "10.50.0.0/16"
    "us-west-2" = "10.51.0.0/16"
  }

  # Aurora Serverless v2 sizing & protection
  aurora_min_acu               = 2
  aurora_max_acu               = 32
  aurora_deletion_protection   = true
  aurora_backup_retention_days = 35

  # ECS task counts (Primary / Standby / Active after failover)
  ecs_primary_desired = 4
  ecs_standby_desired = 2
  ecs_active_desired  = 4

  # Feature toggles
  enable_streaming       = true
  enable_data_lake       = true
  enable_ai_platform     = true
  enable_booking_agent   = true
  enable_temporal        = true
  enable_mwaa            = true
  enable_fis_drills      = false
  enable_loadgen         = false
  enable_application_dns = false # Set true after 40-application is applied in both Regions (Section 3.3 step 10)

  # Governance & security
  stripe_allow_live_keys      = true
  operator_mfa_required       = true
  log_retention_days          = 90
  auto_failover_armed_default = true
  monthly_budget_usd          = 5000
}
