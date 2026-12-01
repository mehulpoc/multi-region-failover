data "aws_iam_policy_document" "replicator_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["kafka.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "replicator" {
  name               = "${var.name}-role"
  assume_role_policy = data.aws_iam_policy_document.replicator_assume.json
}

data "aws_iam_policy_document" "replicator" {
  statement {
    sid    = "MskReplicatorClusterAndTopicAccess"
    effect = "Allow"
    actions = [
      "kafka:DescribeCluster",
      "kafka:DescribeClusterV2",
      "kafka:GetBootstrapBrokers",
      "kafka-cluster:Connect",
      "kafka-cluster:DescribeCluster",
      "kafka-cluster:ReadData",
      "kafka-cluster:WriteData",
      "kafka-cluster:CreateTopic",
      "kafka-cluster:DescribeTopic",
      "kafka-cluster:AlterTopic",
      "kafka-cluster:DescribeGroup",
      "kafka-cluster:AlterGroup",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "replicator" {
  name   = "${var.name}-policy"
  role   = aws_iam_role.replicator.id
  policy = data.aws_iam_policy_document.replicator.json
}

resource "aws_msk_replicator" "this" {
  replicator_name            = var.name
  description                = "Cross-Region MSK Replicator for booking.events"
  service_execution_role_arn = aws_iam_role.replicator.arn

  kafka_cluster {
    amazon_msk_cluster {
      msk_cluster_arn = var.source_cluster_arn
    }
    vpc_config {
      subnet_ids          = var.source_subnet_ids
      security_groups_ids = var.source_security_group_ids
    }
  }

  kafka_cluster {
    amazon_msk_cluster {
      msk_cluster_arn = var.target_cluster_arn
    }
    vpc_config {
      subnet_ids          = var.target_subnet_ids
      security_groups_ids = var.target_security_group_ids
    }
  }

  replication_info_list {
    source_kafka_cluster_arn = var.source_cluster_arn
    target_kafka_cluster_arn = var.target_cluster_arn
    target_compression_type  = "NONE"

    topic_replication {
      topic_name_configuration {
        type = "IDENTICAL"
      }
      topics_to_replicate                  = var.topics_to_replicate
      copy_access_control_lists_for_topics = true
      copy_topic_configurations            = true
      detect_and_copy_new_topics           = false
      starting_position {
        type = "LATEST"
      }
    }

    consumer_group_replication {
      consumer_groups_to_replicate        = [".*"]
      detect_and_copy_new_consumer_groups = true
      synchronise_consumer_group_offsets  = true
    }
  }
}
