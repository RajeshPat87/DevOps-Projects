#!/usr/bin/env bash
# Smoke test the deployed stack. Same script for a manual run and for CI —
# CI just reads the exit code.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_cmd aws curl terraform
require_floci

failures=0
check() { # check <description> <command...>
  local desc="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$desc"; else warn "FAILED: $desc"; failures=$((failures + 1)); fi
}

log "verifying ${NAME_PREFIX}"

check "VPC $(tf_out name_prefix)-vpc exists" \
  aws ec2 describe-vpcs --vpc-ids "$(tf_out vpc_id)"

check "RDS $(tf_out rds_instance_id) is available" \
  bash -c '[ "$(aws rds describe-db-instances --db-instance-identifier "$0" \
      --query "DBInstances[0].DBInstanceStatus" --output text)" = available ]' "$(tf_out rds_instance_id)"

check "ASG $(tf_out asg_name) is at desired capacity" \
  bash -c 'd=$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$0" \
      --query "AutoScalingGroups[0].DesiredCapacity" --output text);
           i=$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$0" \
      --query "length(AutoScalingGroups[0].Instances)" --output text); [ "$d" = "$i" ]' "$(tf_out asg_name)"

check "load balancer answers on $(tf_out alb_url)" \
  curl -sf -m 10 -o /dev/null "$(tf_out alb_url)/"

if [ "$failures" -eq 0 ]; then
  ok "all checks passed"
else
  die "$failures check(s) failed"
fi
