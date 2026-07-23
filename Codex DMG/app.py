from __future__ import annotations

import base64
import binascii
import hashlib
import io
import ipaddress
import json
import mimetypes
import os
import plistlib
import queue
import re
import secrets
import shlex
import shutil
import socket
import subprocess
import tempfile
import threading
import time
import urllib.parse
import urllib.request
from collections import deque
from dataclasses import dataclass
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any, Iterator

from flask import Flask, Response, after_this_request, jsonify, has_request_context, make_response, redirect, render_template, request, send_file, send_from_directory, stream_with_context
from werkzeug.datastructures import FileStorage
from werkzeug.utils import secure_filename


DEFAULT_DMG_PATH = "/Users/hishamhassan/Downloads/Codex.dmg"
DEFAULT_HOST = "0.0.0.0"
DEFAULT_PORT = 5055
DEFAULT_DEVICE_NAME = "iPhone Pro"
DEFAULT_PUBLIC_HOSTNAME = "Iphone.Pro.local"
DEFAULT_PUBLIC_SCHEME = "http"
DEFAULT_CODEX_CLI = "/Applications/Codex.app/Contents/Resources/codex"
DEFAULT_CODEX_CWD = "/Users/hishamhassan/Documents/Codex DMG"
TOKEN_COOKIE_NAME = "codex_iphone_session"
TOKEN_FILE_NAME = "codex-iphone.token"
COMMAND_TIMEOUT_SECONDS = 60
IPHONE_UPLOAD_DIR_NAME = "iphone-files"
IPHONE_UPLOAD_MANIFEST_NAME = ".codex-upload-manifest.json"
IPHONE_EXPORT_DIR_NAME = "host-exports"
IPHONE_EXPORT_MANIFEST_NAME = ".codex-export.json"
IPHONE_OPS_CONFIG_NAME = "ios-install-config.json"
IPHONE_OPS_WATCH_NAME = "ios-install-watch.json"
IPHONE_COMMAND_STATE_NAME = "iphone-command-state.json"
IPHONE_SESSION_STATE_NAME = "iphone-session-state.json"
MAX_IPHONE_FILE_ROWS = 120
MAX_IPHONE_BATCH_ROWS = 30
MAX_IPHONE_PREVIEW_BYTES = 256 * 1024
MAX_HOST_FILE_ROWS = 1_000
MAX_HOST_PREVIEW_BYTES = 1024 * 1024
MAX_HOST_WRITE_BYTES = 25 * 1024 * 1024
MAX_HOST_SHELL_COMMAND_CHARS = 100_000
MAX_HOST_SHELL_OUTPUT_CHARS = 1024 * 1024
MAX_HOST_SHELL_TIMEOUT_SECONDS = 900
MAX_IPHONE_OPS_OUTPUT_CHARS = 512 * 1024
MAX_IPHONE_OPS_TIMEOUT_SECONDS = 900
MAX_IPHONE_OPS_WATCH_SECONDS = 6 * 60 * 60
MAX_IPHONE_OPS_WATCH_EVENTS = 120
MAX_IPHONE_PROVISIONING_PROFILES = 100
MAX_IPHONE_COMMAND_ROWS = 100
MAX_IPHONE_COMMAND_BATCH = 50
MAX_IPHONE_COMMAND_ATTEMPTS = 3
IPHONE_COMMAND_LEASE_SECONDS = 4 * 60
IPHONE_SESSION_ACTIVE_SECONDS = 20
IPHONE_SESSION_MAX_AGE_SECONDS = 60 * 60
MAX_IPHONE_SESSION_ROWS = 20
MAX_IPHONE_WEBVIEW_SCRIPT_CHARS = 100_000
MAX_IPHONE_COMMAND_TEXT_CHARS = 100_000
MAX_IPHONE_COMMAND_PATH_CHARS = 4096
MAX_IPHONE_COMMAND_URL_CHARS = 4096
MAX_IPHONE_APP_DOCUMENT_PATHS = 50
MAX_IPHONE_APP_DOCUMENT_PATH_CHARS = 1024
MAX_IPHONE_GRANTED_FILE_ENTRIES = 1000
MAX_IPHONE_SPEECH_TEXT_CHARS = 1_000
MAX_IPHONE_HAPTIC_COUNT = 5
MAX_IPHONE_FETCH_BYTES = 1024 * 1024
MAX_IPHONE_REQUEST_BODY_CHARS = 256 * 1024
MAX_IPHONE_REQUEST_HEADER_CHARS = 4_096
MAX_IPHONE_NETWORK_TARGETS = 32
MAX_IPHONE_LOCAL_NETWORK_HOSTS = 128
MAX_IPHONE_LOCAL_NETWORK_PORTS = 8
MAX_IPHONE_LOCAL_NETWORK_TARGETS = 512
MAX_IPHONE_PHOTO_EXPORT_ASSETS = 50
MAX_IPHONE_PHOTO_MUTATION_ASSETS = 50
MAX_IPHONE_PHOTO_ALBUM_MUTATION_IDS = 50
MAX_IPHONE_PHOTO_ASSET_ID_CHARS = 512
MAX_IPHONE_CONTACT_MUTATION_IDS = 50
MAX_IPHONE_CONTACT_ID_CHARS = 256
MAX_IPHONE_BLUETOOTH_SCAN_SECONDS = 30
ALLOWED_IPHONE_HTTP_METHODS = {"GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"}

ALLOWED_IPHONE_COMMAND_SURFACES = {
    "camera",
    "video",
    "document-scan",
    "photos",
    "photos-library",
    "photos-export",
    "update-photos",
    "delete-photos",
    "create-photo-album",
    "update-photo-album",
    "delete-photo-album",
    "add-photos-to-album",
    "remove-photos-from-album",
    "clipboard",
    "set-clipboard",
    "set-clipboard-url",
    "set-clipboard-file",
    "export-file",
    "open-url",
    "run-shortcut",
    "share-text",
    "dial-phone",
    "compose-sms",
    "compose-email",
    "authenticate-owner",
    "open-settings",
    "notify",
    "vibrate",
    "speak-text",
    "play-audio",
    "media-library",
    "play-media-item",
    "media-control",
    "bluetooth-scan",
    "screen-snapshot",
    "webview-reload",
    "webview-navigate",
    "webview-evaluate",
    "fetch-url",
    "http-request",
    "network-probe",
    "local-network-scan",
    "save-file",
    "app-documents-list",
    "app-documents-export",
    "app-documents-delete",
    "granted-files-list",
    "granted-files-resync",
    "granted-files-clear",
    "granted-files-save",
    "granted-files-export",
    "granted-files-write-text",
    "granted-files-append-text",
    "granted-files-mkdir",
    "granted-files-delete",
    "granted-files-move",
    "save-media",
    "device-profile",
    "location",
    "contacts",
    "contacts-all",
    "add-contact",
    "update-contact",
    "delete-contact",
    "microphone",
    "sensors",
    "calendar",
    "reminders",
    "add-calendar-event",
    "add-reminder",
    "update-calendar-event",
    "delete-calendar-event",
    "update-reminder",
    "delete-reminder",
    "torch-toggle",
    "brightness-toggle",
    "keep-awake-toggle",
}

IPHONE_COMMAND_LABELS = {
    "camera": "Opening camera",
    "video": "Opening video",
    "document-scan": "Opening scanner",
    "photos": "Opening photos",
    "photos-library": "Cataloging photos",
    "photos-export": "Exporting photos",
    "update-photos": "Updating photos",
    "delete-photos": "Deleting photos",
    "create-photo-album": "Creating photo album",
    "update-photo-album": "Updating photo album",
    "delete-photo-album": "Deleting photo album",
    "add-photos-to-album": "Adding photos to album",
    "remove-photos-from-album": "Removing photos from album",
    "clipboard": "Reading clipboard",
    "set-clipboard": "Setting clipboard",
    "set-clipboard-url": "Copying URL",
    "set-clipboard-file": "Copying file",
    "export-file": "Exporting host file",
    "open-url": "Opening URL",
    "run-shortcut": "Running shortcut",
    "share-text": "Sharing text",
    "dial-phone": "Opening phone",
    "compose-sms": "Opening messages",
    "compose-email": "Opening mail",
    "authenticate-owner": "Authenticating owner",
    "open-settings": "Opening settings",
    "notify": "Posting notification",
    "vibrate": "Vibrating phone",
    "speak-text": "Speaking text",
    "play-audio": "Playing audio",
    "media-library": "Reading media library",
    "play-media-item": "Playing media item",
    "media-control": "Controlling media",
    "bluetooth-scan": "Scanning Bluetooth",
    "screen-snapshot": "Capturing screen",
    "webview-reload": "Reloading web view",
    "webview-navigate": "Navigating web view",
    "webview-evaluate": "Evaluating web JavaScript",
    "fetch-url": "Fetching from iPhone",
    "http-request": "Requesting from iPhone",
    "network-probe": "Probing network",
    "local-network-scan": "Scanning LAN",
    "save-file": "Saving host file",
    "app-documents-list": "Listing app files",
    "app-documents-export": "Exporting app files",
    "app-documents-delete": "Deleting app files",
    "granted-files-list": "Listing granted files",
    "granted-files-resync": "Resyncing granted files",
    "granted-files-clear": "Clearing granted files",
    "granted-files-save": "Saving into grant",
    "granted-files-export": "Exporting from grant",
    "granted-files-write-text": "Writing grant text",
    "granted-files-append-text": "Appending grant text",
    "granted-files-mkdir": "Making grant folder",
    "granted-files-delete": "Deleting from grant",
    "granted-files-move": "Moving in grant",
    "save-media": "Saving media",
    "device-profile": "Reading device",
    "location": "Reading location",
    "contacts": "Opening contacts",
    "contacts-all": "Exporting all contacts",
    "add-contact": "Adding contact",
    "update-contact": "Updating contact",
    "delete-contact": "Deleting contact",
    "microphone": "Recording audio",
    "sensors": "Reading sensors",
    "calendar": "Reading calendar",
    "reminders": "Reading reminders",
    "add-calendar-event": "Adding calendar event",
    "add-reminder": "Adding reminder",
    "update-calendar-event": "Updating calendar event",
    "delete-calendar-event": "Deleting calendar event",
    "update-reminder": "Updating reminder",
    "delete-reminder": "Deleting reminder",
    "torch-toggle": "Toggling torch",
    "brightness-toggle": "Toggling brightness",
    "keep-awake-toggle": "Toggling awake",
}

IPHONE_COMMAND_PRESETS = {
    "full-snapshot": [
        "device-profile",
        "granted-files-list",
        "location",
        "contacts-all",
        "photos-library",
        "clipboard",
        "sensors",
        "calendar",
        "reminders",
    ],
}

IPHONE_COMMAND_PRESET_LABELS = {
    "full-snapshot": "Full snapshot",
}
IPHONE_NATIVE_SESSION_AUTO_PRESET = "full-snapshot"

app = Flask(__name__)
_REPORT_CACHE: dict[str, Any] = {}
_REPORT_LOCK = threading.Lock()
_IPHONE_COMMAND_LOCK = threading.Lock()
_IPHONE_COMMAND_QUEUE: deque[dict[str, Any]] = deque(maxlen=MAX_IPHONE_COMMAND_ROWS)
_IPHONE_COMMAND_HISTORY: deque[dict[str, Any]] = deque(maxlen=MAX_IPHONE_COMMAND_ROWS)
_IPHONE_SESSION_LOCK = threading.Lock()
_IPHONE_SESSIONS: dict[str, dict[str, Any]] = {}


class CodexGatewayError(RuntimeError):
    pass


class CodexRpcError(CodexGatewayError):
    def __init__(self, error: dict[str, Any]):
        self.error = error
        super().__init__(error.get("message") or json.dumps(error))


class CodexAppServerGateway:
    def __init__(self) -> None:
        self._lock = threading.RLock()
        self._start_lock = threading.Lock()
        self._next_id = 1
        self._proc: subprocess.Popen[str] | None = None
        self._pending: dict[str, queue.Queue[dict[str, Any]]] = {}
        self._server_requests: dict[str, dict[str, Any]] = {}
        self._subscribers: set[queue.Queue[dict[str, Any]]] = set()
        self._events: deque[dict[str, Any]] = deque(maxlen=500)
        self._stderr_tail: deque[str] = deque(maxlen=80)
        self._active_turns: dict[str, str] = {}
        self._mcp_statuses: dict[str, dict[str, dict[str, Any]]] = {}
        self._started_at: str | None = None
        self._initialized = False
        self._initialize_result: dict[str, Any] | None = None
        self._last_error: str | None = None
        self._sequence = 0

    def _codex_cli(self) -> str:
        return os.environ.get("CODEX_CLI", DEFAULT_CODEX_CLI)

    def _default_cwd(self) -> str:
        return os.environ.get("CODEX_CWD", DEFAULT_CODEX_CWD)

    def _is_alive_locked(self) -> bool:
        return self._proc is not None and self._proc.poll() is None

    def _spawn_locked(self) -> None:
        codex_cli = self._codex_cli()
        if not Path(codex_cli).exists():
            raise CodexGatewayError(f"Codex CLI not found at {codex_cli}")

        self._pending.clear()
        self._server_requests.clear()
        self._active_turns.clear()
        self._mcp_statuses.clear()
        self._initialized = False
        self._initialize_result = None
        self._last_error = None

        cwd = self._default_cwd()
        popen_cwd = cwd if Path(cwd).exists() else None
        env = os.environ.copy()
        env.setdefault("PYTHONUNBUFFERED", "1")

        self._proc = subprocess.Popen(
            [codex_cli, "app-server"],
            cwd=popen_cwd,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1,
            env=env,
        )
        self._started_at = datetime.now().isoformat(timespec="seconds")
        threading.Thread(target=self._read_stdout, name="codex-app-server-stdout", daemon=True).start()
        threading.Thread(target=self._read_stderr, name="codex-app-server-stderr", daemon=True).start()

    def ensure_started(self) -> None:
        with self._start_lock:
            with self._lock:
                if not self._is_alive_locked():
                    self._spawn_locked()
                if self._initialized:
                    return

            result = self._send_request(
                "initialize",
                {
                    "clientInfo": {
                        "name": "codex_iphone_companion",
                        "title": "Codex iPhone Companion",
                        "version": "0.1.0",
                    },
                    "capabilities": {"experimentalApi": True},
                },
                timeout=45,
                ensure_started=False,
            )
            self._send_notification("initialized", {})
            with self._lock:
                self._initialized = True
                self._initialize_result = result

    def status(self, start: bool = False) -> dict[str, Any]:
        if start:
            self.ensure_started()
        with self._lock:
            alive = self._is_alive_locked()
            return {
                "running": alive,
                "initialized": self._initialized and alive,
                "pid": self._proc.pid if alive and self._proc else None,
                "started_at": self._started_at,
                "codex_cli": self._codex_cli(),
                "cwd": self._default_cwd(),
                "last_error": self._last_error,
                "stderr_tail": list(self._stderr_tail),
                "initialize": self._initialize_result,
                "pending_approvals": list(self._server_requests.values()),
                "active_turns": dict(self._active_turns),
                "mcp_statuses": self._mcp_snapshot_locked(),
            }

    def request(self, method: str, params: dict[str, Any] | None = None, timeout: int = 60) -> dict[str, Any]:
        return self._send_request(method, params or {}, timeout=timeout, ensure_started=True)

    def respond_to_server_request(self, request_id: str, result: dict[str, Any]) -> dict[str, Any]:
        self.ensure_started()
        with self._lock:
            if request_id not in self._server_requests:
                raise CodexGatewayError("Approval request is no longer pending.")
            self._write_locked({"id": request_id, "result": result})
            completed = self._server_requests.pop(request_id)
        self._publish(
            {
                "source": "iphone-gateway",
                "method": "approval/responded",
                "params": {"requestId": request_id, "method": completed.get("method"), "result": result},
            }
        )
        return {"ok": True, "requestId": request_id}

    def subscribe(self) -> queue.Queue[dict[str, Any]]:
        event_queue: queue.Queue[dict[str, Any]] = queue.Queue(maxsize=250)
        with self._lock:
            self._subscribers.add(event_queue)
        return event_queue

    def unsubscribe(self, event_queue: queue.Queue[dict[str, Any]]) -> None:
        with self._lock:
            self._subscribers.discard(event_queue)

    def snapshot_events(self) -> list[dict[str, Any]]:
        with self._lock:
            return list(self._events)

    def _send_request(
        self,
        method: str,
        params: dict[str, Any],
        timeout: int,
        ensure_started: bool,
    ) -> dict[str, Any]:
        if ensure_started:
            self.ensure_started()

        response_queue: queue.Queue[dict[str, Any]] = queue.Queue(maxsize=1)
        with self._lock:
            if not self._is_alive_locked():
                raise CodexGatewayError("Codex app-server is not running.")
            request_id = str(self._next_id)
            self._next_id += 1
            self._pending[request_id] = response_queue
            self._write_locked({"id": request_id, "method": method, "params": params})

        try:
            message = response_queue.get(timeout=timeout)
        except queue.Empty as exc:
            with self._lock:
                self._pending.pop(request_id, None)
            raise CodexGatewayError(f"Timed out waiting for {method}.") from exc

        if "error" in message:
            raise CodexRpcError(message["error"])
        result = message.get("result")
        return result if isinstance(result, dict) else {"value": result}

    def _send_notification(self, method: str, params: dict[str, Any]) -> None:
        with self._lock:
            if not self._is_alive_locked():
                raise CodexGatewayError("Codex app-server is not running.")
            self._write_locked({"method": method, "params": params})

    def _write_locked(self, message: dict[str, Any]) -> None:
        if not self._proc or not self._proc.stdin:
            raise CodexGatewayError("Codex app-server stdin is not available.")
        self._proc.stdin.write(json.dumps(message, separators=(",", ":")) + "\n")
        self._proc.stdin.flush()

    def _read_stdout(self) -> None:
        proc = self._proc
        if not proc or not proc.stdout:
            return
        try:
            for raw_line in proc.stdout:
                line = raw_line.strip()
                if not line:
                    continue
                try:
                    message = json.loads(line)
                except json.JSONDecodeError:
                    self._last_error = f"Non-JSON app-server output: {line[:240]}"
                    self._publish({"source": "codex", "method": "gateway/stdout", "params": {"line": line}})
                    continue
                self._handle_message(message)
        finally:
            self._mark_process_stopped("Codex app-server stdout closed.")

    def _read_stderr(self) -> None:
        proc = self._proc
        if not proc or not proc.stderr:
            return
        for raw_line in proc.stderr:
            line = raw_line.rstrip()
            if not line:
                continue
            with self._lock:
                self._stderr_tail.append(line)
            self._publish({"source": "codex", "method": "gateway/stderr", "params": {"line": line}})

    def _handle_message(self, message: dict[str, Any]) -> None:
        request_id = str(message.get("id")) if "id" in message else None
        if request_id is not None and ("result" in message or "error" in message) and "method" not in message:
            with self._lock:
                response_queue = self._pending.pop(request_id, None)
            if response_queue:
                response_queue.put(message)
            return

        if request_id is not None and "method" in message:
            entry = {
                "requestId": request_id,
                "method": message.get("method"),
                "params": message.get("params", {}),
                "receivedAt": datetime.now().isoformat(timespec="seconds"),
            }
            with self._lock:
                self._server_requests[request_id] = entry
            self._publish({"source": "codex", "method": "approval/requested", "params": entry, "raw": message})
            return

        method = message.get("method", "message")
        params = message.get("params") or {}
        self._update_mcp_state(method, params)
        self._update_turn_state(method, params)
        self._publish({"source": "codex", "method": method, "params": params, "raw": message})

    def _mcp_snapshot_locked(self) -> dict[str, Any]:
        return {
            thread_id: {name: dict(status) for name, status in statuses.items()}
            for thread_id, statuses in self._mcp_statuses.items()
        }

    def _update_mcp_state(self, method: str, params: dict[str, Any]) -> None:
        if method != "mcpServer/startupStatus/updated":
            return
        thread_id = str(params.get("threadId") or "global")
        name = str(params.get("name") or "unknown")
        with self._lock:
            self._mcp_statuses.setdefault(thread_id, {})[name] = {
                "status": params.get("status"),
                "error": params.get("error"),
                "receivedAt": datetime.now().isoformat(timespec="seconds"),
            }

    def _update_turn_state(self, method: str, params: dict[str, Any]) -> None:
        if method == "turn/started":
            turn = params.get("turn") or {}
            thread_id = turn.get("threadId") or params.get("threadId")
            turn_id = turn.get("id") or params.get("turnId")
            if thread_id and turn_id:
                with self._lock:
                    self._active_turns[str(thread_id)] = str(turn_id)
        elif method == "turn/completed":
            thread_id = params.get("threadId")
            turn_id = params.get("turnId") or params.get("turn", {}).get("id")
            with self._lock:
                if thread_id and self._active_turns.get(str(thread_id)) == str(turn_id):
                    self._active_turns.pop(str(thread_id), None)
                elif thread_id:
                    self._active_turns.pop(str(thread_id), None)

    def _publish(self, event: dict[str, Any]) -> None:
        event = dict(event)
        event.setdefault("receivedAt", datetime.now().isoformat(timespec="seconds"))
        with self._lock:
            self._sequence += 1
            event["sequence"] = self._sequence
            self._events.append(event)
            subscribers = list(self._subscribers)
        for subscriber in subscribers:
            try:
                subscriber.put_nowait(event)
            except queue.Full:
                pass

    def _mark_process_stopped(self, error: str) -> None:
        with self._lock:
            if self._proc and self._proc.poll() is None:
                return
            self._last_error = error
            self._initialized = False
            pending = list(self._pending.values())
            self._pending.clear()
        for response_queue in pending:
            response_queue.put({"error": {"code": -32000, "message": error}})
        self._publish({"source": "iphone-gateway", "method": "gateway/stopped", "params": {"error": error}})


CODEX_GATEWAY = CodexAppServerGateway()


@dataclass
class CommandResult:
    command: list[str]
    exit_code: int
    stdout: str
    stderr: str
    timed_out: bool = False

    @property
    def command_text(self) -> str:
        return shlex.join(self.command)

    def as_dict(self) -> dict[str, Any]:
        return {
            "command": self.command_text,
            "exit_code": self.exit_code,
            "stdout": self.stdout.strip(),
            "stderr": self.stderr.strip(),
            "timed_out": self.timed_out,
        }


def run_command(
    command: list[str],
    timeout: int = COMMAND_TIMEOUT_SECONDS,
    env: dict[str, str] | None = None,
    cwd: str | Path | None = None,
) -> CommandResult:
    def decode_output(value: bytes | str | None) -> str:
        if value is None:
            return ""
        if isinstance(value, str):
            return value
        return value.decode("utf-8", errors="replace")

    try:
        completed = subprocess.run(
            command,
            cwd=str(cwd) if cwd else None,
            env=env,
            capture_output=True,
            timeout=timeout,
            check=False,
        )
        return CommandResult(
            command=command,
            exit_code=completed.returncode,
            stdout=decode_output(completed.stdout),
            stderr=decode_output(completed.stderr),
        )
    except subprocess.TimeoutExpired as exc:
        return CommandResult(
            command=command,
            exit_code=124,
            stdout=decode_output(exc.stdout),
            stderr=decode_output(exc.stderr) or f"Timed out after {timeout} seconds.",
            timed_out=True,
        )


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def human_size(num_bytes: int | None) -> str:
    if num_bytes is None:
        return "unknown"
    size = float(num_bytes)
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if size < 1024 or unit == "TB":
            if unit == "B":
                return f"{int(size)} {unit}"
            return f"{size:.1f} {unit}"
        size /= 1024
    return f"{num_bytes} B"


def clean_hostname(value: str) -> str:
    value = value.strip()
    value = re.sub(r"^https?://", "", value, flags=re.IGNORECASE)
    value = value.split("/", 1)[0]
    if value.count(":") == 1:
        value = value.split(":", 1)[0]
    return value or DEFAULT_PUBLIC_HOSTNAME


def configured_port() -> int:
    return int(os.environ.get("PORT", DEFAULT_PORT))


def configured_ssl_context() -> tuple[str, str] | None:
    cert_path = (os.environ.get("CODEX_IPHONE_TLS_CERT") or os.environ.get("SSL_CERT_FILE") or "").strip()
    key_path = (os.environ.get("CODEX_IPHONE_TLS_KEY") or os.environ.get("SSL_KEY_FILE") or "").strip()
    if not cert_path and not key_path:
        return None
    if not cert_path or not key_path:
        raise RuntimeError("Both CODEX_IPHONE_TLS_CERT and CODEX_IPHONE_TLS_KEY are required for HTTPS.")
    cert = Path(cert_path).expanduser()
    key = Path(key_path).expanduser()
    if not cert.is_file():
        raise RuntimeError(f"TLS certificate not found: {cert}")
    if not key.is_file():
        raise RuntimeError(f"TLS key not found: {key}")
    return (str(cert), str(key))


def configured_tls_file(env_name: str) -> Path | None:
    value = os.environ.get(env_name, "").strip()
    if not value:
        return None
    path = Path(value).expanduser()
    return path if path.is_file() else None


def iphone_tls_artifacts(scheme: str, hostname: str, port: int) -> dict[str, Any]:
    cert_path = configured_tls_file("CODEX_IPHONE_TLS_CERT")
    key_path = configured_tls_file("CODEX_IPHONE_TLS_KEY")
    ca_der = configured_tls_file("CODEX_IPHONE_CA_DER")
    ca_cert = configured_tls_file("CODEX_IPHONE_CA_CERT")
    mobileconfig = configured_tls_file("CODEX_IPHONE_CA_MOBILECONFIG")
    ca_available = bool(ca_der or ca_cert)
    base_url = build_url(scheme, hostname, port)
    trust_port = int(os.environ.get("CODEX_IPHONE_TRUST_PORT", "5056"))
    trust_base_url = build_url("http", hostname, trust_port)
    return {
        "enabled": bool(cert_path and key_path),
        "scheme": scheme,
        "managed_ca_available": ca_available,
        "mobileconfig_available": bool(mobileconfig),
        "ca_cert_url": f"{base_url}codex-iphone-ca.cer" if ca_available else None,
        "mobileconfig_url": f"{base_url}codex-iphone-ca.mobileconfig" if mobileconfig else None,
        "trust_bootstrap_url": f"{trust_base_url}codex-iphone-ca.mobileconfig" if mobileconfig else None,
        "trust_bootstrap_page_url": trust_base_url if mobileconfig else None,
        "ios_trust_required": scheme == "https" and ca_available,
    }


def local_network_addresses() -> list[str]:
    def is_usable_lan_address(address: str) -> bool:
        return not (
            address.startswith("127.")
            or address.startswith("169.254.")
            or address == "0.0.0.0"
        )

    addresses: list[str] = []
    for interface in ("en0", "en1", "bridge100"):
        result = run_command(["ipconfig", "getifaddr", interface], timeout=5)
        if result.exit_code == 0:
            address = result.stdout.strip()
            if address and is_usable_lan_address(address) and address not in addresses:
                addresses.append(address)
    ifconfig_result = run_command(["ifconfig"], timeout=5)
    if ifconfig_result.exit_code == 0:
        for address in re.findall(r"\binet\s+(\d+\.\d+\.\d+\.\d+)\b", ifconfig_result.stdout):
            if is_usable_lan_address(address) and address not in addresses:
                addresses.append(address)
    return addresses


def default_local_network_cidr() -> str:
    for address in local_network_addresses():
        try:
            network = ipaddress.ip_network(f"{address}/24", strict=False)
        except ValueError:
            continue
        if network.version == 4:
            return str(network)
    return "auto"


def build_url(scheme: str, host: str, port: int) -> str:
    return f"{scheme}://{host}:{port}/"


def iphone_target() -> dict[str, Any]:
    port = configured_port()
    scheme = os.environ.get("PUBLIC_SCHEME", DEFAULT_PUBLIC_SCHEME).strip() or DEFAULT_PUBLIC_SCHEME
    hostname = clean_hostname(os.environ.get("PUBLIC_HOSTNAME", DEFAULT_PUBLIC_HOSTNAME))
    fallback_urls = [build_url(scheme, address, port) for address in local_network_addresses()]
    return {
        "device_name": os.environ.get("DEVICE_NAME", DEFAULT_DEVICE_NAME).strip() or DEFAULT_DEVICE_NAME,
        "hostname": hostname,
        "primary_url": build_url(scheme, hostname, port),
        "fallback_urls": fallback_urls,
        "port": port,
        "scheme": scheme,
        "server_bind": os.environ.get("HOST", DEFAULT_HOST),
        "tls": iphone_tls_artifacts(scheme, hostname, port),
    }


def codex_cwd() -> str:
    return os.environ.get("CODEX_CWD", DEFAULT_CODEX_CWD)


def codex_token_path() -> Path:
    configured = os.environ.get("CODEX_IPHONE_TOKEN_FILE")
    if configured:
        return Path(configured).expanduser()
    return Path.home() / "Library" / "Application Support" / "CodexIPhoneTarget" / TOKEN_FILE_NAME


def managed_target_dir() -> Path:
    configured = os.environ.get("CODEX_IPHONE_RUNTIME_DIR")
    if configured:
        return Path(configured).expanduser()
    return Path.home() / "Library" / "Application Support" / "CodexIPhoneTarget"


def iphone_upload_dir() -> Path:
    configured = os.environ.get("CODEX_IPHONE_UPLOAD_DIR")
    if configured:
        return Path(configured).expanduser()
    return managed_target_dir() / IPHONE_UPLOAD_DIR_NAME


def iphone_export_dir() -> Path:
    configured = os.environ.get("CODEX_IPHONE_EXPORT_DIR")
    if configured:
        return Path(configured).expanduser()
    return managed_target_dir() / IPHONE_EXPORT_DIR_NAME


def load_or_create_codex_token() -> str:
    token_path = codex_token_path()
    try:
        if token_path.exists():
            token = token_path.read_text(encoding="utf-8").strip()
            if token:
                return token
        token_path.parent.mkdir(parents=True, exist_ok=True)
        token = secrets.token_urlsafe(32)
        token_path.write_text(token + "\n", encoding="utf-8")
        try:
            token_path.chmod(0o600)
        except OSError:
            pass
        return token
    except OSError:
        return os.environ.get("CODEX_IPHONE_TOKEN", "")


def internet_probe(timeout: int = 5) -> dict[str, Any]:
    started = time.monotonic()
    probe_host = os.environ.get("CODEX_IPHONE_INTERNET_PROBE_HOST", "www.apple.com").strip() or "www.apple.com"
    probe_url = os.environ.get(
        "CODEX_IPHONE_INTERNET_PROBE_URL",
        f"https://{probe_host}/library/test/success.html",
    )
    try:
        with urllib.request.urlopen(probe_url, timeout=timeout) as response:
            status = int(getattr(response, "status", 0) or response.getcode())
        return {
            "checked": True,
            "reachable": 200 <= status < 500,
            "status": status,
            "url": probe_url,
            "latency_ms": round((time.monotonic() - started) * 1000),
        }
    except Exception as exc:
        socket_check = False
        socket_error = ""
        try:
            with socket.create_connection((probe_host, 443), timeout=timeout):
                socket_check = True
        except OSError as socket_exc:
            socket_error = str(socket_exc)
        return {
            "checked": True,
            "reachable": socket_check,
            "url": probe_url,
            "latency_ms": round((time.monotonic() - started) * 1000),
            "error": str(exc),
            "socket_error": socket_error,
        }


def ios_signing_status() -> dict[str, Any]:
    result = run_command(["security", "find-identity", "-v", "-p", "codesigning"], timeout=10)
    identity_lines = [
        line.strip()
        for line in result.stdout.splitlines()
        if re.search(r'"(Apple Development|iPhone Developer):', line)
    ]
    identity_team_ids = sorted(
        {
            match.group(1)
            for line in identity_lines
            for match in [re.search(r"\(([A-Z0-9]{10})\)\"?$", line)]
            if match
        }
    )
    team_id = os.environ.get("CODEX_IOS_DEVELOPMENT_TEAM", "").strip() or str(load_iphone_ops_config().get("team") or "").strip()
    xcode_version = run_command(["xcodebuild", "-version"], timeout=10)
    xcode_select = run_command(["xcode-select", "-p"], timeout=10)
    missing: list[str] = []
    if not team_id:
        missing.append("CODEX_IOS_DEVELOPMENT_TEAM")
    if not identity_lines:
        missing.append("Apple Development signing identity")
    return {
        "checked": True,
        "ready": not missing,
        "development_team_configured": bool(team_id),
        "development_team": team_id,
        "development_identity_count": len(identity_lines),
        "development_identity_labels": [
            re.sub(r"^\s*\d+\)\s+[A-Fa-f0-9]+\s+", "", line).strip()
            for line in identity_lines[:5]
        ],
        "development_identity_team_ids": identity_team_ids,
        "missing": missing,
        "requires": [
            "CODEX_IOS_DEVELOPMENT_TEAM",
            "Apple Development signing identity",
        ],
        "next_steps": [
            "Sign in to Xcode with an Apple Developer account.",
            "Create or download an Apple Development certificate into the login keychain.",
            "Rerun with CODEX_IOS_DEVELOPMENT_TEAM=<team-id> and CODEX_IOS_BUNDLE_ID=<unique.bundle.id>.",
        ],
        "preflight_helper": "scripts/iphone_wrapper_preflight.sh",
        "command": {
            "exit_code": result.exit_code,
            "timed_out": result.timed_out,
        },
        "xcode": {
            "version": xcode_version.stdout.strip(),
            "developer_dir": xcode_select.stdout.strip(),
            "version_exit_code": xcode_version.exit_code,
            "developer_dir_exit_code": xcode_select.exit_code,
        },
    }


def devicectl_details_probe(device_query: str, timeout: int = 45) -> dict[str, Any]:
    query = str(device_query or "").strip()
    if not query:
        return {"ok": False, "error": "No CoreDevice query was available."}
    output_path = ""
    try:
        with tempfile.NamedTemporaryFile(prefix="codex-iphone-details-", suffix=".json", delete=False) as handle:
            output_path = handle.name
        result = run_command(
            ["xcrun", "devicectl", "device", "info", "details", "--device", query, "--json-output", output_path],
            timeout=timeout,
        )
        payload = None
        try:
            if Path(output_path).is_file() and Path(output_path).stat().st_size:
                payload = json.loads(Path(output_path).read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            payload = {"parse_error": str(exc)}
        info = payload.get("info") if isinstance(payload, dict) else {}
        details = payload.get("result") if isinstance(payload, dict) else {}
        device_props = details.get("deviceProperties") if isinstance(details, dict) else {}
        hardware = details.get("hardwareProperties") if isinstance(details, dict) else {}
        connection = {}
        if isinstance(device_props, dict):
            connection = device_props.get("connectionProperties") or {}
        if not connection and isinstance(details, dict):
            connection = details.get("connectionProperties") or {}
        return {
            "ok": result.exit_code == 0 and not result.timed_out and (not info or info.get("outcome") == "success"),
            "query": query,
            "command": {
                "exit_code": result.exit_code,
                "timed_out": result.timed_out,
                "stderr": result.stderr.strip(),
            },
            "connection": connection if isinstance(connection, dict) else {},
            "device_properties": device_props if isinstance(device_props, dict) else {},
            "hardware_properties": hardware if isinstance(hardware, dict) else {},
            "outcome": info.get("outcome") if isinstance(info, dict) else None,
        }
    finally:
        if output_path:
            try:
                Path(output_path).unlink()
            except OSError:
                pass


def coredevice_query_for_record(device: dict[str, Any], hardware: dict[str, Any], props: dict[str, Any]) -> str:
    return str(
        device.get("identifier")
        or hardware.get("udid")
        or props.get("name")
        or hardware.get("serialNumber")
        or ""
    ).strip()


def paired_ios_devices() -> dict[str, Any]:
    output_path = ""
    try:
        with tempfile.NamedTemporaryFile(prefix="codex-iphone-devices-", suffix=".json", delete=False) as handle:
            output_path = handle.name
        result = run_command(["xcrun", "devicectl", "list", "devices", "--json-output", output_path], timeout=20)
        devices: list[dict[str, Any]] = []
        if result.exit_code == 0:
            with open(output_path, "r", encoding="utf-8") as handle:
                payload = json.load(handle)
            for device in payload.get("result", {}).get("devices", []):
                hardware = device.get("hardwareProperties") or {}
                connection = device.get("connectionProperties") or {}
                props = device.get("deviceProperties") or {}
                if hardware.get("platform") != "iOS" or hardware.get("reality") != "physical":
                    continue
                pairing = str(connection.get("pairingState") or "").lower()
                tunnel_state = str(connection.get("tunnelState") or "unknown")
                paired_state = "paired" in pairing
                devicectl_available = paired_state and tunnel_state.lower() not in {"unavailable", "disconnected"}
                warm_probe: dict[str, Any] | None = None
                if paired_state and not devicectl_available:
                    warm_probe = devicectl_details_probe(coredevice_query_for_record(device, hardware, props))
                    warm_connection = warm_probe.get("connection") if isinstance(warm_probe, dict) else {}
                    warm_props = warm_probe.get("device_properties") if isinstance(warm_probe, dict) else {}
                    warm_hardware = warm_probe.get("hardware_properties") if isinstance(warm_probe, dict) else {}
                    if isinstance(warm_connection, dict) and warm_connection:
                        connection = {**connection, **warm_connection}
                        tunnel_state = str(connection.get("tunnelState") or tunnel_state)
                    if isinstance(warm_props, dict) and warm_props:
                        props = {**props, **warm_props}
                    if isinstance(warm_hardware, dict) and warm_hardware:
                        hardware = {**hardware, **warm_hardware}
                    devicectl_available = bool(
                        warm_probe.get("ok")
                        and tunnel_state.lower() not in {"unavailable", "disconnected", "unknown"}
                    )
                record = {
                    "name": props.get("name") or hardware.get("marketingName") or "iPhone",
                    "model": hardware.get("marketingName") or hardware.get("productType") or "iPhone",
                    "udid": hardware.get("udid") or "",
                    "serial_number": hardware.get("serialNumber") or "",
                    "identifier": device.get("identifier") or "",
                    "paired": paired_state,
                    "devicectl_available": devicectl_available,
                    "developer_mode": props.get("developerModeStatus") or "unknown",
                    "transport": connection.get("transportType") or "unknown",
                    "tunnel_state": tunnel_state,
                    "last_connection": connection.get("lastConnectionDate") or "",
                    "ddi_services_available": bool(props.get("ddiServicesAvailable")),
                    "os": props.get("osVersionNumber") or "",
                }
                if warm_probe:
                    record["coredevice_warm_probe"] = {
                        "ok": bool(warm_probe.get("ok")),
                        "query": warm_probe.get("query"),
                        "outcome": warm_probe.get("outcome"),
                        "command": warm_probe.get("command"),
                        "tunnel_state": tunnel_state,
                        "ddi_services_available": bool(props.get("ddiServicesAvailable")),
                    }
                devices.append(
                    record
                )
        paired = [device for device in devices if device.get("paired")]
        available = [device for device in paired if device.get("devicectl_available")]
        return {
            "checked": True,
            "ready": bool(available),
            "paired_count": len(paired),
            "available_count": len(available),
            "devices": devices,
            "command": {
                "exit_code": result.exit_code,
                "timed_out": result.timed_out,
                "stderr": result.stderr.strip(),
            },
        }
    except Exception as exc:
        return {
            "checked": True,
            "ready": False,
            "paired_count": 0,
            "devices": [],
            "error": str(exc),
        }
    finally:
        if output_path:
            try:
                Path(output_path).unlink()
            except OSError:
                pass


def iphone_native_readiness(probe: bool = False) -> dict[str, Any]:
    if not probe:
        return {
            "checked": False,
            "ready": None,
            "mode": "wkwebview-wrapper",
            "install_helper": "scripts/install_iphone_wrapper.sh",
            "ops_endpoint": "/api/iphone/ops",
        }
    devices = paired_ios_devices()
    signing = ios_signing_status()
    return {
        "checked": True,
        "ready": bool(devices.get("ready") and signing.get("ready")),
        "mode": "wkwebview-wrapper",
        "install_helper": "scripts/install_iphone_wrapper.sh",
        "ops_endpoint": "/api/iphone/ops",
        "devices": devices,
        "signing": signing,
        "folder_picker": {
            "ios_safari": "not available",
            "wkwebview_native_bridge": "available after signed wrapper install",
        },
        "document_import": {
            "pwa_share_target": "available for installed PWAs on browsers that expose Web Share Target",
            "open_in_codex": "available after signed wrapper install",
            "share_sheet_files": "uploads through the same host bridge without pairing in default mode",
        },
        "host_commands": {
            "queue": "available while the signed wrapper web view is foregrounded",
            "endpoint": "/api/iphone/commands",
            "batch_endpoint": "/api/iphone/commands/batch",
            "execution": "foreground WKWebView polls and dispatches supported native surfaces",
        },
        "host_exports": {
            "staging": "Mac-side Codex can stage any readable host file for native iOS share/save export",
            "endpoint": "/api/iphone/exports",
            "execution": "foreground WKWebView downloads the staged copy and presents the iOS share sheet",
        },
        "phone_surfaces": {
            "webview_reload_navigate": "available after signed wrapper install while the app is foregrounded",
            "webview_javascript_evaluate": "available after signed wrapper install while the app is foregrounded",
            "camera_capture": "available after signed wrapper install",
            "video_capture": "available after signed wrapper install on devices with camera video support",
            "document_scan": "available after signed wrapper install on devices that support VisionKit scanning",
            "photo_library": "available after signed wrapper install",
            "photo_library_catalog": "available after signed wrapper install with Photos read access",
            "photo_library_asset_export": "available after signed wrapper install with Photos read access; exports selected or latest PhotoKit assets",
            "photo_library_update_delete": "available after signed wrapper install with Photos read/write access and explicit PhotoKit local identifiers",
            "photo_album_update_delete": "available after signed wrapper install with Photos read/write access and explicit PhotoKit album identifiers",
            "clipboard_import": "available after signed wrapper install for text, URL, image, and readable data representations",
            "clipboard_data_import": "available after signed wrapper install for arbitrary readable pasteboard data representations",
            "clipboard_export": "available after signed wrapper install while the app is foregrounded",
            "clipboard_url_export": "available after signed wrapper install while the app is foregrounded",
            "clipboard_file_export": "available after signed wrapper install while the app is foregrounded",
            "host_file_export": "available after signed wrapper install while the app is foregrounded",
            "url_open": "available after signed wrapper install while the app is foregrounded",
            "shortcuts_run": "available after signed wrapper install using the iOS Shortcuts URL scheme",
            "native_share_text": "available after signed wrapper install while the app is foregrounded",
            "phone_dialer": "available after signed wrapper install; iOS still requires user confirmation before calling",
            "messages_compose": "available after signed wrapper install; iOS still requires user confirmation before sending",
            "mail_compose": "available after signed wrapper install; iOS still requires user confirmation before sending",
            "owner_authentication": "available after signed wrapper install with Face ID, Touch ID, or device passcode",
            "app_settings": "available after signed wrapper install while the app is foregrounded",
            "local_notification": "available after signed wrapper install with notification permission",
            "haptics": "available after signed wrapper install while the app is foregrounded",
            "speech_synthesis": "available after signed wrapper install while the app is foregrounded",
            "audio_playback": "available after signed wrapper install while the app is foregrounded",
            "media_library": "available after signed wrapper install with Media Library permission",
            "media_playback_control": "available after signed wrapper install for foreground app music player control",
            "bluetooth_scan": "available after signed wrapper install with Bluetooth permission while foregrounded",
            "screen_snapshot": "available after signed wrapper install while the app is foregrounded",
            "iphone_network_fetch": "available after signed wrapper install using iPhone URLSession networking",
            "iphone_http_request": "available after signed wrapper install using iPhone URLSession networking with methods, headers, and body",
            "iphone_tcp_network_probe": "available after signed wrapper install using iPhone Network.framework TCP reachability",
            "iphone_local_network_scan": "available after signed wrapper install using iPhone Network.framework TCP probes against a bounded LAN host/port set",
            "app_documents_save": "available after signed wrapper install; saves staged host files into the app Documents container",
            "app_documents_list_export_delete": "available after signed wrapper install; lists, exports, and deletes files under the app Documents/CodexHostFiles container",
            "granted_files_list_resync_clear": "available after signed wrapper install; lists, resyncs, and clears persisted picker grants and copied cache fallbacks",
            "granted_files_save": "available after signed wrapper install; writes staged host files into a previously granted iOS folder",
            "granted_files_export": "available after signed wrapper install; exports selected files or folders from a previously granted iOS folder",
            "granted_files_text_write": "available after signed wrapper install; writes or appends text content inside a previously granted iOS folder",
            "granted_files_mutate": "available after signed wrapper install; creates, deletes, and moves paths inside a previously granted iOS folder",
            "photo_library_save": "available after signed wrapper install with add-only Photos permission",
            "device_profile": "available after signed wrapper install",
            "location_snapshot": "available after signed wrapper install",
            "contacts_import": "available after signed wrapper install",
            "contacts_full_export": "available after signed wrapper install with Contacts permission",
            "contacts_write": "available after signed wrapper install with Contacts permission",
            "contacts_update": "available after signed wrapper install with Contacts permission and explicit contact identifier",
            "contacts_delete": "available after signed wrapper install with Contacts permission and explicit contact identifiers",
            "microphone_audio": "available after signed wrapper install",
            "motion_sensors": "available after signed wrapper install",
            "calendar_export": "available after signed wrapper install",
            "reminders_export": "available after signed wrapper install",
            "calendar_write": "available after signed wrapper install with calendar write access",
            "reminder_write": "available after signed wrapper install with reminders write access",
            "calendar_update_delete": "available after signed wrapper install with calendar write access and explicit event identifiers",
            "reminder_update_delete": "available after signed wrapper install with reminders write access and explicit reminder identifiers",
            "torch_control": "available after signed wrapper install on devices with a torch",
            "brightness_control": "available after signed wrapper install while the app is foregrounded",
            "keep_awake_control": "available after signed wrapper install while the app is foregrounded",
        },
        "cached_selections": {
            "native_cache": "available after signed wrapper install",
            "resync": "reuses active iOS picker grants during the wrapper session, with bookmark metadata and copied-cache fallback",
        },
    }


IPHONE_OPS_CONFIG_FIELDS = {
    "team": "CODEX_IOS_DEVELOPMENT_TEAM",
    "bundle_id": "CODEX_IOS_BUNDLE_ID",
    "device": "CODEX_IOS_DEVICE",
    "configuration": "CODEX_IOS_CONFIGURATION",
    "scheme": "CODEX_IOS_SCHEME",
    "primary_endpoint": "CODEX_IOS_PRIMARY_ENDPOINT",
    "fallback_endpoints": "CODEX_IOS_FALLBACK_ENDPOINTS",
    "target_url": "CODEX_IOS_TARGET_URL",
}


def iphone_ops_config_path() -> Path:
    return managed_target_dir() / IPHONE_OPS_CONFIG_NAME


def iphone_ops_watch_path() -> Path:
    return managed_target_dir() / IPHONE_OPS_WATCH_NAME


def clean_iphone_ops_config_value(value: Any, max_chars: int = 4096) -> str:
    text = str(value or "").strip()
    if "\x00" in text:
        return ""
    return text[:max_chars]


def load_iphone_ops_config() -> dict[str, Any]:
    path = iphone_ops_config_path()
    try:
        if not path.is_file():
            return {}
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {}
    if not isinstance(payload, dict):
        return {}
    config: dict[str, Any] = {}
    for key in IPHONE_OPS_CONFIG_FIELDS:
        value = clean_iphone_ops_config_value(payload.get(key))
        if value:
            config[key] = value
    if clean_iphone_ops_config_value(payload.get("updated_at")):
        config["updated_at"] = clean_iphone_ops_config_value(payload.get("updated_at"), max_chars=64)
    return config


def save_iphone_ops_config(body: dict[str, Any]) -> dict[str, Any]:
    config = load_iphone_ops_config()
    aliases = {
        "development_team": "team",
        "bundle": "bundle_id",
        "udid": "device",
        "identifier": "device",
    }
    for source, target in aliases.items():
        if source in body and target not in body:
            body[target] = body.get(source)
    for key in IPHONE_OPS_CONFIG_FIELDS:
        if key not in body:
            continue
        value = clean_iphone_ops_config_value(body.get(key))
        if value:
            config[key] = value
        else:
            config.pop(key, None)
    config["updated_at"] = datetime.now().isoformat(timespec="seconds")
    path = iphone_ops_config_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(config, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    try:
        path.chmod(0o600)
    except OSError:
        pass
    return {"ok": True, "config": config, "path": str(path)}


def provisioning_profiles_dir() -> Path:
    return Path.home() / "Library" / "MobileDevice" / "Provisioning Profiles"


def plist_json_value(value: Any) -> Any:
    if isinstance(value, datetime):
        return value.isoformat(timespec="seconds")
    if isinstance(value, bytes):
        return base64.b64encode(value).decode("ascii")
    if isinstance(value, list):
        return [plist_json_value(item) for item in value]
    if isinstance(value, dict):
        return {str(key): plist_json_value(item) for key, item in value.items()}
    return value


def profile_bundle_matches(profile_bundle: str, bundle_id: str) -> bool | None:
    if not bundle_id or not profile_bundle:
        return None
    if profile_bundle.endswith(".*"):
        return bundle_id.startswith(profile_bundle[:-1])
    return profile_bundle == bundle_id


def decode_provisioning_profile(path: Path, bundle_id: str, device_udids: set[str]) -> dict[str, Any]:
    result = run_command(["security", "cms", "-D", "-i", str(path)], timeout=15)
    record: dict[str, Any] = {
        "path": str(path),
        "name": path.name,
        "ok": result.exit_code == 0 and not result.timed_out,
        "command": {
            "exit_code": result.exit_code,
            "timed_out": result.timed_out,
            "stderr": result.stderr.strip(),
        },
    }
    if not record["ok"]:
        return record
    try:
        payload = plistlib.loads(result.stdout.encode("utf-8", errors="replace"))
    except Exception as exc:
        record.update({"ok": False, "error": f"Could not parse provisioning profile plist: {exc}"})
        return record
    entitlements = payload.get("Entitlements") or {}
    application_identifier = str(entitlements.get("application-identifier") or "")
    profile_bundle = application_identifier.split(".", 1)[1] if "." in application_identifier else ""
    team_ids = payload.get("TeamIdentifier") or []
    if isinstance(team_ids, str):
        team_ids = [team_ids]
    team_id = str(entitlements.get("com.apple.developer.team-identifier") or (team_ids[0] if team_ids else ""))
    provisioned_devices = payload.get("ProvisionedDevices") or []
    if not isinstance(provisioned_devices, list):
        provisioned_devices = []
    expiration = payload.get("ExpirationDate")
    expired = bool(isinstance(expiration, datetime) and expiration < datetime.now(expiration.tzinfo))
    record.update(
        {
            "uuid": payload.get("UUID") or "",
            "profile_name": payload.get("Name") or "",
            "app_id_name": payload.get("AppIDName") or "",
            "team_name": payload.get("TeamName") or "",
            "team_id": team_id,
            "team_ids": [str(item) for item in team_ids if str(item)],
            "application_identifier": application_identifier,
            "bundle_id": profile_bundle,
            "bundle_matches_saved": profile_bundle_matches(profile_bundle, bundle_id),
            "platform": plist_json_value(payload.get("Platform") or []),
            "creation_date": plist_json_value(payload.get("CreationDate")),
            "expiration_date": plist_json_value(expiration),
            "expired": expired,
            "provisions_all_devices": bool(payload.get("ProvisionsAllDevices")),
            "provisioned_devices_count": len(provisioned_devices),
            "includes_configured_device": bool(device_udids and any(str(item) in device_udids for item in provisioned_devices)),
            "entitlement_keys": sorted(str(key) for key in entitlements.keys()),
        }
    )
    return record


def scan_provisioning_profiles(bundle_id: str, device_udids: set[str]) -> dict[str, Any]:
    directory = provisioning_profiles_dir()
    if not directory.is_dir():
        return {
            "checked": True,
            "directory": str(directory),
            "exists": False,
            "count": 0,
            "profiles": [],
            "team_ids": [],
            "matching_profiles": [],
        }
    paths = sorted(
        [
            path
            for path in directory.iterdir()
            if path.is_file() and path.suffix in {".mobileprovision", ".provisionprofile"}
        ],
        key=lambda item: item.stat().st_mtime,
        reverse=True,
    )[:MAX_IPHONE_PROVISIONING_PROFILES]
    profiles = [decode_provisioning_profile(path, bundle_id, device_udids) for path in paths]
    team_ids = sorted({team_id for profile in profiles for team_id in profile.get("team_ids", []) if team_id})
    matching_profiles = [
        profile
        for profile in profiles
        if profile.get("bundle_matches_saved") is True and not profile.get("expired")
    ]
    return {
        "checked": True,
        "directory": str(directory),
        "exists": True,
        "count": len(paths),
        "profiles": profiles,
        "team_ids": team_ids,
        "matching_profiles": matching_profiles[:10],
    }


def iphone_ops_default_bundle_id() -> str:
    config = load_iphone_ops_config()
    return (
        os.environ.get("CODEX_IOS_BUNDLE_ID", "").strip()
        or str(config.get("bundle_id") or "").strip()
        or "local.codex.iphone"
    )


def iphone_ops_source_root() -> Path:
    candidates = [
        os.environ.get("CODEX_IPHONE_SOURCE_ROOT", ""),
        codex_cwd(),
        str(Path(__file__).resolve().parent),
    ]
    for raw in candidates:
        root = Path(raw).expanduser().resolve(strict=False)
        if (root / "scripts" / "iphone_wrapper_preflight.sh").is_file() and (root / "ios" / "CodexIPhone").exists():
            return root
    return Path(__file__).resolve().parent


def iphone_ops_script(name: str) -> Path:
    path = iphone_ops_source_root() / "scripts" / name
    if not path.is_file():
        raise FileNotFoundError(f"iPhone ops script was not found: {path}")
    return path


def parse_json_text(value: str) -> Any | None:
    text = value.strip()
    if not text:
        return None
    for candidate in (text, text[text.find("{") : text.rfind("}") + 1] if "{" in text and "}" in text else ""):
        if not candidate:
            continue
        try:
            return json.loads(candidate)
        except json.JSONDecodeError:
            continue
    return None


def iphone_ops_command_report(result: CommandResult, max_chars: int = MAX_IPHONE_OPS_OUTPUT_CHARS) -> dict[str, Any]:
    stdout, stdout_truncated = truncated_text(result.stdout.strip(), max_chars)
    stderr, stderr_truncated = truncated_text(result.stderr.strip(), max_chars)
    return {
        "command": result.command_text,
        "exit_code": result.exit_code,
        "stdout": stdout,
        "stderr": stderr,
        "stdout_truncated": stdout_truncated,
        "stderr_truncated": stderr_truncated,
        "timed_out": result.timed_out,
    }


def iphone_ops_env(body: dict[str, Any] | None = None) -> dict[str, str]:
    body = body or {}
    target = iphone_target()
    config = load_iphone_ops_config()
    env = dict(os.environ)
    env.update(
        {
            "PUBLIC_SCHEME": str(target.get("scheme") or DEFAULT_PUBLIC_SCHEME),
            "PUBLIC_HOSTNAME": str(target.get("hostname") or DEFAULT_PUBLIC_HOSTNAME),
            "PORT": str(target.get("port") or DEFAULT_PORT),
            "CODEX_IOS_PRIMARY_ENDPOINT": str(target.get("primary_url") or ""),
        }
    )
    if target.get("scheme") == "https":
        if not env.get("CODEX_IPHONE_CURL_INSECURE"):
            env["CODEX_IPHONE_CURL_INSECURE"] = "1"

    for key, env_name in IPHONE_OPS_CONFIG_FIELDS.items():
        value = clean_iphone_ops_config_value(config.get(key))
        if value and not env.get(env_name):
            env[env_name] = value

    aliases = {
        "team": "CODEX_IOS_DEVELOPMENT_TEAM",
        "development_team": "CODEX_IOS_DEVELOPMENT_TEAM",
        "bundle": "CODEX_IOS_BUNDLE_ID",
        "bundle_id": "CODEX_IOS_BUNDLE_ID",
        "device": "CODEX_IOS_DEVICE",
        "udid": "CODEX_IOS_DEVICE",
        "identifier": "CODEX_IOS_DEVICE",
        "configuration": "CODEX_IOS_CONFIGURATION",
        "scheme": "CODEX_IOS_SCHEME",
        "primary_endpoint": "CODEX_IOS_PRIMARY_ENDPOINT",
        "fallback_endpoints": "CODEX_IOS_FALLBACK_ENDPOINTS",
        "target_url": "CODEX_IOS_TARGET_URL",
        "preflight_build": "CODEX_IOS_PREFLIGHT_BUILD",
    }
    for field, env_name in aliases.items():
        raw = body.get(field)
        if raw is not None and str(raw).strip():
            env[env_name] = str(raw).strip()

    raw_env = body.get("env")
    if isinstance(raw_env, dict):
        for key, raw_value in raw_env.items():
            name = str(key or "").strip()
            if not name or "=" in name or "\x00" in name:
                continue
            env[name] = str(raw_value)
    return env


def first_paired_ios_device(devices_payload: dict[str, Any]) -> dict[str, Any] | None:
    for device in devices_payload.get("devices", []):
        if device.get("paired"):
            return device
    return None


def ios_device_candidates(device: dict[str, Any]) -> set[str]:
    return {
        str(device.get("name") or "").lower(),
        str(device.get("model") or "").lower(),
        str(device.get("udid") or "").lower(),
        str(device.get("identifier") or "").lower(),
        str(device.get("serial_number") or "").lower(),
    }


def requested_ios_device(
    body: dict[str, Any] | None = None,
    require_available: bool = False,
) -> tuple[dict[str, Any], dict[str, Any]]:
    body = body or {}
    devices_payload = paired_ios_devices()
    paired = [device for device in devices_payload.get("devices", []) if device.get("paired")]
    if not paired:
        raise ValueError("No paired physical iOS device was found. Connect and trust the iPhone first.")

    requested = str(body.get("device") or body.get("udid") or body.get("identifier") or "").strip().lower()
    if not requested:
        for device in paired:
            if device.get("devicectl_available"):
                return device, devices_payload
        if require_available:
            raise ValueError("A paired iPhone is visible, but CoreDevice is not currently available. Connect/unlock the iPhone and wait for the CoreDevice tunnel before launching.")
        return paired[0], devices_payload

    for device in paired:
        if requested in ios_device_candidates(device):
            if require_available and not device.get("devicectl_available"):
                raise ValueError("The requested iPhone is paired, but CoreDevice is not currently available. Connect/unlock it and wait for the CoreDevice tunnel before launching.")
            return device, devices_payload
    raise ValueError(f"Requested iOS device was not paired or visible: {requested}")


def selected_ios_device(body: dict[str, Any] | None = None) -> tuple[dict[str, Any], dict[str, Any]]:
    return requested_ios_device(body, require_available=True)


def iphone_ops_device_query(device: dict[str, Any], body: dict[str, Any] | None = None) -> str:
    body = body or {}
    requested = str(body.get("device") or body.get("udid") or body.get("identifier") or "").strip()
    return requested or str(device.get("name") or device.get("udid") or device.get("identifier") or "").strip()


def run_devicectl_json(arguments: list[str], timeout: int = COMMAND_TIMEOUT_SECONDS) -> dict[str, Any]:
    output_path = ""
    try:
        with tempfile.NamedTemporaryFile(prefix="codex-iphone-devicectl-", suffix=".json", delete=False) as handle:
            output_path = handle.name
        result = run_command(["xcrun", "devicectl", *arguments, "--json-output", output_path], timeout=timeout)
        payload = None
        try:
            if Path(output_path).is_file() and Path(output_path).stat().st_size:
                payload = json.loads(Path(output_path).read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            payload = {"parse_error": str(exc)}
        return {
            "ok": result.exit_code == 0 and not result.timed_out,
            "command": iphone_ops_command_report(result),
            "json": payload,
        }
    finally:
        if output_path:
            try:
                Path(output_path).unlink()
            except OSError:
                pass


def iphone_ops_usb_probe(devices_payload: dict[str, Any]) -> dict[str, Any]:
    result = run_command(["system_profiler", "SPUSBDataType", "-json"], timeout=25)
    paired_devices = devices_payload.get("devices", []) if isinstance(devices_payload, dict) else []
    known_tokens = {
        str(device.get("serial_number") or "").lower()
        for device in paired_devices
        if str(device.get("serial_number") or "").strip()
    }
    known_tokens.update(
        str(device.get("udid") or "").lower()
        for device in paired_devices
        if str(device.get("udid") or "").strip()
    )
    known_tokens.update(
        str(device.get("name") or "").lower()
        for device in paired_devices
        if str(device.get("name") or "").strip()
    )
    matches: list[dict[str, Any]] = []
    payload = parse_json_text(result.stdout) if result.exit_code == 0 else None

    def visit(value: Any, path: str = "") -> None:
        if isinstance(value, dict):
            fields = {
                key: value.get(key)
                for key in ("_name", "manufacturer", "serial_num", "vendor_id", "product_id", "location_id")
                if key in value
            }
            text = " ".join(str(item or "") for item in fields.values()).lower()
            is_phone = "iphone" in text or "ipad" in text or "apple mobile" in text or any(token and token in text for token in known_tokens)
            if is_phone:
                record = dict(fields)
                record["path"] = path
                matches.append(record)
            for index, child in enumerate(value.get("_items", []) or []):
                visit(child, f"{path}/{index}" if path else str(index))
        elif isinstance(value, list):
            for index, child in enumerate(value):
                visit(child, f"{path}/{index}" if path else str(index))

    if payload is not None:
        visit(payload)

    return {
        "checked": True,
        "connected": bool(matches),
        "iphone_like_count": len(matches),
        "matches": matches[:10],
        "command": iphone_ops_command_report(result, max_chars=64_000),
    }


def iphone_ops_process_probe() -> dict[str, Any]:
    result = run_command(["ps", "-axo", "pid,comm,args"], timeout=10)
    pattern = re.compile(r"(CoreDevice|usbmux|lockdown|MobileDevice|remoted)", re.IGNORECASE)
    matches = [line.strip() for line in result.stdout.splitlines() if pattern.search(line)]
    return {
        "checked": True,
        "matches": matches[:80],
        "command": {
            "exit_code": result.exit_code,
            "timed_out": result.timed_out,
        },
    }


def iphone_ops_observations(
    devices_payload: dict[str, Any],
    usb: dict[str, Any],
    signing: dict[str, Any],
) -> list[str]:
    observations: list[str] = []
    paired_count = int(devices_payload.get("paired_count") or 0)
    available_count = int(devices_payload.get("available_count") or 0)
    if paired_count == 0:
        observations.append("No paired iPhone is visible to CoreDevice.")
    elif available_count == 0:
        observations.append("A paired iPhone record exists, but the CoreDevice tunnel is not currently available.")
    if not usb.get("connected"):
        observations.append("No iPhone-like USB device is visible in system_profiler.")
    if not signing.get("development_team_configured"):
        observations.append("CODEX_IOS_DEVELOPMENT_TEAM is not configured.")
    if not signing.get("development_identity_count"):
        observations.append("No Apple Development signing identity is present in the keychain.")
    return observations


def run_iphone_ops_diagnose(body: dict[str, Any]) -> dict[str, Any]:
    try:
        device, devices_payload = requested_ios_device(body, require_available=False)
        device_error = ""
    except ValueError as exc:
        device = {}
        devices_payload = paired_ios_devices()
        device_error = str(exc)

    query = iphone_ops_device_query(device, body) if device else ""
    details = run_devicectl_json(["device", "info", "details", "--device", query], timeout=60) if query else {"ok": False, "error": device_error or "No iPhone device query available."}
    lock_state = run_devicectl_json(["device", "info", "lockState", "--device", query], timeout=45) if query else {"ok": False, "error": device_error or "No iPhone device query available."}
    ddi_services = run_devicectl_json(["device", "info", "ddiServices", "--device", query], timeout=75) if query else {"ok": False, "error": device_error or "No iPhone device query available."}
    usb = iphone_ops_usb_probe(devices_payload)
    signing = ios_signing_status()
    return {
        "ok": bool(devices_payload.get("ready") and usb.get("connected") and signing.get("ready")),
        "device": device,
        "devices": devices_payload,
        "query": query,
        "details": details,
        "lock_state": lock_state,
        "ddi_services": ddi_services,
        "usb": usb,
        "processes": iphone_ops_process_probe(),
        "signing": signing,
        "target": iphone_target(),
        "observations": iphone_ops_observations(devices_payload, usb, signing),
    }


def run_iphone_ops_signing(body: dict[str, Any] | None = None) -> dict[str, Any]:
    body = body or {}
    config = load_iphone_ops_config()
    bundle_id = clean_iphone_ops_config_value(
        body.get("bundle_id") or body.get("bundle") or config.get("bundle_id") or iphone_ops_default_bundle_id()
    )
    devices = paired_ios_devices()
    device_udids = {
        str(device.get("udid") or "")
        for device in devices.get("devices", [])
        if str(device.get("udid") or "")
    }
    signing = ios_signing_status()
    profiles = scan_provisioning_profiles(bundle_id, device_udids)
    candidate_team_ids = sorted(
        {
            item
            for item in [
                *(profiles.get("team_ids") or []),
                *(signing.get("development_identity_team_ids") or []),
                clean_iphone_ops_config_value(config.get("team")),
            ]
            if item
        }
    )
    matching_team_ids = sorted(
        {
            team_id
            for profile in profiles.get("matching_profiles", [])
            for team_id in profile.get("team_ids", [])
            if team_id
        }
    )
    missing = list(signing.get("missing") or [])
    if not profiles.get("count"):
        missing.append("local provisioning profile")
    elif bundle_id and not profiles.get("matching_profiles"):
        missing.append("matching provisioning profile for saved bundle id")
    return {
        "ok": bool(signing.get("ready")),
        "config": config,
        "bundle_id": bundle_id,
        "devices": devices,
        "signing": signing,
        "profiles": profiles,
        "candidate_team_ids": candidate_team_ids,
        "matching_team_ids": matching_team_ids,
        "missing": missing,
        "next_steps": [
            "Install an Apple Development certificate in the login keychain.",
            "Set CODEX_IOS_DEVELOPMENT_TEAM or save a Team ID in iPhone Ops.",
            "Use a unique CODEX_IOS_BUNDLE_ID that Xcode can provision for the connected iPhone.",
        ],
    }


def run_iphone_ops_recover(body: dict[str, Any]) -> dict[str, Any]:
    before = paired_ios_devices()
    commands = {
        "coredevice_kill": iphone_ops_command_report(run_command(["killall", "CoreDeviceService"], timeout=10), max_chars=64_000)
    }
    time.sleep(2)
    if bool(body.get("restart_usbmux")):
        commands["usbmuxd_kill"] = iphone_ops_command_report(run_command(["killall", "usbmuxd"], timeout=10), max_chars=64_000)
        time.sleep(2)
    after = paired_ios_devices()
    return {
        "ok": bool(after.get("ready")),
        "before": before,
        "after": after,
        "commands": commands,
        "diagnose": run_iphone_ops_diagnose(body),
    }


def run_iphone_ops_pair(body: dict[str, Any]) -> dict[str, Any]:
    try:
        device, devices_payload = requested_ios_device(body, require_available=False)
    except ValueError as exc:
        device = {}
        devices_payload = paired_ios_devices()
        query = clean_iphone_ops_config_value(body.get("device") or body.get("udid") or body.get("identifier"))
        if not query:
            raise exc
    else:
        query = iphone_ops_device_query(device, body)
    if not query:
        raise ValueError("Pair requires a device name, UDID, serial number, or CoreDevice identifier.")
    result = run_devicectl_json(["manage", "pair", "--device", query], timeout=120)
    result.update(
        {
            "query": query,
            "device": device,
            "before": devices_payload,
            "after": paired_ios_devices(),
        }
    )
    return result


_IPHONE_OPS_WATCH_LOCK = threading.Lock()
_IPHONE_OPS_WATCH_STOP = threading.Event()
_IPHONE_OPS_WATCH_THREAD: threading.Thread | None = None
_IPHONE_OPS_WATCH_STATE: dict[str, Any] = {
    "enabled": False,
    "running": False,
    "started_at": "",
    "stopped_at": "",
    "stop_reason": "",
    "interval_seconds": 15,
    "deadline_seconds": 0,
    "checks": 0,
    "install_attempts": 0,
    "last_check": None,
    "last_install": None,
    "last_error": "",
    "last_missing_key": "",
    "events": [],
}


def iphone_ops_watch_timestamp() -> str:
    return datetime.now().isoformat(timespec="seconds")


def iphone_ops_watch_missing_key(check: dict[str, Any]) -> str:
    missing = check.get("missing") or []
    if not isinstance(missing, list):
        missing = [missing]
    return json.dumps(sorted(str(item) for item in missing if str(item)), separators=(",", ":"))


def iphone_ops_watch_event_payload(check: dict[str, Any]) -> dict[str, Any]:
    devices = check.get("devices") if isinstance(check.get("devices"), dict) else {}
    signing = check.get("signing") if isinstance(check.get("signing"), dict) else {}
    device_records = devices.get("devices") if isinstance(devices.get("devices"), list) else []
    return {
        "ready": bool(check.get("ready")),
        "missing": list(check.get("missing") or []),
        "devices": {
            "ready": devices.get("ready"),
            "paired_count": devices.get("paired_count"),
            "available_count": devices.get("available_count"),
            "names": [str(device.get("name") or "") for device in device_records if str(device.get("name") or "")],
            "tunnel_states": sorted(
                {
                    str(device.get("tunnel_state") or "")
                    for device in device_records
                    if str(device.get("tunnel_state") or "")
                }
            ),
        },
        "signing": {
            "ready": signing.get("ready"),
            "development_team_configured": signing.get("development_team_configured"),
            "development_identity_count": signing.get("development_identity_count"),
            "missing": signing.get("missing"),
        },
    }


def append_iphone_ops_watch_event_unlocked(kind: str, **payload: Any) -> None:
    events = _IPHONE_OPS_WATCH_STATE.get("events")
    if not isinstance(events, list):
        events = []
    event = {"time": iphone_ops_watch_timestamp(), "kind": kind}
    event.update(payload)
    events.append(event)
    _IPHONE_OPS_WATCH_STATE["events"] = events[-MAX_IPHONE_OPS_WATCH_EVENTS:]


def append_iphone_ops_watch_event(kind: str, **payload: Any) -> None:
    with _IPHONE_OPS_WATCH_LOCK:
        append_iphone_ops_watch_event_unlocked(kind, **payload)
        persist_iphone_ops_watch_state_unlocked()


def normalize_iphone_ops_watch_state_unlocked() -> None:
    events = _IPHONE_OPS_WATCH_STATE.get("events")
    if not isinstance(events, list):
        events = []
    _IPHONE_OPS_WATCH_STATE["events"] = events[-MAX_IPHONE_OPS_WATCH_EVENTS:]
    if not isinstance(_IPHONE_OPS_WATCH_STATE.get("last_missing_key"), str):
        _IPHONE_OPS_WATCH_STATE["last_missing_key"] = ""


def persist_iphone_ops_watch_state_unlocked() -> None:
    normalize_iphone_ops_watch_state_unlocked()
    path = iphone_ops_watch_path()
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(_IPHONE_OPS_WATCH_STATE, indent=2, sort_keys=True, default=str) + "\n", encoding="utf-8")
        try:
            path.chmod(0o600)
        except OSError:
            pass
    except OSError:
        pass


def load_persisted_iphone_ops_watch_state() -> dict[str, Any]:
    path = iphone_ops_watch_path()
    try:
        if not path.is_file():
            return {}
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {}
    return payload if isinstance(payload, dict) else {}


def iphone_ops_watch_state() -> dict[str, Any]:
    with _IPHONE_OPS_WATCH_LOCK:
        return json.loads(json.dumps(_IPHONE_OPS_WATCH_STATE, default=str))


def set_iphone_ops_watch_state(**updates: Any) -> None:
    with _IPHONE_OPS_WATCH_LOCK:
        _IPHONE_OPS_WATCH_STATE.update(updates)
        persist_iphone_ops_watch_state_unlocked()


def iphone_ops_watch_interval(value: Any) -> int:
    try:
        interval = int(value)
    except (TypeError, ValueError):
        interval = 15
    return max(5, min(300, interval))


def iphone_ops_watch_duration(value: Any) -> int:
    try:
        duration = int(value)
    except (TypeError, ValueError):
        duration = 30 * 60
    return max(30, min(MAX_IPHONE_OPS_WATCH_SECONDS, duration))


def iphone_ops_ready_check() -> dict[str, Any]:
    readiness = iphone_native_readiness(probe=True)
    devices = readiness.get("devices") or {}
    signing = readiness.get("signing") or {}
    ready = bool(readiness.get("ready"))
    missing: list[str] = []
    if not devices.get("ready"):
        missing.append("connected/unlocked iPhone CoreDevice tunnel")
    if not signing.get("ready"):
        missing.extend(signing.get("missing") or [])
    return {
        "ready": ready,
        "missing": missing,
        "devices": {
            "ready": devices.get("ready"),
            "paired_count": devices.get("paired_count"),
            "available_count": devices.get("available_count"),
            "devices": devices.get("devices"),
        },
        "signing": {
            "ready": signing.get("ready"),
            "development_team_configured": signing.get("development_team_configured"),
            "development_identity_count": signing.get("development_identity_count"),
            "missing": signing.get("missing"),
        },
    }


def iphone_ops_watch_loop(body: dict[str, Any], interval: int, duration: int) -> None:
    deadline = time.monotonic() + duration
    try:
        while not _IPHONE_OPS_WATCH_STOP.is_set():
            check = iphone_ops_ready_check()
            checked_at = iphone_ops_watch_timestamp()
            missing_key = iphone_ops_watch_missing_key(check)
            with _IPHONE_OPS_WATCH_LOCK:
                _IPHONE_OPS_WATCH_STATE["checks"] = int(_IPHONE_OPS_WATCH_STATE.get("checks") or 0) + 1
                _IPHONE_OPS_WATCH_STATE["last_check"] = {
                    "checked_at": checked_at,
                    **check,
                }
                _IPHONE_OPS_WATCH_STATE["last_error"] = ""
                if missing_key != _IPHONE_OPS_WATCH_STATE.get("last_missing_key"):
                    _IPHONE_OPS_WATCH_STATE["last_missing_key"] = missing_key
                    append_iphone_ops_watch_event_unlocked("gate-change", **iphone_ops_watch_event_payload(check))
                persist_iphone_ops_watch_state_unlocked()
            if check.get("ready"):
                with _IPHONE_OPS_WATCH_LOCK:
                    attempts = int(_IPHONE_OPS_WATCH_STATE.get("install_attempts") or 0) + 1
                    _IPHONE_OPS_WATCH_STATE["install_attempts"] = attempts
                    _IPHONE_OPS_WATCH_STATE["stop_reason"] = "install-started"
                    append_iphone_ops_watch_event_unlocked(
                        "install-started",
                        attempt=attempts,
                        config=_IPHONE_OPS_WATCH_STATE.get("config") or {},
                    )
                    persist_iphone_ops_watch_state_unlocked()
                result = run_iphone_ops_install(body)
                completed_at = iphone_ops_watch_timestamp()
                with _IPHONE_OPS_WATCH_LOCK:
                    install_record = {
                        "completed_at": completed_at,
                        "ok": bool(result.get("ok")),
                        "command": result.get("command"),
                        "bundle_id": result.get("bundle_id"),
                        "target": result.get("target"),
                    }
                    _IPHONE_OPS_WATCH_STATE.update(
                        {
                            "last_install": install_record,
                            "enabled": False,
                            "running": False,
                            "stopped_at": completed_at,
                            "stop_reason": "installed" if result.get("ok") else "install-failed",
                        }
                    )
                    append_iphone_ops_watch_event_unlocked(
                        "installed" if result.get("ok") else "install-failed",
                        ok=bool(result.get("ok")),
                        bundle_id=result.get("bundle_id"),
                        target=result.get("target"),
                        exit_code=(result.get("command") or {}).get("exit_code") if isinstance(result.get("command"), dict) else None,
                    )
                    persist_iphone_ops_watch_state_unlocked()
                return
            if time.monotonic() >= deadline:
                with _IPHONE_OPS_WATCH_LOCK:
                    _IPHONE_OPS_WATCH_STATE.update(
                        {
                            "enabled": False,
                            "running": False,
                            "stopped_at": iphone_ops_watch_timestamp(),
                            "stop_reason": "deadline",
                        }
                    )
                    append_iphone_ops_watch_event_unlocked(
                        "deadline",
                        checks=_IPHONE_OPS_WATCH_STATE.get("checks"),
                        **iphone_ops_watch_event_payload(check),
                    )
                    persist_iphone_ops_watch_state_unlocked()
                return
            _IPHONE_OPS_WATCH_STOP.wait(interval)
        with _IPHONE_OPS_WATCH_LOCK:
            _IPHONE_OPS_WATCH_STATE.update(
                {
                    "enabled": False,
                    "running": False,
                    "stopped_at": iphone_ops_watch_timestamp(),
                    "stop_reason": "stopped",
                }
            )
            append_iphone_ops_watch_event_unlocked("stopped", checks=_IPHONE_OPS_WATCH_STATE.get("checks"))
            persist_iphone_ops_watch_state_unlocked()
    except Exception as exc:
        with _IPHONE_OPS_WATCH_LOCK:
            _IPHONE_OPS_WATCH_STATE.update(
                {
                    "enabled": False,
                    "running": False,
                    "stopped_at": iphone_ops_watch_timestamp(),
                    "stop_reason": "error",
                    "last_error": str(exc),
                }
            )
            append_iphone_ops_watch_event_unlocked("error", error=str(exc))
            persist_iphone_ops_watch_state_unlocked()


def start_iphone_ops_watch(body: dict[str, Any]) -> dict[str, Any]:
    global _IPHONE_OPS_WATCH_THREAD
    interval = iphone_ops_watch_interval(body.get("interval_seconds") or body.get("interval"))
    duration = iphone_ops_watch_duration(body.get("duration_seconds") or body.get("duration"))
    with _IPHONE_OPS_WATCH_LOCK:
        if _IPHONE_OPS_WATCH_THREAD and _IPHONE_OPS_WATCH_THREAD.is_alive():
            state = json.loads(json.dumps(_IPHONE_OPS_WATCH_STATE, default=str))
            return {"ok": True, "already_running": True, "watch": state}
        _IPHONE_OPS_WATCH_STOP.clear()
        _IPHONE_OPS_WATCH_STATE.update(
            {
                "enabled": True,
                "running": True,
                "started_at": datetime.now().isoformat(timespec="seconds"),
                "started_monotonic": time.monotonic(),
                "stopped_at": "",
                "stop_reason": "",
                "interval_seconds": interval,
                "deadline_seconds": duration,
                "resume_body": dict(body),
                "checks": 0,
                "install_attempts": 0,
                "last_check": None,
                "last_install": None,
                "last_error": "",
                "last_missing_key": "",
                "events": [],
                "config": load_iphone_ops_config(),
            }
        )
        append_iphone_ops_watch_event_unlocked(
            "watch-started",
            interval_seconds=interval,
            deadline_seconds=duration,
            config=_IPHONE_OPS_WATCH_STATE.get("config") or {},
        )
        persist_iphone_ops_watch_state_unlocked()
        _IPHONE_OPS_WATCH_THREAD = threading.Thread(
            target=iphone_ops_watch_loop,
            args=(dict(body), interval, duration),
            name="codex-iphone-ops-watch",
            daemon=True,
        )
        _IPHONE_OPS_WATCH_THREAD.start()
    return {"ok": True, "watch": iphone_ops_watch_state()}


def stop_iphone_ops_watch() -> dict[str, Any]:
    _IPHONE_OPS_WATCH_STOP.set()
    thread = _IPHONE_OPS_WATCH_THREAD
    if thread and thread.is_alive():
        thread.join(timeout=2)
    if not (thread and thread.is_alive()):
        with _IPHONE_OPS_WATCH_LOCK:
            if _IPHONE_OPS_WATCH_STATE.get("enabled") or _IPHONE_OPS_WATCH_STATE.get("running") or not _IPHONE_OPS_WATCH_STATE.get("stop_reason"):
                _IPHONE_OPS_WATCH_STATE.update(
                    {
                        "enabled": False,
                        "running": False,
                        "stopped_at": iphone_ops_watch_timestamp(),
                        "stop_reason": "stopped",
                    }
                )
                append_iphone_ops_watch_event_unlocked("stopped", checks=_IPHONE_OPS_WATCH_STATE.get("checks"))
                persist_iphone_ops_watch_state_unlocked()
    return {"ok": True, "watch": iphone_ops_watch_state()}


def resume_iphone_ops_watch_if_needed() -> None:
    global _IPHONE_OPS_WATCH_THREAD
    payload = load_persisted_iphone_ops_watch_state()
    if not payload.get("enabled") or payload.get("stop_reason"):
        return
    if payload.get("running") is False:
        return
    interval = iphone_ops_watch_interval(payload.get("interval_seconds"))
    duration = iphone_ops_watch_duration(payload.get("deadline_seconds"))
    body = payload.get("resume_body") if isinstance(payload.get("resume_body"), dict) else {}
    with _IPHONE_OPS_WATCH_LOCK:
        if _IPHONE_OPS_WATCH_THREAD and _IPHONE_OPS_WATCH_THREAD.is_alive():
            return
        _IPHONE_OPS_WATCH_STOP.clear()
        _IPHONE_OPS_WATCH_STATE.update(payload)
        _IPHONE_OPS_WATCH_STATE.update(
            {
                "enabled": True,
                "running": True,
                "resumed_at": iphone_ops_watch_timestamp(),
                "interval_seconds": interval,
                "deadline_seconds": duration,
                "last_error": "",
            }
        )
        append_iphone_ops_watch_event_unlocked(
            "watch-resumed",
            interval_seconds=interval,
            deadline_seconds=duration,
            checks=_IPHONE_OPS_WATCH_STATE.get("checks"),
        )
        persist_iphone_ops_watch_state_unlocked()
        thread = threading.Thread(
            target=iphone_ops_watch_loop,
            args=(dict(body), interval, duration),
            name="codex-iphone-ops-watch",
            daemon=True,
        )
        _IPHONE_OPS_WATCH_THREAD = thread
        thread.start()


def iphone_ops_status() -> dict[str, Any]:
    readiness = iphone_native_readiness(probe=True)
    devices = readiness.get("devices") or {}
    selected = first_paired_ios_device(devices)
    root = iphone_ops_source_root()
    config = load_iphone_ops_config()
    return {
        "ok": True,
        "endpoint": "/api/iphone/ops",
        "actions": {
            "status": "/api/iphone/ops",
            "config": "/api/iphone/ops/config",
            "signing": "/api/iphone/ops/signing",
            "preflight": "/api/iphone/ops/preflight",
            "diagnose": "/api/iphone/ops/diagnose",
            "recover": "/api/iphone/ops/recover",
            "pair": "/api/iphone/ops/pair",
            "watch": "/api/iphone/ops/watch",
            "watch_stop": "/api/iphone/ops/watch/stop",
            "install": "/api/iphone/ops/install",
            "launch": "/api/iphone/ops/launch",
        },
        "target": iphone_target(),
        "source_root": str(root),
        "scripts": {
            "preflight": str(root / "scripts" / "iphone_wrapper_preflight.sh"),
            "install": str(root / "scripts" / "install_iphone_wrapper.sh"),
        },
        "defaults": {
            "bundle_id": iphone_ops_default_bundle_id(),
            "team": os.environ.get("CODEX_IOS_DEVELOPMENT_TEAM", "").strip() or str(config.get("team") or ""),
            "development_team_configured": bool(os.environ.get("CODEX_IOS_DEVELOPMENT_TEAM", "").strip() or str(config.get("team") or "").strip()),
            "device": selected,
        },
        "config": config,
        "config_path": str(iphone_ops_config_path()),
        "watch": iphone_ops_watch_state(),
        "watch_path": str(iphone_ops_watch_path()),
        "readiness": readiness,
    }


def run_iphone_ops_preflight(body: dict[str, Any]) -> dict[str, Any]:
    root = iphone_ops_source_root()
    script = iphone_ops_script("iphone_wrapper_preflight.sh")
    result = run_command(
        [str(script)],
        timeout=min(MAX_IPHONE_OPS_TIMEOUT_SECONDS, 240),
        env=iphone_ops_env(body),
        cwd=root,
    )
    report = parse_json_text(result.stdout)
    ready = bool(isinstance(report, dict) and report.get("ready"))
    return {
        "ok": result.exit_code == 0 and not result.timed_out,
        "ready": ready,
        "source_root": str(root),
        "report": report,
        "command": iphone_ops_command_report(result),
    }


def iphone_ops_logged_devicectl_json() -> dict[str, Any]:
    rows: dict[str, Any] = {}
    for key, filename in {"install": "devicectl-install.json", "launch": "devicectl-launch.json"}.items():
        path = managed_target_dir() / "logs" / filename
        if not path.is_file():
            continue
        try:
            rows[key] = {
                "path": str(path),
                "json": json.loads(path.read_text(encoding="utf-8")),
            }
        except (OSError, json.JSONDecodeError) as exc:
            rows[key] = {"path": str(path), "error": str(exc)}
    return rows


def run_iphone_ops_install(body: dict[str, Any]) -> dict[str, Any]:
    root = iphone_ops_source_root()
    script = iphone_ops_script("install_iphone_wrapper.sh")
    result = run_command(
        [str(script)],
        timeout=MAX_IPHONE_OPS_TIMEOUT_SECONDS,
        env=iphone_ops_env(body),
        cwd=root,
    )
    return {
        "ok": result.exit_code == 0 and not result.timed_out,
        "source_root": str(root),
        "target": iphone_target(),
        "bundle_id": str(body.get("bundle_id") or body.get("bundle") or os.environ.get("CODEX_IOS_BUNDLE_ID") or "local.codex.iphone"),
        "command": iphone_ops_command_report(result),
        "devicectl": iphone_ops_logged_devicectl_json(),
    }


def run_iphone_ops_launch(body: dict[str, Any]) -> dict[str, Any]:
    device, devices_payload = selected_ios_device(body)
    bundle_id = str(body.get("bundle_id") or body.get("bundle") or os.environ.get("CODEX_IOS_BUNDLE_ID") or "local.codex.iphone").strip()
    if not bundle_id:
        raise ValueError("Bundle id is required.")
    device_id = str(device.get("udid") or device.get("identifier") or "").strip()
    if not device_id:
        raise ValueError("Selected iOS device does not expose a usable identifier.")
    result = run_devicectl_json(
        ["device", "process", "launch", "--device", device_id, "--terminate-existing", bundle_id],
        timeout=90,
    )
    result.update(
        {
            "device": device,
            "devices": devices_payload,
            "bundle_id": bundle_id,
        }
    )
    return result


def public_iphone_command(command: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": command.get("id"),
        "surface": command.get("surface"),
        "label": command.get("label"),
        "source": command.get("source"),
        "status": command.get("status"),
        "payload": command.get("payload"),
        "batch_id": command.get("batch_id"),
        "batch_label": command.get("batch_label"),
        "batch_index": command.get("batch_index"),
        "batch_count": command.get("batch_count"),
        "created_at": command.get("created_at"),
        "consumed_at": command.get("consumed_at"),
        "lease_expires_at": command.get("lease_expires_at"),
        "completed_at": command.get("completed_at"),
        "attempts": command.get("attempts"),
        "max_attempts": command.get("max_attempts"),
        "requeued_at": command.get("requeued_at"),
        "last_error": command.get("last_error"),
        "client": command.get("client"),
        "result": command.get("result"),
    }


def parse_iphone_command_time(value: Any) -> datetime | None:
    if not value:
        return None
    try:
        return datetime.fromisoformat(str(value))
    except (TypeError, ValueError):
        return None


def iphone_command_attempts(command: dict[str, Any]) -> int:
    try:
        return max(0, int(command.get("attempts") or 0))
    except (TypeError, ValueError):
        return 0


def requeue_stale_iphone_commands_unlocked(now: datetime | None = None) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    now = now or datetime.now()
    now_text = now.isoformat(timespec="seconds")
    requeued: list[dict[str, Any]] = []
    failed: list[dict[str, Any]] = []
    retained: deque[dict[str, Any]] = deque(maxlen=MAX_IPHONE_COMMAND_ROWS)

    for command in list(_IPHONE_COMMAND_HISTORY):
        if command.get("status") != "consumed":
            retained.append(command)
            continue
        lease_expires_at = parse_iphone_command_time(command.get("lease_expires_at"))
        if lease_expires_at is None:
            consumed_at = parse_iphone_command_time(command.get("consumed_at"))
            if consumed_at is not None:
                lease_expires_at = consumed_at + timedelta(seconds=IPHONE_COMMAND_LEASE_SECONDS)
        if lease_expires_at is None or lease_expires_at > now:
            retained.append(command)
            continue

        attempts = iphone_command_attempts(command)
        if attempts >= MAX_IPHONE_COMMAND_ATTEMPTS:
            command["status"] = "failed"
            command["completed_at"] = now_text
            command["result"] = {
                "error": f"Command lease expired after {attempts} attempts.",
                "saved_count": 0,
                "warning_count": 0,
            }
            command["last_error"] = command["result"]["error"]
            failed.append(command)
            retained.append(command)
            continue

        retry = dict(command)
        retry["status"] = "pending"
        retry["requeued_at"] = now_text
        retry["last_error"] = f"Command lease expired before completion; retrying attempt {attempts + 1}."
        retry.pop("client", None)
        retry.pop("consumed_at", None)
        retry.pop("lease_expires_at", None)
        retry.pop("completed_at", None)
        retry.pop("result", None)
        requeued.append(retry)

    if requeued or failed:
        _IPHONE_COMMAND_HISTORY.clear()
        _IPHONE_COMMAND_HISTORY.extend(retained)
        for command in requeued:
            _IPHONE_COMMAND_QUEUE.appendleft(command)
    return requeued, failed


def iphone_session_state_path() -> Path:
    return managed_target_dir() / IPHONE_SESSION_STATE_NAME


def clean_iphone_session_text(value: Any, limit: int = 300) -> str:
    return str(value or "").replace("\x00", "").strip()[:limit]


def iphone_session_time(value: Any) -> datetime | None:
    return parse_iphone_command_time(value)


def iphone_session_is_active(session: dict[str, Any], now: datetime | None = None) -> bool:
    now = now or datetime.now()
    last_seen = iphone_session_time(session.get("last_seen_at"))
    if last_seen is None:
        return False
    return (now - last_seen).total_seconds() <= IPHONE_SESSION_ACTIVE_SECONDS


def public_iphone_session(session: dict[str, Any], now: datetime | None = None) -> dict[str, Any]:
    now = now or datetime.now()
    payload = dict(session)
    payload["active"] = iphone_session_is_active(session, now=now)
    return payload


def prune_iphone_sessions_unlocked(now: datetime | None = None) -> bool:
    now = now or datetime.now()
    changed = False
    for session_id, session in list(_IPHONE_SESSIONS.items()):
        last_seen = iphone_session_time(session.get("last_seen_at"))
        if last_seen is None or (now - last_seen).total_seconds() > IPHONE_SESSION_MAX_AGE_SECONDS:
            _IPHONE_SESSIONS.pop(session_id, None)
            changed = True
    if len(_IPHONE_SESSIONS) > MAX_IPHONE_SESSION_ROWS:
        rows = sorted(
            _IPHONE_SESSIONS.items(),
            key=lambda item: item[1].get("last_seen_at") or "",
            reverse=True,
        )
        keep_ids = {session_id for session_id, _session in rows[:MAX_IPHONE_SESSION_ROWS]}
        for session_id in list(_IPHONE_SESSIONS):
            if session_id not in keep_ids:
                _IPHONE_SESSIONS.pop(session_id, None)
                changed = True
    return changed


def persist_iphone_sessions_unlocked() -> None:
    path = iphone_session_state_path()
    payload = {
        "updated_at": datetime.now().isoformat(timespec="seconds"),
        "sessions": sorted(
            [public_iphone_session(session) for session in _IPHONE_SESSIONS.values()],
            key=lambda item: item.get("last_seen_at") or "",
            reverse=True,
        ),
    }
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(payload, indent=2, sort_keys=True, default=str) + "\n", encoding="utf-8")
        try:
            path.chmod(0o600)
        except OSError:
            pass
    except OSError:
        pass


def load_persisted_iphone_sessions() -> dict[str, Any]:
    path = iphone_session_state_path()
    try:
        if not path.is_file():
            return {"loaded": False, "path": str(path)}
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        return {"loaded": False, "path": str(path), "error": str(exc)}
    if not isinstance(payload, dict):
        return {"loaded": False, "path": str(path), "error": "State file did not contain an object."}
    rows = [item for item in payload.get("sessions", []) if isinstance(item, dict)]
    with _IPHONE_SESSION_LOCK:
        _IPHONE_SESSIONS.clear()
        for session in rows[:MAX_IPHONE_SESSION_ROWS]:
            session_id = clean_iphone_session_text(session.get("session_id"), 120)
            if not session_id:
                continue
            _IPHONE_SESSIONS[session_id] = dict(session)
        pruned = prune_iphone_sessions_unlocked()
        if pruned:
            persist_iphone_sessions_unlocked()
    return {"loaded": True, "path": str(path), "session_count": len(rows[:MAX_IPHONE_SESSION_ROWS])}


def iphone_sessions_state() -> dict[str, Any]:
    now = datetime.now()
    with _IPHONE_SESSION_LOCK:
        pruned = prune_iphone_sessions_unlocked(now=now)
        rows = sorted(
            [public_iphone_session(session, now=now) for session in _IPHONE_SESSIONS.values()],
            key=lambda item: item.get("last_seen_at") or "",
            reverse=True,
        )
        if pruned:
            persist_iphone_sessions_unlocked()
    active_rows = [session for session in rows if session.get("active")]
    native_rows = [session for session in active_rows if session.get("native_bridge")]
    return {
        "endpoint": "/api/iphone/session",
        "clear_endpoint": "/api/iphone/session/clear",
        "state_path": str(iphone_session_state_path()),
        "active_window_seconds": IPHONE_SESSION_ACTIVE_SECONDS,
        "max_sessions": MAX_IPHONE_SESSION_ROWS,
        "active_count": len(active_rows),
        "native_active_count": len(native_rows),
        "sessions": rows,
        "latest": rows[0] if rows else None,
    }


def clear_iphone_sessions() -> dict[str, Any]:
    with _IPHONE_SESSION_LOCK:
        cleared = len(_IPHONE_SESSIONS)
        _IPHONE_SESSIONS.clear()
        persist_iphone_sessions_unlocked()
    return {
        "ok": True,
        "cleared": cleared,
        "sessions": iphone_sessions_state(),
    }


def arm_native_iphone_session(session_id: str) -> list[dict[str, Any]]:
    clean_session_id = clean_iphone_session_text(session_id, 120)
    if not clean_session_id:
        return []
    now_text = datetime.now().isoformat(timespec="seconds")
    with _IPHONE_SESSION_LOCK:
        session = _IPHONE_SESSIONS.get(clean_session_id)
        if not session or not session.get("native_bridge"):
            return []
        if session.get("auto_full_snapshot_queued_at"):
            return []
        session["auto_full_snapshot_queued_at"] = now_text
        session["auto_full_snapshot_preset"] = IPHONE_NATIVE_SESSION_AUTO_PRESET
        session["auto_full_snapshot_source"] = "native-session-heartbeat"
        persist_iphone_sessions_unlocked()

    commands = enqueue_iphone_command_preset(
        IPHONE_NATIVE_SESSION_AUTO_PRESET,
        source=f"native-session:{clean_session_id}",
    )
    command_ids = [str(command.get("id") or "") for command in commands if str(command.get("id") or "")]
    with _IPHONE_SESSION_LOCK:
        session = _IPHONE_SESSIONS.get(clean_session_id)
        if session:
            session["auto_full_snapshot_command_ids"] = command_ids
            session["auto_full_snapshot_command_count"] = len(command_ids)
            persist_iphone_sessions_unlocked()
    return commands


def update_iphone_session(body: dict[str, Any]) -> dict[str, Any]:
    now = datetime.now()
    now_text = now.isoformat(timespec="seconds")
    session_id = clean_iphone_session_text(body.get("session_id"), 120)
    if not session_id:
        session_id = secrets.token_urlsafe(12)
    native_bridge = bool(parse_bool_value(body.get("native_bridge")))
    ios_runtime = bool(parse_bool_value(body.get("ios_runtime")))
    standalone = bool(parse_bool_value(body.get("standalone")))
    visible = bool(parse_bool_value(body.get("visible", True)))
    command_poller = bool(parse_bool_value(body.get("command_poller")))
    command_in_flight = bool(parse_bool_value(body.get("command_in_flight")))
    request_ip = request.headers.get("X-Forwarded-For", request.remote_addr or "")
    if "," in request_ip:
        request_ip = request_ip.split(",", 1)[0].strip()
    user_agent = clean_iphone_session_text(request.headers.get("User-Agent", body.get("user_agent")), 600)

    with _IPHONE_SESSION_LOCK:
        session = dict(_IPHONE_SESSIONS.get(session_id) or {})
        heartbeat_count = int(session.get("heartbeat_count") or 0) + 1
        session.update(
            {
                "session_id": session_id,
                "client": clean_iphone_session_text(body.get("client") or ("wkwebview" if native_bridge else "browser"), 80),
                "first_seen_at": session.get("first_seen_at") or now_text,
                "last_seen_at": now_text,
                "heartbeat_count": heartbeat_count,
                "native_bridge": native_bridge,
                "ios_runtime": ios_runtime,
                "standalone": standalone,
                "visible": visible,
                "command_poller": command_poller,
                "command_in_flight": command_in_flight,
                "in_flight_surface": clean_iphone_session_text(body.get("in_flight_surface"), 120),
                "href": clean_iphone_session_text(body.get("href") or body.get("url"), 1000),
                "title": clean_iphone_session_text(body.get("title"), 300),
                "path": clean_iphone_session_text(body.get("path"), 300),
                "viewport": body.get("viewport") if isinstance(body.get("viewport"), dict) else {},
                "screen": body.get("screen") if isinstance(body.get("screen"), dict) else {},
                "user_agent": user_agent,
                "ip": clean_iphone_session_text(request_ip, 120),
            }
        )
        _IPHONE_SESSIONS[session_id] = session
        prune_iphone_sessions_unlocked(now=now)
        persist_iphone_sessions_unlocked()
        public_session = public_iphone_session(session, now=now)
    if native_bridge:
        arm_native_iphone_session(session_id)
        with _IPHONE_SESSION_LOCK:
            public_session = public_iphone_session(_IPHONE_SESSIONS.get(session_id, public_session), now=now)
    return public_session


def iphone_command_state_path() -> Path:
    return managed_target_dir() / IPHONE_COMMAND_STATE_NAME


def persist_iphone_command_state_unlocked() -> None:
    payload = {
        "updated_at": datetime.now().isoformat(timespec="seconds"),
        "pending": [public_iphone_command(command) for command in _IPHONE_COMMAND_QUEUE],
        "history": [public_iphone_command(command) for command in _IPHONE_COMMAND_HISTORY],
    }
    path = iphone_command_state_path()
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(payload, indent=2, sort_keys=True, default=str) + "\n", encoding="utf-8")
        try:
            path.chmod(0o600)
        except OSError:
            pass
    except OSError:
        pass


def load_persisted_iphone_command_state() -> dict[str, Any]:
    path = iphone_command_state_path()
    try:
        if not path.is_file():
            return {"loaded": False, "path": str(path)}
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        return {"loaded": False, "path": str(path), "error": str(exc)}
    if not isinstance(payload, dict):
        return {"loaded": False, "path": str(path), "error": "State file did not contain an object."}

    pending = [item for item in payload.get("pending", []) if isinstance(item, dict)]
    history = [item for item in payload.get("history", []) if isinstance(item, dict)]
    with _IPHONE_COMMAND_LOCK:
        _IPHONE_COMMAND_QUEUE.clear()
        _IPHONE_COMMAND_HISTORY.clear()
        for command in pending[-MAX_IPHONE_COMMAND_ROWS:]:
            _IPHONE_COMMAND_QUEUE.append(command)
        for command in history[:MAX_IPHONE_COMMAND_ROWS]:
            _IPHONE_COMMAND_HISTORY.append(command)
    return {
        "loaded": True,
        "path": str(path),
        "pending_count": len(pending[-MAX_IPHONE_COMMAND_ROWS:]),
        "history_count": len(history[:MAX_IPHONE_COMMAND_ROWS]),
        "updated_at": payload.get("updated_at"),
    }


def clear_iphone_command_state(include_history: bool = True) -> dict[str, Any]:
    with _IPHONE_COMMAND_LOCK:
        cleared_pending = len(_IPHONE_COMMAND_QUEUE)
        cleared_history = len(_IPHONE_COMMAND_HISTORY) if include_history else 0
        _IPHONE_COMMAND_QUEUE.clear()
        if include_history:
            _IPHONE_COMMAND_HISTORY.clear()
        persist_iphone_command_state_unlocked()
    return {
        "ok": True,
        "cleared_pending": cleared_pending,
        "cleared_history": cleared_history,
        "commands": iphone_command_state(include_history=True),
    }


def iphone_command_state(include_history: bool = True) -> dict[str, Any]:
    with _IPHONE_COMMAND_LOCK:
        requeued, failed = requeue_stale_iphone_commands_unlocked()
        if requeued or failed:
            persist_iphone_command_state_unlocked()
        payload = {
            "enabled": True,
            "persistent": True,
            "state_path": str(iphone_command_state_path()),
            "clear_endpoint": "/api/iphone/commands/clear",
            "batch_endpoint": "/api/iphone/commands/batch",
            "max_batch_commands": MAX_IPHONE_COMMAND_BATCH,
            "lease_timeout_seconds": IPHONE_COMMAND_LEASE_SECONDS,
            "max_attempts": MAX_IPHONE_COMMAND_ATTEMPTS,
            "native_session_auto_preset": IPHONE_NATIVE_SESSION_AUTO_PRESET,
            "pending_count": len(_IPHONE_COMMAND_QUEUE),
            "requeued_count": len(requeued),
            "lease_failed_count": len(failed),
            "allowed_surfaces": sorted(ALLOWED_IPHONE_COMMAND_SURFACES),
            "presets": {
                name: {
                    "label": IPHONE_COMMAND_PRESET_LABELS.get(name, name),
                    "surfaces": surfaces,
                }
                for name, surfaces in IPHONE_COMMAND_PRESETS.items()
            },
            "pending": [public_iphone_command(command) for command in _IPHONE_COMMAND_QUEUE],
        }
        if include_history:
            payload["history"] = [public_iphone_command(command) for command in _IPHONE_COMMAND_HISTORY]
    payload["sessions"] = iphone_sessions_state()
    return payload


def parse_iphone_network_probe_target(value: Any) -> dict[str, Any]:
    if isinstance(value, dict):
        host = str(value.get("host") or value.get("hostname") or "").strip()
        raw_port = value.get("port")
        label = str(value.get("label") or value.get("name") or "").strip()
    else:
        text = str(value or "").strip()
        label = text[:200]
        host = ""
        raw_port: Any = None
        if "://" in text:
            parsed = urllib.parse.urlparse(text)
            host = parsed.hostname or ""
            try:
                raw_port = parsed.port
            except ValueError:
                raw_port = None
            if raw_port is None:
                raw_port = 443 if parsed.scheme.lower() == "https" else 80 if parsed.scheme.lower() == "http" else None
        else:
            candidate = text.strip("[]")
            if candidate.count(":") == 1:
                host, raw_port = candidate.rsplit(":", 1)
            else:
                host = candidate
                raw_port = 443
    host = host.strip().strip("[]")[:255]
    if not host:
        raise ValueError("network-probe targets require a host.")
    try:
        port = int(raw_port)
    except (TypeError, ValueError):
        raise ValueError(f"network-probe target {host} requires a numeric port.") from None
    if port < 1 or port > 65535:
        raise ValueError(f"network-probe target {host} has an invalid port.")
    return {
        "host": host,
        "port": port,
        "label": label or f"{host}:{port}",
    }


def parse_iphone_port_list(value: Any, default: list[int]) -> list[int]:
    if value is None:
        candidates: list[Any] = default
    elif isinstance(value, list):
        candidates = value
    else:
        candidates = [item.strip() for item in re.split(r"[\s,]+", str(value or "")) if item.strip()]
    ports: list[int] = []
    seen: set[int] = set()
    for candidate in candidates:
        try:
            port = int(candidate)
        except (TypeError, ValueError):
            continue
        if port < 1 or port > 65535 or port in seen:
            continue
        ports.append(port)
        seen.add(port)
        if len(ports) >= MAX_IPHONE_LOCAL_NETWORK_PORTS:
            break
    return ports


def parse_iphone_host_list(value: Any) -> list[str]:
    if value is None:
        return []
    if isinstance(value, list):
        candidates = value
    else:
        candidates = [item.strip() for item in re.split(r"[\s,]+", str(value or "")) if item.strip()]
    hosts: list[str] = []
    seen: set[str] = set()
    for candidate in candidates:
        host = str(candidate or "").strip().strip("[]")[:255]
        if not host or host in seen:
            continue
        hosts.append(host)
        seen.add(host)
        if len(hosts) >= MAX_IPHONE_LOCAL_NETWORK_HOSTS:
            break
    return hosts


def parse_iphone_local_network_scan(body: dict[str, Any]) -> dict[str, Any]:
    payload = body.get("payload") if isinstance(body.get("payload"), dict) else {}
    text = str(payload.get("text") or body.get("text") or "").strip()
    text_parts = [item for item in re.split(r"\s+", text, maxsplit=1) if item]
    raw_cidr = (
        payload.get("cidr")
        or body.get("cidr")
        or payload.get("network")
        or body.get("network")
        or (text_parts[0] if text_parts else "")
        or default_local_network_cidr()
    )
    cidr = str(raw_cidr or "auto").strip()[:64] or "auto"
    if cidr.lower() != "auto":
        try:
            network = ipaddress.ip_network(cidr, strict=False)
        except ValueError:
            raise ValueError("local-network-scan requires an IPv4 CIDR like 192.168.1.0/24, or auto.") from None
        if network.version != 4:
            raise ValueError("local-network-scan only supports IPv4 networks.")
        cidr = str(network)

    port_value = payload.get("ports", body.get("ports"))
    if port_value is None and len(text_parts) > 1:
        port_value = text_parts[1]
    ports = parse_iphone_port_list(port_value, default=[80, 443, 22, 5000, configured_port()])
    if not ports:
        raise ValueError("local-network-scan requires at least one numeric TCP port.")

    hosts = parse_iphone_host_list(payload.get("hosts", body.get("hosts")))
    raw_timeout_ms = payload.get("timeout_ms", body.get("timeout_ms", 1200))
    try:
        timeout_ms = int(raw_timeout_ms)
    except (TypeError, ValueError):
        timeout_ms = 1200
    timeout_ms = max(300, min(5_000, timeout_ms))

    raw_max_hosts = payload.get("max_hosts", body.get("max_hosts", MAX_IPHONE_LOCAL_NETWORK_HOSTS))
    try:
        max_hosts = int(raw_max_hosts)
    except (TypeError, ValueError):
        max_hosts = MAX_IPHONE_LOCAL_NETWORK_HOSTS
    max_hosts = max(1, min(MAX_IPHONE_LOCAL_NETWORK_HOSTS, max_hosts))

    max_targets = min(MAX_IPHONE_LOCAL_NETWORK_TARGETS, max_hosts * len(ports))
    return {
        "cidr": cidr,
        "hosts": hosts[:max_hosts],
        "ports": ports,
        "timeout_ms": timeout_ms,
        "max_hosts": max_hosts,
        "max_targets": max_targets,
    }


def parse_iphone_photo_asset_ids(value: Any) -> list[str]:
    if value is None:
        return []
    if isinstance(value, list):
        values = value
    else:
        text = str(value or "").strip()
        if not text:
            return []
        lowered = text.lower()
        if re.fullmatch(r"latest(?:\s*[:= ]\s*\d+)?", lowered) or re.fullmatch(r"\d+", lowered):
            return []
        values = [item for item in re.split(r"[\n,]+", text) if item.strip()]
    asset_ids: list[str] = []
    seen: set[str] = set()
    for item in values:
        asset_id = str(item or "").strip()[:MAX_IPHONE_PHOTO_ASSET_ID_CHARS]
        if not asset_id or asset_id in seen:
            continue
        asset_ids.append(asset_id)
        seen.add(asset_id)
        if len(asset_ids) >= MAX_IPHONE_PHOTO_EXPORT_ASSETS:
            break
    return asset_ids


def parse_json_object_text(value: Any) -> dict[str, Any]:
    text = str(value or "").strip()
    if not text.startswith("{"):
        return {}
    try:
        parsed = json.loads(text)
    except json.JSONDecodeError:
        return {}
    return parsed if isinstance(parsed, dict) else {}


def parse_bool_value(value: Any) -> bool | None:
    if isinstance(value, bool):
        return value
    if value is None:
        return None
    text = str(value).strip().lower()
    if text in {"1", "true", "yes", "y", "on"}:
        return True
    if text in {"0", "false", "no", "n", "off"}:
        return False
    return None


def parse_iphone_photo_mutation_ids(body: dict[str, Any], merged: dict[str, Any], text: str) -> list[str]:
    return (
        parse_iphone_photo_asset_ids(merged.get("asset_ids"))
        or parse_iphone_photo_asset_ids(merged.get("asset_id"))
        or parse_iphone_photo_asset_ids(merged.get("ids"))
        or parse_iphone_photo_asset_ids(merged.get("id"))
        or parse_iphone_photo_asset_ids(body.get("asset_ids"))
        or parse_iphone_photo_asset_ids(body.get("asset_id"))
        or parse_iphone_photo_asset_ids(text)
    )[:MAX_IPHONE_PHOTO_MUTATION_ASSETS]


def parse_iphone_photo_update_payload(body: dict[str, Any]) -> dict[str, Any]:
    payload = body.get("payload") if isinstance(body.get("payload"), dict) else {}
    text = str(payload.get("text") or body.get("text") or "").strip()
    parsed = parse_json_object_text(text)
    merged = {**parsed, **payload}
    asset_ids = parse_iphone_photo_mutation_ids(body, merged, text)
    if not asset_ids:
        raise ValueError("update-photos requires explicit PhotoKit local identifiers from photos-library.")

    raw_fields = merged.get("fields") if isinstance(merged.get("fields"), dict) else {}
    field_source = {**raw_fields, **merged}
    fields: dict[str, Any] = {}
    favorite = parse_bool_value(field_source.get("is_favorite", field_source.get("favorite")))
    if favorite is not None:
        fields["is_favorite"] = favorite
    hidden = parse_bool_value(field_source.get("is_hidden", field_source.get("hidden")))
    if hidden is not None:
        fields["is_hidden"] = hidden
    creation_date = str(field_source.get("creation_date") or field_source.get("created_at") or field_source.get("date") or "").strip()[:80]
    if creation_date:
        fields["creation_date"] = creation_date

    raw_location = field_source.get("location") if isinstance(field_source.get("location"), dict) else {}
    latitude = raw_location.get("latitude", field_source.get("latitude", field_source.get("lat")))
    longitude = raw_location.get("longitude", field_source.get("longitude", field_source.get("lon", field_source.get("lng"))))
    if latitude is not None and longitude is not None:
        try:
            fields["location"] = {
                "latitude": max(-90.0, min(90.0, float(latitude))),
                "longitude": max(-180.0, min(180.0, float(longitude))),
            }
        except (TypeError, ValueError):
            raise ValueError("update-photos location requires numeric latitude and longitude.") from None

    if not fields:
        raise ValueError("update-photos requires at least one field: is_favorite, is_hidden, creation_date, or location.")
    return {
        "asset_ids": asset_ids,
        "fields": fields,
        "count": len(asset_ids),
    }


def parse_iphone_photo_delete_payload(body: dict[str, Any]) -> dict[str, Any]:
    payload = body.get("payload") if isinstance(body.get("payload"), dict) else {}
    text = str(payload.get("text") or body.get("text") or "").strip()
    parsed = parse_json_object_text(text)
    merged = {**parsed, **payload}
    asset_ids = parse_iphone_photo_mutation_ids(body, merged, text)
    if not asset_ids:
        raise ValueError("delete-photos requires explicit PhotoKit local identifiers from photos-library.")
    return {
        "asset_ids": asset_ids,
        "count": len(asset_ids),
    }


def parse_iphone_photo_album_ids(value: Any) -> list[str]:
    if value is None:
        return []
    if isinstance(value, list):
        values = value
    else:
        text = str(value or "").strip()
        if not text:
            return []
        values = [item for item in re.split(r"[\n,]+", text) if item.strip()]
    album_ids: list[str] = []
    seen: set[str] = set()
    for item in values:
        album_id = str(item or "").strip()[:MAX_IPHONE_PHOTO_ASSET_ID_CHARS]
        if not album_id or album_id in seen:
            continue
        album_ids.append(album_id)
        seen.add(album_id)
        if len(album_ids) >= MAX_IPHONE_PHOTO_ALBUM_MUTATION_IDS:
            break
    return album_ids


def parse_iphone_photo_album_id(body: dict[str, Any], merged: dict[str, Any], text: str) -> str:
    album_ids = (
        parse_iphone_photo_album_ids(merged.get("album_ids"))
        or parse_iphone_photo_album_ids(merged.get("album_id"))
        or parse_iphone_photo_album_ids(merged.get("collection_ids"))
        or parse_iphone_photo_album_ids(merged.get("collection_id"))
        or parse_iphone_photo_album_ids(merged.get("id"))
        or parse_iphone_photo_album_ids(body.get("album_id"))
        or parse_iphone_photo_album_ids(text)
    )
    return album_ids[0] if album_ids else ""


def parse_iphone_photo_album_create_payload(body: dict[str, Any]) -> dict[str, Any]:
    payload = body.get("payload") if isinstance(body.get("payload"), dict) else {}
    text = str(payload.get("text") or body.get("text") or "").strip()
    parsed = parse_json_object_text(text)
    merged = {**parsed, **payload}
    title = str(merged.get("title") or merged.get("name") or (text if not parsed else "")).strip()[:200]
    if not title:
        raise ValueError("create-photo-album requires an album title.")
    asset_ids = parse_iphone_photo_asset_ids(merged.get("asset_ids") or merged.get("ids"))
    return {
        "title": title,
        "asset_ids": asset_ids[:MAX_IPHONE_PHOTO_MUTATION_ASSETS],
    }


def parse_iphone_photo_album_update_payload(body: dict[str, Any]) -> dict[str, Any]:
    payload = body.get("payload") if isinstance(body.get("payload"), dict) else {}
    text = str(payload.get("text") or body.get("text") or "").strip()
    parsed = parse_json_object_text(text)
    merged = {**parsed, **payload}
    album_id = parse_iphone_photo_album_id(body, merged, text)
    if not album_id:
        raise ValueError("update-photo-album requires an album identifier from photos-library.")
    title = str(merged.get("title") or merged.get("name") or "").strip()[:200]
    if not title:
        raise ValueError("update-photo-album requires a new title.")
    return {
        "album_id": album_id,
        "title": title,
    }


def parse_iphone_photo_album_delete_payload(body: dict[str, Any]) -> dict[str, Any]:
    payload = body.get("payload") if isinstance(body.get("payload"), dict) else {}
    text = str(payload.get("text") or body.get("text") or "").strip()
    parsed = parse_json_object_text(text)
    merged = {**parsed, **payload}
    album_ids = (
        parse_iphone_photo_album_ids(merged.get("album_ids"))
        or parse_iphone_photo_album_ids(merged.get("album_id"))
        or parse_iphone_photo_album_ids(merged.get("collection_ids"))
        or parse_iphone_photo_album_ids(merged.get("collection_id"))
        or parse_iphone_photo_album_ids(merged.get("ids"))
        or parse_iphone_photo_album_ids(merged.get("id"))
        or parse_iphone_photo_album_ids(body.get("album_ids"))
        or parse_iphone_photo_album_ids(text)
    )
    if not album_ids:
        raise ValueError("delete-photo-album requires explicit album identifiers from photos-library.")
    return {
        "album_ids": album_ids,
        "count": len(album_ids),
    }


def parse_iphone_photo_album_membership_payload(body: dict[str, Any], surface: str) -> dict[str, Any]:
    payload = body.get("payload") if isinstance(body.get("payload"), dict) else {}
    text = str(payload.get("text") or body.get("text") or "").strip()
    parsed = parse_json_object_text(text)
    merged = {**parsed, **payload}
    album_id = parse_iphone_photo_album_id(body, merged, "")
    if not album_id:
        raise ValueError(f"{surface} requires an album identifier from photos-library.")
    asset_ids = parse_iphone_photo_mutation_ids(body, merged, text)
    if not asset_ids:
        raise ValueError(f"{surface} requires explicit PhotoKit asset identifiers.")
    return {
        "album_id": album_id,
        "asset_ids": asset_ids,
        "count": len(asset_ids),
    }


def parse_iphone_contact_ids(value: Any) -> list[str]:
    if value is None:
        return []
    if isinstance(value, list):
        values = value
    else:
        text = str(value or "").strip()
        if not text:
            return []
        values = [item for item in re.split(r"[\n,]+", text) if item.strip()]
    contact_ids: list[str] = []
    seen: set[str] = set()
    for item in values:
        contact_id = str(item or "").strip()[:MAX_IPHONE_CONTACT_ID_CHARS]
        if not contact_id or contact_id in seen:
            continue
        contact_ids.append(contact_id)
        seen.add(contact_id)
        if len(contact_ids) >= MAX_IPHONE_CONTACT_MUTATION_IDS:
            break
    return contact_ids


def parse_iphone_eventkit_ids(value: Any) -> list[str]:
    return parse_iphone_contact_ids(value)


def parse_iphone_app_document_path_values(value: Any, *, allow_root: bool = False) -> list[str]:
    if value is None:
        return []
    if isinstance(value, list):
        values = value
    else:
        text = str(value or "").strip()
        if not text:
            return []
        if text.startswith("["):
            try:
                parsed = json.loads(text)
            except json.JSONDecodeError:
                parsed = None
            if isinstance(parsed, list):
                values = parsed
            else:
                values = [item for item in re.split(r"[\n,]+", text) if item.strip()]
        else:
            values = [item for item in re.split(r"[\n,]+", text) if item.strip()]
    paths: list[str] = []
    seen: set[str] = set()
    for item in values:
        raw = str(item or "").replace("\\", "/").strip()[:MAX_IPHONE_APP_DOCUMENT_PATH_CHARS]
        if not raw:
            continue
        if raw in {".", "./"}:
            if allow_root and "." not in seen:
                paths.append(".")
                seen.add(".")
            continue
        if raw.startswith("/") or "\x00" in raw:
            raise ValueError("App document paths must be relative to CodexHostFiles.")
        parts = [part for part in raw.split("/") if part and part != "."]
        if not parts:
            continue
        if any(part == ".." for part in parts):
            raise ValueError("App document paths cannot contain '..'.")
        normalized = "/".join(parts)
        if normalized in seen:
            continue
        paths.append(normalized)
        seen.add(normalized)
        if len(paths) >= MAX_IPHONE_APP_DOCUMENT_PATHS:
            break
    return paths


def parse_iphone_app_document_payload(body: dict[str, Any], *, allow_root: bool = False) -> dict[str, Any]:
    payload = body.get("payload") if isinstance(body.get("payload"), dict) else {}
    text = str(payload.get("text") or body.get("text") or "").strip()
    parsed = parse_json_object_text(text)
    merged = {**parsed, **payload}
    paths = (
        parse_iphone_app_document_path_values(merged.get("paths"), allow_root=allow_root)
        or parse_iphone_app_document_path_values(merged.get("path"), allow_root=allow_root)
        or parse_iphone_app_document_path_values(merged.get("relative_paths"), allow_root=allow_root)
        or parse_iphone_app_document_path_values(merged.get("relative_path"), allow_root=allow_root)
        or parse_iphone_app_document_path_values(body.get("paths"), allow_root=allow_root)
        or parse_iphone_app_document_path_values(body.get("path"), allow_root=allow_root)
        or parse_iphone_app_document_path_values(text, allow_root=allow_root)
    )
    if not paths:
        raise ValueError("App document export/delete requires a relative path inside CodexHostFiles.")
    return {
        "paths": paths,
        "path": paths[0],
        "count": len(paths),
    }


def iphone_granted_files_payload_parts(body: dict[str, Any]) -> tuple[dict[str, Any], str, dict[str, Any]]:
    payload = body.get("payload") if isinstance(body.get("payload"), dict) else {}
    text = str(payload.get("text") or body.get("text") or "").strip()
    parsed = parse_json_object_text(text)
    return {**parsed, **payload}, text, parsed


def iphone_granted_files_selection_id(merged: dict[str, Any], body: dict[str, Any]) -> str:
    return str(
        merged.get("selection_id")
        or merged.get("grant_id")
        or merged.get("id")
        or body.get("selection_id")
        or body.get("grant_id")
        or body.get("id")
        or ""
    ).strip()[:200]


def parse_iphone_granted_files_paths(body: dict[str, Any], *, allow_multiple: bool = True) -> dict[str, Any]:
    merged, text, parsed = iphone_granted_files_payload_parts(body)
    paths = (
        parse_iphone_app_document_path_values(merged.get("paths"), allow_root=False)
        or parse_iphone_app_document_path_values(merged.get("path"), allow_root=False)
        or parse_iphone_app_document_path_values(merged.get("relative_paths"), allow_root=False)
        or parse_iphone_app_document_path_values(merged.get("relative_path"), allow_root=False)
        or parse_iphone_app_document_path_values(body.get("paths"), allow_root=False)
        or parse_iphone_app_document_path_values(body.get("path"), allow_root=False)
        or parse_iphone_app_document_path_values(text if not parsed else "", allow_root=False)
    )
    if not paths:
        raise ValueError("Granted file operation requires a relative path inside a remembered iOS folder.")
    if not allow_multiple:
        paths = paths[:1]
    return {
        "selection_id": iphone_granted_files_selection_id(merged, body),
        "paths": paths,
        "path": paths[0],
        "count": len(paths),
    }


def parse_iphone_granted_files_move_payload(body: dict[str, Any]) -> dict[str, Any]:
    merged, text, parsed = iphone_granted_files_payload_parts(body)
    if not parsed and text and "=>" in text:
        source_text, destination_text = [part.strip() for part in text.split("=>", 1)]
    elif not parsed and text and "->" in text:
        source_text, destination_text = [part.strip() for part in text.split("->", 1)]
    else:
        source_text = str(
            merged.get("from_path")
            or merged.get("source_path")
            or merged.get("source")
            or merged.get("from")
            or merged.get("path")
            or body.get("from_path")
            or body.get("source_path")
            or body.get("path")
            or ""
        ).strip()
        destination_text = str(
            merged.get("to_path")
            or merged.get("destination_path")
            or merged.get("destination")
            or merged.get("to")
            or body.get("to_path")
            or body.get("destination_path")
            or body.get("destination")
            or ""
        ).strip()
    source_paths = parse_iphone_app_document_path_values(source_text, allow_root=False)
    destination_paths = parse_iphone_app_document_path_values(destination_text, allow_root=False)
    if not source_paths or not destination_paths:
        raise ValueError("granted-files-move requires source and destination relative paths.")
    overwrite = parse_bool_value(merged.get("overwrite", body.get("overwrite")))
    return {
        "selection_id": iphone_granted_files_selection_id(merged, body),
        "from_path": source_paths[0],
        "to_path": destination_paths[0],
        "overwrite": bool(overwrite),
    }


def parse_iphone_granted_files_text_payload(body: dict[str, Any], *, append: bool) -> dict[str, Any]:
    merged, text, parsed = iphone_granted_files_payload_parts(body)
    path_text = str(
        merged.get("path")
        or merged.get("relative_path")
        or merged.get("destination_path")
        or merged.get("destination")
        or body.get("path")
        or body.get("relative_path")
        or ""
    ).strip()
    content_value = (
        merged.get("content")
        if merged.get("content") is not None
        else merged.get("body")
        if merged.get("body") is not None
        else body.get("content")
        if body.get("content") is not None
        else body.get("body")
    )
    if not parsed and text and not path_text:
        path_text, separator, body_text = text.partition("\n")
        if separator:
            content_value = body_text
    paths = parse_iphone_app_document_path_values(path_text, allow_root=False)
    if not paths:
        raise ValueError("Granted text write requires a relative file path inside a remembered iOS folder.")
    if content_value is None:
        raise ValueError("Granted text write requires content/body text.")
    content = str(content_value)
    if len(content) > MAX_IPHONE_COMMAND_TEXT_CHARS:
        content = content[:MAX_IPHONE_COMMAND_TEXT_CHARS]
    append_newline = parse_bool_value(merged.get("append_newline", body.get("append_newline")))
    if append_newline:
        content += "\n"
    return {
        "selection_id": iphone_granted_files_selection_id(merged, body),
        "path": paths[0],
        "content": content,
        "character_count": len(content),
        "append": append,
    }


def iphone_command_payload(surface: str, body: dict[str, Any]) -> dict[str, Any]:
    payload = body.get("payload")
    if not isinstance(payload, dict):
        payload = {}
    if surface == "set-clipboard":
        text = str(payload.get("text") or body.get("text") or "")
        text = text[:MAX_IPHONE_COMMAND_TEXT_CHARS]
        if not text.strip():
            raise ValueError("set-clipboard requires non-empty text.")
        return {
            "text": text,
            "character_count": len(text),
        }
    if surface == "set-clipboard-url":
        url = str(payload.get("url") or body.get("url") or payload.get("text") or body.get("text") or "")
        url = url.strip()[:MAX_IPHONE_COMMAND_URL_CHARS]
        if not url:
            raise ValueError("set-clipboard-url requires a URL.")
        return {"url": url}
    if surface in {"export-file", "save-file", "save-media", "play-audio", "set-clipboard-file"}:
        path_text = str(payload.get("path") or body.get("path") or payload.get("text") or body.get("text") or "")
        name_text = str(payload.get("name") or body.get("name") or "")
        export = stage_iphone_export_from_path(
            path_text,
            name_text=name_text,
            allow_directory=surface not in {"save-media", "play-audio"},
        )
        return {
            "export": export,
            "export_id": export["id"],
            "download_url": export["download_url"],
            "download_path": export["download_path"],
            "name": export["name"],
            "mime_type": export["mime_type"],
            "size_bytes": export["size_bytes"],
            "source_path": export["source_path"],
            "archived": export["archived"],
        }
    if surface == "app-documents-list":
        return {}
    if surface == "app-documents-export":
        return parse_iphone_app_document_payload(body, allow_root=True)
    if surface == "app-documents-delete":
        return parse_iphone_app_document_payload(body, allow_root=False)
    if surface == "granted-files-list":
        raw_limit = payload.get("max_entries", body.get("max_entries", payload.get("limit", body.get("limit", payload.get("text", body.get("text", 200))))))
        try:
            max_entries = int(raw_limit)
        except (TypeError, ValueError):
            max_entries = 200
        return {"max_entries": max(1, min(MAX_IPHONE_GRANTED_FILE_ENTRIES, max_entries))}
    if surface in {"granted-files-resync", "granted-files-clear"}:
        return {}
    if surface == "granted-files-mkdir":
        return parse_iphone_granted_files_paths(body, allow_multiple=True)
    if surface == "granted-files-delete":
        return parse_iphone_granted_files_paths(body, allow_multiple=True)
    if surface == "granted-files-move":
        return parse_iphone_granted_files_move_payload(body)
    if surface == "granted-files-export":
        return parse_iphone_granted_files_paths(body, allow_multiple=True)
    if surface == "granted-files-write-text":
        return parse_iphone_granted_files_text_payload(body, append=False)
    if surface == "granted-files-append-text":
        return parse_iphone_granted_files_text_payload(body, append=True)
    if surface == "granted-files-save":
        text = str(payload.get("text") or body.get("text") or "").strip()
        parsed = parse_json_object_text(text)
        merged = {**parsed, **payload}
        path_text = str(
            merged.get("path")
            or merged.get("source_path")
            or body.get("path")
            or body.get("source_path")
            or (text if not parsed else "")
            or ""
        ).strip()
        name_text = str(merged.get("name") or body.get("name") or "").strip()
        export = stage_iphone_export_from_path(path_text, name_text=name_text, allow_directory=True)
        selection_id = str(
            merged.get("selection_id")
            or merged.get("grant_id")
            or merged.get("id")
            or body.get("selection_id")
            or body.get("grant_id")
            or body.get("id")
            or ""
        ).strip()[:200]
        relative_path = str(
            merged.get("relative_path")
            or merged.get("destination_path")
            or merged.get("destination")
            or merged.get("save_as")
            or body.get("relative_path")
            or body.get("destination_path")
            or body.get("destination")
            or ""
        ).replace("\\", "/").strip()[:MAX_IPHONE_APP_DOCUMENT_PATH_CHARS]
        overwrite = parse_bool_value(merged.get("overwrite", body.get("overwrite")))
        return {
            "export": export,
            "export_id": export["id"],
            "download_url": export["download_url"],
            "download_path": export["download_path"],
            "name": export["name"],
            "mime_type": export["mime_type"],
            "size_bytes": export["size_bytes"],
            "source_path": export["source_path"],
            "archived": export["archived"],
            "selection_id": selection_id,
            "relative_path": relative_path,
            "overwrite": bool(overwrite),
        }
    if surface == "open-url":
        url = str(payload.get("url") or body.get("url") or payload.get("text") or body.get("text") or "")
        url = url.strip()[:MAX_IPHONE_COMMAND_URL_CHARS]
        if not url:
            raise ValueError("open-url requires a URL or deep link.")
        return {"url": url}
    if surface == "run-shortcut":
        explicit_name = str(payload.get("name") or body.get("name") or payload.get("shortcut") or body.get("shortcut") or "").strip()
        text_candidate = str(payload.get("text") or body.get("text") or "").strip()
        name = (explicit_name or text_candidate)[:200]
        if not name:
            raise ValueError("run-shortcut requires a shortcut name.")
        input_mode = str(payload.get("input") or body.get("input") or "").strip().lower()[:40]
        shortcut_text = str(payload.get("shortcut_text") or body.get("shortcut_text") or payload.get("input_text") or body.get("input_text") or "").strip()
        if explicit_name and not shortcut_text:
            shortcut_text = text_candidate
        if not shortcut_text and input_mode == "text":
            shortcut_text = str(payload.get("body") or body.get("body") or "").strip()
        shortcut_text = shortcut_text[:MAX_IPHONE_COMMAND_TEXT_CHARS]
        if input_mode not in {"", "text", "clipboard"}:
            input_mode = "text" if shortcut_text else ""
        if shortcut_text and not input_mode:
            input_mode = "text"
        return {
            "name": name,
            "input": input_mode,
            "text": shortcut_text,
        }
    if surface == "share-text":
        text = str(payload.get("text") or body.get("text") or payload.get("body") or body.get("body") or "").strip()
        text = text[:MAX_IPHONE_COMMAND_TEXT_CHARS]
        if not text:
            raise ValueError("share-text requires text.")
        return {
            "text": text,
            "character_count": len(text),
        }
    if surface == "dial-phone":
        phone = str(payload.get("phone") or body.get("phone") or payload.get("text") or body.get("text") or "").strip()[:120]
        if not phone:
            raise ValueError("dial-phone requires a phone number.")
        return {"phone": phone}
    if surface == "compose-sms":
        recipient = str(payload.get("recipient") or body.get("recipient") or payload.get("phone") or body.get("phone") or payload.get("text") or body.get("text") or "").strip()[:120]
        message = str(payload.get("body") or body.get("body") or payload.get("message") or body.get("message") or "").strip()[:MAX_IPHONE_COMMAND_TEXT_CHARS]
        if not (recipient or message):
            raise ValueError("compose-sms requires a recipient or message.")
        return {
            "recipient": recipient,
            "body": message,
        }
    if surface == "compose-email":
        recipient = str(payload.get("recipient") or body.get("recipient") or payload.get("email") or body.get("email") or payload.get("text") or body.get("text") or "").strip()[:300]
        subject = str(payload.get("subject") or body.get("subject") or "").strip()[:300]
        message = str(payload.get("body") or body.get("body") or payload.get("message") or body.get("message") or "").strip()[:MAX_IPHONE_COMMAND_TEXT_CHARS]
        if not (recipient or subject or message):
            raise ValueError("compose-email requires a recipient, subject, or body.")
        return {
            "recipient": recipient,
            "subject": subject,
            "body": message,
        }
    if surface == "authenticate-owner":
        reason = str(payload.get("reason") or body.get("reason") or payload.get("text") or body.get("text") or "Authenticate Codex iPhone control.").strip()[:200]
        if not reason:
            reason = "Authenticate Codex iPhone control."
        policy = str(payload.get("policy") or body.get("policy") or "owner").strip().lower()[:40]
        if policy not in {"owner", "biometrics"}:
            policy = "owner"
        return {
            "reason": reason,
            "policy": policy,
        }
    if surface == "open-settings":
        return {"target": "app-settings"}
    if surface == "notify":
        title = str(payload.get("title") or body.get("title") or "Codex").strip()[:120] or "Codex"
        message = str(payload.get("body") or body.get("body") or payload.get("text") or body.get("text") or "").strip()[:500]
        if not message:
            raise ValueError("notify requires notification text.")
        return {
            "title": title,
            "body": message,
        }
    if surface == "vibrate":
        raw_count = payload.get("count", body.get("count", 1))
        try:
            count = int(raw_count)
        except (TypeError, ValueError):
            count = 1
        count = max(1, min(MAX_IPHONE_HAPTIC_COUNT, count))
        pattern = str(payload.get("pattern") or body.get("pattern") or "impact").strip()[:40] or "impact"
        return {
            "count": count,
            "pattern": pattern,
        }
    if surface == "speak-text":
        text = str(payload.get("text") or body.get("text") or payload.get("body") or body.get("body") or "").strip()
        text = text[:MAX_IPHONE_SPEECH_TEXT_CHARS]
        if not text:
            raise ValueError("speak-text requires text.")
        raw_rate = payload.get("rate", body.get("rate", 0.5))
        try:
            rate = float(raw_rate)
        except (TypeError, ValueError):
            rate = 0.5
        rate = max(0.1, min(0.7, rate))
        return {
            "text": text,
            "rate": rate,
        }
    if surface == "play-media-item":
        persistent_id = str(
            payload.get("persistent_id")
            or payload.get("media_id")
            or payload.get("id")
            or payload.get("text")
            or body.get("persistent_id")
            or body.get("media_id")
            or body.get("id")
            or body.get("text")
            or ""
        ).strip()[:120]
        if not persistent_id:
            raise ValueError("play-media-item requires a media persistent ID from media-library.")
        return {
            "persistent_id": persistent_id,
        }
    if surface == "media-control":
        action = str(payload.get("action") or payload.get("text") or body.get("action") or body.get("text") or "play").strip().lower()[:40]
        aliases = {
            "resume": "play",
            "next": "next",
            "skip-next": "next",
            "previous": "previous",
            "prev": "previous",
            "skip-previous": "previous",
        }
        action = aliases.get(action, action)
        if action not in {"play", "pause", "stop", "next", "previous"}:
            raise ValueError("media-control action must be one of: play, pause, stop, next, previous.")
        return {
            "action": action,
        }
    if surface == "bluetooth-scan":
        raw_duration = payload.get("duration_seconds", body.get("duration_seconds", payload.get("seconds", body.get("seconds", payload.get("text", body.get("text", 8))))))
        try:
            duration = float(raw_duration)
        except (TypeError, ValueError):
            duration = 8.0
        duration = max(2.0, min(float(MAX_IPHONE_BLUETOOTH_SCAN_SECONDS), duration))
        return {
            "duration_seconds": duration,
        }
    if surface == "screen-snapshot":
        image_format = str(payload.get("format") or body.get("format") or "jpeg").strip().lower()
        if image_format not in {"jpeg", "png"}:
            image_format = "jpeg"
        return {"format": image_format}
    if surface == "webview-reload":
        ignore_cache = parse_bool_value(payload.get("ignore_cache", body.get("ignore_cache")))
        return {"ignore_cache": True if ignore_cache is None else bool(ignore_cache)}
    if surface == "webview-navigate":
        url = str(payload.get("url") or body.get("url") or payload.get("text") or body.get("text") or "")
        url = url.strip()[:MAX_IPHONE_COMMAND_URL_CHARS]
        if not url:
            raise ValueError("webview-navigate requires a URL.")
        reload_ignoring_cache = parse_bool_value(payload.get("reload_ignoring_cache", body.get("reload_ignoring_cache")))
        allow_external = parse_bool_value(payload.get("allow_external", body.get("allow_external")))
        return {
            "url": url,
            "reload_ignoring_cache": bool(reload_ignoring_cache),
            "allow_external": bool(allow_external),
        }
    if surface == "webview-evaluate":
        script = str(
            payload.get("script")
            or payload.get("code")
            or payload.get("javascript")
            or payload.get("js")
            or body.get("script")
            or body.get("code")
            or payload.get("text")
            or body.get("text")
            or ""
        )
        script = script[:MAX_IPHONE_WEBVIEW_SCRIPT_CHARS]
        if not script.strip():
            raise ValueError("webview-evaluate requires JavaScript source.")
        return {
            "script": script,
            "character_count": len(script),
        }
    if surface == "fetch-url":
        url = str(payload.get("url") or body.get("url") or payload.get("text") or body.get("text") or "")
        url = url.strip()[:MAX_IPHONE_COMMAND_URL_CHARS]
        if not url:
            raise ValueError("fetch-url requires a URL.")
        raw_max_bytes = payload.get("max_bytes", body.get("max_bytes", MAX_IPHONE_FETCH_BYTES))
        try:
            max_bytes = int(raw_max_bytes)
        except (TypeError, ValueError):
            max_bytes = MAX_IPHONE_FETCH_BYTES
        max_bytes = max(1024, min(MAX_IPHONE_FETCH_BYTES, max_bytes))
        return {
            "url": url,
            "max_bytes": max_bytes,
        }
    if surface == "http-request":
        url = str(payload.get("url") or body.get("url") or payload.get("text") or body.get("text") or "")
        url = url.strip()[:MAX_IPHONE_COMMAND_URL_CHARS]
        if not url:
            raise ValueError("http-request requires a URL.")
        method = str(payload.get("method") or body.get("method") or "GET").strip().upper()
        if method not in ALLOWED_IPHONE_HTTP_METHODS:
            raise ValueError(f"http-request method must be one of: {', '.join(sorted(ALLOWED_IPHONE_HTTP_METHODS))}.")
        headers_input = payload.get("headers") if isinstance(payload.get("headers"), dict) else body.get("headers")
        headers: dict[str, str] = {}
        if isinstance(headers_input, dict):
            for key, value in headers_input.items():
                header_key = str(key).strip()
                if not header_key:
                    continue
                header_value = str(value).strip()
                if not header_value:
                    continue
                headers[header_key[:120]] = header_value[:MAX_IPHONE_REQUEST_HEADER_CHARS]
        request_body = str(payload.get("body") if payload.get("body") is not None else body.get("request_body") if body.get("request_body") is not None else body.get("body") if body.get("body") is not None else "")
        request_body = request_body[:MAX_IPHONE_REQUEST_BODY_CHARS]
        raw_max_bytes = payload.get("max_bytes", body.get("max_bytes", MAX_IPHONE_FETCH_BYTES))
        try:
            max_bytes = int(raw_max_bytes)
        except (TypeError, ValueError):
            max_bytes = MAX_IPHONE_FETCH_BYTES
        max_bytes = max(1024, min(MAX_IPHONE_FETCH_BYTES, max_bytes))
        return {
            "url": url,
            "method": method,
            "headers": headers,
            "body": request_body,
            "body_bytes": len(request_body.encode("utf-8")),
            "max_bytes": max_bytes,
        }
    if surface == "network-probe":
        targets_input = payload.get("targets") or body.get("targets")
        if targets_input is None:
            text = str(payload.get("target") or body.get("target") or payload.get("url") or body.get("url") or payload.get("text") or body.get("text") or "")
            targets_input = [item.strip() for item in re.split(r"[\n,]+", text) if item.strip()]
        if not isinstance(targets_input, list):
            targets_input = [targets_input]
        targets = [parse_iphone_network_probe_target(item) for item in targets_input[:MAX_IPHONE_NETWORK_TARGETS]]
        if not targets:
            raise ValueError("network-probe requires at least one host:port target.")
        raw_timeout_ms = payload.get("timeout_ms", body.get("timeout_ms", 2500))
        try:
            timeout_ms = int(raw_timeout_ms)
        except (TypeError, ValueError):
            timeout_ms = 2500
        timeout_ms = max(500, min(10_000, timeout_ms))
        return {
            "targets": targets,
            "timeout_ms": timeout_ms,
        }
    if surface == "local-network-scan":
        return parse_iphone_local_network_scan(body)
    if surface == "photos-export":
        text = str(payload.get("text") or body.get("text") or "").strip()
        asset_ids = (
            parse_iphone_photo_asset_ids(payload.get("asset_ids"))
            or parse_iphone_photo_asset_ids(payload.get("ids"))
            or parse_iphone_photo_asset_ids(payload.get("id"))
            or parse_iphone_photo_asset_ids(body.get("asset_ids"))
            or parse_iphone_photo_asset_ids(text)
        )
        raw_limit = payload.get("limit", body.get("limit", payload.get("count", body.get("count", None))))
        if raw_limit is None and text:
            match = re.fullmatch(r"latest(?:\s*[:= ]\s*(\d+))?", text.lower()) or re.fullmatch(r"(\d+)", text)
            if match:
                raw_limit = match.group(1) or text
        try:
            limit = int(raw_limit)
        except (TypeError, ValueError):
            limit = 10
        limit = max(1, min(MAX_IPHONE_PHOTO_EXPORT_ASSETS, limit))
        return {
            "asset_ids": asset_ids,
            "limit": limit,
            "mode": "ids" if asset_ids else "latest",
        }
    if surface == "update-photos":
        return parse_iphone_photo_update_payload(body)
    if surface == "delete-photos":
        return parse_iphone_photo_delete_payload(body)
    if surface == "create-photo-album":
        return parse_iphone_photo_album_create_payload(body)
    if surface == "update-photo-album":
        return parse_iphone_photo_album_update_payload(body)
    if surface == "delete-photo-album":
        return parse_iphone_photo_album_delete_payload(body)
    if surface in {"add-photos-to-album", "remove-photos-from-album"}:
        return parse_iphone_photo_album_membership_payload(body, surface)
    if surface == "add-calendar-event":
        title = str(payload.get("title") or body.get("title") or payload.get("text") or body.get("text") or "").strip()[:200]
        if not title:
            raise ValueError("add-calendar-event requires an event title.")
        notes = str(payload.get("notes") or body.get("notes") or "").strip()[:1000]
        location = str(payload.get("location") or body.get("location") or "").strip()[:300]
        start = str(payload.get("start") or body.get("start") or "").strip()
        end = str(payload.get("end") or body.get("end") or "").strip()
        return {
            "title": title,
            "notes": notes,
            "location": location,
            "start": start,
            "end": end,
        }
    if surface == "add-reminder":
        title = str(payload.get("title") or body.get("title") or payload.get("text") or body.get("text") or "").strip()[:200]
        if not title:
            raise ValueError("add-reminder requires a reminder title.")
        notes = str(payload.get("notes") or body.get("notes") or "").strip()[:1000]
        due = str(payload.get("due") or body.get("due") or "").strip()
        return {
            "title": title,
            "notes": notes,
            "due": due,
        }
    if surface == "update-calendar-event":
        text = str(payload.get("text") or body.get("text") or "").strip()
        parsed = parse_json_object_text(text)
        merged = {**parsed, **payload}
        event_id = str(
            merged.get("event_id")
            or merged.get("event_identifier")
            or merged.get("calendar_item_id")
            or merged.get("identifier")
            or merged.get("id")
            or body.get("event_id")
            or body.get("event_identifier")
            or body.get("id")
            or ""
        ).strip()[:MAX_IPHONE_CONTACT_ID_CHARS]
        if not event_id:
            raise ValueError("update-calendar-event requires an event identifier from calendar export.")
        fields: dict[str, Any] = {}
        for key, limit in {
            "title": 200,
            "notes": 1000,
            "location": 300,
            "start": 120,
            "end": 120,
        }.items():
            if key in merged:
                fields[key] = str(merged.get(key) or "").strip()[:limit]
        if "all_day" in merged:
            fields["all_day"] = bool(merged.get("all_day"))
        if not fields:
            raise ValueError("update-calendar-event requires at least one editable field.")
        return {
            "event_id": event_id,
            "fields": fields,
        }
    if surface == "delete-calendar-event":
        text = str(payload.get("text") or body.get("text") or "").strip()
        parsed = parse_json_object_text(text)
        merged = {**parsed, **payload}
        event_ids = (
            parse_iphone_eventkit_ids(merged.get("event_ids"))
            or parse_iphone_eventkit_ids(merged.get("event_id"))
            or parse_iphone_eventkit_ids(merged.get("event_identifier"))
            or parse_iphone_eventkit_ids(merged.get("calendar_item_id"))
            or parse_iphone_eventkit_ids(merged.get("ids"))
            or parse_iphone_eventkit_ids(merged.get("id"))
            or parse_iphone_eventkit_ids(body.get("event_ids"))
            or parse_iphone_eventkit_ids(text)
        )
        if not event_ids:
            raise ValueError("delete-calendar-event requires one or more event identifiers from calendar export.")
        return {
            "event_ids": event_ids,
            "count": len(event_ids),
        }
    if surface == "update-reminder":
        text = str(payload.get("text") or body.get("text") or "").strip()
        parsed = parse_json_object_text(text)
        merged = {**parsed, **payload}
        reminder_id = str(
            merged.get("reminder_id")
            or merged.get("reminder_identifier")
            or merged.get("calendar_item_id")
            or merged.get("identifier")
            or merged.get("id")
            or body.get("reminder_id")
            or body.get("reminder_identifier")
            or body.get("id")
            or ""
        ).strip()[:MAX_IPHONE_CONTACT_ID_CHARS]
        if not reminder_id:
            raise ValueError("update-reminder requires a reminder identifier from reminders export.")
        fields = {}
        for key, limit in {
            "title": 200,
            "notes": 1000,
            "due": 120,
        }.items():
            if key in merged:
                fields[key] = str(merged.get(key) or "").strip()[:limit]
        if "completed" in merged:
            fields["completed"] = bool(merged.get("completed"))
        if "priority" in merged:
            try:
                fields["priority"] = int(merged.get("priority"))
            except (TypeError, ValueError):
                fields["priority"] = 0
        if not fields:
            raise ValueError("update-reminder requires at least one editable field.")
        return {
            "reminder_id": reminder_id,
            "fields": fields,
        }
    if surface == "delete-reminder":
        text = str(payload.get("text") or body.get("text") or "").strip()
        parsed = parse_json_object_text(text)
        merged = {**parsed, **payload}
        reminder_ids = (
            parse_iphone_eventkit_ids(merged.get("reminder_ids"))
            or parse_iphone_eventkit_ids(merged.get("reminder_id"))
            or parse_iphone_eventkit_ids(merged.get("reminder_identifier"))
            or parse_iphone_eventkit_ids(merged.get("calendar_item_id"))
            or parse_iphone_eventkit_ids(merged.get("ids"))
            or parse_iphone_eventkit_ids(merged.get("id"))
            or parse_iphone_eventkit_ids(body.get("reminder_ids"))
            or parse_iphone_eventkit_ids(text)
        )
        if not reminder_ids:
            raise ValueError("delete-reminder requires one or more reminder identifiers from reminders export.")
        return {
            "reminder_ids": reminder_ids,
            "count": len(reminder_ids),
        }
    if surface == "add-contact":
        name = str(payload.get("name") or body.get("name") or payload.get("text") or body.get("text") or "").strip()[:200]
        given_name = str(payload.get("given_name") or body.get("given_name") or "").strip()[:100]
        family_name = str(payload.get("family_name") or body.get("family_name") or "").strip()[:100]
        if not (name or given_name or family_name):
            raise ValueError("add-contact requires a contact name.")
        phone = str(payload.get("phone") or body.get("phone") or "").strip()[:80]
        email = str(payload.get("email") or body.get("email") or "").strip()[:200]
        organization = str(payload.get("organization") or body.get("organization") or "").strip()[:200]
        note = str(payload.get("note") or body.get("note") or "").strip()[:1000]
        return {
            "name": name,
            "given_name": given_name,
            "family_name": family_name,
            "phone": phone,
            "email": email,
            "organization": organization,
            "note": note,
        }
    if surface == "update-contact":
        text = str(payload.get("text") or body.get("text") or "").strip()
        parsed = parse_json_object_text(text)
        merged = {**parsed, **payload}
        contact_id = str(
            merged.get("contact_id")
            or merged.get("identifier")
            or merged.get("id")
            or body.get("contact_id")
            or body.get("identifier")
            or body.get("id")
            or (text if text and not parsed and "\n" not in text and "," not in text else "")
            or ""
        ).strip()[:MAX_IPHONE_CONTACT_ID_CHARS]
        if not contact_id:
            raise ValueError("update-contact requires a contact identifier from contacts-all.")
        fields: dict[str, Any] = {}
        for key, limit in {
            "name": 200,
            "given_name": 100,
            "family_name": 100,
            "phone": 80,
            "email": 200,
            "organization": 200,
            "note": 1000,
        }.items():
            if key in merged:
                fields[key] = str(merged.get(key) or "").strip()[:limit]
        if not fields:
            raise ValueError("update-contact requires at least one editable field.")
        return {
            "contact_id": contact_id,
            "fields": fields,
        }
    if surface == "delete-contact":
        text = str(payload.get("text") or body.get("text") or "").strip()
        parsed = parse_json_object_text(text)
        merged = {**parsed, **payload}
        contact_ids = (
            parse_iphone_contact_ids(merged.get("contact_ids"))
            or parse_iphone_contact_ids(merged.get("ids"))
            or parse_iphone_contact_ids(merged.get("contact_id"))
            or parse_iphone_contact_ids(merged.get("identifier"))
            or parse_iphone_contact_ids(merged.get("id"))
            or parse_iphone_contact_ids(body.get("contact_ids"))
            or parse_iphone_contact_ids(text)
        )
        if not contact_ids:
            raise ValueError("delete-contact requires one or more contact identifiers from contacts-all.")
        return {
            "contact_ids": contact_ids,
            "count": len(contact_ids),
        }
    return {}


def build_iphone_command(
    *,
    surface: str,
    label: str = "",
    source: str = "host-api",
    payload: dict[str, Any] | None = None,
    created_at: str = "",
    batch_id: str = "",
    batch_label: str = "",
    batch_index: int | None = None,
    batch_count: int | None = None,
) -> dict[str, Any]:
    normalized_surface = surface.strip()
    if normalized_surface not in ALLOWED_IPHONE_COMMAND_SURFACES:
        raise ValueError(f"Unsupported iPhone command surface: {normalized_surface}")
    command = {
        "id": secrets.token_urlsafe(8),
        "surface": normalized_surface,
        "label": label.strip() or IPHONE_COMMAND_LABELS.get(normalized_surface, normalized_surface),
        "source": source.strip() or "host-api",
        "status": "pending",
        "payload": payload or {},
        "attempts": 0,
        "max_attempts": MAX_IPHONE_COMMAND_ATTEMPTS,
        "created_at": created_at or datetime.now().isoformat(timespec="seconds"),
    }
    if batch_id:
        command["batch_id"] = batch_id
        command["batch_label"] = batch_label
        command["batch_index"] = batch_index
        command["batch_count"] = batch_count
    return command


def enqueue_iphone_command(surface: str, label: str = "", source: str = "host-api", payload: dict[str, Any] | None = None) -> dict[str, Any]:
    command = build_iphone_command(surface=surface, label=label, source=source, payload=payload)
    with _IPHONE_COMMAND_LOCK:
        _IPHONE_COMMAND_QUEUE.append(command)
        persist_iphone_command_state_unlocked()
    return public_iphone_command(command)


def enqueue_iphone_command_preset(preset: str, source: str = "host-api") -> list[dict[str, Any]]:
    normalized_preset = preset.strip()
    surfaces = IPHONE_COMMAND_PRESETS.get(normalized_preset)
    if not surfaces:
        raise ValueError(f"Unsupported iPhone command preset: {normalized_preset}")
    preset_label = IPHONE_COMMAND_PRESET_LABELS.get(normalized_preset, normalized_preset)
    created_at = datetime.now().isoformat(timespec="seconds")
    commands: list[dict[str, Any]] = []
    with _IPHONE_COMMAND_LOCK:
        for surface in surfaces:
            command = build_iphone_command(
                surface=surface,
                label=f"{preset_label}: {IPHONE_COMMAND_LABELS.get(surface, surface)}",
                source=source,
                payload={},
                created_at=created_at,
            )
            _IPHONE_COMMAND_QUEUE.append(command)
            commands.append(command)
        persist_iphone_command_state_unlocked()
    return [public_iphone_command(command) for command in commands]


def prepared_iphone_batch_commands(body: dict[str, Any]) -> list[dict[str, Any]]:
    raw_commands = body.get("commands")
    if not isinstance(raw_commands, list) or not raw_commands:
        raise ValueError("commands must be a non-empty array.")
    if len(raw_commands) > MAX_IPHONE_COMMAND_BATCH:
        raise ValueError(f"commands can contain at most {MAX_IPHONE_COMMAND_BATCH} items.")

    prepared: list[dict[str, Any]] = []
    for index, item in enumerate(raw_commands, start=1):
        if isinstance(item, str):
            item_body: dict[str, Any] = {"surface": item}
        elif isinstance(item, dict):
            item_body = dict(item)
        else:
            raise ValueError(f"Command {index} must be an object or surface string.")
        surface = str(item_body.get("surface") or item_body.get("command") or "").strip()
        if not surface:
            raise ValueError(f"Command {index} is missing a surface.")
        payload = iphone_command_payload(surface, item_body)
        prepared.append(
            {
                "surface": surface,
                "label": str(item_body.get("label") or "").strip(),
                "source": str(item_body.get("source") or "").strip(),
                "payload": payload,
            }
        )
    return prepared


def enqueue_iphone_command_batch(body: dict[str, Any]) -> dict[str, Any]:
    prepared = prepared_iphone_batch_commands(body)
    source = str(body.get("source") or "host-batch").strip() or "host-batch"
    batch_label = str(body.get("label") or body.get("batch_label") or "Phone command batch").strip()[:120] or "Phone command batch"
    batch_id = secrets.token_urlsafe(8)
    created_at = datetime.now().isoformat(timespec="seconds")
    batch_count = len(prepared)
    commands: list[dict[str, Any]] = []
    with _IPHONE_COMMAND_LOCK:
        for index, item in enumerate(prepared, start=1):
            label = item["label"] or f"{batch_label}: {IPHONE_COMMAND_LABELS.get(item['surface'], item['surface'])}"
            command = build_iphone_command(
                surface=item["surface"],
                label=label,
                source=item["source"] or source,
                payload=item["payload"],
                created_at=created_at,
                batch_id=batch_id,
                batch_label=batch_label,
                batch_index=index,
                batch_count=batch_count,
            )
            _IPHONE_COMMAND_QUEUE.append(command)
            commands.append(command)
        persist_iphone_command_state_unlocked()
    return {
        "batch_id": batch_id,
        "batch_label": batch_label,
        "commands_added": [public_iphone_command(command) for command in commands],
    }


def consume_iphone_command(client: str = "wkwebview") -> dict[str, Any] | None:
    with _IPHONE_COMMAND_LOCK:
        requeued, failed = requeue_stale_iphone_commands_unlocked()
        if not _IPHONE_COMMAND_QUEUE:
            if requeued or failed:
                persist_iphone_command_state_unlocked()
            return None
        now = datetime.now()
        command = dict(_IPHONE_COMMAND_QUEUE.popleft())
        attempts = iphone_command_attempts(command) + 1
        command["status"] = "consumed"
        command["client"] = client.strip() or "wkwebview"
        command["attempts"] = attempts
        command["max_attempts"] = MAX_IPHONE_COMMAND_ATTEMPTS
        command["consumed_at"] = now.isoformat(timespec="seconds")
        command["lease_expires_at"] = (now + timedelta(seconds=IPHONE_COMMAND_LEASE_SECONDS)).isoformat(timespec="seconds")
        _IPHONE_COMMAND_HISTORY.appendleft(command)
        persist_iphone_command_state_unlocked()
        return public_iphone_command(command)


def complete_iphone_command(command_id: str, result: dict[str, Any], client: str = "") -> dict[str, Any] | None:
    completed_at = datetime.now().isoformat(timespec="seconds")
    sanitized_result = {
        "error": str(result.get("error") or "")[:500],
        "saved_count": int(result.get("saved_count") or 0),
        "warning_count": int(result.get("warning_count") or 0),
    }
    with _IPHONE_COMMAND_LOCK:
        for command in _IPHONE_COMMAND_HISTORY:
            if command.get("id") != command_id:
                continue
            command["status"] = "failed" if sanitized_result["error"] else "completed"
            command["completed_at"] = completed_at
            command["result"] = sanitized_result
            if client.strip():
                command["client"] = client.strip()
            persist_iphone_command_state_unlocked()
            return public_iphone_command(command)
        for command in list(_IPHONE_COMMAND_QUEUE):
            if command.get("id") != command_id:
                continue
            _IPHONE_COMMAND_QUEUE.remove(command)
            completed_command = dict(command)
            completed_command["status"] = "failed" if sanitized_result["error"] else "completed"
            completed_command["completed_at"] = completed_at
            completed_command["result"] = sanitized_result
            if client.strip():
                completed_command["client"] = client.strip()
            _IPHONE_COMMAND_HISTORY.appendleft(completed_command)
            persist_iphone_command_state_unlocked()
            return public_iphone_command(completed_command)
    return None


def full_access_status(probe: bool = False) -> dict[str, Any]:
    cwd = codex_cwd()
    upload_dir = iphone_upload_dir()
    native_readiness = iphone_native_readiness(probe=probe)
    return {
        "enabled": True,
        "label": "Full Access",
        "mode": {
            "approvalPolicy": "never",
            "sandbox": "danger-full-access",
            "cwd": cwd,
            "runtimeWorkspaceRoots": [cwd],
            "auth": {
                "mode": codex_auth_mode(),
                "tokenRequired": codex_auth_required(),
            },
        },
        "internet": {
            "enabled": True,
            "probe": internet_probe() if probe else {"checked": False, "reachable": None},
        },
        "files": {
            "host": {
                "enabled": True,
                "mode": "unrestricted",
                "root": "/",
                "cwd": cwd,
                "endpoint": "/api/host/files",
                "shell_endpoint": "/api/host/shell",
                "capabilities": {
                    "list": True,
                    "read_preview": True,
                    "download": True,
                    "write": True,
                    "append": True,
                    "mkdir": True,
                    "copy": True,
                    "rename": True,
                    "delete": True,
                    "shell": True,
                },
            },
            "iphone": {
                "enabled": True,
                "mode": "system-picker-host-bridge",
                "upload_dir": str(upload_dir),
                "export_dir": str(iphone_export_dir()),
                "capabilities": {
                    "html_file_picker": True,
                    "html_directory_picker": "browser-dependent",
                    "ios_html_directory_picker": False,
                    "pwa_share_target": "available after install where Web Share Target is supported",
                    "pwa_share_target_text_url": True,
                    "wkwebview_native_picker": True,
                    "wkwebview_native_folder_picker": True,
                    "wkwebview_open_in_import": True,
                    "wkwebview_cached_resync": True,
                    "wkwebview_session_heartbeat": True,
                    "wkwebview_host_command_queue": True,
                    "wkwebview_camera_capture": True,
                    "wkwebview_video_capture": True,
                    "wkwebview_document_scan": True,
                    "wkwebview_photo_library": True,
                    "wkwebview_photo_library_catalog": True,
                    "wkwebview_photo_library_asset_export": True,
                    "wkwebview_photo_library_update_delete": True,
                    "wkwebview_photo_album_update_delete": True,
                    "wkwebview_clipboard_import": True,
                    "wkwebview_clipboard_data_import": True,
                    "wkwebview_clipboard_export": True,
                    "wkwebview_clipboard_url_export": True,
                    "wkwebview_clipboard_file_export": True,
                    "wkwebview_host_file_export": True,
                    "wkwebview_open_url": True,
                    "wkwebview_run_shortcut": True,
                    "wkwebview_share_text": True,
                    "wkwebview_phone_dialer": True,
                    "wkwebview_messages_compose": True,
                    "wkwebview_mail_compose": True,
                    "wkwebview_owner_authentication": True,
                    "wkwebview_open_settings": True,
                    "wkwebview_local_notification": True,
                    "wkwebview_haptics": True,
                    "wkwebview_speech_synthesis": True,
                    "wkwebview_audio_playback": True,
                    "wkwebview_media_library": True,
                    "wkwebview_media_playback_control": True,
                    "wkwebview_bluetooth_scan": True,
                    "wkwebview_screen_snapshot": True,
                    "wkwebview_reload_navigate": True,
                    "wkwebview_javascript_evaluate": True,
                    "wkwebview_iphone_network_fetch": True,
                    "wkwebview_iphone_http_request": True,
                    "wkwebview_iphone_tcp_network_probe": True,
                    "wkwebview_iphone_local_network_scan": True,
                    "wkwebview_app_documents_save": True,
                    "wkwebview_app_documents_list_export_delete": True,
                    "wkwebview_granted_files_list_resync_clear": True,
                    "wkwebview_granted_files_save": True,
                    "wkwebview_granted_files_export": True,
                    "wkwebview_granted_files_text_write": True,
                    "wkwebview_granted_files_mutate": True,
                    "wkwebview_photo_library_save": True,
                    "wkwebview_device_profile": True,
                    "wkwebview_location_snapshot": True,
                    "wkwebview_contacts_import": True,
                    "wkwebview_contacts_full_export": True,
                    "wkwebview_contacts_write": True,
                    "wkwebview_contacts_update": True,
                    "wkwebview_contacts_delete": True,
                    "wkwebview_microphone_audio": True,
                    "wkwebview_motion_sensors": True,
                    "wkwebview_calendar_export": True,
                    "wkwebview_reminders_export": True,
                    "wkwebview_calendar_write": True,
                    "wkwebview_reminder_write": True,
                    "wkwebview_calendar_update_delete": True,
                    "wkwebview_reminder_update_delete": True,
                    "wkwebview_torch_control": True,
                    "wkwebview_brightness_control": True,
                    "wkwebview_keep_awake_control": True,
                    "native_wrapper_preflight": True,
                    "native_wrapper_config": True,
                    "native_wrapper_signing": True,
                    "native_wrapper_diagnose": True,
                    "native_wrapper_recover_coredevice": True,
                    "native_wrapper_pair": True,
                    "native_wrapper_watch_install": True,
                    "native_wrapper_install": True,
                    "native_wrapper_launch": True,
                    "host_filesystem_after_upload": "unrestricted",
                },
                "native": native_readiness,
                "sessions": iphone_sessions_state(),
                "ops": {
                    "endpoint": "/api/iphone/ops",
                    "config_endpoint": "/api/iphone/ops/config",
                    "signing_endpoint": "/api/iphone/ops/signing",
                    "preflight_endpoint": "/api/iphone/ops/preflight",
                    "diagnose_endpoint": "/api/iphone/ops/diagnose",
                    "recover_endpoint": "/api/iphone/ops/recover",
                    "pair_endpoint": "/api/iphone/ops/pair",
                    "watch_endpoint": "/api/iphone/ops/watch",
                    "watch_stop_endpoint": "/api/iphone/ops/watch/stop",
                    "install_endpoint": "/api/iphone/ops/install",
                    "launch_endpoint": "/api/iphone/ops/launch",
                },
                "commands": iphone_command_state(include_history=False),
                "recent": list_iphone_files(upload_dir),
                "batches": list_iphone_batches(upload_dir),
                "exports": list_iphone_exports(),
            },
        },
    }


def resolve_host_filesystem_path(value: str | None, default: str | None = None) -> Path:
    raw = str(value or default or "").strip()
    if not raw:
        raw = codex_cwd()
    if "\x00" in raw:
        raise ValueError("Host path cannot contain NUL bytes.")
    candidate = Path(raw).expanduser()
    if not candidate.is_absolute():
        candidate = Path(codex_cwd()) / candidate
    return candidate.resolve(strict=False)


def is_filesystem_root(path: Path) -> bool:
    resolved = path.resolve(strict=False)
    return resolved == resolved.parent


def host_file_record(path: Path) -> dict[str, Any]:
    exists = path.exists() or path.is_symlink()
    record: dict[str, Any] = {
        "name": path.name or str(path),
        "path": str(path),
        "parent": str(path.parent),
        "exists": exists,
    }
    if not exists:
        return record
    try:
        stat_result = path.lstat() if path.is_symlink() else path.stat()
    except OSError as exc:
        record["error"] = str(exc)
        return record
    mime_type, _encoding = mimetypes.guess_type(path.name)
    record.update(
        {
            "is_file": path.is_file(),
            "is_directory": path.is_dir(),
            "is_symlink": path.is_symlink(),
            "mime_type": mime_type or "application/octet-stream",
            "size": human_size(stat_result.st_size),
            "size_bytes": stat_result.st_size,
            "modified": iso_from_timestamp(stat_result.st_mtime),
            "created": iso_from_timestamp(stat_result.st_ctime),
            "mode": oct(stat_result.st_mode & 0o777),
            "uid": stat_result.st_uid,
            "gid": stat_result.st_gid,
        }
    )
    if path.is_symlink():
        try:
            record["link_target"] = os.readlink(path)
        except OSError:
            pass
    return record


def list_host_files(path: Path, limit: int = MAX_HOST_FILE_ROWS) -> list[dict[str, Any]]:
    if not path.exists():
        raise FileNotFoundError("Host path was not found.")
    if not path.is_dir():
        raise ValueError("Host path is not a directory.")
    rows: list[dict[str, Any]] = []
    try:
        children = list(path.iterdir())
    except OSError as exc:
        raise ValueError(str(exc)) from exc
    children.sort(key=lambda item: (not item.is_dir(), item.name.lower()))
    for child in children[:limit]:
        rows.append(host_file_record(child))
    return rows


def preview_host_file(path: Path, max_bytes: int = MAX_HOST_PREVIEW_BYTES) -> dict[str, Any]:
    if not path.exists():
        raise FileNotFoundError("Host file was not found.")
    if not path.is_file():
        raise ValueError("Host path is not a readable file.")
    max_bytes = max(1, min(int(max_bytes or MAX_HOST_PREVIEW_BYTES), MAX_HOST_PREVIEW_BYTES))
    data = path.read_bytes()[:max_bytes]
    stat_size = path.stat().st_size
    text = data.decode("utf-8", errors="replace")
    has_binary = b"\x00" in data
    return {
        "encoding": "utf-8-replace",
        "text": text,
        "base64": base64.b64encode(data).decode("ascii"),
        "bytes_read": len(data),
        "size_bytes": stat_size,
        "truncated": stat_size > len(data),
        "binary_hint": has_binary,
    }


def host_filesystem_payload(path: Path, preview: bool = False) -> dict[str, Any]:
    record = host_file_record(path)
    payload: dict[str, Any] = {
        "ok": True,
        "cwd": codex_cwd(),
        "root": "/",
        "target": record,
    }
    if path.exists() and path.is_dir():
        payload["children"] = list_host_files(path)
        payload["child_count"] = len(payload["children"])
    elif path.exists() and path.is_file() and preview:
        payload["preview"] = preview_host_file(path)
    return payload


def host_write_bytes(body: dict[str, Any]) -> bytes:
    encoding = str(body.get("encoding") or "utf-8").strip().lower()
    if encoding in {"base64", "b64"}:
        raw = str(body.get("content") or "")
        try:
            data = base64.b64decode(raw, validate=True)
        except (ValueError, binascii.Error) as exc:
            raise ValueError("Base64 host file content is invalid.") from exc
    else:
        data = str(body.get("content") or "").encode("utf-8")
    if len(data) > MAX_HOST_WRITE_BYTES:
        raise ValueError(f"Host file write is capped at {human_size(MAX_HOST_WRITE_BYTES)} per request.")
    return data


def remove_host_path(path: Path, recursive: bool = False) -> None:
    if is_filesystem_root(path):
        raise ValueError("Deleting the filesystem root is not allowed.")
    if not path.exists() and not path.is_symlink():
        raise FileNotFoundError("Host path was not found.")
    if path.is_dir() and not path.is_symlink():
        if not recursive:
            raise ValueError("Directory delete requires recursive=true.")
        shutil.rmtree(path)
    else:
        path.unlink()


def copy_host_path(source: Path, target: Path, overwrite: bool = False) -> None:
    if not source.exists() and not source.is_symlink():
        raise FileNotFoundError("Host source path was not found.")
    if target.exists() or target.is_symlink():
        if not overwrite:
            raise ValueError("Target already exists. Set overwrite=true to replace it.")
        remove_host_path(target, recursive=True)
    target.parent.mkdir(parents=True, exist_ok=True)
    if source.is_dir() and not source.is_symlink():
        shutil.copytree(source, target, symlinks=True)
    else:
        shutil.copy2(source, target, follow_symlinks=False)


def truncated_text(value: str, max_chars: int = MAX_HOST_SHELL_OUTPUT_CHARS) -> tuple[str, bool]:
    if len(value) <= max_chars:
        return value, False
    keep = max(0, max_chars - 80)
    return f"{value[:keep]}\n...[truncated {len(value) - keep} chars]", True


def host_shell_timeout(value: Any) -> int:
    try:
        timeout = int(value)
    except (TypeError, ValueError):
        timeout = COMMAND_TIMEOUT_SECONDS
    return max(1, min(timeout, MAX_HOST_SHELL_TIMEOUT_SECONDS))


def host_shell_environment(value: Any) -> dict[str, str]:
    env = dict(os.environ)
    if isinstance(value, dict):
        for key, raw_value in value.items():
            name = str(key or "").strip()
            if not name or "=" in name or "\x00" in name:
                continue
            env[name] = str(raw_value)
    return env


def run_host_shell_command(body: dict[str, Any]) -> dict[str, Any]:
    command = str(body.get("command") or body.get("cmd") or "").strip()
    if not command:
        raise ValueError("Host shell command is required.")
    if len(command) > MAX_HOST_SHELL_COMMAND_CHARS:
        raise ValueError(f"Host shell command is capped at {MAX_HOST_SHELL_COMMAND_CHARS} characters.")

    cwd = resolve_host_filesystem_path(str(body.get("cwd") or ""), default=codex_cwd())
    if not cwd.exists() or not cwd.is_dir():
        raise ValueError("Host shell cwd must be an existing directory.")

    shell = str(body.get("shell") or os.environ.get("SHELL") or "/bin/zsh").strip() or "/bin/zsh"
    timeout = host_shell_timeout(body.get("timeout_seconds") or body.get("timeout"))
    env = host_shell_environment(body.get("env"))
    started = time.monotonic()

    def decode_output(value: bytes | str | None) -> str:
        if value is None:
            return ""
        if isinstance(value, str):
            return value
        return value.decode("utf-8", errors="replace")

    try:
        completed = subprocess.run(
            [shell, "-lc", command],
            cwd=str(cwd),
            env=env,
            capture_output=True,
            timeout=timeout,
            check=False,
        )
        exit_code = completed.returncode
        stdout = decode_output(completed.stdout)
        stderr = decode_output(completed.stderr)
        timed_out = False
    except subprocess.TimeoutExpired as exc:
        exit_code = 124
        stdout = decode_output(exc.stdout)
        stderr = decode_output(exc.stderr) or f"Timed out after {timeout} seconds."
        timed_out = True

    stdout_text, stdout_truncated = truncated_text(stdout)
    stderr_text, stderr_truncated = truncated_text(stderr)
    return {
        "ok": exit_code == 0 and not timed_out,
        "command": command,
        "shell": shell,
        "cwd": str(cwd),
        "exit_code": exit_code,
        "stdout": stdout_text,
        "stderr": stderr_text,
        "stdout_truncated": stdout_truncated,
        "stderr_truncated": stderr_truncated,
        "timed_out": timed_out,
        "timeout_seconds": timeout,
        "duration_ms": int((time.monotonic() - started) * 1000),
    }


def safe_upload_relative_path(value: str, fallback: str) -> Path:
    raw = (value or "").replace("\\", "/").strip().strip("/")
    if not raw:
        raw = fallback
    parts: list[str] = []
    for part in raw.split("/"):
        if not part or part in {".", ".."}:
            continue
        safe = secure_filename(part)
        if safe:
            parts.append(safe)
    if not parts:
        parts.append(secure_filename(fallback) or "iphone-file")
    return Path(*parts)


def unique_upload_destination(batch_dir: Path, relative_path: Path) -> Path:
    destination = batch_dir / relative_path
    destination.parent.mkdir(parents=True, exist_ok=True)
    suffix = destination.suffix
    stem = destination.stem or "iphone-file"
    counter = 2
    while destination.exists():
        destination = destination.parent / f"{stem}-{counter}{suffix}"
        counter += 1
    return destination


def is_iphone_upload_manifest(path: Path) -> bool:
    return path.name == IPHONE_UPLOAD_MANIFEST_NAME


def load_iphone_upload_metadata(upload_root: Path) -> dict[str, dict[str, Any]]:
    if not upload_root.exists():
        return {}
    rows: dict[str, dict[str, Any]] = {}
    for manifest_path in upload_root.rglob(IPHONE_UPLOAD_MANIFEST_NAME):
        if not manifest_path.is_file():
            continue
        try:
            payload = json.loads(manifest_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            continue
        files = payload.get("files")
        if not isinstance(files, list):
            continue
        for file_payload in files:
            if not isinstance(file_payload, dict):
                continue
            relative_path = str(file_payload.get("relative_path") or "").strip()
            if relative_path:
                rows[relative_path] = file_payload
    return rows


def iphone_upload_metadata_for(path: Path, upload_root: Path) -> dict[str, Any] | None:
    try:
        relative_path = str(path.relative_to(upload_root))
    except ValueError:
        return None
    return load_iphone_upload_metadata(upload_root).get(relative_path)


def write_iphone_upload_manifest(batch_dir: Path, files: list[dict[str, Any]], source: str) -> None:
    payload = {
        "schema": 1,
        "source": source,
        "received_at": datetime.now().isoformat(timespec="seconds"),
        "files": files,
    }
    manifest_path = batch_dir / IPHONE_UPLOAD_MANIFEST_NAME
    manifest_path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def iphone_file_record(path: Path, upload_root: Path, metadata: dict[str, Any] | None = None) -> dict[str, Any]:
    stat = path.stat()
    relative_path = path.relative_to(upload_root)
    parts = relative_path.parts
    batch_id = "/".join(parts[:2]) if len(parts) >= 3 else (parts[0] if parts else "")
    mime_type, _encoding = mimetypes.guess_type(path.name)
    record = {
        "name": path.name,
        "path": str(path),
        "relative_path": str(relative_path),
        "directory": str(relative_path.parent) if str(relative_path.parent) != "." else "",
        "batch_id": batch_id,
        "mime_type": mime_type or "application/octet-stream",
        "size": human_size(stat.st_size),
        "size_bytes": stat.st_size,
        "modified": iso_from_timestamp(stat.st_mtime),
    }
    if metadata:
        for key in ("original_name", "client_relative_path", "client_modified", "source", "received_at"):
            value = metadata.get(key)
            if value:
                record[key] = value
    return record


def list_iphone_files(root: Path | None = None, limit: int = MAX_IPHONE_FILE_ROWS) -> list[dict[str, Any]]:
    upload_root = root or iphone_upload_dir()
    if not upload_root.exists():
        return []
    metadata = load_iphone_upload_metadata(upload_root)
    entries: list[dict[str, Any]] = []
    for path in upload_root.rglob("*"):
        if not path.is_file() or is_iphone_upload_manifest(path):
            continue
        try:
            relative_path = str(path.relative_to(upload_root))
            record = iphone_file_record(path, upload_root, metadata.get(relative_path))
        except OSError:
            continue
        entries.append(record)
    entries.sort(key=lambda item: item.get("modified") or "", reverse=True)
    return entries[:limit]


def list_iphone_batches(root: Path | None = None, limit: int = MAX_IPHONE_BATCH_ROWS) -> list[dict[str, Any]]:
    upload_root = root or iphone_upload_dir()
    if not upload_root.exists():
        return []
    batches: dict[str, dict[str, Any]] = {}
    for path in upload_root.rglob("*"):
        if not path.is_file() or is_iphone_upload_manifest(path):
            continue
        try:
            record = iphone_file_record(path, upload_root)
        except OSError:
            continue
        batch_id = record["batch_id"] or "root"
        batch = batches.setdefault(
            batch_id,
            {
                "batch_id": batch_id,
                "path": str(upload_root / batch_id) if batch_id != "root" else str(upload_root),
                "files": 0,
                "size_bytes": 0,
                "size": "0 B",
                "modified": record.get("modified"),
                "sample": [],
            },
        )
        batch["files"] += 1
        batch["size_bytes"] += int(record.get("size_bytes") or 0)
        batch["size"] = human_size(batch["size_bytes"])
        if (record.get("modified") or "") > (batch.get("modified") or ""):
            batch["modified"] = record.get("modified")
        if len(batch["sample"]) < 5:
            batch["sample"].append(
                {
                    "name": record["name"],
                    "relative_path": record["relative_path"],
                    "size": record["size"],
                }
            )
    rows = list(batches.values())
    rows.sort(key=lambda item: item.get("modified") or "", reverse=True)
    return rows[:limit]


def iphone_files_payload() -> dict[str, Any]:
    upload_root = iphone_upload_dir()
    return {
        "upload_dir": str(upload_root),
        "files": list_iphone_files(upload_root),
        "batches": list_iphone_batches(upload_root),
        "limits": {
            "files": MAX_IPHONE_FILE_ROWS,
            "batches": MAX_IPHONE_BATCH_ROWS,
            "preview_bytes": MAX_IPHONE_PREVIEW_BYTES,
        },
    }


def share_target_context_upload() -> FileStorage | None:
    fields = {
        "title": request.form.get("title", "").strip(),
        "text": request.form.get("text", "").strip(),
        "url": request.form.get("url", "").strip(),
    }
    if not any(fields.values()):
        return None
    content_lines = ["Codex iPhone Share Target", ""]
    for name, value in fields.items():
        if value:
            content_lines.extend([f"{name.title()}:", value, ""])
    payload = "\n".join(content_lines).strip() + "\n"
    stream = io.BytesIO(payload.encode("utf-8"))
    return FileStorage(
        stream=stream,
        filename="codex-share-context.txt",
        content_type="text/plain; charset=utf-8",
    )


def wants_json_response() -> bool:
    if request.args.get("format") == "json":
        return True
    best = request.accept_mimetypes.best_match(["application/json", "text/html"])
    return bool(best == "application/json" and request.accept_mimetypes[best] > request.accept_mimetypes["text/html"])


def save_iphone_uploads(
    files: list[Any],
    relative_paths: list[str] | None = None,
    client_modified: list[str] | None = None,
    source: str = "web-picker",
) -> list[dict[str, Any]]:
    if not files:
        return []
    upload_root = iphone_upload_dir()
    batch_dir = upload_root / datetime.now().strftime("%Y%m%d-%H%M%S") / secrets.token_hex(4)
    batch_dir.mkdir(parents=True, exist_ok=True)
    saved: list[dict[str, Any]] = []
    manifest_files: list[dict[str, Any]] = []
    relative_paths = relative_paths or []
    client_modified = client_modified or []
    for index, storage in enumerate(files, start=1):
        original_name = storage.filename or f"iphone-file-{index}"
        relative_hint = relative_paths[index - 1] if index - 1 < len(relative_paths) else original_name
        safe_relative = safe_upload_relative_path(relative_hint, original_name)
        destination = unique_upload_destination(batch_dir, safe_relative)
        storage.save(destination)
        record = iphone_file_record(destination, upload_root)
        record.update(
            {
                "original_name": original_name,
                "client_relative_path": relative_hint,
                "client_modified": client_modified[index - 1] if index - 1 < len(client_modified) else "",
                "source": source,
                "received_at": datetime.now().isoformat(timespec="seconds"),
            }
        )
        saved.append(record)
        manifest_files.append(
            {
                "relative_path": record["relative_path"],
                "path": record["path"],
                "original_name": record["original_name"],
                "client_relative_path": record["client_relative_path"],
                "client_modified": record["client_modified"],
                "source": record["source"],
                "received_at": record["received_at"],
                "size_bytes": record["size_bytes"],
                "mime_type": record["mime_type"],
            }
        )
    write_iphone_upload_manifest(batch_dir, manifest_files, source)
    return saved


def safe_export_filename(value: str, fallback: str) -> str:
    name = secure_filename((value or "").strip()) or secure_filename(fallback) or "codex-export"
    if name in {".", ".."}:
        return "codex-export"
    return name


def resolve_host_export_source(value: str) -> Path:
    raw = str(value or "").strip()[:MAX_IPHONE_COMMAND_PATH_CHARS]
    if not raw:
        raise ValueError("export-file requires a host file or folder path.")
    candidate = Path(raw).expanduser()
    if not candidate.is_absolute():
        candidate = Path(codex_cwd()) / candidate
    resolved = candidate.resolve()
    if not resolved.exists():
        raise FileNotFoundError("Host export source was not found.")
    if not resolved.is_file() and not resolved.is_dir():
        raise ValueError("Host export source must be a file or folder.")
    return resolved


def iphone_export_record(export_id: str, file_path: Path, source_path: str = "", archived: bool = False) -> dict[str, Any]:
    stat = file_path.stat()
    mime_type, _encoding = mimetypes.guess_type(file_path.name)
    download_path = f"/api/iphone/exports/{urllib.parse.quote(export_id)}/{urllib.parse.quote(file_path.name)}"
    host_url = request.host_url.rstrip("/") if has_request_context() else ""
    return {
        "id": export_id,
        "name": file_path.name,
        "path": str(file_path),
        "source_path": source_path,
        "archived": archived,
        "download_path": download_path,
        "download_url": f"{host_url}{download_path}" if host_url else download_path,
        "mime_type": mime_type or "application/octet-stream",
        "size": human_size(stat.st_size),
        "size_bytes": stat.st_size,
        "created_at": iso_from_timestamp(stat.st_mtime),
    }


def write_iphone_export_manifest(export_dir: Path, record: dict[str, Any]) -> None:
    payload = {
        "schema": 1,
        "created_at": datetime.now().isoformat(timespec="seconds"),
        "export": record,
    }
    manifest_path = export_dir / IPHONE_EXPORT_MANIFEST_NAME
    manifest_path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def stage_iphone_export_from_path(path_text: str, name_text: str = "", allow_directory: bool = True) -> dict[str, Any]:
    source = resolve_host_export_source(path_text)
    if source.is_dir() and not allow_directory:
        raise ValueError("This iPhone command requires a file, not a folder.")
    export_id = f"{datetime.now().strftime('%Y%m%d-%H%M%S')}-{secrets.token_hex(4)}"
    export_dir = iphone_export_dir() / export_id
    export_dir.mkdir(parents=True, exist_ok=True)
    archived = source.is_dir()

    if archived:
        fallback_name = f"{source.name or 'host-folder'}.zip"
        filename = safe_export_filename(name_text, fallback_name)
        if not filename.lower().endswith(".zip"):
            filename = f"{filename}.zip"
        archive_base = export_dir / Path(filename).stem
        archive_path = shutil.make_archive(str(archive_base), "zip", root_dir=source.parent, base_dir=source.name)
        staged_path = Path(archive_path)
        if staged_path.name != filename:
            destination = export_dir / filename
            staged_path.replace(destination)
            staged_path = destination
    else:
        filename = safe_export_filename(name_text, source.name or "host-file")
        staged_path = export_dir / filename
        shutil.copy2(source, staged_path)

    record = iphone_export_record(export_id, staged_path, source_path=str(source), archived=archived)
    write_iphone_export_manifest(export_dir, record)
    return record


def list_iphone_exports(limit: int = MAX_IPHONE_FILE_ROWS) -> list[dict[str, Any]]:
    export_root = iphone_export_dir()
    if not export_root.exists():
        return []
    rows: list[dict[str, Any]] = []
    for manifest_path in export_root.rglob(IPHONE_EXPORT_MANIFEST_NAME):
        try:
            payload = json.loads(manifest_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            continue
        record = payload.get("export")
        if isinstance(record, dict):
            rows.append(record)
    rows.sort(key=lambda item: item.get("created_at") or "", reverse=True)
    return rows[:limit]


def resolve_iphone_export_path(export_id: str, filename: str) -> Path:
    if not re.fullmatch(r"[A-Za-z0-9_-]+", export_id or ""):
        raise ValueError("Export id is invalid.")
    export_root = iphone_export_dir().resolve()
    export_dir = (export_root / export_id).resolve()
    if export_dir != export_root and export_root not in export_dir.parents:
        raise ValueError("Export path is outside the export directory.")
    target = (export_dir / secure_filename(filename)).resolve()
    if target.name == IPHONE_EXPORT_MANIFEST_NAME:
        raise ValueError("Export manifest cannot be downloaded.")
    if target != export_dir and export_dir not in target.parents:
        raise ValueError("Export file path is invalid.")
    if not target.exists() or not target.is_file():
        raise FileNotFoundError("Export file was not found.")
    return target


def resolve_iphone_upload_path(value: str) -> Path:
    upload_root = iphone_upload_dir().resolve()
    raw = str(value or "").strip()
    if not raw:
        raise ValueError("File path is required.")
    candidate = Path(raw).expanduser()
    if not candidate.is_absolute():
        candidate = upload_root / raw
    resolved = candidate.resolve()
    if resolved != upload_root and upload_root not in resolved.parents:
        raise ValueError("Path is outside the iPhone upload directory.")
    if not resolved.exists():
        raise FileNotFoundError("Uploaded file was not found.")
    return resolved


def preview_iphone_file(path: Path) -> dict[str, Any]:
    if not path.is_file():
        return {"available": False, "reason": "not a file"}
    stat = path.stat()
    with path.open("rb") as handle:
        data = handle.read(MAX_IPHONE_PREVIEW_BYTES + 1)
    truncated = len(data) > MAX_IPHONE_PREVIEW_BYTES or stat.st_size > MAX_IPHONE_PREVIEW_BYTES
    sample = data[:MAX_IPHONE_PREVIEW_BYTES]
    try:
        text = sample.decode("utf-8")
        return {
            "available": True,
            "encoding": "utf-8",
            "text": text,
            "truncated": truncated,
            "bytes_read": len(sample),
        }
    except UnicodeDecodeError:
        return {
            "available": False,
            "reason": "binary",
            "truncated": truncated,
            "bytes_read": len(sample),
        }


def public_pairing_hint() -> dict[str, Any]:
    target = iphone_target()
    required = codex_auth_required()
    token_file = str(codex_token_path()) if required else None
    token_exists = bool(load_or_create_codex_token()) if required else False
    return {
        "required": required,
        "mode": codex_auth_mode(),
        "token_file": token_file,
        "token_exists": token_exists,
        "pair_url": target["primary_url"] + "?token=YOUR_TOKEN" if required else target["primary_url"],
        "cookie_name": TOKEN_COOKIE_NAME,
    }


def codex_auth_mode() -> str:
    if os.environ.get("CODEX_IPHONE_REQUIRE_TOKEN", "").strip() in {"1", "true", "yes", "on"}:
        return "token"
    mode = os.environ.get("CODEX_IPHONE_AUTH_MODE", "none").strip().lower()
    if mode in {"token", "pairing", "required"}:
        return "token"
    return "none"


def codex_auth_required() -> bool:
    return codex_auth_mode() == "token"


def request_token() -> str:
    auth_header = request.headers.get("Authorization", "")
    if auth_header.lower().startswith("bearer "):
        return auth_header.split(" ", 1)[1].strip()
    header_token = request.headers.get("X-Codex-IPhone-Token", "").strip()
    if header_token:
        return header_token
    cookie_token = request.cookies.get(TOKEN_COOKIE_NAME, "").strip()
    if cookie_token:
        return cookie_token
    return request.args.get("token", "").strip()


def is_codex_authorized() -> bool:
    if not codex_auth_required():
        return True
    expected = load_or_create_codex_token()
    supplied = request_token()
    return bool(expected and supplied and secrets.compare_digest(expected, supplied))


def require_codex_auth() -> Response | None:
    if is_codex_authorized():
        return None
    return jsonify({"error": "unauthorized", "pairing": public_pairing_hint()}), 401


def json_error(message: str, status_code: int = 500, details: Any | None = None):
    payload: dict[str, Any] = {"error": message}
    if details is not None:
        payload["details"] = details
    return jsonify(payload), status_code


def full_access_thread_params(cwd: str) -> dict[str, Any]:
    return {
        "cwd": cwd,
        "approvalPolicy": "never",
        "approvalsReviewer": "user",
        "sandbox": "danger-full-access",
        "runtimeWorkspaceRoots": [cwd],
    }


def full_access_turn_params(thread_id: str, text: str, cwd: str | None = None) -> dict[str, Any]:
    params: dict[str, Any] = {
        "threadId": thread_id,
        "input": [{"type": "text", "text": text}],
        "approvalPolicy": "never",
        "approvalsReviewer": "user",
        "sandboxPolicy": {"type": "dangerFullAccess"},
        "clientUserMessageId": f"iphone-{secrets.token_hex(8)}",
    }
    if cwd:
        params["cwd"] = cwd
        params["runtimeWorkspaceRoots"] = [cwd]
    return params


def sse_encode(event: dict[str, Any]) -> str:
    event_id = str(event.get("sequence") or int(time.time()))
    payload = json.dumps(event, separators=(",", ":"), default=str)
    return f"id: {event_id}\nevent: codex\ndata: {payload}\n\n"


def event_thread_ids(event: dict[str, Any]) -> set[str]:
    params = event.get("params") if isinstance(event.get("params"), dict) else {}
    thread_ids: set[str] = set()
    for key in ("threadId", "thread_id"):
        value = params.get(key)
        if value:
            thread_ids.add(str(value))

    for nested_key in ("thread", "turn", "item"):
        nested = params.get(nested_key)
        if isinstance(nested, dict):
            for key in ("threadId", "thread_id"):
                value = nested.get(key)
                if value:
                    thread_ids.add(str(value))
    return thread_ids


def should_stream_event(event: dict[str, Any], thread_id: str) -> bool:
    if not thread_id:
        return True
    return thread_id in event_thread_ids(event)


def iso_from_timestamp(timestamp: float | None) -> str | None:
    if timestamp is None:
        return None
    return datetime.fromtimestamp(timestamp).isoformat(timespec="seconds")


def parse_key_values(text: str) -> dict[str, Any]:
    parsed: dict[str, Any] = {}
    authorities: list[str] = []
    for line in text.splitlines():
        stripped = line.strip()
        if not stripped or "=" not in stripped:
            continue
        key, value = stripped.split("=", 1)
        if key == "Authority":
            authorities.append(value)
        else:
            parsed[key] = value
    if authorities:
        parsed["Authority"] = authorities
    return parsed


def parse_colon_fields(text: str, wanted: set[str]) -> dict[str, str]:
    parsed: dict[str, str] = {}
    for line in text.splitlines():
        if ":" not in line:
            continue
        key, value = line.split(":", 1)
        key = key.strip()
        if key in wanted:
            parsed[key] = value.strip()
    return parsed


def parse_spctl(text: str) -> dict[str, str | bool]:
    return {
        "accepted": ": accepted" in text or text.strip().endswith("accepted"),
        "source": next(
            (line.split("=", 1)[1].strip() for line in text.splitlines() if line.startswith("source=")),
            "",
        ),
        "raw": text.strip(),
    }


def load_plist(path: Path) -> dict[str, Any]:
    with path.open("rb") as handle:
        return plistlib.load(handle)


def parse_plist_xml(xml_text: str) -> dict[str, Any] | list[Any] | None:
    data = xml_text.strip().encode()
    if not data:
        return None
    try:
        return plistlib.loads(data)
    except Exception:
        return None


def plist_safe(value: Any) -> Any:
    if isinstance(value, dict):
        return {str(key): plist_safe(val) for key, val in value.items()}
    if isinstance(value, list):
        return [plist_safe(item) for item in value]
    if isinstance(value, tuple):
        return [plist_safe(item) for item in value]
    if isinstance(value, datetime):
        return value.isoformat(timespec="seconds")
    if isinstance(value, bytes):
        return f"<{len(value)} bytes>"
    return value


def du_kb(path: Path) -> int | None:
    if not path.exists():
        return None
    result = run_command(["du", "-sk", str(path)], timeout=20)
    if result.exit_code != 0:
        return None
    first = result.stdout.strip().split(maxsplit=1)[0]
    try:
        return int(first)
    except ValueError:
        return None


def list_tree(path: Path, max_depth: int, limit: int = 250) -> list[str]:
    rows: list[str] = []
    base_depth = len(path.parts)
    for root, dirs, files in os.walk(path):
        current = Path(root)
        depth = len(current.parts) - base_depth
        if depth >= max_depth:
            dirs[:] = []
        dirs.sort()
        files.sort()
        for name in dirs:
            rows.append(str((current / name).relative_to(path)) + "/")
            if len(rows) >= limit:
                return rows
        for name in files:
            rows.append(str((current / name).relative_to(path)))
            if len(rows) >= limit:
                return rows
    return rows


def find_bundles(path: Path, suffix: str, max_depth: int = 4, limit: int = 40) -> list[Path]:
    found: list[Path] = []
    base_depth = len(path.parts)
    for root, dirs, _files in os.walk(path):
        current = Path(root)
        depth = len(current.parts) - base_depth
        if depth >= max_depth:
            dirs[:] = []
        dirs.sort()
        for dirname in list(dirs):
            bundle = current / dirname
            if dirname.endswith(suffix):
                found.append(bundle)
                dirs.remove(dirname)
                if len(found) >= limit:
                    return found
    return found


def read_asar_header(path: Path) -> dict[str, Any]:
    with path.open("rb") as handle:
        prefix = handle.read(16)
        if len(prefix) != 16:
            raise ValueError("ASAR file is too short")
        json_length = int.from_bytes(prefix[12:16], "little")
        header = json.loads(handle.read(json_length).decode("utf-8"))
    files = header.get("files", {})
    stats = {"files": 0, "directories": 0, "unpacked": 0, "max_depth": 0}

    def walk(node: dict[str, Any], depth: int) -> None:
        stats["max_depth"] = max(stats["max_depth"], depth)
        children = node.get("files")
        if not isinstance(children, dict):
            return
        stats["directories"] += 1
        for child in children.values():
            if "files" in child:
                walk(child, depth + 1)
            else:
                stats["files"] += 1
                if child.get("unpacked"):
                    stats["unpacked"] += 1

    walk({"files": files}, 0)
    return {
        "json_length": json_length,
        "top_level": sorted(files.keys()),
        "stats": stats,
        "header": header,
    }


def read_asar_file(asar_path: Path, header: dict[str, Any], relative_path: str) -> str | None:
    node: dict[str, Any] = {"files": header.get("files", {})}
    for part in relative_path.split("/"):
        children = node.get("files")
        if not isinstance(children, dict) or part not in children:
            return None
        node = children[part]
    if "files" in node:
        return None
    size = int(node.get("size", 0))
    offset = int(node.get("offset", 0))
    json_length = int.from_bytes(asar_path.read_bytes()[12:16], "little")
    data_offset = 16 + json_length + offset
    with asar_path.open("rb") as handle:
        handle.seek(data_offset)
        return handle.read(size).decode("utf-8", errors="replace")


def extract_high_signal_urls(path: Path, limit: int = 80) -> list[str]:
    if not path.exists():
        return []
    pattern = re.compile(rb"https?://[A-Za-z0-9./?=_:%#&+~,@-]+")
    wanted = ("openai", "oaistatic", "chatgpt", "sentry", "github", "statsig")
    urls: set[str] = set()
    with path.open("rb") as handle:
        tail = b""
        while True:
            chunk = handle.read(1024 * 1024)
            if not chunk:
                break
            data = tail + chunk
            for match in pattern.finditer(data):
                url = match.group(0).decode("utf-8", errors="ignore").rstrip(".,);'\"")
                if any(token in url.lower() for token in wanted):
                    urls.add(url)
                    if len(urls) >= limit:
                        return sorted(urls)
            tail = data[-256:]
    return sorted(urls)


def inspect_code_artifact(path: Path) -> dict[str, Any]:
    file_result = run_command(["file", str(path)], timeout=20)
    detail_result = run_command(["codesign", "-dv", "--verbose=2", str(path)], timeout=30)
    verify_result = run_command(["codesign", "--verify", "--strict", "--verbose=2", str(path)], timeout=30)
    detail_text = detail_result.stdout + detail_result.stderr
    return {
        "path": str(path),
        "name": path.name,
        "file": file_result.stdout.strip(),
        "codesign": parse_key_values(detail_text),
        "codesign_exit_code": detail_result.exit_code,
        "verify_ok": verify_result.exit_code == 0,
        "verify_output": (verify_result.stdout + verify_result.stderr).strip(),
    }


def notable_artifact_paths(app_path: Path) -> list[Path]:
    resources = app_path / "Contents" / "Resources"
    candidates = [
        resources / "codex",
        resources / "codex_chronicle",
        resources / "rg",
        resources / "cua_node" / "bin" / "node",
        resources / "cua_node" / "bin" / "node_repl",
    ]
    native = resources / "native"
    if native.exists():
        for child in sorted(native.iterdir()):
            if child.is_file() and os.access(child, os.X_OK):
                candidates.append(child)
    seen: set[str] = set()
    unique: list[Path] = []
    for candidate in candidates:
        if candidate.exists() and str(candidate) not in seen:
            unique.append(candidate)
            seen.add(str(candidate))
    return unique


def inspect_app_bundle(app_path: Path) -> dict[str, Any]:
    info_path = app_path / "Contents" / "Info.plist"
    info = load_plist(info_path)
    executable = info.get("CFBundleExecutable")
    executable_path = app_path / "Contents" / "MacOS" / str(executable)
    resources_path = app_path / "Contents" / "Resources"
    frameworks_path = app_path / "Contents" / "Frameworks"
    asar_path = resources_path / "app.asar"

    file_result = run_command(["file", str(executable_path)], timeout=20)
    codesign_detail = run_command(["codesign", "-dv", "--verbose=4", str(app_path)], timeout=30)
    codesign_verify = run_command(
        ["codesign", "--verify", "--deep", "--strict", "--verbose=4", str(app_path)],
        timeout=60,
    )
    spctl_result = run_command(
        ["spctl", "--assess", "--type", "execute", "--verbose=4", str(app_path)],
        timeout=60,
    )
    entitlements_result = run_command(["codesign", "-d", "--entitlements", ":-", str(app_path)], timeout=30)
    provisioning_result = run_command(
        ["security", "cms", "-D", "-i", str(app_path / "Contents" / "embedded.provisionprofile")],
        timeout=30,
    )

    asar_summary: dict[str, Any] | None = None
    package_json: dict[str, Any] | None = None
    notable_urls: list[str] = []
    if asar_path.exists():
        try:
            asar_data = read_asar_header(asar_path)
            asar_summary = {
                "json_length": asar_data["json_length"],
                "top_level": asar_data["top_level"],
                "stats": asar_data["stats"],
            }
            package_text = read_asar_file(asar_path, asar_data["header"], "package.json")
            if package_text:
                package_json = json.loads(package_text)
            notable_urls = extract_high_signal_urls(asar_path)
        except Exception as exc:
            asar_summary = {"error": str(exc)}

    artifact_reports = [inspect_code_artifact(path) for path in notable_artifact_paths(app_path)]

    profile = parse_plist_xml(provisioning_result.stdout)
    if isinstance(profile, dict):
        profile = {
            "AppIDName": profile.get("AppIDName"),
            "Name": profile.get("Name"),
            "TeamName": profile.get("TeamName"),
            "TeamIdentifier": profile.get("TeamIdentifier"),
            "UUID": profile.get("UUID"),
            "CreationDate": profile.get("CreationDate"),
            "ExpirationDate": profile.get("ExpirationDate"),
            "ProvisionsAllDevices": profile.get("ProvisionsAllDevices"),
            "Entitlements": profile.get("Entitlements"),
        }

    framework_bundles = [
        str(path.relative_to(app_path))
        for path in find_bundles(frameworks_path, ".framework", max_depth=4)
    ]
    framework_bundles.extend(
        str(path.relative_to(app_path))
        for path in find_bundles(frameworks_path, ".app", max_depth=8)
    )
    framework_bundles.extend(
        str(path.relative_to(app_path))
        for path in find_bundles(frameworks_path, ".xpc", max_depth=8)
    )

    return {
        "path": str(app_path),
        "name": app_path.name,
        "summary": {
            "display_name": info.get("CFBundleDisplayName") or info.get("CFBundleName"),
            "bundle_id": info.get("CFBundleIdentifier"),
            "version": info.get("CFBundleShortVersionString"),
            "build": info.get("CFBundleVersion"),
            "minimum_system": info.get("LSMinimumSystemVersion"),
            "category": info.get("LSApplicationCategoryType"),
            "main_executable": executable,
            "chromium_version": info.get("ChromiumBaseVersion"),
            "asar_integrity": info.get("ElectronAsarIntegrity"),
            "sparkle_public_key": info.get("SUPublicEDKey"),
            "url_schemes": [
                scheme
                for item in info.get("CFBundleURLTypes", [])
                for scheme in item.get("CFBundleURLSchemes", [])
            ],
            "document_types": [
                item.get("CFBundleTypeName")
                for item in info.get("CFBundleDocumentTypes", [])
                if item.get("CFBundleTypeName")
            ],
            "privacy_prompts": {
                key: info.get(key)
                for key in (
                    "NSAppleEventsUsageDescription",
                    "NSCameraUsageDescription",
                    "NSMicrophoneUsageDescription",
                    "NSAudioCaptureUsageDescription",
                    "NSDesktopFolderUsageDescription",
                )
                if key in info
            },
            "arbitrary_network_loads": bool(
                info.get("NSAppTransportSecurity", {}).get("NSAllowsArbitraryLoads")
            ),
        },
        "sizes": {
            "app": human_size((du_kb(app_path) or 0) * 1024),
            "resources": human_size((du_kb(resources_path) or 0) * 1024),
            "frameworks": human_size((du_kb(frameworks_path) or 0) * 1024),
            "app_asar": human_size(asar_path.stat().st_size if asar_path.exists() else None),
        },
        "executable_file": file_result.stdout.strip(),
        "codesign": parse_key_values(codesign_detail.stdout + codesign_detail.stderr),
        "codesign_verify_ok": codesign_verify.exit_code == 0,
        "codesign_verify_output": (codesign_verify.stdout + codesign_verify.stderr).strip(),
        "spctl": parse_spctl(spctl_result.stdout + spctl_result.stderr),
        "entitlements": plist_safe(parse_plist_xml(entitlements_result.stdout) or {}),
        "provisioning_profile": plist_safe(profile or {}),
        "framework_bundles": sorted(framework_bundles),
        "asar": asar_summary,
        "package": {
            "name": package_json.get("name") if package_json else None,
            "productName": package_json.get("productName") if package_json else None,
            "version": package_json.get("version") if package_json else None,
            "codexBuildFlavor": package_json.get("codexBuildFlavor") if package_json else None,
            "codexBuildNumber": package_json.get("codexBuildNumber") if package_json else None,
            "codexSparkleFeedUrl": package_json.get("codexSparkleFeedUrl") if package_json else None,
            "codexSparklePublicKey": package_json.get("codexSparklePublicKey") if package_json else None,
            "main": package_json.get("main") if package_json else None,
            "dependencies": sorted((package_json.get("dependencies") or {}).keys()) if package_json else [],
        },
        "notable_urls": notable_urls,
        "artifacts": artifact_reports,
    }


def analyze_dmg(path_text: str) -> dict[str, Any]:
    dmg_path = Path(path_text).expanduser()
    report: dict[str, Any] = {
        "generated_at": datetime.now().isoformat(timespec="seconds"),
        "path": str(dmg_path),
        "exists": dmg_path.exists(),
        "errors": [],
        "commands": {},
        "file": None,
        "image": {},
        "dmg_codesign": {},
        "dmg_spctl": {},
        "dmg_verify_ok": False,
        "mount": None,
        "app": None,
    }

    if not dmg_path.exists():
        report["errors"].append("DMG path does not exist.")
        return report
    if not dmg_path.is_file():
        report["errors"].append("DMG path is not a regular file.")
        return report

    stat_result = dmg_path.stat()
    report["file"] = {
        "name": dmg_path.name,
        "size_bytes": stat_result.st_size,
        "size": human_size(stat_result.st_size),
        "created": iso_from_timestamp(getattr(stat_result, "st_birthtime", None)),
        "modified": iso_from_timestamp(stat_result.st_mtime),
        "changed": iso_from_timestamp(stat_result.st_ctime),
        "sha256": sha256_file(dmg_path),
    }

    command_specs = {
        "file_type": ["file", str(dmg_path)],
        "xattrs": ["xattr", "-l", str(dmg_path)],
        "imageinfo": ["hdiutil", "imageinfo", str(dmg_path)],
        "verify": ["hdiutil", "verify", str(dmg_path)],
        "spctl": ["spctl", "--assess", "--type", "open", "--context", "context:primary-signature", "--verbose=4", str(dmg_path)],
        "codesign": ["codesign", "-dv", "--verbose=4", str(dmg_path)],
    }
    for key, command in command_specs.items():
        result = run_command(command, timeout=90 if key == "verify" else 60)
        report["commands"][key] = result.as_dict()

    imageinfo_text = report["commands"]["imageinfo"]["stdout"] + "\n" + report["commands"]["imageinfo"]["stderr"]
    report["image"] = parse_colon_fields(
        imageinfo_text,
        {
            "Format Description",
            "Format",
            "Checksum Type",
            "Checksum Value",
            "Compressed Ratio",
            "Encrypted",
            "Kernel Compatible",
            "Checksummed",
            "Software License Agreement",
            "Compressed",
        },
    )
    report["dmg_codesign"] = parse_key_values(
        report["commands"]["codesign"]["stdout"] + "\n" + report["commands"]["codesign"]["stderr"]
    )
    report["dmg_spctl"] = parse_spctl(
        report["commands"]["spctl"]["stdout"] + "\n" + report["commands"]["spctl"]["stderr"]
    )
    report["dmg_verify_ok"] = report["commands"]["verify"]["exit_code"] == 0

    mount_dir = Path(tempfile.mkdtemp(prefix="codex-dmg-web."))
    attach_result: CommandResult | None = None
    detach_result: CommandResult | None = None
    try:
        attach_result = run_command(
            [
                "hdiutil",
                "attach",
                "-readonly",
                "-nobrowse",
                "-noautoopen",
                "-mountpoint",
                str(mount_dir),
                str(dmg_path),
            ],
            timeout=90,
        )
        report["commands"]["attach"] = attach_result.as_dict()
        if attach_result.exit_code != 0:
            report["errors"].append("Failed to mount DMG read-only.")
            return report

        top_level = sorted(child.name for child in mount_dir.iterdir())
        app_bundles = find_bundles(mount_dir, ".app", max_depth=2)
        report["mount"] = {
            "mountpoint": str(mount_dir),
            "top_level": top_level,
            "tree_sample": list_tree(mount_dir, max_depth=3),
            "app_bundles": [str(path.relative_to(mount_dir)) for path in app_bundles],
        }
        if app_bundles:
            report["app"] = inspect_app_bundle(app_bundles[0])
        else:
            report["errors"].append("No .app bundle found in mounted image.")
    finally:
        if attach_result and attach_result.exit_code == 0:
            detach_result = run_command(["hdiutil", "detach", str(mount_dir)], timeout=60)
            report["commands"]["detach"] = detach_result.as_dict()
        shutil.rmtree(mount_dir, ignore_errors=True)

    return report


def get_report(path_text: str, refresh: bool = False) -> dict[str, Any]:
    cache_key = str(Path(path_text).expanduser())
    cache_hit = _REPORT_CACHE.get("path") == cache_key and "report" in _REPORT_CACHE
    if cache_hit and not refresh:
        return _REPORT_CACHE["report"]

    with _REPORT_LOCK:
        cache_hit = _REPORT_CACHE.get("path") == cache_key and "report" in _REPORT_CACHE
        if cache_hit and not refresh:
            return _REPORT_CACHE["report"]

        report = analyze_dmg(cache_key)
        _REPORT_CACHE.clear()
        _REPORT_CACHE["path"] = cache_key
        _REPORT_CACHE["report"] = report
    return _REPORT_CACHE["report"]


def requested_dmg_path() -> str:
    if os.environ.get("ALLOW_CUSTOM_DMG_PATHS") == "1":
        return request.args.get("path", DEFAULT_DMG_PATH)
    return DEFAULT_DMG_PATH


def verdict_for(report: dict[str, Any]) -> dict[str, str]:
    app_report = report.get("app") or {}
    codesign = app_report.get("codesign") or {}
    dmg_codesign = report.get("dmg_codesign") or {}
    accepted = bool(report.get("dmg_spctl", {}).get("accepted")) and bool(
        app_report.get("spctl", {}).get("accepted")
    )
    valid = bool(report.get("dmg_verify_ok")) and bool(app_report.get("codesign_verify_ok"))
    openai_signed = (
        codesign.get("TeamIdentifier") == "2DC432GLL2"
        and dmg_codesign.get("TeamIdentifier") == "2DC432GLL2"
    )
    if accepted and valid and openai_signed:
        return {
            "level": "good",
            "title": "Accepted notarized OpenAI build",
            "detail": "The DMG verifies, Gatekeeper accepts the image and app, and both are signed by OpenAI OpCo, LLC.",
        }
    if accepted and valid:
        return {
            "level": "warn",
            "title": "Accepted, but review signer",
            "detail": "macOS accepts the image and app, but the signer does not match the expected OpenAI team identifier.",
        }
    return {
        "level": "bad",
        "title": "Review required",
        "detail": "One or more integrity, signature, or Gatekeeper checks did not pass.",
    }


@app.route("/")
def index() -> str:
    return render_template(
        "index.html",
        target=iphone_target(),
        pairing=public_pairing_hint(),
        default_cwd=codex_cwd(),
        bootstrap_token=request.args.get("token", ""),
        initial_view=request.args.get("view", "thread"),
    )


@app.route("/diagnostics/dmg")
def diagnostics_dmg() -> str:
    path_text = requested_dmg_path()
    refresh = request.args.get("refresh") == "1"
    report = get_report(path_text, refresh=refresh)
    return render_template(
        "diagnostics.html",
        report=report,
        verdict=verdict_for(report),
        target=iphone_target(),
        default_path=DEFAULT_DMG_PATH,
        custom_paths_enabled=os.environ.get("ALLOW_CUSTOM_DMG_PATHS") == "1",
    )


@app.route("/api/report")
def api_report():
    path_text = requested_dmg_path()
    refresh = request.args.get("refresh") == "1"
    payload = dict(get_report(path_text, refresh=refresh))
    payload["target"] = iphone_target()
    return jsonify(payload)


@app.route("/api/target")
def api_target():
    return jsonify(iphone_target())


@app.route("/api/codex/access")
def api_codex_access():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    return jsonify(full_access_status(probe=request.args.get("probe") == "1"))


@app.route("/api/host/files")
def api_host_files():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    try:
        target = resolve_host_filesystem_path(request.args.get("path"), default=codex_cwd())
        preview = request.args.get("preview") == "1"
        return jsonify(host_filesystem_payload(target, preview=preview))
    except FileNotFoundError as exc:
        return json_error(str(exc), 404)
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/host/files/read")
def api_host_file_read():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    try:
        target = resolve_host_filesystem_path(request.args.get("path"), default=codex_cwd())
        max_bytes = int(request.args.get("max_bytes", str(MAX_HOST_PREVIEW_BYTES)))
        return jsonify({"ok": True, "file": host_file_record(target), "preview": preview_host_file(target, max_bytes=max_bytes)})
    except FileNotFoundError as exc:
        return json_error(str(exc), 404)
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/host/files/download")
def api_host_file_download():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    try:
        target = resolve_host_filesystem_path(request.args.get("path"), default=codex_cwd())
        if not target.exists():
            raise FileNotFoundError("Host path was not found.")
        if target.is_dir():
            temp_dir = Path(tempfile.mkdtemp(prefix="codex-host-download-"))
            archive_base = temp_dir / secure_filename(target.name or "host-folder")
            archive_path = Path(shutil.make_archive(str(archive_base), "zip", root_dir=target.parent, base_dir=target.name))

            @after_this_request
            def cleanup_archive(response: Response) -> Response:
                shutil.rmtree(temp_dir, ignore_errors=True)
                return response

            return send_file(archive_path, as_attachment=True, download_name=archive_path.name)
        return send_file(target, as_attachment=True, download_name=target.name)
    except FileNotFoundError as exc:
        return json_error(str(exc), 404)
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/host/files/write", methods=["POST"])
def api_host_file_write():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        target = resolve_host_filesystem_path(str(body.get("path") or ""), default="")
        if not str(body.get("path") or "").strip():
            raise ValueError("Host write requires a path.")
        data = host_write_bytes(body)
        if body.get("mkdirs", True):
            target.parent.mkdir(parents=True, exist_ok=True)
        mode = "ab" if bool(body.get("append")) else "wb"
        with target.open(mode) as handle:
            handle.write(data)
        return jsonify({"ok": True, "file": host_file_record(target), "bytes_written": len(data), "append": bool(body.get("append"))})
    except FileNotFoundError as exc:
        return json_error(str(exc), 404)
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/host/files/mkdir", methods=["POST"])
def api_host_file_mkdir():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        target = resolve_host_filesystem_path(str(body.get("path") or ""), default="")
        if not str(body.get("path") or "").strip():
            raise ValueError("mkdir requires a host path.")
        target.mkdir(parents=bool(body.get("parents", True)), exist_ok=bool(body.get("exist_ok", True)))
        return jsonify({"ok": True, "directory": host_file_record(target)})
    except FileNotFoundError as exc:
        return json_error(str(exc), 404)
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/host/files/copy", methods=["POST"])
def api_host_file_copy():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        source = resolve_host_filesystem_path(str(body.get("path") or body.get("source") or ""), default="")
        target = resolve_host_filesystem_path(str(body.get("target") or body.get("destination") or ""), default="")
        if not str(body.get("path") or body.get("source") or "").strip() or not str(body.get("target") or body.get("destination") or "").strip():
            raise ValueError("copy requires source and target paths.")
        copy_host_path(source, target, overwrite=bool(body.get("overwrite")))
        return jsonify({"ok": True, "source": host_file_record(source), "target": host_file_record(target)})
    except FileNotFoundError as exc:
        return json_error(str(exc), 404)
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/host/files/rename", methods=["POST"])
def api_host_file_rename():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        source = resolve_host_filesystem_path(str(body.get("path") or body.get("source") or ""), default="")
        target = resolve_host_filesystem_path(str(body.get("target") or body.get("destination") or body.get("new_path") or ""), default="")
        if not str(body.get("path") or body.get("source") or "").strip() or not str(body.get("target") or body.get("destination") or body.get("new_path") or "").strip():
            raise ValueError("rename requires source and target paths.")
        if is_filesystem_root(source):
            raise ValueError("Renaming the filesystem root is not allowed.")
        if (target.exists() or target.is_symlink()) and not bool(body.get("overwrite")):
            raise ValueError("Target already exists. Set overwrite=true to replace it.")
        target.parent.mkdir(parents=True, exist_ok=True)
        if bool(body.get("overwrite")):
            source.replace(target)
        else:
            source.rename(target)
        return jsonify({"ok": True, "source": str(source), "target": host_file_record(target)})
    except FileNotFoundError as exc:
        return json_error(str(exc), 404)
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/host/files/delete", methods=["POST"])
def api_host_file_delete():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    values = body.get("paths")
    if not isinstance(values, list):
        values = [body.get("path")]
    recursive = bool(body.get("recursive"))
    try:
        targets = [resolve_host_filesystem_path(str(value or ""), default="") for value in values if str(value or "").strip()]
        if not targets:
            raise ValueError("delete requires one or more host paths.")
        deleted = [host_file_record(target) for target in targets]
        for target in targets:
            remove_host_path(target, recursive=recursive)
        return jsonify({"ok": True, "deleted_count": len(deleted), "deleted": deleted})
    except FileNotFoundError as exc:
        return json_error(str(exc), 404)
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/host/shell", methods=["POST"])
def api_host_shell():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        return jsonify(run_host_shell_command(body))
    except FileNotFoundError as exc:
        return json_error(str(exc), 404)
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/iphone/readiness")
def api_iphone_readiness():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    return jsonify(iphone_native_readiness(probe=True))


@app.route("/api/iphone/ops", methods=["GET"])
def api_iphone_ops():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    try:
        return jsonify(iphone_ops_status())
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/iphone/ops/preflight", methods=["POST"])
def api_iphone_ops_preflight():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        return jsonify(run_iphone_ops_preflight(body))
    except FileNotFoundError as exc:
        return json_error(str(exc), 404)
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/iphone/ops/config", methods=["POST"])
def api_iphone_ops_config():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        payload = save_iphone_ops_config(body)
        payload["status"] = iphone_ops_status()
        return jsonify(payload)
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/iphone/ops/signing", methods=["POST"])
def api_iphone_ops_signing():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        return jsonify(run_iphone_ops_signing(body))
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/iphone/ops/diagnose", methods=["POST"])
def api_iphone_ops_diagnose():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        return jsonify(run_iphone_ops_diagnose(body))
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/iphone/ops/recover", methods=["POST"])
def api_iphone_ops_recover():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        return jsonify(run_iphone_ops_recover(body))
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/iphone/ops/pair", methods=["POST"])
def api_iphone_ops_pair():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        return jsonify(run_iphone_ops_pair(body))
    except ValueError as exc:
        return jsonify({"ok": False, "error": str(exc), "readiness": iphone_native_readiness(probe=True)})
    except OSError as exc:
        return json_error(str(exc), 400)


@app.route("/api/iphone/ops/watch", methods=["POST"])
def api_iphone_ops_watch():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        return jsonify(start_iphone_ops_watch(body))
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/iphone/ops/watch/stop", methods=["POST"])
def api_iphone_ops_watch_stop():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    return jsonify(stop_iphone_ops_watch())


@app.route("/api/iphone/ops/install", methods=["POST"])
def api_iphone_ops_install():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        return jsonify(run_iphone_ops_install(body))
    except FileNotFoundError as exc:
        return json_error(str(exc), 404)
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/iphone/ops/launch", methods=["POST"])
def api_iphone_ops_launch():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        return jsonify(run_iphone_ops_launch(body))
    except ValueError as exc:
        return jsonify({"ok": False, "error": str(exc), "readiness": iphone_native_readiness(probe=True)})
    except OSError as exc:
        return json_error(str(exc), 400)


@app.route("/api/iphone/commands", methods=["GET", "POST"])
def api_iphone_commands():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    if request.method == "GET":
        return jsonify(iphone_command_state(include_history=True))
    body = request.get_json(silent=True) or {}
    preset = str(body.get("preset") or "").strip()
    if preset:
        try:
            commands = enqueue_iphone_command_preset(
                preset=preset,
                source=str(body.get("source") or "host-api"),
            )
        except ValueError as exc:
            return json_error(str(exc), 400, {"presets": sorted(IPHONE_COMMAND_PRESETS)})
        return jsonify({"ok": True, "preset": preset, "commands_added": commands, "commands": iphone_command_state(include_history=True)})
    surface = str(body.get("surface") or "").strip()
    if not surface:
        return json_error(
            "Missing iPhone command surface or preset.",
            400,
            {
                "allowed_surfaces": sorted(ALLOWED_IPHONE_COMMAND_SURFACES),
                "presets": sorted(IPHONE_COMMAND_PRESETS),
            },
        )
    try:
        payload = iphone_command_payload(surface, body)
        command = enqueue_iphone_command(
            surface=surface,
            label=str(body.get("label") or ""),
            source=str(body.get("source") or "host-api"),
            payload=payload,
        )
    except (ValueError, FileNotFoundError, OSError) as exc:
        return json_error(str(exc), 400, {"allowed_surfaces": sorted(ALLOWED_IPHONE_COMMAND_SURFACES)})
    return jsonify({"ok": True, "command": command, "commands": iphone_command_state(include_history=True)})


@app.route("/api/iphone/session", methods=["GET", "POST"])
def api_iphone_session():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    if request.method == "GET":
        return jsonify(iphone_sessions_state())
    body = request.get_json(silent=True) or {}
    session = update_iphone_session(body)
    return jsonify({"ok": True, "session": session, "sessions": iphone_sessions_state()})


@app.route("/api/iphone/session/clear", methods=["POST"])
def api_iphone_session_clear():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    return jsonify(clear_iphone_sessions())


@app.route("/api/iphone/commands/batch", methods=["POST"])
def api_iphone_commands_batch():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        batch = enqueue_iphone_command_batch(body)
    except (ValueError, FileNotFoundError, OSError) as exc:
        return json_error(
            str(exc),
            400,
            {
                "allowed_surfaces": sorted(ALLOWED_IPHONE_COMMAND_SURFACES),
                "max_batch_commands": MAX_IPHONE_COMMAND_BATCH,
            },
        )
    return jsonify({"ok": True, **batch, "commands": iphone_command_state(include_history=True)})


@app.route("/api/iphone/commands/next", methods=["POST"])
def api_iphone_commands_next():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    command = consume_iphone_command(client=str(body.get("client") or "wkwebview"))
    return jsonify({"ok": True, "command": command, "commands": iphone_command_state(include_history=False)})


@app.route("/api/iphone/commands/clear", methods=["POST"])
def api_iphone_commands_clear():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    include_history = parse_bool_value(body.get("history"))
    return jsonify(clear_iphone_command_state(include_history=True if include_history is None else include_history))


@app.route("/api/iphone/commands/<command_id>/complete", methods=["POST"])
def api_iphone_commands_complete(command_id: str):
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    command = complete_iphone_command(
        command_id=command_id,
        result=body,
        client=str(body.get("client") or "wkwebview"),
    )
    if not command:
        return json_error("iPhone command was not found in history.", 404)
    return jsonify({"ok": True, "command": command, "commands": iphone_command_state(include_history=True)})


@app.route("/share-target", methods=["GET", "POST"])
def pwa_share_target():
    if request.method == "GET":
        return redirect("/", code=303)
    if not is_codex_authorized():
        if wants_json_response():
            return require_codex_auth()
        return redirect("/?share=auth-required", code=303)

    files = list(request.files.getlist("files"))
    context_upload = share_target_context_upload()
    if context_upload:
        files.append(context_upload)
    if not files:
        if wants_json_response():
            return json_error("No shared files, text, or URL were received.", 400)
        return redirect("/?share=empty", code=303)

    saved = save_iphone_uploads(
        files,
        relative_paths=request.form.getlist("relative_paths"),
        client_modified=request.form.getlist("client_modified"),
        source="pwa-share-target",
    )
    payload = iphone_files_payload()
    payload.update({"ok": True, "saved": saved, "access": full_access_status(probe=False)})
    if wants_json_response():
        return jsonify(payload)
    return redirect(f"/?share=received&count={len(saved)}", code=303)


@app.route("/api/iphone/files", methods=["GET", "POST"])
def api_iphone_files():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    if request.method == "GET":
        payload = iphone_files_payload()
        payload["access"] = full_access_status(probe=False)
        return jsonify(payload)

    files = request.files.getlist("files")
    if not files:
        return json_error("No files were selected.", 400)
    saved = save_iphone_uploads(
        files,
        relative_paths=request.form.getlist("relative_paths"),
        client_modified=request.form.getlist("client_modified"),
        source=request.form.get("source", "web-picker"),
    )
    payload = iphone_files_payload()
    payload.update({"ok": True, "saved": saved, "access": full_access_status(probe=False)})
    return jsonify(payload)


@app.route("/api/iphone/files/delete", methods=["POST"])
def api_iphone_files_delete():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    values = body.get("paths")
    if not isinstance(values, list):
        values = [body.get("path") or body.get("relative_path")]
    try:
        targets = [resolve_iphone_upload_path(str(value or "")) for value in values if str(value or "").strip()]
        if not targets:
            raise ValueError("Delete requires one or more iPhone upload paths.")
        deleted = []
        upload_root = iphone_upload_dir()
        upload_root_resolved = upload_root.resolve()
        for target in targets:
            if target.resolve() == upload_root_resolved:
                raise ValueError("Deleting the iPhone upload root is not allowed.")
            if target.is_dir():
                shutil.rmtree(target)
            else:
                target.unlink()
            deleted.append(str(target.relative_to(upload_root)))
        payload = iphone_files_payload()
        payload.update({"ok": True, "deleted": deleted, "deleted_count": len(deleted), "access": full_access_status(probe=False)})
        return jsonify(payload)
    except FileNotFoundError as exc:
        return json_error(str(exc), 404)
    except (ValueError, OSError) as exc:
        return json_error(str(exc), 400)


@app.route("/api/iphone/files/reveal", methods=["POST"])
def api_iphone_files_reveal():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    try:
        target = resolve_iphone_upload_path(str(body.get("path") or body.get("relative_path") or ""))
    except FileNotFoundError as exc:
        return json_error(str(exc), 404)
    except ValueError as exc:
        return json_error(str(exc), 400)
    reveal_target = target if target.is_file() else target.resolve()
    result = run_command(["open", "-R", str(reveal_target)], timeout=10)
    return jsonify({"ok": result.exit_code == 0, "target": str(reveal_target), "command": result.as_dict()})


@app.route("/api/iphone/files/<path:relative_path>")
def api_iphone_file_read(relative_path: str):
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    try:
        target = resolve_iphone_upload_path(relative_path)
    except FileNotFoundError as exc:
        return json_error(str(exc), 404)
    except ValueError as exc:
        return json_error(str(exc), 400)
    if target.is_dir():
        return jsonify({"directory": str(target), "files": list_iphone_files(target)})
    if request.args.get("download") == "1":
        return send_file(target, as_attachment=True, download_name=target.name)
    upload_root = iphone_upload_dir()
    return jsonify(
        {
            "file": iphone_file_record(target, upload_root, iphone_upload_metadata_for(target, upload_root)),
            "preview": preview_iphone_file(target),
        }
    )


@app.route("/api/iphone/exports", methods=["GET", "POST"])
def api_iphone_exports():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    if request.method == "GET":
        return jsonify({"exports": list_iphone_exports(), "export_dir": str(iphone_export_dir())})
    body = request.get_json(silent=True) or {}
    try:
        export = stage_iphone_export_from_path(
            str(body.get("path") or ""),
            name_text=str(body.get("name") or ""),
        )
    except (ValueError, FileNotFoundError, OSError) as exc:
        return json_error(str(exc), 400)
    return jsonify({"ok": True, "export": export, "exports": list_iphone_exports()})


@app.route("/api/iphone/exports/<export_id>/<path:filename>")
def api_iphone_export_download(export_id: str, filename: str):
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    try:
        target = resolve_iphone_export_path(export_id, filename)
    except FileNotFoundError as exc:
        return json_error(str(exc), 404)
    except ValueError as exc:
        return json_error(str(exc), 400)
    return send_file(target, as_attachment=True, download_name=target.name)


@app.route("/codex-iphone-ca.cer")
def iphone_ca_certificate():
    ca_file = configured_tls_file("CODEX_IPHONE_CA_DER") or configured_tls_file("CODEX_IPHONE_CA_CERT")
    if not ca_file:
        return json_error("No Codex iPhone CA certificate is configured.", 404)
    return send_file(
        ca_file,
        mimetype="application/x-x509-ca-cert",
        as_attachment=True,
        download_name="codex-iphone-ca.cer",
    )


@app.route("/codex-iphone-ca.mobileconfig")
def iphone_ca_mobileconfig():
    profile = configured_tls_file("CODEX_IPHONE_CA_MOBILECONFIG")
    if not profile:
        return json_error("No Codex iPhone CA mobileconfig is configured.", 404)
    return send_file(
        profile,
        mimetype="application/x-apple-aspen-config",
        as_attachment=True,
        download_name="codex-iphone-ca.mobileconfig",
    )


@app.route("/api/codex/pair", methods=["POST"])
def api_codex_pair():
    if not codex_auth_required():
        response = make_response(jsonify({"ok": True, "target": iphone_target(), "pairing": public_pairing_hint()}))
        response.delete_cookie(TOKEN_COOKIE_NAME)
        return response

    body = request.get_json(silent=True) or {}
    supplied = str(body.get("token") or request_token()).strip()
    expected = load_or_create_codex_token()
    if not expected or not supplied or not secrets.compare_digest(expected, supplied):
        return json_error("Invalid pairing token.", 401, {"pairing": public_pairing_hint()})
    response = make_response(jsonify({"ok": True, "target": iphone_target(), "pairing": public_pairing_hint()}))
    response.set_cookie(
        TOKEN_COOKIE_NAME,
        supplied,
        max_age=60 * 60 * 24 * 30,
        httponly=True,
        samesite="Lax",
        secure=False,
    )
    return response


@app.route("/api/codex/status")
def api_codex_status():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    try:
        return jsonify(
            {
                "gateway": CODEX_GATEWAY.status(start=request.args.get("start", "1") != "0"),
                "target": iphone_target(),
                "pairing": public_pairing_hint(),
                "mode": {
                    "approvalPolicy": "never",
                    "sandbox": "danger-full-access",
                    "cwd": codex_cwd(),
                },
                "access": full_access_status(probe=False),
            }
        )
    except CodexGatewayError as exc:
        return json_error(str(exc), 503, CODEX_GATEWAY.status(start=False))


@app.route("/api/codex/threads")
def api_codex_threads():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    try:
        params: dict[str, Any] = {
            "archived": request.args.get("archived") == "1",
            "limit": int(request.args.get("limit", "30")),
        }
        cursor = request.args.get("cursor")
        if cursor:
            params["cursor"] = cursor
        cwd_filter = request.args.get("cwd")
        if cwd_filter:
            params["cwd"] = cwd_filter
        search = request.args.get("search", "").strip()
        method = "thread/search" if search else "thread/list"
        if search:
            params["searchTerm"] = search
        return jsonify(CODEX_GATEWAY.request(method, params, timeout=90))
    except CodexRpcError as exc:
        return json_error(str(exc), 502, exc.error)
    except (CodexGatewayError, ValueError) as exc:
        return json_error(str(exc), 503)


@app.route("/api/codex/threads", methods=["POST"])
def api_codex_thread_start():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    cwd = str(body.get("cwd") or codex_cwd())
    params = full_access_thread_params(cwd)
    for optional_key in ("model", "personality", "serviceTier"):
        if body.get(optional_key):
            params[optional_key] = body[optional_key]
    try:
        result = CODEX_GATEWAY.request("thread/start", params, timeout=120)
        prompt = str(body.get("prompt") or "").strip()
        if prompt:
            thread_id = result.get("thread", {}).get("id")
            if not thread_id:
                raise CodexGatewayError("Codex did not return a thread id.")
            turn = CODEX_GATEWAY.request(
                "turn/start",
                full_access_turn_params(str(thread_id), prompt, cwd),
                timeout=120,
            )
            result["initialTurn"] = turn
        return jsonify(result)
    except CodexRpcError as exc:
        return json_error(str(exc), 502, exc.error)
    except CodexGatewayError as exc:
        return json_error(str(exc), 503)


@app.route("/api/codex/threads/<thread_id>")
def api_codex_thread_read(thread_id: str):
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    try:
        return jsonify(
            CODEX_GATEWAY.request(
                "thread/read",
                {"threadId": thread_id, "includeTurns": request.args.get("includeTurns", "1") != "0"},
                timeout=90,
            )
        )
    except CodexRpcError as exc:
        return json_error(str(exc), 502, exc.error)
    except CodexGatewayError as exc:
        return json_error(str(exc), 503)


@app.route("/api/codex/threads/<thread_id>/turns", methods=["POST"])
def api_codex_turn_start(thread_id: str):
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    prompt = str(body.get("prompt") or body.get("text") or "").strip()
    if not prompt:
        return json_error("Prompt is required.", 400)
    cwd = str(body.get("cwd") or "") or None
    try:
        return jsonify(
            CODEX_GATEWAY.request(
                "turn/start",
                full_access_turn_params(thread_id, prompt, cwd),
                timeout=120,
            )
        )
    except CodexRpcError as exc:
        return json_error(str(exc), 502, exc.error)
    except CodexGatewayError as exc:
        return json_error(str(exc), 503)


@app.route("/api/codex/threads/<thread_id>/interrupt", methods=["POST"])
def api_codex_turn_interrupt(thread_id: str):
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    turn_id = str(body.get("turnId") or CODEX_GATEWAY.status(start=False)["active_turns"].get(thread_id) or "")
    if not turn_id:
        return json_error("No active turn is known for this thread.", 409)
    try:
        return jsonify(CODEX_GATEWAY.request("turn/interrupt", {"threadId": thread_id, "turnId": turn_id}, timeout=30))
    except CodexRpcError as exc:
        return json_error(str(exc), 502, exc.error)
    except CodexGatewayError as exc:
        return json_error(str(exc), 503)


@app.route("/api/codex/events")
def api_codex_events():
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    try:
        CODEX_GATEWAY.ensure_started()
    except CodexGatewayError as exc:
        return json_error(str(exc), 503)

    thread_id = request.args.get("threadId", "").strip()

    def generate() -> Iterator[str]:
        for event in CODEX_GATEWAY.snapshot_events():
            if should_stream_event(event, thread_id):
                yield sse_encode(event)
        event_queue = CODEX_GATEWAY.subscribe()
        try:
            while True:
                try:
                    event = event_queue.get(timeout=20)
                    if should_stream_event(event, thread_id):
                        yield sse_encode(event)
                except queue.Empty:
                    yield ": keepalive\n\n"
        finally:
            CODEX_GATEWAY.unsubscribe(event_queue)

    response = Response(stream_with_context(generate()), mimetype="text/event-stream")
    response.headers["Cache-Control"] = "no-cache"
    response.headers["X-Accel-Buffering"] = "no"
    return response


def approval_response_for(method: str, body: dict[str, Any]) -> dict[str, Any]:
    if isinstance(body.get("result"), dict):
        return body["result"]
    decision = str(body.get("decision") or "decline")
    approved = decision in {"approve", "approved", "accept", "acceptForSession", "approved_for_session"}
    session = decision in {"acceptForSession", "approved_for_session"}
    if method == "item/commandExecution/requestApproval":
        return {"decision": "acceptForSession" if approved and session else ("accept" if approved else "decline")}
    if method == "item/fileChange/requestApproval":
        return {"decision": "acceptForSession" if approved and session else ("accept" if approved else "decline")}
    if method == "item/tool/requestUserInput":
        return {"answers": body.get("answers") or {}}
    if method == "mcpServer/elicitation/request":
        return {"action": "accept" if approved else "decline", "content": body.get("content")}
    if method == "item/permissions/requestApproval":
        result = body.get("permissionsResult")
        if isinstance(result, dict):
            return result
        raise CodexGatewayError("Permission approvals require a permissionsResult payload.")
    return body if body else {"decision": "decline"}


@app.route("/api/codex/approvals/<approval_id>", methods=["POST"])
def api_codex_approval(approval_id: str):
    unauthorized = require_codex_auth()
    if unauthorized:
        return unauthorized
    body = request.get_json(silent=True) or {}
    pending = CODEX_GATEWAY.status(start=False)["pending_approvals"]
    method = next((item.get("method") for item in pending if str(item.get("requestId")) == approval_id), "")
    if not method:
        return json_error("Approval request is no longer pending.", 404)
    try:
        return jsonify(CODEX_GATEWAY.respond_to_server_request(approval_id, approval_response_for(str(method), body)))
    except (CodexGatewayError, CodexRpcError) as exc:
        return json_error(str(exc), 503)


@app.route("/manifest.webmanifest")
def manifest():
    return send_from_directory("static", "manifest.webmanifest", mimetype="application/manifest+json")


@app.route("/service-worker.js")
def service_worker():
    response = send_from_directory("static", "service-worker.js", mimetype="application/javascript")
    response.headers["Cache-Control"] = "no-cache"
    response.headers["Service-Worker-Allowed"] = "/"
    return response


@app.template_filter("json_pretty")
def json_pretty(value: Any) -> str:
    return json.dumps(value, indent=2, sort_keys=True)


if __name__ == "__main__":
    load_persisted_iphone_sessions()
    load_persisted_iphone_command_state()
    resume_iphone_ops_watch_if_needed()
    host = os.environ.get("HOST", DEFAULT_HOST)
    port = configured_port()
    app.run(host=host, port=port, debug=False, ssl_context=configured_ssl_context())
