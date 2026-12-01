output "replicator_arn" {
  value = aws_msk_replicator.this.arn
}

output "replicator_name" {
  value = aws_msk_replicator.this.replicator_name
}
