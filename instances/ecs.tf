# ECS Cluster with EC2 Infrastructure
resource "aws_ecs_cluster" "clixx_cluster" {
  name = "clixx-cluster-rc"
  
  setting {
    name  = "containerInsights"
    value = "enabled"
  }
  
  tags = {
    Name = var.ecs_cluster_name
  }
}

# Data source for ECR repository
data "aws_ecr_repository" "clixx_repo" {
  name = var.ecr_repository_name
}

# Placeholder null resource for image build completion
resource "null_resource" "image_build_complete" {
  triggers = {
    image_tag = var.ecr_image_tag
  }
}

# Create SSM Parameter for ECS Cluster name - needed for user_data script
resource "aws_ssm_parameter" "ecs_cluster_name" {
  name  = "/clixx/ecs_cluster_name"
  type  = "String"
  value = aws_ecs_cluster.clixx_cluster.name
  
  tags = {
    Name = "clixx-ecs-cluster-name"
  }
  
  depends_on = [aws_ecs_cluster.clixx_cluster]
}

# IAM role setup - moved earlier in the sequence
# Create new EC2 instance role for ECS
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

# Attach ECS instance role policy
resource "aws_iam_role_policy_attachment" "ecs_instance_role_policy" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role"
}

# Add SSM parameter access policy to allow EC2 instances to read SSM parameters
resource "aws_iam_policy" "ssm_parameter_access" {
  name        = "clixx-ssm-parameter-access"
  description = "Allow access to SSM parameters"

  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect = "Allow",
        Action = [
          "ssm:GetParameter",
          "ssm:GetParameters",
          "ssm:GetParametersByPath",
          "ssm:PutParameter"  # Add PutParameter permission
        ],
        Resource = "arn:aws:ssm:*:*:parameter/clixx/*"
      }
    ]
  })
}

# Attach SSM parameter policy to the EC2 instance role
resource "aws_iam_role_policy_attachment" "ecs_instance_ssm_policy" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = aws_iam_policy.ssm_parameter_access.arn
}

# Add explicit SSM policy attachment for Session Manager connectivity
resource "aws_iam_role_policy_attachment" "ecs_instance_ssm_core_policy" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Add a CloudWatch Logs policy to allow the SSM agent to send logs
resource "aws_iam_role_policy_attachment" "ecs_instance_cloudwatch_logs_policy" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchLogsFullAccess"
}

# Add additional policies to allow EC2 instances to access all required AWS services
resource "aws_iam_role_policy_attachment" "ec2_ecr_policy" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = "arn:aws:iam::aws:policy/EC2InstanceProfileForImageBuilderECRContainerBuilds"
}

resource "aws_iam_role_policy_attachment" "ec2_cloudwatch_policy" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

# Add custom policy for S3 and other network-related permissions
resource "aws_iam_policy" "ec2_network_policy" {
  name        = "clixx-ec2-network-policy"
  description = "Allow EC2 instances to access networking resources and S3"
  
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect = "Allow",
        Action = [
          "s3:GetObject",
          "s3:ListBucket"
        ],
        Resource = [
          "arn:aws:s3:::amazonlinux-2-repos-*/*",
          "arn:aws:s3:::amazonlinux-2-repos-*"
        ]
      },
      {
        Effect = "Allow",
        Action = [
          "ec2:DescribeInstances",
          "ec2:DescribeTags",
          "ec2:DescribeNetworkInterfaces"
        ],
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ec2_network_policy_attachment" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = aws_iam_policy.ec2_network_policy.arn
}

# Add custom policy for ECS and ECR diagnostic commands
resource "aws_iam_policy" "ecs_diagnostic_policy" {
  name        = "clixx-ecs-diagnostic-policy"
  description = "Allows running diagnostic commands for ECS and ECR from instance."

  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect = "Allow",
        Action = [
          "ecs:ListContainerInstances",
          "ecs:DescribeContainerInstances"
        ],
        Resource = aws_ecs_cluster.clixx_cluster.arn
      },
      {
        Effect   = "Allow",
        Action   = "ecr:DescribeImages",
        Resource = data.aws_ecr_repository.clixx_repo.arn  # Updated to use data source
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ecs_diagnostic_policy_attachment" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = aws_iam_policy.ecs_diagnostic_policy.arn
}

# Create IAM instance profile
resource "aws_iam_instance_profile" "ecs_instance_profile" {
  name = "clixx-ecs-instance-profile"
  role = aws_iam_role.ecs_instance_role.name
}

# Data source for ECS-optimized AMI (Amazon Linux 2) - moved up with other prerequisites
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

# Launch Template for ECS Instances
resource "aws_launch_template" "ecs_launch_template" {
  name_prefix   = "clixx-ecs-launch-template"
  image_id      = var.ec2_ami != "" ? var.ec2_ami : data.aws_ami.ecs_optimized.id
  instance_type = "c4.large"
  key_name      = var.private_key_name

  vpc_security_group_ids = [aws_security_group.ec2_sg.id]

  # Enable detailed monitoring for faster metric collection
  monitoring {
    enabled = true
  }

  iam_instance_profile {
    name = aws_iam_instance_profile.ecs_instance_profile.name
  }

  # Root volume configuration
  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = 30
      volume_type           = "gp3"
      iops                  = 3000
      throughput            = 125
      delete_on_termination = true
      encrypted             = false
    }
  }

  # Clean, fixed user_data script that ensures proper cluster registration
  user_data = base64encode(<<-EOF
#!/bin/bash
set -e

# Stop ECS service first
systemctl stop ecs || true

# Clean up existing ECS state
rm -rf /var/lib/ecs/data/*
mkdir -p /etc/ecs
mkdir -p /var/log/ecs

# Write clean configuration with hardcoded cluster name
cat > /etc/ecs/ecs.config << 'EOC'
ECS_CLUSTER=clixx-cluster-rc
ECS_AVAILABLE_LOGGING_DRIVERS=["json-file","awslogs"]
ECS_ENGINE_TASK_CLEANUP_WAIT_DURATION=1h
ECS_IMAGE_PULL_BEHAVIOR=prefer-cached
ECS_ENABLE_CONTAINER_METADATA=true
EOC

# Set environment variables as backup
echo 'ECS_CLUSTER=clixx-cluster-rc' >> /etc/environment
echo 'export ECS_CLUSTER=clixx-cluster-rc' >> /etc/profile.d/ecs.sh
chmod +x /etc/profile.d/ecs.sh

# Start services in correct order
systemctl restart docker
sleep 5
systemctl start ecs

# Create health check file
mkdir -p /var/www/html
echo '<?php header("Content-Type: text/plain"); echo "OK"; ?>' > /var/www/html/health.php
chmod 644 /var/www/html/health.php

# Record identity for debugging
INSTANCE_ID=$(curl -s http://169.254.169.254/latest/meta-data/instance-id)
aws ssm put-parameter \
  --name "/clixx/ecs_debug_identity" \
  --value "$INSTANCE_ID joined clixx-cluster-rc at $(date)" \
  --type String \
  --overwrite \
  --region ${var.aws_region}

echo "ECS instance bootstrap complete at $(date)"
  EOF
  )

  # Add tags that are propagated to the instances
  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "clixx-ecs-instance"
      AmazonECSManaged = "true"
      ECSCluster = aws_ecs_cluster.clixx_cluster.name
    }
  }

  depends_on = [
    aws_iam_instance_profile.ecs_instance_profile,
    data.aws_ecr_repository.clixx_repo,
    aws_ssm_parameter.ecs_cluster_name
  ]
}

# Auto Scaling Group for ECS
resource "aws_autoscaling_group" "ecs_asg" {
  name                = "clixx-ecs-asg"
  vpc_zone_identifier = aws_subnet.private_app[*].id
  target_group_arns   = [aws_lb_target_group.clixx_tg.arn]
  health_check_type   = "ELB"
  health_check_grace_period = 300
  
  min_size         = 1
  max_size         = 2
  desired_capacity = 1

  # Enable instance protection from scale in - required for ECS managed termination protection
  protect_from_scale_in = true

  launch_template {
    id      = aws_launch_template.ecs_launch_template.id
    version = "$Latest"
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 90
    }
    # Use tag or metadata version changes instead
    triggers = ["tag"]
  }

  enabled_metrics = [
    "GroupMinSize",
    "GroupMaxSize",
    "GroupDesiredCapacity",
    "GroupInServiceInstances",
    "GroupPendingInstances",
    "GroupStandbyInstances",
    "GroupTerminatingInstances",
    "GroupTotalInstances"
  ]

  tag {
    key                 = "AmazonECSManaged"
    value               = "true"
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
  
  # Lifecycle to ignore changes to desired capacity that might be made by AWS auto scaling
  lifecycle {
    ignore_changes = [desired_capacity]
  }
  
  depends_on = [
    aws_launch_template.ecs_launch_template,
    aws_lb_target_group.clixx_tg
  ]
}

# ECS Capacity Provider
resource "aws_ecs_capacity_provider" "clixx_capacity_provider" {
  name = "clixx-capacity-provider"

  auto_scaling_group_provider {
    auto_scaling_group_arn         = aws_autoscaling_group.ecs_asg.arn
    managed_termination_protection = "ENABLED"  # This is correct - AWS expects a string

    managed_scaling {
      maximum_scaling_step_size = 2
      minimum_scaling_step_size = 1
      status                    = "ENABLED"
      target_capacity           = 100
      instance_warmup_period    = 300
    }
  }

  # Add explicit dependency on the ASG
  depends_on = [
    aws_autoscaling_group.ecs_asg
  ]
}

# ECS Cluster Capacity Provider
resource "aws_ecs_cluster_capacity_providers" "clixx_cluster_capacity_providers" {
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

# Create ECS Task Role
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

# Create a custom policy for ECR access that's more specific
resource "aws_iam_policy" "ecs_ecr_access_policy" {
  name        = "clixx-ecs-ecr-access"
  description = "Allow ECS tasks to pull from private ECR repositories"

  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect = "Allow",
        Action = [
          "ecr:GetDownloadUrlForLayer",
          "ecr:BatchGetImage",
          "ecr:BatchCheckLayerAvailability",
          "ecr:GetAuthorizationToken"
        ],
        Resource = "*"
      }
    ]
  })
}

# Attach our custom ECR policy to the task role
resource "aws_iam_role_policy_attachment" "ecs_task_ecr_policy" {
  role       = aws_iam_role.ecs_task_role.name
  policy_arn = aws_iam_policy.ecs_ecr_access_policy.arn
}

# CloudWatch Log Group for ECS with improved settings
resource "aws_cloudwatch_log_group" "ecs_logs" {
  name              = "/ecs/clixx-app"
  retention_in_days = 30
  
  tags = {
    Name = "clixx-app-logs"
    Application = "CliXX Retail"
  }
}

# CloudWatch Log Group for ECS agent logs
resource "aws_cloudwatch_log_group" "ecs_agent_logs" {
  name              = "/ecs/ecs-agent-logs"
  retention_in_days = 14
  
  tags = {
    Name = "clixx-ecs-agent-logs"
    Application = "CliXX Retail"
  }
}

# ECS Task Definition with enhanced logging configuration
resource "aws_ecs_task_definition" "clixx_task_definition" {
  family                   = "application-task-definition"
  network_mode             = "bridge"
  requires_compatibilities = ["EC2"]
  cpu                      = "1024"
  memory                   = "3072"
  execution_role_arn       = aws_iam_role.ecs_task_execution_role.arn
  task_role_arn            = aws_iam_role.ecs_task_role.arn
  
  container_definitions = jsonencode([
    {
      name      = "clixx-container"
      image     = "${data.aws_ecr_repository.clixx_repo.repository_url}:clixx-img-1.0"
      essential = true
      
      environment = [
        {
          name  = "DB_NAME"
          value = aws_db_instance.clixx_db.db_name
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
        },
        {
          name  = "WP_HOME"
          value = "https://${var.new_record}.${var.domain_name}"
        },
        {
          name  = "WP_SITEURL"
          value = "https://${var.new_record}.${var.domain_name}"
        }
      ],
      
      healthCheck = {
        command     = ["CMD-SHELL", "curl -f http://localhost/ || exit 1"]
        interval    = 30
        timeout     = 5
        retries     = 3
        startPeriod = 60
      },
      
      portMappings = [
        {
          containerPort = 80
          hostPort      = 80  # Changed to fixed host port for stability
          protocol      = "tcp"
        }
      ],
      
      mountPoints = [],
      volumesFrom = [],
      
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.ecs_logs.name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "clixx"
          "awslogs-create-group"  = "true"
          "mode"                  = "non-blocking"
          "max-buffer-size"       = "25m"
        }
      }
    }
  ])
  
  tags = {
    Name = "clixx-app-task"
  }
  
  depends_on = [
    aws_iam_role.ecs_task_execution_role,
    aws_iam_role.ecs_task_role,
    aws_cloudwatch_log_group.ecs_logs,
    data.aws_ecr_repository.clixx_repo,  # Use data source reference
    null_resource.image_build_complete
  ]
}

# ECS Service definition
resource "aws_ecs_service" "clixx_app_service" {
  name                = "clixx-app-service"
  cluster             = aws_ecs_cluster.clixx_cluster.id
  task_definition     = aws_ecs_task_definition.clixx_task_definition.arn
  desired_count       = 1
  scheduling_strategy = "REPLICA"

  capacity_provider_strategy {
    capacity_provider = aws_ecs_capacity_provider.clixx_capacity_provider.name
    weight            = 100
    base              = 1
  }
  
  load_balancer {
    target_group_arn = aws_lb_target_group.clixx_tg.arn
    container_name   = "clixx-container"
    container_port   = 80
  }
  
  # Ensure deployments wait for load balancer target registration
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  # Optimization for deployment - more conservative settings
  deployment_maximum_percent         = 200
  deployment_minimum_healthy_percent = 0  # Allow all tasks to be replaced if needed
  
  # Add health check grace period
  health_check_grace_period_seconds = 120
  
  # Ignore capacity provider changes that might happen outside Terraform
  lifecycle {
    ignore_changes = [capacity_provider_strategy]
  }
  
  tags = {
    Name = "clixx-app-service"
  }
  
  # Expand the explicit dependencies to include all required resources
  depends_on = [
    aws_ecs_task_definition.clixx_task_definition,
    aws_lb_target_group.clixx_tg,
    aws_ecs_cluster.clixx_cluster,
    aws_iam_role_policy_attachment.ecs_task_execution_role_policy,
    aws_iam_role_policy_attachment.ecs_task_ecr_policy,
    aws_ecs_capacity_provider.clixx_capacity_provider,
    aws_ecs_cluster_capacity_providers.clixx_cluster_capacity_providers,
    null_resource.image_build_complete
  ]
}

# Create SSM Parameter for ECS Service name
resource "aws_ssm_parameter" "ecs_service_name" {
  name  = "/clixx/ecs_service_name"
  type  = "String"
  value = aws_ecs_service.clixx_app_service.name
  
  tags = {
    Name = "clixx-ecs-service-name"
  }
  
  depends_on = [aws_ecs_service.clixx_app_service]
}

# Enhance the ECS policy to allow all necessary actions
resource "aws_iam_policy" "ecs_enhanced_policy" {
  name        = "clixx-ecs-enhanced-policy"
  description = "Enhanced permissions for ECS instances"

  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect = "Allow",
        Action = [
          "ecs:RegisterContainerInstance",
          "ecs:DeregisterContainerInstance",
          "ecs:DiscoverPollEndpoint",
          "ecs:UpdateContainerInstancesState",
          "ecs:Submit*",
          "ecs:StartTelemetrySession",
          "ecs:CreateCluster",
          "ecs:DescribeClusters"
        ],
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ecs_enhanced_policy_attachment" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = aws_iam_policy.ecs_enhanced_policy.arn
}

# Add a parameter to track instance identity for debugging
resource "aws_ssm_parameter" "ecs_debug_identity" {
  name  = "/clixx/ecs_debug_identity"
  type  = "String"
  value = "This parameter will be updated by the ECS instances on boot"
  
  tags = {
    Name = "clixx-ecs-debug-identity"
  }
}