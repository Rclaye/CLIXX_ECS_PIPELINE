#
# VPC 12 subnet infrastructure deployment of the Clixx Application.
locals {
  custom_tags = {
    owner     = "richard.claye@gmail.com"
    Stackteam = "StackCloud13"
    CreatedBy = "Terraform"
  }
  timestamp = formatdate("YYYYMMDDhhmmss", timestamp())
}

# Data source to get the current AWS account ID.
data "aws_caller_identity" "current" {}

# Security group for the Bastion Host
resource "aws_security_group" "bastion_sg" {
  name        = "clixx-bastion-sg"
  description = "Security group for Bastion Host"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "SSH from My IP"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"] # Should be restricted to a specific IP in production
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge({
    Name = "clixx-bastion-sg"
  }, local.custom_tags)
}

# Security group for EC2 instances hosting ECS tasks
resource "aws_security_group" "ec2_sg" {
  name        = "clixx-ec2-sg"
  description = "Security group for ECS Host EC2 instances"
  vpc_id      = aws_vpc.main.id

  # CHANGE: This is more secure. It only allows traffic on port 80 from the
  # public subnets where the Network Load Balancer resides, not the entire internet.
  ingress {
    description = "HTTP from NLB subnets"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = var.public_subnet_cidrs
  }

  ingress {
    description     = "SSH from Bastion"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.bastion_sg.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge({
    Name = "clixx-ec2-sg"
  }, local.custom_tags)
}

# EFS Security Group
resource "aws_security_group" "efs_sg" {
  name        = "clixx-efs-sg"
  description = "Security Group for EFS"
  vpc_id      = aws_vpc.main.id

  ingress {
    from_port       = 2049
    to_port         = 2049
    protocol        = "tcp"
    security_groups = [aws_security_group.ec2_sg.id]
    description     = "NFS access from EC2 SG"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "clixx-efs-sg"
  }
}

# RDS Security Group
resource "aws_security_group" "rds_sg" {
  name        = "clixx-rds-sg"
  description = "Security Group for RDS"
  vpc_id      = aws_vpc.main.id

  ingress {
    from_port       = 3306
    to_port         = 3306
    protocol        = "tcp"
    security_groups = [aws_security_group.ec2_sg.id]
    description     = "MySQL access from ECS Host SG"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "clixx-rds-sg"
  }
}

# DB Subnet Group
resource "aws_db_subnet_group" "clixx_db_subnet_group" {
  name       = "clixx-db-subnet-group"
  subnet_ids = aws_subnet.private_db[*].id
  tags       = merge(var.common_tags, { Name = "clixx-db-subnet-group" }, local.custom_tags)
}

# DB Parameter Group
resource "aws_db_parameter_group" "mysql80" {
  name   = "clixx-mysql80"
  family = "mysql8.0"
  tags   = merge(var.common_tags, { Name = "clixx-mysql80-parameter-group" }, local.custom_tags)
}

# DB Snapshot Copy
resource "aws_db_snapshot_copy" "clixx_snapshot_copy" {
  source_db_snapshot_identifier = var.db_snapshot_identifier
  target_db_snapshot_identifier = "clixx-snapshot-copy-${local.timestamp}"
  tags                          = merge(var.common_tags, { Name = "clixx-snapshot-copy" }, local.custom_tags)
}

# RDS Instance
resource "aws_db_instance" "clixx_db" {
  identifier             = "clixx-db-instance"
  instance_class         = var.db_instance_class
  snapshot_identifier    = aws_db_snapshot_copy.clixx_snapshot_copy.id
  vpc_security_group_ids = [aws_security_group.rds_sg.id]
  db_subnet_group_name   = aws_db_subnet_group.clixx_db_subnet_group.name
  multi_az               = true
  publicly_accessible    = false
  skip_final_snapshot    = true
  storage_encrypted      = true
  apply_immediately      = true
  parameter_group_name   = aws_db_parameter_group.mysql80.name
  tags                   = merge(var.common_tags, { Name = "clixx-db-instance" }, local.custom_tags)

  lifecycle {
    ignore_changes = [snapshot_identifier]
  }
}

# Route 53 Zone Data Source
data "aws_route53_zone" "clixx_zone" {
  name = var.domain_name
}

# Network Load Balancer (NLB)
resource "aws_lb" "clixx_nlb" {
  name                             = "clixx-nlb"
  internal                         = false
  load_balancer_type               = "network"
  subnets                          = aws_subnet.public[*].id
  enable_cross_zone_load_balancing = true
  tags                             = merge(var.common_tags, { Name = "clixx-nlb" }, local.custom_tags)
}

# NLB Target Group
resource "aws_lb_target_group" "clixx_tg" {
  name        = "clixx-target-group"
  port        = 80
  protocol    = "TCP"
  vpc_id      = aws_vpc.main.id
  target_type = "instance"

  deregistration_delay = 30

  health_check {
    enabled             = true
    protocol            = "HTTP"
    path                = "/"
    port                = "traffic-port"
    healthy_threshold   = 3
    unhealthy_threshold = 3
    timeout             = 6
    interval            = 30
  }

  tags = merge(var.common_tags, { Name = "clixx-target-group" }, local.custom_tags)
}

# NLB Listener
resource "aws_lb_listener" "clixx_http_listener" {
  load_balancer_arn = aws_lb.clixx_nlb.arn
  port              = "80"
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.clixx_tg.arn
  }
}

# Route 53 A-Record for Subdomain
resource "aws_route53_record" "clixx_record" {
  count   = var.create_dns_record ? 1 : 0
  zone_id = data.aws_route53_zone.clixx_zone.id
  name    = "${var.new_record}.${trimsuffix(data.aws_route53_zone.clixx_zone.name, ".")}"
  type    = "A"
  alias {
    name                   = aws_lb.clixx_nlb.dns_name
    zone_id                = aws_lb.clixx_nlb.zone_id
    evaluate_target_health = true
  }
}

# SSM Parameter Store for critical outputs
resource "aws_ssm_parameter" "rds_endpoint" {
  name  = "/clixx/RDS_ENDPOINT"
  type  = "String"
  value = aws_db_instance.clixx_db.address
}

resource "aws_ssm_parameter" "efs_id" {
  name  = "/clixx/efs_id"
  type  = "String"
  value = aws_efs_file_system.clixx_efs.id
}

resource "aws_ssm_parameter" "lb_dns" {
  name  = "/clixx/lb_dns"
  type  = "String"
  value = aws_lb.clixx_nlb.dns_name
  tags  = merge(var.common_tags, { Name = "clixx-nlb-dns-parameter" }, local.custom_tags)
}

# EFS File System
resource "aws_efs_file_system" "clixx_efs" {
  creation_token   = "clixx-efs-deploy2"
  performance_mode = "generalPurpose"
  throughput_mode  = "bursting"
  encrypted        = true

  lifecycle_policy {
    transition_to_ia = "AFTER_30_DAYS"
  }

  tags = merge({ Name = "clixx-efs" }, local.custom_tags, var.common_tags)
}

# EFS Access Point
resource "aws_efs_access_point" "clixx_access_point" {
  file_system_id = aws_efs_file_system.clixx_efs.id
  tags           = merge({ Name = "clixx-efs-access-point" }, local.custom_tags, var.common_tags)
}

# EFS Mount Targets
resource "aws_efs_mount_target" "clixx_mount_target" {
  count = length(aws_subnet.private_app)

  file_system_id  = aws_efs_file_system.clixx_efs.id
  subnet_id       = aws_subnet.private_app[count.index].id
  security_groups = [aws_security_group.efs_sg.id]
}

# REMOVED: The aws_ssm_parameter for "ecr_repository_url" is no longer needed
# because the application is deployed via a Packer AMI, not an ECR image.