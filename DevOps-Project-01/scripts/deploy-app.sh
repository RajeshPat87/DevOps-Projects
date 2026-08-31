#!/usr/bin/env bash
# Deploy the built WAR as the application tier, wired to the database endpoint
# that Terraform reported. No IDs, hostnames or ports are typed in by hand.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_cmd docker terraform
require_floci

WAR="${WAR:-Java-Login-App/target/dptweb-1.0.war}"
[ -f "$WAR" ] || die "WAR not found at $WAR — run 'make build' first"

APP_CONTAINER="${NAME_PREFIX}-app"

log "deploying $WAR as ${APP_CONTAINER}"
docker rm -f "$APP_CONTAINER" >/dev/null 2>&1 || true

docker run -d --name "$APP_CONTAINER" \
  --label "Project=${PROJECT_NAME}" --label "Environment=${ENVIRONMENT}" \
  -p "${APP_PORT:-8080}:8080" \
  -e DB_HOST="$(tf_out rds_host)" \
  -e DB_PORT="$(tf_out rds_port)" \
  -e DB_NAME="$(tf_out rds_db_name)" \
  -e DB_USER="${DB_USER:-admin}" \
  -e DB_PASSWORD="${DB_PASSWORD:?set DB_PASSWORD}" \
  -v "$(cd "$(dirname "$WAR")" && pwd)/$(basename "$WAR")":/usr/local/tomcat/webapps/ROOT.war \
  tomcat:9-jdk11 >/dev/null

ok "${APP_CONTAINER} listening on http://localhost:${APP_PORT:-8080}"
