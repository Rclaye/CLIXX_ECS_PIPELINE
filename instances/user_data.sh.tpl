#!/bin/bash
set -e

# Log everything to both console and file
exec > >(tee /var/log/user-data.log) 2>&1

echo "=== Starting ECS Instance Configuration ==="
echo "Date: $(date)"
echo "Cluster: ${ECS_CLUSTER_NAME}"
echo "Region: ${AWS_REGION}"

# Update system
yum update -y

# Install required packages
yum install -y amazon-efs-utils curl

# Ensure Docker is running (critical for ECS)
systemctl enable docker
systemctl start docker
systemctl status docker

# Configure ECS Agent
echo "Configuring ECS Agent..."
echo "ECS_CLUSTER=${ECS_CLUSTER_NAME}" > /etc/ecs/ecs.config
echo "ECS_ENABLE_TASK_IAM_ROLE=true" >> /etc/ecs/ecs.config
echo "ECS_ENABLE_CONTAINER_METADATA=true" >> /etc/ecs/ecs.config
echo "ECS_AVAILABLE_LOGGING_DRIVERS=[\"json-file\",\"awslogs\"]" >> /etc/ecs/ecs.config
echo "AWS_DEFAULT_REGION=${AWS_REGION}" >> /etc/ecs/ecs.config

# Display config for debugging
echo "ECS Config:"
cat /etc/ecs/ecs.config

# Start and enable ECS agent
systemctl enable ecs
systemctl stop ecs || true
sleep 5
systemctl start ecs

# Start SSM Agent
systemctl enable amazon-ssm-agent
systemctl start amazon-ssm-agent

# Wait for ECS agent to start
echo "Waiting for ECS agent to start..."
sleep 30

# Verify ECS agent is running
systemctl status ecs
systemctl status docker

# Test cluster registration (will retry for up to 5 minutes)
echo "Verifying cluster registration..."
for i in {1..10}; do
    if curl -s http://localhost:51678/v1/metadata | grep -q "Cluster"; then
        echo "✅ ECS Agent is responding"
        curl -s http://localhost:51678/v1/metadata
        break
    else
        echo "⏳ Attempt $i: ECS Agent not ready yet, waiting..."
        sleep 30
    fi
done

echo "=== Configuration Complete ==="
echo "Instance should now be visible in ECS cluster: ${ECS_CLUSTER_NAME}"
