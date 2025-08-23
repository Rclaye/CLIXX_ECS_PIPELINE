#!/bin/bash
set -e

# CliXX Retail Application deployment script
echo "Starting CliXX Retail Application deployment..."

# ensure we’re root
[ "$(id -u)" -ne 0 ] && exec sudo bash "$0" "$@"

# --- Config variables (injected by Terraform) ---
# The ECS_CLUSTER_NAME is now passed directly from Terraform.
# All other variables are for fetching from SSM Parameter Store.
AWS_REGION="${AWS_REGION}"
MOUNT_POINT=/var/www/html
WP_CONFIG_PATH="$${MOUNT_POINT}/wp-config.php"
ECS_CLUSTER_NAME="${ECS_CLUSTER_NAME}"

# --- Package Installation ---
echo "Installing packages..."
yum update -y
amazon-linux-extras install -y lamp-mariadb10.2-php7.2 php7.2
yum install -y httpd mariadb-server php-mysqlnd git nfs-utils amazon-efs-utils lvm2 curl

# ------------------------------------------------------------------
# CRITICAL STEP: Configure the ECS Agent
# This is done early to ensure the instance registers with the correct cluster.
# The ECS_CLUSTER_NAME variable is passed directly from the Terraform template.
# ------------------------------------------------------------------
echo "Configuring ECS Agent for cluster: $ECS_CLUSTER_NAME"
mkdir -p /etc/ecs
# Create a fresh ecs.config file with the cluster name
echo "ECS_CLUSTER=$ECS_CLUSTER_NAME" > /etc/ecs/ecs.config
echo "ECS_AVAILABLE_LOGGING_DRIVERS=[\"json-file\",\"awslogs\"]" >> /etc/ecs/ecs.config
echo "ECS_LOGLEVEL=info" >> /etc/ecs/ecs.config
echo "ECS_ENABLE_TASK_IAM_ROLE=true" >> /etc/ecs/ecs.config

# Enable and start the ECS service on the instance
systemctl enable ecs
systemctl start ecs
# ------------------------------------------------------------------

# --- Fetch all settings from SSM Parameter Store ---
echo "Fetching application settings from SSM Parameter Store..."
DB_NAME=$(aws ssm get-parameter --name "${SSM_PARAM_DB_NAME}" --with-decryption --output text --query Parameter.Value --region "$AWS_REGION")
DB_USER=$(aws ssm get-parameter --name "${SSM_PARAM_DB_USER}" --with-decryption --output text --query Parameter.Value --region "$AWS_REGION")
DB_PASSWORD=$(aws ssm get-parameter --name "${SSM_PARAM_DB_PASSWORD}" --with-decryption --output text --query Parameter.Value --region "$AWS_REGION")
FILE_SYSTEM_ID=$(aws ssm get-parameter --name "${SSM_PARAM_FILE_SYSTEM_ID}" --output text --query Parameter.Value --region "$AWS_REGION")
LB_DNS_NAME=$(aws ssm get-parameter --name "${SSM_PARAM_LB_DNS_NAME}" --output text --query Parameter.Value --region "$AWS_REGION")
HOSTED_ZONE_RECORD_NAME=$(aws ssm get-parameter --name "${SSM_PARAM_HOSTED_ZONE_RECORD_NAME}" --output text --query Parameter.Value --region "$AWS_REGION")
WP_ADMIN_USER=$(aws ssm get-parameter --name "${SSM_PARAM_WP_ADMIN_USER}" --with-decryption --output text --query Parameter.Value --region "$AWS_REGION")
WP_ADMIN_PASSWORD=$(aws ssm get-parameter --name "${SSM_PARAM_WP_ADMIN_PASSWORD}" --with-decryption --output text --query Parameter.Value --region "$AWS_REGION")
WP_ADMIN_EMAIL=$(aws ssm get-parameter --name "${SSM_PARAM_WP_ADMIN_EMAIL}" --with-decryption --output text --query Parameter.Value --region "$AWS_REGION")
RDS_ENDPOINT=$(aws ssm get-parameter --name "${SSM_PARAM_RDS_ENDPOINT}" --output text --query Parameter.Value --region "$AWS_REGION")
DB_HOST="$RDS_ENDPOINT"

# Function to set up EBS volumes with LVM
setup_ebs_volumes() {
    lvs | grep -q "stack_vg" && { echo "LVM already exists. Skipping."; return 0; }
    
    DISKS=(sdb sdc sdd sde sdf)
    DISKS_FOUND=0
    for disk in "$${DISKS[@]}"; do
        [ -e "/dev/$disk" ] && DISKS_FOUND=1
    done
    
    if [ $DISKS_FOUND -eq 0 ]; then
        echo "No EBS volumes found to configure for LVM. Continuing deployment."
        return 0
    fi
    
    for disk in "$${DISKS[@]}"; do
        [ -e "/dev/$disk" ] && ! [ -e "/dev/$${disk}1" ] && {
            echo -e "n\np\n1\n\n\nw" | fdisk "/dev/$disk" || echo "Warning: Partitioning /dev/$disk failed"
            sleep 2
        }
    done
    
    for disk in "$${DISKS[@]}"; do
        [ -e "/dev/$${disk}1" ] && pvcreate "/dev/$${disk}1" 2>/dev/null || true
    done
    
    if ! vgs | grep -q "stack_vg"; then
        DISK_PARTS=""
        for disk in "$${DISKS[@]}"; do
            [ -e "/dev/$${disk}1" ] && DISK_PARTS+="/dev/$${disk}1 "
        done
        
        if [ -n "$DISK_PARTS" ]; then
            vgcreate stack_vg $DISK_PARTS || { echo "Warning: Volume group creation failed"; return 0; }
        else
            echo "No partitions available for volume group. Continuing without LVM."
            return 0
        fi
    fi
    
    if ! vgs | grep -q "stack_vg"; then
        echo "Volume group does not exist. Continuing without logical volumes."
        return 0
    fi
    
    LV_NAMES=("Lv_u01" "Lv_u02" "Lv_u03" "Lv_u04")
    LV_SIZES=("8" "5" "5" "5")
    
    for i in {0..3}; do
        lv_name="$${LV_NAMES[$i]}"
        lv_size="$${LV_SIZES[$i]}"
        
        if ! lvs | grep -q "$lv_name"; then
            lvcreate -L $${lv_size}G -n "$lv_name" stack_vg || { echo "Warning: Failed to create LV $lv_name"; continue; }
            mkfs.ext4 "/dev/stack_vg/$lv_name" 2>/dev/null || echo "Warning: Failed to format $lv_name"
        fi
        
        mount_point="/$${lv_name#Lv_}"
        lv_path="/dev/stack_vg/$lv_name"
        mkdir -p "$mount_point" || echo "Warning: Failed to create mountpoint $mount_point"
        
        if [ -e "$lv_path" ]; then
            mount | grep -q "$mount_point" || mount "$lv_path" "$mount_point" || echo "Warning: Failed to mount $lv_path"
            grep -q "$lv_path" /etc/fstab || echo "$lv_path $mount_point ext4 defaults 0 2" >> /etc/fstab
        fi
    done
    echo "EBS volume setup completed."
}

# Set up EBS volumes
setup_ebs_volumes

# Start Apache
systemctl start httpd
systemctl enable httpd

# Install WordPress CLI
echo "Installing WP-CLI..."
cd /tmp
curl -O https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar
chmod +x wp-cli.phar
mv wp-cli.phar /usr/local/bin/wp
mkdir -p /var/www/.wp-cli/cache
chown -R apache:apache /var/www/.wp-cli
chmod -R 755 /var/www/.wp-cli

# Set up directories
mkdir -p $${MOUNT_POINT}
usermod -a -G apache ec2-user
chown -R ec2-user:apache /var/www
chmod 2775 /var/www
find /var/www -type d -exec chmod 2775 {} \; 2>/dev/null || true
find /var/www -type f -exec chmod 0664 {} \; 2>/dev/null || true

# Mount EFS with robust retry logic
mount -t efs -o tls "$${FILE_SYSTEM_ID}:/" "$${MOUNT_POINT}" || {
  echo "Initial EFS mount attempt failed, retrying..."
  for retry in {1..5}; do
    echo "Mount attempt $retry..."
    sleep $((retry * 10))
    mount -t efs -o tls "$${FILE_SYSTEM_ID}:/" "$${MOUNT_POINT}" && { echo "Mount successful!"; break; }
    if [ $retry -eq 5 ]; then
      echo "All mount attempts failed. Continuing with local storage."
      mkdir -p $${MOUNT_POINT}
      chown -R apache:apache $${MOUNT_POINT} 2>/dev/null || true
    fi
  done
}

# Update fstab
grep -v "$${FILE_SYSTEM_ID}" /etc/fstab > /etc/fstab.tmp 2>/dev/null || true
mv /etc/fstab.tmp /etc/fstab 2>/dev/null || true
echo "$${FILE_SYSTEM_ID}:/ $${MOUNT_POINT} efs _netdev,tls 0 0" >> /etc/fstab

# Clone repository only if mount point is empty
if [ -z "$(ls -A $${MOUNT_POINT})" ]; then
  echo "Mount point is empty, cloning application repository..."
  git clone https://github.com/stackitgit/CliXX_Retail_Repository.git /tmp/clixx_repo
  cp -r /tmp/clixx_repo/* $${MOUNT_POINT}/
  cp -r /tmp/clixx_repo/.* $${MOUNT_POINT}/ 2>/dev/null || true
  rm -rf /tmp/clixx_repo
fi

# Set permissions
chown -R apache:apache $${MOUNT_POINT} 2>/dev/null || true
find $${MOUNT_POINT} -type d -exec chmod 2775 {} \; 2>/dev/null || true
find $${MOUNT_POINT} -type f -exec chmod 0664 {} \; 2>/dev/null || true

# Configure Apache
sed -i 's/AllowOverride None/AllowOverride All/g' /etc/httpd/conf/httpd.conf
rm -f /etc/httpd/conf.d/welcome.conf

# Update wp-config.php with database credentials
if [ -f "$WP_CONFIG_PATH" ]; then
    sed -i "s/define( *'DB_NAME', *'[^']*' *);/define('DB_NAME', '$DB_NAME');/" "$WP_CONFIG_PATH"
    sed -i "s/define( *'DB_USER', *'[^']*' *);/define('DB_USER', '$DB_USER');/" "$WP_CONFIG_PATH"
    sed -i "s/define( *'DB_PASSWORD', *'[^']*' *);/define('DB_PASSWORD', '$DB_PASSWORD');/" "$WP_CONFIG_PATH"
    sed -i "s/define( *'DB_HOST', *'[^']*' *);/define('DB_HOST', '$DB_HOST');/" "$WP_CONFIG_PATH"

    if ! grep -q "FORCE_SSL_ADMIN" "$WP_CONFIG_PATH"; then
        sed -i "/\/\* That's all, stop editing! Happy publishing. \*\//i define('FORCE_SSL_ADMIN', true);\ndefine('FORCE_SSL_LOGIN', true);\nif (isset(\$_SERVER['HTTP_X_FORWARDED_PROTO']) \&\& \$_SERVER['HTTP_X_FORWARDED_PROTO'] === 'https') {\n    \$_SERVER['HTTPS'] = 'on';\n}\n" "$WP_CONFIG_PATH"
    fi
fi

# Create health check file
echo "<?php echo 'OK'; ?>" > $${MOUNT_POINT}/health.php
chown apache:apache $${MOUNT_POINT}/health.php
chmod 644 $${MOUNT_POINT}/health.php

# Update WordPress URLs in database
echo "Updating WordPress site URLs..."
if mysql -h "$DB_HOST" -u "$DB_USER" -p"$DB_PASSWORD" "$DB_NAME" -e "SELECT 1" &> /dev/null; then
    if [ -n "$HOSTED_ZONE_RECORD_NAME" ]; then
        FINAL_URL="https://$HOSTED_ZONE_RECORD_NAME"
        mysql -h "$DB_HOST" -u "$DB_USER" -p"$DB_PASSWORD" "$DB_NAME" -e "UPDATE wp_options SET option_value = '$FINAL_URL' WHERE option_name = 'siteurl' OR option_name = 'home';"
        echo "WordPress URLs updated to: $FINAL_URL"
    fi
else
    echo "Warning: Could not connect to database to update URLs."
fi

# Restart Apache
systemctl restart httpd

# Final verification and logging
ECS_STATUS=$(systemctl is-active ecs)
echo "ECS Agent status: $ECS_STATUS"
echo "========================================================="
echo "CliXX Retail Application deployment complete!"
echo "ECS Agent configured for cluster: $ECS_CLUSTER_NAME"
echo "Website URL: https://$HOSTED_ZONE_RECORD_NAME"
echo "=========================================================="
exit 0