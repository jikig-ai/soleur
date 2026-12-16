#!/usr/bin/env python3
"""Portable hybrid-PQC & transport/crypto posture check for Soleur preflight Check 12.

Self-contained Python 3 stdlib validator targeting external Soleur user repositories
that do not carry Soleur's internal scripts/lint-encryption-posture.py or ledger.

Exit codes (ADR-343 §4 — advisory-first):
  0  PASS (0 findings) or ADVISORY (>0 findings, default mode)
  1  FAIL (--strict with >=1 HIGH finding, or --strict-all with >=1 finding)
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

DEFAULT_MAX_FILE_BYTES = 1024 * 1024  # 1 MiB per file
DEFAULT_MAX_FILES = 10_000
DEFAULT_MAX_TOTAL_BYTES = 100 * 1024 * 1024  # 100 MiB total walk cap

SKIP_DIRS = frozenset(
    {
        ".cache",
        ".git",
        ".next",
        ".nuxt",
        ".pnpm-store",
        ".svelte-kit",
        ".terraform",
        ".tox",
        ".turbo",
        ".venv",
        ".worktrees",
        ".yarn",
        "__pycache__",
        "__tests__",
        "_site",
        "build",
        "coverage",
        "dist",
        "fixtures",
        "node_modules",
        "out",
        "target",
        "test",
        "testdata",
        "tests",
        "vendor",
        "venv",
    }
)

SKIP_FILES = frozenset(
    {
        "Cargo.lock",
        "Gemfile.lock",
        "bun.lock",
        "composer.lock",
        "go.sum",
        "npm-shrinkwrap.json",
        "package-lock.json",
        "pnpm-lock.yaml",
        "poetry.lock",
        "uv.lock",
        "yarn.lock",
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
    }
)

SCANNABLE_NAMES = frozenset({"sshd_config", "ssh_config", "Dockerfile", ".env"})
MINIFIED_JS_RE = re.compile(r"\.min\.(?:js|mjs|cjs)$", re.IGNORECASE)
TEST_FILE_RE = re.compile(
    r"(?:^|/)(?:[^/]+\.(?:test|spec)\.[^/]+|test_[^/]+\.py|[^/]+_test\.(?:go|rb|py)|[^/]+_spec\.rb)$",
    re.IGNORECASE,
)
GENERAL_COMMENT_RE = re.compile(r"^\s*(?://|#|/\*|\*)\s?")
SQL_COMMENT_RE = re.compile(r"^\s*--(?:\s|$)")
HYBRID_KEX_RE = re.compile(r"(?i)(?:(?<![-])(?:mlkem|kyber|sntrup)|\$\{|['\"](?:auto|default)['\"])")
ENVELOPE_VERSION_RE = re.compile(
    r"(?i)\b(?:envelope|envelope_version|envelopeVersion|algid|alg_id|key_version|wrap_version|format_version)\b"
)
# Whole-file quick prefilter (lowercase literal substrings; C-speed `in` check skips >95% of clean files).
PREFILTER_LITERALS: tuple[str, ...] = (
    "rejectunauthorized",
    "node_tls_reject_unauthorized",
    "insecureskipverify",
    "curl ",
    "curl\t",
    "--no-check-" "cert",
    "sslmode=",
    "tlsv1",
    "versiontls1",
    "createcipheriv",
    "createdecipheriv",
    "newcipher",
    "des.new",
    "des3.new",
    "arc4.new",
    "openssl ",
    "openssl\t",
    "createhash",
    "createhmac",
    "pbkdf2",
    "createsign",
    "hashlib.md5",
    "hmac.new",
    "crypto/" "md5",
    "digest::" "md5",
    "maxversion",
    "maximum_version",
    "ecdhcurve",
    "kexalgorithms",
    "publicencrypt",
    "wrapkey",
    "rsa-oaep",
    "diffiehellman",
    "derivebits",
    "derivekey",
)
# Disjoint single-level balanced-paren argument matcher (linear, no backtracking across calls).
_CALL_ARGS = r"(?:[^()\n]|\([^()\n]{0,120}\)){0,200}"


@dataclass(frozen=True)
class Rule:
    rule_id: str
    severity: str  # "HIGH" | "MEDIUM"
    pattern: re.Pattern[str]
    remedy: str
    exclude_match: re.Pattern[str] | None = None
    require_absent_nearby: re.Pattern[str] | None = None


RULES: tuple[Rule, ...] = (
    Rule(
        rule_id="cert-verification-defeated",
        severity="HIGH",
        pattern=re.compile(
            r"(?:rejectUnauthorized\s*[:=]\s*false\b"
            r"|NODE_TLS_REJECT_UNAUTHORIZED\s*=\s*['\"]?0\b"
            r"|InsecureSkipVerify\s*:\s*true\b"
            r"|verify\s*=\s*False\b"
            r"|\bcurl\s(?:[^\n]{0,200}\s)?(?:-[A-Za-jl-z]{0,16}k[A-Za-z]{0,16}(?![a-zA-Z0-9_=-])|--insecure\b)"
            r"|--no-check-" + r"certificate\b"
            r"|sslmode=(?:disable|allow|prefer|require)\b)"
        ),
        remedy="Enable TLS certificate verification (use CA pinning or verify-full instead of disabling peer verification).",
    ),
    Rule(
        rule_id="legacy-tls",
        severity="HIGH",
        pattern=re.compile(
            r"(?:(?:minVersion|maxVersion|secureProtocol|ssl_protocols|TLSVersion)"
            r"[^\n]{0,60}(?:TLSv1(?:\.0|\.1)?(?![.\\0-9_])|TLSv1_0\b|TLSv1_1\b|TLSv1_1_method\b|TLSv1_method\b)"
            r"|\bPROTOCOL_TLSv1(?:_0|_1)?\b"
            r"|\btls\.VersionTLS1[01]\b)"
        ),
        remedy="Drop TLS 1.0/1.1; prefer TLS 1.3 with hybrid PQC KEX (X25519MLKEM768) and TLS 1.2+ fallback only when required.",
    ),
    Rule(
        rule_id="broken-symmetric-cipher",
        severity="HIGH",
        pattern=re.compile(
            r"(?:(?i:create(?:Cipher|Decipher)iv\s*\(\s*['\"](?:des(?:-[a-z0-9-]+)?|rc4(?:-[a-z0-9-]+)?)['\"])"
            r"|\b(?:des|rc4)\.NewCipher\s*\("
            r"|\b(?:DES|DES3|ARC4)\.new\s*\("
            r"|\bopenssl\s+enc\b[^\n]{0,200}\s-(?:des(?:-ede3)?|rc4)\b)"
        ),
        remedy="Replace broken DES/3DES/RC4 ciphers with AES-256-GCM or ChaCha20-Poly1305 (preserve legacy decrypt paths until existing ciphertexts are re-encrypted).",
    ),
    Rule(
        rule_id="crypto-md5",
        severity="HIGH",
        pattern=re.compile(
            r"(?:(?i:create(?:Hash|Hmac)\s*\(\s*['\"]md5['\"])"
            r"|(?i:pbkdf2(?:Sync|_hmac)?\s*\(" + _CALL_ARGS + r"['\"]md5['\"])"
            r"|(?i:createSign\s*\(\s*['\"](?:RSA-)?md5['\"])"
            r"|hashlib\.md5\s*\(" + _CALL_ARGS +
            r"|(?i:hmac\.new\s*\(" + _CALL_ARGS + r"(?:hashlib\.)?md5\b)"
            r"|['\"]crypto/md5['\"]"
            r"|\bDigest::MD5\b)"
        ),
        exclude_match=re.compile(r"usedforsecurity\s*=\s*False"),
        remedy="Replace MD5 with SHA-256 (or SHA-384/SHA-512).",
    ),
    Rule(
        rule_id="tls13-cap",
        severity="MEDIUM",
        pattern=re.compile(
            r"(?:maxVersion\s*[:=]\s*['\"]TLSv1\.2['\"]"
            r"|MaxVersion\s*[:=]\s*tls\.VersionTLS12\b"
            r"|maximum_version\s*=\s*(?:ssl\.)?TLSVersion\.TLSv1_2\b)"
        ),
        remedy="Remove the TLS 1.2 maximum-version cap so TLS 1.3 and hybrid X25519MLKEM768 can negotiate while preserving TLS 1.2 fallback.",
    ),
    Rule(
        rule_id="weak-symmetric-128",
        severity="MEDIUM",
        pattern=re.compile(
            r"(?:(?i:create(?:Cipher|Decipher)iv\s*\(\s*['\"]aes-128-[a-z0-9-]+['\"])"
            r"|\bopenssl\s+enc\b[^\n]{0,200}\s-aes-128-[a-z0-9-]+\b)"
        ),
        remedy="Upgrade 128-bit symmetric encryption (64-bit Grover PQ floor) to 256-bit (AES-256-GCM or ChaCha20-Poly1305); preserve legacy decrypt paths until existing ciphertexts are re-encrypted.",
    ),
    Rule(
        rule_id="classical-only-kex",
        severity="MEDIUM",
        pattern=re.compile(
            r"(?:ecdhCurve\s*[:=]\s*['\"][^'\"\n]{1,256}['\"]"
            r"|KexAlgorithms[\s=]+['\"]?(?:curve25519-sha256[a-zA-Z0-9@.,_${}-]*|(?:ecdh-sha2-|diffie-hellman-)[a-zA-Z0-9@.,_${}-]+))"
        ),
        exclude_match=HYBRID_KEX_RE,
        remedy="Omit ecdhCurve or use ecdhCurve: 'auto' so OpenSSL 3.5+/Node 24+ negotiates X25519MLKEM768 without crashing Node 20/22 LTS (hardcoding X25519MLKEM768 requires OpenSSL 3.5+ gating); for OpenSSH prefer mlkem768x25519-sha256 / sntrup761x25519-sha512@openssh.com with classical curve25519-sha256 fallback.",
    ),
    Rule(
        rule_id="classical-only-kex",
        severity="MEDIUM",
        pattern=re.compile(
            r"(?i:KexAlgorithms[\s=]+['\"]?-[a-zA-Z0-9@.,_*-]{0,120}(?:mlkem|kyber|sntrup))"
        ),
        remedy="Do not strip hybrid post-quantum KEX algorithms from OpenSSH KexAlgorithms; prefer mlkem768x25519-sha256 / sntrup761x25519-sha512@openssh.com with classical curve25519-sha256 fallback.",
    ),
    Rule(
        rule_id="crypto-sha1-auth",
        severity="MEDIUM",
        pattern=re.compile(
            r"(?:(?i:createHmac\s*\(\s*['\"]sha1['\"])"
            r"|(?i:pbkdf2(?:Sync|_hmac)?\s*\(" + _CALL_ARGS + r"['\"]sha1['\"])"
            r"|(?i:createSign\s*\(\s*['\"](?:RSA-)?sha1['\"])"
            r"|(?i:hmac\.new\s*\(" + _CALL_ARGS + r"(?:hashlib\.)?sha1\b))"
        ),
        remedy="Replace SHA-1 in HMAC/KDF/signing with SHA-256 (or SHA-384/SHA-512), except where an external protocol mandates SHA-1 (e.g., Twilio webhooks or RFC 6238 TOTP).",
    ),
    Rule(
        rule_id="unversioned-key-wrap",
        severity="MEDIUM",
        pattern=re.compile(
            r"(?:\bpublicEncrypt\s*\("
            r"|\bwrapKey\s*\("
            r"|\bRSA-OAEP\b"
            r"|\bdiffieHellman\s*\("
            r"|\bderive(?:Bits|Key)\s*\(" + _CALL_ARGS + r"X25519)"
        ),
        require_absent_nearby=ENVELOPE_VERSION_RE,
        remedy="Wrap asymmetric key-encapsulation output in a versioned envelope (magic + version + algorithm ID) so ML-KEM hybrid migration is non-breaking.",
    ),
)


def _resolve_within_root(root_real: Path, candidate: Path) -> Path | None:
    try:
        resolved = candidate.resolve(strict=True)
    except OSError:
        return None
    try:
        resolved.relative_to(root_real)
    except ValueError:
        return None
    if not resolved.is_file():
        return None
    return resolved


def _is_scannable_name(name: str) -> bool:
    if name in SKIP_FILES:
        return False
    if MINIFIED_JS_RE.search(name):
        return False
    if name in SCANNABLE_NAMES or name.startswith(".env."):
        return True
    return Path(name).suffix.lower() in SCANNABLE_EXTS


def _is_scannable_rel(rel_posix: str) -> bool:
    if not rel_posix or rel_posix.startswith("/"):
        return False
    parts = Path(rel_posix).parts
    if not parts or ".." in parts:
        return False
    if any(part in SKIP_DIRS for part in parts[:-1]):
        return False
    if TEST_FILE_RE.search(rel_posix):
        return False
    return _is_scannable_name(parts[-1])


def _is_comment_line(line: str, is_sql: bool) -> bool:
    if GENERAL_COMMENT_RE.match(line):
        return True
    if is_sql and SQL_COMMENT_RE.match(line):
        return True
    return False


def _normalize_rel_entry(raw: str) -> str:
    rel = raw.strip()
    while rel.startswith("./"):
        rel = rel[2:]
    return rel


def collect_files(
    repo_root: Path,
    files_from: Path | None,
    max_files: int = DEFAULT_MAX_FILES,
) -> tuple[list[tuple[str, Path]], bool]:
    root_real = repo_root.resolve(strict=True)
    results: list[tuple[str, Path]] = []
    seen: set[str] = set()
    truncated = False

    if files_from is not None:
        raw_lines = files_from.read_text(encoding="utf-8").splitlines()
        for raw in raw_lines:
            rel = _normalize_rel_entry(raw)
            if not rel or rel in seen:
                continue
            if not _is_scannable_rel(rel):
                continue
            resolved = _resolve_within_root(root_real, root_real / rel)
            if resolved is None:
                continue
            seen.add(rel)
            results.append((rel, resolved))
        return sorted(results, key=lambda item: item[0]), False

    for dirpath, dirnames, filenames in os.walk(root_real, followlinks=False):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
        cur_dir = Path(dirpath)
        rel_dir = cur_dir.relative_to(root_real)
        for fname in sorted(filenames):
            if not _is_scannable_name(fname):
                continue
            rel = (rel_dir / fname).as_posix() if rel_dir != Path(".") else fname
            if TEST_FILE_RE.search(rel) or rel in seen:
                continue
            candidate = cur_dir / fname
            if candidate.is_symlink():
                resolved = _resolve_within_root(root_real, candidate)
                if resolved is None:
                    continue
            else:
                if not candidate.is_file():
                    continue
                resolved = candidate
            if len(results) >= max_files:
                truncated = True
                return results, truncated
            seen.add(rel)
            results.append((rel, resolved))
    return results, truncated


def scan_file(
    rel_path: str,
    abs_path: Path,
    max_file_bytes: int = DEFAULT_MAX_FILE_BYTES,
) -> tuple[list[dict[str, object]], str | None, int]:
    """Scan one file. Returns (findings, skip_reason, bytes_read)."""
    try:
        st = abs_path.stat()
    except OSError:
        return [], "unreadable", 0
    if st.st_size == 0:
        return [], None, 0
    if st.st_size > max_file_bytes:
        return [], "oversized", 0
    try:
        with abs_path.open("rb") as fh:
            head = fh.read(min(4096, max_file_bytes + 1))
            if len(head) > max_file_bytes:
                return [], "oversized", len(head)
            if b"\x00" in head:
                return [], "binary", len(head)
            tail = fh.read(max(0, max_file_bytes - len(head)) + 1)
            raw = head + tail
            if len(raw) > max_file_bytes:
                return [], "oversized", len(raw)
    except OSError:
        return [], "unreadable", 0

    text = raw.decode("utf-8", errors="replace")
    lower = text.lower()
    if not (
        any(tok in lower for tok in PREFILTER_LITERALS)
        or ("verify" in lower and "false" in lower)
    ):
        return [], None, len(raw)

    is_sql = rel_path.lower().endswith(".sql")
    lines = text.splitlines()
    non_comment_flags = [not _is_comment_line(ln, is_sql) for ln in lines]
    findings: list[dict[str, object]] = []

    for idx, line in enumerate(lines):
        if not non_comment_flags[idx]:
            continue
        emitted_rule_ids: set[str] = set()
        for rule in RULES:
            if rule.rule_id in emitted_rule_ids:
                continue
            matched = False
            for match in rule.pattern.finditer(line):
                if rule.exclude_match is not None and rule.exclude_match.search(match.group(0)):
                    continue
                matched = True
                break
            if not matched:
                continue
            if rule.require_absent_nearby is not None:
                lo = max(0, idx - 3)
                hi = min(len(lines), idx + 4)
                window = "\n".join(lines[i] for i in range(lo, hi) if non_comment_flags[i])
                if rule.require_absent_nearby.search(window):
                    continue
            emitted_rule_ids.add(rule.rule_id)
            findings.append(
                {
                    "path": rel_path,
                    "line": idx + 1,
                    "severity": rule.severity,
                    "rule_id": rule.rule_id,
                    "remedy": rule.remedy,
                }
            )
    return findings, None, len(raw)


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
        "--max-file-bytes",
        type=int,
        default=DEFAULT_MAX_FILE_BYTES,
        help="Skip individual files larger than this byte cap (default: 1 MiB)",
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

    if args.max_file_bytes <= 0:
        print("pqc-posture-check: --max-file-bytes must be positive", file=sys.stderr)
        return 2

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
        targets, truncated = collect_files(repo_root, files_from)
    except (OSError, UnicodeDecodeError) as exc:
        print(f"pqc-posture-check: failed to collect files: {exc}", file=sys.stderr)
        return 2

    all_findings: list[dict[str, object]] = []
    files_scanned = 0
    skipped_oversized = 0
    total_bytes = 0
    for rel_path, abs_path in targets:
        if files_from is None and total_bytes >= DEFAULT_MAX_TOTAL_BYTES:
            truncated = True
            break
        file_findings, skip_reason, nbytes = scan_file(rel_path, abs_path, args.max_file_bytes)
        total_bytes += nbytes
        if skip_reason == "oversized":
            skipped_oversized += 1
        elif skip_reason is None:
            files_scanned += 1
        all_findings.extend(file_findings)

    high_count = sum(1 for f in all_findings if f["severity"] == "HIGH")
    medium_count = sum(1 for f in all_findings if f["severity"] == "MEDIUM")
    total_findings = high_count + medium_count
    failed = (args.strict_all and total_findings > 0) or (args.strict and high_count > 0)
    verdict = "FAIL" if failed else ("PASS" if total_findings == 0 else "ADVISORY")

    if args.json:
        payload = {
            "verdict": verdict,
            "files_scanned": files_scanned,
            "skipped_oversized": skipped_oversized,
            "truncated": truncated,
            "high": high_count,
            "medium": medium_count,
            "findings": all_findings,
        }
        print(json.dumps(payload, indent=2))
    else:
        print(
            f"PQC_POSTURE_CHECK verdict={verdict} files={files_scanned} "
            f"high={high_count} medium={medium_count} "
            f"skipped_oversized={skipped_oversized} truncated={str(truncated).lower()}"
        )
        for finding in all_findings:
            print(
                f"{finding['path']}:{finding['line']} "
                f"[{finding['severity']}] {finding['rule_id']}: {finding['remedy']}"
            )

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
