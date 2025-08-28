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
          "ssm:PutParameter" # Add PutParameter permission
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
        Resource = data.aws_ecr_repository.clixx_repo.arn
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

# Data source for ECS-optimized AMI (Amazon Linux 2)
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
  name_prefix = "clixx-ecs-launch-template"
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
      iops                  = 3000
      throughput            = 125
      delete_on_termination = true
      encrypted             = false
    }
  }

  user_data = base64encode(templatefile("${path.module}/user_data.sh.tpl", {
    ECS_CLUSTER_NAME         = aws_ecs_cluster.clixx_cluster.name
    AWS_REGION               = var.aws_region
    SSM_PARAM_FILE_SYSTEM_ID = "/clixx/efs_id"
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
    data.aws_ecr_repository.clixx_repo,
    aws_ssm_parameter.ecs_cluster_name
  ]
}

# Auto Scaling Group for ECS
resource "aws_autoscaling_group" "ecs_asg" {
  name = "clixx-ecs-asg"
  # This ASG now spans all private app subnets for high availability.
  vpc_zone_identifier       = aws_subnet.private_app[*].id
  target_group_arns         = [aws_lb_target_group.clixx_tg.arn]
  health_check_type         = "ELB"
  health_check_grace_period = 300

  min_size         = 2 # Recommended to have at least one instance per AZ
  max_size         = 4
  desired_capacity = 2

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
    value               = true
    propagate_at_launch = true
  }

  tag {
    key                 = "Name"
    value               = "clixx-ecs-instance"
    propagate_at_launch = true
  }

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
    managed_termination_protection = "ENABLED"

    managed_scaling {
      maximum_scaling_step_size = 1000
      minimum_scaling_step_size = 1
      status                    = "ENABLED"
      target_capacity           = 100
    }
  }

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

# Create a custom policy for ECR access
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

  # Add volume definition to connect the host's EFS mount to containers
  volume {
    name      = "wordpress-data"
    host_path = "/var/www/html"
  }

  container_definitions = jsonencode([
    {
      name      = "clixx-container"
      image     = "${data.aws_ecr_repository.clixx_repo.repository_url}:clixx-img-1.0"
      essential = true

      # Add mount points to make the EFS volume accessible inside the container
      mountPoints = [
        {
          sourceVolume  = "wordpress-data",
          containerPath = "/var/www/html",
          readOnly      = false
        }
      ],

      # Update environment variables with WordPress-specific variables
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

  depends_on = [
    aws_iam_role.ecs_task_execution_role,
    aws_iam_role.ecs_task_role,
    aws_cloudwatch_log_group.ecs_logs,
    data.aws_ecr_repository.clixx_repo,
    aws_ssm_parameter.ecs_cluster_name
  ]
}

# ECS Service definition
resource "aws_ecs_service" "clixx_app_service" {
  name                = "clixx-app-service"
  cluster             = aws_ecs_cluster.clixx_cluster.id
  task_definition     = aws_ecs_task_definition.clixx_task_definition.arn
  desired_count       = 2
  scheduling_strategy = "REPLICA"

  capacity_provider_strategy {
    capacity_provider = aws_ecs_capacity_provider.clixx_capacity_provider.name
    weight            = 100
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

  network_configuration {
    assign_public_ip = false
    security_groups  = [aws_security_group.ec2_sg.id]
    subnets          = aws_subnet.private_app[*].id
  }

  depends_on = [
    aws_ecs_task_definition.clixx_task_definition,
    aws_lb_target_group.clixx_tg,
    aws_ecs_cluster.clixx_cluster,
    aws_iam_role_policy_attachment.ecs_task_execution_role_policy,
    aws_iam_role_policy_attachment.ecs_task_ecr_policy,
    aws_ecs_capacity_provider.clixx_capacity_provider,
    aws_ecs_cluster_capacity_providers.clixx_cluster_capacity_providers
  ]

  # MODIFICATION: Add desired_count to ignore_changes. This allows our Jenkins
  # pre-destroy script to set the count to 0 without Terraform interfering.
  lifecycle {
    ignore_changes = [
      capacity_provider_strategy,
      desired_count
    ]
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

  depends_on = [aws_ecs_service.clixx_app_service]
}