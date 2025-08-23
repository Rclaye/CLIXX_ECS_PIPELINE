# --- Data source for the ECR Repository ---
data "aws_ecr_repository" "clixx_repo" {
  name = var.ecr_repository_name
}

# --- KMS Key for encrypting CloudWatch Logs with proper permissions ---
resource "aws_kms_key" "clixx_logs_key" {
  description             = "KMS key for encrypting Clixx application logs"
  deletion_window_in_days = 7
  enable_key_rotation     = true
  
  # Add proper policy to allow CloudWatch Logs to use this key
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Sid = "Enable IAM User Permissions",
        Effect = "Allow",
        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
        },
        Action = "kms:*",
        Resource = "*"
      },
      {
        Sid = "AllowCloudWatchLogs",
        Effect = "Allow",
        Principal = {
          Service = "logs.${var.aws_region}.amazonaws.com"
        },
        Action = [
          "kms:Encrypt*",
          "kms:Decrypt*",
          "kms:ReEncrypt*",
          "kms:GenerateDataKey*",
          "kms:Describe*"
        ],
        Resource = "*"
      }
    ]
  })
  
  tags = merge(
    var.common_tags,
    {
      Name = "clixx-logs-kms-key"
    },
    local.custom_tags
  )
}

# Add KMS key alias for easier identification
resource "aws_kms_alias" "logs_key_alias" {
  name          = "alias/clixx-logs-key"
  target_key_id = aws_kms_key.clixx_logs_key.key_id
}

# --- CloudWatch Log Group for the ECS Service - create AFTER the KMS key ---
resource "aws_cloudwatch_log_group" "clixx_log_group" {
  name              = "/ecs/clixx"
  retention_in_days = 30  # Increased from 7 to 30 days for better troubleshooting
  # kms_key_id        = aws_kms_key.clixx_logs_key.arn  # Encrypt logs for better security
  tags = merge(
    var.common_tags,
    {
      Name = "clixx-ecs-log-group"
    },
    local.custom_tags
  )
  
  # Make sure the KMS key is created first
  depends_on = [aws_kms_key.clixx_logs_key]
}

# --- ECS Task Definition with improved configuration ---
resource "aws_ecs_task_definition" "clixx_task" {
  family                   = "clixx-task"
  network_mode             = "bridge"  # Keep bridge for compatibility with EC2 launch type
  requires_compatibilities = ["EC2"]
  cpu                      = "512"     # Increased from 256 to 512 for better performance
  memory                   = "1024"    # Increased from 512 to 1024 for better performance
  execution_role_arn       = aws_iam_role.ecs_task_execution_role.arn
  task_role_arn            = aws_iam_role.ecs_task_role.arn

  volume {
    name = "wordpress-content"
    efs_volume_configuration {
      file_system_id     = aws_efs_file_system.clixx_efs.id
      transit_encryption = "ENABLED"
      authorization_config {
        access_point_id = aws_efs_access_point.clixx_access_point.id
        iam             = "ENABLED"
      }
    }
  }

  container_definitions = jsonencode([
    {
      name      = "clixx-container"
      image     = "${data.aws_ecr_repository.clixx_repo.repository_url}:latest"
      essential = true
      portMappings = [
        {
          containerPort = 80
          hostPort      = 0  # Dynamic port mapping
          protocol      = "tcp"
        }
      ]
      mountPoints = [
        {
          sourceVolume  = "wordpress-content"
          containerPath = "/var/www/html"
          readOnly      = false
        }
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.clixx_log_group.name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "clixx-app"
        }
      }
      environment = [
        {
          name  = "WORDPRESS_DB_HOST"
          value = aws_db_instance.clixx_db.address
        },
        {
          name  = "WORDPRESS_DB_NAME"
          value = aws_db_instance.clixx_db.db_name
        },
        {
          name  = "WORDPRESS_DB_USER"
          value = var.db_user
        },
        {
          name  = "WORDPRESS_DB_PASSWORD"
          value = var.db_password
        },
        {
          name  = "ECS_CLUSTER"
          value = var.ecs_cluster_name
        },
        {
          name  = "WORDPRESS_DEBUG"
          value = "1"  # Enable WordPress debug for better logging
        }
      ]
      # Updated health check configuration to use root path
      healthCheck = {
        command     = ["CMD-SHELL", "curl -f http://localhost/ || exit 1"]
        interval    = 30
        timeout     = 5
        retries     = 3
        startPeriod = 120
      }
      # Add system controls for better container performance
      systemControls = [
        {
          namespace = "net.core.somaxconn"
          value     = "1024"
        },
        {
          namespace = "net.ipv4.ip_local_port_range"
          value     = "1024 65535"
        }
      ]
    }
  ])

  depends_on = [
    aws_efs_file_system.clixx_efs,
    aws_efs_access_point.clixx_access_point,
    aws_iam_role.ecs_task_execution_role,
    aws_iam_role.ecs_task_role,
    aws_cloudwatch_log_group.clixx_log_group
  ]

  tags = merge(
    var.common_tags,
    {
      Name = "clixx-task-definition"
    },
    local.custom_tags
  )
}

# --- ECS Cluster - ensure consistent naming ---
resource "aws_ecs_cluster" "clixx_cluster-rc" {
  name = var.ecs_cluster_name

  # Add proper configuration for container insights
  setting {
    name  = "containerInsights"
    value = "enabled"
  }

  tags = merge(
    var.common_tags,
    {
      Name = var.ecs_cluster_name
    },
    local.custom_tags
  )
}

# --- Capacity Provider for the Primary Auto Scaling Group ---
resource "aws_ecs_capacity_provider" "primary_asg_cp" {
  name = "clixx-primary-asg-cp"
  auto_scaling_group_provider {
    auto_scaling_group_arn = aws_autoscaling_group.clixx_asg.arn
    managed_scaling {
      status                    = "ENABLED"
      target_capacity           = 100
      maximum_scaling_step_size = 2
      minimum_scaling_step_size = 1
    }
    managed_termination_protection = "DISABLED"
  }
}

# --- Capacity Provider for the Secondary Auto Scaling Group ---
resource "aws_ecs_capacity_provider" "secondary_asg_cp" {
  name = "clixx-secondary-asg-cp"
  auto_scaling_group_provider {
    auto_scaling_group_arn = aws_autoscaling_group.clixx_asg_secondary.arn
    managed_scaling {
      status                    = "ENABLED"
      target_capacity           = 100
      maximum_scaling_step_size = 2
      minimum_scaling_step_size = 1
    }
    managed_termination_protection = "DISABLED"
  }
}

# --- Attach Both Capacity Providers to the ECS Cluster ---
resource "aws_ecs_cluster_capacity_providers" "cluster_cp_attachment" {
  cluster_name = aws_ecs_cluster.clixx_cluster-rc.name

  capacity_providers = [
    aws_ecs_capacity_provider.primary_asg_cp.name,
    aws_ecs_capacity_provider.secondary_asg_cp.name
  ]

  default_capacity_provider_strategy {
    base              = 1
    weight            = 1
    capacity_provider = aws_ecs_capacity_provider.primary_asg_cp.name
  }

  default_capacity_provider_strategy {
    weight            = 1
    capacity_provider = aws_ecs_capacity_provider.secondary_asg_cp.name
  }
}

# --- ECS Service with improved configuration ---
resource "aws_ecs_service" "clixx_service" {
  name                 = "clixx-service"
  cluster              = aws_ecs_cluster.clixx_cluster-rc.id
  task_definition      = aws_ecs_task_definition.clixx_task.arn
  desired_count        = 1  # Reduce from 2 to 1 for initial testing
  force_new_deployment = true
  scheduling_strategy  = "REPLICA"
  deployment_minimum_healthy_percent = 50
  deployment_maximum_percent = 200
  health_check_grace_period_seconds = 300
  
  # Use explicit capacity provider strategy for clarity
  capacity_provider_strategy {
    capacity_provider = aws_ecs_capacity_provider.primary_asg_cp.name
    weight            = 1
    base              = 1
  }

  capacity_provider_strategy {
    capacity_provider = aws_ecs_capacity_provider.secondary_asg_cp.name
    weight            = 1
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.clixx_tg.arn
    container_name   = "clixx-container"
    container_port   = 80
  }

  # Enable service discovery for easier container communication
  # Add required container details for bridge network mode
  service_registries {
    registry_arn = aws_service_discovery_service.clixx_service_discovery.arn
    container_name = "clixx-container"  # Must match container name in task definition
    container_port = 80  # Must match container port in task definition
  }

  # Add a placement strategy for better distribution
  ordered_placement_strategy {
    type  = "spread"
    field = "attribute:ecs.availability-zone"
  }
  
  ordered_placement_strategy {
    type  = "binpack"
    field = "memory"
  }

  depends_on = [
    aws_lb_listener.clixx_http,
    aws_ecs_cluster_capacity_providers.cluster_cp_attachment,
    aws_service_discovery_service.clixx_service_discovery,
    aws_lb_target_group.clixx_tg,
    aws_ecs_task_definition.clixx_task
  ]

  tags = merge(
    var.common_tags,
    {
      Name = "clixx-service"
    },
    local.custom_tags
  )
}

# --- Service Discovery for ECS Service ---
resource "aws_service_discovery_private_dns_namespace" "clixx_namespace" {
  name        = "clixx.local"
  description = "Private DNS namespace for Clixx services"
  vpc         = aws_vpc.main.id

  tags = merge(
    var.common_tags,
    {
      Name = "clixx-service-discovery-namespace"
    },
    local.custom_tags
  )
}

resource "aws_service_discovery_service" "clixx_service_discovery" {
  name = "clixx-app"

  dns_config {
    namespace_id = aws_service_discovery_private_dns_namespace.clixx_namespace.id

    dns_records {
      ttl  = 10
      type = "SRV"  # Change from "A" to "SRV" for bridge network mode compatibility
    }

    routing_policy = "MULTIVALUE"
  }

  health_check_custom_config {
    failure_threshold = 1
  }

  depends_on = [aws_service_discovery_private_dns_namespace.clixx_namespace]

  tags = merge(
    var.common_tags,
    {
      Name = "clixx-service-discovery"
    },
    local.custom_tags
  )
}

# --- CloudWatch Alarms for ECS Service Health ---
resource "aws_cloudwatch_metric_alarm" "clixx_service_high_cpu" {
  alarm_name          = "clixx-service-high-cpu"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "CPUUtilization"
  namespace           = "AWS/ECS"
  period              = 300
  statistic           = "Average"
  threshold           = 80
  alarm_description   = "This metric monitors ECS service CPU utilization"
  alarm_actions       = []  # Add SNS topic ARN here if you have notifications set up
  
  dimensions = {
    ClusterName = aws_ecs_cluster.clixx_cluster-rc.name
    ServiceName = aws_ecs_service.clixx_service.name
  }

  tags = merge(
    var.common_tags,
    {
      Name = "clixx-service-high-cpu-alarm"
    },
    local.custom_tags
  )
}

resource "aws_cloudwatch_metric_alarm" "clixx_service_high_memory" {
  alarm_name          = "clixx-service-high-memory"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "MemoryUtilization"
  namespace           = "AWS/ECS"
  period              = 300
  statistic           = "Average"
  threshold           = 80
  alarm_description   = "This metric monitors ECS service memory utilization"
  alarm_actions       = []  # Add SNS topic ARN here if you have notifications set up
  
  dimensions = {
    ClusterName = aws_ecs_cluster.clixx_cluster-rc.name
    ServiceName = aws_ecs_service.clixx_service.name
  }

  tags = merge(
    var.common_tags,
    {
      Name = "clixx-service-high-memory-alarm"
    },
    local.custom_tags
  )
}

# --- CloudWatch Dashboard for ECS Monitoring ---
resource "aws_cloudwatch_dashboard" "clixx_dashboard" {
  dashboard_name = "Clixx-ECS-Dashboard"

  dashboard_body = jsonencode({
    widgets = [
      {
        type   = "metric"
        x      = 0
        y      = 0
        width  = 12
        height = 6
        properties = {
          metrics = [
            ["AWS/ECS", "CPUUtilization", "ServiceName", aws_ecs_service.clixx_service.name, "ClusterName", aws_ecs_cluster.clixx_cluster-rc.name]
          ]
          view    = "timeSeries"
          stacked = false
          region  = var.aws_region
          title   = "ECS Service CPU Utilization"
          period  = 300
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 0
        width  = 12
        height = 6
        properties = {
          metrics = [
            ["AWS/ECS", "MemoryUtilization", "ServiceName", aws_ecs_service.clixx_service.name, "ClusterName", aws_ecs_cluster.clixx_cluster-rc.name]
          ]
          view    = "timeSeries"
          stacked = false
          region  = var.aws_region
          title   = "ECS Service Memory Utilization"
          period  = 300
        }
      },
      {
        type   = "log"
        x      = 0
        y      = 6
        width  = 24
        height = 6
        properties = {
          query   = "SOURCE '${aws_cloudwatch_log_group.clixx_log_group.name}' | fields @timestamp, @message | sort @timestamp desc | limit 100"
          region  = var.aws_region
          title   = "ECS Service Logs"
          view    = "table"
        }
      }
    ]
  })
}

# --- Outputs to help with debugging ---
output "ecs_cluster_name" {
  description = "Name of the ECS cluster"
  value       = aws_ecs_cluster.clixx_cluster-rc.name
}

output "ecs_cluster_arn" {
  description = "ARN of the ECS cluster"
  value       = aws_ecs_cluster.clixx_cluster-rc.arn
}

output "ecs_service_name" {
  description = "Name of the ECS service"
  value       = aws_ecs_service.clixx_service.name
}

output "ecs_task_definition_arn" {
  description = "ARN of the ECS task definition"
  value       = aws_ecs_task_definition.clixx_task.arn
}

output "cloudwatch_dashboard_url" {
  description = "URL to the CloudWatch Dashboard"
  value       = "https://${var.aws_region}.console.aws.amazon.com/cloudwatch/home?region=${var.aws_region}#dashboards:name=${aws_cloudwatch_dashboard.clixx_dashboard.dashboard_name}"
}

output "log_group_name" {
  description = "Name of the CloudWatch Log Group"
  value       = aws_cloudwatch_log_group.clixx_log_group.name
}