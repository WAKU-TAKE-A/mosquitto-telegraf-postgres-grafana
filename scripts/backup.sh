#!/bin/sh
set -eu
. "$(dirname "$0")/lib.sh"
load_env
mkdir -p backups
stamp=$(date +%Y%m%d-%H%M%S)
out="backups/${POSTGRES_DB}-${stamp}.dump"
docker compose exec -T postgres \
  pg_dump --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" --format=custom \
  > "$out"
echo "Wrote $out"
