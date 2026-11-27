#!/usr/bin/env bash
# sm-run.sh — run a command with Bitwarden SM project secrets (child only).
# Usage: sm-run.sh [--project-id UUID] -- command [args...]
set -euo pipefail

BWS_KEYRING_SERVICE="${BWS_KEYRING_SERVICE:-bws}"
BWS_KEYRING_ACCOUNT="${BWS_KEYRING_ACCOUNT:-laptop-agents}"
BWS_PROJECT_ID="${BWS_PROJECT_ID:-}"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/creds/sm.env"

if [[ -f "$CONFIG" ]]; then
  # shellcheck source=/dev/null
  source "$CONFIG"
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --project-id)
      BWS_PROJECT_ID="${2:?missing project id}"
      shift 2
      ;;
    --)
      shift
      break
      ;;
    *)
      break
      ;;
  esac
done

if [[ $# -lt 1 ]]; then
  echo "usage: sm-run.sh [--project-id UUID] -- command [args...]" >&2
  exit 2
fi

if [[ -z "$BWS_PROJECT_ID" ]]; then
  echo "sm-run: set BWS_PROJECT_ID in ~/.config/creds/sm.env or pass --project-id" >&2
  exit 2
fi

token="$(secret-tool lookup "service" "$BWS_KEYRING_SERVICE" "account" "$BWS_KEYRING_ACCOUNT")"
exec env BWS_ACCESS_TOKEN="$token" bws run --no-inherit-env --project-id "$BWS_PROJECT_ID" -- "$@"