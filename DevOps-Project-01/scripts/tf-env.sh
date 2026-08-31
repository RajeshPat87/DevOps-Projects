#!/usr/bin/env bash
# Print Terraform outputs as shell exports — the hand-off between
# `terraform apply` and every step that follows it.
#
#   eval "$(./scripts/tf-env.sh)"        # step-by-step, in your shell
#   ./scripts/tf-env.sh >> "$GITHUB_ENV" # CI: same values, no copy-paste
#
# Emits: TF_VPC_ID, TF_PUBLIC_SUBNET_IDS, TF_ALB_URL, TF_DB_HOST, TF_DB_PORT,
#        TF_JDBC_URL, TF_ASG_NAME, ... one per root output.

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_cmd terraform jq

terraform -chdir="$INFRA_DIR" output -json \
  | jq -r 'to_entries[]
           | .key as $k
           | (if (.value.value | type) == "array"
              then (.value.value | join(" "))
              else (.value.value | tostring) end) as $v
           | "export TF_\($k | ascii_upcase)=\"\($v)\""'
