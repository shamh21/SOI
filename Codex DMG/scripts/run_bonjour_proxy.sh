#!/bin/sh
set -eu

PORT="${PORT:-5055}"
PUBLIC_HOSTNAME="${PUBLIC_HOSTNAME:-Iphone.Pro.local}"
PUBLIC_SCHEME="${PUBLIC_SCHEME:-http}"
SERVICE_NAME="${SERVICE_NAME:-Codex iPhone}"
SERVICE_TYPE="${SERVICE_TYPE:-_http._tcp}"

if [ "$PUBLIC_SCHEME" = "https" ] && [ "${SERVICE_TYPE:-_http._tcp}" = "_http._tcp" ]; then
  SERVICE_TYPE="_https._tcp"
fi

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

LAN_IP="${LAN_IP:-$(pick_lan_ip)}"
if [ -z "$LAN_IP" ]; then
  echo "No usable LAN IPv4 address found." >&2
  exit 1
fi

exec dns-sd -P "$SERVICE_NAME" "$SERVICE_TYPE" local "$PORT" "$PUBLIC_HOSTNAME" "$LAN_IP" "path=/"
