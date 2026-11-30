mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = {
      names = ["us-east-1a", "us-east-1b", "us-east-1c"]
    }
  }

  mock_data "aws_region" {
    defaults = {
      name = "us-east-1"
    }
  }
}

run "creates_two_az_network_with_single_nat" {
  command = plan

  variables {
    name               = "acme-app1-dev-use1"
    cidr               = "10.10.0.0/16"
    single_nat_gateway = true
  }

  assert {
    condition     = aws_vpc.this.cidr_block == "10.10.0.0/16"
    error_message = "Expected VPC CIDR 10.10.0.0/16."
  }

  assert {
    condition     = length(aws_subnet.public) == 2 && length(aws_subnet.private) == 2 && length(aws_subnet.db) == 2
    error_message = "Expected 2 public, 2 private, and 2 DB subnets."
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 1
    error_message = "Expected 1 NAT Gateway when single_nat_gateway is true."
  }

  assert {
    condition     = length(aws_vpc_endpoint.s3) == 1
    error_message = "Expected S3 Gateway VPC endpoint by default."
  }
}

run "creates_multi_az_nat_for_prod" {
  command = plan

  variables {
    name               = "acme-app1-prod-use1"
    cidr               = "10.50.0.0/16"
    az_count           = 2
    single_nat_gateway = false
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 2 && length(aws_route_table.private) == 2
    error_message = "Expected 2 NAT Gateways and 2 private route tables when single_nat_gateway is false."
  }
}
