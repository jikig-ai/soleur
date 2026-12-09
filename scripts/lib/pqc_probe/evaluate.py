#!/usr/bin/env python3
"""Zero-secret TLS 1.3 & SSH KEX post-quantum compliance probe evaluator (ADR-343 / #13768).

Stdlib-only. Reads `providers[]` and `soleur_endpoints[]` from
`scripts/encryption-posture-ledger.json`, executes TLS probes (OpenSSL 3.5+/4.x
or compiled Go >= 1.25 `tls_probe` binary) and pure-Python `SSH_MSG_KEXINIT`
probes (or loads hermetic fixture observations), and emits a monotonic ratchet
JSON report.

Exit codes:
  0  clean or upgrade (0 regressions, 0 probe-errors)
  1  regression (one or more active endpoints downgraded)
  2  probe-error (backend unavailable, timeout/cert/DNS/parse error, 0 targets, or CLI error)
"""

from __future__ import annotations

import argparse
import concurrent.futures
import json
import re
import socket
import struct
import subprocess
import sys
import time
from datetime import date, datetime, timezone
from pathlib import Path
from typing import Any

SAFE_HOST_RE = re.compile(r"^[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?$")
CTRL_RE = re.compile(r"[\x00-\x1f\x7f\u2028\u2029]")

TLS_RANKS = {"classical": 0, "X25519MLKEM768": 1}
SSH_RANKS = {
    "classical": 0,
    "sntrup761x25519-sha512@openssh.com": 1,
    "mlkem768x25519-sha256": 2,
}

OPENSSL_PROTO_RE = re.compile(r"^\s*Protocol\s*:\s*TLSv1\.3\s*$", re.MULTILINE)
OPENSSL_VERIFY_OK_RE = re.compile(r"^\s*Verify return code:\s*0\s*\(ok\)\s*$", re.MULTILINE)
OPENSSL_NEG_GROUP_RE = re.compile(r"^\s*Negotiated TLS1\.3 group:\s*(\S+)", re.MULTILINE)
OPENSSL_TEMP_KEY_RE = re.compile(r"^\s*(?:Server|Peer) Temp Key:\s*([^,\r\n]+)", re.MULTILINE)

CLASSICAL_OPENSSL_GROUPS = frozenset(
    {
        "x25519",
        "x448",
        "ecdh",
        "p-256",
        "p-384",
        "p-521",
        "prime256v1",
        "secp256r1",
        "secp384r1",
        "secp521r1",
    }
)


def scrub_text(value: Any, max_len: int = 200) -> str:
    """Neutralize control chars, Unicode line separators, and GitHub Actions :: commands."""
    s = "" if value is None else str(value)
    s = CTRL_RE.sub(" ", s).strip()
    s = s.replace("::", ": :")
    if len(s) > max_len:
        s = s[:max_len]
    return s


def validate_host_port(host: str, port: int) -> str | None:
    if not isinstance(host, str) or not SAFE_HOST_RE.fullmatch(host):
        return "invalid_host"
    if not isinstance(port, int) or isinstance(port, bool) or not (1 <= port <= 65535):
        return "invalid_port"
    return None


def parse_openssl_output(stdout: str, stderr: str, returncode: int) -> dict[str, Any]:
    """Strict parser for `openssl s_client -tls1_3 ...` stdout/stderr. Fails closed."""
    combined = (stdout or "") + "\n" + (stderr or "")
    if returncode != 0:
        low = combined.lower()
        if "verify error" in low or "certificate verify failed" in low or "self-signed" in low:
            cause = "cert_verify_error"
        elif "protocol version" in low or "unsupported protocol" in low or "wrong version" in low:
            cause = "tls_version_downgrade"
        elif "name or service not known" in low or "nodename nor servname" in low or "temporary failure in name resolution" in low:
            cause = "dns_error"
        else:
            cause = "tls_handshake_error"
        return {
            "status": "error",
            "cause": cause,
            "error": scrub_text(f"openssl rc={returncode}: {stderr or stdout}"),
        }

    if not OPENSSL_VERIFY_OK_RE.search(combined):
        return {
            "status": "error",
            "cause": "cert_verify_error",
            "error": scrub_text("missing Verify return code: 0 (ok)"),
        }
    if not OPENSSL_PROTO_RE.search(combined):
        return {
            "status": "error",
            "cause": "tls_version_downgrade",
            "error": scrub_text("missing Protocol: TLSv1.3"),
        }

    raw_group = ""
    m_neg = OPENSSL_NEG_GROUP_RE.search(combined)
    if m_neg:
        raw_group = m_neg.group(1).strip()
    else:
        m_tmp = OPENSSL_TEMP_KEY_RE.search(combined)
        if m_tmp:
            raw_group = m_tmp.group(1).strip()

    if not raw_group:
        return {
            "status": "error",
            "cause": "unparseable_openssl_output",
            "error": "missing TLS 1.3 negotiated group / temp key line",
        }

    norm = raw_group.lower()
    if norm == "x25519mlkem768":
        return {
            "status": "ok",
            "tls_version": "TLSv1.3",
            "observed_group": "X25519MLKEM768",
            "raw_group": scrub_text(raw_group),
        }
    if norm in CLASSICAL_OPENSSL_GROUPS:
        return {
            "status": "ok",
            "tls_version": "TLSv1.3",
            "observed_group": "classical",
            "raw_group": scrub_text(raw_group),
        }
    return {
        "status": "error",
        "cause": "unparseable_openssl_output",
        "raw_group": scrub_text(raw_group),
        "error": scrub_text(f"unrecognized TLS 1.3 group '{raw_group}'"),
    }


def probe_tls_openssl(host: str, port: int, timeout: int) -> dict[str, Any]:
    err = validate_host_port(host, port)
    if err:
        return {"status": "error", "backend": "openssl", "cause": err, "error": err}
    cmd = [
        "openssl",
        "s_client",
        "-tls1_3",
        "-groups",
        "X25519MLKEM768:X25519:P-256",
        "-connect",
        f"{host}:{port}",
        "-servername",
        host,
        "-verify_hostname",
        host,
        "-verify_return_error",
    ]
    try:
        proc = subprocess.run(
            cmd,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return {
            "status": "error",
            "backend": "openssl",
            "cause": "timeout",
            "error": f"openssl handshake timed out after {timeout}s",
        }
    except OSError as exc:
        return {
            "status": "error",
            "backend": "openssl",
            "cause": "backend_exec_error",
            "error": scrub_text(exc),
        }
    parsed = parse_openssl_output(proc.stdout, proc.stderr, proc.returncode)
    parsed["backend"] = "openssl"
    return parsed


def probe_tls_go(host: str, port: int, timeout: int, go_bin: str) -> dict[str, Any]:
    err = validate_host_port(host, port)
    if err:
        return {"status": "error", "backend": "go", "cause": err, "error": err}
    cmd = [go_bin, "-host", host, "-port", str(port), "-timeout", str(timeout)]
    try:
        proc = subprocess.run(
            cmd,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=timeout + 5,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return {
            "status": "error",
            "backend": "go",
            "cause": "timeout",
            "error": f"go tls_probe timed out after {timeout}s",
        }
    except OSError as exc:
        return {
            "status": "error",
            "backend": "go",
            "cause": "backend_exec_error",
            "error": scrub_text(exc),
        }
    if proc.returncode != 0:
        return {
            "status": "error",
            "backend": "go",
            "cause": "go_backend_error",
            "error": scrub_text(f"tls_probe rc={proc.returncode}: {proc.stderr or proc.stdout}"),
        }
    try:
        data = json.loads(proc.stdout)
    except json.JSONDecodeError as exc:
        return {
            "status": "error",
            "backend": "go",
            "cause": "go_backend_error",
            "error": scrub_text(f"invalid tls_probe json: {exc}"),
        }
    if not isinstance(data, dict) or data.get("status") not in {"ok", "error"}:
        return {
            "status": "error",
            "backend": "go",
            "cause": "go_backend_error",
            "error": "malformed tls_probe response shape",
        }
    out = {
        "status": data["status"],
        "backend": "go",
        "tls_version": scrub_text(data.get("tls_version", "")),
        "observed_group": scrub_text(data.get("observed_group", "")),
        "raw_group": scrub_text(data.get("raw_group", "")),
        "cause": scrub_text(data.get("cause", "")),
        "error": scrub_text(data.get("error", "")),
    }
    if out["status"] == "ok" and out["observed_group"] not in TLS_RANKS:
        return {
            "status": "error",
            "backend": "go",
            "cause": "unknown_curve_id",
            "error": scrub_text(f"unexpected observed_group '{out['observed_group']}'"),
        }
    return out


def parse_ssh_kexinit_packet(packet_length: int, padding_length: int, body: bytes) -> dict[str, Any]:
    """Strictly parse an RFC 4253 binary packet containing SSH_MSG_KEXINIT (code 20)."""
    if not (2 <= packet_length <= 65536):
        return {
            "status": "error",
            "cause": "ssh_kexinit_error",
            "error": f"packet_length {packet_length} outside bounds 2..65536",
        }
    if padding_length >= packet_length - 1:
        return {
            "status": "error",
            "cause": "ssh_kexinit_error",
            "error": f"padding_length {padding_length} >= packet_length - 1 ({packet_length - 1})",
        }
    if len(body) != packet_length - 1:
        return {
            "status": "error",
            "cause": "ssh_kexinit_error",
            "error": f"truncated SSH packet body ({len(body)} != {packet_length - 1})",
        }
    payload_len = packet_length - 1 - padding_length
    payload = body[:payload_len]
    if len(payload) < 21:
        return {
            "status": "error",
            "cause": "ssh_kexinit_error",
            "error": f"SSH payload too short ({len(payload)} < 21)",
        }
    if payload[0] != 20:
        return {
            "status": "error",
            "cause": "ssh_kexinit_error",
            "error": f"expected SSH_MSG_KEXINIT (20), got msg_code={payload[0]}",
        }
    kex_len = struct.unpack("!I", payload[17:21])[0]
    if 21 + kex_len > len(payload):
        return {
            "status": "error",
            "cause": "ssh_kexinit_error",
            "error": f"kex_algorithms length {kex_len} exceeds payload ({len(payload) - 21})",
        }
    kex_raw = payload[21 : 21 + kex_len].decode("ascii", errors="replace")
    algos = [a.strip() for a in kex_raw.split(",") if a.strip()]
    if not algos:
        return {
            "status": "error",
            "cause": "ssh_kexinit_error",
            "error": "empty kex_algorithms list in SSH_MSG_KEXINIT",
        }
    if "mlkem768x25519-sha256" in algos:
        obs = "mlkem768x25519-sha256"
    elif "sntrup761x25519-sha512@openssh.com" in algos:
        obs = "sntrup761x25519-sha512@openssh.com"
    else:
        obs = "classical"
    return {
        "status": "ok",
        "observed_group": obs,
        "raw_group": scrub_text(algos[0]),
        "kex_algorithms": [scrub_text(a, 80) for a in algos[:20]],
    }


def _recv_exact(sock: socket.socket, n: int, deadline: float) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError("overall SSH probe deadline exceeded")
        sock.settimeout(remaining)
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise EOFError("unexpected EOF reading SSH packet")
        buf.extend(chunk)
    return bytes(buf)


def probe_ssh_kex(host: str, port: int, timeout: int) -> dict[str, Any]:
    """Read server banner + SSH_MSG_KEXINIT via pure Python stdlib sockets."""
    err = validate_host_port(host, port)
    if err:
        return {"status": "error", "backend": "python-ssh", "cause": err, "error": err}
    deadline = time.monotonic() + float(timeout)
    try:
        remaining = max(0.1, deadline - time.monotonic())
        with socket.create_connection((host, port), timeout=remaining) as sock:
            sock.settimeout(max(0.1, deadline - time.monotonic()))
            sock.sendall(b"SSH-2.0-soleur_pqc_probe\r\n")

            # Bounded pre-banner scan (RFC 4253 §4.2: <= 32 lines, <= 4096 bytes)
            banner = ""
            total_read = 0
            lines_seen = 0
            line_buf = bytearray()
            while lines_seen < 32 and total_read < 4096:
                rem = deadline - time.monotonic()
                if rem <= 0:
                    raise TimeoutError("overall SSH banner deadline exceeded")
                sock.settimeout(rem)
                ch = sock.recv(1)
                if not ch:
                    raise EOFError("unexpected EOF reading SSH banner")
                total_read += 1
                line_buf.extend(ch)
                if ch == b"\n":
                    lines_seen += 1
                    line_txt = line_buf.decode("ascii", errors="replace").strip()
                    line_buf.clear()
                    if line_txt.startswith("SSH-2.0-"):
                        banner = scrub_text(line_txt)
                        break
            if not banner:
                return {
                    "status": "error",
                    "backend": "python-ssh",
                    "cause": "ssh_kexinit_error",
                    "error": "no SSH-2.0 banner within 32 lines / 4 KiB",
                }

            hdr = _recv_exact(sock, 5, deadline)
            packet_length, padding_length = struct.unpack("!IB", hdr)
            if not (2 <= packet_length <= 65536):
                return {
                    "status": "error",
                    "backend": "python-ssh",
                    "banner": banner,
                    "cause": "ssh_kexinit_error",
                    "error": f"packet_length {packet_length} outside bounds 2..65536",
                }
            body = _recv_exact(sock, packet_length - 1, deadline)
            parsed = parse_ssh_kexinit_packet(packet_length, padding_length, body)
            parsed["backend"] = "python-ssh"
            parsed["banner"] = banner
            return parsed
    except (TimeoutError, socket.timeout):
        return {
            "status": "error",
            "backend": "python-ssh",
            "cause": "timeout",
            "error": f"SSH KEXINIT probe timed out after {timeout}s",
        }
    except socket.gaierror as exc:
        return {
            "status": "error",
            "backend": "python-ssh",
            "cause": "dns_error",
            "error": scrub_text(exc),
        }
    except (OSError, EOFError) as exc:
        return {
            "status": "error",
            "backend": "python-ssh",
            "cause": "ssh_kexinit_error",
            "error": scrub_text(exc),
        }


def check_not_yet_deployed_dns(host: str, port: int) -> tuple[str, str]:
    """Return ('nxdomain'|'resolved'|'dns_error', detail)."""
    try:
        socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
        return "resolved", ""
    except socket.gaierror as exc:
        nx_codes = {getattr(socket, "EAI_NONAME", -2), getattr(socket, "EAI_NODATA", -5)}
        if exc.errno in nx_codes:
            return "nxdomain", scrub_text(exc)
        return "dns_error", scrub_text(exc)


def collect_targets(ledger: dict[str, Any]) -> list[dict[str, Any]]:
    targets: list[dict[str, Any]] = []
    for ep in ledger.get("soleur_endpoints") or []:
        proto = ep["protocol"]
        port = ep.get("port", 443 if proto == "tls" else 22)
        targets.append(
            {
                "source": "soleur_endpoint",
                "provider": "Soleur",
                "tier": "soleur",
                "procurement_status": "active",
                "probe_status": ep["probe_status"],
                "protocol": proto,
                "host": ep["host"],
                "port": port,
                "expected_kex_group": ep["expected_kex_group"],
                "tracking_issue": ep.get("tracking_issue", ""),
            }
        )
    for prov in ledger.get("providers") or []:
        proc = prov.get("procurement_status", "probe-only" if prov.get("tier") == "tier-2" else "active")
        for ep in prov.get("tls_endpoints") or []:
            targets.append(
                {
                    "source": "provider",
                    "provider": prov["provider"],
                    "tier": prov["tier"],
                    "procurement_status": proc,
                    "probe_status": "active",
                    "protocol": "tls",
                    "host": ep["host"],
                    "port": ep.get("port", 443),
                    "expected_kex_group": ep["expected_kex_group"],
                    "dpa_status": prov.get("dpa_status", ""),
                }
            )
        for ep in prov.get("ssh_endpoints") or []:
            targets.append(
                {
                    "source": "provider",
                    "provider": prov["provider"],
                    "tier": prov["tier"],
                    "procurement_status": proc,
                    "probe_status": "active",
                    "protocol": "ssh",
                    "host": ep["host"],
                    "port": ep.get("port", 22),
                    "expected_kex_group": ep["expected_kex_group"],
                    "dpa_status": prov.get("dpa_status", ""),
                }
            )
    return targets


def _fixture_key(target: dict[str, Any]) -> str:
    return f"{target['protocol']}://{target['host']}:{target['port']}"


def evaluate_target(
    target: dict[str, Any],
    *,
    backend: str,
    go_bin: str,
    timeout: int,
    fixture_map: dict[str, Any] | None,
) -> dict[str, Any]:
    host = target["host"]
    port = target["port"]
    proto = target["protocol"]
    expected = target["expected_kex_group"]
    probe_status = target["probe_status"]
    is_blocked = target["procurement_status"] == "blocked"
    is_fixture = backend == "fixture"
    ranks = TLS_RANKS if proto == "tls" else SSH_RANKS

    def _run_once() -> dict[str, Any]:
        if is_fixture:
            assert fixture_map is not None
            key = _fixture_key(target)
            raw = fixture_map.get(key) or fixture_map.get(host)
            if not isinstance(raw, dict):
                return {
                    "status": "error",
                    "backend": "fixture",
                    "cause": "fixture_missing",
                    "error": f"no fixture entry for {key}",
                }
            # Allow fixture entries to supply raw openssl stdout or SSH packet hex for parser testing
            if "openssl_stdout" in raw:
                res = parse_openssl_output(
                    raw.get("openssl_stdout", ""),
                    raw.get("openssl_stderr", ""),
                    int(raw.get("openssl_rc", 0)),
                )
                res["backend"] = "fixture-openssl"
                return res
            if "ssh_packet_hex" in raw:
                pkt = bytes.fromhex(raw["ssh_packet_hex"])
                if len(pkt) < 5:
                    return {
                        "status": "error",
                        "backend": "fixture-ssh",
                        "cause": "ssh_kexinit_error",
                        "error": "packet shorter than 5-byte header",
                    }
                plen, padlen = struct.unpack("!IB", pkt[:5])
                res = parse_ssh_kexinit_packet(plen, padlen, pkt[5:])
                res["backend"] = "fixture-ssh"
                if "banner" in raw:
                    res["banner"] = scrub_text(raw["banner"])
                return res
            out = dict(raw)
            out.setdefault("backend", "fixture")
            for k in ("banner", "raw_group", "error", "cause", "observed_group"):
                if k in out:
                    out[k] = scrub_text(out[k])
            return out
        if proto == "ssh":
            return probe_ssh_kex(host, port, timeout)
        if backend == "openssl":
            return probe_tls_openssl(host, port, timeout)
        if backend == "go":
            return probe_tls_go(host, port, timeout, go_bin)
        return {
            "status": "error",
            "backend": backend,
            "cause": "no_pqc_tls_backend",
            "error": f"unsupported backend '{backend}'",
        }

    # Handle not-yet-deployed endpoints first
    newly_live = False
    if probe_status == "not-yet-deployed":
        if is_fixture:
            assert fixture_map is not None
            raw_nyd = fixture_map.get(_fixture_key(target)) or fixture_map.get(host) or {}
            dns_state = raw_nyd.get("dns_state", "nxdomain")
            dns_detail = scrub_text(raw_nyd.get("dns_detail", ""))
        else:
            dns_state, dns_detail = check_not_yet_deployed_dns(host, port)
        if dns_state == "nxdomain":
            return {
                **target,
                "host": scrub_text(host),
                "backend": "dns",
                "outcome": "not-yet-deployed-confirmed",
                "newly_live": False,
                "informational": is_blocked,
                "observed_group": "",
                "raw_group": "",
                "cause": "",
                "error": "",
            }
        if dns_state != "resolved":
            return {
                **target,
                "host": scrub_text(host),
                "backend": "dns",
                "outcome": "informational" if is_blocked else "probe-error",
                "newly_live": False,
                "informational": is_blocked,
                "observed_group": "",
                "raw_group": "",
                "cause": "dns_error",
                "error": dns_detail or "transient DNS failure",
            }
        newly_live = True

    # Run probe with bounded retries (live mode only)
    max_err_retries = 0 if is_fixture else 2
    obs = _run_once()
    for attempt in range(max_err_retries):
        if obs.get("status") == "ok":
            break
        time.sleep(2 * (attempt + 1))
        obs = _run_once()

    def _classify(res: dict[str, Any]) -> str:
        if res.get("status") != "ok":
            return "probe-error"
        og = res.get("observed_group", "")
        if og not in ranks or expected not in ranks:
            return "probe-error"
        if ranks[og] < ranks[expected]:
            return "regression"
        if ranks[og] > ranks[expected]:
            return "upgrade"
        return "clean"

    cls = _classify(obs)
    # 1 confirmation retry on unexpected live regression
    if cls == "regression" and not is_fixture:
        time.sleep(2)
        obs2 = _run_once()
        cls2 = _classify(obs2)
        obs, cls = obs2, cls2

    if newly_live and cls in {"clean", "upgrade"}:
        cls = "newly-live"

    effective_outcome = "informational" if is_blocked else cls
    return {
        **target,
        "host": scrub_text(host),
        "backend": scrub_text(obs.get("backend", backend)),
        "outcome": effective_outcome,
        "raw_outcome": cls,
        "newly_live": newly_live,
        "informational": is_blocked,
        "observed_group": scrub_text(obs.get("observed_group", "")),
        "raw_group": scrub_text(obs.get("raw_group", "")),
        "banner": scrub_text(obs.get("banner", "")),
        "cause": scrub_text(obs.get("cause", "")),
        "error": scrub_text(obs.get("error", "")),
    }


def evaluate_ledger(
    ledger: dict[str, Any],
    *,
    backend: str,
    go_bin: str,
    timeout: int,
    concurrency: int,
    today: date,
    fixture_map: dict[str, Any] | None = None,
) -> tuple[dict[str, Any], int]:
    targets = collect_targets(ledger)
    expired_verify_by: list[dict[str, str]] = []
    for prov in ledger.get("providers") or []:
        vb = prov.get("verify_by")
        if isinstance(vb, str):
            try:
                if today >= date.fromisoformat(vb):
                    expired_verify_by.append(
                        {"provider": scrub_text(prov["provider"]), "verify_by": vb}
                    )
            except ValueError as exc:
                print(
                    f"warning: ignoring invalid verify_by {vb!r} on {prov.get('provider')!r}: {exc}",
                    file=sys.stderr,
                )

    if not targets:
        report = {
            "generated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "backend": backend,
            "verdict": "probe-error",
            "reason": "targets_probed_zero",
            "has_upgrade": False,
            "targets_probed": 0,
            "regression_count": 0,
            "probe_error_count": 1,
            "upgrade_count": 0,
            "newly_live_count": 0,
            "informational_count": 0,
            "expired_verify_by_count": len(expired_verify_by),
            "expired_verify_by": expired_verify_by,
            "results": [],
        }
        return report, 2

    results: list[dict[str, Any]] = []
    workers = max(1, min(concurrency, len(targets)))
    with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as ex:
        futs = [
            ex.submit(
                evaluate_target,
                t,
                backend=backend,
                go_bin=go_bin,
                timeout=timeout,
                fixture_map=fixture_map,
            )
            for t in targets
        ]
        for fut in futs:
            results.append(fut.result())

    regression_count = sum(1 for r in results if r["outcome"] == "regression")
    probe_error_count = sum(1 for r in results if r["outcome"] == "probe-error")
    upgrade_count = sum(1 for r in results if r["outcome"] == "upgrade")
    newly_live_count = sum(1 for r in results if r["outcome"] == "newly-live")
    informational_count = sum(1 for r in results if r["outcome"] == "informational")
    has_upgrade = (upgrade_count + newly_live_count) > 0

    if regression_count > 0:
        verdict, exit_code = "regression", 1
    elif probe_error_count > 0:
        verdict, exit_code = "probe-error", 2
    elif has_upgrade:
        verdict, exit_code = "upgrade", 0
    else:
        verdict, exit_code = "clean", 0

    report = {
        "generated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "backend": backend,
        "verdict": verdict,
        "reason": "" if verdict in {"clean", "upgrade"} else verdict,
        "has_upgrade": has_upgrade,
        "targets_probed": len(results),
        "regression_count": regression_count,
        "probe_error_count": probe_error_count,
        "upgrade_count": upgrade_count,
        "newly_live_count": newly_live_count,
        "informational_count": informational_count,
        "expired_verify_by_count": len(expired_verify_by),
        "expired_verify_by": expired_verify_by,
        "results": results,
    }
    return report, exit_code


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Evaluate PQC TLS/SSH compliance against ledger.")
    parser.add_argument("--ledger", required=True)
    parser.add_argument("--backend", required=True, choices=["openssl", "go", "fixture"])
    parser.add_argument("--go-bin", default="")
    parser.add_argument("--fixture-file", default="")
    parser.add_argument("--json-out", default="")
    parser.add_argument("--concurrency", type=int, default=6)
    parser.add_argument("--timeout", type=int, default=10)
    parser.add_argument("--today", default="")
    args = parser.parse_args(argv)

    today = (
        date.fromisoformat(args.today)
        if args.today
        else datetime.now(timezone.utc).date()
    )
    ledger = json.loads(Path(args.ledger).read_text(encoding="utf-8"))
    fixture_map = None
    if args.backend == "fixture":
        if not args.fixture_file:
            print("ERROR: --fixture-file is required for --backend fixture", file=sys.stderr)
            return 2
        fixture_map = json.loads(Path(args.fixture_file).read_text(encoding="utf-8"))

    report, rc = evaluate_ledger(
        ledger,
        backend=args.backend,
        go_bin=args.go_bin,
        timeout=args.timeout,
        concurrency=args.concurrency,
        today=today,
        fixture_map=fixture_map,
    )
    rendered = json.dumps(report, indent=2, sort_keys=True) + "\n"
    if args.json_out:
        out_path = Path(args.json_out)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(rendered, encoding="utf-8")

    print(
        f"pqc-provider-probe verdict: {report['verdict']} "
        f"backend={report['backend']} targets={report['targets_probed']} "
        f"regressions={report['regression_count']} errors={report['probe_error_count']} "
        f"upgrades={report['upgrade_count']} newly_live={report['newly_live_count']} "
        f"expired_verify_by={report['expired_verify_by_count']}"
    )
    for r in report["results"]:
        if r["outcome"] in {"regression", "probe-error", "upgrade", "newly-live"}:
            print(
                f"  [{r['outcome']}] {r['provider']} {r['protocol']}://{r['host']}:{r['port']} "
                f"expected={r['expected_kex_group']} observed={r['observed_group'] or '-'} "
                f"cause={r['cause'] or '-'} err={r['error'] or '-'}"
            )
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
