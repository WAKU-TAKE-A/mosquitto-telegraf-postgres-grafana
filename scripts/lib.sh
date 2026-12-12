#!/bin/sh
# Shared helpers for the small maintenance scripts.
# The scripts intentionally source .env: it is a trusted local file.
load_env() {
  cd "$(dirname "$0")/.." || exit 1
  if [ ! -f .env ]; then
    echo ".env not found. Copy .env.example to .env and edit it first." >&2
    exit 1
  fi
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
}

require_secret() {
  name=$1
  eval "value=\${$name:-}"
  case "$value" in
    ""|CHANGE_ME*)
      echo "$name is empty or still a CHANGE_ME placeholder in .env." >&2
      exit 1
      ;;
  esac
}
