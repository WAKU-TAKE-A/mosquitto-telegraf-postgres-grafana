#!/bin/sh
set -eu
psql -v ON_ERROR_STOP=1 \
  --username "$POSTGRES_USER" \
  --dbname "$POSTGRES_DB" \
  -v telegraf_password="$TELEGRAF_DB_PASSWORD" \
  -v grafana_password="$GRAFANA_DB_PASSWORD" \
  -f /opt/stack/roles.sql
