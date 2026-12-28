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
import shutil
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
MAX_POST_BODY_BYTES = 1_048_576
HASH_RE = re.compile(r"^(?:h1|zh):[A-Za-z0-9+/=_-]+$")
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
SEMVER_RE = re.compile(r"^\d+\.\d+\.\d+$")


def _strip_hash_comments(text: str) -> str:
    """Drop whole-line '#' comments while preserving line count and structure."""
    return "\n".join(
        "" if re.match(r"^\s*#", line) else line for line in text.splitlines()
    )


def _strict_json_loads(raw: str) -> Any:
    """Parse JSON rejecting duplicate object keys and non-finite numeric constants."""

    def _no_dupes(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
        out: dict[str, Any] = {}
        for k, v in pairs:
            if k in out:
                raise ValueError(f"duplicate JSON key: {k!r}")
            out[k] = v
        return out

    def _reject_constant(token: str) -> Any:
        raise ValueError(f"non-finite JSON constant: {token!r}")

    return json.loads(
        raw, object_pairs_hook=_no_dupes, parse_constant=_reject_constant
    )


def parse_hcloud_lockfile_block(lockfile_path: pathlib.Path) -> dict[str, Any]:
    """Extract the verbatim hetznercloud/hcloud provider block, version, and hashes."""
    if not lockfile_path.is_file():
        raise RuntimeError(f"Terraform lockfile missing: {lockfile_path}")
    raw_text = lockfile_path.read_text(encoding="utf-8")
    uncommented = _strip_hash_comments(raw_text)
    pattern = re.compile(
        r'^[ \t]*(provider\s+"registry\.terraform\.io/hetznercloud/hcloud"\s*\{.*?\n[ \t]*\})',
        re.DOTALL | re.MULTILINE,
    )
    match = pattern.search(uncommented)
    if not match:
        raise RuntimeError(
            f"Provider block {EXPECTED_PROVIDER} not found in {lockfile_path}"
        )
    block = match.group(1)
    ver_m = re.search(r'^\s*version\s*=\s*"([^"]+)"', block, re.MULTILINE)
    if not ver_m or not SEMVER_RE.fullmatch(ver_m.group(1).strip()):
        raise RuntimeError("Missing or invalid semver version in hcloud lockfile block")
    version = ver_m.group(1).strip()

    cons_m = re.search(r'^\s*constraints\s*=\s*"([^"]+)"', block, re.MULTILINE)
    constraints = cons_m.group(1).strip() if cons_m else ""

    hashes_m = re.search(r"hashes\s*=\s*\[(.*?)\]", block, re.DOTALL)
    if not hashes_m:
        raise RuntimeError("Missing hashes array in hcloud lockfile block")
    hashes = re.findall(r'"((?:h1|zh):[^"]+)"', hashes_m.group(1))
    if not hashes or not all(HASH_RE.fullmatch(h) for h in hashes):
        raise RuntimeError("No valid h1:/zh: hashes parsed from hcloud lockfile block")

    return {
        "provider": EXPECTED_PROVIDER,
        "version": version,
        "constraints": constraints,
        "hashes": hashes,
        "verbatim_block": block + "\n",
    }


def _extract_shell_function_body(script_text: str, func_name: str) -> str:
    """Extract the body of a top-level POSIX/bash function anchored at column 0."""
    lines = script_text.splitlines()
    start_re = re.compile(rf"^{re.escape(func_name)}\s*\(\)\s*[\{{(]\s*$")
    start_idx: int | None = None
    close_ch = "}"
    for i, line in enumerate(lines):
        if start_re.match(line):
            start_idx = i + 1
            close_ch = ")" if line.rstrip().endswith("(") else "}"
            break
    if start_idx is None:
        return ""
    body_lines: list[str] = []
    for line in lines[start_idx:]:
        if line == close_ch:
            break
        body_lines.append(line)
    return "\n".join(body_lines)


def _extract_hcl_block(hcl_text: str, header_re: str) -> str | None:
    """Extract the balanced-brace body of a top-level HCL block."""
    match = re.search(header_re, hcl_text, re.MULTILINE)
    if not match:
        return None
    depth = 1
    idx = match.end()
    n = len(hcl_text)
    in_str = False
    escape = False
    while idx < n and depth > 0:
        ch = hcl_text[idx]
        if in_str:
            if escape:
                escape = False
            elif ch == "\\":
                escape = True
            elif ch == '"':
                in_str = False
        else:
            if ch == '"':
                in_str = True
            elif ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    return hcl_text[match.end() : idx]
        idx += 1
    return None


def run_repo_cross_checks(repo_root: pathlib.Path) -> dict[str, bool]:
    """Verify static repository contracts match the wire-capture target shape."""
    luks_tf = repo_root / "apps" / "web-platform" / "infra" / "workspaces-luks.tf"
    replace_gate = repo_root / "tests" / "scripts" / "lib" / "web-host-replace-gate.sh"

    luks_text = (
        _strip_hash_comments(luks_tf.read_text(encoding="utf-8"))
        if luks_tf.is_file()
        else ""
    )
    attach_body = _extract_hcl_block(
        luks_text,
        r'^[ \t]*resource\s+"hcloud_volume_attachment"\s+"workspaces_luks"\s*\{',
    )
    attachment_present = attach_body is not None
    prevent_destroy = bool(
        attachment_present
        and re.search(r"^\s*prevent_destroy\s*=\s*true\b", attach_body, re.MULTILINE)
    )
    no_automount_true = bool(
        attachment_present
        and not re.search(r"^\s*automount\s*=\s*true\b", attach_body, re.MULTILINE)
    )

    gate_raw = (
        replace_gate.read_text(encoding="utf-8") if replace_gate.is_file() else ""
    )
    phase_r_body = _strip_hash_comments(
        _extract_shell_function_body(gate_raw, "web1_replace_gate_phase_r")
    )
    phase_r_enforces_false = bool(
        phase_r_body
        and re.search(r"\.change\.after\.automount\s*==\s*false\b", phase_r_body)
        and not re.search(r"\.change\.after\.automount\s*==\s*true\b", phase_r_body)
    )

    return {
        "workspaces_luks_attachment_present": attachment_present,
        "workspaces_luks_prevent_destroy": prevent_destroy,
        "workspaces_luks_no_automount_true": no_automount_true,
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

    def snapshot_requests(self) -> list[dict[str, Any]]:
        with self.lock:
            return list(self.requests)


class _ThreadingHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def _start_loopback_hcloud(
    state: _MockHcloudState,
) -> tuple[_ThreadingHTTPServer, threading.Thread, str]:
    expected_auth = f"Bearer {SYNTHETIC_TOKEN}"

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

        def _check_auth(self) -> bool:
            if self.headers.get("Authorization") != expected_auth:
                self._send_json(
                    401, {"error": {"code": "unauthorized", "message": "invalid token"}}
                )
                return False
            return True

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
            if not self._check_auth():
                return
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
            if not self._check_auth():
                return
            try:
                length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                self._record("POST", "", None)
                self._send_json(
                    400,
                    {"error": {"code": "invalid_input", "message": "bad Content-Length"}},
                )
                return
            if length < 0 or length > MAX_POST_BODY_BYTES:
                self._record("POST", "", None)
                self._send_json(
                    400,
                    {"error": {"code": "invalid_input", "message": "Content-Length out of range"}},
                )
                return
            raw_body = (
                self.rfile.read(length).decode("utf-8", errors="replace")
                if length > 0
                else ""
            )
            try:
                parsed = _strict_json_loads(raw_body) if raw_body else None
            except ValueError:
                self._record("POST", raw_body, None)
                self._send_json(
                    400,
                    {"error": {"code": "invalid_input", "message": "malformed JSON body"}},
                )
                return
            self._record("POST", raw_body, parsed)

            attach_m = re.fullmatch(r"/v1/volumes/(\d+)/actions/attach", self.path)
            if attach_m:
                if (
                    not isinstance(parsed, dict)
                    or type(parsed.get("server")) is not int
                ):
                    self._send_json(
                        400,
                        {"error": {"code": "invalid_input", "message": "missing integer server"}},
                    )
                    return
                vid = int(attach_m.group(1))
                sid = parsed["server"]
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
            if not self._check_auth():
                return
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

        def do_PUT(self) -> None:  # noqa: N802
            if not self._check_auth():
                return
            self._record("PUT", "", None)
            self._send_json(
                405, {"error": {"code": "method_not_allowed", "message": "PUT not allowed"}}
            )

        def do_PATCH(self) -> None:  # noqa: N802
            if not self._check_auth():
                return
            self._record("PATCH", "", None)
            self._send_json(
                405, {"error": {"code": "method_not_allowed", "message": "PATCH not allowed"}}
            )

    server = _ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, thread, f"http://127.0.0.1:{port}/v1"


def _build_isolated_tf_env(endpoint: str) -> dict[str, str]:
    """Build a sanitized environment for isolated loopback Terraform execution."""
    env = os.environ.copy()
    for key in list(env.keys()):
        if (
            key in {"TF_CLI_CONFIG_FILE", "TF_DATA_DIR", "TF_WORKSPACE"}
            or key.startswith("TF_CLI_ARGS")
            or key.startswith("HCLOUD_")
        ):
            env.pop(key, None)

    for proxy_key in ("NO_PROXY", "no_proxy"):
        existing = [p.strip() for p in env.get(proxy_key, "").split(",") if p.strip()]
        for host in ("127.0.0.1", "localhost"):
            if host not in existing:
                existing.append(host)
        env[proxy_key] = ",".join(existing)

    env.update(
        {
            "HCLOUD_TOKEN": SYNTHETIC_TOKEN,
            "HCLOUD_ENDPOINT": endpoint,
            "TF_IN_AUTOMATION": "1",
            "CHECKPOINT_DISABLE": "1",
        }
    )
    default_cache = pathlib.Path.home() / ".terraform.d" / "plugin-cache"
    if not env.get("TF_PLUGIN_CACHE_DIR") and default_cache.is_dir():
        env["TF_PLUGIN_CACHE_DIR"] = str(default_cache)
    return env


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
        if isinstance(r, dict)
        and r.get("method") == "POST"
        and isinstance(r.get("path"), str)
        and r["path"].endswith("/actions/attach")
    ]
    detaches = [
        r
        for r in requests
        if isinstance(r, dict)
        and r.get("method") == "POST"
        and isinstance(r.get("path"), str)
        and r["path"].endswith("/actions/detach")
    ]
    vol_deletes = [
        r
        for r in requests
        if isinstance(r, dict)
        and r.get("method") == "DELETE"
        and isinstance(r.get("path"), str)
        and r["path"].startswith("/v1/volumes/")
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
    if shutil.which("terraform") is None:
        raise RuntimeError(
            "terraform binary not found on PATH; run on a terraform-equipped host/job"
        )
    lockfile_path = repo_root / "apps" / "web-platform" / "infra" / ".terraform.lock.hcl"
    lock_info = parse_hcloud_lockfile_block(lockfile_path)
    cross_checks = run_repo_cross_checks(repo_root)

    state = _MockHcloudState(SYNTHETIC_VOLUME_ID, SYNTHETIC_SERVER_ID)
    server, _thread, endpoint = _start_loopback_hcloud(state)
    try:
        with tempfile.TemporaryDirectory(prefix="soleur-ac2-wire-") as tmp:
            root = pathlib.Path(tmp)
            base_env = _build_isolated_tf_env(endpoint)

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
                state.snapshot_requests()
            )

            # Scenario 4: Phase F destroy directly on Scenario 1's state
            state.reset_capture(attached_server_id=SYNTHETIC_SERVER_ID)
            _run_tf(
                ["destroy", "-input=false", "-auto-approve", "-no-color"],
                s1_dir,
                base_env,
            )
            scenarios["phase_f_attachment_destroy"] = _summarize_scenario(
                state.snapshot_requests()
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
                state.snapshot_requests()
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
                state.snapshot_requests()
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


def _check_scenario_transcript(
    name: str, scenario: dict[str, Any], errors: list[str]
) -> None:
    """Cross-check summary fields against captured_requests and raw_body."""
    reqs = scenario.get("captured_requests")
    if not isinstance(reqs, list) or len(reqs) == 0:
        errors.append(f"{name}.captured_requests must be a non-empty list")
        return
    recomputed = _summarize_scenario(reqs)
    for field in (
        "attach_request_count",
        "attach_path",
        "attach_raw_body",
        "attach_body",
        "detach_request_count",
        "detach_path",
        "volume_delete_count",
    ):
        if scenario.get(field) != recomputed.get(field):
            errors.append(
                f"{name}.{field} disagrees with captured_requests transcript"
            )
    raw_body = scenario.get("attach_raw_body")
    attach_cnt = scenario.get("attach_request_count")
    if type(attach_cnt) is int and attach_cnt > 0:
        if not isinstance(raw_body, str) or not raw_body:
            errors.append(f"{name}.attach_raw_body must be a non-empty JSON string")
        else:
            try:
                parsed_raw = _strict_json_loads(raw_body)
            except ValueError as exc:
                errors.append(f"{name}.attach_raw_body is invalid JSON: {exc}")
            else:
                if json.dumps(parsed_raw, sort_keys=True) != json.dumps(
                    scenario.get("attach_body"), sort_keys=True
                ):
                    errors.append(
                        f"{name}.attach_raw_body does not parse to attach_body"
                    )


def grade_wire_proof(report: dict[str, Any]) -> list[str]:
    """Fail-closed validation of a soleur.ac2_provider_wire_proof.v1 report."""
    errors: list[str] = []

    if not isinstance(report, dict):
        return ["report root must be a JSON object"]

    if report.get("schema_version") != SCHEMA_VERSION:
        errors.append(f"unexpected schema_version: {report.get('schema_version')!r}")
    if report.get("verdict") != "PASS":
        errors.append(f"verdict must be PASS, got {report.get('verdict')!r}")
    if report.get("errors"):
        errors.append("PASS report must not carry non-empty errors")
    if report.get("endpoint_host") != "127.0.0.1":
        errors.append(
            f"endpoint_host must be 127.0.0.1, got {report.get('endpoint_host')!r}"
        )

    vol_id = report.get("synthetic_volume_id")
    srv_id = report.get("synthetic_server_id")
    if type(vol_id) is not int or vol_id != SYNTHETIC_VOLUME_ID:
        errors.append(
            f"synthetic_volume_id must equal {SYNTHETIC_VOLUME_ID}, got {vol_id!r}"
        )
    if type(srv_id) is not int or srv_id != SYNTHETIC_SERVER_ID:
        errors.append(
            f"synthetic_server_id must equal {SYNTHETIC_SERVER_ID}, got {srv_id!r}"
        )

    lock = report.get("lockfile_pin")
    if not isinstance(lock, dict):
        errors.append("lockfile_pin must be an object")
    else:
        if lock.get("provider") != EXPECTED_PROVIDER:
            errors.append(f"unexpected provider: {lock.get('provider')!r}")
        if not isinstance(lock.get("version"), str) or not SEMVER_RE.fullmatch(
            lock["version"]
        ):
            errors.append(f"invalid lockfile version: {lock.get('version')!r}")
        hashes = lock.get("hashes")
        if (
            not isinstance(hashes, list)
            or len(hashes) == 0
            or not all(isinstance(h, str) and HASH_RE.fullmatch(h) for h in hashes)
        ):
            errors.append(
                "lockfile_pin.hashes must be a non-empty list of valid h1:/zh: hashes"
            )

    sha = report.get("provider_binary_sha256")
    if not isinstance(sha, str) or not SHA256_RE.fullmatch(sha):
        errors.append(
            f"provider_binary_sha256 must be 64 lowercase hex chars, got {sha!r}"
        )

    rc = report.get("repo_cross_checks")
    if not isinstance(rc, dict):
        errors.append("repo_cross_checks must be an object")
    else:
        for key in (
            "workspaces_luks_attachment_present",
            "workspaces_luks_prevent_destroy",
            "workspaces_luks_no_automount_true",
            "phase_r_gate_enforces_automount_false",
        ):
            if rc.get(key) is not True:
                errors.append(f"repo_cross_checks.{key} must be true")

    scenarios = report.get("scenarios")
    if not isinstance(scenarios, dict):
        errors.append("scenarios must be an object")
    else:
        want_attach_path = f"/v1/volumes/{SYNTHETIC_VOLUME_ID}/actions/attach"
        want_detach_path = f"/v1/volumes/{SYNTHETIC_VOLUME_ID}/actions/detach"

        s1 = scenarios.get("phase_r_automount_false")
        if not isinstance(s1, dict):
            errors.append("missing scenario phase_r_automount_false")
        else:
            _check_scenario_transcript("phase_r_automount_false", s1, errors)
            if s1.get("attach_request_count") != 1:
                errors.append("phase_r_automount_false must capture exactly 1 attach POST")
            if s1.get("detach_request_count") != 0:
                errors.append("phase_r_automount_false must have 0 detach POSTs")
            if s1.get("attach_path") != want_attach_path:
                errors.append("phase_r_automount_false attach_path mismatch")
            body = s1.get("attach_body")
            if (
                not isinstance(body, dict)
                or list(body.keys()) != ["server"]
                or type(body.get("server")) is not int
                or body["server"] != SYNTHETIC_SERVER_ID
            ):
                errors.append(
                    f"phase_r_automount_false attach_body must be {{server:{SYNTHETIC_SERVER_ID}}}, got {body!r}"
                )
            if s1.get("volume_delete_count") != 0:
                errors.append("phase_r_automount_false must have 0 volume deletes")

        s2 = scenarios.get("negative_mutant_automount_true")
        if not isinstance(s2, dict):
            errors.append("missing scenario negative_mutant_automount_true")
        else:
            _check_scenario_transcript("negative_mutant_automount_true", s2, errors)
            if s2.get("attach_request_count") != 1:
                errors.append(
                    "negative_mutant_automount_true must capture exactly 1 attach POST"
                )
            if s2.get("detach_request_count") != 0:
                errors.append("negative_mutant_automount_true must have 0 detach POSTs")
            if s2.get("attach_path") != want_attach_path:
                errors.append("negative_mutant_automount_true attach_path mismatch")
            body2 = s2.get("attach_body")
            if (
                not isinstance(body2, dict)
                or set(body2.keys()) != {"server", "automount"}
                or type(body2.get("server")) is not int
                or body2["server"] != SYNTHETIC_SERVER_ID
                or type(body2.get("automount")) is not bool
                or body2["automount"] is not True
            ):
                errors.append(
                    "negative_mutant_automount_true must send boolean automount:true (anti-vacuity)"
                )
            if s2.get("volume_delete_count") != 0:
                errors.append("negative_mutant_automount_true must have 0 volume deletes")

        s3 = scenarios.get("baseline_automount_omitted")
        if not isinstance(s3, dict):
            errors.append("missing scenario baseline_automount_omitted")
        else:
            _check_scenario_transcript("baseline_automount_omitted", s3, errors)
            if s3.get("attach_request_count") != 1:
                errors.append("baseline_automount_omitted must capture exactly 1 attach POST")
            if s3.get("detach_request_count") != 0:
                errors.append("baseline_automount_omitted must have 0 detach POSTs")
            if s3.get("attach_path") != want_attach_path:
                errors.append("baseline_automount_omitted attach_path mismatch")
            body3 = s3.get("attach_body")
            if (
                not isinstance(body3, dict)
                or list(body3.keys()) != ["server"]
                or type(body3.get("server")) is not int
                or body3["server"] != SYNTHETIC_SERVER_ID
            ):
                errors.append(
                    "baseline_automount_omitted attach_body must match automount=false"
                )
            if s3.get("volume_delete_count") != 0:
                errors.append("baseline_automount_omitted must have 0 volume deletes")

        s4 = scenarios.get("phase_f_attachment_destroy")
        if not isinstance(s4, dict):
            errors.append("missing scenario phase_f_attachment_destroy")
        else:
            _check_scenario_transcript("phase_f_attachment_destroy", s4, errors)
            if s4.get("attach_request_count") != 0:
                errors.append("phase_f_attachment_destroy must have 0 attach POSTs")
            if s4.get("detach_request_count") != 1:
                errors.append(
                    "phase_f_attachment_destroy must capture exactly 1 detach POST"
                )
            if s4.get("detach_path") != want_detach_path:
                errors.append("phase_f_attachment_destroy detach_path mismatch")
            if s4.get("volume_delete_count") != 0:
                errors.append("phase_f_attachment_destroy must have 0 volume deletes")

    serialized = json.dumps(report, sort_keys=True)
    if re.search(r"\bbearer\s+", serialized, re.IGNORECASE) or SYNTHETIC_TOKEN in serialized:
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
            report = _strict_json_loads(report_path.read_text(encoding="utf-8"))
        except Exception as exc:  # noqa: BLE001
            print(f"ERROR: invalid JSON report: {exc}", file=sys.stderr)
            print("VERDICT=FAIL reason=invalid_json")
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

    try:
        report = run_wire_proof(pathlib.Path(args.repo_root).resolve())
    except (RuntimeError, FileNotFoundError, subprocess.TimeoutExpired, OSError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        print("VERDICT=FAIL reason=execution_error")
        return 1

    if args.output_json:
        out_path = pathlib.Path(args.output_json)
        out_path.write_text(
            json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8"
        )
    if report["verdict"] != "PASS":
        for err in report.get("errors", []):
            print(f"ERROR: {err}", file=sys.stderr)
        print("VERDICT=FAIL reason=grade_failed")
        return 1

    print(
        f"VERDICT=PASS mode=capture provider_version={report['lockfile_pin']['version']} "
        f"provider_binary_sha256={report['provider_binary_sha256']}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
