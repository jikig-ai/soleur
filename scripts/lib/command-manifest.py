#!/usr/bin/env python3
"""RFC 8785 (JCS) canonicalizer, strict pre-parse validator, and grader for
soleur.command_manifest.v1 and read-only soleur.identity_attestation.v1 (Ref #14081).

Zero external dependencies (Python 3 stdlib only, safe under `python3 -I`).
"""

from __future__ import annotations

import argparse
import datetime
import hashlib
import ipaddress
import json
import math
import pathlib
import re
import sys
from typing import Any

MAX_SAFE_INT = 9007199254740991  # 2^53 - 1 (I-JSON / IEEE-754 exact safe int)

CANONICAL_PHASES = frozenset({
    "MGMT_SSH",
    "MGMT_DEPLOY",
    "MGMT_FALLBACK",
    "HOSTKEY_PREP",
    "Q1",
    "Q2",
    "Q3",
    "Q4",
    "F",
    "R",
    "IDENTITY_ATTEST",
    "HOSTKEY_CAPTURE",
    "VERIFY",
    "LB_REPOINT",
    "APEX_UPDATE",
    "RESTORE",
    "DEPLOY_FAILBACK",
    "FINAL_RELEASE",
    "POST_RELEASE_VERIFY",
    "UNPAUSE",
    "LISTENER_HANDOFF",
})

SANCTIONED_COMMAND_KINDS = frozenset({
    "terraform_saved_plan_apply",
    "readback_verify",
    "hostkey_verify",
    "host_quiesce",
})

FORBIDDEN_INPUT_KEYS = frozenset({
    "argv",
    "args",
    "cmd",
    "command",
    "shell",
    "ssh",
    "ssh_cmd",
    "exec",
    "script",
    "raw_argv",
})

FORBIDDEN_DIRECT_TOKENS_RE = re.compile(
    r"(^|\s)(ssh\s+\S|docker\s+exec\b|journalctl\b|hcloud\s+\S|curl\s+-[a-zA-Z]*X\s*(POST|PUT|PATCH|DELETE)\b)",
    re.IGNORECASE,
)

HEX64_RE = re.compile(r"\A[0-9a-f]{64}\Z")
HEX40_RE = re.compile(r"\A[0-9a-f]{40}\Z")
SHA256_DIGEST_RE = re.compile(r"\Asha256:[0-9a-f]{64}\Z")
NUM_STR_RE = re.compile(r"\A[1-9][0-9]*\Z")
SECRET_REF_RE = re.compile(r"\A[A-Z][A-Z0-9_]*\Z")
WORKFLOW_PATH_RE = re.compile(r"\A\.github/workflows/[A-Za-z0-9._-]+\.ya?ml\Z")
UUID_LOWER_RE = re.compile(
    r"\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\Z"
)
SEMVER_RE = re.compile(r"\A[0-9]+\.[0-9]+\.[0-9]+([+-][A-Za-z0-9.-]+)?\Z")
BUNDLE_ID_RE = re.compile(r"\A[A-Za-z0-9._-]{1,128}\Z")
ISO_UTC_RE = re.compile(
    r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\Z"
)

# Max manifest evidence validity window (24h) and clock skew allowance (5m).
MAX_EVIDENCE_TTL = datetime.timedelta(hours=24)
MAX_FUTURE_COLLECTED_SKEW = datetime.timedelta(minutes=5)

# RFC 5737 documentation/test IPv4 ranges allowed alongside public global IPv4s.
RFC5737_TEST_NETS = (
    ipaddress.IPv4Network("192.0.2.0/24"),
    ipaddress.IPv4Network("198.51.100.0/24"),
    ipaddress.IPv4Network("203.0.113.0/24"),
)

# Canonical management-failover infrastructure constants (CTO rulings 2026-12-23).
CANONICAL_MGMT_WORKFLOW = ".github/workflows/web1-mgmt-failover.yml"
def _derive_primary_web_deploy_service() -> str:
    """Derive primary web-host deploy service URL from apps/web-platform/infra/variables.tf (#12910 ratchet)."""
    candidates = [
        pathlib.Path(__file__).resolve().parents[2] / "apps/web-platform/infra/variables.tf",
        pathlib.Path.cwd() / "apps/web-platform/infra/variables.tf",
    ]
    for vars_tf in candidates:
        if not vars_tf.is_file():
            continue
        try:
            for line in vars_tf.read_text(encoding="utf-8").splitlines():
                if line.lstrip().startswith("#"):
                    continue
                if re.search(r'luks_monitor_profile\s*=\s*"primary"', line):
                    m = re.search(r'private_ip\s*=\s*"(10\.0\.1\.[0-9]{1,3})"', line)
                    if m:
                        return f"https://{m.group(1)}:9443"
                    return ""
        except OSError:
            return ""
    return ""


CANONICAL_BASTION_SSH_SERVICE = "ssh://10.0.1.70:22"
CANONICAL_WEB1_DEPLOY_SERVICE = _derive_primary_web_deploy_service()
CANONICAL_WEB2_DEPLOY_SERVICE = "https://10.0.1.11:9443"
CANONICAL_DEPLOY_CA_POOL = "/etc/soleur/webhook-tls-ca.pem"

# Canonical host-key automation & containment constants (Ref #14081, Vehicle #5).
CANONICAL_HOSTKEY_WORKFLOW = ".github/workflows/web1-hostkey-capture.yml"
CANONICAL_HOSTKEY_PIN_PATH = "apps/web-platform/infra/web-1-ssh-host-key.pub"
SHA256_SSH_FP_RE = re.compile(r"\ASHA256:[A-Za-z0-9+/]{43}\Z")
CANONICAL_WEB1_PROVISIONER_COUNT = 28
CANONICAL_WEB2_PROVISIONER_COUNT = 10

# Canonical quiescence, replacement, and LB-transition constants (Ref #14081, Vehicle #2).
CANONICAL_WEB1_KEY = 'web-1'
CANONICAL_QUIESCE_WORKFLOW = ".github/workflows/web1-host-quiesce.yml"
CANONICAL_REPLACE_WORKFLOW = ".github/workflows/web1-host-replace.yml"
CANONICAL_CF_LB_WORKFLOW = ".github/workflows/cf-lb-overlay.yml"
CANONICAL_WEB1_SERVER_ADDR = f'hcloud_server.web["{CANONICAL_WEB1_KEY}"]'
CANONICAL_WEB1_NIC_ADDR = f'hcloud_server_network.web["{CANONICAL_WEB1_KEY}"]'
CANONICAL_WEB1_SERVER_ID_REF = f'{CANONICAL_WEB1_SERVER_ADDR}.id'
CANONICAL_LUKS_ATTACH_ADDR = "hcloud_volume_attachment.workspaces_luks"
CANONICAL_WEB_FW_ADDR = "hcloud_firewall_attachment.web"
CANONICAL_LB_POOL_ADDR = "cloudflare_load_balancer_pool.web_1[0]"
CANONICAL_R_TARGETS = [
    CANONICAL_WEB1_SERVER_ADDR,
    CANONICAL_WEB1_NIC_ADDR,
    CANONICAL_LUKS_ATTACH_ADDR,
    CANONICAL_WEB_FW_ADDR,
]


class ManifestError(Exception):
    def __init__(self, reason: str, detail: str) -> None:
        super().__init__(f"{reason}: {detail}")
        self.reason = reason
        self.detail = detail


def _scan_strings_for_lone_surrogates(text: str) -> None:
    """Scan raw JSON text for lone UTF-16 surrogate escape sequences or raw surrogates."""
    i = 0
    n = len(text)
    in_string = False
    while i < n:
        ch = text[i]
        code = ord(ch)
        if 0xD800 <= code <= 0xDFFF:
            raise ManifestError("lone_surrogate", f"raw surrogate codepoint at offset {i}")
        if not in_string:
            if ch == '"':
                in_string = True
            i += 1
            continue
        if ch == '"':
            in_string = False
            i += 1
            continue
        if ch == "\\":
            if i + 1 >= n:
                raise ManifestError("malformed_json", "unterminated escape")
            nxt = text[i + 1]
            if nxt == "u":
                if i + 6 > n:
                    raise ManifestError("malformed_json", "truncated \\u escape")
                hex4 = text[i + 2 : i + 6]
                try:
                    uval = int(hex4, 16)
                except ValueError as exc:
                    raise ManifestError("malformed_json", f"invalid \\u escape {hex4!r}") from exc
                if 0xD800 <= uval <= 0xDBFF:
                    # Must be immediately followed by a low surrogate \uDC00..\uDFFF.
                    if i + 12 > n or text[i + 6 : i + 8] != "\\u":
                        raise ManifestError(
                            "lone_surrogate", f"unpaired high surrogate \\u{hex4} at offset {i}"
                        )
                    low_hex = text[i + 8 : i + 12]
                    try:
                        low_val = int(low_hex, 16)
                    except ValueError as exc:
                        raise ManifestError("malformed_json", f"invalid \\u escape {low_hex!r}") from exc
                    if not (0xDC00 <= low_val <= 0xDFFF):
                        raise ManifestError(
                            "lone_surrogate",
                            f"high surrogate \\u{hex4} followed by non-low \\u{low_hex}",
                        )
                    i += 12
                    continue
                if 0xDC00 <= uval <= 0xDFFF:
                    raise ManifestError(
                        "lone_surrogate", f"unpaired low surrogate \\u{hex4} at offset {i}"
                    )
                i += 6
                continue
            i += 2
            continue
        i += 1


def strict_parse_bytes(raw: bytes) -> Any:
    if not raw or not raw.strip():
        raise ManifestError("malformed_json", "empty input")
    if raw.startswith(b"\xef\xbb\xbf"):
        raise ManifestError("bom", "UTF-8 BOM is forbidden")
    try:
        text = raw.decode("utf-8", errors="strict")
    except UnicodeDecodeError as exc:
        raise ManifestError("invalid_utf8", str(exc)) from exc

    _scan_strings_for_lone_surrogates(text)

    def _no_dup_pairs(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
        obj: dict[str, Any] = {}
        for k, v in pairs:
            if k in obj:
                raise ManifestError("duplicate_key", f"duplicate key {k!r}")
            obj[k] = v
        return obj

    def _reject_constant(token: str) -> Any:
        raise ManifestError("nonfinite_number", f"forbidden JSON constant {token!r}")

    def _check_ijson_int(s: str) -> int:
        try:
            val = int(s)
        except ValueError as exc:
            raise ManifestError("non_ijson_number", f"integer {s[:32]!r} unparseable") from exc
        if abs(val) > MAX_SAFE_INT:
            raise ManifestError(
                "non_ijson_number", f"integer {s[:32]} exceeds I-JSON safe range ±(2^53 - 1)"
            )
        return val

    def _check_ijson_float(s: str) -> float:
        try:
            val = float(s)
        except ValueError as exc:
            raise ManifestError("nonfinite_number", f"float {s[:32]!r} unparseable") from exc
        if not math.isfinite(val):
            raise ManifestError("nonfinite_number", f"non-finite float {s}")
        return val

    try:
        return json.loads(
            text,
            object_pairs_hook=_no_dup_pairs,
            parse_constant=_reject_constant,
            parse_int=_check_ijson_int,
            parse_float=_check_ijson_float,
        )
    except ManifestError:
        raise
    except (json.JSONDecodeError, RecursionError) as exc:
        raise ManifestError("malformed_json", str(exc)) from exc


def _jcs_string(s: str) -> str:
    out: list[str] = ['"']
    for ch in s:
        o = ord(ch)
        if ch == '"':
            out.append('\\"')
        elif ch == "\\":
            out.append("\\\\")
        elif o == 0x08:
            out.append("\\b")
        elif o == 0x09:
            out.append("\\t")
        elif o == 0x0A:
            out.append("\\n")
        elif o == 0x0C:
            out.append("\\f")
        elif o == 0x0D:
            out.append("\\r")
        elif o < 0x20:
            out.append(f"\\u{o:04x}")
        elif 0xD800 <= o <= 0xDFFF:
            raise ManifestError("lone_surrogate", f"surrogate in string U+{o:04X}")
        else:
            out.append(ch)
    out.append('"')
    return "".join(out)


def _jcs_number(val: int | float) -> str:
    if type(val) is int:
        if abs(val) > MAX_SAFE_INT:
            raise ManifestError("non_ijson_number", f"integer {val} outside safe range")
        return str(val)
    if not math.isfinite(val):
        raise ManifestError("nonfinite_number", f"non-finite number {val}")
    if val == 0.0:
        return "0"
    sign = "-" if val < 0 else ""
    abs_val = abs(val)
    rep = repr(abs_val)
    if "e" in rep or "E" in rep:
        mant, exp_s = rep.lower().split("e", 1)
        exp = int(exp_s)
    else:
        mant = rep
        exp = 0
    if "." in mant:
        int_part, frac_part = mant.split(".", 1)
        digits = int_part + frac_part
        shift = len(frac_part)
    else:
        digits = mant
        shift = 0
    # Strip leading zeros and compute n such that abs_val = 0.<digits> * 10^n
    digits_lstrip = digits.lstrip("0")
    if not digits_lstrip:
        return "0"
    digits_clean = digits_lstrip.rstrip("0")
    trailing_stripped = len(digits_lstrip) - len(digits_clean)
    # Value is int(digits_clean) * 10^(exp - shift + trailing_stripped)
    scale = exp - shift + trailing_stripped
    k = len(digits_clean)
    n = scale + k  # decimal point position from left of digits_clean

    # Exact ECMA-262 Number::toString / RFC 8785 §3.2.2.3
    if k <= n <= 21:
        body = digits_clean + ("0" * (n - k))
    elif 0 < n <= 21:
        body = digits_clean[:n] + "." + digits_clean[n:]
    elif -6 < n <= 0:
        body = "0." + ("0" * (-n)) + digits_clean
    elif k == 1:
        e = n - 1
        e_sign = "+" if e >= 0 else "-"
        body = f"{digits_clean}e{e_sign}{abs(e)}"
    else:
        e = n - 1
        e_sign = "+" if e >= 0 else "-"
        body = f"{digits_clean[0]}.{digits_clean[1:]}e{e_sign}{abs(e)}"
    return sign + body


def jcs_canonicalize(value: Any) -> bytes:
    return _jcs_encode(value).encode("utf-8", errors="strict")


def _jcs_encode(value: Any) -> str:
    if value is None:
        return "null"
    if value is True:
        return "true"
    if value is False:
        return "false"
    if type(value) is int or type(value) is float:
        return _jcs_number(value)
    if type(value) is str:
        return _jcs_string(value)
    if type(value) is list:
        return "[" + ",".join(_jcs_encode(item) for item in value) + "]"
    if type(value) is dict:
        # RFC 8785 §3.2.3: sort object keys by UTF-16 code units.
        items = sorted(value.items(), key=lambda kv: kv[0].encode("utf-16-be"))
        return "{" + ",".join(f"{_jcs_string(k)}:{_jcs_encode(v)}" for k, v in items) + "}"
    raise ManifestError("unsupported_type", f"unsupported JSON type {type(value).__name__}")


def _require_keys(obj: Any, required: set[str], label: str) -> dict[str, Any]:
    if type(obj) is not dict:
        raise ManifestError("invalid_type", f"{label} must be an object")
    keys = set(obj.keys())
    missing = sorted(required - keys)
    if missing:
        raise ManifestError("missing_field", f"{label} missing required field(s): {', '.join(missing)}")
    extra = sorted(keys - required)
    if extra:
        raise ManifestError("unknown_field", f"{label} has unknown field(s): {', '.join(extra)}")
    return obj


def _require_safe_int(val: Any, label: str, minimum: int = 0) -> int:
    if type(val) is not int or abs(val) > MAX_SAFE_INT or val < minimum:
        raise ManifestError("must_be_safe_int", f"{label} must be an exact safe integer >= {minimum}")
    return val


def _require_regex(val: Any, pattern: re.Pattern[str], reason: str, label: str) -> str:
    if type(val) is not str or not pattern.fullmatch(val):
        raise ManifestError(reason, f"{label} failed format validation")
    return val


def _require_nonblank_str(val: Any, reason: str, label: str) -> str:
    if type(val) is not str or not val.strip():
        raise ManifestError(reason, f"{label} must be a non-blank string")
    return val


def _require_public_or_test_ipv4(val: Any, reason: str, label: str) -> str:
    if type(val) is not str:
        raise ManifestError(reason, f"{label} must be a valid IPv4 string")
    try:
        addr = ipaddress.IPv4Address(val)
    except Exception as exc:
        raise ManifestError(reason, f"{label} is not a valid IPv4") from exc
    if (addr.is_global and not addr.is_multicast) or any(addr in net for net in RFC5737_TEST_NETS):
        return val
    raise ManifestError(reason, f"{label} must be a global unicast public (or RFC 5737 test) IPv4, got {val!r}")


def _require_nullable_regex(
    val: Any, pattern: re.Pattern[str], reason: str, label: str
) -> str | None:
    if val is None:
        return None
    return _require_regex(val, pattern, reason, label)


def _parse_iso_utc(val: Any, label: str) -> datetime.datetime:
    s = _require_regex(val, ISO_UTC_RE, "invalid_timestamp", label)
    try:
        return datetime.datetime.fromisoformat(s.replace("Z", "+00:00"))
    except ValueError as exc:
        raise ManifestError("invalid_timestamp", f"{label} is not a valid calendar timestamp") from exc


def _check_inputs_recursive(val: Any, path: str) -> None:
    if type(val) is dict:
        for k, v in val.items():
            if k.lower() in FORBIDDEN_INPUT_KEYS:
                raise ManifestError("forbidden_input_key", f"forbidden input key {path}.{k!r}")
            _check_inputs_recursive(v, f"{path}.{k}")
    elif type(val) is list:
        for idx, item in enumerate(val):
            _check_inputs_recursive(item, f"{path}[{idx}]")
    elif type(val) is str:
        if FORBIDDEN_DIRECT_TOKENS_RE.search(val):
            raise ManifestError("forbidden_direct_argv", f"forbidden direct command token in {path}")
    elif type(val) is float:
        raise ManifestError("must_be_safe_int", f"float not permitted in {path}")


def validate_manifest(obj: Any) -> dict[str, Any]:
    if type(obj) is not dict:
        raise ManifestError("invalid_type", "manifest must be an object")
    if obj.get("schema_version") != "soleur.command_manifest.v1":
        raise ManifestError(
            "invalid_schema_version",
            f"expected soleur.command_manifest.v1, got {obj.get('schema_version')!r}",
        )
    top = _require_keys(
        obj,
        {
            "schema_version",
            "phase",
            "command_index",
            "command",
            "identity",
            "evidence_bundle",
            "parent_run_id",
            "prior_run_id",
            "prior_attestation_sha256",
        },
        "manifest",
    )
    if top["phase"] not in CANONICAL_PHASES:
        raise ManifestError("invalid_phase", f"unknown phase {top['phase']!r}")
    _require_safe_int(top["command_index"], "command_index", minimum=1)
    _require_nullable_regex(top["parent_run_id"], NUM_STR_RE, "invalid_run_id", "parent_run_id")
    _require_nullable_regex(top["prior_run_id"], NUM_STR_RE, "invalid_run_id", "prior_run_id")
    _require_nullable_regex(
        top["prior_attestation_sha256"], HEX64_RE, "invalid_sha256", "prior_attestation_sha256"
    )

    cmd = _require_keys(
        top["command"],
        {
            "kind",
            "workflow",
            "ref",
            "commit_sha",
            "inputs",
            "targets",
            "saved_plan_sha256",
            "secret_refs",
        },
        "command",
    )
    if cmd["kind"] not in SANCTIONED_COMMAND_KINDS:
        raise ManifestError("invalid_command_kind", f"unsupported command.kind {cmd['kind']!r}")
    _require_regex(cmd["workflow"], WORKFLOW_PATH_RE, "invalid_workflow", "command.workflow")
    if cmd["ref"] != "refs/heads/main":
        raise ManifestError("invalid_ref", f"command.ref must be refs/heads/main, got {cmd['ref']!r}")
    _require_regex(cmd["commit_sha"], HEX40_RE, "invalid_commit_sha", "command.commit_sha")

    if type(cmd["inputs"]) is not dict:
        raise ManifestError("invalid_type", "command.inputs must be an object")
    _check_inputs_recursive(cmd["inputs"], "command.inputs")

    if type(cmd["targets"]) is not list or not all(type(t) is str and t for t in cmd["targets"]):
        raise ManifestError("invalid_targets", "command.targets must be a list of non-empty strings")
    if cmd["kind"] == "terraform_saved_plan_apply" and not cmd["targets"]:
        raise ManifestError("invalid_targets", "terraform_saved_plan_apply requires non-empty targets")
    # saved_plan_sha256 is required as a key (null permitted for in-job fresh-plan dispatches;
    # non-null 64-hex binds pre-baked saved-plan bytes in grade).
    _require_nullable_regex(
        cmd["saved_plan_sha256"], HEX64_RE, "invalid_saved_plan_sha256", "command.saved_plan_sha256"
    )

    if type(cmd["secret_refs"]) is not list:
        raise ManifestError("invalid_secret_ref", "command.secret_refs must be a list")
    for sref in cmd["secret_refs"]:
        _require_regex(sref, SECRET_REF_RE, "invalid_secret_ref", "command.secret_refs[]")

    ident = _require_keys(
        top["identity"],
        {
            "identity_phase",
            "old_server_id",
            "new_server_id",
            "computed_server_ref",
            "config_sha",
            "workflow_sha256",
            "rendered_template_sha256",
            "app_image_digest",
            "hetzner_image_id",
            "provider_pins",
        },
        "identity",
    )
    iphase = ident["identity_phase"]
    if iphase not in {"existing", "pre_create", "post_create"}:
        raise ManifestError("invalid_identity_phase", f"unknown identity_phase {iphase!r}")
    _require_nullable_regex(ident["old_server_id"], NUM_STR_RE, "invalid_server_id", "identity.old_server_id")
    _require_nullable_regex(ident["new_server_id"], NUM_STR_RE, "invalid_server_id", "identity.new_server_id")
    if ident["computed_server_ref"] is not None and (
        type(ident["computed_server_ref"]) is not str or not ident["computed_server_ref"]
    ):
        raise ManifestError("invalid_computed_ref", "identity.computed_server_ref must be string or null")
    if iphase == "existing":
        if ident["old_server_id"] is None:
            raise ManifestError(
                "existing_requires_old_server_id",
                "identity.old_server_id must be a numeric string in existing phase",
            )
        if ident["new_server_id"] is not None:
            raise ManifestError(
                "existing_requires_null_new_server_id",
                "identity.new_server_id must be null in existing phase",
            )
    elif iphase == "pre_create":
        if ident["new_server_id"] is not None:
            raise ManifestError(
                "pre_create_requires_null_new_server_id",
                "identity.new_server_id must be null in pre_create phase",
            )
        if not ident["computed_server_ref"]:
            raise ManifestError(
                "pre_create_requires_computed_ref",
                "identity.computed_server_ref must be non-empty in pre_create phase",
            )
    elif iphase == "post_create":
        if ident["new_server_id"] is None:
            raise ManifestError(
                "post_create_requires_new_server_id",
                "identity.new_server_id must be a numeric string in post_create phase",
            )
        if ident["old_server_id"] is not None and ident["new_server_id"] == ident["old_server_id"]:
            raise ManifestError(
                "post_create_requires_distinct_server_id",
                "identity.new_server_id must differ from identity.old_server_id in post_create phase",
            )
    _require_regex(ident["config_sha"], HEX40_RE, "invalid_config_sha", "identity.config_sha")
    _require_regex(ident["workflow_sha256"], HEX64_RE, "invalid_workflow_sha256", "identity.workflow_sha256")
    _require_nullable_regex(
        ident["rendered_template_sha256"], HEX64_RE, "invalid_sha256", "identity.rendered_template_sha256"
    )
    _require_nullable_regex(
        ident["app_image_digest"], SHA256_DIGEST_RE, "invalid_image_digest", "identity.app_image_digest"
    )
    _require_nullable_regex(
        ident["hetzner_image_id"], NUM_STR_RE, "invalid_hetzner_image_id", "identity.hetzner_image_id"
    )
    pins = ident["provider_pins"]
    if type(pins) is not dict or not pins or not all(
        type(k) is str and k and type(v) is str and v for k, v in pins.items()
    ):
        raise ManifestError("invalid_provider_pins", "identity.provider_pins must be a non-empty string map")

    ev = _require_keys(
        top["evidence_bundle"],
        {"bundle_id", "bundle_sha256", "collected_at", "valid_until"},
        "evidence_bundle",
    )
    _require_regex(ev["bundle_id"], BUNDLE_ID_RE, "invalid_bundle_id", "evidence_bundle.bundle_id")
    _require_regex(ev["bundle_sha256"], HEX64_RE, "invalid_sha256", "evidence_bundle.bundle_sha256")
    collected_at = _parse_iso_utc(ev["collected_at"], "evidence_bundle.collected_at")
    valid_until = _parse_iso_utc(ev["valid_until"], "evidence_bundle.valid_until")
    if valid_until <= collected_at:
        raise ManifestError("invalid_validity_bound", "valid_until must be strictly after collected_at")
    if valid_until - collected_at > MAX_EVIDENCE_TTL:
        raise ManifestError("invalid_validity_bound", "evidence_bundle TTL exceeds 24h maximum")

    return top


def validate_attestation(obj: Any) -> dict[str, Any]:
    if type(obj) is not dict:
        raise ManifestError("invalid_type", "attestation must be an object")
    if obj.get("schema_version") != "soleur.identity_attestation.v1":
        raise ManifestError(
            "invalid_schema_version",
            f"expected soleur.identity_attestation.v1, got {obj.get('schema_version')!r}",
        )
    att = _require_keys(
        obj,
        {
            "schema_version",
            "read_only",
            "authorizes_mutation",
            "new_server_id",
            "new_hetzner_image_id",
            "old_hetzner_image_id",
            "config_merge_sha",
            "source_template_sha256",
            "rendered_template_sha256",
            "app_image_digest",
            "terraform_version",
            "provider_pins",
            "primary_render",
            "volume_id",
            "attachment_state",
            "retained_root_disk",
            "primary_ip",
            "apply_epoch",
            "host_name",
            "boot_id",
            "parent_manifest_sha256",
            "run_id",
        },
        "attestation",
    )
    if att["read_only"] is not True or att["authorizes_mutation"] is not False:
        raise ManifestError(
            "attestation_must_be_readonly",
            "soleur.identity_attestation.v1 must carry read_only=true and authorizes_mutation=false",
        )
    _require_regex(att["new_server_id"], NUM_STR_RE, "invalid_server_id", "new_server_id")
    _require_regex(att["new_hetzner_image_id"], NUM_STR_RE, "invalid_hetzner_image_id", "new_hetzner_image_id")
    _require_regex(att["old_hetzner_image_id"], NUM_STR_RE, "invalid_hetzner_image_id", "old_hetzner_image_id")
    _require_regex(att["config_merge_sha"], HEX40_RE, "invalid_config_sha", "config_merge_sha")
    _require_regex(att["source_template_sha256"], HEX64_RE, "invalid_sha256", "source_template_sha256")
    _require_regex(att["rendered_template_sha256"], HEX64_RE, "invalid_sha256", "rendered_template_sha256")
    _require_regex(att["app_image_digest"], SHA256_DIGEST_RE, "invalid_image_digest", "app_image_digest")
    _require_regex(att["terraform_version"], SEMVER_RE, "invalid_terraform_version", "terraform_version")
    pins = att["provider_pins"]
    if type(pins) is not dict or not pins or not all(
        type(k) is str and k and type(v) is str and v for k, v in pins.items()
    ):
        raise ManifestError("invalid_provider_pins", "provider_pins must be a non-empty string map")

    pr = _require_keys(
        att["primary_render"],
        {"volume_id", "luks_profile", "mapper_path", "no_format"},
        "primary_render",
    )
    _require_regex(pr["volume_id"], NUM_STR_RE, "invalid_volume_id", "primary_render.volume_id")
    if pr["luks_profile"] != "primary":
        raise ManifestError("invalid_luks_profile", "primary_render.luks_profile must be 'primary'")
    if pr["mapper_path"] != "/dev/mapper/workspaces":
        raise ManifestError("invalid_mapper_path", "primary_render.mapper_path must be '/dev/mapper/workspaces'")
    if pr["no_format"] is not True:
        raise ManifestError("no_format_required", "primary_render.no_format must be literal true")

    _require_regex(att["volume_id"], NUM_STR_RE, "invalid_volume_id", "volume_id")
    if pr["volume_id"] != att["volume_id"]:
        raise ManifestError(
            "volume_id_mismatch",
            f"primary_render.volume_id {pr['volume_id']!r} != volume_id {att['volume_id']!r}",
        )
    if att["attachment_state"] != "attached":
        raise ManifestError("invalid_attachment_state", "attachment_state must be 'attached'")

    disk = _require_keys(
        att["retained_root_disk"],
        {"id", "state", "size_gb", "image", "attachment", "purpose", "disposition"},
        "retained_root_disk",
    )
    for k in ("id", "state", "image", "attachment", "purpose", "disposition"):
        _require_nonblank_str(disk[k], "invalid_retained_root_disk", f"retained_root_disk.{k}")
    _require_safe_int(disk["size_gb"], "retained_root_disk.size_gb", minimum=1)

    pip = _require_keys(att["primary_ip"], {"id", "address", "attachment"}, "primary_ip")
    _require_regex(pip["id"], NUM_STR_RE, "invalid_primary_ip", "primary_ip.id")
    _require_public_or_test_ipv4(pip["address"], "invalid_primary_ip", "primary_ip.address")
    _require_nonblank_str(pip["attachment"], "invalid_primary_ip", "primary_ip.attachment")

    _require_safe_int(att["apply_epoch"], "apply_epoch", minimum=1)
    _require_nonblank_str(att["host_name"], "invalid_host_name", "host_name")
    _require_regex(att["boot_id"], UUID_LOWER_RE, "invalid_boot_id", "boot_id")
    _require_regex(att["parent_manifest_sha256"], HEX64_RE, "invalid_sha256", "parent_manifest_sha256")
    _require_regex(att["run_id"], NUM_STR_RE, "invalid_run_id", "run_id")
    return att


def check_semantic_allowlist(manifest: dict[str, Any]) -> None:
    phase = manifest["phase"]
    cmd = manifest["command"]
    ident = manifest["identity"]
    inputs = cmd["inputs"]
    targets = cmd["targets"]

    if phase in {"MGMT_SSH", "MGMT_DEPLOY", "MGMT_FALLBACK"}:
        if ident["identity_phase"] != "existing":
            raise ManifestError("semantic_allowlist", f"{phase} requires identity_phase == 'existing'")
        if cmd["workflow"] != CANONICAL_MGMT_WORKFLOW:
            raise ManifestError("semantic_allowlist", f"{phase} workflow must be {CANONICAL_MGMT_WORKFLOW}")
        if cmd["kind"] == "readback_verify":
            if targets != [] or cmd["saved_plan_sha256"] is not None:
                raise ManifestError(
                    "semantic_allowlist",
                    f"{phase} readback_verify requires empty targets and saved_plan_sha256=null",
                )
            expected_route = {"MGMT_SSH": "ssh", "MGMT_DEPLOY": "deploy", "MGMT_FALLBACK": "fallback"}[phase]
            if set(inputs.keys()) != {"route"} or inputs["route"] != expected_route:
                raise ManifestError(
                    "semantic_allowlist",
                    f"{phase} readback_verify inputs must be exactly {{route: {expected_route!r}}}",
                )
            return
        if cmd["kind"] != "terraform_saved_plan_apply":
            raise ManifestError("semantic_allowlist", f"{phase} requires terraform_saved_plan_apply or readback_verify")

    if phase == "MGMT_SSH":
        if targets != ["cloudflare_zero_trust_tunnel_cloudflared_config.web"]:
            raise ManifestError("semantic_allowlist", "MGMT_SSH targets must be exactly tunnel config")
        if set(inputs.keys()) != {"route", "target_service"}:
            raise ManifestError("semantic_allowlist", "MGMT_SSH inputs must be exactly {route, target_service}")
        if inputs["route"] != "ssh" or inputs["target_service"] != CANONICAL_BASTION_SSH_SERVICE:
            raise ManifestError(
                "semantic_allowlist",
                f"MGMT_SSH must target {CANONICAL_BASTION_SSH_SERVICE}",
            )
    elif phase == "MGMT_DEPLOY":
        if targets != ["cloudflare_zero_trust_tunnel_cloudflared_config.web"]:
            raise ManifestError("semantic_allowlist", "MGMT_DEPLOY targets must be exactly tunnel config")
        if set(inputs.keys()) != {"route", "target_service", "ca_pool", "no_tls_verify"}:
            raise ManifestError(
                "semantic_allowlist",
                "MGMT_DEPLOY inputs must be exactly {route, target_service, ca_pool, no_tls_verify}",
            )
        if inputs["route"] != "deploy":
            raise ManifestError("semantic_allowlist", "MGMT_DEPLOY route must be 'deploy'")
        if inputs["target_service"] != CANONICAL_WEB2_DEPLOY_SERVICE:
            raise ManifestError(
                "semantic_allowlist",
                f"MGMT_DEPLOY target_service must be canonical web-2 {CANONICAL_WEB2_DEPLOY_SERVICE} (got {inputs['target_service']!r})",
            )
        if inputs["ca_pool"] != CANONICAL_DEPLOY_CA_POOL:
            raise ManifestError("semantic_allowlist", f"MGMT_DEPLOY ca_pool must be {CANONICAL_DEPLOY_CA_POOL}")
        if inputs["no_tls_verify"] is not False:
            raise ManifestError("semantic_allowlist", "MGMT_DEPLOY no_tls_verify must be literal boolean false")
    elif phase == "MGMT_FALLBACK":
        if targets != ["cloudflare_record.app"]:
            raise ManifestError("semantic_allowlist", "MGMT_FALLBACK targets must be exactly ['cloudflare_record.app']")
        if set(inputs.keys()) != {"route", "proxied", "record_type", "target_host", "target_ipv4"}:
            raise ManifestError(
                "semantic_allowlist",
                "MGMT_FALLBACK inputs must be exactly {route, proxied, record_type, target_host, target_ipv4}",
            )
        if inputs["route"] != "fallback" or inputs["proxied"] is not True or inputs["record_type"] != "A":
            raise ManifestError("semantic_allowlist", "MGMT_FALLBACK must be proxied A record for route 'fallback'")
        if inputs["target_host"] != "web-2":
            raise ManifestError("semantic_allowlist", "MGMT_FALLBACK target_host must be 'web-2'")
        _require_public_or_test_ipv4(inputs["target_ipv4"], "semantic_allowlist", "MGMT_FALLBACK target_ipv4")
    elif phase in {"HOSTKEY_PREP", "HOSTKEY_CAPTURE"}:
        if cmd["workflow"] != CANONICAL_HOSTKEY_WORKFLOW:
            raise ManifestError("semantic_allowlist", f"{phase} workflow must be {CANONICAL_HOSTKEY_WORKFLOW}")
        if cmd["kind"] != "hostkey_verify":
            raise ManifestError("semantic_allowlist", f"{phase} requires command.kind == 'hostkey_verify'")
        if targets != [] or cmd["saved_plan_sha256"] is not None:
            raise ManifestError(
                "semantic_allowlist",
                f"{phase} requires empty targets and saved_plan_sha256=null",
            )
        if cmd["secret_refs"] != []:
            raise ManifestError("semantic_allowlist", f"{phase} requires empty secret_refs (AP-024 read-only)")
        if phase == "HOSTKEY_PREP":
            if ident["identity_phase"] != "existing" or ident["new_server_id"] is not None:
                raise ManifestError(
                    "semantic_allowlist",
                    "HOSTKEY_PREP requires identity_phase == 'existing' and new_server_id == null",
                )
            if manifest["prior_attestation_sha256"] is not None:
                raise ManifestError(
                    "semantic_allowlist",
                    "HOSTKEY_PREP requires prior_attestation_sha256 == null",
                )
            want_keys = {
                "stage",
                "pin_path",
                "allow_tofu",
                "expected_web1_provisioners",
                "expected_web2_provisioners",
            }
            if set(inputs.keys()) != want_keys:
                raise ManifestError(
                    "semantic_allowlist",
                    f"HOSTKEY_PREP inputs must be exactly {sorted(want_keys)}",
                )
            if inputs["stage"] != "prep_containment_check":
                raise ManifestError("semantic_allowlist", "HOSTKEY_PREP stage must be 'prep_containment_check'")
        else:
            if ident["identity_phase"] != "post_create" or ident["new_server_id"] is None:
                raise ManifestError(
                    "semantic_allowlist",
                    "HOSTKEY_CAPTURE requires identity_phase == 'post_create' and non-null new_server_id",
                )
            if manifest["prior_attestation_sha256"] is None:
                raise ManifestError(
                    "semantic_allowlist",
                    "HOSTKEY_CAPTURE requires non-null prior_attestation_sha256",
                )
            if (
                ident["rendered_template_sha256"] is None
                or ident["app_image_digest"] is None
                or ident["hetzner_image_id"] is None
            ):
                raise ManifestError(
                    "semantic_allowlist",
                    "HOSTKEY_CAPTURE requires non-null rendered_template_sha256, app_image_digest, and hetzner_image_id",
                )
            want_keys = {
                "stage",
                "pin_path",
                "pin_pr_number",
                "expected_fingerprint_sha256",
                "admin_ips_vantage_ipv4",
                "web2_identity_sha256",
                "allow_tofu",
                "expected_web1_provisioners",
                "expected_web2_provisioners",
            }
            if set(inputs.keys()) != want_keys:
                raise ManifestError(
                    "semantic_allowlist",
                    f"HOSTKEY_CAPTURE inputs must be exactly {sorted(want_keys)}",
                )
            if inputs["stage"] not in {"post_r_pin_verify", "post_r_parity_verify"}:
                raise ManifestError(
                    "semantic_allowlist",
                    "HOSTKEY_CAPTURE stage must be 'post_r_pin_verify' or 'post_r_parity_verify'",
                )
            _require_safe_int(inputs["pin_pr_number"], "HOSTKEY_CAPTURE pin_pr_number", minimum=1)
            _require_regex(
                inputs["expected_fingerprint_sha256"],
                SHA256_SSH_FP_RE,
                "semantic_allowlist",
                "HOSTKEY_CAPTURE expected_fingerprint_sha256",
            )
            _require_public_or_test_ipv4(
                inputs["admin_ips_vantage_ipv4"],
                "semantic_allowlist",
                "HOSTKEY_CAPTURE admin_ips_vantage_ipv4",
            )
            _require_regex(
                inputs["web2_identity_sha256"],
                HEX64_RE,
                "semantic_allowlist",
                "HOSTKEY_CAPTURE web2_identity_sha256",
            )
        if inputs["pin_path"] != CANONICAL_HOSTKEY_PIN_PATH:
            raise ManifestError(
                "semantic_allowlist",
                f"{phase} pin_path must be {CANONICAL_HOSTKEY_PIN_PATH}",
            )
        if inputs["allow_tofu"] is not False:
            raise ManifestError("semantic_allowlist", f"{phase} allow_tofu must be literal boolean false")
        if (
            type(inputs["expected_web1_provisioners"]) is not int
            or inputs["expected_web1_provisioners"] != CANONICAL_WEB1_PROVISIONER_COUNT
        ):
            raise ManifestError(
                "semantic_allowlist",
                f"{phase} expected_web1_provisioners must be {CANONICAL_WEB1_PROVISIONER_COUNT}",
            )
        if (
            type(inputs["expected_web2_provisioners"]) is not int
            or inputs["expected_web2_provisioners"] != CANONICAL_WEB2_PROVISIONER_COUNT
        ):
            raise ManifestError(
                "semantic_allowlist",
                f"{phase} expected_web2_provisioners must be {CANONICAL_WEB2_PROVISIONER_COUNT}",
            )
    elif phase == "Q4":
        if cmd["workflow"] != CANONICAL_QUIESCE_WORKFLOW:
            raise ManifestError("semantic_allowlist", f"Q4 workflow must be {CANONICAL_QUIESCE_WORKFLOW}")
        if cmd["kind"] != "host_quiesce":
            raise ManifestError("semantic_allowlist", "Q4 requires command.kind == 'host_quiesce'")
        if targets != [] or cmd["saved_plan_sha256"] is not None:
            raise ManifestError(
                "semantic_allowlist",
                "Q4 requires empty targets and saved_plan_sha256=null",
            )
        if cmd["secret_refs"] != []:
            raise ManifestError("semantic_allowlist", "Q4 requires empty secret_refs (AP-024 read-only)")
        if ident["identity_phase"] != "existing" or ident["new_server_id"] is not None:
            raise ManifestError(
                "semantic_allowlist",
                "Q4 requires identity_phase == 'existing' and new_server_id == null",
            )
        if manifest["prior_attestation_sha256"] is not None:
            raise ManifestError("semantic_allowlist", "Q4 requires prior_attestation_sha256 == null")
        want_keys = {
            "stage",
            "b2_bundle_sha256",
            "expected_host",
            "require_actual_off",
            "allow_direct_argv",
        }
        if set(inputs.keys()) != want_keys:
            raise ManifestError("semantic_allowlist", f"Q4 inputs must be exactly {sorted(want_keys)}")
        if inputs["stage"] not in {"pre_quiesce_verify", "q4_offhost_verify"}:
            raise ManifestError(
                "semantic_allowlist",
                "Q4 stage must be 'pre_quiesce_verify' or 'q4_offhost_verify'",
            )
        b2_sha = _require_regex(
            inputs["b2_bundle_sha256"], HEX64_RE, "semantic_allowlist", "Q4 b2_bundle_sha256"
        )
        if b2_sha == manifest["evidence_bundle"]["bundle_sha256"]:
            raise ManifestError(
                "semantic_allowlist",
                "Q4 b2_bundle_sha256 must be distinct from evidence_bundle.bundle_sha256",
            )
        if inputs["expected_host"] != CANONICAL_WEB1_KEY:
            raise ManifestError("semantic_allowlist", f"Q4 expected_host must be {CANONICAL_WEB1_KEY!r}")
        if inputs["require_actual_off"] is not True:
            raise ManifestError("semantic_allowlist", "Q4 require_actual_off must be literal boolean true")
        if inputs["allow_direct_argv"] is not False:
            raise ManifestError("semantic_allowlist", "Q4 allow_direct_argv must be literal boolean false")
    elif phase in {"Q1", "Q2", "IDENTITY_ATTEST", "VERIFY", "POST_RELEASE_VERIFY"}:
        if cmd["kind"] != "readback_verify":
            raise ManifestError("semantic_allowlist", f"{phase} requires command.kind == 'readback_verify'")
        expected_wf = (
            CANONICAL_QUIESCE_WORKFLOW
            if phase in {"Q1", "Q2"}
            else CANONICAL_REPLACE_WORKFLOW
        )
        if cmd["workflow"] != expected_wf:
            raise ManifestError(
                "semantic_allowlist",
                f"{phase} workflow must be {expected_wf}",
            )
        if targets != [] or cmd["saved_plan_sha256"] is not None or cmd["secret_refs"] != []:
            raise ManifestError(
                "semantic_allowlist",
                f"{phase} requires empty targets, saved_plan_sha256=null, and empty secret_refs",
            )
        if phase in {"Q1", "Q2"}:
            if ident["identity_phase"] != "existing" or manifest["prior_attestation_sha256"] is not None:
                raise ManifestError(
                    "semantic_allowlist",
                    f"{phase} requires identity_phase == 'existing' and prior_attestation_sha256 == null",
                )
            want_stage = "q1_freeze_readback" if phase == "Q1" else "q2_drain_readback"
            if set(inputs.keys()) != {"stage", "expected_host"} or inputs["stage"] != want_stage or inputs["expected_host"] != CANONICAL_WEB1_KEY:
                raise ManifestError(
                    "semantic_allowlist",
                    f"{phase} inputs must be exactly {{stage: {want_stage!r}, expected_host: {CANONICAL_WEB1_KEY!r}}}",
                )
        elif phase == "IDENTITY_ATTEST":
            if ident["identity_phase"] != "post_create" or ident["new_server_id"] is None:
                raise ManifestError(
                    "semantic_allowlist",
                    "IDENTITY_ATTEST requires identity_phase == 'post_create' and non-null new_server_id",
                )
            if manifest["prior_attestation_sha256"] is None:
                raise ManifestError(
                    "semantic_allowlist",
                    "IDENTITY_ATTEST requires non-null prior_attestation_sha256",
                )
            if (
                ident["rendered_template_sha256"] is None
                or ident["app_image_digest"] is None
                or ident["hetzner_image_id"] is None
            ):
                raise ManifestError(
                    "semantic_allowlist",
                    "IDENTITY_ATTEST requires non-null rendered_template_sha256, app_image_digest, and hetzner_image_id",
                )
            if set(inputs.keys()) != {"stage", "expected_host"} or inputs["stage"] != "identity_attest_readback" or inputs["expected_host"] != CANONICAL_WEB1_KEY:
                raise ManifestError(
                    "semantic_allowlist",
                    f"IDENTITY_ATTEST inputs must be exactly {{stage: 'identity_attest_readback', expected_host: {CANONICAL_WEB1_KEY!r}}}",
                )
        else:
            if ident["identity_phase"] != "post_create" or manifest["prior_attestation_sha256"] is None:
                raise ManifestError(
                    "semantic_allowlist",
                    f"{phase} requires identity_phase == 'post_create' and non-null prior_attestation_sha256",
                )
            want_stage = "post_r_verify" if phase == "VERIFY" else "post_release_verify"
            want_boundary = "B3" if phase == "VERIFY" else "B5"
            if (
                set(inputs.keys()) != {"stage", "expected_host", "boundary_name"}
                or inputs["stage"] != want_stage
                or inputs["expected_host"] != CANONICAL_WEB1_KEY
                or inputs["boundary_name"] != want_boundary
            ):
                raise ManifestError(
                    "semantic_allowlist",
                    f"{phase} inputs must match stage={want_stage!r}, boundary_name={want_boundary!r}, expected_host={CANONICAL_WEB1_KEY!r}",
                )
    elif phase in {"Q3", "LB_REPOINT", "RESTORE"}:
        if cmd["workflow"] != CANONICAL_CF_LB_WORKFLOW:
            raise ManifestError("semantic_allowlist", f"{phase} workflow must be {CANONICAL_CF_LB_WORKFLOW}")
        if cmd["kind"] != "terraform_saved_plan_apply":
            raise ManifestError("semantic_allowlist", f"{phase} requires command.kind == 'terraform_saved_plan_apply'")
        if targets != [CANONICAL_LB_POOL_ADDR]:
            raise ManifestError("semantic_allowlist", f"{phase} targets must be exactly [{CANONICAL_LB_POOL_ADDR!r}]")
        if phase == "Q3":
            if (
                ident["identity_phase"] != "existing"
                or ident["new_server_id"] is not None
                or manifest["prior_attestation_sha256"] is not None
            ):
                raise ManifestError(
                    "semantic_allowlist",
                    "Q3 requires identity_phase == 'existing', new_server_id == null, and prior_attestation_sha256 == null",
                )
            want_keys = {"transition", "b1_bundle_sha256", "web1_weight", "web2_weight"}
            if set(inputs.keys()) != want_keys or inputs["transition"] != "Q3":
                raise ManifestError("semantic_allowlist", f"Q3 inputs must be exactly {sorted(want_keys)} with transition='Q3'")
            b1_sha = _require_regex(inputs["b1_bundle_sha256"], HEX64_RE, "semantic_allowlist", "Q3 b1_bundle_sha256")
            if b1_sha == manifest["evidence_bundle"]["bundle_sha256"]:
                raise ManifestError(
                    "semantic_allowlist",
                    "Q3 b1_bundle_sha256 must be distinct from evidence_bundle.bundle_sha256",
                )
            if type(inputs["web1_weight"]) is not int or inputs["web1_weight"] != 0 or type(inputs["web2_weight"]) is not int or inputs["web2_weight"] != 1:
                raise ManifestError("semantic_allowlist", "Q3 requires exact integer weights web1_weight=0, web2_weight=1")
        elif phase == "LB_REPOINT":
            if ident["identity_phase"] != "post_create" or manifest["prior_attestation_sha256"] is None:
                raise ManifestError(
                    "semantic_allowlist",
                    "LB_REPOINT requires identity_phase == 'post_create' and non-null prior_attestation_sha256",
                )
            want_keys = {"transition", "b3_bundle_sha256", "new_web1_ipv4", "web1_weight", "web2_weight"}
            if set(inputs.keys()) != want_keys or inputs["transition"] != "LB_REPOINT":
                raise ManifestError("semantic_allowlist", f"LB_REPOINT inputs must be exactly {sorted(want_keys)} with transition='LB_REPOINT'")
            b3_sha = _require_regex(inputs["b3_bundle_sha256"], HEX64_RE, "semantic_allowlist", "LB_REPOINT b3_bundle_sha256")
            if b3_sha == manifest["evidence_bundle"]["bundle_sha256"]:
                raise ManifestError(
                    "semantic_allowlist",
                    "LB_REPOINT b3_bundle_sha256 must be distinct from evidence_bundle.bundle_sha256",
                )
            _require_public_or_test_ipv4(inputs["new_web1_ipv4"], "semantic_allowlist", "LB_REPOINT new_web1_ipv4")
            if type(inputs["web1_weight"]) is not int or inputs["web1_weight"] != 0 or type(inputs["web2_weight"]) is not int or inputs["web2_weight"] != 1:
                raise ManifestError("semantic_allowlist", "LB_REPOINT requires exact integer weights web1_weight=0, web2_weight=1")
        else:
            if ident["identity_phase"] != "post_create" or manifest["prior_attestation_sha256"] is None:
                raise ManifestError(
                    "semantic_allowlist",
                    "RESTORE requires identity_phase == 'post_create' and non-null prior_attestation_sha256",
                )
            want_keys = {"transition", "b4_bundle_sha256", "web1_weight", "web2_weight"}
            if set(inputs.keys()) != want_keys or inputs["transition"] != "RESTORE":
                raise ManifestError("semantic_allowlist", f"RESTORE inputs must be exactly {sorted(want_keys)} with transition='RESTORE'")
            b4_sha = _require_regex(inputs["b4_bundle_sha256"], HEX64_RE, "semantic_allowlist", "RESTORE b4_bundle_sha256")
            if b4_sha == manifest["evidence_bundle"]["bundle_sha256"]:
                raise ManifestError(
                    "semantic_allowlist",
                    "RESTORE b4_bundle_sha256 must be distinct from evidence_bundle.bundle_sha256",
                )
            if type(inputs["web1_weight"]) is not int or inputs["web1_weight"] != 1 or type(inputs["web2_weight"]) is not int or inputs["web2_weight"] != 0:
                raise ManifestError("semantic_allowlist", "RESTORE requires exact integer weights web1_weight=1, web2_weight=0")
    elif phase == "F":
        if cmd["workflow"] != CANONICAL_REPLACE_WORKFLOW:
            raise ManifestError("semantic_allowlist", f"F workflow must be {CANONICAL_REPLACE_WORKFLOW}")
        if cmd["kind"] != "terraform_saved_plan_apply":
            raise ManifestError("semantic_allowlist", "F requires command.kind == 'terraform_saved_plan_apply'")
        if targets != [CANONICAL_LUKS_ATTACH_ADDR]:
            raise ManifestError("semantic_allowlist", f"F targets must be exactly [{CANONICAL_LUKS_ATTACH_ADDR!r}]")
        if ident["identity_phase"] != "existing" or ident["new_server_id"] is not None:
            raise ManifestError(
                "semantic_allowlist",
                "F requires identity_phase == 'existing' and new_server_id == null",
            )
        want_keys = {"q4_exit_bundle_sha256", "expected_volume_id", "detach_mode", "allow_server_mutation"}
        if set(inputs.keys()) != want_keys:
            raise ManifestError("semantic_allowlist", f"F inputs must be exactly {sorted(want_keys)}")
        q4_exit_sha = _require_regex(inputs["q4_exit_bundle_sha256"], HEX64_RE, "semantic_allowlist", "F q4_exit_bundle_sha256")
        if q4_exit_sha == manifest["evidence_bundle"]["bundle_sha256"]:
            raise ManifestError(
                "semantic_allowlist",
                "F q4_exit_bundle_sha256 must be distinct from evidence_bundle.bundle_sha256",
            )
        _require_regex(inputs["expected_volume_id"], NUM_STR_RE, "semantic_allowlist", "F expected_volume_id")
        if inputs["detach_mode"] != "removed_destroy_true":
            raise ManifestError("semantic_allowlist", "F detach_mode must be 'removed_destroy_true'")
        if inputs["allow_server_mutation"] is not False:
            raise ManifestError("semantic_allowlist", "F allow_server_mutation must be literal boolean false")
    elif phase == "R":
        if cmd["workflow"] != CANONICAL_REPLACE_WORKFLOW:
            raise ManifestError("semantic_allowlist", f"R workflow must be {CANONICAL_REPLACE_WORKFLOW}")
        if cmd["kind"] != "terraform_saved_plan_apply":
            raise ManifestError("semantic_allowlist", "R requires command.kind == 'terraform_saved_plan_apply'")
        if targets != CANONICAL_R_TARGETS:
            raise ManifestError("semantic_allowlist", "R targets must match exact 4-member canonical replacement set")
        if (
            ident["identity_phase"] != "pre_create"
            or ident["old_server_id"] is None
            or ident["new_server_id"] is not None
            or ident["computed_server_ref"] != CANONICAL_WEB1_SERVER_ID_REF
        ):
            raise ManifestError(
                "semantic_allowlist",
                "R requires identity_phase='pre_create', non-null old_server_id, new_server_id=null, and canonical computed_server_ref",
            )
        if (
            ident["rendered_template_sha256"] is None
            or ident["app_image_digest"] is None
            or ident["hetzner_image_id"] is None
        ):
            raise ManifestError(
                "semantic_allowlist",
                "R requires non-null rendered_template_sha256, app_image_digest, and hetzner_image_id",
            )
        want_keys = {
            "f_unassigned_bundle_sha256",
            "expected_volume_id",
            "expected_placement_group_id",
            "shutdown_before_deletion",
            "keep_disk",
            "automount",
            "prevent_destroy",
        }
        if set(inputs.keys()) != want_keys:
            raise ManifestError("semantic_allowlist", f"R inputs must be exactly {sorted(want_keys)}")
        f_unassigned_sha = _require_regex(inputs["f_unassigned_bundle_sha256"], HEX64_RE, "semantic_allowlist", "R f_unassigned_bundle_sha256")
        if f_unassigned_sha == manifest["evidence_bundle"]["bundle_sha256"]:
            raise ManifestError(
                "semantic_allowlist",
                "R f_unassigned_bundle_sha256 must be distinct from evidence_bundle.bundle_sha256",
            )
        _require_regex(inputs["expected_volume_id"], NUM_STR_RE, "semantic_allowlist", "R expected_volume_id")
        _require_regex(inputs["expected_placement_group_id"], NUM_STR_RE, "semantic_allowlist", "R expected_placement_group_id")
        if inputs["shutdown_before_deletion"] is not False:
            raise ManifestError("semantic_allowlist", "R shutdown_before_deletion must be literal boolean false")
        if inputs["keep_disk"] is not True:
            raise ManifestError("semantic_allowlist", "R keep_disk must be literal boolean true")
        if inputs["automount"] is not False:
            raise ManifestError("semantic_allowlist", "R automount must be literal boolean false")
        if inputs["prevent_destroy"] is not True:
            raise ManifestError("semantic_allowlist", "R prevent_destroy must be literal boolean true")
    elif phase == "APEX_UPDATE":
        if cmd["workflow"] != CANONICAL_REPLACE_WORKFLOW:
            raise ManifestError("semantic_allowlist", f"APEX_UPDATE workflow must be {CANONICAL_REPLACE_WORKFLOW}")
        if cmd["kind"] != "terraform_saved_plan_apply":
            raise ManifestError("semantic_allowlist", "APEX_UPDATE requires command.kind == 'terraform_saved_plan_apply'")
        if targets != ["cloudflare_record.app"]:
            raise ManifestError("semantic_allowlist", "APEX_UPDATE targets must be exactly ['cloudflare_record.app']")
        if (
            ident["identity_phase"] != "post_create"
            or ident["new_server_id"] is None
            or manifest["prior_attestation_sha256"] is None
        ):
            raise ManifestError(
                "semantic_allowlist",
                "APEX_UPDATE requires identity_phase == 'post_create', non-null new_server_id, and non-null prior_attestation_sha256",
            )
        want_keys = {"route", "proxied", "record_type", "target_host", "target_ipv4", "lb_exit_bundle_sha256"}
        if set(inputs.keys()) != want_keys:
            raise ManifestError("semantic_allowlist", f"APEX_UPDATE inputs must be exactly {sorted(want_keys)}")
        if inputs["route"] != "apex_primary" or inputs["proxied"] is not True or inputs["record_type"] != "A":
            raise ManifestError("semantic_allowlist", "APEX_UPDATE must be proxied A record for route 'apex_primary'")
        if inputs["target_host"] != CANONICAL_WEB1_KEY:
            raise ManifestError("semantic_allowlist", f"APEX_UPDATE target_host must be {CANONICAL_WEB1_KEY!r}")
        _require_public_or_test_ipv4(inputs["target_ipv4"], "semantic_allowlist", "APEX_UPDATE target_ipv4")
        lb_exit_sha = _require_regex(
            inputs["lb_exit_bundle_sha256"], HEX64_RE, "semantic_allowlist", "APEX_UPDATE lb_exit_bundle_sha256"
        )
        if lb_exit_sha == manifest["evidence_bundle"]["bundle_sha256"]:
            raise ManifestError(
                "semantic_allowlist",
                "APEX_UPDATE lb_exit_bundle_sha256 must be distinct from evidence_bundle.bundle_sha256",
            )
    elif phase == "DEPLOY_FAILBACK":
        if cmd["workflow"] != CANONICAL_REPLACE_WORKFLOW:
            raise ManifestError("semantic_allowlist", f"DEPLOY_FAILBACK workflow must be {CANONICAL_REPLACE_WORKFLOW}")
        if cmd["kind"] != "terraform_saved_plan_apply":
            raise ManifestError("semantic_allowlist", "DEPLOY_FAILBACK requires command.kind == 'terraform_saved_plan_apply'")
        if targets != ["cloudflare_zero_trust_tunnel_cloudflared_config.web"]:
            raise ManifestError("semantic_allowlist", "DEPLOY_FAILBACK targets must be exactly tunnel config")
        if (
            ident["identity_phase"] != "post_create"
            or ident["new_server_id"] is None
            or manifest["prior_attestation_sha256"] is None
        ):
            raise ManifestError(
                "semantic_allowlist",
                "DEPLOY_FAILBACK requires identity_phase == 'post_create', non-null new_server_id, and non-null prior_attestation_sha256",
            )
        want_keys = {
            "route",
            "target_service",
            "ca_pool",
            "no_tls_verify",
            "allow_ssh_failback",
            "restore_readback_bundle_sha256",
        }
        if set(inputs.keys()) != want_keys:
            raise ManifestError("semantic_allowlist", f"DEPLOY_FAILBACK inputs must be exactly {sorted(want_keys)}")
        if inputs["route"] != "deploy_failback":
            raise ManifestError("semantic_allowlist", "DEPLOY_FAILBACK route must be 'deploy_failback'")
        if not CANONICAL_WEB1_DEPLOY_SERVICE or inputs["target_service"] != CANONICAL_WEB1_DEPLOY_SERVICE:
            raise ManifestError(
                "semantic_allowlist",
                f"DEPLOY_FAILBACK target_service must be canonical {CANONICAL_WEB1_DEPLOY_SERVICE or '<unresolved>'} (got {inputs['target_service']!r})",
            )
        if inputs["ca_pool"] != CANONICAL_DEPLOY_CA_POOL:
            raise ManifestError("semantic_allowlist", f"DEPLOY_FAILBACK ca_pool must be {CANONICAL_DEPLOY_CA_POOL}")
        if inputs["no_tls_verify"] is not False:
            raise ManifestError("semantic_allowlist", "DEPLOY_FAILBACK no_tls_verify must be literal boolean false")
        if inputs["allow_ssh_failback"] is not False:
            raise ManifestError("semantic_allowlist", "DEPLOY_FAILBACK allow_ssh_failback must be literal boolean false")
        rst_rb_sha = _require_regex(
            inputs["restore_readback_bundle_sha256"],
            HEX64_RE,
            "semantic_allowlist",
            "DEPLOY_FAILBACK restore_readback_bundle_sha256",
        )
        if rst_rb_sha == manifest["evidence_bundle"]["bundle_sha256"]:
            raise ManifestError(
                "semantic_allowlist",
                "DEPLOY_FAILBACK restore_readback_bundle_sha256 must be distinct from evidence_bundle.bundle_sha256",
            )
    elif phase == "FINAL_RELEASE":
        if cmd["workflow"] != CANONICAL_REPLACE_WORKFLOW:
            raise ManifestError("semantic_allowlist", f"FINAL_RELEASE workflow must be {CANONICAL_REPLACE_WORKFLOW}")
        if cmd["kind"] != "readback_verify":
            raise ManifestError("semantic_allowlist", "FINAL_RELEASE requires command.kind == 'readback_verify'")
        if targets != [] or cmd["saved_plan_sha256"] is not None or cmd["secret_refs"] != []:
            raise ManifestError(
                "semantic_allowlist",
                "FINAL_RELEASE requires empty targets, saved_plan_sha256=null, and empty secret_refs",
            )
        if (
            ident["identity_phase"] != "post_create"
            or ident["new_server_id"] is None
            or manifest["prior_attestation_sha256"] is None
            or ident["rendered_template_sha256"] is None
            or ident["app_image_digest"] is None
            or ident["hetzner_image_id"] is None
        ):
            raise ManifestError(
                "semantic_allowlist",
                "FINAL_RELEASE requires post_create identity with non-null server/template/image/attestation bindings",
            )
        want_keys = {
            "stage",
            "expected_host",
            "release_sha",
            "allow_web2_exception",
            "deploy_failback_readback_sha256",
        }
        if set(inputs.keys()) != want_keys:
            raise ManifestError("semantic_allowlist", f"FINAL_RELEASE inputs must be exactly {sorted(want_keys)}")
        if inputs["stage"] != "final_release_gate":
            raise ManifestError("semantic_allowlist", "FINAL_RELEASE stage must be 'final_release_gate'")
        if inputs["expected_host"] != CANONICAL_WEB1_KEY:
            raise ManifestError("semantic_allowlist", f"FINAL_RELEASE expected_host must be {CANONICAL_WEB1_KEY!r}")
        rel_sha = _require_regex(inputs["release_sha"], HEX40_RE, "semantic_allowlist", "FINAL_RELEASE release_sha")
        if rel_sha != cmd["commit_sha"]:
            raise ManifestError("semantic_allowlist", "FINAL_RELEASE release_sha must equal command.commit_sha")
        if inputs["allow_web2_exception"] is not False:
            raise ManifestError("semantic_allowlist", "FINAL_RELEASE allow_web2_exception must be literal boolean false")
        df_rb_sha = _require_regex(
            inputs["deploy_failback_readback_sha256"],
            HEX64_RE,
            "semantic_allowlist",
            "FINAL_RELEASE deploy_failback_readback_sha256",
        )
        if df_rb_sha == manifest["evidence_bundle"]["bundle_sha256"]:
            raise ManifestError(
                "semantic_allowlist",
                "FINAL_RELEASE deploy_failback_readback_sha256 must be distinct from evidence_bundle.bundle_sha256",
            )
    elif phase == "UNPAUSE":
        if cmd["workflow"] != CANONICAL_REPLACE_WORKFLOW:
            raise ManifestError("semantic_allowlist", f"UNPAUSE workflow must be {CANONICAL_REPLACE_WORKFLOW}")
        if cmd["kind"] != "readback_verify":
            raise ManifestError("semantic_allowlist", "UNPAUSE requires command.kind == 'readback_verify'")
        if targets != [] or cmd["saved_plan_sha256"] is not None or cmd["secret_refs"] != []:
            raise ManifestError(
                "semantic_allowlist",
                "UNPAUSE requires empty targets, saved_plan_sha256=null, and empty secret_refs",
            )
        if (
            ident["identity_phase"] != "post_create"
            or ident["new_server_id"] is None
            or manifest["prior_attestation_sha256"] is None
        ):
            raise ManifestError(
                "semantic_allowlist",
                "UNPAUSE requires identity_phase == 'post_create', non-null new_server_id, and non-null prior_attestation_sha256",
            )
        want_keys = {
            "stage",
            "expected_host",
            "b5_bundle_sha256",
            "require_b5_inventory_match",
            "allow_partial_unpause",
        }
        if set(inputs.keys()) != want_keys:
            raise ManifestError("semantic_allowlist", f"UNPAUSE inputs must be exactly {sorted(want_keys)}")
        if inputs["stage"] != "unpause_gate":
            raise ManifestError("semantic_allowlist", "UNPAUSE stage must be 'unpause_gate'")
        if inputs["expected_host"] != CANONICAL_WEB1_KEY:
            raise ManifestError("semantic_allowlist", f"UNPAUSE expected_host must be {CANONICAL_WEB1_KEY!r}")
        b5_sha = _require_regex(
            inputs["b5_bundle_sha256"], HEX64_RE, "semantic_allowlist", "UNPAUSE b5_bundle_sha256"
        )
        if b5_sha == manifest["evidence_bundle"]["bundle_sha256"]:
            raise ManifestError(
                "semantic_allowlist",
                "UNPAUSE b5_bundle_sha256 must be distinct from evidence_bundle.bundle_sha256",
            )
        if inputs["require_b5_inventory_match"] is not True:
            raise ManifestError("semantic_allowlist", "UNPAUSE require_b5_inventory_match must be literal boolean true")
        if inputs["allow_partial_unpause"] is not False:
            raise ManifestError("semantic_allowlist", "UNPAUSE allow_partial_unpause must be literal boolean false")
    else:
        raise ManifestError(
            "semantic_allowlist",
            f"no semantic allowlist registered for phase {phase!r} (fail closed)",
        )


def _read_bytes(path: str) -> bytes:
    try:
        with open(path, "rb") as fh:
            return fh.read()
    except OSError as exc:
        raise ManifestError("io_error", str(exc)) from exc


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="RFC 8785 JCS command manifest validator and grader")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_can = sub.add_parser("canonicalize")
    p_can.add_argument("file")

    p_dig = sub.add_parser("digest")
    p_dig.add_argument("file")

    p_vm = sub.add_parser("validate-manifest")
    p_vm.add_argument("file")

    p_va = sub.add_parser("validate-attestation")
    p_va.add_argument("file")

    p_gr = sub.add_parser("grade")
    p_gr.add_argument("file")
    p_gr.add_argument("--expected-sha256", default=None)
    p_gr.add_argument("--phase", default=None)
    p_gr.add_argument("--expected-kind", default=None)
    p_gr.add_argument("--commit-sha", default=None)
    p_gr.add_argument("--workflow-sha256", default=None)
    p_gr.add_argument("--eligibility-file", default=None)
    p_gr.add_argument("--attestation-file", default=None)
    p_gr.add_argument("--evidence-file", default=None)
    p_gr.add_argument("--web2-identity-file", default=None)
    p_gr.add_argument("--graded-plan-sha256", default=None)
    p_gr.add_argument("--applied-plan-sha256", default=None)
    p_gr.add_argument("--now", default=None)

    args = parser.parse_args(argv)
    try:
        raw = _read_bytes(args.file)
        parsed = strict_parse_bytes(raw)

        if args.cmd == "canonicalize":
            sys.stdout.buffer.write(jcs_canonicalize(parsed))
            return 0

        if args.cmd == "validate-manifest":
            validate_manifest(parsed)
            print("PASS schema=soleur.command_manifest.v1")
            return 0

        if args.cmd == "validate-attestation":
            validate_attestation(parsed)
            print("PASS schema=soleur.identity_attestation.v1 read_only=true")
            return 0

        if args.cmd == "digest":
            manifest = validate_manifest(parsed)
            canon = jcs_canonicalize(manifest)
            print(hashlib.sha256(canon).hexdigest())
            return 0

        if args.cmd == "grade":
            manifest = validate_manifest(parsed)
            canon = jcs_canonicalize(manifest)
            digest = hashlib.sha256(canon).hexdigest()

            if args.phase is not None and manifest["phase"] != args.phase:
                raise ManifestError(
                    "phase_mismatch",
                    f"manifest phase {manifest['phase']!r} != requested {args.phase!r}",
                )
            if args.expected_kind is not None:
                if args.expected_kind not in SANCTIONED_COMMAND_KINDS or manifest["command"]["kind"] != args.expected_kind:
                    raise ManifestError(
                        "command_kind_mismatch",
                        f"manifest command.kind {manifest['command']['kind']!r} != expected {args.expected_kind!r}",
                    )
            if args.expected_sha256 is not None:
                if not HEX64_RE.fullmatch(args.expected_sha256) or digest != args.expected_sha256:
                    raise ManifestError(
                        "digest_mismatch",
                        f"recomputed {digest} != expected {args.expected_sha256}",
                    )
            check_semantic_allowlist(manifest)

            now_dt = (
                _parse_iso_utc(args.now, "--now")
                if args.now is not None
                else datetime.datetime.now(datetime.timezone.utc)
            )
            collected_at = _parse_iso_utc(
                manifest["evidence_bundle"]["collected_at"], "evidence_bundle.collected_at"
            )
            valid_until = _parse_iso_utc(
                manifest["evidence_bundle"]["valid_until"], "evidence_bundle.valid_until"
            )
            if collected_at > now_dt + MAX_FUTURE_COLLECTED_SKEW:
                raise ManifestError(
                    "evidence_bundle_future",
                    f"collected_at {collected_at.isoformat()} exceeds current time + 5m skew",
                )
            if now_dt >= valid_until:
                raise ManifestError(
                    "evidence_bundle_expired",
                    f"current time {now_dt.isoformat()} >= valid_until {valid_until.isoformat()}",
                )

            if args.commit_sha is not None:
                if not HEX40_RE.fullmatch(args.commit_sha) or manifest["command"]["commit_sha"] != args.commit_sha:
                    raise ManifestError(
                        "commit_sha_mismatch",
                        f"manifest commit_sha {manifest['command']['commit_sha']!r} != runtime {args.commit_sha!r}",
                    )
            if args.workflow_sha256 is not None:
                if not HEX64_RE.fullmatch(args.workflow_sha256) or manifest["identity"]["workflow_sha256"] != args.workflow_sha256:
                    raise ManifestError(
                        "workflow_sha256_mismatch",
                        f"manifest workflow_sha256 {manifest['identity']['workflow_sha256']!r} != runtime {args.workflow_sha256!r}",
                    )
            if args.eligibility_file is not None:
                elig_parsed = strict_parse_bytes(_read_bytes(args.eligibility_file))
                elig_sha = hashlib.sha256(jcs_canonicalize(elig_parsed)).hexdigest()
                want_bundle_sha = manifest["evidence_bundle"]["bundle_sha256"]
                if elig_sha != want_bundle_sha:
                    raise ManifestError(
                        "eligibility_hash_mismatch",
                        f"sha256(jcs(eligibility)) {elig_sha} != evidence_bundle.bundle_sha256 {want_bundle_sha}",
                    )
            if args.attestation_file is not None:
                att_parsed = strict_parse_bytes(_read_bytes(args.attestation_file))
                att = validate_attestation(att_parsed)
                att_sha = hashlib.sha256(jcs_canonicalize(att)).hexdigest()
                want_att_sha = manifest["prior_attestation_sha256"]
                if want_att_sha is None or att_sha != want_att_sha:
                    raise ManifestError(
                        "attestation_hash_mismatch",
                        f"sha256(jcs(attestation)) {att_sha} != prior_attestation_sha256 {want_att_sha!r}",
                    )
                ident = manifest["identity"]
                mismatches: list[str] = []
                if att["new_server_id"] != ident["new_server_id"]:
                    mismatches.append("new_server_id")
                if att["config_merge_sha"] != ident["config_sha"]:
                    mismatches.append("config_merge_sha")
                if att["rendered_template_sha256"] != ident["rendered_template_sha256"]:
                    mismatches.append("rendered_template_sha256")
                if att["app_image_digest"] != ident["app_image_digest"]:
                    mismatches.append("app_image_digest")
                if att["new_hetzner_image_id"] != ident["hetzner_image_id"]:
                    mismatches.append("new_hetzner_image_id")
                if att["provider_pins"] != ident["provider_pins"]:
                    mismatches.append("provider_pins")
                if manifest["phase"] in {
                    "HOSTKEY_CAPTURE",
                    "IDENTITY_ATTEST",
                    "VERIFY",
                    "LB_REPOINT",
                    "APEX_UPDATE",
                    "RESTORE",
                    "DEPLOY_FAILBACK",
                    "FINAL_RELEASE",
                    "POST_RELEASE_VERIFY",
                    "UNPAUSE",
                }:
                    if att["host_name"] not in {'web-1', 'soleur-web-1'}:
                        mismatches.append("host_name")
                if manifest["phase"] == "HOSTKEY_CAPTURE":
                    if att["primary_ip"]["address"] != manifest["command"]["inputs"]["admin_ips_vantage_ipv4"]:
                        mismatches.append("primary_ip.address")
                elif manifest["phase"] == "APEX_UPDATE":
                    if att["primary_ip"]["address"] != manifest["command"]["inputs"]["target_ipv4"]:
                        mismatches.append("primary_ip.address")
                if mismatches:
                    raise ManifestError(
                        "attestation_identity_mismatch",
                        f"attestation fields disagree with manifest: {', '.join(mismatches)}",
                    )
            if args.evidence_file is not None:
                ev_parsed = strict_parse_bytes(_read_bytes(args.evidence_file))
                ev_sha = hashlib.sha256(jcs_canonicalize(ev_parsed)).hexdigest()
                want_ev_sha = manifest["evidence_bundle"]["bundle_sha256"]
                if ev_sha != want_ev_sha:
                    raise ManifestError(
                        "evidence_hash_mismatch",
                        f"sha256(jcs(evidence)) {ev_sha} != evidence_bundle.bundle_sha256 {want_ev_sha}",
                    )
                if manifest["phase"] == "HOSTKEY_CAPTURE":
                    if type(ev_parsed) is not dict:
                        raise ManifestError(
                            "evidence_manifest_mismatch",
                            "HOSTKEY_CAPTURE evidence must be an object",
                        )
                    hk_in = manifest["command"]["inputs"]
                    off_ev = ev_parsed.get("offhost_emission")
                    adm_ev = ev_parsed.get("admin_ips_comparison")
                    pr_ev = ev_parsed.get("pin_pr")
                    if (
                        type(off_ev) is not dict
                        or type(adm_ev) is not dict
                        or type(pr_ev) is not dict
                        or off_ev.get("fingerprint_sha256") != hk_in["expected_fingerprint_sha256"]
                        or adm_ev.get("fingerprint_sha256") != hk_in["expected_fingerprint_sha256"]
                        or adm_ev.get("target_ipv4") != hk_in["admin_ips_vantage_ipv4"]
                        or pr_ev.get("pr_body_fingerprint_sha256") != hk_in["expected_fingerprint_sha256"]
                        or pr_ev.get("pr_number") != hk_in["pin_pr_number"]
                    ):
                        raise ManifestError(
                            "evidence_manifest_mismatch",
                            "HOSTKEY_CAPTURE evidence fingerprint, vantage IPv4, or pin_pr_number disagrees with manifest inputs",
                        )
                elif manifest["phase"] == "Q4":
                    if type(ev_parsed) is not dict:
                        raise ManifestError(
                            "evidence_manifest_mismatch",
                            "Q4 evidence must be an object",
                        )
                    q4_in = manifest["command"]["inputs"]
                    q1_ev = ev_parsed.get("q1")
                    b2_ev = ev_parsed.get("b2")
                    q4_ev = ev_parsed.get("q4")
                    if (
                        type(q1_ev) is not dict
                        or type(b2_ev) is not dict
                        or type(q4_ev) is not dict
                        or b2_ev.get("bundle_sha256") != q4_in["b2_bundle_sha256"]
                        or q4_ev.get("expected_host") != CANONICAL_WEB1_KEY
                        or q4_ev.get("stage") != q4_in["stage"]
                    ):
                        raise ManifestError(
                            "evidence_manifest_mismatch",
                            "Q4 evidence q1, b2.bundle_sha256, q4.expected_host, or q4.stage disagrees with manifest inputs",
                        )
                    q1_verified_at = _parse_iso_utc(
                        q1_ev.get("verified_at"), "evidence.q1.verified_at"
                    )
                    if (
                        q1_verified_at > now_dt + MAX_FUTURE_COLLECTED_SKEW
                        or q1_verified_at > collected_at + MAX_FUTURE_COLLECTED_SKEW
                        or q1_verified_at >= valid_until
                        or (collected_at - q1_verified_at) > MAX_EVIDENCE_TTL
                    ):
                        raise ManifestError(
                            "evidence_timestamp_out_of_bounds",
                            "Q4 evidence q1.verified_at is outside valid bounds relative to now and evidence_bundle",
                        )
            if args.web2_identity_file is not None:
                w2_parsed = strict_parse_bytes(_read_bytes(args.web2_identity_file))
                w2_sha = hashlib.sha256(jcs_canonicalize(w2_parsed)).hexdigest()
                want_w2_sha = manifest["command"]["inputs"].get("web2_identity_sha256")
                if want_w2_sha is None or w2_sha != want_w2_sha:
                    raise ManifestError(
                        "web2_identity_hash_mismatch",
                        f"sha256(jcs(web2_identity)) {w2_sha} != command.inputs.web2_identity_sha256 {want_w2_sha!r}",
                    )

            if args.graded_plan_sha256 is not None or args.applied_plan_sha256 is not None:
                if manifest["command"]["kind"] != "terraform_saved_plan_apply":
                    raise ManifestError(
                        "command_kind_mismatch",
                        f"plan-hash binding requires command.kind == 'terraform_saved_plan_apply', got {manifest['command']['kind']!r}",
                    )
                if not args.graded_plan_sha256 or not args.applied_plan_sha256:
                    raise ManifestError(
                        "plan_hash_mismatch",
                        "both --graded-plan-sha256 and --applied-plan-sha256 must be supplied together",
                    )
                saved = manifest["command"]["saved_plan_sha256"]
                if (
                    not HEX64_RE.fullmatch(args.graded_plan_sha256)
                    or not HEX64_RE.fullmatch(args.applied_plan_sha256)
                    or args.graded_plan_sha256 != args.applied_plan_sha256
                    or (saved is not None and args.graded_plan_sha256 != saved)
                ):
                    raise ManifestError(
                        "plan_hash_mismatch",
                        "SHA256(graded plan) != SHA256(applied plan) or != manifest.command.saved_plan_sha256",
                    )

            print(
                f"PASS phase={manifest['phase']} command_index={manifest['command_index']} "
                f"command_manifest_sha256={digest} valid_until={manifest['evidence_bundle']['valid_until']}"
            )
            return 0

    except RecursionError:
        print("HOLD reason=nesting_too_deep detail=JSON nesting depth exceeded", file=sys.stderr)
        return 1
    except ManifestError as exc:
        print(f"HOLD reason={exc.reason} detail={exc.detail}", file=sys.stderr)
        return 1
    return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
