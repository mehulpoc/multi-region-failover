output "peering_connection_id" {
  description = "Inter-Region VPC peering connection ID."
  value       = aws_vpc_peering_connection.this.id
}

output "accept_status" {
  description = "Peering connection accepter status."
  value       = aws_vpc_peering_connection_accepter.this.accept_status
}
