#!/bin/bash
# Pre-destroy script to safely scale down ECS services to prevent timeout during Terraform destroy

set -e

# Extract AWS region from terraform.tfvars or use a default
AWS_REGION=$(grep -o 'aws_region\s*=\s*"[^"]*"' terraform.tfvars 2>/dev/null | cut -d'"' -f2)
if [ -z "$AWS_REGION" ]; then
  AWS_REGION="us-east-1"  # Default region if not found in tfvars
fi

echo "Using AWS region: $AWS_REGION"

# Get ECS cluster name and service name from SSM Parameter Store
echo "Fetching ECS configuration from SSM Parameter Store..."
ECS_CLUSTER_NAME=$(aws ssm get-parameter --name "/clixx/ecs_cluster_name" --region "$AWS_REGION" --query "Parameter.Value" --output text 2>/dev/null || echo "")
ECS_SERVICE_NAME=$(aws ssm get-parameter --name "/clixx/ecs_service_name" --region "$AWS_REGION" --query "Parameter.Value" --output text 2>/dev/null || echo "")

# If we couldn't get the parameters, try to extract them from terraform state
if [ -z "$ECS_CLUSTER_NAME" ] || [ -z "$ECS_SERVICE_NAME" ]; then
  echo "SSM parameters not found, extracting from Terraform state..."
  ECS_CLUSTER_NAME=$(terraform state show aws_ecs_cluster.clixx_cluster 2>/dev/null | grep "name" | head -1 | awk -F\" '{print $2}')
  ECS_SERVICE_NAME=$(terraform state show aws_ecs_service.clixx_app_service 2>/dev/null | grep "name" | head -1 | awk -F\" '{print $2}')
fi

# Check if we successfully got the cluster and service names
if [ -n "$ECS_CLUSTER_NAME" ] && [ -n "$ECS_SERVICE_NAME" ]; then
  echo "Found ECS Cluster: $ECS_CLUSTER_NAME"
  echo "Found ECS Service: $ECS_SERVICE_NAME"
  
  # Scale the service down to 0 tasks
  echo "Scaling ECS service to 0 tasks..."
  aws ecs update-service --cluster "$ECS_CLUSTER_NAME" --service "$ECS_SERVICE_NAME" --desired-count 0 --region "$AWS_REGION"
  
  # Wait for the service to reach 0 running tasks
  echo "Waiting for all tasks to stop..."
  while true; do
    RUNNING_COUNT=$(aws ecs describe-services --cluster "$ECS_CLUSTER_NAME" --services "$ECS_SERVICE_NAME" --region "$AWS_REGION" --query "services[0].runningCount" --output text)
    echo "Current running tasks: $RUNNING_COUNT"
    if [ "$RUNNING_COUNT" -eq 0 ]; then
      echo "All tasks have been stopped. Ready for Terraform destroy."
      break
    fi
    echo "Waiting for tasks to stop... (still $RUNNING_COUNT running)"
    sleep 10
  done
else
  echo "Warning: Could not determine ECS cluster or service name. Skipping ECS service scaling."
  echo "Cluster name found: $ECS_CLUSTER_NAME"
  echo "Service name found: $ECS_SERVICE_NAME"
fi

# Also force detach the target group from ASG if it exists
echo "Checking for AutoScaling Group attachments..."
ASG_NAME=$(terraform state show aws_autoscaling_group.ecs_asg 2>/dev/null | grep "name" | head -1 | awk -F\" '{print $2}')
if [ -n "$ASG_NAME" ]; then
  echo "Found ASG: $ASG_NAME, detaching target groups..."
  aws autoscaling detach-load-balancer-target-groups --auto-scaling-group-name "$ASG_NAME" --target-group-arns all --region "$AWS_REGION" || echo "No target groups to detach or detachment failed"
fi

echo "Pre-destroy cleanup completed successfully."
exit 0
