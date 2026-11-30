include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path   = "${dirname(find_in_parent_folders("root.hcl"))}/_envcommon/foundation.hcl"
  expose = true
}

dependency "foundation_primary" {
  config_path = "../../us-east-1/00-foundation"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs = {
    kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/mrk-00000000"
  }
}

inputs = {
  primary_kms_key_arn = dependency.foundation_primary.outputs.kms_key_arn
}
