#!/bin/bash
set -e

# Log everything to both file and console
exec > >(tee /var/log/user-data.log|logger -t user-data -s 2>/dev/console) 2>&1

echo "=== Starting ECS Instance Configuration ==="
echo "Date: $(date)"
echo "Instance ID: $(curl -s http://169.254.169.254/latest/meta-data/instance-id)"
echo "Region: ${AWS_REGION}"
echo "Cluster: ${ECS_CLUSTER_NAME}"

# NEW: Network diagnostics
echo "=== Network Diagnostics ==="
echo "Default route:"
ip route | grep default || echo "No default route found!"
echo "DNS configuration:"
cat /etc/resolv.conf
echo "Testing internet connectivity:"
ping -c 3 8.8.8.8 || echo "Cannot reach internet via ICMP"
curl -s --max-time 5 https://www.amazon.com > /dev/null && echo "✓ HTTPS connectivity OK" || echo "✗ HTTPS connectivity FAILED"

# CRITICAL: Wait for network to be fully operational
echo "=== Waiting for network connectivity ==="
MAX_NETWORK_ATTEMPTS=60
NETWORK_ATTEMPT=0
while [ $NETWORK_ATTEMPT -lt $MAX_NETWORK_ATTEMPTS ]; do
    if curl -s --max-time 5 https://s3.amazonaws.com > /dev/null 2>&1; then
        echo "✓ Network connectivity confirmed"
        break
    fi
    echo "Waiting for network... attempt $((NETWORK_ATTEMPT+1))/$MAX_NETWORK_ATTEMPTS"
    sleep 2
    NETWORK_ATTEMPT=$((NETWORK_ATTEMPT+1))
done

if [ $NETWORK_ATTEMPT -eq $MAX_NETWORK_ATTEMPTS ]; then
    echo "ERROR: Network not available after 120 seconds"
    echo "This indicates NAT gateway routing issues"
    ip route show
    exit 1
fi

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

# CRITICAL NEW: Wait additional time for IAM profile to fully propagate
echo "=== Allowing IAM profile to fully propagate ==="
echo "Waiting 60 seconds for IAM profile attachment to complete..."
sleep 60

# Verify IAM profile is working with AWS CLI
echo "=== Verifying IAM credentials with AWS STS ==="
MAX_STS_ATTEMPTS=10
STS_ATTEMPT=0
while [ $STS_ATTEMPT -lt $MAX_STS_ATTEMPTS ]; do
    if aws sts get-caller-identity --region ${AWS_REGION} > /dev/null 2>&1; then
        echo "✓ IAM credentials verified via AWS STS"
        aws sts get-caller-identity --region ${AWS_REGION}
        break
    fi
    echo "Waiting for AWS STS verification... attempt $((STS_ATTEMPT+1))/$MAX_STS_ATTEMPTS"
    sleep 3
    STS_ATTEMPT=$((STS_ATTEMPT+1))
done

if [ $STS_ATTEMPT -eq $MAX_STS_ATTEMPTS ]; then
    echo "ERROR: Could not verify IAM credentials with AWS STS"
    exit 1
fi

# Update system (with timeout and retry logic)
echo "=== Updating system packages ==="
# NEW: Configure yum timeout and retry
echo "timeout=10" >> /etc/yum.conf
echo "retries=3" >> /etc/yum.conf

yum update -y aws-cli amazon-ssm-agent 2>&1 || {
    echo "WARNING: yum update failed, but continuing..."
    echo "This may be due to temporary network issues"
}

# Configure ECS BEFORE starting the agent
echo "=== Configuring ECS agent ==="
cat > /etc/ecs/ecs.config <<EOF
ECS_CLUSTER=${ECS_CLUSTER_NAME}
ECS_ENABLE_TASK_IAM_ROLE=true
ECS_AVAILABLE_LOGGING_DRIVERS=["json-file","awslogs"]
ECS_AWSVPC_BLOCK_IMDS=false
AWS_DEFAULT_REGION=${AWS_REGION}
ECS_ENABLE_CONTAINER_METADATA=true
ECS_LOGLEVEL=info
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

# Start ECS agent
echo "=== Starting ECS agent ==="
systemctl enable ecs
systemctl start ecs

echo "Waiting for ECS agent to initialize..."
sleep 15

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
        CONTAINER_INSTANCE_ARN=$(curl -s http://localhost:51678/v1/metadata 2>/dev/null | grep -o '"ContainerInstanceArn":"[^"]*"' | cut -d'"' -f4)
        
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
