# VPC 12 subnet infrastructure deployment of the Clixx Application.
# Main.tf file for deploying security groups, RDS instances, and other resources.

# Get current AWS account information
data "aws_caller_identity" "current" {}

# ACM certificate data source for SSL/TLS
data "aws_acm_certificate" "clixx_cert" {
  domain      = var.certificate_domain
  statuses    = ["ISSUED"]
  most_recent = true
}

locals {
  custom_tags = {
    owner       = "richard.claye@gmail.com"
    Stackteam   = "StackCloud13"
    CreatedBy   = "Terraform"
  }
  
  # Get all private subnet IDs for use in resources
  all_private_subnets = concat(
    aws_subnet.private_app[*].id,
    aws_subnet.private_db[*].id,
    aws_subnet.private_oracle[*].id,
    aws_subnet.private_java_app[*].id,
    aws_subnet.private_java_db[*].id
  )

  # Timestamp for snapshot naming to ensure uniqueness
  timestamp = formatdate("YYYYMMDDhhmmss", timestamp())
}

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

# Security group for EC2 instances with direct public access for NLB
resource "aws_security_group" "ec2_sg" {
  name        = "clixx-ec2-sg"
  description = "Security group for EC2 instances"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "HTTP from anywhere - for NLB"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTPS from anywhere - for NLB and SSM"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description     = "SSH from Bastion"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.bastion_sg.id]
  }

  # Make sure this ingress rule exists
  ingress {
    description = "HTTP from anywhere - for NLB"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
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

# EFS Security Group - allows NFS from EC2 instances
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

# RDS Security Group - allows MySQL/PostgreSQL from EC2 instances
resource "aws_security_group" "rds_sg" {
  name        = "clixx-rds-sg"
  description = "Security Group for RDS"
  vpc_id      = aws_vpc.main.id

  ingress {
    from_port       = 3306
    to_port         = 3306
    protocol        = "tcp"
    security_groups = [aws_security_group.ec2_sg.id]
    description     = "MySQL access from EC2 SG"
  }
  
  ingress {
    from_port   = 3306
    to_port     = 3306
    protocol    = "tcp"
    cidr_blocks = var.private_app_subnet_cidrs
    description = "MySQL access from private app subnets"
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

# Oracle DB Security Group
resource "aws_security_group" "oracle_sg" {
  name        = "clixx-oracle-sg"
  description = "Security Group for Oracle DB"
  vpc_id      = aws_vpc.main.id

  ingress {
    from_port       = 1521
    to_port         = 1521
    protocol        = "tcp"
    security_groups = [aws_security_group.ec2_sg.id]
    description     = "Oracle access from EC2 SG"
  }
  
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge({
    Name = "clixx-oracle-sg"
  }, local.custom_tags)

  depends_on = [aws_vpc.main, aws_security_group.ec2_sg]
}

# Update Database Subnet Group to use all DB subnets
resource "aws_db_subnet_group" "clixx_db_subnet_group" {
  name        = "clixx-db-subnet-group"
  description = "Subnet group for Clixx RDS instance"
  subnet_ids  = aws_subnet.private_db[*].id

  tags = merge(
    var.common_tags,
    {
      Name = "clixx-db-subnet-group"
    },
    local.custom_tags
  )

  depends_on = [aws_subnet.private_db]
}

# Create Java DB subnet group
resource "aws_db_subnet_group" "java_db_subnet_group" {
  name        = "java-db-subnet-group"
  description = "Subnet group for Java DB instance"
  subnet_ids  = aws_subnet.private_java_db[*].id

  tags = merge(
    var.common_tags,
    {
      Name = "java-db-subnet-group"
    },
    local.custom_tags
  )

  depends_on = [aws_subnet.private_java_db]
}

# Create a MySQL parameter group to match the RDS snapshot engine version
resource "aws_db_parameter_group" "mysql80" {
  name        = "clixx-mysql80"
  family      = "mysql8.0"
  description = "Custom parameter group for MySQL 8.0"
  
  tags = merge(
    var.common_tags,
    {
      Name = "clixx-mysql80-parameter-group"
    },
    local.custom_tags
  )
}

# Create a copy of the source RDS snapshot
resource "aws_db_snapshot_copy" "clixx_snapshot_copy" {
  source_db_snapshot_identifier = var.db_snapshot_identifier
  target_db_snapshot_identifier = "clixx-snapshot-copy-${local.timestamp}"
  
  tags = merge(
    var.common_tags,
    {
      Name = "clixx-snapshot-copy"
    },
    local.custom_tags
  )

  depends_on = [aws_db_parameter_group.mysql80]
}

# RDS Instance - restored from copied snapshot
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

  auto_minor_version_upgrade = false
  
  backup_retention_period = 0
  backup_window           = null
  maintenance_window      = "Mon:00:00-Mon:03:00"
  
  parameter_group_name = aws_db_parameter_group.mysql80.name
  
  tags = merge(
    var.common_tags,
    {
      Name = "clixx-db-instance"
    },
    local.custom_tags
  )

  lifecycle {
    ignore_changes = [
      snapshot_identifier,
      engine_version,
      backup_retention_period,
      backup_window,
      maintenance_window
    ]
  }

  depends_on = [
    aws_db_subnet_group.clixx_db_subnet_group,
    aws_security_group.rds_sg,
    aws_db_snapshot_copy.clixx_snapshot_copy
  ]
}

# Fetch the existing hosted zone for DNS record creation
data "aws_route53_zone" "clixx_zone" {
  name = var.domain_name
}

# Network Load Balancer (NLB) Configuration
resource "aws_lb" "clixx_nlb" {
  name               = "clixx-nlb"
  internal           = false
  load_balancer_type = "network"
  subnets            = aws_subnet.public[*].id
  enable_cross_zone_load_balancing = true

  tags = merge(
    var.common_tags,
    {
      Name = "clixx-nlb"
    },
    local.custom_tags
  )

  depends_on = [aws_subnet.public]
}

# Target group for NLB - updated health check settings
resource "aws_lb_target_group" "clixx_tg" {
  name        = "clixx-target-group"
  port        = 80
  protocol    = "TCP"
  vpc_id      = aws_vpc.main.id
  target_type = "instance"
  
  health_check {
    enabled             = true
    protocol            = "HTTP"
    path                = "/health.php"  # Use the simpler health check file created in user_data_builder
    port                = "traffic-port"
    healthy_threshold   = 2
    unhealthy_threshold = 3    # More tolerant
    timeout             = 10
    interval            = 30
    matcher             = "200-499"  # Accept a wider range of status codes, including redirects
  }

  tags = merge(
    var.common_tags,
    {
      Name = "clixx-target-group"
    },
    local.custom_tags
  )

  depends_on = [aws_vpc.main]
}

# NLB listener to forward traffic to the target group
resource "aws_lb_listener" "clixx_http_listener" {
  load_balancer_arn = aws_lb.clixx_nlb.arn
  port              = "80"
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.clixx_tg.arn
  }
}

# NLB HTTPS listener (if you have certificates set up)
resource "aws_lb_listener" "clixx_https_listener" {
  load_balancer_arn = aws_lb.clixx_nlb.arn
  port              = "443"
  protocol          = "TLS"
  certificate_arn   = data.aws_acm_certificate.clixx_cert.arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.clixx_tg.arn
  }
}

# A-RECORD ALIAS for the root domain
resource "aws_route53_record" "clixx_existing_record" {
  count   = var.create_existing_record ? 1 : 0
  zone_id = data.aws_route53_zone.clixx_zone.id
  name    = var.domain_name
  type    = "A"
  alias {
    name                   = aws_lb.clixx_nlb.dns_name
    zone_id                = aws_lb.clixx_nlb.zone_id
    evaluate_target_health = true
  }
}

# A-RECORD ALIAS for the subdomain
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
  depends_on = [aws_lb.clixx_nlb]
}

# SSM Parameter Store for database credentials
resource "aws_ssm_parameter" "db_name" {
  name  = "/clixx/db_name"
  type  = "String"
  value = aws_db_instance.clixx_db.db_name
}

resource "aws_ssm_parameter" "db_user" {
  name  = "/clixx/db_user"
  type  = "String"
  value = var.db_user
}

resource "aws_ssm_parameter" "db_password" {
  name      = "/clixx/db_password"
  type      = "SecureString"
  value     = var.db_password
}

resource "aws_ssm_parameter" "rds_endpoint" {
  name      = "/clixx/RDS_ENDPOINT"
  type      = "String"
  value     = aws_db_instance.clixx_db.address

  depends_on = [aws_db_instance.clixx_db]
}

resource "aws_ssm_parameter" "efs_id" {
  name  = "/clixx/efs_id"
  type  = "String"
  value = aws_efs_file_system.clixx_efs.id
}

resource "aws_ssm_parameter" "lb_dns" {
  name      = "/clixx/lb_dns"
  type      = "String"
  value     = aws_lb.clixx_nlb.dns_name

  tags = merge(
    var.common_tags,
    {
      Name = "clixx-nlb-dns-parameter"
    },
    local.custom_tags
  )
  
  depends_on = [aws_lb.clixx_nlb]
}

resource "aws_ssm_parameter" "nlb_hostname" {
  name      = "/clixx/nlb_hostname"
  type      = "String"
  value     = aws_lb.clixx_nlb.dns_name

  tags = merge(
    var.common_tags,
    {
      Name = "clixx-nlb-hostname-parameter"
    },
    local.custom_tags
  )
  
  depends_on = [aws_lb.clixx_nlb]
}

resource "aws_ssm_parameter" "hosted_zone_name" {
  name  = "/clixx/hosted_zone_name"
  type  = "String"
  value = var.hosted_zone_name
}

resource "aws_ssm_parameter" "hosted_zone_record" {
  name  = "/clixx/hosted_zone_record"
  type  = "String"
  value = var.create_dns_record ? var.hosted_zone_record_name : ""
}

resource "aws_ssm_parameter" "hosted_zone_id" {
  name  = "/clixx/hosted_zone_id"
  type  = "String"
  value = var.create_dns_record ? data.aws_route53_zone.clixx_zone.zone_id : ""
}

resource "aws_ssm_parameter" "wp_admin_user" {
  name  = "/clixx/wp_admin_user"
  type  = "String"
  value = var.wp_admin_user
}

resource "aws_ssm_parameter" "wp_admin_password" {
  name      = "/clixx/wp_admin_password"
  type      = "SecureString"
  value     = var.wp_admin_password
}

resource "aws_ssm_parameter" "wp_admin_email" {
  name  = "/clixx/wp_admin_email"
  type  = "String"
  value = var.wp_admin_email
}

resource "aws_ssm_parameter" "target_group_arn" {
  name      = "/clixx/target_group_arn"
  type      = "String"
  value     = aws_lb_target_group.clixx_tg.arn

  tags = merge(
    var.common_tags,
    {
      Name = "clixx-target-group-arn-parameter"
    },
    local.custom_tags
  )
  
  depends_on = [aws_lb_target_group.clixx_tg]
}

# EFS Configuration
resource "aws_efs_file_system" "clixx_efs" {
  creation_token = "clixx-efs-deploy2" 
  performance_mode = "generalPurpose"
  throughput_mode = "bursting"
  encrypted       = true
  
  lifecycle_policy {
    transition_to_ia = "AFTER_30_DAYS"
  }
  
  lifecycle_policy {
    transition_to_primary_storage_class = "AFTER_1_ACCESS"
  }
  
  tags = merge({
    Name = "clixx-efs"
  }, local.custom_tags, var.common_tags)
  
  depends_on = [aws_security_group.efs_sg]
}

# EFS access point for WordPress
resource "aws_efs_access_point" "clixx_access_point" {
  file_system_id = aws_efs_file_system.clixx_efs.id
  
  posix_user {
    gid = 48
    uid = 48
  }
  
  root_directory {
    path = "/var/www/html"
    creation_info {
      owner_gid   = 48
      owner_uid   = 48
      permissions = "755"
    }
  }
  
  tags = merge({
    Name = "clixx-efs-access-point"
  }, local.custom_tags, var.common_tags)
}

# EFS mount targets
resource "aws_efs_mount_target" "clixx_mount_target" {
  for_each = {
    for i, subnet in aws_subnet.private_app : i => subnet
    if i < length(var.availability_zones)
  }
  
  file_system_id  = aws_efs_file_system.clixx_efs.id
  subnet_id       = each.value.id
  security_groups = [aws_security_group.efs_sg.id]

  depends_on = [
    aws_subnet.private_app,
    aws_security_group.efs_sg,
    aws_efs_file_system.clixx_efs,
    aws_route_table_association.private_app_rta,
    aws_vpc.main,
    aws_internet_gateway.igw,
    aws_nat_gateway.nat_gw
  ]
}

# SSM Parameters for network configuration
resource "aws_ssm_parameter" "private_subnet_id" {
  name      = "/clixx/private_subnet_id"
  type      = "String"
  value     = aws_subnet.private_app[0].id
  
  tags = merge(
    var.common_tags,
    {
      Name = "clixx-private-subnet-id-parameter"
    },
    local.custom_tags
  )
}

resource "aws_ssm_parameter" "ecs_security_group_id" {
  name      = "/clixx/ecs_security_group_id"
  type      = "String"
  value     = aws_security_group.ec2_sg.id
  
  tags = merge(
    var.common_tags,
    {
      Name = "clixx-ecs-sg-id-parameter"
    },
    local.custom_tags
  )
}