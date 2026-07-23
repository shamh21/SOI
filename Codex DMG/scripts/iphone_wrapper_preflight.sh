#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PYTHON="${PYTHON:-/usr/bin/python3}"

exec "$PYTHON" - "$ROOT_DIR" <<'PY'
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(sys.argv[1])
project_path = root / "ios" / "CodexIPhone" / "CodexIPhone.xcodeproj"
scheme = os.environ.get("CODEX_IOS_SCHEME", "CodexIPhone")
bundle_id = os.environ.get("CODEX_IOS_BUNDLE_ID", "local.codex.iphone")
team = os.environ.get("CODEX_IOS_DEVELOPMENT_TEAM", "").strip()
explicit_target_url = os.environ.get("CODEX_IOS_TARGET_URL")
target_url = explicit_target_url or f"{os.environ.get('PUBLIC_SCHEME', 'http')}://127.0.0.1:{os.environ.get('PORT', '5055')}/api/target"
requested_device = os.environ.get("CODEX_IOS_DEVICE", "").strip().lower()
run_build = os.environ.get("CODEX_IOS_PREFLIGHT_BUILD", "1") != "0"


def run(command: list[str], timeout: int = 30) -> dict[str, object]:
    try:
        result = subprocess.run(command, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
        return {
            "exit_code": result.returncode,
            "stdout": result.stdout.strip(),
            "stderr": result.stderr.strip(),
            "timed_out": False,
            "command": command,
        }
    except subprocess.TimeoutExpired as exc:
        return {
            "exit_code": 124,
            "stdout": (exc.stdout or "").strip() if isinstance(exc.stdout, str) else "",
            "stderr": (exc.stderr or "").strip() if isinstance(exc.stderr, str) else "",
            "timed_out": True,
            "command": command,
        }


def coredevice_query(device: dict[str, object], hardware: dict[str, object], props: dict[str, object]) -> str:
    return str(
        device.get("identifier")
        or hardware.get("udid")
        or props.get("name")
        or hardware.get("serialNumber")
        or ""
    ).strip()


def devicectl_details_probe(query: str) -> dict[str, object]:
    if not query:
        return {"ok": False, "error": "No CoreDevice query was available."}
    with tempfile.NamedTemporaryFile(prefix="codex-iphone-details-", suffix=".json", delete=False) as handle:
        output_path = Path(handle.name)
    try:
        command = run(["xcrun", "devicectl", "device", "info", "details", "--device", query, "--json-output", str(output_path)], timeout=60)
        payload: dict[str, object] = {}
        if command["exit_code"] == 0 and output_path.exists() and output_path.stat().st_size:
            payload = json.loads(output_path.read_text(encoding="utf-8"))
        info = payload.get("info", {}) if isinstance(payload, dict) else {}
        result = payload.get("result", {}) if isinstance(payload, dict) else {}
        device_props = result.get("deviceProperties", {}) if isinstance(result, dict) else {}
        hardware = result.get("hardwareProperties", {}) if isinstance(result, dict) else {}
        connection = device_props.get("connectionProperties", {}) if isinstance(device_props, dict) else {}
        if not connection and isinstance(result, dict):
            connection = result.get("connectionProperties", {})
        return {
            "ok": command["exit_code"] == 0 and not command["timed_out"] and (not info or info.get("outcome") == "success"),
            "query": query,
            "outcome": info.get("outcome") if isinstance(info, dict) else None,
            "connection": connection if isinstance(connection, dict) else {},
            "device_properties": device_props if isinstance(device_props, dict) else {},
            "hardware_properties": hardware if isinstance(hardware, dict) else {},
            "command": {
                "exit_code": command["exit_code"],
                "timed_out": command["timed_out"],
                "stderr": command["stderr"],
            },
        }
    finally:
        try:
            output_path.unlink()
        except OSError:
            pass


def paired_devices() -> tuple[list[dict[str, object]], dict[str, object]]:
    with tempfile.NamedTemporaryFile(prefix="codex-iphone-devices-", suffix=".json", delete=False) as handle:
        output_path = Path(handle.name)
    try:
        command = run(["xcrun", "devicectl", "list", "devices", "--json-output", str(output_path)], timeout=30)
        devices: list[dict[str, object]] = []
        if command["exit_code"] == 0 and output_path.exists():
            payload = json.loads(output_path.read_text(encoding="utf-8"))
            for device in payload.get("result", {}).get("devices", []):
                hardware = device.get("hardwareProperties") or {}
                connection = device.get("connectionProperties") or {}
                props = device.get("deviceProperties") or {}
                if hardware.get("platform") != "iOS" or hardware.get("reality") != "physical":
                    continue
                pairing = str(connection.get("pairingState") or "").lower()
                tunnel_state = str(connection.get("tunnelState") or "unknown")
                paired = "paired" in pairing
                devicectl_available = paired and tunnel_state.lower() not in {"unavailable", "disconnected"}
                warm_probe = None
                if paired and not devicectl_available:
                    warm_probe = devicectl_details_probe(coredevice_query(device, hardware, props))
                    warm_connection = warm_probe.get("connection", {}) if isinstance(warm_probe, dict) else {}
                    warm_props = warm_probe.get("device_properties", {}) if isinstance(warm_probe, dict) else {}
                    warm_hardware = warm_probe.get("hardware_properties", {}) if isinstance(warm_probe, dict) else {}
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
                candidates = {
                    str(device.get("identifier", "")).lower(),
                    str(hardware.get("udid", "")).lower(),
                    str(hardware.get("serialNumber", "")).lower(),
                    str(props.get("name", "")).lower(),
                }
                candidates.update(str(item).lower() for item in connection.get("potentialHostnames", []))
                if requested_device and requested_device not in candidates:
                    continue
                record = {
                    "name": props.get("name") or hardware.get("marketingName") or "iPhone",
                    "model": hardware.get("marketingName") or hardware.get("productType") or "iPhone",
                    "udid": hardware.get("udid") or "",
                    "serial_number": hardware.get("serialNumber") or "",
                    "identifier": device.get("identifier") or "",
                    "paired": paired,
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
                devices.append(record)
        return devices, command
    finally:
        try:
            output_path.unlink()
        except OSError:
            pass


def signing_identities() -> tuple[list[str], dict[str, object]]:
    command = run(["security", "find-identity", "-v", "-p", "codesigning"], timeout=15)
    labels = []
    for line in str(command["stdout"]).splitlines():
        if '"Apple Development:' in line or '"iPhone Developer:' in line:
            labels.append(line.strip())
    return labels, command


def target_probe() -> dict[str, object]:
    candidate_urls = [target_url]
    if not explicit_target_url:
        port = os.environ.get("PORT", "5055")
        candidate_urls.append(f"https://127.0.0.1:{port}/api/target")
        candidate_urls.append(f"http://127.0.0.1:{port}/api/target")

    attempts = []
    seen = set()
    for candidate_url in candidate_urls:
        if candidate_url in seen:
            continue
        seen.add(candidate_url)
        command = ["curl", "-fsS"]
        if candidate_url.startswith("https://") or os.environ.get("CODEX_IPHONE_CURL_INSECURE") == "1":
            command.append("-k")
        command.append(candidate_url)
        result = run(command, timeout=10)
        attempts.append(result)
        if result["exit_code"] == 0:
            return {
                "url": candidate_url,
                "reachable": True,
                "command": result,
                "attempts": attempts,
            }

    result = attempts[-1] if attempts else run(["curl", "-fsS", target_url], timeout=10)
    return {
        "url": target_url,
        "reachable": False,
        "command": result,
        "attempts": attempts,
    }


def unsigned_build_probe() -> dict[str, object]:
    if not run_build:
        return {"checked": False, "ready": None}
    command = [
        "xcodebuild",
        "-quiet",
        "-project",
        str(project_path),
        "-scheme",
        scheme,
        "-destination",
        "generic/platform=iOS",
        "CODE_SIGNING_ALLOWED=NO",
        "build",
    ]
    result = run(command, timeout=120)
    return {
        "checked": True,
        "ready": result["exit_code"] == 0,
        "command": {
            "exit_code": result["exit_code"],
            "timed_out": result["timed_out"],
            "stderr_tail": "\n".join(str(result["stderr"]).splitlines()[-12:]),
        },
    }


devices, device_command = paired_devices()
identity_labels, identity_command = signing_identities()
target = target_probe()
build = unsigned_build_probe()
paired = [device for device in devices if device.get("paired")]
available = [device for device in paired if device.get("devicectl_available")]
missing = []
if not paired:
    missing.append("paired physical iPhone")
elif not available:
    missing.append("connected/unlocked iPhone CoreDevice tunnel")
if not team:
    missing.append("CODEX_IOS_DEVELOPMENT_TEAM")
if not identity_labels:
    missing.append("Apple Development signing identity")
if not target["reachable"]:
    missing.append("reachable iPhone target")
if build["checked"] and not build["ready"]:
    missing.append("iPhoneOS unsigned build")

payload = {
    "ready": not missing,
    "missing": missing,
    "device": {
        "ready": bool(available),
        "paired_count": len(paired),
        "available_count": len(available),
        "devices": devices,
        "command": {
            "exit_code": device_command["exit_code"],
            "timed_out": device_command["timed_out"],
            "stderr": device_command["stderr"],
        },
    },
    "signing": {
        "ready": bool(team and identity_labels),
        "development_team_configured": bool(team),
        "development_identity_count": len(identity_labels),
        "requires": ["CODEX_IOS_DEVELOPMENT_TEAM", "Apple Development signing identity"],
        "command": {
            "exit_code": identity_command["exit_code"],
            "timed_out": identity_command["timed_out"],
        },
    },
    "target": target,
    "unsigned_build": build,
    "install_command": (
        "CODEX_IOS_DEVELOPMENT_TEAM=<team-id> "
        f"CODEX_IOS_BUNDLE_ID={bundle_id} "
        "scripts/install_iphone_wrapper.sh"
    ),
}
print(json.dumps(payload, indent=2, sort_keys=True))
sys.exit(0 if payload["ready"] else 1)
PY
