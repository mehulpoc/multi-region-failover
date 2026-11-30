mock_provider "aws" {
  alias = "primary"
}

mock_provider "aws" {
  alias = "standby"

  mock_data "aws_region" {
    defaults = {
      name = "us-west-2"
    }
  }
}

run "creates_cross_region_peering_and_symmetric_routes" {
  command = plan

  providers = {
    aws.primary = aws.primary
    aws.standby = aws.standby
  }

  variables {
    name                    = "acme-app1-dev"
    primary_vpc_id          = "vpc-11111111"
    primary_vpc_cidr        = "10.10.0.0/16"
    primary_route_table_ids = ["rtb-11111111", "rtb-11111112"]
    standby_vpc_id          = "vpc-22222222"
    standby_vpc_cidr        = "10.11.0.0/16"
    standby_route_table_ids = ["rtb-22222221"]
  }

  assert {
    condition     = length(aws_route.primary_to_standby) == 2 && length(aws_route.standby_to_primary) == 1
    error_message = "Expected symmetric routes across all private route tables."
  }

  assert {
    condition     = aws_vpc_peering_connection.this.peer_region == "us-west-2"
    error_message = "Expected peer_region to resolve to standby Region."
  }
}
