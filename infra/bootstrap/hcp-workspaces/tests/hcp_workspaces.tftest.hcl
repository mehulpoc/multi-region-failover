mock_provider "tfe" {}

run "dev_creates_26_workspaces_including_loadgen_with_local_execution" {
  command = plan

  variables {
    org              = "acme"
    app_short        = "app1"
    env              = "dev"
    hcp_organization = "acme-hcp"
  }

  assert {
    condition     = length(tfe_workspace.stack) == 26
    error_message = "Expected 26 workspaces in non-prod (including us-east-2-loadgen)."
  }

  assert {
    condition     = tfe_workspace.stack["us-east-1-40-application"].name == "acme-app1-dev-us-east-1-40-application"
    error_message = "Workspace name must match infra/live/root.hcl hcp_workspace_name format."
  }

  assert {
    condition     = tfe_workspace_settings.stack["us-east-1-40-application"].execution_mode == "local"
    error_message = "Expected default local execution mode for Terragrunt + GitHub OIDC compatibility."
  }
}

run "prod_omits_loadgen_workspace" {
  command = plan

  variables {
    org              = "acme"
    app_short        = "app1"
    env              = "prod"
    hcp_organization = "acme-hcp"
  }

  assert {
    condition     = length(tfe_workspace.stack) == 25
    error_message = "Expected 25 workspaces in prod (no us-east-2-loadgen)."
  }

  assert {
    condition     = !contains(keys(tfe_workspace.stack), "us-east-2-loadgen")
    error_message = "prod must never create a us-east-2-loadgen HCP workspace."
  }
}
