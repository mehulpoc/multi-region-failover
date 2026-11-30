include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path   = "${dirname(find_in_parent_folders("root.hcl"))}/_envcommon/database.hcl"
  expose = true
}

dependency "database_primary" {
  config_path = "../../us-east-1/10-database"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    global_cluster_id = "acme-app1-dev-global"
  }
}

inputs = {
  global_cluster_id = dependency.database_primary.outputs.global_cluster_id
}
