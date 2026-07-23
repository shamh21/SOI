#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PORT="${PORT:-5055}"
PUBLIC_SCHEME="${PUBLIC_SCHEME:-http}"
PUBLIC_HOSTNAME="${PUBLIC_HOSTNAME:-Iphone.Pro.local}"
DEVICE_NAME="${DEVICE_NAME:-iPhone Pro}"
CODEX_CLI="${CODEX_CLI:-/Applications/Codex.app/Contents/Resources/codex}"
CODEX_CWD="${CODEX_CWD:-$ROOT_DIR}"
CODEX_IPHONE_MANAGED_TLS="${CODEX_IPHONE_MANAGED_TLS:-0}"
CODEX_IPHONE_AUTH_MODE="${CODEX_IPHONE_AUTH_MODE:-none}"
CODEX_IPHONE_TLS_CERT="${CODEX_IPHONE_TLS_CERT:-}"
CODEX_IPHONE_TLS_KEY="${CODEX_IPHONE_TLS_KEY:-}"
CODEX_IPHONE_CA_CERT="${CODEX_IPHONE_CA_CERT:-}"
CODEX_IPHONE_CA_DER="${CODEX_IPHONE_CA_DER:-}"
CODEX_IPHONE_CA_MOBILECONFIG="${CODEX_IPHONE_CA_MOBILECONFIG:-}"
CODEX_IPHONE_CURL_INSECURE="${CODEX_IPHONE_CURL_INSECURE:-}"
CODEX_IPHONE_TRUST_BOOTSTRAP="${CODEX_IPHONE_TRUST_BOOTSTRAP:-1}"
CODEX_IPHONE_TRUST_PORT="${CODEX_IPHONE_TRUST_PORT:-5056}"
LAUNCH_DOMAIN="gui/$(id -u)"
RUNTIME_DIR="$HOME/Library/Application Support/CodexIPhoneTarget"
RUNTIME_APP_DIR="$RUNTIME_DIR/app"
LOG_DIR="$RUNTIME_DIR/logs"
TOKEN_FILE="$RUNTIME_DIR/codex-iphone.token"
NPM_CACHE_DIR="$RUNTIME_DIR/npm-cache"
TARGET_PATH="${TARGET_PATH:-$RUNTIME_APP_DIR/bin:/Applications/Codex.app/Contents/Resources/cua_node/bin:/Applications/Codex.app/Contents/Resources:/usr/local/bin:/opt/homebrew/bin:/opt/homebrew/sbin:/Library/Frameworks/Python.framework/Versions/3.11/bin:/usr/bin:/bin:/usr/sbin:/sbin}"
LAUNCH_AGENT_DIR="$HOME/Library/LaunchAgents"
FLASK_PLIST="$LAUNCH_AGENT_DIR/local.codex.iphone.flask.plist"
BONJOUR_PLIST="$LAUNCH_AGENT_DIR/local.codex.iphone.bonjour.plist"
TRUST_PLIST="$LAUNCH_AGENT_DIR/local.codex.iphone.trust.plist"

mkdir -p "$RUNTIME_APP_DIR" "$RUNTIME_APP_DIR/scripts" "$RUNTIME_APP_DIR/bin" "$LOG_DIR" "$NPM_CACHE_DIR" "$LAUNCH_AGENT_DIR"

pick_lan_ip() {
  ifconfig | awk '
    BEGIN {
      picked = 0
    }
    /^[a-zA-Z0-9]+:/ {
      iface=$1
      sub(":", "", iface)
    }
    /inet / {
      ip=$2
      if (ip !~ /^127[.]/ && ip !~ /^169[.]254[.]/ && ip != "0.0.0.0") {
        if (iface == "en0") {
          print ip
          picked = 1
          exit
        }
        if (first == "") {
          first = ip
        }
      }
    }
    END {
      if (!picked && first != "") {
        print first
      }
    }
  '
}

bootstrap_agent() {
  label=$1
  plist=$2
  if launchctl print "$LAUNCH_DOMAIN/$label" >/dev/null 2>&1; then
    launchctl bootout "$LAUNCH_DOMAIN/$label" >/dev/null 2>&1 || true
    sleep 0.2
  fi
  if ! launchctl bootstrap "$LAUNCH_DOMAIN" "$plist"; then
    sleep 1
    launchctl bootstrap "$LAUNCH_DOMAIN" "$plist"
  fi
}

auth_requires_token() {
  case "$CODEX_IPHONE_AUTH_MODE" in
    token|pairing|required) return 0 ;;
  esac
  case "${CODEX_IPHONE_REQUIRE_TOKEN:-}" in
    1|true|yes|on) return 0 ;;
  esac
  return 1
}

ensure_pairing_token() {
  if [ ! -s "$TOKEN_FILE" ]; then
    /usr/bin/openssl rand -base64 36 | /usr/bin/tr '+/' '-_' | /usr/bin/tr -d '=\n' >"$TOKEN_FILE"
    /bin/chmod 600 "$TOKEN_FILE"
  fi
}

sync_runtime() {
  /usr/bin/rsync -a --delete \
    --exclude '__pycache__' \
    "$ROOT_DIR/app.py" \
    "$ROOT_DIR/templates" \
    "$ROOT_DIR/static" \
    "$RUNTIME_APP_DIR/"
  /bin/cp "$ROOT_DIR/scripts/run_flask_server.sh" "$RUNTIME_APP_DIR/scripts/run_flask_server.sh"
  /bin/cp "$ROOT_DIR/scripts/run_bonjour_proxy.sh" "$RUNTIME_APP_DIR/scripts/run_bonjour_proxy.sh"
  /bin/cp "$ROOT_DIR/scripts/run_trust_profile_server.sh" "$RUNTIME_APP_DIR/scripts/run_trust_profile_server.sh"
  /usr/bin/rsync -a --delete "$ROOT_DIR/scripts/iphone-bin/" "$RUNTIME_APP_DIR/bin/"
  /bin/chmod +x "$RUNTIME_APP_DIR/scripts/run_flask_server.sh" "$RUNTIME_APP_DIR/scripts/run_bonjour_proxy.sh" "$RUNTIME_APP_DIR/scripts/run_trust_profile_server.sh" "$RUNTIME_APP_DIR/bin/npx"
}

warm_xcodebuildmcp_cache() {
  NPM_CONFIG_CACHE="$NPM_CACHE_DIR" \
  NPM_CONFIG_UPDATE_NOTIFIER=false \
  PATH="/Applications/Codex.app/Contents/Resources/cua_node/bin:$TARGET_PATH" \
  /Applications/Codex.app/Contents/Resources/cua_node/bin/npx -y xcodebuildmcp@latest --version >/dev/null 2>&1 || true
}

value_for_key() {
  text=$1
  key=$2
  printf '%s\n' "$text" | awk -v key="$key" '
    index($0, key "=") == 1 {
      print substr($0, length(key) + 2)
    }
  ' | tail -n 1
}

ensure_managed_tls() {
  if [ "$CODEX_IPHONE_MANAGED_TLS" != "1" ]; then
    return
  fi

  PUBLIC_SCHEME="https"
  tls_output=$(
    RUNTIME_DIR="$RUNTIME_DIR" \
    PUBLIC_HOSTNAME="$PUBLIC_HOSTNAME" \
    LAN_IP="$LAN_IP" \
    PORT="$PORT" \
    "$ROOT_DIR/scripts/ensure_iphone_tls.sh"
  )
  CODEX_IPHONE_TLS_CERT=$(value_for_key "$tls_output" "CODEX_IPHONE_TLS_CERT")
  CODEX_IPHONE_TLS_KEY=$(value_for_key "$tls_output" "CODEX_IPHONE_TLS_KEY")
  CODEX_IPHONE_CA_CERT=$(value_for_key "$tls_output" "CODEX_IPHONE_CA_CERT")
  CODEX_IPHONE_CA_DER=$(value_for_key "$tls_output" "CODEX_IPHONE_CA_DER")
  CODEX_IPHONE_CA_MOBILECONFIG=$(value_for_key "$tls_output" "CODEX_IPHONE_CA_MOBILECONFIG")

  if [ ! -s "$CODEX_IPHONE_TLS_CERT" ] || [ ! -s "$CODEX_IPHONE_TLS_KEY" ]; then
    echo "Managed TLS generation did not produce a usable server certificate." >&2
    exit 1
  fi
  if [ -z "$CODEX_IPHONE_CURL_INSECURE" ]; then
    CODEX_IPHONE_CURL_INSECURE=1
  fi
}

write_launch_agents() {
  cat >"$FLASK_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>local.codex.iphone.flask</string>
  <key>ProgramArguments</key>
  <array>
    <string>$RUNTIME_APP_DIR/scripts/run_flask_server.sh</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>HOST</key>
    <string>0.0.0.0</string>
    <key>PORT</key>
    <string>$PORT</string>
    <key>PUBLIC_SCHEME</key>
    <string>$PUBLIC_SCHEME</string>
    <key>PUBLIC_HOSTNAME</key>
    <string>$PUBLIC_HOSTNAME</string>
    <key>DEVICE_NAME</key>
    <string>$DEVICE_NAME</string>
    <key>CODEX_IPHONE_TLS_CERT</key>
    <string>$CODEX_IPHONE_TLS_CERT</string>
    <key>CODEX_IPHONE_TLS_KEY</key>
    <string>$CODEX_IPHONE_TLS_KEY</string>
    <key>CODEX_IPHONE_CA_CERT</key>
    <string>$CODEX_IPHONE_CA_CERT</string>
    <key>CODEX_IPHONE_CA_DER</key>
    <string>$CODEX_IPHONE_CA_DER</string>
    <key>CODEX_IPHONE_CA_MOBILECONFIG</key>
    <string>$CODEX_IPHONE_CA_MOBILECONFIG</string>
    <key>CODEX_IPHONE_TRUST_PORT</key>
    <string>$CODEX_IPHONE_TRUST_PORT</string>
    <key>CODEX_CLI</key>
    <string>$CODEX_CLI</string>
    <key>CODEX_CWD</key>
    <string>$CODEX_CWD</string>
    <key>CODEX_IPHONE_TOKEN_FILE</key>
    <string>$TOKEN_FILE</string>
    <key>CODEX_IPHONE_AUTH_MODE</key>
    <string>$CODEX_IPHONE_AUTH_MODE</string>
    <key>PATH</key>
    <string>$TARGET_PATH</string>
    <key>NPM_CONFIG_CACHE</key>
    <string>$NPM_CACHE_DIR</string>
    <key>NPM_CONFIG_UPDATE_NOTIFIER</key>
    <string>false</string>
    <key>CODEX_IPHONE_NPX_PROXY_LOG</key>
    <string>$LOG_DIR/npx-proxy.log</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>WorkingDirectory</key>
  <string>$RUNTIME_APP_DIR</string>
  <key>StandardOutPath</key>
  <string>$LOG_DIR/flask.launchd.log</string>
  <key>StandardErrorPath</key>
  <string>$LOG_DIR/flask.launchd.err.log</string>
</dict>
</plist>
EOF

  cat >"$BONJOUR_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>local.codex.iphone.bonjour</string>
  <key>ProgramArguments</key>
  <array>
    <string>$RUNTIME_APP_DIR/scripts/run_bonjour_proxy.sh</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PORT</key>
    <string>$PORT</string>
    <key>PUBLIC_SCHEME</key>
    <string>$PUBLIC_SCHEME</string>
    <key>PUBLIC_HOSTNAME</key>
    <string>$PUBLIC_HOSTNAME</string>
    <key>LAN_IP</key>
    <string>$LAN_IP</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>WorkingDirectory</key>
  <string>$RUNTIME_APP_DIR</string>
  <key>StandardOutPath</key>
  <string>$LOG_DIR/bonjour.launchd.log</string>
  <key>StandardErrorPath</key>
  <string>$LOG_DIR/bonjour.launchd.err.log</string>
</dict>
</plist>
EOF

  cat >"$TRUST_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>local.codex.iphone.trust</string>
  <key>ProgramArguments</key>
  <array>
    <string>$RUNTIME_APP_DIR/scripts/run_trust_profile_server.sh</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>HOST</key>
    <string>0.0.0.0</string>
    <key>PORT</key>
    <string>$PORT</string>
    <key>PUBLIC_HOSTNAME</key>
    <string>$PUBLIC_HOSTNAME</string>
    <key>CODEX_IPHONE_TRUST_PORT</key>
    <string>$CODEX_IPHONE_TRUST_PORT</string>
    <key>CODEX_IPHONE_CA_DER</key>
    <string>$CODEX_IPHONE_CA_DER</string>
    <key>CODEX_IPHONE_CA_MOBILECONFIG</key>
    <string>$CODEX_IPHONE_CA_MOBILECONFIG</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>WorkingDirectory</key>
  <string>$RUNTIME_APP_DIR</string>
  <key>StandardOutPath</key>
  <string>$LOG_DIR/trust.launchd.log</string>
  <key>StandardErrorPath</key>
  <string>$LOG_DIR/trust.launchd.err.log</string>
</dict>
</plist>
EOF
}

start_trust_bootstrap_if_available() {
  if [ "$CODEX_IPHONE_TRUST_BOOTSTRAP" = "0" ]; then
    if launchctl print "$LAUNCH_DOMAIN/local.codex.iphone.trust" >/dev/null 2>&1; then
      launchctl bootout "$LAUNCH_DOMAIN/local.codex.iphone.trust" >/dev/null 2>&1 || true
    fi
    return
  fi
  if [ -n "$CODEX_IPHONE_CA_MOBILECONFIG" ] && [ -s "$CODEX_IPHONE_CA_MOBILECONFIG" ] && [ -n "$CODEX_IPHONE_CA_DER" ] && [ -s "$CODEX_IPHONE_CA_DER" ]; then
    bootstrap_agent "local.codex.iphone.trust" "$TRUST_PLIST"
  elif launchctl print "$LAUNCH_DOMAIN/local.codex.iphone.trust" >/dev/null 2>&1; then
    launchctl bootout "$LAUNCH_DOMAIN/local.codex.iphone.trust" >/dev/null 2>&1 || true
  fi
}

LAN_IP="${LAN_IP:-$(pick_lan_ip)}"
if [ -z "$LAN_IP" ]; then
  echo "No usable LAN IPv4 address found." >&2
  exit 1
fi

ensure_managed_tls
sync_runtime
if auth_requires_token; then
  ensure_pairing_token
fi
warm_xcodebuildmcp_cache
write_launch_agents

bootstrap_agent "local.codex.iphone.flask" "$FLASK_PLIST"
bootstrap_agent "local.codex.iphone.bonjour" "$BONJOUR_PLIST"
start_trust_bootstrap_if_available

ready=0
CURL_TLS_FLAG=""
if [ "$CODEX_IPHONE_CURL_INSECURE" = "1" ]; then
  CURL_TLS_FLAG="-k"
fi
for _ in 1 2 3 4 5 6 7 8 9 10; do
  # shellcheck disable=SC2086
  if curl $CURL_TLS_FLAG -fsS "$PUBLIC_SCHEME://127.0.0.1:$PORT/api/target" >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 0.5
done

if [ "$ready" -ne 1 ]; then
  echo "Flask server did not become ready. See $LOG_DIR/flask.launchd.err.log" >&2
  exit 1
fi

echo "Codex iPhone target running"
echo "primary=$PUBLIC_SCHEME://$PUBLIC_HOSTNAME:$PORT/"
echo "lan=$PUBLIC_SCHEME://$LAN_IP:$PORT/"
echo "auth_mode=$CODEX_IPHONE_AUTH_MODE"
if auth_requires_token; then
  echo "pair_url=$PUBLIC_SCHEME://$PUBLIC_HOSTNAME:$PORT/?token=$(cat "$TOKEN_FILE")"
  echo "token_file=$TOKEN_FILE"
fi
if [ -n "$CODEX_IPHONE_CA_MOBILECONFIG" ] && [ -s "$CODEX_IPHONE_CA_MOBILECONFIG" ]; then
  echo "ca_mobileconfig=$CODEX_IPHONE_CA_MOBILECONFIG"
  echo "ca_cert=$CODEX_IPHONE_CA_DER"
  if [ "$CODEX_IPHONE_TRUST_BOOTSTRAP" != "0" ]; then
    echo "trust_profile_url=http://$PUBLIC_HOSTNAME:$CODEX_IPHONE_TRUST_PORT/codex-iphone-ca.mobileconfig"
    echo "trust_page=http://$PUBLIC_HOSTNAME:$CODEX_IPHONE_TRUST_PORT/"
  fi
fi
launchctl print "$LAUNCH_DOMAIN/local.codex.iphone.flask" | awk '/pid = / {print "flask_pid=" $3; exit}'
launchctl print "$LAUNCH_DOMAIN/local.codex.iphone.bonjour" | awk '/pid = / {print "bonjour_pid=" $3; exit}'
launchctl print "$LAUNCH_DOMAIN/local.codex.iphone.trust" 2>/dev/null | awk '/pid = / {print "trust_pid=" $3; exit}'
