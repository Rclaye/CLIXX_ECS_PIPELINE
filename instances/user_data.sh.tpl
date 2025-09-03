#!/bin/bash
# Using -ex will cause the script to exit immediately if a command fails, and it will print each command before execution.
set -ex

# --- Install dependencies ---
# Added httpd to ensure the 'apache' user and group exist before we try to use them.
yum install -y jq aws-cli htop amazon-efs-utils httpd git

# --- Configure ECS Agent ---
mkdir -p /etc/ecs
# Use the cluster name passed from Terraform
cat > /etc/ecs/ecs.config <<EOF
ECS_CLUSTER=${ECS_CLUSTER_NAME}
ECS_ENGINE_TASK_CLEANUP_WAIT_DURATION=1h
ECS_IMAGE_PULL_BEHAVIOR=prefer-cached
ECS_DISABLE_IMAGE_CLEANUP=true
ECS_AVAILABLE_LOGGING_DRIVERS=["json-file","awslogs"]
ECS_UPDATES_ENABLED=true
AWS_DEFAULT_REGION=${AWS_REGION}
EOF

# --- Mount EFS for WordPress ---
# Get the EFS File System ID from the SSM Parameter passed by Terraform
EFS_ID=$(aws ssm get-parameter --name "${SSM_PARAM_FILE_SYSTEM_ID}" --query "Parameter.Value" --output text --region ${AWS_REGION})

# Create the mount point directory
mkdir -p ${MOUNT_POINT}

# Add EFS to fstab to mount on boot
# Check if the entry already exists to prevent duplicates
if ! grep -q "$EFS_ID:/" /etc/fstab; then
  echo "$EFS_ID:/ ${MOUNT_POINT} efs _netdev,tls 0 0" >> /etc/fstab
fi

# Mount the file system now
mount -a -t efs defaults

# --- Populate EFS with WordPress Application ---
# Check if WordPress is already installed to prevent overwriting on instance restart.
# We check for wp-config.php, a core file.
if [ ! -f "${MOUNT_POINT}/wp-config.php" ]; then
    echo "WordPress not found. Installing now..."
    cd /tmp
    # Clone the repository instead of downloading WordPress
    git clone https://github.com/stackitgit/CliXX_Retail_Repository.git
    # Copy contents of the repository to the mount point
    cp -r /tmp/CliXX_Retail_Repository/* ${MOUNT_POINT}/
    # Also copy any hidden files
    cp -r /tmp/CliXX_Retail_Repository/.* ${MOUNT_POINT}/ 2>/dev/null || true
    rm -rf /tmp/CliXX_Retail_Repository
    echo "CliXX Retail Repository cloned to EFS."
else
    echo "WordPress is already installed. Skipping installation."
fi

# Grant write permissions to the apache user/group. This is crucial for WordPress functionality.
chown -R apache:apache ${MOUNT_POINT}
chmod -R 775 ${MOUNT_POINT}

# Add this to debug EFS mounting
echo "DEBUG: EFS mount status at $(date)" >> /var/log/ecs/efs-debug.log
df -h | grep efs >> /var/log/ecs/efs-debug.log
ls -la ${MOUNT_POINT} >> /var/log/ecs/efs-debug.log

echo "EFS volume $EFS_ID mounted to ${MOUNT_POINT}"

# --- Start Services ---
# Stop httpd to prevent port conflicts with containers
systemctl stop httpd 2>/dev/null || true
systemctl disable httpd 2>/dev/null || true

# Enable and start Docker and ECS services
systemctl enable --now docker
systemctl enable --now ecs

echo "ECS instance configuration complete at $(date)"