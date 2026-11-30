output "vpc_id" {
  description = "VPC ID."
  value       = aws_vpc.this.id
}

output "vpc_cidr" {
  description = "VPC IPv4 CIDR block."
  value       = aws_vpc.this.cidr_block
}

output "public_subnet_ids" {
  description = "List of public subnet IDs."
  value       = aws_subnet.public[*].id
}

output "private_subnet_ids" {
  description = "List of private application subnet IDs."
  value       = aws_subnet.private[*].id
}

output "db_subnet_ids" {
  description = "List of isolated database subnet IDs."
  value       = aws_subnet.db[*].id
}

output "private_route_table_ids" {
  description = "List of private route table IDs (used for VPC peering routes)."
  value       = aws_route_table.private[*].id
}

output "db_route_table_id" {
  description = "Isolated database route table ID."
  value       = aws_route_table.db.id
}

output "availability_zones" {
  description = "Availability Zones used by the VPC."
  value       = local.azs
}
