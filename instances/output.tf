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

# Security Group Outputs
# MODIFICATION: Renamed for clarity since you are using an NLB, not an ALB.
output "nlb_instance_security_group_id" {
  description = "The ID of the EC2 security group used by instances in the NLB target group"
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

# EFS Outputs
output "efs_id" {
  description = "The ID of the EFS file system"
  value       = aws_efs_file_system.clixx_efs.id
}

# Load Balancer Outputs
output "nlb_dns_name" {
  description = "The DNS name of the Load Balancer"
  value       = aws_lb.clixx_nlb.dns_name
}

# DNS & Website URL Outputs
output "route53_record_fqdn" {
  description = "The FQDN of the Route 53 subdomain record"
  value       = var.create_dns_record ? aws_route53_record.clixx_record[0].fqdn : "DNS record not created."
}

output "website_url" {
  description = "URL to access the website"
  value       = var.create_dns_record ? "https://${var.hosted_zone_record_name}" : "https://${aws_lb.clixx_nlb.dns_name}"
}

# ECS & ECR Outputs
output "ecr_repository_url" {
  description = "URL of the ECR repository"
  value       = data.aws_ecr_repository.clixx_repo.repository_url
}

output "ecs_cluster_arn" {
  description = "ARN of the ECS cluster"
  value       = aws_ecs_cluster.clixx_cluster.arn
}

# MODIFICATION: Added CloudTrail outputs here for better organization.
# CloudTrail Outputs
output "cloudtrail_arn" {
  description = "ARN of the CloudTrail"
  value       = aws_cloudtrail.clixx_trail.arn
}

output "cloudtrail_log_group" {
  description = "CloudWatch Log Group for CloudTrail"
  value       = aws_cloudwatch_log_group.cloudtrail_log_group.name
}

output "cloudtrail_s3_bucket" {
  description = "S3 bucket for CloudTrail logs"
  value       = aws_s3_bucket.clixx_cloudtrail_logs.bucket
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