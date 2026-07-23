#!/bin/sh
set -eu

PYTHON="${PYTHON:-/Library/Frameworks/Python.framework/Versions/3.11/bin/python3}"

exec env \
  HOST="${HOST:-0.0.0.0}" \
  CODEX_IPHONE_TRUST_PORT="${CODEX_IPHONE_TRUST_PORT:-5056}" \
  PUBLIC_HOSTNAME="${PUBLIC_HOSTNAME:-Iphone.Pro.local}" \
  PORT="${PORT:-5055}" \
  CODEX_IPHONE_CA_DER="${CODEX_IPHONE_CA_DER:-}" \
  CODEX_IPHONE_CA_MOBILECONFIG="${CODEX_IPHONE_CA_MOBILECONFIG:-}" \
  "$PYTHON" - <<'PY'
import html
import json
import os
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse

HOST = os.environ.get("HOST", "0.0.0.0")
PORT = int(os.environ.get("CODEX_IPHONE_TRUST_PORT", "5056"))
PUBLIC_HOSTNAME = os.environ.get("PUBLIC_HOSTNAME", "Iphone.Pro.local")
HTTPS_PORT = int(os.environ.get("PORT", "5055"))
CA_DER = Path(os.environ.get("CODEX_IPHONE_CA_DER", "")).expanduser()
CA_MOBILECONFIG = Path(os.environ.get("CODEX_IPHONE_CA_MOBILECONFIG", "")).expanduser()


class TrustProfileHandler(BaseHTTPRequestHandler):
    server_version = "CodexIPhoneTrust/1.0"

    def do_GET(self) -> None:
        path = urlparse(self.path).path
        if path in {"/", "/index.html"}:
            self.send_index()
            return
        if path == "/api/trust":
            self.send_json()
            return
        if path == "/codex-iphone-ca.cer":
            self.send_file(CA_DER, "application/x-x509-ca-cert", "codex-iphone-ca.cer")
            return
        if path == "/codex-iphone-ca.mobileconfig":
            self.send_file(CA_MOBILECONFIG, "application/x-apple-aspen-config", "codex-iphone-ca.mobileconfig")
            return
        self.send_error(HTTPStatus.NOT_FOUND, "Not found")

    def send_index(self) -> None:
        profile_url = f"http://{PUBLIC_HOSTNAME}:{PORT}/codex-iphone-ca.mobileconfig"
        cert_url = f"http://{PUBLIC_HOSTNAME}:{PORT}/codex-iphone-ca.cer"
        https_url = f"https://{PUBLIC_HOSTNAME}:{HTTPS_PORT}/"
        body = f"""<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Codex iPhone Trust</title>
  <style>
    body {{ font: -apple-system-body; background: #08090a; color: #f5f5f5; margin: 0; padding: 28px; }}
    main {{ max-width: 680px; margin: 0 auto; }}
    a {{ color: #8be18f; word-break: break-all; }}
    .card {{ border: 1px solid #34383d; border-radius: 8px; padding: 18px; margin-top: 18px; background: #111315; }}
    code {{ color: #d9dde2; }}
  </style>
</head>
<body>
  <main>
    <h1>Codex iPhone Local CA</h1>
    <p>Install this local trust profile before opening the HTTPS Codex iPhone target.</p>
    <div class="card">
      <p><a href="{html.escape(profile_url)}">Install codex-iphone-ca.mobileconfig</a></p>
      <p><a href="{html.escape(cert_url)}">Download codex-iphone-ca.cer</a></p>
    </div>
    <div class="card">
      <p>After installing the profile, enable full trust for <code>Codex iPhone Local CA</code> in iOS certificate trust settings, then open:</p>
      <p><a href="{html.escape(https_url)}">{html.escape(https_url)}</a></p>
    </div>
  </main>
</body>
</html>
"""
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body.encode("utf-8"))

    def send_json(self) -> None:
        payload = {
            "profile_url": f"http://{PUBLIC_HOSTNAME}:{PORT}/codex-iphone-ca.mobileconfig",
            "ca_cert_url": f"http://{PUBLIC_HOSTNAME}:{PORT}/codex-iphone-ca.cer",
            "https_url": f"https://{PUBLIC_HOSTNAME}:{HTTPS_PORT}/",
            "mobileconfig_available": CA_MOBILECONFIG.is_file(),
            "ca_cert_available": CA_DER.is_file(),
        }
        body = json.dumps(payload, indent=2, sort_keys=True).encode("utf-8")
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def send_file(self, path: Path, content_type: str, download_name: str) -> None:
        if not path.is_file():
            self.send_error(HTTPStatus.NOT_FOUND, "Trust artifact not found")
            return
        data = path.read_bytes()
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Disposition", f"attachment; filename={download_name}")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, format: str, *args: object) -> None:
        print("%s - - %s" % (self.address_string(), format % args))


ThreadingHTTPServer((HOST, PORT), TrustProfileHandler).serve_forever()
PY
