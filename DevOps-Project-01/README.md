# Deploy Java Application on a 3-Tier Architecture — Running Locally on Floci

![AWS Architecture](https://imgur.com/b9iHwVc.png)

> [!IMPORTANT]
> This project was originally written for a real **AWS Free Tier** account. It now runs entirely
> against **[Floci](http://localhost:4500/console/aws)** — a local cloud emulator that speaks the
> AWS APIs on `http://localhost:4566` and ships a web console on `http://localhost:4500/console/aws`.
> **No AWS account, no credentials, no cost.** The architecture, the CLI commands, and the Terraform
> code stay the same — only the *endpoint* changes.
>
> Verified against **Floci 1.7.0** (`floci-always-free` edition), AWS CLI v2.33, Terraform 1.14.

## Table of Contents

1. [What Changes vs. the AWS Version](#what-changes-vs-the-aws-version)
2. [Quick Start](#quick-start)
3. [Naming Standard](#naming-standard)
4. [Passing Values Between Steps](#passing-values-between-steps)
5. [Project Overview](#project-overview)
6. [Architecture Overview](#architecture-overview)
7. [Pre-Requisites](#pre-requisites)
8. [Local CI Toolchain](#local-ci-toolchain)
9. [Floci Setup](#floci-setup)
10. [Infrastructure Setup](#infrastructure-setup)
   - [VPC and Networking](#vpc-and-networking)
   - [Security Configuration](#security-configuration)
   - [Database Layer](#database-layer)
11. [Application Setup](#application-setup)
    - [Build Environment](#build-environment)
    - [Application Deployment](#application-deployment)
    - [Load Balancing and Auto Scaling](#load-balancing-and-auto-scaling)
12. [Terraform Against Floci](#terraform-against-floci)
13. [CI/CD Pipeline](#cicd-pipeline)
14. [Monitoring and Maintenance](#monitoring-and-maintenance)
15. [State Snapshots](#state-snapshots)
16. [Limitations of the Local Environment](#limitations-of-the-local-environment)
17. [Security Best Practices](#security-best-practices)
18. [Troubleshooting Guide](#troubleshooting-guide)
19. [Cleanup](#cleanup)
20. [Contributing](#contributing)

---

![3-tier Architecture Diagram](https://imgur.com/3XF0tlJ.png)

---

# What Changes vs. the AWS Version

Everything you need to change to move this project off AWS Free Tier and onto Floci:

| # | Area | AWS Free Tier (before) | Floci (now) |
|---|------|------------------------|-------------|
| 1 | **Account** | AWS account + billing alerts | None. `floci aws start` |
| 2 | **Credentials** | `aws configure` with a real access key | Dummy values: `AWS_ACCESS_KEY_ID=test`, `AWS_SECRET_ACCESS_KEY=test` |
| 3 | **Endpoint** | `https://<service>.us-east-1.amazonaws.com` | `AWS_ENDPOINT_URL=http://localhost.floci.io:4566` on every `aws` call |
| 4 | **Console** | `https://console.aws.amazon.com` | `http://localhost:4500/console/aws` |
| 5 | **AMI ID** | Region-specific real AMI (`ami-0c02fb55956c7d316`) | Any AMI ID is accepted and backed by an `amazonlinux:2` container — the hardcoded ID in `modules/asg` needs no change |
| 6 | **EC2 access** | `ssh -i key.pem ec2-user@<public-ip>` | `docker exec -it floci-ec2-<instance-id> bash` (SSH keypairs are created but sshd is not served) |
| 7 | **RDS endpoint** | `xxx.cdgiiabcm6en.us-east-1.rds.amazonaws.com:3306` | Real MySQL 8.0 container — endpoint from `describe-db-instances` (e.g. `172.17.0.2:7001`) |
| 8 | **ALB DNS** | `my-alb-123.us-east-1.elb.amazonaws.com` | `my-alb-123.elb.localhost.floci.io:4566` |
| 9 | **ECR registry** | `<acct>.dkr.ecr.us-east-1.amazonaws.com` | `000000000000.dkr.ecr.us-east-1.localhost:5100` |
| 10 | **Terraform provider** | plain `provider "aws" {}` | provider with `endpoints {}` override + credential/validation skips |
| 11 | **Terraform backend** | `backend "s3"` in a real bucket | `backend "local"` (or an S3 backend inside Floci) |
| 12 | **Account ID** | your 12-digit account | always `000000000000` |
| 13 | **Cost control** | Free Tier limits, budget alarms, `terraform destroy` | Free. `floci aws restart` wipes all state |
| 14 | **Multi-AZ / failover** | Real standby, real failover | Accepted by the API, not physically emulated |
| 15 | **SonarCloud / JFrog** | External SaaS accounts, credentials committed in `settings.xml` | Local **SonarQube** (`:9000`) and **Nexus 3** (`:8081`) containers, credentials from env vars |

---

# Quick Start

Everything below is scripted. `make help` lists every target; each one is safe to run on its own,
and CI runs the same targets a human does.

```bash
make up          # start the Floci emulator
make ci-tools    # start local SonarQube + Nexus (replaces SonarCloud/JFrog)
make build       # compile the WAR
make infra       # terraform apply — creates the whole stack
make db          # create the application schema
make deploy      # run the application tier against the provisioned database
make verify      # smoke test: VPC, RDS, ASG capacity, ALB responds
make destroy     # tear it all down
```

The step-by-step CLI walkthrough further down does the same work by hand, so you can see every API
call. Both paths use the same naming standard and the same value hand-off.

### Layout

```
DevOps-Project-01/
├── Makefile                     every target CI runs, and you run locally
├── scripts/
│   ├── lib.sh                   naming prefix, Floci env, tag-based ID lookups
│   ├── tf-env.sh                terraform outputs -> shell exports (the CI hand-off)
│   ├── init-database.sh         schema creation, endpoint from terraform outputs
│   ├── deploy-app.sh            runs the app tier wired to the provisioned DB
│   └── verify.sh                smoke test used by both humans and CI
├── ci/
│   ├── docker-compose.ci.yml    local SonarQube + Nexus (replaces SonarCloud/JFrog)
│   └── github-actions.yml       example pipeline calling the make targets
├── infrastructure/
│   ├── main.tf                  naming locals + module wiring (AWS-ready)
│   ├── variables.tf             project_name, environment, extra_tags, ...
│   ├── outputs.tf               the contract every later step reads
│   ├── floci_override.tf        endpoints + local backend for Floci only
│   └── modules/                 vpc, security, alb, asg, rds, monitoring
└── Java-Login-App/              Spring Boot WAR
```

---

# Naming Standard

Every resource in this stack — from Terraform, from the CLI, and from the scripts — is named with
the same three segments:

```
<project>-<environment>-<component>[-<index>]

javaapp-dev-vpc                javaapp-dev-alb            javaapp-dev-db
javaapp-dev-public-subnet-1    javaapp-dev-app-sg         javaapp-dev-asg
```

| Segment | Source | Example |
|---------|--------|---------|
| `<project>` | `var.project_name` / `$PROJECT_NAME` | `javaapp` |
| `<environment>` | `var.environment` / `$ENVIRONMENT` | `dev`, `stage`, `prod` |
| `<component>` | the resource's role | `vpc`, `alb`, `db`, `asg`, `app-sg` |
| `<index>` | only for counted resources | `-1`, `-2` |

### Component suffixes

| Resource | Name | Resource | Name |
|----------|------|----------|------|
| VPC | `<prefix>-vpc` | ALB | `<prefix>-alb` |
| Internet gateway | `<prefix>-igw` | Target group | `<prefix>-tg` |
| Public subnet | `<prefix>-public-subnet-N` | Launch template | `<prefix>-lt` |
| Private subnet | `<prefix>-private-subnet-N` | Auto Scaling Group | `<prefix>-asg` |
| NAT gateway | `<prefix>-nat-N` | RDS instance | `<prefix>-db` |
| Route table | `<prefix>-public-rt`, `<prefix>-private-rt-N` | DB subnet group | `<prefix>-db-subnet-group` |
| Security groups | `<prefix>-alb-sg`, `<prefix>-app-sg`, `<prefix>-db-sg`, `<prefix>-bastion-sg` | Key pair | `<prefix>-key` |

### How it is enforced

- **Terraform** — the root module builds `local.name_prefix = "${var.project_name}-${var.environment}"`
  once and passes it down. Modules never build names themselves; they receive `name_prefix` and
  append only their component suffix. `project_name` and `environment` are validated by the
  variable blocks, so a typo fails at plan time rather than creating a stray resource.
- **Tags** — the root also builds `local.common_tags` (`Project`, `Environment`, `Stack`,
  `ManagedBy`, plus anything in `var.extra_tags`) and every module merges it into every resource.
  The `Name` tag always equals the resource's own name.
- **Shell** — `scripts/lib.sh` derives the identical prefix from `$PROJECT_NAME`/`$ENVIRONMENT`, so
  the CLI walkthrough and the scripts look up exactly what Terraform created.

Because the prefix carries the environment, `ENVIRONMENT=stage make infra` builds a second,
non-colliding copy of the whole stack.

---

# Passing Values Between Steps

The original walkthrough had you paste `vpc-xxx`, `subnet-xxx` and an RDS hostname from one command
into the next. That breaks the moment anything is recreated — and on Floci the RDS port changes on
every restart. This project uses two mechanisms instead, and no step ever hardcodes an ID.

### 1. Terraform outputs — the contract for everything after `apply`

`infrastructure/outputs.tf` publishes exactly what later steps need:

```bash
terraform -chdir=infrastructure output          # human-readable
terraform -chdir=infrastructure output -raw rds_jdbc_url
# jdbc:mysql://172.17.0.2:7001/javaapp
```

| Output | Consumed by |
|--------|-------------|
| `name_prefix`, `project_name`, `environment` | every script, for lookups and labels |
| `vpc_id`, `public_subnet_ids`, `private_subnet_ids` | anything attached to the network |
| `alb_security_group_id`, `app_security_group_id`, `db_security_group_id` | instances, ALB, RDS |
| `alb_dns_name`, `alb_url`, `target_group_arn` | smoke tests, Nginx upstream, target registration |
| `asg_name`, `launch_template_id` | scaling operations |
| `rds_host`, `rds_port`, `rds_db_name`, `rds_jdbc_url` | schema creation, app configuration |
| `application_log_group` | log shipping and queries |

`scripts/tf-env.sh` turns all of them into shell exports — the single hand-off point:

```bash
eval "$(./scripts/tf-env.sh)"     # interactive shell
echo "$TF_ALB_URL"                # http://javaapp-dev-alb-xxxx.elb.localhost.floci.io:4566

./scripts/tf-env.sh >> "$GITHUB_ENV"   # CI: same values, available to every later step
```

### 2. Name-tag lookups — for the CLI path, before Terraform exists

When you are following the manual walkthrough there is no state file, so `scripts/lib.sh` resolves
IDs from the naming standard instead of from a previous command's output:

```bash
source scripts/lib.sh

VPC_ID=$(vpc_id)                 # by tag:Name = javaapp-dev-vpc
PUB_SUBNETS=$(subnet_ids public) # by tag:Name = javaapp-dev-public-subnet-*
APP_SG=$(sg_id app)              # by group-name = javaapp-dev-app-sg
DB_HOST=$(db_host)               # from describe-db-instances
```

Each helper fails loudly (`not found: security group javaapp-dev-app-sg`) instead of silently
passing `None` into the next command — which is what an unset shell variable does.

### Rules this enforces

1. **A resource ID is never typed twice.** It is either a Terraform output or a tag lookup.
2. **Any step can be re-run on its own.** Nothing depends on a variable set earlier in your shell.
3. **CI and local runs execute the same code.** `make verify` is the same script in both.
4. **Endpoints that change are always read fresh** — especially the RDS host and port.

---

# Project Overview

## Introduction

This project deploys a production-shaped Java web application (Spring Boot WAR, `Java-Login-App/`)
across a 3-tier architecture — web, application, and data — using the **exact AWS APIs and Terraform
resources you would use in production**, but executed against a local Floci emulator. You get the
full muscle memory of VPCs, security groups, RDS, ALBs, target groups, launch templates, and Auto
Scaling Groups without a cloud bill.

### Key Features

- **Same APIs**: identical `aws` CLI verbs and Terraform resources as real AWS
- **Real data tier**: Floci backs RDS with an actual MySQL 8.0 container you can connect to
- **Real compute**: EC2 instances are real containers (Amazon Linux 2) you can exec into
- **Real load balancing**: ALB target health checks actually probe your targets
- **Repeatable**: snapshot and restore the whole "cloud" in seconds
- **Zero cost**: nothing leaves your machine

## Architecture Overview

### Infrastructure Components

1. **Presentation Tier (Frontend)**
   - Nginx web containers behind an Application Load Balancer
   - ALB reachable on `http://<lb-dns>.elb.localhost.floci.io:4566`
   - CloudFront distribution (control-plane emulation; no real edge caching)

2. **Application Tier (Backend)**
   - Tomcat / Spring Boot WAR in an Auto Scaling Group
   - Internal target group on port 8080
   - Session store in ElastiCache (create via `create-replication-group` for Redis)

3. **Data Tier**
   - RDS MySQL — a genuine MySQL 8.0.36 container managed by Floci
   - `describe-db-instances` returns a live, connectable endpoint
   - Multi-AZ and read replicas are accepted at the API level

### Network Architecture

- **VPC Design**
  - Two VPCs (`192.168.0.0/16` and `172.32.0.0/16`)
  - Public and private subnets across `us-east-1a` / `us-east-1b`
  - Transit Gateway for inter-VPC communication (API-level; packets are not actually routed)

---

# Pre-Requisites

## Required Tools

### 1. Docker

Floci runs as containers and launches containers for RDS/EC2/ECR, so Docker (or Docker Desktop with
WSL2 integration) must be running.

```bash
docker version
docker compose version
```

### 2. Floci CLI

```bash
floci --version
floci aws --help
```

### 3. AWS CLI v2

The CLI itself is unchanged — only the endpoint and credentials differ.

```bash
# For Linux
curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"
unzip awscliv2.zip
sudo ./aws/install

# For macOS
brew install awscli

aws --version   # aws-cli/2.x
```

> Do **not** run `aws configure` with real keys. Floci accepts any credentials — see
> [Floci Setup](#floci-setup).

### 4. Terraform

```bash
terraform version   # >= 1.0.0
```

### 5. Build Tooling

JDK 11 and Maven, either installed on the host or run through a container:

```bash
docker run --rm -v "$PWD":/app -w /app maven:3.9-eclipse-temurin-11 mvn -v
```

### 6. Local CI Tooling

No SaaS accounts. `make ci-tools` starts SonarQube and Nexus locally — see
[Local CI Toolchain](#local-ci-toolchain).

---

# Local CI Toolchain

The project used to require a **SonarCloud** account and a **JFrog Artifactory** cloud
subscription, with the JFrog credentials committed into `Java-Login-App/settings.xml`. Both are
replaced by containers that need no account, no licence, and no internet-facing endpoint:

| Was | Now | URL |
|-----|-----|-----|
| SonarCloud (`sonarcloud.io`) | SonarQube Community | <http://localhost:9000> |
| JFrog Cloud (`*.jfrog.io/artifactory`) | Sonatype Nexus 3 | <http://localhost:8081> |

### 1. Start them

```bash
make ci-tools          # docker compose -f ci/docker-compose.ci.yml up -d
```

SonarQube takes ~1 minute to become healthy; Nexus ~2 minutes. Both have health checks, so
`docker compose ps` tells you when they are ready.

### 2. First-run setup

```bash
# SonarQube: log in at http://localhost:9000 with admin/admin, change the password,
# then create a token under My Account -> Security.
export SONAR_HOST_URL=http://localhost:9000
export SONAR_TOKEN=<the token you just created>

# Nexus: the initial admin password is generated inside the container.
docker exec javaapp-nexus cat /nexus-data/admin.password
export NEXUS_URL=http://localhost:8081
export NEXUS_USER=admin
export NEXUS_PASSWORD=<that password, or the one you set on first login>
```

`maven-releases` and `maven-snapshots` exist in a default Nexus install — nothing to create.

### 3. Use them

```bash
make quality      # mvn sonar:sonar against localhost:9000
make publish      # mvn deploy to the local Nexus
```

### What changed in the Maven files

- **`Java-Login-App/settings.xml`** — the JFrog repositories and the hardcoded
  `prdevop26@gmail.com` / password pair are gone. Server credentials now come from
  `${env.NEXUS_USER}` / `${env.NEXUS_PASSWORD}`. The Nexus proxy for *resolving* dependencies is an
  opt-in profile (`mvn -Pnexus-mirror ...`), so builds still work when Nexus is not running.
- **`Java-Login-App/pom.xml`** — `distributionManagement` points at `${nexus.url}` releases and
  snapshots repositories, and the `sonar-maven-plugin` is declared with `sonar.host.url` and
  `sonar.projectKey` properties.

> If you ever pushed the old `settings.xml` to a public remote, treat that JFrog password as
> compromised and rotate it — it is still in the git history.

---

# Floci Setup

### 1. Start the AWS emulator

```bash
floci aws start
floci aws wait          # block until ready
floci aws status
```

Expected:

```
Floci AWS Status
  Container:  floci  running
  Endpoint:   http://localhost:4566
  Reachable:  yes
  Version:    1.7.0
  Edition:    floci-always-free
```

### 2. Export the environment

```bash
eval $(floci aws env)
```

which sets:

```bash
export AWS_ENDPOINT_URL=http://localhost.floci.io:4566
export AWS_ACCESS_KEY_ID=test
export AWS_SECRET_ACCESS_KEY=test
export AWS_DEFAULT_REGION=us-east-1
```

With `AWS_ENDPOINT_URL` exported, **every `aws` command in this README works unmodified**. If you
prefer not to export it globally, add `--endpoint-url http://localhost.floci.io:4566` to each call,
or define a helper:

```bash
alias awslocal='aws --endpoint-url=http://localhost.floci.io:4566'
```

### 3. Confirm the services you need are up

```bash
floci aws services
curl -s http://localhost:4566/_floci/health | jq '.services | {ec2, rds, elasticloadbalancing, autoscaling, elasticache, logs, monitoring, secretsmanager}'
```

### 4. Open the console

<http://localhost:4500/console/aws>

---

# Infrastructure Setup

Two paths, same result. `make infra` does all of this with Terraform; the commands below do it by
hand so you can see each API call. Both name resources identically and both resolve IDs through
lookups rather than copy-paste.

Start every manual session by loading the helpers — they set the Floci endpoint, the naming prefix,
and the lookup functions:

```bash
cd DevOps-Project-01
source scripts/lib.sh

echo "$NAME_PREFIX"     # javaapp-dev   (override with PROJECT_NAME= / ENVIRONMENT=)
```

## VPC and Networking

### 0. The address plan — which subnet belongs to which VPC

This project uses **one VPC**. Every subnet, gateway, security group, RDS subnet group and ALB below
lives inside that single VPC, and every subnet CIDR is carved out of the VPC CIDR:

| Resource | Name tag | CIDR | AZ | Parent VPC |
|---|---|---|---|---|
| VPC | `javaapp-dev-vpc` | `192.168.0.0/16` | — | — |
| Public subnet 1 | `javaapp-dev-public-subnet-1` | `192.168.1.0/24` | `us-east-1a` | `javaapp-dev-vpc` |
| Public subnet 2 | `javaapp-dev-public-subnet-2` | `192.168.2.0/24` | `us-east-1b` | `javaapp-dev-vpc` |
| Private subnet 1 | `javaapp-dev-private-subnet-1` | `192.168.3.0/24` | `us-east-1a` | `javaapp-dev-vpc` |
| Private subnet 2 | `javaapp-dev-private-subnet-2` | `192.168.4.0/24` | `us-east-1b` | `javaapp-dev-vpc` |

Two rules that the rest of this section depends on:

1. **A subnet is only ever attached to a VPC through the `--vpc-id` flag on `create-subnet`.** There
   is no implicit or default association — if you omit it, the call fails; if you pass the wrong ID,
   the subnet is silently created in the wrong VPC and the ALB and RDS steps later fail with
   confusing "subnets are not in the same VPC" errors.
2. **A subnet CIDR must be a subset of its VPC CIDR.** `192.168.1.0/24` is valid inside a
   `192.168.0.0/16` VPC. The same CIDR inside a `172.32.0.0/16` VPC is rejected with
   `InvalidSubnet.Range`. If you create a second VPC on a different CIDR, its subnets must be carved
   from *that* VPC's range.

The same values are in Terraform (`infrastructure/variables.tf`: `vpc_cidr`, `public_subnets`,
`private_subnets`, `availability_zones`), so both paths produce the identical layout.

### 1. VPC Creation

Tag the VPC with its standard name — every later lookup finds it by that tag, so no ID needs to be
remembered.

```bash
aws ec2 create-vpc \
    --cidr-block 192.168.0.0/16 \
    --tag-specifications "ResourceType=vpc,Tags=[\
{Key=Name,Value=${NAME_PREFIX}-vpc},\
{Key=Project,Value=${PROJECT_NAME}},\
{Key=Environment,Value=${ENVIRONMENT}}]"
```

The response contains `Vpc.VpcId` (for example `vpc-ecb194e7`). **Do not copy that ID into the next
command by hand** — the `Name` tag you just set is what `vpc_id` resolves, so the ID stays out of
your shell history:

```bash
vpc_id          # vpc-ecb194e7   (looks up tag:Name = javaapp-dev-vpc)
```

> **If you already created VPCs by hand** — for instance a `PrimaryVPC` on `192.168.0.0/16` and a
> `SecondaryVPC` on `172.32.0.0/16` while experimenting — note that `vpc_id` finds **only** the VPC
> tagged `javaapp-dev-vpc`. Those extra VPCs are not wired into anything and their CIDRs may collide
> with this project's range. List what exists and delete the strays (a VPC only deletes once its
> subnets and gateways are gone):
>
> ```bash
> aws ec2 describe-vpcs \
>     --query 'Vpcs[].{VPC:VpcId,CIDR:CidrBlock,Name:Tags[?Key==`Name`]|[0].Value}' --output table
>
> aws ec2 delete-vpc --vpc-id vpc-ddc968f8       # e.g. the unused SecondaryVPC
> ```

### 2. Subnet Configuration

Every subnet below is created **inside the VPC resolved on the first line** — `$VPC_ID` is passed to
each `create-subnet` call via `--vpc-id`, which is the association itself. An ALB additionally
requires two subnets in **two different AZs**, in the same VPC as the ALB — Floci enforces that
validation.

```bash
VPC_ID=$(vpc_id)        # tag lookup, not a pasted vpc-xxxxxxxx
                        # -> the one VPC every subnet below is attached to

create_subnet() {       # create_subnet <public|private> <index> <cidr> <az>
  # --vpc-id is the association: it puts this subnet in the project VPC, and the
  # CIDR passed as $3 must fall inside that VPC's 192.168.0.0/16 range.
  aws ec2 create-subnet \
    --vpc-id "$VPC_ID" \
    --cidr-block "$3" --availability-zone "$4" \
    --tag-specifications "ResourceType=subnet,Tags=[\
{Key=Name,Value=${NAME_PREFIX}-$1-subnet-$2},\
{Key=Tier,Value=$1},\
{Key=Project,Value=${PROJECT_NAME}},\
{Key=Environment,Value=${ENVIRONMENT}}]" \
    --query 'Subnet.SubnetId' --output text
}

# tier     idx  CIDR (inside 192.168.0.0/16)  AZ           purpose
create_subnet public  1 192.168.1.0/24 us-east-1a   # ALB + NAT gateway
create_subnet public  2 192.168.2.0/24 us-east-1b   # ALB second AZ (required)
create_subnet private 1 192.168.3.0/24 us-east-1a   # app instances + RDS
create_subnet private 2 192.168.4.0/24 us-east-1b   # app instances + RDS second AZ
```

Confirm all four landed in the right VPC before moving on — this one command catches a wrong
`--vpc-id` immediately, instead of at the ALB step twenty minutes later:

```bash
aws ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC_ID" \
    --query 'sort_by(Subnets,&CidrBlock)[].{Subnet:SubnetId,CIDR:CidrBlock,AZ:AvailabilityZone,VPC:VpcId,Name:Tags[?Key==`Name`]|[0].Value}' \
    --output table
```

Expect exactly four rows, all showing the same `VPC` value as `$VPC_ID`. If a subnet is missing, it
was created in a different VPC — delete it (`aws ec2 delete-subnet --subnet-id subnet-xxx`) and
re-run that one `create_subnet` line.

Later steps ask for them by name rather than holding on to the returned IDs:

```bash
subnet_ids public          # subnet-aaa subnet-bbb   (both in javaapp-dev-vpc)
subnet_id  private 1       # subnet-ccc
```

### 3. Gateway Setup

The IGW attaches to the VPC; the NAT gateway sits **in a public subnet of that same VPC** and gives
the private subnets their outbound path.

```bash
IGW_ID=$(aws ec2 create-internet-gateway \
    --tag-specifications "ResourceType=internet-gateway,Tags=[{Key=Name,Value=${NAME_PREFIX}-igw}]" \
    --query 'InternetGateway.InternetGatewayId' --output text)

# Attach the IGW to the project VPC — an IGW belongs to exactly one VPC at a time
aws ec2 attach-internet-gateway --vpc-id "$(vpc_id)" --internet-gateway-id "$IGW_ID"

EIP_ID=$(aws ec2 allocate-address --domain vpc --query AllocationId --output text)

# The NAT gateway lives in public subnet 1 (192.168.1.0/24, us-east-1a) of that VPC
aws ec2 create-nat-gateway \
    --subnet-id "$(subnet_id public 1)" \
    --allocation-id "$EIP_ID" \
    --tag-specifications "ResourceType=natgateway,Tags=[{Key=Name,Value=${NAME_PREFIX}-nat-1}]"
```

> **Floci note:** IGWs, NAT gateways, route tables and Transit Gateways are recorded as resources so
> your Terraform and scripts run end-to-end, but Floci does not enforce packet-level routing between
> them. Containers reach the network through the Docker bridge regardless of subnet placement.


## Security Configuration

### 1. Security Groups

One group per tier, each named to the standard so `sg_id <tier>` can find it later.

```bash
create_sg() {          # create_sg <tier> <description>
  aws ec2 create-security-group \
    --group-name "${NAME_PREFIX}-$1-sg" \
    --description "$2" \
    --vpc-id "$(vpc_id)" \
    --tag-specifications "ResourceType=security-group,Tags=[\
{Key=Name,Value=${NAME_PREFIX}-$1-sg},\
{Key=Tier,Value=$1},\
{Key=Project,Value=${PROJECT_NAME}},\
{Key=Environment,Value=${ENVIRONMENT}}]" \
    --query GroupId --output text
}

create_sg alb "Load balancer tier"   >/dev/null
create_sg app "Application tier"     >/dev/null
create_sg db  "Database tier"        >/dev/null

# Rules reference the groups by name lookup, never by a pasted sg-xxxxxxxx
aws ec2 authorize-security-group-ingress --group-id "$(sg_id alb)" --protocol tcp --port 80  --cidr 0.0.0.0/0
aws ec2 authorize-security-group-ingress --group-id "$(sg_id alb)" --protocol tcp --port 443 --cidr 0.0.0.0/0
aws ec2 authorize-security-group-ingress --group-id "$(sg_id app)" --protocol tcp --port 8080 \
    --source-group "$(sg_id alb)"
aws ec2 authorize-security-group-ingress --group-id "$(sg_id db)"  --protocol tcp --port 3306 \
    --source-group "$(sg_id app)"
```

> **Floci note:** security group rules are stored and returned by `describe-security-groups`, but
> they are **not enforced** as a packet filter. Treat them as configuration you are practising, not
> as a control that will block traffic locally.

### 2. IAM Roles and Policies

IAM works as a resource store; the account ID is always `000000000000`.

```bash
aws iam create-role --role-name "${NAME_PREFIX}-app-role" \
    --assume-role-policy-document '{
      "Version":"2012-10-17",
      "Statement":[{"Effect":"Allow","Principal":{"Service":"ec2.amazonaws.com"},"Action":"sts:AssumeRole"}]}'

aws iam put-role-policy --role-name "${NAME_PREFIX}-app-role" --policy-name s3-access \
    --policy-document '{
      "Version": "2012-10-17",
      "Statement": [{
        "Effect": "Allow",
        "Action": ["s3:GetObject","s3:PutObject"],
        "Resource": "arn:aws:s3:::your-bucket/*"
      }]}'
```

> **Floci note:** IAM policy *enforcement* is off by default in the community edition — a denied
> policy will not actually block a call. Write policies correctly anyway; that is the skill being
> practised.

## Database Layer

### 1. RDS Instance Creation

Floci starts a **real MySQL 8.0.36 container** for this instance.

The database belongs in the **private** subnets of the project VPC, so it is placed through a DB
subnet group rather than a `--vpc-id` flag — that group is what ties the instance to the VPC. Both
subnets must be in the same VPC and in different AZs:

```bash
aws rds create-db-subnet-group \
    --db-subnet-group-name "${NAME_PREFIX}-db-subnet-group" \
    --db-subnet-group-description "Private subnets of ${NAME_PREFIX}-vpc" \
    --subnet-ids $(subnet_ids private)      # javaapp-dev-private-subnet-1 and -2
```

```bash
aws rds create-db-instance \
    --db-instance-identifier "${NAME_PREFIX}-db" \
    --db-subnet-group-name "${NAME_PREFIX}-db-subnet-group" \
    --vpc-security-group-ids "$(sg_id db)" \
    --db-instance-class db.t3.micro \
    --engine mysql \
    --master-username "${DB_USER:-admin}" \
    --master-user-password "${DB_PASSWORD:?export DB_PASSWORD first}" \
    --allocated-storage 20 \
    --db-name "${PROJECT_NAME}" \
    --tags "Key=Name,Value=${NAME_PREFIX}-db" "Key=Project,Value=${PROJECT_NAME}" \
           "Key=Environment,Value=${ENVIRONMENT}"

aws rds wait db-instance-available --db-instance-identifier "${NAME_PREFIX}-db"
```

### 2. Get the real endpoint

```bash
aws rds describe-db-instances --db-instance-identifier "${NAME_PREFIX}-db" \
  --query 'DBInstances[0].Endpoint'
```

```json
{ "Address": "172.17.0.2", "Port": 7001 }
```

That address is the Docker bridge IP of the Floci container and the port is assigned per instance —
**always read it from `describe-db-instances`, never hardcode it.** It changes when you recreate the
instance or restart Floci. That is exactly why the helpers exist:

```bash
db_host; db_port                              # CLI path — from the DB identifier
tf_out rds_host; tf_out rds_port              # Terraform path — from the state outputs
terraform -chdir=infrastructure output -raw rds_jdbc_url
```

### 3. Database Initialization

`make db` runs `scripts/init-database.sh`, which reads the endpoint from the Terraform outputs. By
hand, it is the same SQL against the same lookup:

```bash
# From the host (a MySQL client via Docker, so nothing extra to install)
docker run --rm -i mysql:8.0 mysql -h "$(db_host)" -P "$(db_port)" \
  -u "${DB_USER:-admin}" -p"${DB_PASSWORD}" <<'SQL'
CREATE DATABASE IF NOT EXISTS javaapp;
USE javaapp;

CREATE TABLE IF NOT EXISTS users (
    id INT AUTO_INCREMENT PRIMARY KEY,
    username VARCHAR(50) NOT NULL UNIQUE,
    password VARCHAR(255) NOT NULL,
    email VARCHAR(100) NOT NULL UNIQUE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX idx_username ON users(username);
CREATE INDEX idx_email ON users(email);
SQL
```

### 4. Store the credentials in Secrets Manager

```bash
aws secretsmanager create-secret --name "${NAME_PREFIX}/db" \
    --secret-string "{\"username\":\"${DB_USER:-admin}\",\"password\":\"${DB_PASSWORD}\",\"host\":\"$(db_host)\",\"port\":$(db_port)}"

aws secretsmanager get-secret-value --secret-id "${NAME_PREFIX}/db" --query SecretString --output text
```

---

# Application Setup

## Build Environment

### 1. Maven Configuration

`Java-Login-App/pom.xml` builds a WAR (`dptweb-1.0.war`) on Spring Boot 2.7.18 / Java 11. No changes
are needed for Floci.

### 2. Point the app at the Floci RDS instance

Edit `Java-Login-App/src/main/resources/application.properties` — replace the old AWS RDS hostname
with the endpoint Floci gave you:

This change is **already applied** in this repo — the old hardcoded
`ed-web-db.cdgiiabcm6en.us-east-1.rds.amazonaws.com:3306` endpoint is gone:

```properties
spring.mvc.view.prefix=/pages/
spring.mvc.view.suffix=.jsp

# Database connection.
# Floci (local): read the endpoint from the emulator, it is assigned per instance.
# AWS: set DB_HOST to the RDS endpoint and DB_PORT to 3306.
spring.datasource.url = jdbc:mysql://${DB_HOST:172.17.0.2}:${DB_PORT:7001}/${DB_NAME:javaapp}?useSSL=false&allowPublicKeyRetrieval=true

spring.datasource.username = ${DB_USER:admin}
spring.datasource.password = ${DB_PASSWORD:Admin123}
```

Placeholders keep the endpoint out of source control, let you inject whatever Floci reports at run
time, and work unchanged against real AWS. Export the values before starting the app:

```bash
eval "$(./scripts/tf-env.sh)"           # after terraform apply
export DB_HOST="$TF_RDS_HOST" DB_PORT="$TF_RDS_PORT" DB_NAME="$TF_RDS_DB_NAME"

# CLI-only path (no Terraform state):
source scripts/lib.sh
export DB_HOST="$(db_host)" DB_PORT="$(db_port)"
```

> `useSSL=false` is required because the Floci RDS proxy does not terminate TLS. Drop it when
> pointing at a real RDS instance.

### 3. Build, Analyse, Publish

All three run Maven inside a container, so no JDK or Maven install is required:

```bash
make build      # mvn clean package -DskipTests  ->  Java-Login-App/target/dptweb-1.0.war
make test       # mvn test
make quality    # mvn sonar:sonar  -> local SonarQube on :9000
make publish    # mvn deploy       -> local Nexus on :8081
```

`make quality` and `make publish` need the local toolchain running (`make ci-tools`) and the
`SONAR_TOKEN` / `NEXUS_USER` / `NEXUS_PASSWORD` environment variables set — see
[Local CI Toolchain](#local-ci-toolchain).

## Application Deployment

### 1. Launch the application tier

EC2 instances in Floci are real containers, so you can launch them and inspect them:

```bash
aws ec2 create-key-pair --key-name "${NAME_PREFIX}-key" --query KeyMaterial --output text > "${NAME_PREFIX}-key.pem"
chmod 400 "${NAME_PREFIX}-key.pem"      # `make keypair` does this idempotently

INSTANCE_ID=$(aws ec2 run-instances \
    --image-id ami-0abcdef1234567890 \
    --instance-type t3.micro \
    --key-name "${NAME_PREFIX}-key" \
    --count 1 \
    --query 'Instances[0].InstanceId' --output text)

aws ec2 describe-instances --instance-ids $INSTANCE_ID \
    --query 'Reservations[].Instances[].{id:InstanceId,state:State.Name,ip:PrivateIpAddress}'
```

> **Getting a shell — this is the biggest change from AWS.** The instance is the container
> `floci-ec2-<instance-id>` (Amazon Linux 2, `yum` available, **no systemd**, no sshd served on the
> mapped port). Use Docker instead of SSH:
>
> ```bash
> docker exec -it floci-ec2-$INSTANCE_ID bash
> ```
>
> Because there is no systemd, the `tomcat.service` / `nginx.service` unit-file approach from the
> AWS version does not apply. Start processes in the foreground, or — recommended below — run the
> tiers as their own containers.

### 2. Recommended: run the tiers as containers

This keeps the emulated ASG/ALB resources for the AWS practice while giving you a genuinely running
app.

```bash
make deploy      # scripts/deploy-app.sh
```

The script takes every connection detail from the Terraform outputs, so there is nothing to paste:

```bash
docker run -d --name "${NAME_PREFIX}-app" \
  -p 8080:8080 \
  -e DB_HOST="$(tf_out rds_host)" \
  -e DB_PORT="$(tf_out rds_port)" \
  -e DB_NAME="$(tf_out rds_db_name)" \
  -e DB_USER="$DB_USER" -e DB_PASSWORD="$DB_PASSWORD" \
  -v "$PWD/Java-Login-App/target/dptweb-1.0.war":/usr/local/tomcat/webapps/ROOT.war \
  tomcat:9-jdk11
```

### 3. Nginx Configuration (presentation tier)

Point the upstream at the local app tier instead of an `*.elb.amazonaws.com` hostname:

```nginx
# nginx/app.conf
upstream backend {
    server javaapp-dev-app:8080;      # container name follows the naming standard
}

server {
    listen 80;
    server_name localhost;

    location / {
        proxy_pass http://backend;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
    }
}
```

```bash
docker run -d --name javaapp-dev-web -p 8081:80 \
  --link javaapp-dev-app \
  -v "$PWD/nginx/app.conf":/etc/nginx/conf.d/default.conf \
  nginx:alpine
```

### 4. Push images to the local ECR

Floci runs a registry on `localhost:5100` — no `aws ecr get-login-password` dance needed.

```bash
aws ecr create-repository --repository-name "${PROJECT_NAME}" \
  --query 'repository.repositoryUri' --output text
# 000000000000.dkr.ecr.us-east-1.localhost:5100/javaapp

docker tag javaapp:latest localhost:5100/javaapp:latest
docker push localhost:5100/javaapp:latest
```

## Load Balancing and Auto Scaling

### 1. Load Balancer and Target Group

The ALB has no `--vpc-id` flag: it derives its VPC from the subnets you give it. Those must be the
two **public** subnets of the project VPC, in two AZs — and the target group's `--vpc-id` must be
that same VPC, or registration fails.

```bash
# Subnets -> javaapp-dev-public-subnet-1 (us-east-1a) + -2 (us-east-1b), both in javaapp-dev-vpc
aws elbv2 create-load-balancer \
    --name "${NAME_PREFIX}-alb" \
    --subnets $(subnet_ids public) \
    --security-groups "$(sg_id alb)" \
    --tags "Key=Name,Value=${NAME_PREFIX}-alb" "Key=Project,Value=${PROJECT_NAME}" \
    --query 'LoadBalancers[0].LoadBalancerArn' --output text

# Same VPC as the subnets above — targets can only be registered from within it
aws elbv2 create-target-group \
    --name "${NAME_PREFIX}-tg" --protocol HTTP --port 8080 \
    --vpc-id "$(vpc_id)" \
    --query 'TargetGroups[0].TargetGroupArn' --output text

aws elbv2 create-listener \
    --load-balancer-arn "$(aws elbv2 describe-load-balancers --names "${NAME_PREFIX}-alb" \
        --query 'LoadBalancers[0].LoadBalancerArn' --output text)" \
    --protocol HTTP --port 80 \
    --default-actions "Type=forward,TargetGroupArn=$(target_group_arn)"
```

Note that no ARN is stored in a variable: `alb_dns` and `target_group_arn` re-resolve them from the
standard names whenever a later command needs them.

Reach the load balancer through the Floci edge port:

```bash
curl -i "http://$(alb_dns):4566/"
```

`*.elb.localhost.floci.io` resolves to loopback, so no `/etc/hosts` entry is required. With
Terraform, the same URL is simply an output: `terraform -chdir=infrastructure output -raw alb_url`.

### 2. Launch Template

```bash
aws ec2 create-launch-template \
    --launch-template-name "${NAME_PREFIX}-lt" \
    --version-description v1 \
    --launch-template-data "{
        \"ImageId\": \"ami-0abcdef1234567890\",
        \"InstanceType\": \"t3.micro\",
        \"SecurityGroupIds\": [\"$(sg_id app)\"]
    }"
```

> User-data scripts are stored but not executed inside the emulated instances — install steps that
> the AWS version put in user data belong in your container image locally.

### 3. Auto Scaling Group

```bash
aws autoscaling create-auto-scaling-group \
    --auto-scaling-group-name "${NAME_PREFIX}-asg" \
    --launch-template "LaunchTemplateName=${NAME_PREFIX}-lt,Version=\$Latest" \
    --min-size 2 --max-size 6 --desired-capacity 2 \
    --vpc-zone-identifier "$(subnet_ids private | tr ' ' ',')" \
    --target-group-arns "$(target_group_arn)" \
    --health-check-type ELB \
    --health-check-grace-period 300 \
    --tags "Key=Name,Value=${NAME_PREFIX}-web-instance,PropagateAtLaunch=true" \
           "Key=Project,Value=${PROJECT_NAME},PropagateAtLaunch=true" \
           "Key=Environment,Value=${ENVIRONMENT},PropagateAtLaunch=true"

aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "${NAME_PREFIX}-asg" \
    --query 'AutoScalingGroups[].{name:AutoScalingGroupName,desired:DesiredCapacity,instances:length(Instances)}'
```

Floci really launches one container per desired instance and the target group really probes them:

```bash
aws elbv2 describe-target-health --target-group-arn "$(target_group_arn)"
```

An `unhealthy / Target.FailedHealthChecks` result means nothing is listening on port 8080 inside the
instance container — the same signal you would get in AWS. `make verify` checks all of this in one
command.

---

# Terraform Against Floci

The `infrastructure/` Terraform needs two changes: **endpoint overrides** and a **local backend**.

### 1. Add a provider override

Create `infrastructure/floci_override.tf` (Terraform merges `*_override.tf` over the base config, so
`main.tf` stays AWS-ready):

```hcl
provider "aws" {
  region                      = "us-east-1"
  access_key                  = "test"
  secret_key                  = "test"

  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_requesting_account_id  = true
  s3_use_path_style           = true

  endpoints {
    ec2              = "http://localhost.floci.io:4566"
    elbv2            = "http://localhost.floci.io:4566"
    autoscaling      = "http://localhost.floci.io:4566"
    rds              = "http://localhost.floci.io:4566"
    iam              = "http://localhost.floci.io:4566"
    sts              = "http://localhost.floci.io:4566"
    s3               = "http://localhost.floci.io:4566"
    cloudwatch       = "http://localhost.floci.io:4566"
    logs             = "http://localhost.floci.io:4566"
    secretsmanager   = "http://localhost.floci.io:4566"
    elasticache      = "http://localhost.floci.io:4566"
    cloudfront       = "http://localhost.floci.io:4566"
    route53          = "http://localhost.floci.io:4566"
    kms              = "http://localhost.floci.io:4566"
    ecr              = "http://localhost.floci.io:4566"
  }
}

terraform {
  backend "local" {
    path = "terraform.tfstate"
  }
}
```

### 2. Or set the endpoint by environment variable

The AWS provider also honours `AWS_ENDPOINT_URL`, so `eval $(floci aws env)` alone covers most
resources — the explicit `endpoints` block is the reliable belt-and-braces version.

### 3. Variables

```hcl
# infrastructure/terraform.tfvars
project_name         = "javaapp"     # first segment of every resource name
environment          = "dev"         # second segment; validated against dev|stage|prod
aws_region           = "us-east-1"
vpc_cidr             = "192.168.0.0/16"
db_name              = "javaapp"
db_username          = "admin"
db_password          = "Admin123"
key_name             = "javaapp-dev-key"
instance_type        = "t3.micro"
asg_min_size         = 1
asg_max_size         = 3
asg_desired_capacity = 2

extra_tags = {
  Owner = "platform-team"            # merged into the standard tags on every resource
}
```

`project_name` and `environment` are the only two inputs that affect naming — everything else is
derived. See [Naming Standard](#naming-standard).

### 4. Apply

```bash
cd infrastructure
eval $(floci aws env)
terraform init
terraform plan    # 37 resources to add
terraform apply -var db_username=admin -var db_password=Admin123 -var key_name=javaapp-dev-key
```

Expect roughly 4–5 minutes: Floci provisions a real MySQL container for RDS (~3m20s) and one
container per ASG instance (~2m50s). Everything else is near-instant.

### 5. Fixes already applied to this Terraform

Three defects in `infrastructure/` blocked `terraform init`/`apply` — they would have failed against
real AWS too, and are now fixed in this repo:

| Problem | Fix |
|---------|-----|
| `modules/{rds,alb,asg}/variables.tf` re-declared outputs that already exist in each module's `outputs.tf` — `Error: Duplicate output definition` on `init` | Outputs removed from the `variables.tf` files; `outputs.tf` is the single source |
| `modules/alb` and `modules/security` both created a security group named `${environment}-alb-sg` — `InvalidGroup.Duplicate` on `apply` | `modules/alb` no longer creates its own group; it takes `security_group_ids` and `main.tf` passes `module.security.alb_security_group_id` |
| `main.tf` used an S3 backend and the default AWS endpoints | `floci_override.tf` supplies the local backend and endpoint overrides |

Three more in the application build, all of which failed on real AWS too:

| Problem | Fix |
|---------|-----|
| `pom.xml` declared `mysql:mysql-connector-java` with no version — Spring Boot 2.7.18 manages `com.mysql:mysql-connector-j` instead, so `mvn package` failed with *'dependencies.dependency.version' is missing* | Switched to the managed `com.mysql:mysql-connector-j` coordinates |
| `tomcat-jasper` was compile-scoped, shipping `tomcat-jasper-el` into `WEB-INF/lib` next to `tomcat-embed-el` — Tomcat refused the WAR with *More than one fragment with the name [org_apache_jasper_el]* | Scoped `provided`; the container supplies Jasper |
| `settings.xml` carried a JFrog account's email and password in plain text | Replaced with local Nexus and `${env.*}` credentials |

### 6. Note on override files

Terraform override files may only *override* blocks that already exist in the base configuration —
they cannot introduce new `locals` or variables. That is why the endpoint URL is repeated literally
in `floci_override.tf` instead of being held in a `local`.

> Keep AMI IDs, `key_name`, and any hardcoded RDS endpoints as **variables**, not literals — they
> differ between Floci and AWS and that is the only thing standing between this code and a real
> deployment.

---

# CI/CD Pipeline

`ci/github-actions.yml` is a working example — copy it to `.github/workflows/` to run it. It calls
the same `make` targets you run locally, so a pipeline failure is reproducible with one command on
your machine.

```
build job                          deploy job
─────────────────────────          ──────────────────────────────
make build     compile WAR         make infra    terraform apply
make test      unit tests          ./scripts/tf-env.sh >> $GITHUB_ENV   ← the hand-off
make quality   SonarQube :9000     make db       schema, from TF outputs
make publish   Nexus :8081         make deploy   app tier, from TF outputs
upload WAR artifact                make verify   smoke test via $TF_ALB_URL
                                   make destroy  always(), tears the stack down
```

### The hand-off between jobs

One line moves every provisioned value into the pipeline's environment:

```yaml
- name: Export stack outputs
  run: ./scripts/tf-env.sh >> "$GITHUB_ENV"
```

Every later step then reads `$TF_ALB_URL`, `$TF_RDS_HOST`, `$TF_VPC_ID` and friends. No job parses
another job's log, and no ID is written into the workflow file — which also means the same workflow
runs against a real AWS account by dropping `floci_override.tf` and pointing at real credentials.

### Secrets

`DB_PASSWORD`, `SONAR_TOKEN`, `NEXUS_USER`, `NEXUS_PASSWORD` come from the CI secret store. Nothing
is committed — the JFrog credentials that used to sit in `settings.xml` are gone.

### Other runners

The design is not GitHub-specific. On Jenkins the hand-off is
`load env from sh(script: './scripts/tf-env.sh', returnStdout: true)`; on GitLab it is
`./scripts/tf-env.sh > build.env` with an `artifacts:reports:dotenv`. The `make` targets do not
change.

---

# Monitoring and Maintenance

## CloudWatch Setup

### 1. Metrics

```bash
aws cloudwatch put-metric-data \
    --namespace CustomMetrics \
    --metric-name MemoryUsage \
    --value 42 \
    --dimensions InstanceId=$INSTANCE_ID

aws cloudwatch get-metric-statistics \
    --namespace CustomMetrics --metric-name MemoryUsage \
    --start-time $(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%S) \
    --end-time $(date -u +%Y-%m-%dT%H:%M:%S) \
    --period 300 --statistics Average
```

> The EC2 metadata service (`http://169.254.169.254/latest/meta-data/instance-id`) is not available
> inside emulated instances — pass the instance ID in as an environment variable instead of curling
> metadata.

### 2. Log Management

```bash
aws logs create-log-group --log-group-name /aws/tomcat/application
aws logs create-log-stream --log-group-name /aws/tomcat/application --log-stream-name $INSTANCE_ID

aws logs put-log-events \
    --log-group-name /aws/tomcat/application \
    --log-stream-name $INSTANCE_ID \
    --log-events timestamp=$(date +%s000),message="application started"

aws logs tail /aws/tomcat/application --follow
```

Instead of the CloudWatch agent (which needs systemd), ship logs with the CLI above or read them
straight from Docker:

```bash
docker logs -f "${NAME_PREFIX}-app"
```

### 3. Console

Browse every resource you created at <http://localhost:4500/console/aws>.

---

# State Snapshots

Floci can freeze the entire emulated account — this replaces "rebuild the Free Tier stack from
scratch" as your reset button.

```bash
floci aws snapshot save baseline-3tier      # after infra is up
floci aws snapshot list
floci aws snapshot load baseline-3tier      # restore
floci aws snapshot export baseline-3tier -o baseline.tar.gz
floci aws snapshot import baseline.tar.gz
```

Useful before a destructive Terraform change, or to hand a working environment to someone else.

---

# Limitations of the Local Environment

Know these before you treat a local pass as an AWS pass:

| Behaviour | Status in Floci |
|-----------|-----------------|
| Security group / NACL enforcement | Stored, **not enforced** |
| IAM permission enforcement | Off by default — denies do not block |
| Subnet / route table / NAT packet routing | Recorded, not routed |
| Multi-AZ failover, read replicas | API-level only |
| SSH into EC2 instances | Keypairs create fine; use `docker exec` instead |
| User data / cloud-init execution | Not executed |
| EC2 instance metadata (169.254.169.254) | Unavailable |
| systemd inside instances | Not present (containers) |
| CloudFront edge caching | Distribution object only, no CDN behaviour |
| CloudWatch metrics from real infrastructure | Only what you `put-metric-data` yourself |
| ALB target health checks | **Really executed** against targets |
| RDS MySQL | **Real MySQL 8.0 container**, fully usable — but the proxy does not terminate TLS, so clients need `--ssl-mode=DISABLED` / `useSSL=false` |
| ECR registry | **Real registry** on `localhost:5100` |
| `SetInstanceProtection` (ASG scale-in protection) | **Not implemented** — breaks `terraform destroy` of an ASG, see below |
| Account ID | Always `000000000000` |

Before promoting to real AWS: re-test IAM policies, security group rules, routing, and TLS — those
are exactly the areas the emulator cannot prove for you.

---

# Security Best Practices

Practise them locally even though they are not enforced — the code is what you carry to production.

## 1. Network Security
- Write least-privilege security groups and NACLs
- Enable VPC Flow Logs in the Terraform (`aws_flow_log`)
- Configure AWS WAF rules (`wafv2` is available in Floci)

## 2. Application Security
- Keep secrets in Secrets Manager / KMS, never in `application.properties`
- The `Admin123` credentials in this README are **local-only throwaways** — never reuse them
- Do not commit `*-key.pem`, `terraform.tfstate`, or `terraform.tfvars`

## 3. Data Security
- Set `storage_encrypted = true` and a KMS key on RDS in Terraform
- Practise `aws backup` plans (the service is emulated)
- Use SSL/TLS on the JDBC URL for anything beyond local

---

# Troubleshooting Guide

## 1. Floci itself

```bash
floci aws status      # container + endpoint health
floci aws doctor      # environment diagnostics
floci aws logs -f     # emulator logs — the first place to look for API errors
floci aws restart     # restart (clears state unless you snapshot first)
```

## 2. `Could not connect to the endpoint URL`

```bash
curl -s http://localhost:4566/_floci/health | head -c 200
echo $AWS_ENDPOINT_URL     # must be set, or pass --endpoint-url
```

If empty: `eval $(floci aws env)`.

## 3. Database connection issues

```bash
# The endpoint changes on every recreate — always re-read it
aws rds describe-db-instances --db-instance-identifier "${NAME_PREFIX}-db" --query 'DBInstances[0].Endpoint'

# Test reachability (Docker bridge IP, not 127.0.0.1; the proxy has no TLS)
docker run --rm mysql:8.0 mysql -h "$DB_HOST" -P "$DB_PORT" -u admin -p"$DB_PASSWORD" \
  --ssl-mode=DISABLED -e 'SHOW DATABASES;'

# Inspect the backing container directly
docker ps --filter name=floci-rds-db
```

## 4. Load balancer returns nothing

```bash
aws elbv2 describe-target-health --target-group-arn $TG_ARN
curl -v http://$ALB_DNS:4566/     # note: port 4566, not 80
```

## 5. Instance issues

```bash
docker ps --filter name=floci-ec2
docker logs floci-ec2-$INSTANCE_ID
docker exec -it floci-ec2-$INSTANCE_ID bash
```

## 6. Subnet / VPC association errors

| Error | Cause | Fix |
|---|---|---|
| `InvalidSubnet.Range: The CIDR '192.168.1.0/24' is invalid` | The subnet CIDR is not inside the VPC's CIDR — usually a subnet aimed at the wrong VPC (e.g. a `172.32.0.0/16` VPC) | Pass the right `--vpc-id`, or carve the CIDR from that VPC's range |
| `ValidationError: ... subnets are not in the same VPC` (ALB) | The two public subnets were created in different VPCs | `describe-subnets` grouped by `VpcId`, delete the stray, re-create it with the correct `--vpc-id` |
| `not found: vpc javaapp-dev-vpc` from `vpc_id` | The VPC exists but is tagged something else (`PrimaryVPC`, `SecondaryVPC`, …) | Re-tag it: `aws ec2 create-tags --resources vpc-xxx --tags Key=Name,Value=${NAME_PREFIX}-vpc` |
| `DependencyViolation` on `delete-vpc` | Subnets, IGWs or NAT gateways still attached | Delete children first — subnets, detach/delete IGW, delete NAT gateway |

Which subnet sits in which VPC, in one command:

```bash
aws ec2 describe-subnets \
    --query 'sort_by(Subnets,&VpcId)[].{VPC:VpcId,Subnet:SubnetId,CIDR:CidrBlock,AZ:AvailabilityZone,Name:Tags[?Key==`Name`]|[0].Value}' \
    --output table
```

## 7. Terraform errors about credentials or account ID

Add `skip_credentials_validation`, `skip_requesting_account_id`, and `skip_metadata_api_check` to the
provider block — see [Terraform Against Floci](#terraform-against-floci).

## 8. `terraform destroy` hangs on subnets or security groups

After an ASG teardown, subnet and security-group deletions can sit in `Still destroying...` for many
minutes while Floci finishes terminating the instance containers — the AWS provider keeps retrying
the dependency violation. Options, in order of preference:

```bash
# Wait it out (the provider retries for up to ~20 minutes), or
aws ec2 delete-subnet --subnet-id subnet-xxx           # direct deletes succeed once instances are gone
aws ec2 delete-security-group --group-id sg-xxx

# Then reconcile state
terraform state rm 'module.vpc.aws_subnet.public[0]'   # only for what you deleted by hand

# Or skip the whole dance: reset the emulator and re-apply
floci aws restart && rm -f terraform.tfstate
```

Never interrupt `terraform destroy` with Ctrl-C mid-flight — the provider plugin dies with
`Plugin did not respond` and leaves state out of sync.

## 9. `terraform destroy` fails on the Auto Scaling Group

```
Error: disabling Auto Scaling Group (javaapp-dev-asg) scale-in protections:
UnsupportedOperation: Operation SetInstanceProtection is not supported.
```

Floci does not implement `SetInstanceProtection`, which the AWS provider calls while deleting an
ASG. Delete the group directly, then drop it from state:

```bash
aws autoscaling delete-auto-scaling-group --auto-scaling-group-name "${NAME_PREFIX}-asg" --force-delete
terraform state rm module.asg.aws_autoscaling_group.main
terraform destroy   # the rest of the stack tears down normally
```

---

# Cleanup

```bash
make destroy        # scales the ASG to zero, force-deletes it (see limitation below),
                    # runs terraform destroy, removes the app container

# Or by hand, using the standard names
aws rds delete-db-instance --db-instance-identifier "${NAME_PREFIX}-db" --skip-final-snapshot
aws autoscaling delete-auto-scaling-group --auto-scaling-group-name "${NAME_PREFIX}-asg" --force-delete
aws elbv2 delete-load-balancer --load-balancer-arn "$(aws elbv2 describe-load-balancers \
    --names "${NAME_PREFIX}-alb" --query 'LoadBalancers[0].LoadBalancerArn' --output text)"
docker rm -f "${NAME_PREFIX}-app"

make ci-tools-down  # stop SonarQube and Nexus

# Nuclear option — wipes all emulated state
floci aws restart

# Stop the emulator entirely
floci aws stop
```

> `floci aws restart` also removes the separate `floci-ui` console container. Bring it back with
> `docker run -d --name floci-ui -p 4500:4500 floci/floci-ui:latest`.

There is no bill to watch, but stopping the emulator does free the RDS/EC2 containers it started.

---

# Contributing

## How to Contribute

1. Fork the repository
2. Create a feature branch
3. Commit your changes
4. Push to the branch
5. Create a Pull Request

## Development Setup

```bash
git clone https://github.com/yourusername/your-repo.git
cd DevOps-Project-01

make up          # Floci emulator
make ci-tools    # local SonarQube + Nexus
make build test  # compile and test
```

---

## 🛠️ Author & Community

This project is maintained by **[Harshhaa](https://github.com/NotHarshhaa)** 💡.
Your feedback and contributions are welcome!

📧 **Connect with me:**
- **GitHub**: [@NotHarshhaa](https://github.com/NotHarshhaa)
- **Blog**: [ProDevOpsGuy](https://blog.prodevopsguytech.com)
- **Telegram Community**: [Join Here](https://t.me/prodevopsguy)
- **LinkedIn**: [Harshhaa Vardhan Reddy](https://www.linkedin.com/in/harshhaa-vardhan-reddy/)

---

## ⭐ Support the Project

If you found this project helpful, please consider:
- **Starring** ⭐ the repository
- **Sharing** it with your network
- **Contributing** to its improvement

### 📢 Stay Connected

![Follow Me](https://imgur.com/2j7GSPs.png)

> [!Important]
> This documentation is continuously evolving. For the latest updates, please check the repository regularly.
