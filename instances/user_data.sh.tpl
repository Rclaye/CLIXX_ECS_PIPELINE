#!/bin/bash
# Using -ex will cause the script to exit immediately if a command fails, and it will print each command before execution.
set -ex

# --- Install dependencies ---
yum install -y jq aws-cli htop amazon-efs-utils git

# --- Configure ECS Agent ---
mkdir -p /etc/ecs
# Use the cluster name passed from Terraform
cat > /etc/ecs/ecs.config <<EOF
ECS_CLUSTER=${ECS_CLUSTER_NAME}
ECS_ENGINE_TASK_CLEANUP_WAIT_DURATION=1h
ECS_IMAGE_PULL_BEHAVIOR=prefer-cached
ECS_DISABLE_IMAGE_CLEANUP=false
ECS_AVAILABLE_LOGGING_DRIVERS=["json-file","awslogs"]
ECS_UPDATES_ENABLED=true
AWS_DEFAULT_REGION=${AWS_REGION}
EOF

# --- Mount EFS for data persistence if needed ---
# Get the EFS File System ID from the SSM Parameter passed by Terraform
EFS_ID=$(aws ssm get-parameter --name "${SSM_PARAM_FILE_SYSTEM_ID}" --query "Parameter.Value" --output text --region ${AWS_REGION})

# Create the mount point directory
mkdir -p ${MOUNT_POINT}

# Add EFS to fstab to mount on boot
if ! grep -q "$EFS_ID:/" /etc/fstab; then
  echo "$EFS_ID:/ ${MOUNT_POINT} efs _netdev,tls 0 0" >> /etc/fstab
fi

# Mount the file system now
mount -a -t efs defaults

# Ensure permissions are set correctly for WordPress uploads
mkdir -p ${MOUNT_POINT}/wp-content/uploads
chmod 777 ${MOUNT_POINT}/wp-content/uploads

# Add this to debug EFS mounting
echo "DEBUG: EFS mount status at $(date)" >> /var/log/ecs/efs-debug.log
df -h | grep efs >> /var/log/ecs/efs-debug.log
ls -la ${MOUNT_POINT} >> /var/log/ecs/efs-debug.log

echo "EFS volume $EFS_ID mounted to ${MOUNT_POINT}"

# --- Start Services ---
# Enable and start Docker and ECS services
systemctl enable --now docker
systemctl enable --now ecs

echo "ECS instance configuration complete at $(date)"