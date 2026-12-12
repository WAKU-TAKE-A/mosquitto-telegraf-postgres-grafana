#!/bin/sh
set -eu
. "$(dirname "$0")/lib.sh"
load_env
require_secret MQTT_DEVICE_PASSWORD

value="42.5"
docker compose exec -T -e MQTT_DEVICE_PASSWORD mosquitto sh -c '
  mosquitto_pub -h 127.0.0.1 -p 1883 \
    -u device01 -P "$MQTT_DEVICE_PASSWORD" \
    -q 1 -t test01/smoke \
    -m "{\"meter01\":42.5,\"meter02\":1,\"trigger_time\":\"smoke\"}"
'

# Telegraf flushes every 5 seconds.
sleep 7

row=$(docker compose exec -T postgres psql \
  --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
  -Atc "SELECT topic || '|' || meter01 || '|' || meter02 FROM public.test01 WHERE topic='test01/smoke' ORDER BY time DESC LIMIT 1;")
echo "DB row: $row"
case "$row" in
  "test01/smoke|42.5|1") ;;
  *) echo "Unexpected smoke-test row." >&2; exit 1 ;;
esac

docker compose exec -T grafana wget -qO- http://127.0.0.1:3000/api/health
echo
echo "Smoke test passed."
