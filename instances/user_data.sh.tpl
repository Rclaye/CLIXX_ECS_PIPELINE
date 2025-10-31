#!/bin/bash
set -e

# Log everything to both file and console
exec > >(tee /var/log/user-data.log|logger -t user-data -s 2>/dev/console) 2>&1

echo "=== Starting ECS Instance Configuration ==="
echo "Date: $(date)"
echo "Instance ID: $(curl -s http://169.254.169.254/latest/meta-data/instance-id)"
echo "Region: ${AWS_REGION}"
echo "Cluster: ${ECS_CLUSTER_NAME}"

# CRITICAL: Wait for IAM role to be fully attached
echo "=== Waiting for IAM role to be available ==="
MAX_ATTEMPTS=30
ATTEMPT=0
while [ $ATTEMPT -lt $MAX_ATTEMPTS ]; do
    ROLE_NAME=$(curl -s http://169.254.169.254/latest/meta-data/iam/security-credentials/)
    if [ ! -z "$ROLE_NAME" ]; then
        echo "✓ IAM role found: $ROLE_NAME"
        # Verify we can actually get credentials
        if curl -s http://169.254.169.254/latest/meta-data/iam/security-credentials/$ROLE_NAME | grep -q "AccessKeyId"; then
            echo "✓ IAM credentials are accessible"
            break
        fi
    fi
    echo "Waiting for IAM role... attempt $((ATTEMPT+1))/$MAX_ATTEMPTS"
    sleep 2
    ATTEMPT=$((ATTEMPT+1))
done

if [ $ATTEMPT -eq $MAX_ATTEMPTS ]; then
    echo "ERROR: IAM role not available after 60 seconds"
    exit 1
fi

# Update system (quickly)
echo "=== Updating system packages ==="
yum update -y aws-cli amazon-ssm-agent

# Configure ECS BEFORE starting the agent
echo "=== Configuring ECS agent ==="
cat > /etc/ecs/ecs.config <<EOF
ECS_CLUSTER=${ECS_CLUSTER_NAME}
ECS_ENABLE_TASK_IAM_ROLE=true
ECS_AVAILABLE_LOGGING_DRIVERS=["json-file","awslogs"]
ECS_AWSVPC_BLOCK_IMDS=false
AWS_DEFAULT_REGION=${AWS_REGION}
EOF

# Display configuration
echo "=== ECS Configuration ==="
cat /etc/ecs/ecs.config

# Stop ECS agent if running (to apply new config)
echo "=== Restarting ECS agent with new configuration ==="
if systemctl is-active --quiet ecs; then
    echo "Stopping existing ECS agent..."
    systemctl stop ecs
    sleep 5
fi

# Start ECS agent (non-blocking)
echo "=== Starting ECS agent ==="
systemctl enable ecs
systemctl start ecs &
ECS_START_PID=$!

echo "Waiting for ECS agent to initialize (PID: $ECS_START_PID)..."
sleep 10

# Start SSM agent
echo "=== Starting SSM agent ==="
systemctl enable amazon-ssm-agent
systemctl start amazon-ssm-agent

# Wait for ECS agent to be ready
echo "=== Waiting for ECS agent to start and register ==="
MAX_RETRIES=30
RETRY_COUNT=0

while [ $RETRY_COUNT -lt $MAX_RETRIES ]; do
    if systemctl is-active --quiet ecs; then
        echo "ECS agent is running, checking registration..."
        
        # Check if instance is registered with cluster
        CONTAINER_INSTANCE_ARN=$(curl -s http://localhost:51678/v1/metadata | grep -o '"ContainerInstanceArn":"[^"]*"' | cut -d'"' -f4)
        
        if [ ! -z "$CONTAINER_INSTANCE_ARN" ]; then
            echo "=== SUCCESS: Instance registered with ECS cluster ==="
            echo "Container Instance ARN: $CONTAINER_INSTANCE_ARN"
            break
        else
            echo "Waiting for instance to register with cluster... (Attempt $((RETRY_COUNT+1))/$MAX_RETRIES)"
        fi
    else
        echo "ECS agent not running, attempting to start... (Attempt $((RETRY_COUNT+1))/$MAX_RETRIES)"
        systemctl start ecs
    fi
    
    RETRY_COUNT=$((RETRY_COUNT+1))
    sleep 10
done

if [ $RETRY_COUNT -eq $MAX_RETRIES ]; then
    echo "=== ERROR: Failed to register with ECS cluster after $MAX_RETRIES attempts ==="
    echo "=== Debugging information ==="
    
    # Show ECS agent status
    echo "--- ECS Agent Status ---"
    systemctl status ecs --no-pager || true
    
    # Show ECS agent logs
    echo "--- ECS Agent Logs (last 50 lines) ---"
    journalctl -u ecs -n 50 --no-pager || true
    
    # Show ECS config
    echo "--- ECS Config ---"
    cat /etc/ecs/ecs.config
    
    # Test IAM role
    echo "--- Testing IAM role ---"
    aws sts get-caller-identity --region ${AWS_REGION} || true
    
    # Test connectivity to ECS endpoint
    echo "--- Testing ECS endpoint connectivity ---"
    aws ecs describe-clusters --cluster ${ECS_CLUSTER_NAME} --region ${AWS_REGION} || true
    
    exit 1
fi

# Verify cluster connectivity
echo "=== Verifying cluster connectivity ==="
aws ecs describe-container-instances \
    --cluster ${ECS_CLUSTER_NAME} \
    --container-instances $CONTAINER_INSTANCE_ARN \
    --region ${AWS_REGION} || true

# Configure CloudWatch logging
echo "=== Configuring CloudWatch agent ==="
cat > /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json <<EOF
{
  "logs": {
    "logs_collected": {
      "files": {
        "collect_list": [
          {
            "file_path": "/var/log/ecs/ecs-agent.log",
            "log_group_name": "/ecs/cluster/${ECS_CLUSTER_NAME}",
            "log_stream_name": "{instance_id}/ecs-agent"
          },
          {
            "file_path": "/var/log/ecs/ecs-init.log",
            "log_group_name": "/ecs/cluster/${ECS_CLUSTER_NAME}",
            "log_stream_name": "{instance_id}/ecs-init"
          },
          {
            "file_path": "/var/log/user-data.log",
            "log_group_name": "/ecs/cluster/${ECS_CLUSTER_NAME}",
            "log_stream_name": "{instance_id}/user-data"
          }
        ]
      }
    }
  }
}
EOF

# Start CloudWatch agent
echo "=== Starting CloudWatch agent ==="
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
    -a start \
    -m ec2 \
    -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json || true

echo "=== ECS Instance Configuration Complete ==="
echo "Date: $(date)"

# Final verification
if systemctl is-active --quiet ecs && systemctl is-active --quiet amazon-ssm-agent; then
    echo "=== All services running successfully ==="
else
    echo "=== WARNING: Some services may not be running ==="
    systemctl status ecs --no-pager || true
    systemctl status amazon-ssm-agent --no-pager || true
fi
            "log_stream_name": "{instance_id}/ecs-agent"
          },
          {
            "file_path": "/var/log/ecs/ecs-init.log",
            "log_group_name": "/ecs/cluster/${ECS_CLUSTER_NAME}",
            "log_stream_name": "{instance_id}/ecs-init"
          },
          {
            "file_path": "/var/log/user-data.log",
            "log_group_name": "/ecs/cluster/${ECS_CLUSTER_NAME}",
            "log_stream_name": "{instance_id}/user-data"
          }
        ]
      }
    }
  }
}
EOF

# Start CloudWatch agent
echo "=== Starting CloudWatch agent ==="
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
    -a start \
    -m ec2 \
    -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json || true

echo "=== ECS Instance Configuration Complete ==="
echo "Date: $(date)"

# Final verification
if systemctl is-active --quiet ecs && systemctl is-active --quiet amazon-ssm-agent; then
    echo "=== All services running successfully ==="
else
    echo "=== WARNING: Some services may not be running ==="
    systemctl status ecs --no-pager || true
    systemctl status amazon-ssm-agent --no-pager || true
fi
