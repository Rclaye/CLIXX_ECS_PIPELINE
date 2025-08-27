#!/bin/bash
set -e

# CliXX Retail Application ECS instance bootstrap
echo "Starting CliXX ECS instance configuration..."

# --- Config variables passed from Terraform ---
yum install -y jq aws-cli htop

# Get cluster name from terraform variables
ECS_CLUSTER_NAME="${ECS_CLUSTER_NAME}"
echo "ECS Cluster Name set to: $ECS_CLUSTER_NAME"

# CRITICAL: Configure ECS agent by directly editing the ECS config file
echo "Configuring ECS agent with cluster: $ECS_CLUSTER_NAME"
mkdir -p /etc/ecs/

# Create ECS config file with consistent cluster name to match ecs.tf
cat > /etc/ecs/ecs.config << EOF
ECS_CLUSTER=clixx-cluster-rc
ECS_ENGINE_TASK_CLEANUP_WAIT_DURATION=1h
ECS_IMAGE_PULL_BEHAVIOR=prefer-cached
ECS_DISABLE_IMAGE_CLEANUP=true
ECS_AVAILABLE_LOGGING_DRIVERS=["json-file","awslogs"]
ECS_UPDATES_ENABLED=true
AWS_DEFAULT_REGION=${AWS_REGION}
EOF

# Enable ECS agent
sudo systemctl enable ecs

# Make sure Apache is stopped to avoid port conflicts with container
systemctl stop httpd 2>/dev/null || true
systemctl disable httpd 2>/dev/null || true

# Debug: Print current AWS identity and cluster configuration
echo "Running as identity:"
aws sts get-caller-identity --region ${AWS_REGION}

echo "ECS configuration file contents:"
cat /etc/ecs/ecs.config

# Ensure Docker is running (should already be on ECS-optimized AMI)
sudo systemctl enable docker
sudo systemctl start docker
sudo usermod -aG docker ec2-user || true

echo "ECS instance configuration complete at $(date)"