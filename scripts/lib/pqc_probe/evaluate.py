#!/usr/bin/env python3
"""Zero-secret TLS 1.3 & SSH KEX post-quantum compliance probe evaluator (ADR-343 / #13768).

Stdlib-only. Reads `providers[]` and `soleur_endpoints[]` from
`scripts/encryption-posture-ledger.json` (or probes a single `--host`), executes
TLS probes (OpenSSL 3.5+/4.x or compiled Go >= 1.25 `tls_probe` binary) and
pure-Python `SSH_MSG_KEXINIT` probes (or loads hermetic fixture observations),
and emits a monotonic ratchet JSON report.

Exit codes:
  0  clean or upgrade (0 regressions, 0 probe-errors)
  1  regression (one or more active endpoints downgraded)
  2  probe-error (backend unavailable, timeout/cert/DNS/parse error, 0 targets, or CLI error)
"""

from __future__ import annotations

import argparse
import concurrent.futures
import ipaddress
import json
import os
import re
import socket
import struct
import subprocess
import sys
import threading
import time
from datetime import date, datetime, timezone
from pathlib import Path
from typing import Any

SAFE_HOST_RE = re.compile(
    r"^(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z][A-Za-z0-9-]{1,62}$"
)
DATE_RE = re.compile(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}$")
CTRL_RE = re.compile(r"[\x00-\x1f\x7f\u2028\u2029]")
COLON_RUN_RE = re.compile(r":(?=:)")

TLS_RANKS = {"classical": 0, "X25519MLKEM768": 1}
SSH_RANKS = {
    "classical": 0,
    "sntrup761x25519-sha512@openssh.com": 1,
    "mlkem768x25519-sha256": 2,
}
VERDICT_VALUES = frozenset({"clean", "upgrade", "regression", "probe-error"})
OUTCOME_VALUES = frozenset(
    {
        "clean",
        "upgrade",
        "newly-live",
        "not-yet-deployed-confirmed",
        "regression",
        "probe-error",
        "informational",
    }
)
DETERMINISTIC_ERROR_CAUSES = frozenset(
    {
        "cert_verify_error",
        "tls_version_downgrade",
        "unparseable_openssl_output",
        "unknown_curve_id",
        "missing_curve_id",
        "invalid_host",
        "invalid_port",
        "non_public_ip",
        "ssh_kexinit_error",
        "no_pqc_tls_backend",
        "fixture_missing",
    }
)

OPENSSL_PROTO_RE = re.compile(r"^\s*Protocol\s*:\s*TLSv1\.3\s*$", re.MULTILINE)
OPENSSL_VERIFY_OK_RE = re.compile(r"^\s*Verify return code:\s*0\s*\(ok\)\s*$", re.MULTILINE)
OPENSSL_NEG_GROUP_RE = re.compile(r"^\s*Negotiated TLS1\.3 group:\s*(\S+)", re.MULTILINE)
OPENSSL_TEMP_KEY_RE = re.compile(r"^\s*(?:Server|Peer) Temp Key:\s*([^,\r\n]+)", re.MULTILINE)

MAX_OPENSSL_CAPTURE_BYTES = 65536
MAX_SSH_PRE_KEX_PACKETS = 4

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
    """Neutralize control chars, Unicode line separators, and all consecutive :: runs."""
    s = "" if value is None else str(value)
    s = CTRL_RE.sub(" ", s).strip()
    s = COLON_RUN_RE.sub(": ", s)
    if len(s) > max_len:
        s = s[:max_len]
    return s


def validate_host_port(host: str, port: int) -> str | None:
    if not isinstance(host, str) or not SAFE_HOST_RE.fullmatch(host):
        return "invalid_host"
    if not isinstance(port, int) or isinstance(port, bool) or not (1 <= port <= 65535):
        return "invalid_port"
    return None


def _is_public_ip(ip_str: str) -> bool:
    try:
        ip = ipaddress.ip_address(ip_str)
    except ValueError:
        return False
    return bool(ip.is_global and not ip.is_private and not ip.is_loopback and not ip.is_link_local and not ip.is_unspecified)


def parse_openssl_output(stdout: str, stderr: str, returncode: int) -> dict[str, Any]:
    """Strict parser for `openssl s_client -tls1_3 ...` stdout/stderr. Fails closed.

    Slices stdout strictly at the FIRST `Verify return code: 0 (ok)` line (inclusive)
    so post-handshake server application data can never spoof TLS 1.3 group lines.
    """
    out_s = stdout or ""
    err_s = stderr or ""
    if returncode != 0:
        low = (out_s + "\n" + err_s).lower()
        if "verify error" in low or "certificate verify failed" in low or "self-signed" in low:
            cause = "cert_verify_error"
        elif "protocol version" in low or "unsupported protocol" in low or "wrong version" in low:
            cause = "tls_version_downgrade"
        elif (
            "name or service not known" in low
            or "nodename nor servname" in low
            or "temporary failure in name resolution" in low
        ):
            cause = "dns_error"
        else:
            cause = "tls_handshake_error"
        return {
            "status": "error",
            "cause": cause,
            "error": scrub_text(f"openssl rc={returncode}: {err_s or out_s}"),
        }

    m_verify = OPENSSL_VERIFY_OK_RE.search(out_s)
    if not m_verify:
        return {
            "status": "error",
            "cause": "cert_verify_error",
            "error": scrub_text("missing Verify return code: 0 (ok)"),
        }
    handshake = out_s[: m_verify.end()]

    if not OPENSSL_PROTO_RE.search(handshake):
        return {
            "status": "error",
            "cause": "tls_version_downgrade",
            "error": scrub_text("missing Protocol: TLSv1.3"),
        }

    neg_matches = [m.strip() for m in OPENSSL_NEG_GROUP_RE.findall(handshake) if m.strip()]
    tmp_matches = [m.strip() for m in OPENSSL_TEMP_KEY_RE.findall(handshake) if m.strip()]
    if len(neg_matches) > 1 or (not neg_matches and len(tmp_matches) > 1):
        return {
            "status": "error",
            "cause": "unparseable_openssl_output",
            "error": "multiple TLS 1.3 group lines in handshake output",
        }
    if neg_matches:
        raw_group = neg_matches[0]
    elif tmp_matches:
        raw_group = tmp_matches[0]
    else:
        raw_group = ""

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


def _read_stream_capped(stream: Any, limit: int, out_buf: list[bytes]) -> None:
    chunks: list[bytes] = []
    total = 0
    try:
        while total < limit:
            data = stream.read(min(4096, limit - total))
            if not data:
                break
            chunks.append(data)
            total += len(data)
    finally:
        try:
            stream.close()
        except OSError as exc:
            print(f"warning: stream close error: {exc}", file=sys.stderr)
    out_buf.append(b"".join(chunks))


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
        proc = subprocess.Popen(
            cmd,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
    except OSError as exc:
        return {
            "status": "error",
            "backend": "openssl",
            "cause": "backend_exec_error",
            "error": scrub_text(exc),
        }
    stdout_buf: list[bytes] = []
    stderr_buf: list[bytes] = []
    t_out = threading.Thread(
        target=_read_stream_capped, args=(proc.stdout, MAX_OPENSSL_CAPTURE_BYTES, stdout_buf), daemon=True
    )
    t_err = threading.Thread(
        target=_read_stream_capped, args=(proc.stderr, MAX_OPENSSL_CAPTURE_BYTES, stderr_buf), daemon=True
    )
    t_out.start()
    t_err.start()
    timed_out = False
    try:
        proc.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        timed_out = True
        proc.kill()
        proc.wait()
    t_out.join(timeout=1.0)
    t_err.join(timeout=1.0)
    if timed_out:
        return {
            "status": "error",
            "backend": "openssl",
            "cause": "timeout",
            "error": f"openssl handshake timed out after {timeout}s",
        }
    stdout_txt = (stdout_buf[0] if stdout_buf else b"").decode("utf-8", errors="replace")
    stderr_txt = (stderr_buf[0] if stderr_buf else b"").decode("utf-8", errors="replace")
    parsed = parse_openssl_output(stdout_txt, stderr_txt, proc.returncode)
    parsed["backend"] = "openssl"
    return parsed


def probe_tls_go(host: str, port: int, timeout: int, go_bin: str) -> dict[str, Any]:
    err = validate_host_port(host, port)
    if err:
        return {"status": "error", "backend": "go", "cause": err, "error": err}
    cmd = [go_bin, "-host", host, "-port", str(port), "-timeout", str(timeout)]
    env = os.environ.copy()
    cur_godebug = env.get("GODEBUG", "").strip()
    env["GODEBUG"] = f"{cur_godebug},tlsmlkem=1" if cur_godebug else "tlsmlkem=1"
    try:
        proc = subprocess.run(
            cmd,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            env=env,
            timeout=timeout + 2,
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
    elif "sntrup761x25519-sha512@openssh.com" in algos or "sntrup761x25519-sha512" in algos:
        obs = "sntrup761x25519-sha512@openssh.com"
    else:
        obs = "classical"
    return {
        "status": "ok",
        "observed_group": obs,
        "raw_group": scrub_text(algos[0]),
        "kex_algorithms": [scrub_text(a, 80) for a in algos[:20]],
    }


def _recv_exact_buffered(sock: socket.socket, n: int, deadline: float, prebuf: bytearray) -> bytes:
    while len(prebuf) < n:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError("overall SSH probe deadline exceeded")
        sock.settimeout(remaining)
        chunk = sock.recv(max(n - len(prebuf), 512))
        if not chunk:
            raise EOFError("unexpected EOF reading SSH packet")
        prebuf.extend(chunk)
    out = bytes(prebuf[:n])
    del prebuf[:n]
    return out


def _connect_with_shared_deadline(
    host: str, port: int, deadline: float, *, dial_addr: tuple[str, int] | None = None
) -> socket.socket:
    if dial_addr is not None:
        rem = deadline - time.monotonic()
        if rem <= 0:
            raise TimeoutError("SSH connect deadline exceeded")
        return socket.create_connection(dial_addr, timeout=rem)
    infos = socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
    last_exc: OSError | None = None
    seen_public = False
    for af, socktype, proto, _, sa in infos:
        ip_str = sa[0]
        if not _is_public_ip(ip_str):
            continue
        seen_public = True
        rem = deadline - time.monotonic()
        if rem <= 0:
            raise TimeoutError("SSH connect deadline exceeded")
        s = socket.socket(af, socktype, proto)
        try:
            s.settimeout(rem)
            s.connect(sa)
            return s
        except OSError as exc:
            s.close()
            last_exc = exc
    if not seen_public:
        raise ValueError("non_public_ip")
    if last_exc is not None:
        raise last_exc
    raise OSError("no address returned for SSH host")


def probe_ssh_kex(
    host: str, port: int, timeout: int, *, dial_addr: tuple[str, int] | None = None
) -> dict[str, Any]:
    """Read server banner + SSH_MSG_KEXINIT via pure Python stdlib sockets."""
    err = validate_host_port(host, port)
    if err:
        return {"status": "error", "backend": "python-ssh", "cause": err, "error": err}
    deadline = time.monotonic() + float(timeout)
    try:
        with _connect_with_shared_deadline(host, port, deadline, dial_addr=dial_addr) as sock:
            rem = deadline - time.monotonic()
            if rem <= 0:
                raise TimeoutError("overall SSH probe deadline exceeded")
            sock.settimeout(rem)
            sock.sendall(b"SSH-2.0-soleur_pqc_probe\r\n")

            # Bounded buffered pre-banner scan (RFC 4253 §4.2: <= 32 lines, <= 4096 bytes)
            banner = ""
            total_read = 0
            lines_seen = 0
            prebuf = bytearray()
            while lines_seen < 32:
                nl_idx = prebuf.find(b"\n")
                if nl_idx == -1:
                    if total_read >= 4096:
                        break
                    rem = deadline - time.monotonic()
                    if rem <= 0:
                        raise TimeoutError("overall SSH banner deadline exceeded")
                    sock.settimeout(rem)
                    chunk = sock.recv(min(512, 4096 - total_read))
                    if not chunk:
                        raise EOFError("unexpected EOF reading SSH banner")
                    total_read += len(chunk)
                    prebuf.extend(chunk)
                    continue
                line_bytes = bytes(prebuf[: nl_idx + 1])
                del prebuf[: nl_idx + 1]
                lines_seen += 1
                line_txt = line_bytes.decode("ascii", errors="replace").strip()
                if line_txt.startswith(("SSH-2.0-", "SSH-1.99-")):
                    banner = scrub_text(line_txt)
                    break
            if not banner:
                return {
                    "status": "error",
                    "backend": "python-ssh",
                    "cause": "ssh_kexinit_error",
                    "error": "no SSH-2.0 banner within 32 lines / 4 KiB",
                }

            # Skip bounded pre-KEXINIT SSH_MSG_IGNORE (2) / SSH_MSG_DEBUG (4) packets (RFC 4253 §7.1)
            for _ in range(MAX_SSH_PRE_KEX_PACKETS + 1):
                hdr = _recv_exact_buffered(sock, 5, deadline, prebuf)
                packet_length, padding_length = struct.unpack("!IB", hdr)
                if not (2 <= packet_length <= 65536):
                    return {
                        "status": "error",
                        "backend": "python-ssh",
                        "banner": banner,
                        "cause": "ssh_kexinit_error",
                        "error": f"packet_length {packet_length} outside bounds 2..65536",
                    }
                body = _recv_exact_buffered(sock, packet_length - 1, deadline, prebuf)
                payload_len = packet_length - 1 - padding_length
                if padding_length < packet_length - 1 and payload_len >= 1 and body[0] in (2, 4):
                    continue
                parsed = parse_ssh_kexinit_packet(packet_length, padding_length, body)
                parsed["backend"] = "python-ssh"
                parsed["banner"] = banner
                return parsed
            return {
                "status": "error",
                "backend": "python-ssh",
                "banner": banner,
                "cause": "ssh_kexinit_error",
                "error": f"exceeded {MAX_SSH_PRE_KEX_PACKETS} pre-KEXINIT IGNORE/DEBUG packets",
            }
    except (TimeoutError, socket.timeout):
        return {
            "status": "error",
            "backend": "python-ssh",
            "cause": "timeout",
            "error": f"SSH KEXINIT probe timed out after {timeout}s",
        }
    except ValueError as exc:
        if str(exc) == "non_public_ip":
            return {
                "status": "error",
                "backend": "python-ssh",
                "cause": "non_public_ip",
                "error": "SSH target resolved only to non-public IP address(es)",
            }
        return {
            "status": "error",
            "backend": "python-ssh",
            "cause": "ssh_kexinit_error",
            "error": scrub_text(exc),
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
    """Return ('nxdomain'|'resolved'|'dns_error', detail). Refuses non-public sinkholes."""
    err = validate_host_port(host, port)
    if err:
        return "dns_error", err
    try:
        infos = socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
        ips = sorted({sa[0] for _, _, _, _, sa in infos})
        if not ips or not any(_is_public_ip(ip) for ip in ips):
            return "dns_error", scrub_text(f"non-public DNS placeholder IP(s): {','.join(ips)}")
        return "resolved", ""
    except socket.gaierror as exc:
        nx_codes = {getattr(socket, "EAI_NONAME", -2), getattr(socket, "EAI_NODATA", -5)}
        if exc.errno in nx_codes:
            return "nxdomain", scrub_text(exc)
        return "dns_error", scrub_text(exc)


def collect_targets(ledger: dict[str, Any]) -> list[dict[str, Any]]:
    if not isinstance(ledger, dict):
        raise ValueError("ledger root must be a JSON object")
    targets: list[dict[str, Any]] = []
    for ep in ledger.get("soleur_endpoints") or []:
        if not isinstance(ep, dict):
            raise ValueError("soleur_endpoints[] item must be an object")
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
        if not isinstance(prov, dict):
            raise ValueError("providers[] item must be an object")
        proc = prov.get(
            "procurement_status", "probe-only" if prov.get("tier") == "tier-2" else "active"
        )
        for proto_name, key, def_port in (
            ("tls", "tls_endpoints", 443),
            ("ssh", "ssh_endpoints", 22),
        ):
            for ep in prov.get(key) or []:
                if not isinstance(ep, dict):
                    raise ValueError(f"providers[].{key}[] item must be an object")
                targets.append(
                    {
                        "source": "provider",
                        "provider": prov["provider"],
                        "tier": prov["tier"],
                        "procurement_status": proc,
                        "probe_status": "active",
                        "protocol": proto_name,
                        "host": ep["host"],
                        "port": ep.get("port", def_port),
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

    # Handle not-yet-deployed endpoints first (with bounded retries on transient DNS errors in live mode)
    newly_live = False
    if probe_status == "not-yet-deployed":
        if is_fixture:
            assert fixture_map is not None
            raw_nyd = fixture_map.get(_fixture_key(target)) or fixture_map.get(host) or {}
            if not isinstance(raw_nyd, dict):
                dns_state, dns_detail = "dns_error", "malformed fixture entry"
            else:
                dns_state = raw_nyd.get("dns_state", "nxdomain")
                dns_detail = scrub_text(raw_nyd.get("dns_detail", ""))
        else:
            dns_state, dns_detail = check_not_yet_deployed_dns(host, port)
            for attempt in range(2):
                if dns_state != "dns_error" or dns_detail.startswith(("invalid_", "non-public")):
                    break
                time.sleep(2 * (attempt + 1))
                dns_state, dns_detail = check_not_yet_deployed_dns(host, port)
        if dns_state == "nxdomain":
            return {
                **target,
                "provider": scrub_text(target.get("provider", "")),
                "host": scrub_text(host),
                "backend": "dns",
                "outcome": "not-yet-deployed-confirmed",
                "raw_outcome": "not-yet-deployed-confirmed",
                "newly_live": False,
                "informational": is_blocked,
                "observed_group": "",
                "raw_group": "",
                "banner": "",
                "cause": "",
                "error": "",
            }
        if dns_state != "resolved":
            return {
                **target,
                "provider": scrub_text(target.get("provider", "")),
                "host": scrub_text(host),
                "backend": "dns",
                "outcome": "informational" if is_blocked else "probe-error",
                "raw_outcome": "probe-error",
                "newly_live": False,
                "informational": is_blocked,
                "observed_group": "",
                "raw_group": "",
                "banner": "",
                "cause": "dns_error",
                "error": dns_detail or "transient DNS failure",
            }
        newly_live = True

    # Run probe with bounded retries on transient errors only (skip deterministic causes)
    max_err_retries = 0 if is_fixture else 2
    obs = _run_once()
    for attempt in range(max_err_retries):
        if obs.get("status") == "ok" or obs.get("cause") in DETERMINISTIC_ERROR_CAUSES:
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
    if newly_live and cls in {"clean", "upgrade"}:
        cls = "newly-live"

    effective_outcome = "informational" if is_blocked else cls
    return {
        **target,
        "provider": scrub_text(target.get("provider", "")),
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


def _make_report(
    *,
    backend: str,
    verdict: str,
    reason: str,
    error: str,
    expired_verify_by: list[dict[str, str]],
    results: list[dict[str, Any]],
) -> dict[str, Any]:
    regression_count = sum(1 for r in results if r["outcome"] == "regression")
    probe_error_count = (
        1 if (not results and verdict == "probe-error") else sum(1 for r in results if r["outcome"] == "probe-error")
    )
    upgrade_count = sum(1 for r in results if r["outcome"] == "upgrade")
    newly_live_count = sum(1 for r in results if r["outcome"] == "newly-live")
    informational_count = sum(1 for r in results if r["outcome"] == "informational")
    return {
        "generated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "backend": backend,
        "verdict": verdict,
        "reason": reason,
        "error": scrub_text(error),
        "has_upgrade": (upgrade_count + newly_live_count) > 0,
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
        if not isinstance(prov, dict):
            continue
        vb = prov.get("verify_by")
        if isinstance(vb, str) and DATE_RE.fullmatch(vb):
            try:
                if today >= date.fromisoformat(vb):
                    expired_verify_by.append(
                        {
                            "provider": scrub_text(prov.get("provider", "")),
                            "tier": scrub_text(prov.get("tier", "")),
                            "procurement_status": scrub_text(prov.get("procurement_status", "")),
                            "verify_by": vb,
                        }
                    )
            except ValueError as exc:
                print(
                    f"warning: ignoring invalid verify_by {vb!r} on {prov.get('provider')!r}: {exc}",
                    file=sys.stderr,
                )

    if not targets:
        report = _make_report(
            backend=backend,
            verdict="probe-error",
            reason="targets_probed_zero",
            error="ledger yielded zero probe targets",
            expired_verify_by=expired_verify_by,
            results=[],
        )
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
    has_upgrade = any(r["outcome"] in {"upgrade", "newly-live"} for r in results)

    if regression_count > 0:
        verdict, exit_code = "regression", 1
    elif probe_error_count > 0:
        verdict, exit_code = "probe-error", 2
    elif has_upgrade:
        verdict, exit_code = "upgrade", 0
    else:
        verdict, exit_code = "clean", 0

    report = _make_report(
        backend=backend,
        verdict=verdict,
        reason="" if verdict in {"clean", "upgrade"} else verdict,
        error="",
        expired_verify_by=expired_verify_by,
        results=results,
    )
    return report, exit_code


def _write_json_out(path_str: str, report: dict[str, Any]) -> None:
    if not path_str:
        return
    out_path = Path(path_str)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def _parse_host_arg(spec: str) -> tuple[str, int]:
    if ":" in spec:
        host_part, port_part = spec.rsplit(":", 1)
        if not port_part.isdigit():
            raise ValueError(f"invalid port in --host '{spec}'")
        port = int(port_part)
    else:
        host_part, port = spec, 443
    err = validate_host_port(host_part, port)
    if err:
        raise ValueError(f"invalid --host '{spec}': {err}")
    return host_part, port


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Evaluate PQC TLS/SSH compliance against ledger or single host.")
    parser.add_argument("--ledger", default="")
    parser.add_argument("--host", default="", help="Single-target ad-hoc TLS probe (<host>[:<port>])")
    parser.add_argument("--backend", required=True, choices=["openssl", "go", "fixture"])
    parser.add_argument("--go-bin", default="")
    parser.add_argument("--fixture-file", default="")
    parser.add_argument("--json-out", default="")
    parser.add_argument("--concurrency", type=int, default=6)
    parser.add_argument("--timeout", type=int, default=10)
    parser.add_argument("--today", default="")
    args = parser.parse_args(argv)

    def _fail_cli(reason: str, detail: str) -> int:
        report = _make_report(
            backend=args.backend,
            verdict="probe-error",
            reason=reason,
            error=detail,
            expired_verify_by=[],
            results=[],
        )
        try:
            _write_json_out(args.json_out, report)
        except OSError as exc:
            print(f"warning: failed writing --json-out on CLI error: {exc}", file=sys.stderr)
        print(f"ERROR: {scrub_text(detail)}", file=sys.stderr)
        print(
            f"pqc-provider-probe verdict: probe-error backend={args.backend} "
            f"reason={reason} detail={scrub_text(detail)}"
        )
        return 2

    if not (1 <= args.concurrency <= 32):
        return _fail_cli("invalid_args", f"--concurrency must be 1..32 (got {args.concurrency})")
    if not (1 <= args.timeout <= 120):
        return _fail_cli("invalid_args", f"--timeout must be 1..120 (got {args.timeout})")
    if args.backend != "fixture" and args.fixture_file:
        return _fail_cli("invalid_args", "--fixture-file requires --backend fixture")
    if args.backend == "go" and not args.go_bin:
        return _fail_cli("invalid_args", "--go-bin is required for --backend go")

    if args.today:
        if not DATE_RE.fullmatch(args.today):
            return _fail_cli("invalid_args", f"--today must be YYYY-MM-DD (got {args.today!r})")
        try:
            today = date.fromisoformat(args.today)
        except ValueError as exc:
            return _fail_cli("invalid_args", f"invalid --today date: {exc}")
    else:
        today = datetime.now(timezone.utc).date()

    try:
        if args.host:
            host_val, port_val = _parse_host_arg(args.host)
            ledger: dict[str, Any] = {
                "soleur_endpoints": [
                    {
                        "host": host_val,
                        "port": port_val,
                        "protocol": "tls",
                        "expected_kex_group": "X25519MLKEM768",
                        "probe_status": "active",
                    }
                ],
                "providers": [],
            }
        else:
            if not args.ledger:
                return _fail_cli("invalid_args", "either --ledger or --host is required")
            ledger = json.loads(Path(args.ledger).read_text(encoding="utf-8"))
        fixture_map = None
        if args.backend == "fixture":
            if not args.fixture_file:
                return _fail_cli("invalid_args", "--fixture-file is required for --backend fixture")
            fixture_map = json.loads(Path(args.fixture_file).read_text(encoding="utf-8"))
            if not isinstance(fixture_map, dict):
                return _fail_cli("invalid_fixture", "--fixture-file root must be a JSON object")
        report, rc = evaluate_ledger(
            ledger,
            backend=args.backend,
            go_bin=args.go_bin,
            timeout=args.timeout,
            concurrency=args.concurrency,
            today=today,
            fixture_map=fixture_map,
        )
    except (OSError, ValueError, KeyError, TypeError) as exc:
        return _fail_cli("cli_or_input_error", str(exc))

    try:
        _write_json_out(args.json_out, report)
    except OSError as exc:
        return _fail_cli("io_error", f"failed writing --json-out: {exc}")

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
                f"cause={r['cause'] or '-'}"
            )
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
