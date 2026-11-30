data "aws_region" "standby" {
  provider = aws.standby
}

resource "aws_vpc_peering_connection" "this" {
  provider = aws.primary

  vpc_id      = var.primary_vpc_id
  peer_vpc_id = var.standby_vpc_id
  peer_region = data.aws_region.standby.name
  auto_accept = false

  tags = {
    Name = "${var.name}-peering"
    Side = "requester"
  }
}

resource "aws_vpc_peering_connection_accepter" "this" {
  provider = aws.standby

  vpc_peering_connection_id = aws_vpc_peering_connection.this.id
  auto_accept               = true

  tags = {
    Name = "${var.name}-peering"
    Side = "accepter"
  }
}

resource "aws_vpc_peering_connection_options" "requester" {
  provider = aws.primary

  vpc_peering_connection_id = aws_vpc_peering_connection_accepter.this.id

  requester {
    allow_remote_vpc_dns_resolution = true
  }
}

resource "aws_vpc_peering_connection_options" "accepter" {
  provider = aws.standby

  vpc_peering_connection_id = aws_vpc_peering_connection_accepter.this.id

  accepter {
    allow_remote_vpc_dns_resolution = true
  }
}

resource "aws_route" "primary_to_standby" {
  provider = aws.primary
  count    = length(var.primary_route_table_ids)

  route_table_id            = var.primary_route_table_ids[count.index]
  destination_cidr_block    = var.standby_vpc_cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.this.id
}

resource "aws_route" "standby_to_primary" {
  provider = aws.standby
  count    = length(var.standby_route_table_ids)

  route_table_id            = var.standby_route_table_ids[count.index]
  destination_cidr_block    = var.primary_vpc_cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.this.id
}
