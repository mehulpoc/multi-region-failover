provider "aws" {
  region = var.state_region

  default_tags {
    tags = {
      project     = var.project
      app         = var.app_short
      env         = "test"
      team        = "platform"
      region-role = "global"
      managed-by  = "terraform"
    }
  }
}
