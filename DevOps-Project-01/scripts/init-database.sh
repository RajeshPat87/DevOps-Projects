#!/usr/bin/env bash
# Create the application schema. Reads the endpoint from Terraform outputs —
# the RDS host and port differ on every environment and every Floci restart,
# so they are never hardcoded here.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_cmd aws docker terraform
require_floci

DB_HOST="$(tf_out rds_host)"
DB_PORT="$(tf_out rds_port)"
DB_NAME="$(tf_out rds_db_name)"
DB_USER="${DB_USER:-admin}"
DB_PASSWORD="${DB_PASSWORD:?set DB_PASSWORD (same value passed to terraform)}"

log "initialising ${DB_NAME} on ${DB_HOST}:${DB_PORT}"

# --ssl-mode=DISABLED: the Floci RDS proxy does not terminate TLS.
# The UNIQUE constraints below already create the username/email indexes —
# MySQL has no CREATE INDEX IF NOT EXISTS, so declaring them inline keeps this
# script idempotent.
docker run --rm -i mysql:8.0 mysql \
  -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" -p"$DB_PASSWORD" --ssl-mode=DISABLED <<SQL
CREATE DATABASE IF NOT EXISTS ${DB_NAME};
USE ${DB_NAME};

CREATE TABLE IF NOT EXISTS users (
    id         INT AUTO_INCREMENT PRIMARY KEY,
    username   VARCHAR(50)  NOT NULL,
    password   VARCHAR(255) NOT NULL,
    email      VARCHAR(100) NOT NULL,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY idx_username (username),
    UNIQUE KEY idx_email (email)
);
SQL

ok "schema ready on ${DB_NAME}"
