terraform {
  required_version = ">= 1.11.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.80.0, < 6.0.0"
    }
    temporalcloud = {
      source  = "temporalio/temporalcloud"
      version = ">= 0.5.0, < 1.0.0"
    }
  }
}
