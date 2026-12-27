#!/usr/bin/env python3
"""AC2 Layer 1 deterministic loopback HCLOUD_ENDPOINT provider wire-capture proof.

Executes the exact lockfile-pinned registry.terraform.io/hetznercloud/hcloud provider
binary (verified via `terraform init -input=false -lockfile=readonly` against the verbatim
hcloud block from apps/web-platform/infra/.terraform.lock.hcl) against an ephemeral local
127.0.0.1 mock Hetzner Cloud /v1 API server using synthetic IDs only.

Proves (zero cloud/production mutation, zero live tokens, zero literal production IDs):
  1. phase_r_automount_false: `automount = false` emits POST /v1/volumes/900001/actions/attach
     with exact JSON body {"server": 900002} ("automount" omitted; never true).
  2. negative_mutant_automount_true: `automount = true` emits {"server": 900002, "automount": true}
     (anti-vacuity proof that wire capture genuinely observes automount=true).
  3. baseline_automount_omitted: omitted `automount` emits {"server": 900002} (identical to 1).
  4. phase_f_attachment_destroy: destroying hcloud_volume_attachment emits exactly 1
     POST /v1/volumes/900001/actions/detach and 0 DELETE /v1/volumes/* requests.

Ref #14081 (CTO Technical Rulings 2026-12-27 Items 1-3).
"""

from __future__ import annotations

import argparse
import hashlib
import http.server
import json
import os
import pathlib
import re
import socketserver
import subprocess
import sys
import tempfile
import threading
from typing import Any

SCHEMA_VERSION = "soleur.ac2_provider_wire_proof.v1"
EXPECTED_PROVIDER = "registry.terraform.io/hetznercloud/hcloud"
SYNTHETIC_VOLUME_ID = 900001
SYNTHETIC_SERVER_ID = 900002
SYNTHETIC_TOKEN = "0" * 64


def parse_hcloud_lockfile_block(lockfile_path: pathlib.Path) -> dict[str, Any]:
    """Extract the verbatim hetznercloud/hcloud provider block, version, and hashes."""
    if not lockfile_path.is_file():
        raise RuntimeError(f"Terraform lockfile missing: {lockfile_path}")
    text = lockfile_path.read_text(encoding="utf-8")
    pattern = re.compile(
        r'(provider\s+"registry\.terraform\.io/hetznercloud/hcloud"\s*\{.*?\n\})',
        re.DOTALL,
    )
    match = pattern.search(text)
    if not match:
        raise RuntimeError(
            f"Provider block {EXPECTED_PROVIDER} not found in {lockfile_path}"
        )
    block = match.group(1)
    ver_m = re.search(r'^\s*version\s*=\s*"([^"]+)"', block, re.MULTILINE)
    if not ver_m:
        raise RuntimeError("Missing version in hcloud lockfile block")
    version = ver_m.group(1).strip()

    cons_m = re.search(r'^\s*constraints\s*=\s*"([^"]+)"', block, re.MULTILINE)
    constraints = cons_m.group(1).strip() if cons_m else ""

    hashes_m = re.search(r'hashes\s*=\s*\[(.*?)\]', block, re.DOTALL)
    if not hashes_m:
        raise RuntimeError("Missing hashes array in hcloud lockfile block")
    hashes = re.findall(r'"((?:h1|zh):[^"]+)"', hashes_m.group(1))
    if not hashes:
        raise RuntimeError("No h1:/zh: hashes parsed from hcloud lockfile block")

    return {
        "provider": EXPECTED_PROVIDER,
        "version": version,
        "constraints": constraints,
        "hashes": hashes,
        "verbatim_block": block + "\n",
    }


def run_repo_cross_checks(repo_root: pathlib.Path) -> dict[str, bool]:
    """Verify static repository contracts match the wire-capture target shape."""
    luks_tf = repo_root / "apps" / "web-platform" / "infra" / "workspaces-luks.tf"
    replace_gate = repo_root / "tests" / "scripts" / "lib" / "web-host-replace-gate.sh"

    luks_text = luks_tf.read_text(encoding="utf-8") if luks_tf.is_file() else ""
    attach_m = re.search(
        r'resource\s+"hcloud_volume_attachment"\s+"workspaces_luks"\s*\{(.*?)\n\}',
        luks_text,
        re.DOTALL,
    )
    attachment_present = attach_m is not None
    prevent_destroy = bool(
        attach_m and re.search(r"\bprevent_destroy\s*=\s*true\b", attach_m.group(1))
    )

    gate_text = (
        replace_gate.read_text(encoding="utf-8") if replace_gate.is_file() else ""
    )
    phase_r_enforces_false = bool(
        re.search(r"web1_replace_gate_phase_r\s*\(\)", gate_text)
        and re.search(r"automount.*false|after\.automount", gate_text)
    )

    return {
        "workspaces_luks_attachment_present": attachment_present,
        "workspaces_luks_prevent_destroy": prevent_destroy,
        "phase_r_gate_enforces_automount_false": phase_r_enforces_false,
    }


class _MockHcloudState:
    def __init__(self, volume_id: int, server_id: int) -> None:
        self.volume_id = volume_id
        self.server_id = server_id
        self.attached_server_id: int | None = None
        self.next_action_id = 1000
        self.actions: dict[int, dict[str, Any]] = {}
        self.requests: list[dict[str, Any]] = []
        self.lock = threading.Lock()

    def reset_capture(self, attached_server_id: int | None) -> None:
        with self.lock:
            self.attached_server_id = attached_server_id
            self.requests = []


class _ThreadingHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def _start_loopback_hcloud(
    state: _MockHcloudState,
) -> tuple[_ThreadingHTTPServer, threading.Thread, str]:
    class Handler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
            return

        def _send_json(self, status: int, payload: dict[str, Any]) -> None:
            raw = json.dumps(payload).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def _record(self, method: str, raw_body: str, parsed_body: Any) -> None:
            with state.lock:
                state.requests.append(
                    {
                        "seq": len(state.requests) + 1,
                        "method": method,
                        "path": self.path,
                        "raw_body": raw_body,
                        "json_body": parsed_body,
                    }
                )

        def do_GET(self) -> None:  # noqa: N802
            self._record("GET", "", None)
            vol_m = re.fullmatch(r"/v1/volumes/(\d+)", self.path)
            if vol_m:
                vid = int(vol_m.group(1))
                with state.lock:
                    attached = state.attached_server_id
                self._send_json(
                    200,
                    {
                        "volume": {
                            "id": vid,
                            "name": "ac2-synthetic-luks",
                            "size": 50,
                            "server": attached,
                            "location": {
                                "id": 3,
                                "name": "hel1",
                                "description": "Helsinki DC Park 1",
                                "country": "FI",
                                "city": "Helsinki",
                                "latitude": 60.169855,
                                "longitude": 24.938379,
                                "network_zone": "eu-central",
                            },
                            "linux_device": f"/dev/disk/by-id/scsi-0HC_Volume_{vid}",
                            "protection": {"delete": True},
                            "labels": {},
                            "status": "available",
                            "format": None,
                            "created": "2026-12-27T00:00:00+00:00",
                        }
                    },
                )
                return

            srv_m = re.fullmatch(r"/v1/servers/(\d+)", self.path)
            if srv_m:
                sid = int(srv_m.group(1))
                with state.lock:
                    vols = (
                        [state.volume_id] if state.attached_server_id == sid else []
                    )
                self._send_json(
                    200,
                    {
                        "server": {
                            "id": sid,
                            "name": "ac2-synthetic-host",
                            "status": "running",
                            "created": "2026-12-27T00:00:00+00:00",
                            "public_net": {
                                "ipv4": {
                                    "id": 1,
                                    "ip": "192.0.2.10",
                                    "blocked": False,
                                },
                                "ipv6": {
                                    "id": 2,
                                    "ip": "2001:db8::/64",
                                    "blocked": False,
                                },
                            },
                            "server_type": {
                                "id": 1,
                                "name": "cpx22",
                                "description": "CPX 22",
                                "cores": 2,
                                "memory": 4.0,
                                "disk": 80,
                            },
                            "datacenter": {
                                "id": 3,
                                "name": "hel1-dc2",
                                "description": "Helsinki 1 DC 2",
                                "location": {
                                    "id": 3,
                                    "name": "hel1",
                                    "description": "Helsinki DC Park 1",
                                    "country": "FI",
                                    "city": "Helsinki",
                                    "latitude": 60.169855,
                                    "longitude": 24.938379,
                                    "network_zone": "eu-central",
                                },
                            },
                            "protection": {"delete": False, "rebuild": False},
                            "labels": {},
                            "volumes": vols,
                        }
                    },
                )
                return

            act_m = re.fullmatch(r"/v1/actions/(\d+)", self.path)
            if act_m:
                aid = int(act_m.group(1))
                with state.lock:
                    action = state.actions.get(
                        aid,
                        {
                            "id": aid,
                            "command": "attach_volume",
                            "status": "success",
                            "progress": 100,
                            "started": "2026-12-27T00:00:00+00:00",
                            "finished": "2026-12-27T00:00:01+00:00",
                            "resources": [],
                            "error": None,
                        },
                    )
                self._send_json(200, {"action": action})
                return

            self._send_json(
                404, {"error": {"code": "not_found", "message": self.path}}
            )

        def do_POST(self) -> None:  # noqa: N802
            length = int(self.headers.get("Content-Length", "0"))
            raw_body = (
                self.rfile.read(length).decode("utf-8") if length > 0 else ""
            )
            parsed = json.loads(raw_body) if raw_body else None
            self._record("POST", raw_body, parsed)

            attach_m = re.fullmatch(r"/v1/volumes/(\d+)/actions/attach", self.path)
            if attach_m:
                vid = int(attach_m.group(1))
                sid = int(parsed["server"])
                with state.lock:
                    state.attached_server_id = sid
                    state.next_action_id += 1
                    aid = state.next_action_id
                    action = {
                        "id": aid,
                        "command": "attach_volume",
                        "status": "success",
                        "progress": 100,
                        "started": "2026-12-27T00:00:00+00:00",
                        "finished": "2026-12-27T00:00:01+00:00",
                        "resources": [
                            {"id": vid, "type": "volume"},
                            {"id": sid, "type": "server"},
                        ],
                        "error": None,
                    }
                    state.actions[aid] = action
                self._send_json(201, {"action": action})
                return

            detach_m = re.fullmatch(r"/v1/volumes/(\d+)/actions/detach", self.path)
            if detach_m:
                vid = int(detach_m.group(1))
                with state.lock:
                    state.attached_server_id = None
                    state.next_action_id += 1
                    aid = state.next_action_id
                    action = {
                        "id": aid,
                        "command": "detach_volume",
                        "status": "success",
                        "progress": 100,
                        "started": "2026-12-27T00:00:00+00:00",
                        "finished": "2026-12-27T00:00:01+00:00",
                        "resources": [{"id": vid, "type": "volume"}],
                        "error": None,
                    }
                    state.actions[aid] = action
                self._send_json(201, {"action": action})
                return

            self._send_json(
                404, {"error": {"code": "not_found", "message": self.path}}
            )

        def do_DELETE(self) -> None:  # noqa: N802
            self._record("DELETE", "", None)
            self._send_json(
                403,
                {
                    "error": {
                        "code": "protected",
                        "message": "unexpected delete on synthetic volume",
                    }
                },
            )

    server = _ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, thread, f"http://127.0.0.1:{port}/v1"


def _run_tf(
    args: list[str], cwd: pathlib.Path, env: dict[str, str], timeout_s: int = 120
) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(
        ["terraform", *args],
        cwd=str(cwd),
        env=env,
        capture_output=True,
        text=True,
        timeout=timeout_s,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"terraform {' '.join(args)} failed (rc={proc.returncode}):\n"
            f"STDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}"
        )
    return proc


def _write_scenario_hcl(
    scenario_dir: pathlib.Path,
    version: str,
    lock_block: str,
    automount_line: str | None,
) -> None:
    am_clause = f"  {automount_line}\n" if automount_line else ""
    hcl = (
        "terraform {\n"
        "  required_providers {\n"
        "    hcloud = {\n"
        '      source  = "hetznercloud/hcloud"\n'
        f'      version = "= {version}"\n'
        "    }\n"
        "  }\n"
        "}\n\n"
        'provider "hcloud" {}\n\n'
        'resource "hcloud_volume_attachment" "workspaces_luks" {\n'
        f"  volume_id = {SYNTHETIC_VOLUME_ID}\n"
        f"  server_id = {SYNTHETIC_SERVER_ID}\n"
        f"{am_clause}"
        "}\n"
    )
    (scenario_dir / "main.tf").write_text(hcl, encoding="utf-8")
    (scenario_dir / ".terraform.lock.hcl").write_text(lock_block, encoding="utf-8")


def _summarize_scenario(
    requests: list[dict[str, Any]],
) -> dict[str, Any]:
    attaches = [
        r
        for r in requests
        if r["method"] == "POST" and r["path"].endswith("/actions/attach")
    ]
    detaches = [
        r
        for r in requests
        if r["method"] == "POST" and r["path"].endswith("/actions/detach")
    ]
    vol_deletes = [
        r
        for r in requests
        if r["method"] == "DELETE" and r["path"].startswith("/v1/volumes/")
    ]
    return {
        "attach_request_count": len(attaches),
        "attach_path": attaches[0]["path"] if attaches else None,
        "attach_raw_body": attaches[0]["raw_body"] if attaches else None,
        "attach_body": attaches[0]["json_body"] if attaches else None,
        "detach_request_count": len(detaches),
        "detach_path": detaches[0]["path"] if detaches else None,
        "volume_delete_count": len(vol_deletes),
        "captured_requests": requests,
    }


def _find_provider_binary(init_dir: pathlib.Path) -> pathlib.Path:
    providers_root = init_dir / ".terraform" / "providers"
    for dirpath, _dirnames, filenames in os.walk(providers_root, followlinks=True):
        for fname in sorted(filenames):
            if fname.startswith("terraform-provider-hcloud_v"):
                candidate = pathlib.Path(dirpath) / fname
                if candidate.is_file():
                    return candidate
    raise RuntimeError(
        f"Initialized provider binary not found under {providers_root}"
    )


def _sha256_file(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def run_wire_proof(repo_root: pathlib.Path) -> dict[str, Any]:
    """Execute pinned hetznercloud/hcloud wire-capture proof on 127.0.0.1 loopback."""
    lockfile_path = repo_root / "apps" / "web-platform" / "infra" / ".terraform.lock.hcl"
    lock_info = parse_hcloud_lockfile_block(lockfile_path)
    cross_checks = run_repo_cross_checks(repo_root)

    state = _MockHcloudState(SYNTHETIC_VOLUME_ID, SYNTHETIC_SERVER_ID)
    server, _thread, endpoint = _start_loopback_hcloud(state)
    try:
        with tempfile.TemporaryDirectory(prefix="soleur-ac2-wire-") as tmp:
            root = pathlib.Path(tmp)
            base_env = os.environ.copy()
            base_env.update(
                {
                    "HCLOUD_TOKEN": SYNTHETIC_TOKEN,
                    "HCLOUD_ENDPOINT": endpoint,
                    "TF_IN_AUTOMATION": "1",
                    "CHECKPOINT_DISABLE": "1",
                    "TF_CLI_ARGS": "",
                }
            )
            default_cache = pathlib.Path.home() / ".terraform.d" / "plugin-cache"
            if not base_env.get("TF_PLUGIN_CACHE_DIR") and default_cache.is_dir():
                base_env["TF_PLUGIN_CACHE_DIR"] = str(default_cache)

            # Initialize once with -lockfile=readonly to cryptographically verify hashes.
            init_dir = root / "init"
            init_dir.mkdir()
            _write_scenario_hcl(
                init_dir,
                lock_info["version"],
                lock_info["verbatim_block"],
                "automount = false",
            )
            _run_tf(
                ["init", "-input=false", "-lockfile=readonly", "-no-color"],
                init_dir,
                base_env,
            )
            provider_bin = _find_provider_binary(init_dir)
            provider_sha = _sha256_file(provider_bin)
            plugin_dir = init_dir / ".terraform" / "providers"

            scenarios: dict[str, Any] = {}

            # Scenario 1: Phase R target shape (automount = false)
            s1_dir = root / "s1_automount_false"
            s1_dir.mkdir()
            _write_scenario_hcl(
                s1_dir,
                lock_info["version"],
                lock_info["verbatim_block"],
                "automount = false",
            )
            _run_tf(
                [
                    "init",
                    "-input=false",
                    "-lockfile=readonly",
                    f"-plugin-dir={plugin_dir}",
                    "-no-color",
                ],
                s1_dir,
                base_env,
            )
            state.reset_capture(attached_server_id=None)
            _run_tf(
                ["apply", "-input=false", "-auto-approve", "-no-color"],
                s1_dir,
                base_env,
            )
            scenarios["phase_r_automount_false"] = _summarize_scenario(
                list(state.requests)
            )

            # Scenario 4: Phase F destroy directly on Scenario 1's state
            state.reset_capture(attached_server_id=SYNTHETIC_SERVER_ID)
            _run_tf(
                ["destroy", "-input=false", "-auto-approve", "-no-color"],
                s1_dir,
                base_env,
            )
            scenarios["phase_f_attachment_destroy"] = _summarize_scenario(
                list(state.requests)
            )

            # Scenario 2: Negative mutant (automount = true)
            s2_dir = root / "s2_automount_true"
            s2_dir.mkdir()
            _write_scenario_hcl(
                s2_dir,
                lock_info["version"],
                lock_info["verbatim_block"],
                "automount = true",
            )
            _run_tf(
                [
                    "init",
                    "-input=false",
                    "-lockfile=readonly",
                    f"-plugin-dir={plugin_dir}",
                    "-no-color",
                ],
                s2_dir,
                base_env,
            )
            state.reset_capture(attached_server_id=None)
            _run_tf(
                ["apply", "-input=false", "-auto-approve", "-no-color"],
                s2_dir,
                base_env,
            )
            scenarios["negative_mutant_automount_true"] = _summarize_scenario(
                list(state.requests)
            )

            # Scenario 3: Omitted automount baseline
            s3_dir = root / "s3_automount_omitted"
            s3_dir.mkdir()
            _write_scenario_hcl(
                s3_dir, lock_info["version"], lock_info["verbatim_block"], None
            )
            _run_tf(
                [
                    "init",
                    "-input=false",
                    "-lockfile=readonly",
                    f"-plugin-dir={plugin_dir}",
                    "-no-color",
                ],
                s3_dir,
                base_env,
            )
            state.reset_capture(attached_server_id=None)
            _run_tf(
                ["apply", "-input=false", "-auto-approve", "-no-color"],
                s3_dir,
                base_env,
            )
            scenarios["baseline_automount_omitted"] = _summarize_scenario(
                list(state.requests)
            )

            report: dict[str, Any] = {
                "schema_version": SCHEMA_VERSION,
                "verdict": "PASS",
                "endpoint_host": "127.0.0.1",
                "synthetic_volume_id": SYNTHETIC_VOLUME_ID,
                "synthetic_server_id": SYNTHETIC_SERVER_ID,
                "lockfile_pin": {
                    "provider": lock_info["provider"],
                    "version": lock_info["version"],
                    "constraints": lock_info["constraints"],
                    "hashes": lock_info["hashes"],
                },
                "provider_binary_sha256": provider_sha,
                "repo_cross_checks": cross_checks,
                "scenarios": scenarios,
            }
            errors = grade_wire_proof(report)
            if errors:
                report["verdict"] = "FAIL"
                report["errors"] = errors
            return report
    finally:
        server.shutdown()
        server.server_close()


def grade_wire_proof(report: dict[str, Any]) -> list[str]:
    """Fail-closed validation of a soleur.ac2_provider_wire_proof.v1 report."""
    errors: list[str] = []

    if not isinstance(report, dict):
        return ["report root must be a JSON object"]

    if report.get("schema_version") != SCHEMA_VERSION:
        errors.append(f"unexpected schema_version: {report.get('schema_version')!r}")
    if report.get("verdict") != "PASS":
        errors.append(f"verdict must be PASS, got {report.get('verdict')!r}")
    if report.get("endpoint_host") != "127.0.0.1":
        errors.append(f"endpoint_host must be 127.0.0.1, got {report.get('endpoint_host')!r}")

    lock = report.get("lockfile_pin")
    if not isinstance(lock, dict):
        errors.append("lockfile_pin must be an object")
    else:
        if lock.get("provider") != EXPECTED_PROVIDER:
            errors.append(f"unexpected provider: {lock.get('provider')!r}")
        if not isinstance(lock.get("version"), str) or not re.fullmatch(
            r"\d+\.\d+\.\d+", lock["version"]
        ):
            errors.append(f"invalid lockfile version: {lock.get('version')!r}")
        hashes = lock.get("hashes")
        if not isinstance(hashes, list) or len(hashes) == 0:
            errors.append("lockfile_pin.hashes must be a non-empty list")

    sha = report.get("provider_binary_sha256")
    if not isinstance(sha, str) or not re.fullmatch(r"[0-9a-f]{64}", sha):
        errors.append(f"provider_binary_sha256 must be 64 lowercase hex chars, got {sha!r}")

    rc = report.get("repo_cross_checks")
    if not isinstance(rc, dict):
        errors.append("repo_cross_checks must be an object")
    else:
        for key in (
            "workspaces_luks_attachment_present",
            "workspaces_luks_prevent_destroy",
            "phase_r_gate_enforces_automount_false",
        ):
            if rc.get(key) is not True:
                errors.append(f"repo_cross_checks.{key} must be true")

    scenarios = report.get("scenarios")
    if not isinstance(scenarios, dict):
        errors.append("scenarios must be an object")
    else:
        vol_id = report.get("synthetic_volume_id")
        srv_id = report.get("synthetic_server_id")
        want_attach_path = f"/v1/volumes/{vol_id}/actions/attach"
        want_detach_path = f"/v1/volumes/{vol_id}/actions/detach"

        s1 = scenarios.get("phase_r_automount_false")
        if not isinstance(s1, dict):
            errors.append("missing scenario phase_r_automount_false")
        else:
            if s1.get("attach_request_count") != 1:
                errors.append("phase_r_automount_false must capture exactly 1 attach POST")
            if s1.get("attach_path") != want_attach_path:
                errors.append("phase_r_automount_false attach_path mismatch")
            body = s1.get("attach_body")
            if body != {"server": srv_id}:
                errors.append(
                    f"phase_r_automount_false attach_body must be {{server:{srv_id}}}, got {body!r}"
                )
            if isinstance(body, dict) and "automount" in body:
                errors.append("phase_r_automount_false must not send automount key")
            if s1.get("volume_delete_count") != 0:
                errors.append("phase_r_automount_false must have 0 volume deletes")

        s2 = scenarios.get("negative_mutant_automount_true")
        if not isinstance(s2, dict):
            errors.append("missing scenario negative_mutant_automount_true")
        else:
            if s2.get("attach_request_count") != 1:
                errors.append("negative_mutant_automount_true must capture exactly 1 attach POST")
            if s2.get("attach_path") != want_attach_path:
                errors.append("negative_mutant_automount_true attach_path mismatch")
            if s2.get("attach_body") != {"server": srv_id, "automount": True}:
                errors.append(
                    "negative_mutant_automount_true must send automount:true (anti-vacuity)"
                )
            if s2.get("volume_delete_count") != 0:
                errors.append("negative_mutant_automount_true must have 0 volume deletes")

        s3 = scenarios.get("baseline_automount_omitted")
        if not isinstance(s3, dict):
            errors.append("missing scenario baseline_automount_omitted")
        else:
            if s3.get("attach_request_count") != 1:
                errors.append("baseline_automount_omitted must capture exactly 1 attach POST")
            if s3.get("attach_body") != {"server": srv_id}:
                errors.append("baseline_automount_omitted attach_body must match automount=false")
            if s3.get("volume_delete_count") != 0:
                errors.append("baseline_automount_omitted must have 0 volume deletes")

        s4 = scenarios.get("phase_f_attachment_destroy")
        if not isinstance(s4, dict):
            errors.append("missing scenario phase_f_attachment_destroy")
        else:
            if s4.get("detach_request_count") != 1:
                errors.append("phase_f_attachment_destroy must capture exactly 1 detach POST")
            if s4.get("detach_path") != want_detach_path:
                errors.append("phase_f_attachment_destroy detach_path mismatch")
            if s4.get("volume_delete_count") != 0:
                errors.append("phase_f_attachment_destroy must have 0 volume deletes")

    serialized = json.dumps(report, sort_keys=True)
    if "Bearer " in serialized or SYNTHETIC_TOKEN in serialized:
        errors.append("report leaked authorization bearer or synthetic token")
    if re.search(r'"authorization"\s*:', serialized, re.IGNORECASE):
        errors.append("report leaked authorization header")

    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="AC2 Layer 1 deterministic loopback HCLOUD_ENDPOINT wire-capture proof."
    )
    parser.add_argument(
        "--repo-root",
        default=str(pathlib.Path(__file__).resolve().parent.parent),
        help="Path to repository root containing apps/web-platform/infra/.terraform.lock.hcl",
    )
    parser.add_argument(
        "--output-json",
        default="",
        help="Optional path to write soleur.ac2_provider_wire_proof.v1 JSON report",
    )
    parser.add_argument(
        "--grade-report",
        default="",
        help="Validate an existing soleur.ac2_provider_wire_proof.v1 JSON report fail-closed",
    )
    args = parser.parse_args(argv)

    if args.grade_report:
        report_path = pathlib.Path(args.grade_report)
        try:
            report = json.loads(report_path.read_text(encoding="utf-8"))
        except Exception as exc:  # noqa: BLE001
            print(f"VERDICT=FAIL reason=invalid_json detail={exc}", file=sys.stderr)
            return 1
        errors = grade_wire_proof(report)
        if errors:
            for err in errors:
                print(f"ERROR: {err}", file=sys.stderr)
            print(f"VERDICT=FAIL errors={len(errors)}")
            return 1
        ver = report["lockfile_pin"]["version"]
        print(f"VERDICT=PASS mode=grade provider_version={ver}")
        return 0

    report = run_wire_proof(pathlib.Path(args.repo_root).resolve())
    if args.output_json:
        out_path = pathlib.Path(args.output_json)
        out_path.write_text(
            json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8"
        )
    if report["verdict"] != "PASS":
        for err in report.get("errors", []):
            print(f"ERROR: {err}", file=sys.stderr)
        print("VERDICT=FAIL")
        return 1

    print(
        f"VERDICT=PASS mode=capture provider_version={report['lockfile_pin']['version']} "
        f"provider_binary_sha256={report['provider_binary_sha256']}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
