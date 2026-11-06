# CliXX Amazon ECS Platform Pipeline (`CLIXX_ECS_PIPELINE`)

Automated Jenkins, Packer, and Terraform pipeline that bakes a versioned Amazon ECS container-instance AMI (`clixx-ami-<BUILD_NUMBER>`), provisions a 12-subnet, 6-tier multi-AZ VPC with per-AZ NAT gateways, restores an Amazon RDS MySQL database from a snapshot, and deploys the containerized Clixx retail storefront onto an Amazon ECS cluster backed by an EC2 Auto Scaling capacity provider and Network Load Balancer.

**[ECS Case Study](https://rclaye.github.io/ecs.html)** · **[Multi-AZ Networking Case Study](https://rclaye.github.io/networking.html)** · **[Platform Documentation](https://rclaye.github.io/docs/clixx/)** · **[ECS vs. Kubernetes Write-Up](https://rclaye.github.io/writing/ecs-vs-kubernetes.html)**

> [!NOTE]
> **Origin & Attribution:** Clixx is a WordPress/WooCommerce reference application provided by Stack IT Solutions. All Packer templates, Terraform infrastructure modules, 12-subnet VPC architecture, Jenkins automation, and documentation in this repository are my work.

---

## Where This Fits in the Clixx Platform Evolution

| Generation | Compute Target | Delivery & State | Repository |
| :--- | :--- | :--- | :--- |
| **Container Image** | Docker image in Amazon ECR | Jenkins: SonarQube gate, Docker build, Ansible test DB, approval, ECR push | [Case Study](https://rclaye.github.io/image-pipeline.html) *(repo private)* |
| **Gen 1 · EC2 Monolith** | Packer Golden AMI on EC2 Auto Scaling Group + EFS | Jenkins: Packer build, cross-account share, Terraform deploy, Inspector scan | [`CLIXX-AMI-BUILD`](https://github.com/Rclaye/CLIXX-AMI-BUILD) |
| **Gen 2 · Amazon ECS (This Repo)** | ECS cluster on EC2 capacity provider behind NLB | Jenkins: Packer ECS AMI (`clixx-ami-N`), S3 remote state, Terraform plan/apply | [`CLIXX_ECS_PIPELINE`](https://github.com/Rclaye/CLIXX_ECS_PIPELINE) |
| **Gen 3 · Kubernetes** | `kubeadm` cluster on EC2 behind HTTPS ALB | Jenkins: parallel pre-flight (`tfsec`, `Infracost`), approval gates, Kustomize overlays | [`CliXX_k8_Pipeline`](https://github.com/Rclaye/CliXX_k8_Pipeline) |

---

## Architecture & Delivery Flow

```mermaid
flowchart LR
  subgraph CI["Jenkins Pipeline (Automation Account)"]
    gate1["Start Prompt\nRunner + Apply/Destroy"] --> packer["Packer Build (~4.5m)\nclixx-ami-<BUILD_NUMBER>\n+ CloudWatch Logs Agent"]
    packer -->|ecs_ami_id| tf["Terraform Init, Plan & Apply\nS3 Remote State + Cross-Account Role"]
    tf --> gate2["Post-Deploy Gate\nScale Service to 0 & Destroy"]
  end

  subgraph AWS["AWS Target Account (Multi-AZ VPC)"]
    tf --> vpc["12-Subnet VPC (6 Tiers × 2 AZs)\nIGW + NAT Gateway per AZ"]
    tf --> rds["RDS MySQL 8.0\nRestored from Snapshot"]
    tf --> nlb["Network Load Balancer\n+ Route 53 DNS"]
    tf --> ecs["ECS Cluster + Capacity Provider\nASG (1–3 × t3.large from Baked AMI)\nService: 2 Tasks (512 CPU / 1 GiB)"]
    tf --> gov["CloudTrail (AES-256 S3 + CW Logs)\n+ 19 SSM Parameters"]
  end

  ecr["Amazon ECR\nclixx-image"] --> ecs
```

### Repository & Module Map

```text
.
├── images/
│   ├── image.pkr.hcl                # Packer template: builds from AWS ECS-optimised AL2 AMI, shares across accounts
│   └── Jenkinsfile                  # End-to-end pipeline: Packer build → AMI ID capture → Terraform init/plan/apply → gated destroy
├── instances/
│   ├── backend.tf                   # S3 remote state backend configuration
│   ├── provider.tf                  # AWS provider with cross-account IAM role assumption
│   ├── vpc.tf                       # Reusable 12-subnet, 6-tier multi-AZ VPC with per-AZ NAT gateways and route tables
│   ├── bastion.tf                   # Bastion host in public subnet for administrative access
│   ├── ecs.tf                       # ECS cluster, task definition (bridge mode), service (2 tasks), CloudWatch log group
│   ├── ecs_managed_instances.tf     # Launch template (consumes ecs_ami_id), Auto Scaling group (1–3 × t3.large), capacity provider
│   ├── main.tf                      # Security groups, RDS MySQL (from snapshot), NLB, target group, listeners, Route 53, 19 SSM parameters
│   ├── acm_verification.tf          # ACM certificate and Route 53 DNS validation
│   ├── cloudtrail.tf                # Multi-region CloudTrail with log file validation, encrypted S3 bucket & CloudWatch Logs
│   ├── oracle_instance.tf           # Reserved tier instance definitions
│   ├── vars.tf / output.tf          # Input variables (including ecs_ami_id with lookup fallback) and outputs
│   └── terraform.tfvars.example     # Sanitized variable template
└── scripts/
    ├── setup_clixx.sh               # Packer provisioner: pre-installs packages and CloudWatch Logs agent
    └── clixx_key.pub                # Public key injected during image build
```

---

## Multi-AZ Network Architecture (`instances/vpc.tf`)

This repository defines the reusable 12-subnet VPC architecture shared across the Clixx platform generations ([full networking case study](https://rclaye.github.io/networking.html)):

| Subnet Tier | Subnets (2 AZs) | Hosted Resources | Outbound Routing |
| :--- | :--- | :--- | :--- |
| **Public** | `2` | Network Load Balancer, Bastion host, NAT Gateways | Direct via Internet Gateway |
| **Private App** | `2` | ECS container instances (`t3.large` Auto Scaling Group) | Per-AZ NAT Gateway in same AZ |
| **Private DB** | `2` | Amazon RDS MySQL instance | Per-AZ NAT Gateway in same AZ |
| **Private Oracle / Java App / Java DB** | `6` | Isolated tiers for enterprise data and Java workloads | Per-AZ NAT Gateway in same AZ |

Private subnets associate with their availability zone's dedicated route table and NAT gateway via modulo indexing, ensuring an AZ failure never blackholes outbound traffic in healthy zones ([ADR-005](https://rclaye.github.io/docs/clixx/decisions.html#adr-005)).

---

## Evolution: Manual Local Build vs. Automated Pipeline

I first deployed the ECS stack manually from the CLI to understand every moving part before automating the image bake and cross-account deployment in Jenkins:

| Aspect | Phase 2: Local CLI Deployment | Phase 3: Automated Jenkins Pipeline |
| :--- | :--- | :--- |
| **Container Host AMI** | Dynamic lookup of latest AWS ECS-optimised AMI | Packer-baked custom AMI (`clixx-ami-<BUILD_NUMBER>`) |
| **Image Traceability** | None (changes whenever AWS publishes a new AMI) | Explicit `ecs_ami_id` variable passed from Packer to Terraform ([ADR-002](https://rclaye.github.io/docs/clixx/decisions.html#adr-002)) |
| **Terraform State** | Local `terraform.tfstate` | Remote S3 backend |
| **AWS Authentication** | Local AWS CLI profile | Jenkins automation account assumes IAM role into target account |
| **Teardown** | Manual CLI commands | Prompted approval gate scales ECS service to `0` and runs `terraform destroy` |

---

## Key Engineering Decisions & Trade-Offs

- **Bake the ECS host AMI with Packer and pass `ecs_ami_id` explicitly ([ADR-002](https://rclaye.github.io/docs/clixx/decisions.html#adr-002)):** Relying on a live data-source lookup for the ECS-optimised AMI caused unexpected instance replacements during unrelated `terraform plan` runs. Baking `clixx-ami-<BUILD_NUMBER>` with the CloudWatch Logs agent pre-installed makes every run deterministic while keeping the data-source lookup as a fallback for local testing.
- **Database restored from RDS snapshot ([ADR-001](https://rclaye.github.io/docs/clixx/decisions.html#adr-001)):** Compute and container instances are stateless; restoring RDS from `db_snapshot_identifier` brings the storefront back with all products and orders intact.
- **Cross-account execution:** Jenkins runs in a dedicated automation account and assumes a least-privilege role into the workload account; no static AWS keys live in Git.

---

## Operational Evidence

Silent screen recordings from **Jenkins build #68 (December 2025)** — covering the Packer AMI build stage (~4.5 min), Terraform apply (~18 min), `DEPLOYMENT SUCCESS` output, `clixx-app-service` running `2/2` healthy tasks behind the load balancer, and container entrypoint logs waiting for RDS and updating WordPress site URLs:

- **[Watch Recorded Run Clips on the ECS Case Study →](https://rclaye.github.io/ecs.html#evidence)**
- **[Full Platform Evidence Gallery →](https://rclaye.github.io/docs/clixx/evidence.html)**

---

## Runbook: Reproduce & Tear Down

### Prerequisites

- Clixx application image in Amazon ECR (built by the [Container Image Pipeline](https://rclaye.github.io/image-pipeline.html))
- RDS MySQL snapshot of the Clixx database (`db_snapshot_identifier`)
- S3 bucket for Terraform remote state (`instances/backend.tf`)
- Route 53 hosted zone and an `ISSUED` ACM certificate
- Cross-account IAM role in the target AWS account (`target_account_id`, `target_role_name`)
- Jenkins controller/agent with Packer (`/usr/bin/packer`) and the Terraform plugin
- `gitleaks` pre-commit hook installed locally (`pre-commit install`)

### 1. Configure Variables

```bash
cp instances/terraform.tfvars.example instances/terraform.tfvars
# Populate all REPLACE_ME placeholders (file is git-ignored).
# In images/image.pkr.hcl, set aws_accounts to the target account IDs that will launch the AMI.
```

### 2. Run the Pipeline (Jenkins or Local CLI)

**Option A — Via Jenkins Pipeline (Recommended):**
1. Upload `terraform.tfvars` as a Jenkins **Secret file** credential with ID `clixxx-tfvars`.
2. Create a Jenkins Pipeline job pointing at `images/Jenkinsfile`.
3. Click **Build Now**, enter your runner name, and select **Apply**.
4. Packer builds `clixx-ami-<BUILD_NUMBER>`, passes the AMI ID to `terraform plan` and `terraform apply`, and brings the ECS service online.

**Option B — Via Local CLI:**
```bash
# 1. Bake the custom ECS host AMI
cd images
packer init image.pkr.hcl
packer build -var "ami_name=clixx-ami-local" image.pkr.hcl   # copy the emitted AMI ID

# 2. Provision the ECS platform
cd ../instances
terraform init
terraform plan -var="ecs_ami_id=ami-0123456789abcdef0" -var-file=terraform.tfvars -out=tfplan
terraform apply tfplan
```

### 3. Verify Service Health

```bash
aws ecs describe-services \
  --cluster <CLUSTER_NAME> \
  --services <SERVICE_NAME> \
  --query 'services[0].{running:runningCount,desired:desiredCount,status:status}'

terraform output
```

### 4. Teardown & Cost Controls

> [!WARNING]
> **Billable AWS Resources:** This stack runs `t3.large` EC2 container instances, two NAT Gateways with Elastic IPs, a Network Load Balancer, and an RDS MySQL instance. Destroy the stack when testing is finished.

- **Via Jenkins:** Approve the post-deploy cleanup gate (scales the ECS service to `0` and runs `terraform destroy`), or trigger a new build with **Destroy** selected.
- **Via Local CLI:**
  ```bash
  aws ecs update-service --cluster <CLUSTER_NAME> --service <SERVICE_NAME> --desired-count 0
  cd instances && terraform destroy -var="ecs_ami_id=ami-0123456789abcdef0" -var-file=terraform.tfvars
  ```
- Deregister old `clixx-ami-*` AMIs and delete their backing EBS snapshots when no longer needed.

---

## Author

**Richard Claye** — Senior Cloud & Platform Engineer  
[Portfolio](https://rclaye.github.io/) · [LinkedIn](https://www.linkedin.com/in/richard-claye-293477445) · [GitHub](https://github.com/rclaye)
