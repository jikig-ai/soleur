#!/usr/bin/env python3
"""Portable hybrid-PQC & transport/crypto posture check for Soleur preflight Check 12.

Self-contained Python 3 stdlib validator targeting external Soleur user repositories
that do not carry Soleur's internal scripts/lint-encryption-posture.py or ledger.

Exit codes (ADR-343 §4 — advisory-first):
  0  PASS (0 findings) or ADVISORY (>0 findings, default mode)
  1  Strict failure (--strict with >=1 HIGH finding, or --strict-all with >=1 finding)
  2  Operational/usage error (missing --repo-root, unreadable --files-from, invalid args)
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from dataclasses import dataclass
from pathlib import Path

SKIP_DIRS = frozenset(
    {
        ".git",
        ".next",
        ".nuxt",
        ".svelte-kit",
        ".venv",
        "__pycache__",
        "build",
        "coverage",
        "dist",
        "fixtures",
        "node_modules",
        "out",
        "target",
        "test",
        "tests",
        "__tests__",
        "vendor",
    }
)

SCANNABLE_EXTS = frozenset(
    {
        ".ts",
        ".tsx",
        ".js",
        ".jsx",
        ".mjs",
        ".cjs",
        ".py",
        ".rb",
        ".go",
        ".sh",
        ".bash",
        ".zsh",
        ".tf",
        ".tfvars",
        ".sql",
        ".yml",
        ".yaml",
        ".json",
        ".toml",
        ".conf",
        ".cfg",
        ".ini",
        ".env",
    }
)

SCANNABLE_NAMES = frozenset({"sshd_config", "ssh_config", "Dockerfile"})
TEST_FILE_RE = re.compile(r"(?:^|/)(?:[^/]+\.(?:test|spec)\.[^/]+|test_[^/]+\.py)$", re.IGNORECASE)
COMMENT_LINE_RE = re.compile(r"^\s*(?://|#|/\*|\*|--)\s?")
HYBRID_KEX_RE = re.compile(r"(?i)(?:mlkem|x25519mlkem768|kyber|sntrup|\$\{)")
ENVELOPE_VERSION_RE = re.compile(r"(?i)(?:envelope|version|algid|alg_id|sbyk|header|v[12]\b)")


@dataclass(frozen=True)
class Rule:
    rule_id: str
    severity: str  # "HIGH" | "MEDIUM"
    pattern: re.Pattern[str]
    remedy: str
    exclude_line: re.Pattern[str] | None = None
    require_absent_nearby: re.Pattern[str] | None = None


RULES: tuple[Rule, ...] = (
    Rule(
        rule_id="cert-verification-defeated",
        severity="HIGH",
        pattern=re.compile(
            r"(?:rejectUnauthorized\s*:\s*false"
            r"|NODE_TLS_REJECT_UNAUTHORIZED\s*=\s*['\"]?0\b"
            r"|InsecureSkipVerify\s*:\s*true"
            r"|verify\s*=\s*False\b"
            r"|\bcurl\s+[^\n]*(?:-k(?:\s|$)|--insecure\b)"
            r"|--no-check-certificate\b"
            r"|sslmode=(?:disable|allow|prefer|require)\b)"
        ),
        remedy="Enable TLS certificate verification (avoid disabling verification or using sslmode=require; use sslmode=verify-full).",
    ),
    Rule(
        rule_id="legacy-tls",
        severity="HIGH",
        pattern=re.compile(
            r"(?:(?:minVersion|maxVersion|secureProtocol|ssl_protocols|TLSVersion|PROTOCOL_TLS)"
            r"[^\n]{0,60}(?:TLSv1(?:\.0|\.1)?(?![.0-9_])|TLSv1_0\b|TLSv1_1\b|TLSv1_method)"
            r"|\btls\.VersionTLS1[01]\b)"
        ),
        remedy="Drop TLS 1.0/1.1; prefer TLS 1.3 with hybrid PQC KEX (X25519MLKEM768) and TLS 1.2+ fallback only when required.",
    ),
    Rule(
        rule_id="broken-symmetric-cipher",
        severity="HIGH",
        pattern=re.compile(
            r"(?:create(?:Cipher|Decipher)iv\s*\(\s*['\"](?:des(?:-[a-z0-9-]+)?|rc4(?:-[a-z0-9-]+)?)['\"]"
            r"|\b(?:des-ede3|des-cbc|des-ecb|arcfour)\b"
            r"|\b(?:des|rc4)\.NewCipher\s*\("
            r"|\b(?:DES|DES3|ARC4)\.new\s*\()"
        ),
        remedy="Replace broken DES/3DES/RC4 ciphers with AES-256-GCM or ChaCha20-Poly1305.",
    ),
    Rule(
        rule_id="crypto-md5",
        severity="HIGH",
        pattern=re.compile(
            r"(?:create(?:Hash|Hmac)\s*\(\s*['\"]md5['\"]"
            r"|pbkdf2(?:Sync)?\s*\([^\n]*['\"]md5['\"]"
            r"|createSign\s*\(\s*['\"](?:RSA-)?(?:MD5|md5)['\"]"
            r"|hashlib\.md5\s*\("
            r"|hmac\.new\s*\([^\n]*(?:hashlib\.)?md5\b"
            r"|['\"]crypto/md5['\"]"
            r"|\bDigest::MD5\b)"
        ),
        exclude_line=re.compile(r"usedforsecurity\s*=\s*False"),
        remedy="Replace MD5 with SHA-256 (or SHA-384/SHA-512).",
    ),
    Rule(
        rule_id="tls13-cap",
        severity="MEDIUM",
        pattern=re.compile(
            r"(?:maxVersion\s*[:=]\s*['\"]TLSv1\.2['\"]"
            r"|MaxVersion\s*:\s*tls\.VersionTLS12\b"
            r"|maximum_version\s*=\s*ssl\.TLSVersion\.TLSv1_2\b)"
        ),
        remedy="Remove the TLS 1.2 maximum-version cap so TLS 1.3 and hybrid X25519MLKEM768 can negotiate while preserving TLS 1.2 fallback.",
    ),
    Rule(
        rule_id="weak-symmetric-128",
        severity="MEDIUM",
        pattern=re.compile(
            r"(?:create(?:Cipher|Decipher)iv\s*\(\s*['\"]aes-128-[a-z0-9-]+['\"]"
            r"|openssl\s+enc\b[^\n]*-aes-128-[a-z0-9-]+\b"
            r"|\bAES-128-(?:GCM|CBC|CTR|XTS)\b)"
        ),
        remedy="Upgrade 128-bit symmetric encryption (64-bit Grover PQ floor) to 256-bit (AES-256-GCM or ChaCha20-Poly1305).",
    ),
    Rule(
        rule_id="classical-only-kex",
        severity="MEDIUM",
        pattern=re.compile(
            r"(?:ecdhCurve\s*[:=]\s*['\"][^'\"]+['\"]"
            r"|KexAlgorithms[\s=]+['\"]?(?:curve25519-sha256|ecdh-sha2-|diffie-hellman-)[a-z0-9@.,-]+)"
        ),
        exclude_line=HYBRID_KEX_RE,
        remedy="Prefer hybrid PQ KEX (X25519MLKEM768 for TLS 1.3; mlkem768x25519-sha256 / sntrup761x25519-sha512@openssh.com for SSH) while keeping classical fallback.",
    ),
    Rule(
        rule_id="crypto-sha1-auth",
        severity="MEDIUM",
        pattern=re.compile(
            r"(?:createHmac\s*\(\s*['\"]sha1['\"]"
            r"|pbkdf2(?:Sync)?\s*\([^\n]*['\"]sha1['\"]"
            r"|createSign\s*\(\s*['\"](?:RSA-)?(?:SHA1|sha1)['\"]"
            r"|hmac\.new\s*\([^\n]*(?:hashlib\.)?sha1\b)"
        ),
        remedy="Replace SHA-1 in HMAC/KDF/signing with SHA-256 (or SHA-384/SHA-512).",
    ),
    Rule(
        rule_id="unversioned-key-wrap",
        severity="MEDIUM",
        pattern=re.compile(
            r"(?:\bpublicEncrypt\s*\("
            r"|\bwrapKey\s*\("
            r"|\bRSA-OAEP\b"
            r"|\bdiffieHellman\s*\()"
        ),
        require_absent_nearby=ENVELOPE_VERSION_RE,
        remedy="Wrap asymmetric key-encapsulation output in a versioned envelope (version + algorithm ID) so ML-KEM hybrid migration is non-breaking.",
    ),
)


def _is_within_root(root_real: Path, candidate: Path) -> bool:
    try:
        resolved = candidate.resolve(strict=True)
    except OSError:
        return False
    try:
        resolved.relative_to(root_real)
        return True
    except ValueError:
        return False


def _is_scannable_rel(rel_posix: str) -> bool:
    if not rel_posix or rel_posix.startswith("/") or ".." in Path(rel_posix).parts:
        return False
    parts = Path(rel_posix).parts
    if any(part in SKIP_DIRS for part in parts[:-1]):
        return False
    if TEST_FILE_RE.search(rel_posix):
        return False
    name = parts[-1]
    if name in SCANNABLE_NAMES:
        return True
    suffix = Path(name).suffix.lower()
    return suffix in SCANNABLE_EXTS


def _is_binary_bytes(sample: bytes) -> bool:
    return b"\x00" in sample


def collect_files(repo_root: Path, files_from: Path | None) -> list[tuple[str, Path]]:
    root_real = repo_root.resolve(strict=True)
    results: list[tuple[str, Path]] = []
    seen: set[str] = set()

    if files_from is not None:
        raw_lines = files_from.read_text(encoding="utf-8").splitlines()
        for raw in raw_lines:
            rel = raw.strip().lstrip("./")
            if not rel or rel in seen:
                continue
            if not _is_scannable_rel(rel):
                continue
            candidate = root_real / rel
            if not candidate.exists() or candidate.is_dir():
                continue
            if not _is_within_root(root_real, candidate):
                continue
            seen.add(rel)
            results.append((rel, candidate.resolve(strict=True)))
        return sorted(results, key=lambda item: item[0])

    for dirpath, dirnames, filenames in os.walk(root_real, followlinks=False):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
        cur_dir = Path(dirpath)
        for fname in sorted(filenames):
            candidate = cur_dir / fname
            if candidate.is_symlink():
                if not _is_within_root(root_real, candidate):
                    continue
            if not candidate.is_file():
                continue
            rel = candidate.relative_to(root_real).as_posix()
            if not _is_scannable_rel(rel) or rel in seen:
                continue
            seen.add(rel)
            results.append((rel, candidate.resolve(strict=True)))
    return results


def scan_file(rel_path: str, abs_path: Path) -> list[dict[str, object]]:
    try:
        raw = abs_path.read_bytes()
    except OSError:
        return []
    if not raw or _is_binary_bytes(raw[:4096]):
        return []
    text = raw.decode("utf-8", errors="replace")
    lines = text.splitlines()
    findings: list[dict[str, object]] = []

    for idx, line in enumerate(lines):
        if COMMENT_LINE_RE.match(line):
            continue
        for rule in RULES:
            if not rule.pattern.search(line):
                continue
            if rule.exclude_line is not None and rule.exclude_line.search(line):
                continue
            if rule.require_absent_nearby is not None:
                lo = max(0, idx - 3)
                hi = min(len(lines), idx + 4)
                window = "\n".join(lines[lo:hi])
                if rule.require_absent_nearby.search(window):
                    continue
            findings.append(
                {
                    "path": rel_path,
                    "line": idx + 1,
                    "severity": rule.severity,
                    "rule_id": rule.rule_id,
                    "remedy": rule.remedy,
                }
            )
    return findings


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="pqc-posture-check.py",
        description="Portable advisory-first PQC/TLS/crypto posture validator.",
    )
    parser.add_argument("--repo-root", default=".", help="Repository root directory")
    parser.add_argument(
        "--files-from",
        default=None,
        help="Optional newline-delimited list of repo-relative file paths to scan",
    )
    parser.add_argument(
        "--strict",
        action="store_true",
        help="Exit 1 when any HIGH finding is detected (default: advisory exit 0)",
    )
    parser.add_argument(
        "--strict-all",
        action="store_true",
        help="Exit 1 when any HIGH or MEDIUM finding is detected",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Emit JSON report to stdout",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    try:
        args = parse_args(sys.argv[1:] if argv is None else argv)
    except SystemExit as exc:
        return int(exc.code) if isinstance(exc.code, int) else 2

    repo_root = Path(args.repo_root)
    if not repo_root.exists() or not repo_root.is_dir():
        print(f"pqc-posture-check: --repo-root does not exist or is not a directory: {repo_root}", file=sys.stderr)
        return 2

    files_from: Path | None = None
    if args.files_from is not None:
        files_from = Path(args.files_from)
        if not files_from.exists() or not files_from.is_file():
            print(f"pqc-posture-check: --files-from is unreadable: {files_from}", file=sys.stderr)
            return 2

    try:
        targets = collect_files(repo_root, files_from)
    except OSError as exc:
        print(f"pqc-posture-check: failed to collect files: {exc}", file=sys.stderr)
        return 2

    all_findings: list[dict[str, object]] = []
    for rel_path, abs_path in targets:
        all_findings.extend(scan_file(rel_path, abs_path))

    high_count = sum(1 for f in all_findings if f["severity"] == "HIGH")
    medium_count = sum(1 for f in all_findings if f["severity"] == "MEDIUM")
    verdict = "PASS" if (high_count + medium_count) == 0 else "ADVISORY"

    if args.json:
        payload = {
            "verdict": verdict,
            "files_scanned": len(targets),
            "high": high_count,
            "medium": medium_count,
            "findings": all_findings,
        }
        print(json.dumps(payload, indent=2))
    else:
        print(
            f"PQC_POSTURE_CHECK verdict={verdict} files={len(targets)} "
            f"high={high_count} medium={medium_count}"
        )
        for finding in all_findings:
            print(
                f"{finding['path']}:{finding['line']} "
                f"[{finding['severity']}] {finding['rule_id']}: {finding['remedy']}"
            )

    if args.strict_all and (high_count + medium_count) > 0:
        return 1
    if args.strict and high_count > 0:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
