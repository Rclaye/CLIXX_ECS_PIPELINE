# ECS Cluster with EC2 Infrastructure
resource "aws_ecs_cluster" "clixx_cluster" {
  name = "clixx-cluster-rc"

  setting {
    name  = "containerInsights"
    value = "enabled"
  }

  tags = {
    Name = "clixx-cluster"
  }
}

# Data source for existing ECR repository
data "aws_ecr_repository" "clixx_repo" {
  name = "clixx-repository"
}

# Create SSM Parameter for ECS Cluster name - needed for user_data script
resource "aws_ssm_parameter" "ecs_cluster_name" {
  name  = "/clixx/ecs_cluster_name"
  type  = "String"
  value = aws_ecs_cluster.clixx_cluster.name

  tags = {
    Name = "clixx-ecs-cluster-name"
  }
}

# IAM role for EC2 instances that will host ECS tasks
resource "aws_iam_role" "ecs_instance_role" {
  name = "clixx-ecs-instance-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
      }
    ]
  })

  tags = {
    Name = "clixx-ecs-instance-role"
  }
}

# Create IAM instance profile
resource "aws_iam_instance_profile" "ecs_instance_profile" {
  name = "clixx-ecs-instance-profile"
  role = aws_iam_role.ecs_instance_role.name
}

# Attach the core ECS instance policy. This is REQUIRED for the instance to register with the cluster.
resource "aws_iam_role_policy_attachment" "ecs_instance_role_policy" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role"
}

# Attach SSM policy. This is REQUIRED for the user_data script to fetch parameters and for Session Manager.
resource "aws_iam_role_policy_attachment" "ecs_instance_ssm_core_policy" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Add a policy to allow the EC2 instance to read the specific SSM parameters it needs.
# This is more secure than giving broad read access.
resource "aws_iam_policy" "ssm_parameter_access" {
  name        = "clixx-ssm-parameter-access"
  description = "Allow access to SSM parameters needed by ECS instances"

  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect   = "Allow",
        Action   = "ssm:GetParameter",
        Resource = "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter/clixx/efs_id"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ecs_instance_ssm_param_policy" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = aws_iam_policy.ssm_parameter_access.arn
}


# Data source for ECS-optimized AMI (Amazon Linux 2)
data "aws_ami" "ecs_optimized" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["amzn2-ami-ecs-hvm-*-x86_64-ebs"]
  }
}

# Launch Template for ECS Instances
resource "aws_launch_template" "ecs_launch_template" {
  name_prefix   = "clixx-ecs-launch-template"
  image_id      = var.app_ami_id != "" ? var.app_ami_id : data.aws_ami.ecs_optimized.id
  instance_type = "c4.large"
  key_name      = var.private_key_name

  vpc_security_group_ids = [aws_security_group.ec2_sg.id]

  monitoring {
    enabled = true
  }

  iam_instance_profile {
    name = aws_iam_instance_profile.ecs_instance_profile.name
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = 30
      volume_type           = "gp3"
      delete_on_termination = true
      encrypted             = true # It's best practice to encrypt instance volumes
    }
  }

  user_data = base64encode(templatefile("${path.module}/user_data.sh.tpl", {
    ECS_CLUSTER_NAME         = aws_ecs_cluster.clixx_cluster.name
    AWS_REGION               = var.aws_region
    SSM_PARAM_FILE_SYSTEM_ID = aws_ssm_parameter.efs_id.name # Pass the parameter name, not the value
    MOUNT_POINT              = "/var/www/html"
  }))

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "clixx-ecs-instance"
    }
  }

  depends_on = [
    aws_iam_instance_profile.ecs_instance_profile,
  ]
}

# Auto Scaling Group for ECS
resource "aws_autoscaling_group" "ecs_asg" {
  name                      = "clixx-ecs-asg"
  vpc_zone_identifier       = aws_subnet.private_app[*].id
  target_group_arns         = [aws_lb_target_group.clixx_tg.arn]
  health_check_type         = "ELB"
  health_check_grace_period = 300

  min_size         = 2
  max_size         = 4
  desired_capacity = 2

  protect_from_scale_in = false # Set to false to allow managed scaling to work properly

  launch_template {
    id      = aws_launch_template.ecs_launch_template.id
    version = "$Latest"
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 50 # Lowered to 50% for 2-instance ASG
    }
  }

  enabled_metrics = [
    "GroupMinSize",
    "GroupMaxSize",
    "GroupDesiredCapacity",
    "GroupInServiceInstances",
  ]

  tag {
    key                 = "AmazonECSManaged"
    value               = "" # The value should be empty for ECS to manage it
    propagate_at_launch = true
  }

  tag {
    key                 = "Name"
    value               = "clixx-ecs-instance"
    propagate_at_launch = true
  }
}

# ECS Capacity Provider
resource "aws_ecs_capacity_provider" "clixx_capacity_provider" {
  name = "clixx-capacity-provider"

  auto_scaling_group_provider {
    auto_scaling_group_arn         = aws_autoscaling_group.ecs_asg.arn
    managed_termination_protection = "ENABLED"

    managed_scaling {
      status          = "ENABLED"
      target_capacity = 100
    }
  }
}

# ECS Cluster Capacity Provider Association
resource "aws_ecs_cluster_capacity_providers" "clixx_cluster_capacity_providers" {
  cluster_name = aws_ecs_cluster.clixx_cluster.name

  capacity_providers = [aws_ecs_capacity_provider.clixx_capacity_provider.name]

  default_capacity_provider_strategy {
    base              = 1
    weight            = 100
    capacity_provider = aws_ecs_capacity_provider.clixx_capacity_provider.name
  }
}

# IAM Role for ECS Task Execution
resource "aws_iam_role" "ecs_task_execution_role" {
  name = "clixx-ecs-task-execution-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
      }
    ]
  })
}

# Attach the AWS managed ECS Task Execution Role policy
resource "aws_iam_role_policy_attachment" "ecs_task_execution_role_policy" {
  role       = aws_iam_role.ecs_task_execution_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# IAM Role for the running Task/Application
resource "aws_iam_role" "ecs_task_role" {
  name = "clixx-ecs-task-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
      }
    ]
  })

  tags = {
    Name = "clixx-ecs-task-role"
  }
}

# CloudWatch Log Group for ECS
resource "aws_cloudwatch_log_group" "ecs_logs" {
  name              = "/ecs/clixx-app"
  retention_in_days = 30

  tags = {
    Name = "clixx-app-logs"
  }
}

# ECS Task Definition
resource "aws_ecs_task_definition" "clixx_task_definition" {
  family                   = "application-task-definition"
  network_mode             = "bridge"
  requires_compatibilities = ["EC2"]
  cpu                      = "1024"
  memory                   = "3072"
  execution_role_arn       = aws_iam_role.ecs_task_execution_role.arn
  task_role_arn            = aws_iam_role.ecs_task_role.arn

  volume {
    name      = "wordpress-data"
    host_path = "/var/www/html"
  }

  container_definitions = jsonencode([
    {
      name      = "clixx-container"
      image     = "${data.aws_ecr_repository.clixx_repo.repository_url}:clixx-img-1.0"
      essential = true

      mountPoints = [
        {
          sourceVolume  = "wordpress-data",
          containerPath = "/var/www/html",
          readOnly      = false
        }
      ],

      environment = [
        {
          name  = "WORDPRESS_DB_HOST"
          value = aws_db_instance.clixx_db.address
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
          name  = "WORDPRESS_DB_NAME"
          value = var.db_name
        }
      ],

      portMappings = [
        {
          containerPort = 80
          hostPort      = 80
          protocol      = "tcp"
        }
      ]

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

  tags = {
    Name = "clixx-app-task"
  }
}

# ECS Service definition
resource "aws_ecs_service" "clixx_app_service" {
  name            = "clixx-app-service"
  cluster         = aws_ecs_cluster.clixx_cluster.id
  task_definition = aws_ecs_task_definition.clixx_task_definition.arn
  desired_count   = 2

  # Using capacity provider strategy instead of launch type
  capacity_provider_strategy {
    capacity_provider = aws_ecs_capacity_provider.clixx_capacity_provider.name
    weight            = 1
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

  # Reduce deployment maximum percent to allow faster scaling down
  deployment_maximum_percent         = 150
  deployment_minimum_healthy_percent = 50
  
  # Set a reasonable force_delete timeout to prevent long waits during destroy
  force_delete_timeout = "15m"

  # This ensures the ASG and Capacity Provider are set up before the service tries to use them
  depends_on = [
    aws_ecs_cluster_capacity_providers.clixx_cluster_capacity_providers,
    aws_lb_listener.clixx_http_listener
  ]

  # Add desired_count to ignore_changes. This allows our Jenkins
  # pre-destroy script to set the count to 0 without Terraform interfering.
  lifecycle {
    ignore_changes = [
      desired_count,
      capacity_provider_strategy
    ]
    # Create a replacement before destroying the old resource
    create_before_destroy = true
  }

  tags = {
    Name = "clixx-app-service"
  }
}

# Create SSM Parameter for ECS Service name
resource "aws_ssm_parameter" "ecs_service_name" {
  name  = "/clixx/ecs_service_name"
  type  = "String"
  value = aws_ecs_service.clixx_app_service.name

  tags = {
    Name = "clixx-ecs-service-name"
  }
}