# Bastion Host Configuration
# IAM Role and Policy for Bastion Host with SSM Access
resource "aws_iam_role" "bastion_role" {
  name = "clixx-bastion-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Action    = "sts:AssumeRole",
      Effect    = "Allow",
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })

  tags = merge(var.common_tags, { Name = "clixx-bastion-role" })
}

resource "aws_iam_role_policy_attachment" "bastion_ssm_policy" {
  role       = aws_iam_role.bastion_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "bastion_profile" {
  name = "clixx-bastion-profile"
  role = aws_iam_role.bastion_role.name
}

# Security Group for Bastion Host
resource "aws_security_group" "bastion_sg" {
  name        = "clixx-bastion-sg"
  description = "Security group for bastion host"
  vpc_id      = aws_vpc.main.id

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = var.bastion_allowed_cidrs
    description = "SSH access to bastion host"
  }

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "HTTP access to bastion host"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.common_tags, { Name = "clixx-bastion-sg" })
}

# Bastion Host Instance
resource "aws_instance" "bastion" {
  # FIX: Reverted to using a variable for the bastion AMI ID
  ami           = var.bastion_ami_id
  instance_type = var.bastion_instance_type
  subnet_id     = aws_subnet.public[0].id
  vpc_security_group_ids = [aws_security_group.bastion_sg.id]
  key_name      = var.bastion_key_name
  iam_instance_profile = aws_iam_instance_profile.bastion_profile.name

  tags = merge(var.common_tags, { Name = "clixx-bastion-host" })

  user_data = <<-EOF
    #!/bin/bash
    yum update -y
    yum install -y httpd amazon-ssm-agent mysql php git
    systemctl enable --now httpd
    systemctl enable --now amazon-ssm-agent
    echo "<h1>Clixx Retail - Bastion Host</h1>" > /var/www/html/index.html
    
    # Set up SSH configuration for easier private instance access
    mkdir -p /home/ec2-user/.ssh
    touch /home/ec2-user/.ssh/${var.private_instance_ssh_key_destination_filename_on_bastion}
    
    cat > /home/ec2-user/.ssh/config << 'SSHCONFIG'
    Host i-*
      User ec2-user
      IdentityFile ~/.ssh/${var.private_instance_ssh_key_destination_filename_on_bastion}
      StrictHostKeyChecking no
      UserKnownHostsFile /dev/null
    SSHCONFIG
    
    chown -R ec2-user:ec2-user /home/ec2-user/.ssh
    chmod 700 /home/ec2-user/.ssh
    chmod 600 /home/ec2-user/.ssh/*
  EOF
}

# --- Bastion Outputs ---
output "bastion_public_ip" {
  description = "Public IP of the bastion host"
  value       = aws_instance.bastion.public_ip
}

output "bastion_public_dns" {
  description = "Public DNS of the bastion host"
  value       = aws_instance.bastion.public_dns
}

output "bastion_ssh_command" {
  description = "Command to SSH into the bastion host"
  value       = "ssh -i ${var.bastion_ssh_key_path} ec2-user@${aws_instance.bastion.public_dns}"
}

output "ssh_key_transfer_command" {
  description = "Command to transfer the private key to the bastion via SCP"
  value       = "scp -i ${var.bastion_ssh_key_path} ${var.private_instance_ssh_key_path} ec2-user@${aws_instance.bastion.public_dns}:~/.ssh/${var.private_instance_ssh_key_destination_filename_on_bastion}"
}