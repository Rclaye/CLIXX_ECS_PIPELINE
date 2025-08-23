# Secondary Bastion Host for high availability across availability zones

# Create a secondary bastion host in the other availability zone
resource "aws_instance" "bastion_secondary" {
  ami                    = var.bastion_ami_id != "" ? var.bastion_ami_id : var.ec2_ami
  instance_type          = var.bastion_instance_type
  subnet_id              = aws_subnet.public[1].id
  vpc_security_group_ids = [aws_security_group.bastion_sg.id]
  key_name               = var.bastion_key_name
  iam_instance_profile   = aws_iam_instance_profile.bastion_profile.name

  root_block_device {
    volume_type           = "gp3"
    volume_size           = 20
    delete_on_termination = true
    encrypted             = true
  }

  tags = merge(var.common_tags, {
    Name = "clixx-bastion-secondary"
  })

  user_data = <<-EOF
    #!/bin/bash
    yum update -y
    yum install -y httpd amazon-ssm-agent mysql php git
    systemctl enable --now httpd
    systemctl enable --now amazon-ssm-agent
    echo "<h1>Clixx Retail - Secondary Bastion Host</h1>" > /var/www/html/index.html
    echo "<p>This is the secondary bastion host in AZ ${var.availability_zones[1]}.</p>" >> /var/www/html/index.html
    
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

  depends_on = [aws_instance.bastion, aws_security_group.bastion_sg]
}

# Add outputs for the secondary bastion
output "secondary_bastion_public_ip" {
  description = "Public IP of the secondary bastion host"
  value       = aws_instance.bastion_secondary.public_ip
}

output "secondary_bastion_public_dns" {
  description = "Public DNS of the secondary bastion host"
  value       = aws_instance.bastion_secondary.public_dns
}

output "secondary_bastion_ssh_command" {
  description = "Command to SSH into the secondary bastion host"
  value       = "ssh -i ${var.bastion_ssh_key_path} ec2-user@${aws_instance.bastion_secondary.public_dns}"
}

output "bastion_ha_status" {
  description = "High availability status for bastion hosts"
  value = {
    primary_az   = aws_instance.bastion.availability_zone
    secondary_az = aws_instance.bastion_secondary.availability_zone
    primary_ip   = aws_instance.bastion.public_ip
    secondary_ip = aws_instance.bastion_secondary.public_ip
  }
}