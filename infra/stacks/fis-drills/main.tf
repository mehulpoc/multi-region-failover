module "fis" {
  source = "../../modules/fis-drill"
  count  = var.enabled ? 1 : 0

  name_prefix        = var.name_prefix
  vpc_id             = var.vpc_id
  private_subnet_ids = var.private_subnet_ids
  db_cluster_arn     = var.db_cluster_arn
  notices_lambda_arn = var.notices_lambda_arn
  ecs_cluster_arn    = var.ecs_cluster_arn
}
