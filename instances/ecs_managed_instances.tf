# ========================================
# ECS - CAPACITY PROVIER SETUP
# ========================================

# ========================================
# IAM Role for EC2 instances
# ========================================
resource "aws_iam_role" "ecs_instance_role" {
  name = "clixx-ecs-instance-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })

  tags = { Name = "clixx-ecs-instance-role" }
}

# Attach EC2 Container Service Role and SSM Managed Instance Core policies
resource "aws_iam_role_policy_attachment" "ecs_instance_policy" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role"
}

resource "aws_iam_role_policy_attachment" "ecs_instance_ssm_policy" {
  role       = aws_iam_role.ecs_instance_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ecs_instance_profile" {
  name = "clixx-ecs-instance-profile"
  role = aws_iam_role.ecs_instance_role.name
}

# Source latest ECS-optimized AMI
data "aws_ami" "ecs_optimized" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["amzn2-ami-ecs-hvm-*-x86_64-ebs"]
  }
}

# ========================================
# Launch Template w/ custom AMI from Jenkins (w/ fallback to AWS ECS AMI)
# ========================================
resource "aws_launch_template" "ecs_instances" {
  name_prefix   = "clixx-ecs-"
  # Use Jenkins-built AMI if provided, otherwise fallback to AWS ECS-optimized AMI
  image_id      = var.ecs_ami_id != "" ? var.ecs_ami_id : data.aws_ami.ecs_optimized.id
  instance_type = "t3.large"

  key_name      = var.private_key_name

  iam_instance_profile {
    name = aws_iam_instance_profile.ecs_instance_profile.name
  }

  vpc_security_group_ids = [aws_security_group.ec2_sg.id]

  # Clixx-ecs cluster configuration via user data
  user_data = base64encode(<<-EOF
    #!/bin/bash
    exec > >(tee /var/log/user-data.log|logger -t user-data -s 2>/dev/console) 2>&1
    
    echo "=========================================="
    echo "USER DATA SCRIPT STARTED: $(date)"
    echo "=========================================="
    
    # Configure ECS cluster
    echo "Configuring ECS cluster..."
    echo ECS_CLUSTER=${aws_ecs_cluster.clixx_cluster.name} >> /etc/ecs/ecs.config
    echo ECS_ENABLE_CONTAINER_METADATA=true >> /etc/ecs/ecs.config
    echo "ECS config written:"
    cat /etc/ecs/ecs.config
    
    echo "=========================================="
    echo "USER DATA SCRIPT COMPLETED: $(date)"
    echo "=========================================="
  EOF
  )

  monitoring { enabled = true }

  tag_specifications {
    resource_type = "instance"
    tags = { 
      Name = "clixx-ecs-instance"
      AMI  = var.ecs_ami_id != "" ? "custom-packer" : "aws-ecs-optimized"
    }
  }
}

# ========================================
# Auto Scaling Group configuration
# ========================================
resource "aws_autoscaling_group" "ecs_asg" {
  name                = "clixx-ecs-asg"
  vpc_zone_identifier = aws_subnet.private_app[*].id
  min_size            = 1
  max_size            = 3
  desired_capacity    = 2

  health_check_type         = "EC2"
  health_check_grace_period = 300
  protect_from_scale_in     = true

  launch_template {
    id      = aws_launch_template.ecs_instances.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "clixx-ecs-instance"
    propagate_at_launch = true
  }

  tag {
    key                 = "AmazonECSManaged"
    value               = true
    propagate_at_launch = true
  }

  lifecycle {
    ignore_changes = [desired_capacity]
  }

  depends_on = [
    aws_nat_gateway.nat_gw,
    aws_route_table_association.private_app_rta,
    aws_db_instance.clixx_db
  ]
}

# ========================================
# Capacity Provider
# ========================================
resource "aws_ecs_capacity_provider" "asg_provider" {
  name = "clixx-asg-provider"

  auto_scaling_group_provider {
    auto_scaling_group_arn         = aws_autoscaling_group.ecs_asg.arn
    managed_termination_protection = "ENABLED"

    managed_scaling {
      status                    = "ENABLED"
      target_capacity           = 100
      minimum_scaling_step_size = 1
      maximum_scaling_step_size = 10
    }
  }
}
