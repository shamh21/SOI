#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)

cd "$ROOT_DIR"
PYTHON="${PYTHON:-/Library/Frameworks/Python.framework/Versions/3.11/bin/python3}"
exec env \
  HOST="${HOST:-0.0.0.0}" \
  PORT="${PORT:-5055}" \
  PUBLIC_SCHEME="${PUBLIC_SCHEME:-http}" \
  PUBLIC_HOSTNAME="${PUBLIC_HOSTNAME:-Iphone.Pro.local}" \
  DEVICE_NAME="${DEVICE_NAME:-iPhone Pro}" \
  CODEX_IPHONE_TLS_CERT="${CODEX_IPHONE_TLS_CERT:-}" \
  CODEX_IPHONE_TLS_KEY="${CODEX_IPHONE_TLS_KEY:-}" \
  CODEX_IPHONE_CA_CERT="${CODEX_IPHONE_CA_CERT:-}" \
  CODEX_IPHONE_CA_DER="${CODEX_IPHONE_CA_DER:-}" \
  CODEX_IPHONE_CA_MOBILECONFIG="${CODEX_IPHONE_CA_MOBILECONFIG:-}" \
  CODEX_IPHONE_TRUST_PORT="${CODEX_IPHONE_TRUST_PORT:-5056}" \
  CODEX_CLI="${CODEX_CLI:-/Applications/Codex.app/Contents/Resources/codex}" \
  CODEX_CWD="${CODEX_CWD:-/Users/hishamhassan/Documents/Codex DMG}" \
  CODEX_IPHONE_TOKEN_FILE="${CODEX_IPHONE_TOKEN_FILE:-$HOME/Library/Application Support/CodexIPhoneTarget/codex-iphone.token}" \
  PATH="${TARGET_PATH:-$ROOT_DIR/bin:$ROOT_DIR/scripts/iphone-bin:/Applications/Codex.app/Contents/Resources/cua_node/bin:/Applications/Codex.app/Contents/Resources:/usr/local/bin:/opt/homebrew/bin:/opt/homebrew/sbin:/Library/Frameworks/Python.framework/Versions/3.11/bin:/usr/bin:/bin:/usr/sbin:/sbin}" \
  NPM_CONFIG_CACHE="${NPM_CONFIG_CACHE:-$HOME/Library/Application Support/CodexIPhoneTarget/npm-cache}" \
  NPM_CONFIG_UPDATE_NOTIFIER="${NPM_CONFIG_UPDATE_NOTIFIER:-false}" \
  PYTHONUNBUFFERED=1 \
  "$PYTHON" app.py
