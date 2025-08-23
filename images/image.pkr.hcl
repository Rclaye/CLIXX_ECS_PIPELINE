variable "aws_region" {
  default = "us-east-1"
}

variable "aws_instance_type" {
  default = "t2.small"
}

variable "ami_name" {
  type    = string
  default = "clixx-ami-1" // Adding default value for ami_name
}

variable "aws_accounts" {
  type    = list(string)
  default = ["924305315126", "436083576863"]
}

variable "ami_regions" {
  type    = list(string)
  default = ["us-east-1"]
}

data "amazon-ami" "ecs_source_ami" {
  filters = {
    name                = "amzn2-ami-ecs-hvm-*-x86_64-gp2"
    virtualization-type = "hvm"
    root-device-type    = "ebs"
  }
  # CORRECTED: Use "amazon" to find the official public AMIs
  owners      = ["amazon"]
  most_recent = true
  region      = var.aws_region
}

source "amazon-ebs" "ecs_optimized" {
  region        = var.aws_region
  instance_type = var.aws_instance_type
  ssh_username  = "ec2-user"

  ami_name       = var.ami_name
  ami_regions    = var.ami_regions
  ami_users      = var.aws_accounts
  snapshot_users = var.aws_accounts
  encrypt_boot   = false

  launch_block_device_mappings {
    delete_on_termination = true
    device_name           = "/dev/xvda"
    encrypted             = false
    volume_size           = 30
    volume_type           = "gp2"
  }

  source_ami  = data.amazon-ami.ecs_source_ami.id
  ssh_pty     = true
  ssh_timeout = "5m"
}

build {
  sources = ["source.amazon-ebs.ecs_optimized"]

  provisioner "shell" {
    inline = [
      "sudo yum update -y",
      "sudo yum install -y awslogs",
      "sudo systemctl enable awslogsd",
      "sudo systemctl start awslogsd",
      "echo ECS AMI customization complete."
    ]
  }
}