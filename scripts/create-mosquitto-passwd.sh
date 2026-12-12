#!/bin/sh
set -eu
. "$(dirname "$0")/lib.sh"
load_env
require_secret MQTT_DEVICE_PASSWORD
require_secret MQTT_TELEGRAF_PASSWORD

# Reuse the pinned Mosquitto image from compose.yml. The bind mount replaces
# the read-only config mount for this one-off container.
docker compose run --rm --no-deps \
  -e MQTT_DEVICE_PASSWORD \
  -e MQTT_TELEGRAF_PASSWORD \
  -v "$PWD/mosquitto/config:/mosquitto/config" \
  mosquitto sh -c '
    mosquitto_passwd -b -c /mosquitto/config/passwd device01 "$MQTT_DEVICE_PASSWORD" &&
    mosquitto_passwd -b /mosquitto/config/passwd telegraf "$MQTT_TELEGRAF_PASSWORD" &&
    chown mosquitto:mosquitto /mosquitto/config/passwd &&
    chmod 600 /mosquitto/config/passwd
  '
echo "Created mosquitto/config/passwd (gitignored)."
