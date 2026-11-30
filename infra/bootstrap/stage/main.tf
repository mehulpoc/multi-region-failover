module "bootstrap" {
  source = "../modules/account-bootstrap"

  org                             = var.org
  app                             = var.app
  app_short                       = var.app_short
  env                             = "stage"
  github_org                      = var.github_org
  github_repo                     = var.github_repo
  iac_state_backend               = var.iac_state_backend
  create_oidc_provider            = var.create_oidc_provider
  existing_oidc_provider_arn      = var.existing_oidc_provider_arn
  allow_main_branch_apply         = false
  state_force_destroy             = false
  state_noncurrent_retention_days = 60
  kms_deletion_window_days        = 30
}
