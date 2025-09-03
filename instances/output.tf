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

# Security Group Outputs
output "bastion_sg_id" {
  description = "The ID of the bastion security group"
  value       = aws_security_group.bastion_sg.id
}

output "ec2_sg_id" {
  description = "The ID of the EC2 security group"
  value       = aws_security_group.ec2_sg.id
}

output "rds_sg_id" {
  description = "The ID of the RDS security group"
  value       = aws_security_group.rds_sg.id
}

# Database Outputs
output "rds_endpoint" {
  description = "The connection endpoint for the RDS instance"
  value       = aws_db_instance.clixx_db.endpoint
  sensitive   = true
}

output "rds_address" {
  description = "The hostname of the RDS instance"
  value       = aws_db_instance.clixx_db.address
}

# Load Balancer Outputs
output "nlb_dns_name" {
  description = "DNS name of the Network Load Balancer"
  value       = aws_lb.clixx_nlb.dns_name
}

output "app_url" {
  description = "URL to access the application"
  value       = var.create_dns_record ? "http://${var.new_record}.${trimsuffix(data.aws_route53_zone.clixx_zone.name, ".")}" : aws_lb.clixx_nlb.dns_name
}

# ECS Outputs
output "ecs_cluster_name" {
  description = "Name of the ECS cluster"
  value       = aws_ecs_cluster.clixx_cluster.name
}

output "ecs_task_definition_arn" {
  description = "ARN of the ECS task definition"
  value       = aws_ecs_task_definition.clixx_task_definition.arn
}

output "ecs_service_name" {
  description = "Name of the ECS service"
  value       = aws_ecs_service.clixx_app_service.name
}

# EFS Outputs
output "efs_id" {
  description = "ID of the EFS file system"
  value       = aws_efs_file_system.clixx_efs.id
}

output "efs_access_point_id" {
  description = "ID of the EFS access point"
  value       = aws_efs_access_point.clixx_access_point.id
}

# SSM Parameter Outputs
output "ssm_params" {
  description = "List of SSM parameter names created"
  value = [
    aws_ssm_parameter.rds_endpoint.name,
    aws_ssm_parameter.efs_id.name,
    aws_ssm_parameter.lb_dns.name
  ]
}

# ECR Repository Output
output "ecr_repository_url" {
  description = "URL of the ECR repository"
  value       = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.aws_region}.amazonaws.com/${var.ecr_repository_name}"
}

# Bastion Outputs
output "bastion_public_ip" {
  description = "Public IP of the bastion host"
  value       = try(aws_instance.bastion[0].public_ip, "")
}

# Debugging & Management Outputs
output "connect_to_ecs_instance_command" {
  description = "Command to find an ECS instance ID and connect using SSM Session Manager."
  value       = "aws ecs list-container-instances --cluster clixx-cluster-rc --query 'containerInstanceArns[0]' --output text | xargs -I {} aws ecs describe-container-instances --cluster clixx-cluster-rc --container-instances {} --query 'containerInstances[0].ec2InstanceId' --output text | xargs -I {} aws ssm start-session --target {}"
}

output "database_connectivity_verification" {
  description = "How to verify database connectivity from EC2 instances"
  value       = <<-EOT
    1. Connect to an instance using Session Manager with the command above.
    2. Get the RDS endpoint: DB_HOST=$(aws ssm get-parameter --name "/clixx/RDS_ENDPOINT" --query "Parameter.Value" --output text)
    3. Test connectivity: nc -zv $DB_HOST 3306
  EOT
  sensitive   = true
}