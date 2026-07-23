#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PROJECT_PATH="$ROOT_DIR/ios/CodexIPhone/CodexIPhone.xcodeproj"
SCHEME="${CODEX_IOS_SCHEME:-CodexIPhone}"
BUNDLE_ID="${CODEX_IOS_BUNDLE_ID:-local.codex.iphone}"
DEVELOPMENT_TEAM="${CODEX_IOS_DEVELOPMENT_TEAM:-}"
CONFIGURATION="${CODEX_IOS_CONFIGURATION:-Debug}"
PUBLIC_SCHEME="${PUBLIC_SCHEME:-http}"
PUBLIC_HOSTNAME="${PUBLIC_HOSTNAME:-Iphone.Pro.local}"
PORT="${PORT:-5055}"
CODEX_PRIMARY_ENDPOINT="${CODEX_IOS_PRIMARY_ENDPOINT:-$PUBLIC_SCHEME://$PUBLIC_HOSTNAME:$PORT/}"
CODEX_FALLBACK_ENDPOINTS="${CODEX_IOS_FALLBACK_ENDPOINTS:-}"
TARGET_URL="${CODEX_IOS_TARGET_URL:-$PUBLIC_SCHEME://127.0.0.1:$PORT/api/target}"
RUNTIME_DIR="$HOME/Library/Application Support/CodexIPhoneTarget"
LOG_DIR="$RUNTIME_DIR/logs"

mkdir -p "$LOG_DIR"

fail() {
  echo "error: $*" >&2
  exit 1
}

pick_device_udid() {
  json_file=$(mktemp -t codex-iphone-devices.XXXXXX.json)
  trap 'rm -f "$json_file"' EXIT INT TERM
  xcrun devicectl list devices --json-output "$json_file" >/dev/null
  /usr/bin/python3 - "$json_file" "${CODEX_IOS_DEVICE:-}" <<'PY'
import json
import subprocess
import sys
import tempfile

path, requested = sys.argv[1], sys.argv[2].strip().lower()
with open(path, "r", encoding="utf-8") as handle:
    payload = json.load(handle)

def warm_coredevice(query):
    if not query:
        return False, {}, {}, {}
    with tempfile.NamedTemporaryFile(prefix="codex-iphone-details-", suffix=".json", delete=False) as handle:
        output_path = handle.name
    try:
        result = subprocess.run(
            ["xcrun", "devicectl", "device", "info", "details", "--device", query, "--json-output", output_path],
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=60,
        )
        if result.returncode != 0:
            return False, {}, {}, {}
        with open(output_path, "r", encoding="utf-8") as details_handle:
            details_payload = json.load(details_handle)
        info = details_payload.get("info", {})
        details = details_payload.get("result", {})
        device_props = details.get("deviceProperties", {}) if isinstance(details, dict) else {}
        hardware_props = details.get("hardwareProperties", {}) if isinstance(details, dict) else {}
        connection_props = device_props.get("connectionProperties", {}) if isinstance(device_props, dict) else {}
        if not connection_props and isinstance(details, dict):
            connection_props = details.get("connectionProperties", {})
        ok = not info or info.get("outcome") == "success"
        return ok, connection_props if isinstance(connection_props, dict) else {}, device_props if isinstance(device_props, dict) else {}, hardware_props if isinstance(hardware_props, dict) else {}
    except Exception:
        return False, {}, {}, {}
    finally:
        try:
            import os
            os.unlink(output_path)
        except OSError:
            pass

for device in payload.get("result", {}).get("devices", []):
    props = device.get("deviceProperties", {})
    hardware = device.get("hardwareProperties", {})
    connection = device.get("connectionProperties", {})
    is_physical_ios = hardware.get("platform") == "iOS" and hardware.get("reality") == "physical"
    tunnel_state = str(connection.get("tunnelState") or "unknown").lower()
    paired = "paired" in str(connection.get("pairingState", "")).lower()
    is_available = paired and tunnel_state not in {"unavailable", "disconnected"}
    if is_physical_ios and paired and not is_available:
        query = str(device.get("identifier") or hardware.get("udid") or props.get("name") or hardware.get("serialNumber") or "").strip()
        ok, warm_connection, warm_props, warm_hardware = warm_coredevice(query)
        if warm_connection:
            connection = {**connection, **warm_connection}
            tunnel_state = str(connection.get("tunnelState") or tunnel_state).lower()
        if warm_props:
            props = {**props, **warm_props}
        if warm_hardware:
            hardware = {**hardware, **warm_hardware}
        is_available = bool(ok and tunnel_state not in {"unavailable", "disconnected", "unknown"})
    candidates = {
        str(device.get("identifier", "")).lower(),
        str(hardware.get("udid", "")).lower(),
        str(hardware.get("serialNumber", "")).lower(),
        str(props.get("name", "")).lower(),
    }
    candidates.update(str(item).lower() for item in connection.get("potentialHostnames", []))
    if not is_physical_ios or not is_available:
        continue
    if requested and requested not in candidates:
        continue
    udid = hardware.get("udid") or device.get("identifier")
    if udid:
        print(udid)
        sys.exit(0)

sys.exit(1)
PY
}

require_signing_identity() {
  if [ "${CODEX_IOS_SKIP_IDENTITY_CHECK:-}" = "1" ]; then
    return
  fi
  if [ -z "$DEVELOPMENT_TEAM" ]; then
    fail "CODEX_IOS_DEVELOPMENT_TEAM is required for real-device install because the Xcode project intentionally does not hard-code a team. Run scripts/iphone_wrapper_preflight.sh for the full readiness report."
  fi
  if ! security find-identity -v -p codesigning 2>/dev/null | grep -Eq '"(Apple Development|iPhone Developer):'; then
    fail "No Apple Development/iPhone Developer signing identity is available. Sign in to Xcode and create/download a development certificate, then rerun with CODEX_IOS_DEVELOPMENT_TEAM=<team-id>. Run scripts/iphone_wrapper_preflight.sh for the full readiness report."
  fi
}

ensure_target_running() {
  curl_tls_flag=""
  case "$TARGET_URL" in
    https://*) curl_tls_flag="-k" ;;
  esac
  if [ "${CODEX_IPHONE_CURL_INSECURE:-}" = "1" ]; then
    curl_tls_flag="-k"
  fi
  # shellcheck disable=SC2086
  if curl $curl_tls_flag -fsS "$TARGET_URL" >/dev/null 2>&1; then
    return
  fi
  if [ -z "${CODEX_IOS_TARGET_URL:-}" ]; then
    if curl -k -fsS "https://127.0.0.1:$PORT/api/target" >/dev/null 2>&1; then
      TARGET_URL="https://127.0.0.1:$PORT/api/target"
      PUBLIC_SCHEME="https"
      if [ -z "${CODEX_IOS_PRIMARY_ENDPOINT:-}" ]; then
        CODEX_PRIMARY_ENDPOINT="$PUBLIC_SCHEME://$PUBLIC_HOSTNAME:$PORT/"
      fi
      return
    fi
    if curl -fsS "http://127.0.0.1:$PORT/api/target" >/dev/null 2>&1; then
      TARGET_URL="http://127.0.0.1:$PORT/api/target"
      PUBLIC_SCHEME="http"
      if [ -z "${CODEX_IOS_PRIMARY_ENDPOINT:-}" ]; then
        CODEX_PRIMARY_ENDPOINT="$PUBLIC_SCHEME://$PUBLIC_HOSTNAME:$PORT/"
      fi
      return
    fi
  fi
  "$ROOT_DIR/scripts/start_iphone_target.sh" >/dev/null
  # shellcheck disable=SC2086
  curl $curl_tls_flag -fsS "$TARGET_URL" >/dev/null 2>&1 || fail "iPhone target did not become reachable at $TARGET_URL"
}

build_app() {
  team_args=""
  if [ -n "$DEVELOPMENT_TEAM" ]; then
    team_args="DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM"
  fi
  # shellcheck disable=SC2086
  xcodebuild \
    -project "$PROJECT_PATH" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -destination "platform=iOS,id=$DEVICE_UDID" \
    -allowProvisioningUpdates \
    CODE_SIGN_STYLE=Automatic \
    PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
    CODEX_PRIMARY_ENDPOINT="$CODEX_PRIMARY_ENDPOINT" \
    CODEX_FALLBACK_ENDPOINTS="$CODEX_FALLBACK_ENDPOINTS" \
    $team_args \
    build
}

app_path() {
  team_args=""
  if [ -n "$DEVELOPMENT_TEAM" ]; then
    team_args="DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM"
  fi
  # shellcheck disable=SC2086
  xcodebuild \
    -project "$PROJECT_PATH" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -destination "platform=iOS,id=$DEVICE_UDID" \
    PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
    CODEX_PRIMARY_ENDPOINT="$CODEX_PRIMARY_ENDPOINT" \
    CODEX_FALLBACK_ENDPOINTS="$CODEX_FALLBACK_ENDPOINTS" \
    $team_args \
    -showBuildSettings 2>/dev/null \
    | awk '
      / TARGET_BUILD_DIR = / { target=$3 }
      / WRAPPER_NAME = / { wrapper=$3 }
      END {
        if (target != "" && wrapper != "") {
          print target "/" wrapper
        }
      }
    '
}

DEVICE_UDID=$(pick_device_udid) || fail "No currently reachable paired physical iOS device was found. Connect/unlock the iPhone, wait for the CoreDevice tunnel, or set CODEX_IOS_DEVICE=<name-or-udid>."
require_signing_identity
ensure_target_running
build_app
APP_PATH=$(app_path)
[ -d "$APP_PATH" ] || fail "Built app bundle was not found."

INSTALL_JSON="$LOG_DIR/devicectl-install.json"
LAUNCH_JSON="$LOG_DIR/devicectl-launch.json"
xcrun devicectl device install app --device "$DEVICE_UDID" "$APP_PATH" --json-output "$INSTALL_JSON"
xcrun devicectl device process launch --device "$DEVICE_UDID" --terminate-existing "$BUNDLE_ID" --json-output "$LAUNCH_JSON"

echo "Codex iPhone wrapper installed and launched"
echo "device=$DEVICE_UDID"
echo "bundle_id=$BUNDLE_ID"
echo "app_path=$APP_PATH"
echo "install_json=$INSTALL_JSON"
echo "launch_json=$LAUNCH_JSON"
