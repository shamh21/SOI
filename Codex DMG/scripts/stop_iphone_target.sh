#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
LAUNCH_DOMAIN="gui/$(id -u)"

stop_agent() {
  label=$1
  if launchctl print "$LAUNCH_DOMAIN/$label" >/dev/null 2>&1; then
    launchctl bootout "$LAUNCH_DOMAIN/$label"
    echo "stopped $label"
  fi
}

stop_agent "local.codex.iphone.bonjour"
stop_agent "local.codex.iphone.flask"
stop_agent "local.codex.iphone.trust"
