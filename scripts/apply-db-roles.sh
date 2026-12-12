#!/bin/sh
set -eu
. "$(dirname "$0")/lib.sh"
load_env
require_secret TELEGRAF_DB_PASSWORD
require_secret GRAFANA_DB_PASSWORD

# For an existing volume, where /docker-entrypoint-initdb.d no longer runs.
# This also rotates the two application-role passwords to the .env values.
docker compose exec -T \
  -e TELEGRAF_DB_PASSWORD \
  -e GRAFANA_DB_PASSWORD \
  postgres sh -c '
    psql -v ON_ERROR_STOP=1 \
      --username "$POSTGRES_USER" \
      --dbname "$POSTGRES_DB" \
      -v telegraf_password="$TELEGRAF_DB_PASSWORD" \
      -v grafana_password="$GRAFANA_DB_PASSWORD"
  ' < postgres/roles.sql
echo "Applied database roles."
