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
output "ec2_security_group_id" {
  description = "The ID of the EC2 security group"
  value       = aws_security_group.ec2_sg.id
}

output "rds_security_group_id" {
  description = "The ID of the RDS security group"
  value       = aws_security_group.rds_sg.id
}

# RDS Outputs
output "rds_endpoint" {
  description = "The endpoint of the RDS instance"
  value       = aws_db_instance.clixx_db.endpoint
}

output "rds_address" {
  description = "The hostname of the RDS instance"
  value       = aws_db_instance.clixx_db.address
}

# Load Balancer Outputs
output "nlb_dns_name" {
  description = "The DNS name of the Network Load Balancer"
  value       = aws_lb.clixx_nlb.dns_name
}

output "target_group_arn" {
  description = "The ARN of the Target Group"
  value       = aws_lb_target_group.clixx_tg.arn
}

# DNS Outputs
output "route53_record_fqdn" {
  description = "The FQDN of the Route 53 subdomain record"
  value       = var.create_dns_record ? aws_route53_record.clixx_record[0].fqdn : "DNS record not created"
}

output "website_url" {
  description = "URL to access the website"
  value       = var.create_dns_record ? "https://${var.hosted_zone_record_name}" : "https://${aws_lb.clixx_nlb.dns_name}"
}

# ECS Outputs
output "ecs_cluster_arn" {
  description = "ARN of the ECS cluster"
  value       = aws_ecs_cluster.clixx_cluster.arn
}

output "ecs_task_definition_arn" {
  description = "ARN of the ECS task definition"
  value       = aws_ecs_task_definition.clixx_task_definition.arn
}

output "ecr_repository_url" {
  description = "URL of the ECR repository"
  value       = data.aws_ecr_repository.clixx_repo.repository_url
}

# ASG Output
output "ecs_asg_name" {
  description = "Name of the ECS auto scaling group"
  value       = aws_autoscaling_group.ecs_asg.name
}

# AMI Information
output "ecs_ami_id_used" {
  description = "The AMI ID used for ECS instances"
  value       = var.ecs_ami_id != "" ? var.ecs_ami_id : data.aws_ami.ecs_optimized.id
}

# Certificate Output
output "certificate_arn_used" {
  description = "ARN of the certificate in use"
  value       = data.aws_acm_certificate.clixx_cert.arn
}
