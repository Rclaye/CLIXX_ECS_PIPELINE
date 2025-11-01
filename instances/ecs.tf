# ECS Cluster
resource "aws_ecs_cluster" "clixx_cluster" {
  name = "clixx-cluster-rc"
  
  setting {
    name  = "containerInsights"
    value = "enabled"
  }
  
  tags = merge(var.common_tags, {
    Name = "clixx-cluster-rc"
  })
}

# Data source for ECS-optimized AMI (if not using custom AMI)
data "aws_ami" "ecs_optimized" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["amzn2-ami-ecs-hvm-*-x86_64-ebs"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# Data source for ECR repository
data "aws_ecr_repository" "clixx_repo" {
  name = "clixx-repository2"
}

# IAM Role for ECS Instances - FIXED
resource "aws_iam_role" "ecs_instance_role" {
  name               = "clixx-ecs-instance-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })

  tags = merge(var.common_tags, {
    Name = "clixx-ecs-instance-role"
  })
  
  # Force recreation if needed to ensure profile is properly attached
  lifecycle {
    create_before_destroy = true
  }
}

# Attach ECS policies - FIXED with all necessary policies
resource "aws_iam_role_policy_attachment" "ecs_instance_role_policy" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role"
}

resource "aws_iam_role_policy_attachment" "ecs_ssm_policy" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# FIXED: Add proper CloudWatch permissions - BROADER SCOPE
resource "aws_iam_role_policy" "ecs_instance_cloudwatch_policy" {
  name = "ecs-instance-cloudwatch-policy"
  role = aws_iam_role.ecs_instance_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents",
          "logs:DescribeLogStreams",
          "logs:DescribeLogGroups"
        ]
        Resource = "*"
      }
    ]
  })
}

# FIXED: Add ECS cluster registration permissions
resource "aws_iam_role_policy" "ecs_instance_ecs_policy" {
  name = "ecs-instance-ecs-policy"
  role = aws_iam_role.ecs_instance_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "ecs:RegisterContainerInstance",
          "ecs:DeregisterContainerInstance",
          "ecs:DiscoverPollEndpoint",
          "ecs:Submit*",
          "ecs:Poll",
          "ecs:StartTelemetrySession"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ecr:GetAuthorizationToken",
          "ecr:BatchCheckLayerAvailability",
          "ecr:GetDownloadUrlForLayer",
          "ecr:BatchGetImage"
        ]
        Resource = "*"
      }
    ]
  })
}

# Create IAM Instance Profile
resource "aws_iam_instance_profile" "ecs_instance_profile" {
  name = "clixx-ecs-instance-profile"
  role = aws_iam_role.ecs_instance_role.name
  
  # Force recreation if needed
  lifecycle {
    create_before_destroy = true
  }
  
  # Ensure profile is ready before use - add delay for IAM propagation
  depends_on = [
    aws_iam_role.ecs_instance_role,
    aws_iam_role_policy_attachment.ecs_instance_role_policy,
    aws_iam_role_policy_attachment.ecs_ssm_policy,
    aws_iam_role_policy.ecs_instance_cloudwatch_policy,
    aws_iam_role_policy.ecs_instance_ecs_policy
  ]
}

# Add time delay to allow IAM profile to propagate
resource "time_sleep" "wait_for_iam" {
  depends_on = [
    aws_iam_instance_profile.ecs_instance_profile,
    aws_iam_role_policy_attachment.ecs_instance_role_policy,
    aws_iam_role_policy_attachment.ecs_ssm_policy,
    aws_iam_role_policy.ecs_instance_cloudwatch_policy,
    aws_iam_role_policy.ecs_instance_ecs_policy
  ]
  create_duration = "120s"
}

# Add time delay to ensure NAT gateways are fully operational
resource "time_sleep" "wait_for_network" {
  depends_on = [
    aws_nat_gateway.nat_gw,
    aws_route_table.private_rt,
    aws_route_table_association.private_app_rta,
    aws_route.private_nat_route
  ]
  create_duration = "120s"
}

# Launch Template for ECS Instances - FIXED
resource "aws_launch_template" "ecs_launch_template" {
  name_prefix   = "clixx-ecs-lt-"
  image_id      = coalesce(var.ecs_ami_id, data.aws_ami.ecs_optimized.id)
  instance_type = var.ec2_instance_type
  key_name      = var.private_key_name

  # CRITICAL FIX: Use name instead of ARN for instance profile
  iam_instance_profile {
    name = aws_iam_instance_profile.ecs_instance_profile.name
  }
  
  # ADD: Security group for EC2 instances (not tasks)
  vpc_security_group_ids = [aws_security_group.ecs_instance_sg.id]
  
  # Fix IMDS settings for IAM role access
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
    instance_metadata_tags      = "enabled"
  }

  monitoring {
    enabled = true
  }
  
  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = 30
      volume_type           = "gp3"
      iops                  = 3000
      delete_on_termination = true
      encrypted             = false
    }
  }

  user_data = base64encode(templatefile("${path.module}/user_data.sh.tpl", {
    ECS_CLUSTER_NAME = aws_ecs_cluster.clixx_cluster.name
    AWS_REGION       = var.aws_region
  }))

  tag_specifications {
    resource_type = "instance"
    tags = merge(var.common_tags, {
      Name = "clixx-ecs-instance"
      ECSCluster = aws_ecs_cluster.clixx_cluster.name
    })
  }

  tag_specifications {
    resource_type = "volume"
    tags = merge(var.common_tags, {
      Name = "clixx-ecs-instance-volume"
    })
  }

  lifecycle {
    create_before_destroy = true
  }

  depends_on = [
    time_sleep.wait_for_iam,
    aws_ecs_cluster.clixx_cluster
  ]
}

# Auto Scaling Group - FIXED
resource "aws_autoscaling_group" "ecs_asg" {
  name                      = "clixx-ecs-asg"
  vpc_zone_identifier       = aws_subnet.private_app[*].id
  health_check_type         = "EC2"
  health_check_grace_period = 300
  
  min_size         = var.min_size
  max_size         = var.max_size
  desired_capacity = var.desired_capacity

  protect_from_scale_in = false

  launch_template {
    id      = aws_launch_template.ecs_launch_template.id
    version = "$Latest"
  }

  tag {
    key                 = "AmazonECSManaged"
    value               = true
    propagate_at_launch = true
  }

  tag {
    key                 = "Name"
    value               = "clixx-ecs-instance"
    propagate_at_launch = true
  }

  tag {
    key                 = "ECSCluster"
    value               = aws_ecs_cluster.clixx_cluster.name
    propagate_at_launch = true
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 50
    }
  }
  
  lifecycle {
    ignore_changes        = [desired_capacity]
    create_before_destroy = true
  }
  
  depends_on = [
    aws_launch_template.ecs_launch_template,
    aws_ecs_cluster.clixx_cluster,
    time_sleep.wait_for_network
  ]
}

# ECS Capacity Provider - FIXED
resource "aws_ecs_capacity_provider" "clixx_capacity_provider" {
  name = "clixx-capacity-provider"

  auto_scaling_group_provider {
    auto_scaling_group_arn         = aws_autoscaling_group.ecs_asg.arn
    managed_termination_protection = "DISABLED"

    managed_scaling {
      maximum_scaling_step_size = 1000
      minimum_scaling_step_size = 1
      status                    = "ENABLED"
      target_capacity           = 100
      instance_warmup_period    = 300
    }
  }

  tags = merge(var.common_tags, {
    Name = "clixx-capacity-provider"
  })

  depends_on = [
    aws_autoscaling_group.ecs_asg,
    aws_ecs_cluster.clixx_cluster
  ]
}

# Attach Capacity Provider to Cluster - FIXED
resource "aws_ecs_cluster_capacity_providers" "clixx_cluster_cp" {
  cluster_name = aws_ecs_cluster.clixx_cluster.name

  capacity_providers = [aws_ecs_capacity_provider.clixx_capacity_provider.name]

  default_capacity_provider_strategy {
    base              = 1
    weight            = 100
    capacity_provider = aws_ecs_capacity_provider.clixx_capacity_provider.name
  }
  
  depends_on = [
    aws_ecs_cluster.clixx_cluster,
    aws_ecs_capacity_provider.clixx_capacity_provider
  ]
}

# IAM Role for ECS Task Execution - FIXED
resource "aws_iam_role" "ecs_task_execution_role" {
  name = "clixx-ecs-task-execution-role"
  
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "ecs-tasks.amazonaws.com"
      }
    }]
  })

  tags = merge(var.common_tags, {
    Name = "clixx-ecs-task-execution-role"
  })
}

resource "aws_iam_role_policy_attachment" "ecs_task_execution_policy" {
  role       = aws_iam_role.ecs_task_execution_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# FIXED: Add CloudWatch logs permissions for tasks
resource "aws_iam_role_policy" "ecs_task_execution_logs_policy" {
  name = "ecs-task-execution-logs-policy"
  role = aws_iam_role.ecs_task_execution_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "arn:aws:logs:${var.aws_region}:*:*"
      }
    ]
  })
}

# CloudWatch Log Group - FIXED (created before task definition)
resource "aws_cloudwatch_log_group" "ecs_logs" {
  name              = "/ecs/clixx-container-logs"
  retention_in_days = 30
  
  tags = merge(var.common_tags, {
    Name = "clixx-ecs-logs"
  })
}

# ECS Task Definition - FIXED for awsvpc
resource "aws_ecs_task_definition" "clixx_task" {
  family                   = "clixx-app-task"
  network_mode             = "awsvpc"
  requires_compatibilities = ["EC2"]
  cpu                      = "256"
  memory                   = "512"
  execution_role_arn       = aws_iam_role.ecs_task_execution_role.arn
  
  container_definitions = jsonencode([{
    name      = "clixx-container"
    image     = "${data.aws_ecr_repository.clixx_repo.repository_url}:${var.ecr_image_tag}"
    essential = true
    
    environment = [
      {
        name  = "DB_NAME"
        value = var.db_name
      },
      {
        name  = "DB_USER"
        value = var.db_user
      },
      {
        name  = "DB_PASSWORD"
        value = var.db_password
      },
      {
        name  = "DB_HOST"
        value = aws_db_instance.clixx_db.address
      }
    ]
    
    # CRITICAL: awsvpc mode doesn't use hostPort
    portMappings = [{
      containerPort = 80
      protocol      = "tcp"
    }]
    
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.ecs_logs.name
        "awslogs-region"        = var.aws_region
        "awslogs-stream-prefix" = "ecs"
      }
    }
    
    # Add health check
    healthCheck = {
      command     = ["CMD-SHELL", "curl -f http://localhost/ || exit 1"]
      interval    = 30
      timeout     = 5
      retries     = 3
      startPeriod = 60
    }
  }])
  
  tags = merge(var.common_tags, {
    Name = "clixx-app-task"
  })
  
  depends_on = [
    aws_iam_role.ecs_task_execution_role,
    aws_iam_role_policy.ecs_task_execution_logs_policy,
    aws_cloudwatch_log_group.ecs_logs,
    data.aws_ecr_repository.clixx_repo
  ]
}

# Security Group for ECS EC2 Instances (hosts)
resource "aws_security_group" "ecs_instance_sg" {
  name_prefix = "clixx-ecs-instance-"
  description = "Security group for ECS EC2 instances"
  vpc_id      = aws_vpc.main.id

  # Allow SSH access from bastion
  ingress {
    description     = "SSH from Bastion"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.bastion_sg.id]
  }

  # Allow ECS agent communication
  ingress {
    description = "ECS agent introspection"
    from_port   = 51678
    to_port     = 51679
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  # Allow all outbound traffic (needed for pulling images, AWS API calls, etc.)
  egress {
    description = "Allow all outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.common_tags, {
    Name = "clixx-ecs-instance-sg"
  })

  lifecycle {
    create_before_destroy = true
  }
  
  depends_on = [aws_vpc.main]
}

# CRITICAL: Add security group specifically for ECS tasks (awsvpc mode)
resource "aws_security_group" "ecs_tasks_sg" {
  name_prefix = "clixx-ecs-tasks-"
  description = "Security group for ECS tasks in awsvpc mode"
  vpc_id      = aws_vpc.main.id

  # Allow traffic from NLB subnets (NLB doesn't have security groups)
  ingress {
    description = "Allow traffic from public subnets (NLB)"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [for subnet in aws_subnet.public : subnet.cidr_block]
  }
  
  # Also allow from VPC CIDR for internal communication
  ingress {
    description = "Allow traffic from VPC"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  # Allow tasks to communicate with RDS
  egress {
    description     = "Allow access to RDS"
    from_port       = 3306
    to_port         = 3306
    protocol        = "tcp"
    security_groups = [aws_security_group.rds_sg.id]
  }

  # Allow tasks to pull from ECR and access AWS services
  egress {
    description = "Allow HTTPS for ECR and AWS services"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Allow DNS
  egress {
    description = "Allow DNS"
    from_port   = 53
    to_port     = 53
    protocol    = "udp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.common_tags, {
    Name = "clixx-ecs-tasks-sg"
  })

  lifecycle {
    create_before_destroy = true
  }
  
  depends_on = [aws_vpc.main]
}

# Update RDS security group to allow traffic from ECS tasks
resource "aws_security_group_rule" "rds_from_ecs_tasks" {
  type                     = "ingress"
  from_port                = 3306
  to_port                  = 3306
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.ecs_tasks_sg.id
  security_group_id        = aws_security_group.rds_sg.id
  description              = "Allow ECS tasks to access RDS"
}

# ECS Service - FIXED for awsvpc
resource "aws_ecs_service" "clixx_service" {
  name                = "clixx-app-service"
  cluster             = aws_ecs_cluster.clixx_cluster.id
  task_definition     = aws_ecs_task_definition.clixx_task.arn
  desired_count       = 1  # Start with 1 task for debugging
  scheduling_strategy = "REPLICA"
  
  # REMOVED: wait_for_steady_state to prevent Terraform timeout
  # The service will deploy in background
  
  # CRITICAL: Use capacity provider instead of launch_type for better placement
  capacity_provider_strategy {
    capacity_provider = aws_ecs_capacity_provider.clixx_capacity_provider.name
    weight            = 100
    base              = 1
  }
  
  # CRITICAL: Network configuration for awsvpc mode
  network_configuration {
    subnets          = aws_subnet.private_app[*].id
    security_groups  = [aws_security_group.ecs_tasks_sg.id]  # Use task-specific SG
    assign_public_ip = false
  }
  
  load_balancer {
    target_group_arn = aws_lb_target_group.clixx_tg.arn
    container_name   = "clixx-container"
    container_port   = 80
  }
  
  # ADDED: Health check grace period to allow time for container startup
  health_check_grace_period_seconds = 300
  
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  deployment_maximum_percent         = 200
  deployment_minimum_healthy_percent = 50
  
  # UPDATED: Better placement strategies
  ordered_placement_strategy {
    type  = "spread"
    field = "attribute:ecs.availability-zone"
  }
  
  ordered_placement_strategy {
    type  = "spread"
    field = "instanceId"
  }
  
  # ADDED: Force new deployment on changes
  force_new_deployment = false
  
  depends_on = [
    aws_ecs_task_definition.clixx_task,
    aws_lb_target_group.clixx_tg,
    aws_autoscaling_group.ecs_asg,
    aws_iam_role_policy.ecs_task_execution_logs_policy,
    aws_security_group.ecs_tasks_sg,
    aws_ecs_cluster_capacity_providers.clixx_cluster_cp,
    time_sleep.wait_for_network
  ]
  
  lifecycle {
    ignore_changes = [desired_count]
  }
  
  tags = merge(var.common_tags, {
    Name = "clixx-app-service"
  })
}

# Outputs
output "ecs_cluster_name" {
  description = "Name of the ECS cluster"
  value       = aws_ecs_cluster.clixx_cluster.name
}

output "ecs_service_name" {
  description = "Name of the ECS service"
  value       = aws_ecs_service.clixx_service.name
}