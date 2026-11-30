# Environment & Account Matrix configuration for test (Section 2.1).
# Never commit real AWS account IDs; supply AWS_ACCOUNT_ID_TEST via CI secrets or shell env.
locals {
  env        = "test"
  account_id = get_env("AWS_ACCOUNT_ID_TEST", "000000000000")

  public_domain  = "test.example.com"
  private_domain = "hotel-booking.test.internal"
  alert_email    = get_env("ALERT_EMAIL_TEST", "sre-alerts+test@example.com")

  vpc_cidrs = {
    "us-east-1" = "10.20.0.0/16"
    "us-west-2" = "10.21.0.0/16"
    "us-east-2" = "10.22.0.0/16"
  }

  # Aurora Serverless v2 sizing & protection
  aurora_min_acu               = 0.5
  aurora_max_acu               = 2
  aurora_deletion_protection   = false
  aurora_backup_retention_days = 3

  # ECS task counts (Primary / Standby / Active after failover)
  ecs_primary_desired = 2
  ecs_standby_desired = 1
  ecs_active_desired  = 2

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
  log_retention_days          = 7
  auto_failover_armed_default = false
  monthly_budget_usd          = 400
}
