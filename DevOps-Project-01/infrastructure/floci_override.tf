# Floci override — makes the AWS configuration in main.tf target the local
# Floci emulator (http://localhost:4566) instead of real AWS.
#
# Terraform merges any file named *_override.tf over the base configuration, so
# main.tf stays production-ready: delete this file (or rename it) and the same
# code applies against a real AWS account.
#
# Note: override files may only override blocks that already exist in the base
# configuration, so the endpoint URL is repeated literally rather than held in a
# local value.
#
# Usage:
#   floci aws start && eval $(floci aws env)
#   terraform init && terraform plan

provider "aws" {
  region     = var.aws_region
  access_key = "test"
  secret_key = "test"

  # Floci does not implement STS/IMDS credential validation.
  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_requesting_account_id  = true
  s3_use_path_style           = true

  endpoints {
    autoscaling    = "http://localhost.floci.io:4566"
    cloudformation = "http://localhost.floci.io:4566"
    cloudfront     = "http://localhost.floci.io:4566"
    cloudwatch     = "http://localhost.floci.io:4566"
    ec2            = "http://localhost.floci.io:4566"
    ecr            = "http://localhost.floci.io:4566"
    elasticache    = "http://localhost.floci.io:4566"
    elb            = "http://localhost.floci.io:4566"
    elbv2          = "http://localhost.floci.io:4566"
    iam            = "http://localhost.floci.io:4566"
    kms            = "http://localhost.floci.io:4566"
    logs           = "http://localhost.floci.io:4566"
    rds            = "http://localhost.floci.io:4566"
    route53        = "http://localhost.floci.io:4566"
    s3             = "http://localhost.floci.io:4566"
    secretsmanager = "http://localhost.floci.io:4566"
    sns            = "http://localhost.floci.io:4566"
    sts            = "http://localhost.floci.io:4566"
  }
}

# State stays on disk locally — no S3 backend bucket to provision first.
terraform {
  backend "local" {
    path = "terraform.tfstate"
  }
}

# The Floci edge serves the load balancer on 4566, not 80 — this keeps the
# `alb_url` output correct locally without touching the base configuration.
variable "alb_port" {
  default = 4566
}
