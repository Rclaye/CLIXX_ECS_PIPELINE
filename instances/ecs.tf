# ECS configuration

# ECS Cluster with EC2 Infrastructure
resource "aws_ecs_cluster" "clixx_cluster" {
  name = "clixx-cluster-rc"

  setting {
    name  = "containerInsights"
    value = "enabled"
  }

  tags = merge(
    var.common_tags,
    local.custom_tags,
    { Name = "clixx-cluster" }
  )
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

# Attach the core ECS instance policy.
resource "aws_iam_role_policy_attachment" "ecs_instance_role_policy" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role"
}

# Attach SSM policy.
resource "aws_iam_role_policy_attachment" "ecs_instance_ssm_core_policy" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Data source for a fallback ECS-optimized AMI if Packer fails or isn't used.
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
      encrypted             = true
    }
  }

  # This user_data script now assumes Packer has already placed application files on the AMI.
  user_data = base64encode(templatefile("${path.module}/user_data.sh.tpl", {
    ECS_CLUSTER_NAME         = aws_ecs_cluster.clixx_cluster.name
    AWS_REGION               = var.aws_region
    SSM_PARAM_FILE_SYSTEM_ID = aws_ssm_parameter.efs_id.name
    MOUNT_POINT              = "/var/www/html" # The application root where EFS might be used for uploads.
  }))

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "clixx-ecs-instance"
    }
  }
}

# Auto Scaling Group for ECS
resource "aws_autoscaling_group" "ecs_asg" {
  name                = "clixx-ecs-asg"
  vpc_zone_identifier = aws_subnet.private_app[*].id
  target_group_arns   = [aws_lb_target_group.clixx_tg.arn]
  health_check_type   = "ELB"
  health_check_grace_period = 300

  min_size         = 2
  max_size         = 4
  desired_capacity = 2

  protect_from_scale_in = true

  launch_template {
    id      = aws_launch_template.ecs_launch_template.id
    version = "$Latest"
  }

  tag {
    key                 = "AmazonECSManaged"
    value               = ""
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
      maximum_scaling_step_size = 5
      minimum_scaling_step_size = 1
      status                    = "ENABLED"
      target_capacity           = 100
    }
  }

  tags = merge(
    var.common_tags,
    local.custom_tags,
    { Name = "clixx-capacity-provider" }
  )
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

  tags = merge(
    var.common_tags,
    local.custom_tags,
    { Name = "clixx-ecs-task-execution-role" }
  )
}

# IAM Role for ECS Tasks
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

  tags = merge(
    var.common_tags,
    local.custom_tags,
    { Name = "clixx-ecs-task-role" }
  )
}

# Attach policies to the execution role
resource "aws_iam_role_policy_attachment" "ecs_task_execution_role_policy" {
  role       = aws_iam_role.ecs_task_execution_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# EFS access policy for task role
resource "aws_iam_policy" "ecs_efs_access_policy" {
  name        = "clixx-ecs-efs-access-policy"
  description = "Allow ECS tasks to access EFS"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "elasticfilesystem:ClientMount",
          "elasticfilesystem:ClientWrite",
          "elasticfilesystem:ClientRootAccess"
        ]
        Resource = aws_efs_file_system.clixx_efs.arn
      }
    ]
  })
}

# Attach EFS policy to task role
resource "aws_iam_role_policy_attachment" "ecs_task_role_efs_policy" {
  role       = aws_iam_role.ecs_task_role.name
  policy_arn = aws_iam_policy.ecs_efs_access_policy.arn
}

# ECS Task Definition
resource "aws_ecs_task_definition" "clixx_task" {
  family                   = "clixx-app-task"
  network_mode             = "awsvpc"
  requires_compatibilities = ["EC2"]  # Using EC2 launch type to match your infrastructure
  cpu                      = "512"
  memory                   = "1024"
  execution_role_arn       = aws_iam_role.ecs_task_execution_role.arn
  task_role_arn            = aws_iam_role.ecs_task_role.arn

  container_definitions = jsonencode([
    {
      name      = "clixx-container"
      image     = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.aws_region}.amazonaws.com/${var.ecr_repository_name}:1.1"
      essential = true
      
      portMappings = [
        {
          containerPort = 80
          hostPort      = 80
          protocol      = "tcp"
        }
      ]
      
      mountPoints = [
        {
          sourceVolume  = "wordpress-data"
          containerPath = "/var/www/html"
          readOnly      = false
        }
      ]
      
      environment = [
        {
          name  = "APACHE_SERVER_NAME"
          value = "${var.new_record}.${trimsuffix(data.aws_route53_zone.clixx_zone.name, ".")}"
        }
      ]
      
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = "/ecs/clixx-app"
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "clixx"
          "awslogs-create-group"  = "true"
        }
      }
      
      # This command fixes the Apache ServerName warning
      command = [
        "/bin/bash", 
        "-c", 
        "echo 'ServerName ${var.new_record}.${trimsuffix(data.aws_route53_zone.clixx_zone.name, ".")}' >> /etc/apache2/apache2.conf && apache2-foreground"
      ]
    }
  ])

  volume {
    name = "wordpress-data"
    
    efs_volume_configuration {
      file_system_id     = aws_efs_file_system.clixx_efs.id
      transit_encryption = "ENABLED"
      authorization_config {
        access_point_id = aws_efs_access_point.clixx_access_point.id
      }
    }
  }

  tags = merge(
    var.common_tags,
    local.custom_tags,
    { Name = "clixx-task-definition" }
  )
}

# CloudWatch Log Group for ECS
resource "aws_cloudwatch_log_group" "ecs_logs" {
  name              = "/ecs/clixx-app"
  retention_in_days = 30
  
  tags = merge(
    var.common_tags,
    local.custom_tags,
    { Name = "clixx-ecs-logs" }
  )
}

# ECS Service
resource "aws_ecs_service" "clixx_service" {
  name            = "clixx-service"
  cluster         = aws_ecs_cluster.clixx_cluster.id
  task_definition = aws_ecs_task_definition.clixx_task.arn
  desired_count   = 2
  launch_type     = "EC2"
  
  network_configuration {
    subnets          = aws_subnet.private_app[*].id
    security_groups  = [aws_security_group.ec2_sg.id]
    assign_public_ip = false
  }

  # Connect to your existing NLB target group
  load_balancer {
    target_group_arn = aws_lb_target_group.clixx_tg.arn
    container_name   = "clixx-container"
    container_port   = 80
  }

  # Ensure that the EFS mount targets are available before the ECS service starts
  depends_on = [
    aws_efs_mount_target.clixx_mount_target,
    aws_lb_listener.clixx_http_listener
  ]

  tags = merge(
    var.common_tags,
    local.custom_tags,
    { Name = "clixx-service" }
  )
}

# Using data sources from main.tf, not duplicating them