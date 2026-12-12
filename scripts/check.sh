#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

if git ls-files --error-unmatch .env >/dev/null 2>&1; then
  echo ".env must not be tracked by Git." >&2; exit 1
fi
if git ls-files --error-unmatch mosquitto/config/passwd >/dev/null 2>&1; then
  echo "mosquitto/config/passwd must not be tracked by Git." >&2; exit 1
fi
if grep -RInE 'image:.*:(latest|latest-pg[0-9]+)([[:space:]]|$)' compose.yml; then
  echo "Pin container image versions; do not use latest tags." >&2; exit 1
fi

python3 - <<'PY'
import json, tomllib
from pathlib import Path
json.loads(Path('grafana/provisioning/dashboards/sample_telemetry.json').read_text())
tomllib.loads(Path('telegraf/telegraf.conf').read_text())
print('JSON/TOML syntax OK')
PY

for f in scripts/*.sh postgres/init/*.sh; do
  sh -n "$f"
done

# Validate Compose interpolation without needing real secrets.
docker compose --env-file .env.example config --quiet
echo "Static checks passed."
