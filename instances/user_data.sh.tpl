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
yum install -y amazon-efs-utils curl jq

# Ensure Docker is running (critical for ECS)
systemctl enable docker
systemctl start docker

# Wait for Docker to be fully ready
for i in {1..30}; do
    if docker info > /dev/null 2>&1; then
        echo "✅ Docker is ready"
        break
    else
        echo "⏳ Waiting for Docker... ($i/30)"
        sleep 2
    fi
done

systemctl status docker

# Configure ECS Agent
echo "Configuring ECS Agent..."
echo "ECS_CLUSTER=${ECS_CLUSTER_NAME}" > /etc/ecs/ecs.config
echo "ECS_ENABLE_TASK_IAM_ROLE=true" >> /etc/ecs/ecs.config
echo "ECS_ENABLE_CONTAINER_METADATA=true" >> /etc/ecs/ecs.config
echo "ECS_AVAILABLE_LOGGING_DRIVERS=[\"json-file\",\"awslogs\"]" >> /etc/ecs/ecs.config
echo "AWS_DEFAULT_REGION=${AWS_REGION}" >> /etc/ecs/ecs.config
echo "ECS_ENABLE_TASK_IAM_ROLE_NETWORK_HOST=true" >> /etc/ecs/ecs.config
echo "ECS_AWSVPC_BLOCK_IMDS=false" >> /etc/ecs/ecs.config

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

# Wait for ECS agent to start and register
echo "Waiting for ECS agent to start and register..."
for i in {1..20}; do
    if curl -s http://localhost:51678/v1/metadata | grep -q "Cluster"; then
        echo "✅ ECS Agent is responding"

        # Verify cluster registration
        METADATA=$(curl -s http://localhost:51678/v1/metadata)
        echo "Agent Metadata: $METADATA"

        # Check if registered with correct cluster
        if echo "$METADATA" | grep -q "${ECS_CLUSTER_NAME}"; then
            echo "✅ Successfully registered with cluster ${ECS_CLUSTER_NAME}"
            break
        else
            echo "⚠️  Agent responding but not yet registered with cluster"
        fi
    else
        echo "⏳ Attempt $i/20: ECS Agent not ready yet, waiting..."
    fi
    sleep 15
done

# Final verification
echo "=== Final Status Check ==="
systemctl status ecs --no-pager
systemctl status docker --no-pager
echo ""
echo "ECS Agent Introspection:"
curl -s http://localhost:51678/v1/metadata | jq '.' || curl -s http://localhost:51678/v1/metadata

echo "=== Configuration Complete ==="
echo "Instance should now be visible in ECS cluster: ${ECS_CLUSTER_NAME}"
