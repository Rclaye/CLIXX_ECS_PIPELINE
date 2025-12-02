# ========================================
# ECS CLUSTER & SERVICE - SIMPLIFIED
# ========================================

resource "aws_ecs_cluster" "clixx_cluster" {
  name = "clixx-cluster-rc"
  
  setting {
    name  = "containerInsights"
    value = "enabled"
  }
  
  tags = { Name = "clixx-cluster" }
}

data "aws_ecr_repository" "clixx_repo" {
  name = "clixx-repository2"  # Switch to the repository with correct wp-config
}

# SSM Parameters
resource "aws_ssm_parameter" "ecr_repository_url_ecs" {
  name  = "/clixx/ecr_repository_url"
  type  = "String"
  value = data.aws_ecr_repository.clixx_repo.repository_url
  tags  = { Name = "clixx-ecr-repository-url" }
}

resource "aws_ssm_parameter" "ecr_repository_name_ecs" {
  name  = "/clixx/ecr_repository_name"
  type  = "String"
  value = "clixx-repository2"  # Update parameter to match
  tags  = { Name = "clixx-ecr-repository-name" }
}

resource "aws_ssm_parameter" "ecs_cluster_name" {
  name  = "/clixx/ecs_cluster_name"
  type  = "String"
  value = aws_ecs_cluster.clixx_cluster.name
  tags  = { Name = "clixx-ecs-cluster-name" }
}

# REMOVED: All ASG, Launch Template, old IAM roles
# These are replaced by Managed Instances

# ========================================
# TASK ROLES (for containers, not instances)
# ========================================

resource "aws_iam_role" "ecs_task_execution_role" {
  name = "clixx-ecs-task-execution-role"
  
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ecs_task_execution_role_policy" {
  role       = aws_iam_role.ecs_task_execution_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role" "ecs_task_role" {
  name = "clixx-ecs-task-role"
  
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
    }]
  })
  
  tags = { Name = "clixx-ecs-task-role" }
}

# CloudWatch Log Group
resource "aws_cloudwatch_log_group" "ecs_logs" {
  name              = "/ecs/clixx-app"
  retention_in_days = 30
  tags              = { Name = "clixx-app-logs" }
}

# ========================================
# TASK DEFINITION - bridge mode
# ========================================

resource "aws_ecs_task_definition" "clixx_task_definition" {
  family                   = "application-task-definition"
  network_mode             = "bridge"  # CHANGED: From awsvpc to bridge (like your classmate)
  requires_compatibilities = ["EC2"]
  cpu                      = "512"     # INCREASED: WordPress + Apache needs more CPU
  memory                   = "1024"    # INCREASED: WordPress + Apache needs more memory
  execution_role_arn       = aws_iam_role.ecs_task_execution_role.arn
  task_role_arn            = aws_iam_role.ecs_task_role.arn
  
  container_definitions = jsonencode([
    {
      name      = "clixx-container"
      image     = "${data.aws_ecr_repository.clixx_repo.repository_url}:latest"  # ✅ This is CORRECT - Jenkins tagged it as 'latest' too
      essential = true
      
      # Resource reservations for container
      cpu    = 512
      memory = 1024
      
      portMappings = [{
        containerPort = 80
        hostPort      = 0  # ✅ CORRECT for bridge mode - dynamic port mapping
        protocol      = "tcp"
      }]
      
      healthCheck = {
        command     = ["CMD-SHELL", "curl -f http://localhost/ || exit 1"]
        interval    = 30
        timeout     = 5
        retries     = 3
        startPeriod = 120  # REDUCED: TCP health checks are faster, don't need 300s
      }
      
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.ecs_logs.name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "ecs"
        }
      }
    }
  ])
  
  tags = { Name = "clixx-app-task" }
  
  depends_on = [
    aws_cloudwatch_log_group.ecs_logs
  ]
}

# ========================================
# CAPACITY PROVIDER ASSOCIATION
# ========================================

resource "aws_ecs_cluster_capacity_providers" "clixx_cluster_capacity_providers" {
  cluster_name = aws_ecs_cluster.clixx_cluster.name

  capacity_providers = [aws_ecs_capacity_provider.asg_provider.name]

  default_capacity_provider_strategy {
    base              = 1
    weight            = 100
    capacity_provider = aws_ecs_capacity_provider.asg_provider.name
  }
  
  depends_on = [
    aws_ecs_cluster.clixx_cluster,
    aws_ecs_capacity_provider.asg_provider
  ]
}

# ========================================
# ECS SERVICE
# ========================================

resource "aws_ecs_service" "clixx_app_service" {
  name                = "clixx-app-service"
  cluster             = aws_ecs_cluster.clixx_cluster.id
  task_definition     = aws_ecs_task_definition.clixx_task_definition.arn
  desired_count       = 2
  scheduling_strategy = "REPLICA"

  health_check_grace_period_seconds = 300  # CHANGED: Reduced from 900 to 300 seconds (5 min)

  capacity_provider_strategy {
    capacity_provider = aws_ecs_capacity_provider.asg_provider.name
    weight            = 100
    base              = 1
  }
  
  load_balancer {
    target_group_arn = aws_lb_target_group.clixx_tg.arn
    container_name   = "clixx-container"
    container_port   = 80
  }
  
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  deployment_maximum_percent         = 200
  deployment_minimum_healthy_percent = 50
  
  depends_on = [
    aws_ecs_task_definition.clixx_task_definition,
    aws_lb_target_group.clixx_tg,
    aws_lb_listener.clixx_http_listener,
    aws_ecs_cluster_capacity_providers.clixx_cluster_capacity_providers,
    aws_db_instance.clixx_db
  ]
  
  lifecycle {
    ignore_changes = [desired_count]
  }
  
  tags = { Name = "clixx-app-service" }
}

resource "aws_ssm_parameter" "ecs_service_name" {
  name  = "/clixx/ecs_service_name"
  type  = "String"
  value = aws_ecs_service.clixx_app_service.name
  tags  = { Name = "clixx-ecs-service-name" }
}
