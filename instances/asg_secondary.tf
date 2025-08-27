# Secondary Auto Scaling Group configured to run in the second availability zone

# Launch Template for secondary ASG instances 
resource "aws_launch_template" "clixx_app_secondary" {
  name          = "clixx-launch-template-secondary"
  description   = "Launch template for Clixx retail application in secondary AZ"
  # Use app_ami_id if provided, then fall back to ec2_ami, then finally use the ECS-optimized AMI
  image_id      = var.app_ami_id != "" ? var.app_ami_id : (var.ec2_ami != "" ? var.ec2_ami : data.aws_ami.ecs_optimized.id)
  instance_type = var.ec2_instance_type
  key_name      = var.private_key_name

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

  block_device_mappings {
    device_name = "/dev/sdb"
    ebs {
      volume_size           = 8
      volume_type           = "gp3"
      iops                  = 3000
      throughput            = 125
      delete_on_termination = true
      encrypted             = false
    }
  }

  block_device_mappings {
    device_name = "/dev/sdc"
    ebs {
      volume_size           = 8
      volume_type           = "gp3"
      iops                  = 3000
      throughput            = 125
      delete_on_termination = true
      encrypted             = false
    }
  }

  block_device_mappings {
    device_name = "/dev/sdd"
    ebs {
      volume_size           = 8
      volume_type           = "gp3"
      iops                  = 3000
      throughput            = 125
      delete_on_termination = true
      encrypted             = false
    }
  }

  block_device_mappings {
    device_name = "/dev/sde"
    ebs {
      volume_size           = 8
      volume_type           = "gp3"
      iops                  = 3000
      throughput            = 125
      delete_on_termination = true
      encrypted             = false
    }
  }

  block_device_mappings {
    device_name = "/dev/sdf"
    ebs {
      volume_size           = 8
      volume_type           = "gp3"
      iops                  = 3000
      throughput            = 125
      delete_on_termination = true
      encrypted             = false
    }
  }

  # User data 
  user_data = base64encode(templatefile("${path.module}/user_data.sh.tpl", {
    ECS_CLUSTER_NAME                   = "clixx-cluster-rc" # Use the hardcoded name to match ecs.tf
    AWS_REGION                         = var.aws_region
    MOUNT_POINT                        = "/var/www/html"
    DB_NAME                            = var.db_name
    DB_USER                            = var.db_user
    DB_PASSWORD                        = var.db_password
    SSM_PARAM_DB_NAME                  = "/clixx/db_name"
    SSM_PARAM_DB_USER                  = "/clixx/db_user"
    SSM_PARAM_DB_PASSWORD              = "/clixx/db_password"
    SSM_PARAM_RDS_ENDPOINT             = "/clixx/RDS_ENDPOINT"
    SSM_PARAM_FILE_SYSTEM_ID           = "/clixx/efs_id"
    SSM_PARAM_LB_DNS_NAME              = "/clixx/lb_dns"
    SSM_PARAM_HOSTED_ZONE_NAME         = "/clixx/hosted_zone_name"
    SSM_PARAM_HOSTED_ZONE_RECORD_NAME  = "/clixx/hosted_zone_record"
    SSM_PARAM_HOSTED_ZONE_ID           = "/clixx/hosted_zone_id"
    SSM_PARAM_WP_ADMIN_USER            = "/clixx/wp_admin_user"
    SSM_PARAM_WP_ADMIN_PASSWORD        = "/clixx/wp_admin_password"
    SSM_PARAM_WP_ADMIN_EMAIL           = "/clixx/wp_admin_email"
    SSM_PARAM_ECR_REPOSITORY_URL       = "/clixx/ecr_repository_url"
  }))

  network_interfaces {
    associate_public_ip_address = false
    security_groups             = [aws_security_group.ec2_sg.id]
    delete_on_termination       = true
  }

  tags = merge(
    var.common_tags,
    {
      Name = "clixx-secondary-launch-template"
      AZ   = var.availability_zones[1]
    },
    local.custom_tags
  )

  depends_on = [
    aws_db_instance.clixx_db,
    aws_iam_instance_profile.ecs_instance_profile,
    aws_lb.clixx_nlb,
    aws_efs_file_system.clixx_efs,
    aws_efs_mount_target.clixx_mount_target,
    aws_security_group.ec2_sg,
    aws_ssm_parameter.db_name,
    aws_ssm_parameter.db_user,
    aws_ssm_parameter.db_password,
    aws_ssm_parameter.rds_endpoint
  ]
}

# Secondary Auto Scaling Group - pinned to the second availability zone
resource "aws_autoscaling_group" "clixx_asg_secondary" {
  name                      = "clixx-asg-secondary"
  min_size                  = var.min_size
  max_size                  = var.max_size
  desired_capacity          = var.desired_capacity
  health_check_grace_period = 300
  health_check_type         = "EC2"
  vpc_zone_identifier       = [aws_subnet.private_app[1].id]
  target_group_arns         = [aws_lb_target_group.clixx_tg.arn]
  default_instance_warmup   = 300
  
  launch_template {
    id      = aws_launch_template.clixx_app_secondary.id
    version = "$Latest"
  }
  
  dynamic "tag" {
    for_each = merge(
      var.common_tags,
      {
        Name = "clixx-asg-secondary-instance"
        AZ   = var.availability_zones[1]
      },
      local.custom_tags
    )
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }

  depends_on = [
    aws_launch_template.clixx_app_secondary,
    aws_lb_target_group.clixx_tg,
    aws_subnet.private_app,
    aws_route_table_association.private_app_rta
  ]
  
  lifecycle {
    ignore_changes = [desired_capacity]
  }
}

# Outputs related to the secondary ASG
output "secondary_asg_name" {
  description = "Name of the secondary Auto Scaling Group"
  value       = aws_autoscaling_group.clixx_asg_secondary.name
}

output "secondary_asg_arn" {
  description = "ARN of the secondary Auto Scaling Group"
  value       = aws_autoscaling_group.clixx_asg_secondary.arn
}

output "secondary_asg_az" {
  description = "Availability zone for the secondary ASG"
  value       = var.availability_zones[1]
}

output "asg_ha_status" {
  description = "High availability status for autoscaling groups"
  value = {
    primary_az         = var.availability_zones[0]
    primary_asg_name   = aws_autoscaling_group.ecs_asg.name
    primary_subnet     = aws_subnet.private_app[0].id
    secondary_az       = var.availability_zones[1]
    secondary_asg_name = aws_autoscaling_group.clixx_asg_secondary.name
    secondary_subnet   = aws_subnet.private_app[1].id
    target_group       = aws_lb_target_group.clixx_tg.name
  }
}