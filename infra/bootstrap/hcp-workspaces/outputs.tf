output "project_id" {
  description = "HCP Terraform Project ID for this environment."
  value       = tfe_project.env.id
}

output "workspace_names" {
  description = "Map of stack slug to deterministic HCP Terraform workspace name."
  value       = { for k, w in tfe_workspace.stack : k => w.name }
}
