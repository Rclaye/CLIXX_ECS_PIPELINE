# Consolidated Outputs for Clixx Retail Infrastructure

# VPC Outputs
output "vpc_id" {
  description = "The ID of the VPC"
  value       = aws_vpc.main.id
}

output "public_subnet_ids" {
  description = "List of public subnet IDs"
  value       = aws_subnet.public[*].id
}

output "private_app_subnet_ids" {
  description = "List of private application subnet IDs"
  value       = aws_subnet.private_app[*].id
}

output "private_db_subnet_ids" {
  description = "List of private database subnet IDs"
  value       = aws_subnet.private_db[*].id
}

output "private_oracle_subnet_ids" {
  description = "List of private Oracle subnet IDs"
  value       = aws_subnet.private_oracle[*].id
}

output "private_java_app_subnet_ids" {
  description = "List of private Java application subnet IDs"
  value       = aws_subnet.private_java_app[*].id
}

output "private_java_db_subnet_ids" {
  description = "List of private Java database subnet IDs"
  value       = aws_subnet.private_java_db[*].id
}

# Security Group Outputs
output "alb_security_group_id" {
  description = "The ID of the ALB security group"
  value       = aws_security_group.ec2_sg.id  # Reference existing security group instead
}

output "ec2_security_group_id" {
  description = "The ID of the EC2 security group"
  value       = aws_security_group.ec2_sg.id
}

output "efs_security_group_id" {
  description = "The ID of the EFS security group"
  value       = aws_security_group.efs_sg.id
}

output "rds_security_group_id" {
  description = "The ID of the RDS security group"
  value       = aws_security_group.rds_sg.id
}

# DB Instance Outputs
output "rds_endpoint" {
  description = "The endpoint of the RDS instance"
  value       = aws_db_instance.clixx_db.endpoint
}

output "rds_address" {
  description = "The hostname of the RDS instance"
  value       = aws_db_instance.clixx_db.address
}

output "rds_db_name" {
  description = "The database name of the RDS instance"
  value       = aws_db_instance.clixx_db.db_name
}

output "db_connection_string" {
  description = "Complete RDS connection string"
  value       = "${aws_db_instance.clixx_db.address}:${aws_db_instance.clixx_db.port}/${aws_db_instance.clixx_db.db_name}"
  sensitive   = true
}

# Update RDS outputs to match your main.tf configuration
output "rds_engine_version" {
  description = "The version of the RDS engine"
  value       = aws_db_instance.clixx_db.engine_version
}

output "rds_status" {
  description = "The current status of the RDS instance"
  value       = aws_db_instance.clixx_db.status
}

output "rds_multi_az" {
  description = "Whether RDS is configured for Multi-AZ deployment"
  value       = aws_db_instance.clixx_db.multi_az
}

output "rds_storage_type" {
  description = "The storage type of the RDS instance"
  value       = aws_db_instance.clixx_db.storage_type
}

output "rds_allocated_storage" {
  description = "The allocated storage size of the RDS instance in GiB"
  value       = aws_db_instance.clixx_db.allocated_storage
}

output "rds_subnet_group" {
  description = "The subnet group used by the RDS instance"
  value       = aws_db_instance.clixx_db.db_subnet_group_name
}

output "rds_parameter_group" {
  description = "The parameter group used by the RDS instance"
  value       = aws_db_instance.clixx_db.parameter_group_name
}

output "db_snapshot_copy_id" {
  description = "The ID of the DB snapshot copy used for restoration"
  value       = aws_db_snapshot_copy.clixx_snapshot_copy.id
}

# EFS Outputs
output "efs_id" {
  description = "The ID of the EFS file system"
  value       = aws_efs_file_system.clixx_efs.id
}

output "efs_dns_name" {
  description = "The DNS name of the EFS file system"
  value       = aws_efs_file_system.clixx_efs.dns_name
}

output "efs_mount_target_ids" {
  description = "List of IDs of the EFS mount targets"
  value       = [for mt in aws_efs_mount_target.clixx_mount_target : mt.id]
}

output "efs_access_point_id" {
  description = "ID of the EFS access point"
  value       = aws_efs_access_point.clixx_access_point.id
}

# IAM Outputs
output "instance_profile_name" {
  description = "Name of the IAM instance profile for EC2 instances"
  value       = aws_iam_instance_profile.ecs_instance_profile.name
}

# Load Balancer Outputs - change from ALB to NLB references
output "nlb_id" {
  description = "The ID of the Load Balancer"
  value       = aws_lb.clixx_nlb.id  # Changed from clixx_alb to clixx_nlb
}

output "nlb_arn" {
  description = "The ARN of the Load Balancer"
  value       = aws_lb.clixx_nlb.arn  # Changed from clixx_alb to clixx_nlb
}

output "nlb_dns_name" {
  description = "The DNS name of the Load Balancer"
  value       = aws_lb.clixx_nlb.dns_name  # Changed from clixx_alb to clixx_nlb
}

output "target_group_arn" {
  description = "The ARN of the Target Group"
  value       = aws_lb_target_group.clixx_tg.arn
}

# DNS Outputs - Simplified to only what's needed
output "route53_zone_id" {
  description = "The ID of the hosted zone"
  value       = data.aws_route53_zone.clixx_zone.zone_id
}

output "route53_record_name" {
  description = "The name of the Route 53 subdomain record"
  value       = var.create_dns_record ? aws_route53_record.clixx_record[0].name : "DNS record not created (create_dns_record is false)"
}

output "route53_record_fqdn" {
  description = "The FQDN of the Route 53 subdomain record"
  value       = var.create_dns_record ? aws_route53_record.clixx_record[0].fqdn : "DNS record not created (create_dns_record is false)"
}

output "site_url" {
  description = "The public URL for the website"
  value       = var.create_dns_record ? "https://${var.new_record}.${var.domain_name}" : "http://${aws_lb.clixx_nlb.dns_name}"
}

# Add this output for availability zones
output "availability_zones_used" {
  description = "List of Availability Zones used for the subnets"
  value       = var.availability_zones
}

# Connect to ECS instances using SSM Session Manager
output "connect_to_ecs_instance_command" {
  description = "Command to find an ECS instance ID and connect using SSM Session Manager."
  value       = "aws ecs list-container-instances --cluster clixx-cluster-rc --query 'containerInstanceArns[0]' --output text | xargs -I {} aws ecs describe-container-instances --cluster clixx-cluster-rc --container-instances {} --query 'containerInstances[0].ec2InstanceId' --output text | xargs -I {} aws ssm start-session --target {}"
}

# Added Session Manager Console Instructions
output "session_manager_console_instructions" {
  description = "How to connect to EC2 instances using AWS Console Session Manager"
  value       = <<-EOT
    To connect to your EC2 instances via Session Manager in the AWS Console:
    1. Go to AWS Systems Manager in the AWS Console
    2. Click on 'Session Manager' in the left navigation pane
    3. Click 'Start session'
    4. Select an instance with name starting with 'clixx-ecs-instance'
    5. Click 'Start session'
    
    To verify ECS service status once connected:
    - Run 'sudo systemctl status ecs' to check ECS agent status
    - Run 'docker ps' to list running containers
    - Run 'cat /var/log/ecs/ecs-agent.log' to check ECS agent logs
    - Run 'cat /var/log/amazon/ssm/amazon-ssm-agent.log' to check SSM agent logs
    
    To check WordPress and database configuration:
    - Run 'cat /var/www/html/wp-config.php' to view WordPress configuration
    - Run 'mysql -h $(aws ssm get-parameter --name "/clixx/RDS_ENDPOINT" --query Parameter.Value --output text) -u <db_user> -p' to connect to MySQL
  EOT
}

# Added ECR Image Push Troubleshooting
output "ecr_image_troubleshooting" {
  description = "Commands to check ECR image status and troubleshoot issues"
  value       = <<-EOT
    To check and troubleshoot ECR image issues:
    1. Check if the image exists:
       aws ecr describe-images --repository-name clixx-repository2
       
    2. Manually push an image if needed (after connecting via Session Manager):
       aws ecr get-login-password | docker login --username AWS --password-stdin $(aws ecr describe-repositories --query 'repositories[?repositoryName==`clixx-repository2`].repositoryUri' --output text)
       docker build -t clixx-app /var/www/html
       docker tag clixx-app $(aws ecr describe-repositories --query 'repositories[?repositoryName==`clixx-repository2`].repositoryUri' --output text):clixx-img-1.0
       docker push $(aws ecr describe-repositories --query 'repositories[?repositoryName==`clixx-repository2`].repositoryUri' --output text):clixx-img-1.0
       
    3. Restart the ECS service:
       aws ecs update-service --cluster clixx-cluster-rc --service clixx-app-service --force-new-deployment
  EOT
}

# Added instructions for database connectivity verification
output "database_connectivity_verification" {
  description = "How to verify database connectivity from EC2 instances"
  value       = <<-EOT
    To verify database connectivity from EC2 instances:
    1. Connect to an instance using Session Manager
    2. Get the RDS endpoint:
       DB_HOST=$(aws ssm get-parameter --name "/clixx/RDS_ENDPOINT" --query "Parameter.Value" --output text)
    3. Test connectivity:
       nc -zv $DB_HOST 3306
    4. Test MySQL login (replace your-password):
       mysql -h $DB_HOST -u ${var.db_user} -p'your-password' -e "SHOW DATABASES;"
       
    If connection fails, check:
    - RDS security group (${aws_security_group.rds_sg.id}) allows traffic from EC2 security group (${aws_security_group.ec2_sg.id})
    - EC2 instance is in the correct VPC and subnet
    - Database credentials are correct
  EOT
  sensitive = true
}

# Add networking specific outputs
output "nat_gateway_ips" {
  description = "Elastic IP addresses of NAT gateways"
  value       = aws_eip.nat[*].public_ip
}

output "public_route_table_id" {
  description = "ID of the public route table"
  value       = aws_route_table.public_rt.id
}

output "private_route_table_ids" {
  description = "IDs of the private route tables"
  value       = aws_route_table.private_rt[*].id
}

output "vpc_cidr_block" {
  description = "CIDR block of the VPC"
  value       = aws_vpc.main.cidr_block
}

# Add high availability specific outputs
output "high_availability_status" {
  description = "High availability configuration status"
  value = {
    multi_az_rds      = aws_db_instance.clixx_db.multi_az
    primary_asg       = aws_autoscaling_group.ecs_asg.name  # Reference ECS ASG
    primary_asg_subnet = aws_subnet.private_app[0].id
    azs_used          = var.availability_zones
  }
}

output "subnet_allocation" {
  description = "Subnet allocation and host capacity by type"
  value = {
    public_subnets = {
      cidrs = var.public_subnet_cidrs
      hosts_per_subnet = "512 IPs per subnet (450+ required)"
    }
    private_app_subnets = {
      cidrs = var.private_app_subnet_cidrs
      hosts_per_subnet = "256 IPs per subnet (250+ required)"
    }
    private_db_subnets = {
      cidrs = var.private_db_subnet_cidrs
      hosts_per_subnet = "1024 IPs per subnet (680+ required)"
    }
    private_oracle_subnets = {
      cidrs = var.private_oracle_subnet_cidrs
      hosts_per_subnet = "256 IPs per subnet (254 required)"
    }
    private_java_app_subnets = {
      cidrs = var.private_java_app_subnet_cidrs
      hosts_per_subnet = "64 IPs per subnet (50 required)"
    }
    private_java_db_subnets = {
      cidrs = var.private_java_db_subnet_cidrs
      hosts_per_subnet = "64 IPs per subnet (50 required)"
    }
  }
}

# Add an explicit output to check multi-AZ deployment of application
output "application_deployment_azs" {
  description = "AZs where application can be deployed"
  value = {
    availability_zones = var.availability_zones
    app_subnet_azs = [for subnet in aws_subnet.private_app : subnet.availability_zone]
    alb_subnet_azs = [for subnet in aws_subnet.public : subnet.availability_zone]
  }
}

# Primary ASG outputs 
output "primary_asg_name" {
  description = "Name of the primary auto scaling group"
  value       = aws_autoscaling_group.ecs_asg.name  # Reference ECS ASG
}

output "primary_asg_arn" {
  description = "ARN of the primary auto scaling group"
  value       = aws_autoscaling_group.ecs_asg.arn  # Reference ECS ASG
}

output "primary_asg_az" {
  description = "Availability zone for the primary ASG"
  value       = var.availability_zones[0]
}

# Additional certificate outputs
output "certificate_domain_name" {
  description = "Domain name of the certificate"
  value       = data.aws_acm_certificate.clixx_cert.domain
}

# Website URL
output "website_url" {
  description = "URL to access the website"
  value       = var.create_dns_record ? "https://${var.hosted_zone_record_name}" : "https://${aws_lb.clixx_nlb.dns_name}"
}

# Health check URL
output "nlb_health_check_path" {
  description = "Path used for NLB health checks"
  value       = aws_lb_target_group.clixx_tg.health_check[0].path
}

# Ensure ECR resources are included in outputs
output "ecr_repository_url" {
  description = "URL of the ECR repository"
  value       = data.aws_ecr_repository.clixx_repo.repository_url
}

output "ecs_cluster_arn" {
  description = "ARN of the ECS cluster"
  value       = aws_ecs_cluster.clixx_cluster.arn
}

output "ecs_task_definition_arn" {
  description = "ARN of the ECS task definition"
  value       = aws_ecs_task_definition.clixx_task_definition.arn
}
