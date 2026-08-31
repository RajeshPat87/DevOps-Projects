#!/usr/bin/env bash
# Shared helpers. Source this, never execute it:  source scripts/lib.sh
#
# Two rules this file exists to enforce:
#   1. No resource ID is ever copied by hand between steps. IDs come from
#      Terraform outputs (preferred) or a Name-tag lookup (CLI-only path).
#   2. Every resource name is derived from the same naming standard,
#      <project>-<environment>-<component>, so steps agree on what to look up.

set -euo pipefail

# ----------------------------------------------------------------- settings

PROJECT_NAME="${PROJECT_NAME:-javaapp}"
ENVIRONMENT="${ENVIRONMENT:-dev}"
NAME_PREFIX="${PROJECT_NAME}-${ENVIRONMENT}"

AWS_ENDPOINT_URL="${AWS_ENDPOINT_URL:-http://localhost.floci.io:4566}"
AWS_ACCESS_KEY_ID="${AWS_ACCESS_KEY_ID:-test}"
AWS_SECRET_ACCESS_KEY="${AWS_SECRET_ACCESS_KEY:-test}"
AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-us-east-1}"
export AWS_ENDPOINT_URL AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_DEFAULT_REGION

INFRA_DIR="${INFRA_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/infrastructure}"

# ------------------------------------------------------------------ logging

log()  { printf '\033[0;36m==>\033[0m %s\n' "$*" >&2; }
ok()   { printf '\033[0;32m ok\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[0;33m  !\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[0;31merr\033[0m %s\n' "$*" >&2; exit 1; }

require_cmd() {
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || die "required command not found: $c"
  done
}

require_floci() {
  curl -sf -m 5 "${AWS_ENDPOINT_URL}/_floci/health" >/dev/null 2>&1 \
    || die "Floci is not reachable at ${AWS_ENDPOINT_URL} — run 'floci aws start'"
}

# ------------------------------------------------- values from terraform

# tf_out <output-name> — the primary way to move a value between steps.
tf_out() {
  terraform -chdir="$INFRA_DIR" output -raw "$1" 2>/dev/null \
    || die "terraform output '$1' not found — has 'terraform apply' run?"
}

# tf_out_json <output-name> — for list/map outputs.
tf_out_json() {
  terraform -chdir="$INFRA_DIR" output -json "$1" 2>/dev/null \
    || die "terraform output '$1' not found"
}

# --------------------------------------- values from Name tags (CLI path)
# For the step-by-step CLI walkthrough, where no Terraform state exists yet.
# Each lookup is by the standard name, so steps never pass IDs around.

vpc_id() {
  _lookup "$(aws ec2 describe-vpcs \
    --filters "Name=tag:Name,Values=${NAME_PREFIX}-vpc" \
    --query 'Vpcs[0].VpcId' --output text)" "vpc ${NAME_PREFIX}-vpc"
}

subnet_id() { # subnet_id public 1
  _lookup "$(aws ec2 describe-subnets \
    --filters "Name=tag:Name,Values=${NAME_PREFIX}-$1-subnet-$2" \
    --query 'Subnets[0].SubnetId' --output text)" "subnet ${NAME_PREFIX}-$1-subnet-$2"
}

subnet_ids() { # subnet_ids public  -> space-separated, sorted by subnet name
  _lookup "$(aws ec2 describe-subnets \
    --filters "Name=tag:Name,Values=${NAME_PREFIX}-$1-subnet-*" \
    --query 'sort_by(Subnets, &Tags[?Key==`Name`]|[0].Value)[].SubnetId' \
    --output text | tr '\t' ' ')" "subnets ${NAME_PREFIX}-$1-subnet-*"
}

sg_id() { # sg_id app | alb | db | bastion
  _lookup "$(aws ec2 describe-security-groups \
    --filters "Name=group-name,Values=${NAME_PREFIX}-$1-sg" \
    --query 'SecurityGroups[0].GroupId' --output text)" "security group ${NAME_PREFIX}-$1-sg"
}

alb_dns() {
  _lookup "$(aws elbv2 describe-load-balancers --names "${NAME_PREFIX}-alb" \
    --query 'LoadBalancers[0].DNSName' --output text)" "load balancer ${NAME_PREFIX}-alb"
}

target_group_arn() {
  _lookup "$(aws elbv2 describe-target-groups --names "${NAME_PREFIX}-tg" \
    --query 'TargetGroups[0].TargetGroupArn' --output text)" "target group ${NAME_PREFIX}-tg"
}

db_host() {
  _lookup "$(aws rds describe-db-instances --db-instance-identifier "${NAME_PREFIX}-db" \
    --query 'DBInstances[0].Endpoint.Address' --output text)" "db ${NAME_PREFIX}-db"
}

db_port() {
  _lookup "$(aws rds describe-db-instances --db-instance-identifier "${NAME_PREFIX}-db" \
    --query 'DBInstances[0].Endpoint.Port' --output text)" "db ${NAME_PREFIX}-db"
}

_lookup() {
  local value="$1" what="$2"
  [ -n "$value" ] && [ "$value" != "None" ] && [ "$value" != "null" ] \
    || die "not found: $what (create it first, or check PROJECT_NAME/ENVIRONMENT)"
  printf '%s' "$value"
}
