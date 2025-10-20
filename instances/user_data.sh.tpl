#!/bin/bash
set -e

# Log everything
exec > >(tee /var/log/user-data.log|logger -t user-data -s 2>/dev/console) 2>&1

echo "=== Starting ECS Instance Configuration ==="

# Configure ECS cluster name
echo "ECS_CLUSTER=${ECS_CLUSTER_NAME}" >> /etc/ecs/ecs.config
echo "ECS_ENABLE_TASK_IAM_ROLE=true" >> /etc/ecs/ecs.config
echo "ECS_ENABLE_TASK_IAM_ROLE_NETWORK_HOST=true" >> /etc/ecs/ecs.config

# Start services
systemctl enable --now ecs
systemctl enable --now amazon-ssm-agent

# Wait for ECS agent to be ready
echo "=== Waiting for ECS agent to start ==="
sleep 10

# Verify ECS agent is running
if systemctl is-active --quiet ecs; then
    echo "=== ECS agent is running ==="
else
    echo "=== ERROR: ECS agent failed to start ==="
    systemctl status ecs
    exit 1
fi

# Display configuration
echo "=== ECS Configuration ==="
cat /etc/ecs/ecs.config

echo "=== ECS Instance Configuration Complete ==="