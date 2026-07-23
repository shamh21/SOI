#!/bin/sh
set -eu

RUNTIME_DIR="${RUNTIME_DIR:-$HOME/Library/Application Support/CodexIPhoneTarget}"
PUBLIC_HOSTNAME="${PUBLIC_HOSTNAME:-Iphone.Pro.local}"
LAN_IP="${LAN_IP:-}"
PORT="${PORT:-5055}"
DAYS="${CODEX_IPHONE_TLS_DAYS:-825}"
TLS_DIR="${CODEX_IPHONE_TLS_DIR:-$RUNTIME_DIR/tls}"

PUBLIC_HOSTNAME=$(printf '%s' "$PUBLIC_HOSTNAME" | sed -E 's#^https?://##; s#/.*$##; s/:.*$//')

mkdir -p "$TLS_DIR"
chmod 700 "$TLS_DIR"

CA_KEY="$TLS_DIR/codex-iphone-ca.key"
CA_CERT="$TLS_DIR/codex-iphone-ca.pem"
CA_DER="$TLS_DIR/codex-iphone-ca.cer"
CA_CONFIG="$TLS_DIR/codex-iphone-ca.cnf"
CA_PROFILE="$TLS_DIR/codex-iphone-ca.mobileconfig"
SERVER_KEY="$TLS_DIR/codex-iphone-server.key"
SERVER_CSR="$TLS_DIR/codex-iphone-server.csr"
SERVER_CERT="$TLS_DIR/codex-iphone-server.pem"
SERVER_CONFIG="$TLS_DIR/codex-iphone-server.cnf"
SERVER_EXT="$TLS_DIR/codex-iphone-server.ext"
SERVER_SERIAL="$TLS_DIR/codex-iphone-ca.srl"
SERVER_CONFIG_STAMP="$TLS_DIR/codex-iphone-server.stamp"

pick_lan_ips() {
  ifconfig | awk '
    /^[a-zA-Z0-9]+:/ {
      iface=$1
      sub(":", "", iface)
    }
    /inet / {
      ip=$2
      if (ip !~ /^127[.]/ && ip !~ /^169[.]254[.]/ && ip != "0.0.0.0") {
        print ip
      }
    }
  '
}

unique_words() {
  awk '
    NF && !seen[$0] {
      seen[$0] = 1
      print
    }
  '
}

write_ca_config() {
  cat >"$CA_CONFIG" <<EOF
[ req ]
distinguished_name = req_distinguished_name
x509_extensions = v3_ca
prompt = no

[ req_distinguished_name ]
CN = Codex iPhone Local CA

[ v3_ca ]
basicConstraints = critical, CA:true
keyUsage = critical, keyCertSign, cRLSign
subjectKeyIdentifier = hash
EOF
}

write_server_config() {
  ip_values=$(printf '%s\n%s\n%s\n' "127.0.0.1" "$LAN_IP" "$(pick_lan_ips)" | unique_words)

  cat >"$SERVER_CONFIG" <<EOF
[ req ]
distinguished_name = req_distinguished_name
req_extensions = v3_req
prompt = no

[ req_distinguished_name ]
CN = $PUBLIC_HOSTNAME

[ v3_req ]
basicConstraints = CA:false
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = @alt_names

[ alt_names ]
DNS.1 = $PUBLIC_HOSTNAME
DNS.2 = localhost
EOF

  n=1
  printf '%s\n' "$ip_values" | while IFS= read -r ip; do
    [ -n "$ip" ] || continue
    printf 'IP.%s = %s\n' "$n" "$ip" >>"$SERVER_CONFIG"
    n=$((n + 1))
  done

  cp "$SERVER_CONFIG" "$SERVER_EXT"
}

write_mobileconfig() {
  payload_uuid=$(/usr/bin/uuidgen)
  profile_uuid=$(/usr/bin/uuidgen)
  cert_base64=$(/usr/bin/base64 <"$CA_DER")
  cat >"$CA_PROFILE" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>PayloadContent</key>
  <array>
    <dict>
      <key>PayloadCertificateFileName</key>
      <string>codex-iphone-ca.cer</string>
      <key>PayloadContent</key>
      <data>
$cert_base64
      </data>
      <key>PayloadDescription</key>
      <string>Installs the local Codex iPhone HTTPS root certificate.</string>
      <key>PayloadDisplayName</key>
      <string>Codex iPhone Local CA</string>
      <key>PayloadIdentifier</key>
      <string>local.codex.iphone.ca.certificate</string>
      <key>PayloadType</key>
      <string>com.apple.security.root</string>
      <key>PayloadUUID</key>
      <string>$payload_uuid</string>
      <key>PayloadVersion</key>
      <integer>1</integer>
    </dict>
  </array>
  <key>PayloadDescription</key>
  <string>Trust profile for the local Codex iPhone HTTPS endpoint.</string>
  <key>PayloadDisplayName</key>
  <string>Codex iPhone Local HTTPS</string>
  <key>PayloadIdentifier</key>
  <string>local.codex.iphone.ca.profile</string>
  <key>PayloadOrganization</key>
  <string>Codex Local</string>
  <key>PayloadRemovalDisallowed</key>
  <false/>
  <key>PayloadType</key>
  <string>Configuration</string>
  <key>PayloadUUID</key>
  <string>$profile_uuid</string>
  <key>PayloadVersion</key>
  <integer>1</integer>
</dict>
</plist>
EOF
}

write_ca_config
if [ ! -s "$CA_KEY" ] || [ ! -s "$CA_CERT" ] || [ "${CODEX_IPHONE_REGENERATE_TLS_CA:-0}" = "1" ]; then
  rm -f "$CA_KEY" "$CA_CERT" "$CA_DER" "$SERVER_SERIAL"
  /usr/bin/openssl genrsa -out "$CA_KEY" 4096 >/dev/null 2>&1
  chmod 600 "$CA_KEY"
  /usr/bin/openssl req -x509 -new -nodes -key "$CA_KEY" -sha256 -days "$DAYS" -out "$CA_CERT" -config "$CA_CONFIG" >/dev/null 2>&1
fi

/usr/bin/openssl x509 -outform der -in "$CA_CERT" -out "$CA_DER"
write_mobileconfig

write_server_config
stamp=$(cat "$SERVER_CONFIG")
if [ ! -s "$SERVER_KEY" ] || [ ! -s "$SERVER_CERT" ] || [ ! -s "$SERVER_CONFIG_STAMP" ] || [ "$stamp" != "$(cat "$SERVER_CONFIG_STAMP")" ] || [ "${CODEX_IPHONE_REGENERATE_TLS_SERVER:-0}" = "1" ]; then
  rm -f "$SERVER_KEY" "$SERVER_CSR" "$SERVER_CERT"
  /usr/bin/openssl genrsa -out "$SERVER_KEY" 2048 >/dev/null 2>&1
  chmod 600 "$SERVER_KEY"
  /usr/bin/openssl req -new -key "$SERVER_KEY" -out "$SERVER_CSR" -config "$SERVER_CONFIG" >/dev/null 2>&1
  /usr/bin/openssl x509 -req -in "$SERVER_CSR" -CA "$CA_CERT" -CAkey "$CA_KEY" -CAcreateserial -out "$SERVER_CERT" -days "$DAYS" -sha256 -extensions v3_req -extfile "$SERVER_EXT" >/dev/null 2>&1
  printf '%s' "$stamp" >"$SERVER_CONFIG_STAMP"
fi

printf 'CODEX_IPHONE_TLS_CERT=%s\n' "$SERVER_CERT"
printf 'CODEX_IPHONE_TLS_KEY=%s\n' "$SERVER_KEY"
printf 'CODEX_IPHONE_CA_CERT=%s\n' "$CA_CERT"
printf 'CODEX_IPHONE_CA_DER=%s\n' "$CA_DER"
printf 'CODEX_IPHONE_CA_MOBILECONFIG=%s\n' "$CA_PROFILE"
