# Environment & Account Matrix configuration for stage (Section 2.1).
# Never commit real AWS account IDs; supply AWS_ACCOUNT_ID_STAGE via CI secrets or shell env.
locals {
  env        = "stage"
  account_id = get_env("AWS_ACCOUNT_ID_STAGE", "000000000000")

  public_domain  = "stage.example.com"
  private_domain = "hotel-booking.stage.internal"
  alert_email    = get_env("ALERT_EMAIL_STAGE", "sre-alerts+stage@example.com")

  vpc_cidrs = {
    "us-east-1" = "10.40.0.0/16"
    "us-west-2" = "10.41.0.0/16"
    "us-east-2" = "10.42.0.0/16"
  }

  # Aurora Serverless v2 sizing & protection
  aurora_min_acu               = 1
  aurora_max_acu               = 8
  aurora_deletion_protection   = true
  aurora_backup_retention_days = 14

  # ECS task counts (Primary / Standby / Active after failover)
  ecs_primary_desired = 2
  ecs_standby_desired = 1
  ecs_active_desired  = 2

  # Feature toggles
  enable_streaming       = true
  enable_data_lake       = true
  enable_ai_platform     = true
  enable_booking_agent   = true
  enable_temporal        = true
  enable_mwaa            = true
  enable_fis_drills      = true
  enable_loadgen         = true
  enable_application_dns = false # Set true after 40-application is applied in both Regions (Section 3.3 step 10)

  # Governance & security
  stripe_allow_live_keys      = false
  operator_mfa_required       = true
  log_retention_days          = 30
  auto_failover_armed_default = true
  monthly_budget_usd          = 1500
}
