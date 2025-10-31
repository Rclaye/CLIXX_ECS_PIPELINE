# General variables
variable "aws_region" {
  description = "AWS region to deploy resources"
  type        = string
}

variable "environment" {
  description = "Environment name (e.g., dev, staging, prod)"
  type        = string
}

variable "common_tags" {
  description = "Common tags to apply to all resources"
  type        = map(string)
  default     = {
    Project     = "Clixx Retail"
    ManagedBy   = "Terraform"
  }
}

# Network variables
variable "vpc_cidr" {
  description = "CIDR block for VPC"
  type        = string
}

variable "availability_zones" {
  description = "List of availability zones"
  type        = list(string)
}

variable "public_subnet_cidrs" {
  description = "CIDR blocks for public subnets (450 hosts each)"
  type        = list(string)
  default     = [
    "10.0.0.0/23", "10.0.2.0/23"
  ]
}

variable "private_app_subnet_cidrs" {
  description = "CIDR blocks for private application subnets (250 hosts each)"
  type        = list(string)
  default     = [
    "10.0.6.0/24", "10.0.7.0/24"
  ]
}

variable "private_db_subnet_cidrs" {
  description = "CIDR blocks for private database subnets (680 hosts each)"
  type        = list(string)
  default     = [
    "10.0.12.0/22", "10.0.16.0/22"
  ]
}

variable "private_oracle_subnet_cidrs" {
  description = "CIDR blocks for private Oracle database subnets (254 hosts each)"
  type        = list(string)
  default     = [
    "10.0.24.0/24", "10.0.25.0/24"
  ]
}

variable "private_java_app_subnet_cidrs" {
  description = "CIDR blocks for private Java application subnets (50 hosts each)"
  type        = list(string)
  default     = [
    "10.0.27.0/26", "10.0.27.64/26"
  ]
}

variable "private_java_db_subnet_cidrs" {
  description = "CIDR blocks for private Java database subnets (50 hosts each)"
  type        = list(string)
  default     = [
    "10.0.28.0/26", "10.0.28.64/26"
  ]
}

# Bastion Configuration Variables
variable "bastion_instance_type" {
  description = "EC2 instance type for the bastion host"
  type        = string
  default     = "t2.micro"
}

variable "bastion_ami_id" {
  description = "AMI ID for the bastion host"
  type        = string
  default     = "ami-00ca32bbc84273381"
}

variable "bastion_key_name" {
  description = "Key pair name for the bastion host"
  type        = string
  default     = "stack_devops_dev_kp"
}

variable "private_instance_ssh_key_destination_filename_on_bastion" {
  description = "Filename for the private instance SSH key on the bastion host"
  type        = string
  default     = "myec2kp_priv.pem"
}

variable "bastion_ssh_key_path" {
  description = "Local path to the SSH private key for the bastion host"
  type        = string
  default     = "/Users/richardclaye/Downloads/CREDS/stack_devops_dev_kp.pem"
}

variable "private_instance_ssh_key_path" {
  description = "Local path to the SSH private key for private instances"
  type        = string
  default     = "/Users/richardclaye/Downloads/CREDS/myec2kp_priv.pem"
}

variable "bastion_allowed_cidrs" {
  description = "CIDR blocks allowed to connect to bastion via SSH"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

# Security variables
variable "admin_ips" {
  description = "List of IP addresses allowed to access admin resources"
  type        = list(string)
}

# Database variables
variable "db_name" {
  description = "Name of the database"
  type        = string
  default     = "wordpressdb"
}

variable "db_user" {
  description = "Username for database access"
  type        = string
  sensitive   = true
}

variable "db_password" {
  description = "Password for database access"
  type        = string
  sensitive   = true
}

variable "db_instance_class" {
  description = "Instance class for the RDS instance"
  type        = string
}

variable "db_snapshot_identifier" {
  description = "Snapshot identifier for RDS instance restoration"
  type        = string
  default     = ""
}

# EC2 variables
variable "ec2_instance_type" {
  description = "Instance type for EC2 instances"
  type        = string
}

variable "private_key_name" {
  description = "Name of SSH key pair for private EC2 instances"
  type        = string
  default     = "myec2kp_priv"
}

variable "ec2_key_name" {
  description = "Name of SSH key pair for public EC2 instances"
  type        = string
  default     = "stack_devops_dev_kp"
}

variable "ec2_ami" {
  description = "AMI ID for EC2 instances (fallback if specific AMI not provided)"
  type        = string
  default     = ""
}

# ECS variables
variable "ecs_ami_id" {
  description = "AMI ID for ECS instances (from Packer)"
  type        = string
  default     = ""  # Will fallback to AWS ECS-optimized AMI
}

variable "ecr_image_tag" {
  description = "Docker image tag to deploy from ECR"
  type        = string
  default     = "latest"
}

# Auto Scaling variables
variable "min_size" {
  description = "Minimum size for Auto Scaling Group"
  type        = number
  default     = 1
}

variable "max_size" {
  description = "Maximum size for Auto Scaling Group"
  type        = number
  default     = 2
}

variable "desired_capacity" {
  description = "Desired capacity for Auto Scaling Group"
  type        = number
  default     = 1
}

# Domain and DNS variables
variable "domain_name" {
  description = "Domain name for the application"
  type        = string
}

variable "certificate_arn" {
  description = "ARN of SSL certificate in ACM for HTTPS support"
  type        = string
}

variable "certificate_domain" {
  description = "Domain name on the ACM certificate"
  type        = string
  default     = "*.stack-claye.com"
}

variable "hosted_zone_name" {
  description = "Name of the Route 53 hosted zone"
  type        = string
  default     = "stack-claye.com" 
}

variable "create_existing_record" {
  description = "Whether to create a record for the root domain"
  type        = bool
  default     = false
}

variable "new_record" {
  description = "New subdomain record to be created in Route 53"
  type        = string
  default     = "ecs"
}

variable "hosted_zone_record_name" {
  description = "Name of the record to create in the hosted zone"
  type        = string
  default     = "ecs.stack-claye.com"
}

variable "create_dns_record" {
  description = "Whether to create a DNS record"
  type        = bool
  default     = true
}

# WordPress Admin variables
variable "wp_admin_user" {
  description = "WordPress admin username"
  type        = string
  sensitive   = true
}

variable "wp_admin_password" {
  description = "WordPress admin password"
  type        = string
  sensitive   = true
}

variable "wp_admin_email" {
  description = "WordPress admin email"
  type        = string
  sensitive   = true
}

# Cross-account access variables
variable "target_account_id" {
  description = "The AWS Account ID to assume the role into"
  type        = string
}

variable "target_role_name" {
  description = "Name of the IAM role to assume in the target account"
  type        = string
  default     = "Engineer"
}

# EFS variables
variable "efs_throughput_mode" {
  description = "Throughput mode for the EFS file system"
  type        = string
  default     = "bursting"
}

variable "efs_performance_mode" {
  description = "Performance mode for the EFS file system"
  type        = string
  default     = "generalPurpose"
}

# NAT Gateway
variable "enable_nat_gateway" {
  description = "Whether to create a NAT gateway"
  type        = bool
  default     = true
}

# Custom Tags
variable "custom_tags" {
  description = "Additional custom tags"
  type        = map(string)
  default     = {}
}