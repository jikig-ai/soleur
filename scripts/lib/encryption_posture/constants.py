"""Shared constants, enums, regexes, and date helpers for encryption-posture Layer A."""

from __future__ import annotations

import re
from datetime import date

# --- Shared constants --------------------------------------------------------

STORE_KIND_ENUM = {
    "guest-luks-volume",
    "provider-bucket",
    "provider-db",
    "log-sink",
    "secret-store",
}
STORE_CLASS_KIND_ENUM = {"guest-luks-volume", "provider-bucket", "provider-db"}
CERT_VERIFICATION_VALUES = {"on", "off"}
AT_REST_PQC_STATUS_VALUES = {
    "symmetric-256-grover-safe",
    "hybrid-pqc",
    "classical-only",
    "unverified",
    "plaintext-exception",
}
MIN_TLS_VERSION_VALUES = {"1.2", "1.3", "ssh-2", "none"}
PQC_KEX_VALUES = {
    "hybrid-mlkem",
    "hybrid-sntrup",
    "classical-exception",
    "vendor-blocked",
    "n/a-plaintext-exception",
}
ASYM_CLASS_VALUES = {"class-b-kex-escrow", "class-c-signature-pki"}
ASYM_PQC_STATUS_VALUES = {
    "hybrid-pqc",
    "pqc-only",
    "classical-only",
    "vendor-blocked",
    "disabled",
}
PROVIDER_TIER_VALUES = {"tier-1", "tier-2"}
PROVIDER_DPA_STATUS_VALUES = {
    "signed",
    "auto",
    "auto-verification-pending",
    "pending",
    "not-executed",
    "not-in-dpa-table",
}
PROVIDER_STALE_DAYS = 180
PROVIDER_PROCUREMENT_STATUS_VALUES = {"active", "blocked", "probe-only"}
PROVIDER_EXPECTED_KEX_VALUES = {"X25519MLKEM768", "classical", "mixed"}
TLS_ENDPOINT_KEX_VALUES = {"X25519MLKEM768", "classical"}
SSH_ENDPOINT_KEX_VALUES = {
    "mlkem768x25519-sha256",
    "sntrup761x25519-sha512@openssh.com",
    "classical",
}
PROVIDER_AT_REST_PQC_VALUES = {
    "symmetric-256-grover-safe",
    "hybrid-pqc",
    "classical-only",
    "unverified",
    "n/a-no-stored-data",
}
PROVIDER_SIGNING_PQC_VALUES = {
    "hybrid-pqc",
    "classical-only",
    "rsa-1024-upgrade-tracked",
    "vendor-blocked",
    "n/a-no-signing",
}
SOLEUR_ENDPOINT_PROTOCOL_VALUES = {"tls", "ssh"}
SOLEUR_ENDPOINT_PROBE_STATUS_VALUES = {"active", "not-yet-deployed"}
SOLEUR_ENDPOINT_KEX_VALUES = TLS_ENDPOINT_KEX_VALUES | SSH_ENDPOINT_KEX_VALUES

TRACKING_ISSUE_RE = re.compile(r"^#[0-9]+$")
DATE_RE = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")
LIVE_VERIFICATION_RE = re.compile(r"^(available|unavailable:.+)$")
ROADMAP_URL_RE = re.compile(r"^(https://.+|none-published)$")
TARGET_DATE_RE = re.compile(r"^([0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9]{4}-Q[1-4]|[0-9]{4}|unannounced)$")
SAFE_HOST_RE = re.compile(r"^(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z][A-Za-z0-9-]{1,62}$")


def iso_date(value) -> date | None:
    """A real calendar date in exact YYYY-MM-DD form, else None. fullmatch, not `^...$`
    (`$` also matches before a trailing newline); an impossible date such as 2027-02-30
    is None, so the caller reports a FAIL line instead of the sweep dying on a traceback."""
    if not isinstance(value, str) or not DATE_RE.fullmatch(value):
        return None
    try:
        return date.fromisoformat(value)
    except ValueError:
        return None


# Bare "the provider handles it" boilerplate — never a valid attestation, no
# matter how it's worded. Substring match on the lower-cased attestation name
# + evidence string.
BOILERPLATE_PHRASES = (
    "the provider handles it",
    "provider handles",
    "encrypted by default",
)

# does_not_defend must be a real, concrete sentence — not a placeholder.
DENY_DOES_NOT_DEFEND = {"", "none", "n/a", "na", "not applicable"}

STALE_ATTESTATION_DAYS = 365

RESOURCE_RE = re.compile(r'resource\s+"([A-Za-z0-9_]+)"\s+"([A-Za-z0-9_]+)"\s*\{')


# Days before an exception's expires_on at which the sweep starts warning.
EXPIRY_WARN_DAYS = 14

# ADR-140 R3: an exception's expires_on sits at most 90 days from acceptance. The schema
# has no acceptance-date field (R3 deleted accepted_by), so the sweep's own date stands in
# for acceptance: this caps how far out a date may sit (a horizon), not how long a residual
# has been accepted in total. Rolling renewals pass by design; each is a reviewed PR. The
# sweep date is date.today() on the runner (UTC on GitHub-hosted runners) unless --today
# or EP_TODAY is given. (#8620)
EXCEPTION_MAX_DAYS = 90

# Canonical legal docs and their published mirror (#8620, CLO 2026-12-06): readers see
# the mirror, so a docs/legal/<file> citation must resolve in both; a missing mirror file
# FAILs whenever the mirror directory exists.
LEGAL_CANONICAL_PREFIX = "docs/legal/"
LEGAL_MIRROR_PREFIX = "plugins/soleur/docs/pages/legal/"
# An anchor shorter than this matches almost anywhere ("" matches at offset 0), so it
# proves nothing about the claim. Same floor as the ledger's other free-text fields.
MIN_ANCHOR_LEN = 8


# --- Hand-rolled schema validation (no jsonschema dependency) ---------------

REQUIRED_TOP = (
    "schema_version",
    "store_classes",
    "non_store_types",
    "non_iac_stores",
    "stores",
    "connections",
)

# Optional top-level keys (additive; do NOT bump schema_version). #6902/ADR-141:
# live_coverage_floor is a self-declared integer arming the live-coverage floor
# (see check_live_coverage_floor). Absent => 0 => floor inactive.
# #13767/#13768/ADR-343: asymmetric_primitives, providers, and soleur_endpoints extend additively.
OPTIONAL_TOP = (
    "live_coverage_floor",
    "asymmetric_primitives",
    "providers",
    "soleur_endpoints",
)

AT_REST_ALLOWED_KEYS = frozenset(
    {
        "mechanism",
        "evidence",
        "attestation_url",
        "retrieved_on",
        "defends_against",
        "does_not_defend",
        "disclosed_as",
        "live_verification",
        "exception",
        "symmetric_key_bits",
        "pqc_status",
    }
)
IN_TRANSIT_ALLOWED_KEYS = frozenset(
    {
        "tls",
        "cert_verification",
        "does_not_defend",
        "disclosed_as",
        "exception",
        "min_tls_version",
        "pqc_kex",
        "pqc_evidence",
        "pqc_exception",
    }
)
ASYM_REQUIRED_KEYS = (
    "primitive",
    "class",
    "algorithm",
    "pqc_status",
    "enforced_at",
    "does_not_defend",
    "disclosed_as",
)
ASYM_ALLOWED_KEYS = frozenset(ASYM_REQUIRED_KEYS) | {"tracking_issue", "notes"}
PROVIDER_REQUIRED_KEYS = (
    "provider",
    "tier",
    "compliance_posture_key",
    "dpa_status",
    "retrieved_on",
)
PROVIDER_WAVE1_REQUIRED_KEYS = (
    "procurement_status",
    "tls_endpoints",
    "expected_kex_group",
    "at_rest_pqc_status",
    "signing_pqc_status",
    "verify_by",
)
PROVIDER_WAVE1_ALL_KEYS = frozenset(PROVIDER_WAVE1_REQUIRED_KEYS) | {
    "ssh_endpoints",
    "roadmap_url",
    "target_date",
    "contract_renewal_date",
}
PROVIDER_ALLOWED_KEYS = frozenset(PROVIDER_REQUIRED_KEYS) | PROVIDER_WAVE1_ALL_KEYS | {
    "expenses_provider",
    "tracking_issue",
    "notes",
}
TLS_ENDPOINT_ALLOWED_KEYS = frozenset({"host", "port", "expected_kex_group"})
SSH_ENDPOINT_ALLOWED_KEYS = frozenset({"host", "port", "expected_kex_group"})
SOLEUR_ENDPOINT_REQUIRED_KEYS = ("host", "protocol", "expected_kex_group", "probe_status")
SOLEUR_ENDPOINT_ALLOWED_KEYS = frozenset(SOLEUR_ENDPOINT_REQUIRED_KEYS) | {
    "port",
    "tracking_issue",
    "notes",
}


KEY_CHAIN_FIELDS = ("consumer", "token", "secret", "password")
# CTO ruling F25 (#14326): the second key_chain shape, for a count-gated binding whose host read token
# is minted outside Terraform by a wrapper script. Chosen by the binding shape, never by this claim.
WRAPPER_CUSTODY = "wrapper-minted"
WRAPPER_KEY_CHAIN_FIELDS = (
    "consumer",
    "custody",
    "token_variable",
    "template_keys",
    "secret",
    "password",
    "mint_script",
    "wrapper",
)
TEMPLATE_KEYS_FIELDS = ("volume", "token")


EXCEPTION_ALLOWED_KEYS = frozenset(
    {"justification", "tracking_issue", "reevaluate_when", "expires_on"}
)
STORE_ALLOWED_KEYS = frozenset(
    {"store", "kind", "at_rest", "device_binding", "bind_mounted_onto", "records"}
)
CONNECTION_ALLOWED_KEYS = frozenset({"connection", "enforced_at", "in_transit"})
STORE_CLASS_ALLOWED_KEYS = frozenset({"kind", "mechanisms"})


EXPECTED_TEMPLATE_SECTIONS = {"at_rest", "in_transit", "exception"}

