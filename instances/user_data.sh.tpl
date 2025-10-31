#!/bin/bash
set -e

# Log everything
exec > >(tee /var/log/user-data.log) 2>&1

echo "=== Starting ECS Instance Configuration ==="
echo "Date: $(date)"

# Install EFS utilities
yum install -y amazon-efs-utils

# Configure ECS cluster
echo "ECS_CLUSTER=${ECS_CLUSTER_NAME}" > /etc/ecs/ecs.config
echo "ECS_ENABLE_TASK_IAM_ROLE=true" >> /etc/ecs/ecs.config
echo "AWS_DEFAULT_REGION=${AWS_REGION}" >> /etc/ecs/ecs.config

# Enable and restart ECS
systemctl enable ecs
systemctl restart ecs

# Start SSM
systemctl enable amazon-ssm-agent
systemctl start amazon-ssm-agent

echo "=== Configuration Complete ==="
