# Corrected user_data.sh.tpl
#!/bin/bash
set -ex

# --- Configure ECS Agent ---
# This assumes the AMI already has the agent installed.
mkdir -p /etc/ecs
cat > /etc/ecs/ecs.config <<EOF
ECS_CLUSTER=${ECS_CLUSTER_NAME}
ECS_ENGINE_TASK_CLEANUP_WAIT_DURATION=1h
ECS_IMAGE_PULL_BEHAVIOR=prefer-cached
ECS_AVAILABLE_LOGGING_DRIVERS=["json-file","awslogs"]
EOF

# --- Mount EFS ---
# Packer should have installed amazon-efs-utils.
# This ensures WordPress can use EFS for persistent storage (e.g., wp-content/uploads).
EFS_ID=$(aws ssm get-parameter --name "${SSM_PARAM_FILE_SYSTEM_ID}" --query "Parameter.Value" --output text --region ${AWS_REGION})

mkdir -p ${MOUNT_POINT}

# Mount the entire application root to EFS if desired, or a sub-directory like /var/www/html/wp-content
# Based on your original script, we will mount the entire root.
if ! grep -q "$EFS_ID:/" /etc/fstab; then
  echo "$EFS_ID:/ ${MOUNT_POINT} efs _netdev,tls 0 0" >> /etc/fstab
fi

# Attempt to mount
mount -a -t efs defaults || echo "EFS mount failed, but continuing..."

# --- Start Services ---
# Stop the host's httpd service to prevent port 80 conflicts with the ECS container.
# The container's Apache will handle traffic.
systemctl stop httpd 2>/dev/null || true
systemctl disable httpd 2>/dev/null || true

# Enable and start Docker and the ECS agent.
systemctl enable --now docker
systemctl enable --now ecs

echo "ECS instance configuration complete."