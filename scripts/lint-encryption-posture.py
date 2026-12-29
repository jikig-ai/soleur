#!/usr/bin/env python3
"""Layer A encryption-posture detector (ADR-140).

Loads `scripts/encryption-posture-ledger.json` (schema:
`scripts/encryption-posture-ledger.schema.json`) and mechanically resolves every
claim it makes against real code. This is a SECURITY GATE, not a documentation
lint: the headline failure mode it exists to catch is a ledger row asserting
`mechanism: luks` for a volume that is actually plaintext, citing a SIBLING
volume's LUKS apparatus by name-similarity (the `#6588` class — `hcloud_volume.
workspaces` sits beside `hcloud_volume.workspaces_luks`, and any name/mount-path
join lets the plaintext row cite the encrypted sibling's evidence and PASS).
See ADR-140 and `knowledge-base/project/plans/
2026-07-23-feat-encryption-posture-design-time-default-plan.md` (Plan Review
Revisions R1-R11) for the full design rationale.

Modes
-----
--repo-sweep (default)  Load + schema-validate the ledger, run every check below.
                        Exit 0 = PASS, non-zero = FAIL. One `FAIL: <what> -> <fix>`
                        line per violation (stderr) + a summary line (stdout).
--report                Same as --repo-sweep, plus always prints a parity table
                        (*.tf resource-type inventory vs. ledgered rows).
--check-templates       Validates the (not-yet-landed) `## Encryption Posture`
                        blocks in plan-issue-templates.md against this schema's
                        field set. SKIPs gracefully (exit 0) until Phase 5 lands
                        the heading.
--json                  Emits the schema-validated ledger as JSON to stdout (the
                        single-parser contract Layer B shells out to).

Checks implemented (each independently mutation-testable; see
lint-encryption-posture.test.sh's `--mutation`-style battery MB-1..MB-16, MB-P1..MB-P10)
--------------------------------------------------------------------------------------
  a. Three-way *.tf resource-type partition (R7): every `resource "<type>"`
     found under apps/*/infra/**/*.tf (and top-level infra/**/*.tf, if present)
     must be classified in ledger.store_classes or ledger.non_store_types, else
     FAIL fail-closed. A store_classes instance absent from ledger.stores FAILs
     "unledgered store".
  b. Volume-identity binding for mechanism:luks (R1 — the headline check):
     resolved ONLY via the row's device_binding (volume + attachment + mapper
     addresses), never by name similarity. See check_luks_row().
  c. provider-managed:<attestation> requires a named attestation + URL +
     retrieved_on; boilerplate ("the provider handles it" etc.) and staleness
     (>365 days, R9) both FAIL.
  d. plaintext-exception / cert_verification:off / owned classical-exception
     require an exception/pqc_exception block with justification, tracking_issue
     (^#\\d+$), reevaluate_when, expires_on; an expired exception FAILs, and so
     does an expires_on more than EXCEPTION_MAX_DAYS (90) after the sweep date
     (R3's horizon cap, #8620; offline date arithmetic only), or one that is not
     a real calendar date. An exception/pqc_exception block on a row that needs
     none (including vendor-blocked connections) FAILs too (#8620, #13767).
  e. disclosed_as (R5): every value other than not-publicly-claimed, on every
     store mechanism, connection, and asymmetric primitive carrying the key,
     must be a docs/legal/<file>:<anchor> citation (relative, normalised, no
     symlink in the path, anchor >= 8 characters) that resolves in the canonical
     file AND in its published mirror plugins/soleur/docs/pages/legal/<file>; a
     missing mirror file FAILs whenever that mirror directory exists (#8620). A
     plaintext-exception row whose anchor (any occurrence, canonical or mirror)
     sits in text asserting encryption FAILs (the exact `#6588` join gap); so
     does a cert_verification:off connection whose anchor asserts secure
     transport.
  f. does_not_defend is mandatory and rejected when empty/none/n/a (NOT a
     verbatim-restatement regex — R10 deleted that as a vacuous semantic check).
  g. Positive-work floor (R8): expected store count is computed from a *.tf
     scan + the committed non_iac_stores catalog, NEVER from the ledger's own
     row count (so deleting a row cannot silently lower the floor).
  h. Hermeticity: no network calls, no `gh`/`curl`, no reads outside --repo-root.
  i. Guard 1 — PQC anti-overclaim & pqc_exception polarity (ADR-343, MB-P1/MB-P1b/MB-P2):
     fails if any unverified row cites PQC wording in docs/legal/ or its mirror,
     if any unlinked legal doc passage matches PQC wording (including multi-line
     wraps, HTML comments/tags, CommonMark escapes, NFKC/ZWSP), or if owned vs.
     vendor-blocked pqc_exception / min_tls_version / completeness rules fail.
  j. Guard 2 — Provider DPA, expenses & Wave 1 PQC parity (ADR-343, MB-P3/MB-P4/MB-P4b/MB-P8/MB-P9/MB-P10):
     cross-checks providers[] against Vendor DPA Status (preventing cross-vendor
     laundering, not-in-dpa-table dodges, and omitted open DPAs), Tier-1
     Recurring expenses (active-status allowlist + not-in-expenses dodge guard),
     180-day retrieved_on freshness with 14-day advance warnings, Wave 1
     expected_kex_group vs tls_endpoints[] parity, endpoint dedupe, blocked-row
     non-procured enforcement, 180-day verify_by horizon + advisory expiry
     warnings, and soleur_endpoints[] semantics.
  k. Guard 3 — Code resolution (ADR-343, MB-P5/MB-P6): resolves every explicit
     repo-relative code path in connections[].enforced_at and
     asymmetric_primitives[].enforced_at (blocking self-certification/docs/tests)
     and verifies app-layer-envelope:<scheme> evidence anchor(s) in
     comment-stripped non-test application code.
  l. Guard 4 — LUKS cipher/key-size guard (ADR-343, MB-P7/MB-P7b): unconditionally
     rejects weak --cipher/-c (other than aes-xts-plain64) or --key-size/-s (other
     than 512) AND requires explicit --cipher + --key-size pinning across every
     non-test cryptsetup luksFormat site.

Exit codes: 0 PASS (or a graceful skip), 1 one or more FAIL, 2 argument/IO error.
"""

from __future__ import annotations

import importlib.util
import sys
from datetime import date
from pathlib import Path

# Keep 1-hop KB path literals visible in the entrypoint for test-affected-kb-consumers.
COMPLIANCE_POSTURE_REL = "knowledge-base/legal/compliance-posture.md"
EXPENSES_REL = "knowledge-base/operations/expenses.md"

# Conditional bootstrap: if PYTHONPATH already provides `encryption_posture` (e.g. from a
# mutation overlay in lint-encryption-posture.test.sh), do NOT shadow it with scripts/lib/.
if importlib.util.find_spec("encryption_posture") is None:
    _LIB_DIR = str(Path(__file__).resolve().parent / "lib")
    if _LIB_DIR not in sys.path:
        sys.path.insert(0, _LIB_DIR)

from encryption_posture import (
    ASYM_ALLOWED_KEYS,
    ASYM_CLASS_VALUES,
    ASYM_PQC_STATUS_VALUES,
    AT_REST_ALLOWED_KEYS,
    AT_REST_PQC_STATUS_VALUES,
    CERT_VERIFICATION_VALUES,
    CONNECTION_ALLOWED_KEYS,
    EXCEPTION_ALLOWED_KEYS,
    IN_TRANSIT_ALLOWED_KEYS,
    LEGAL_CANONICAL_PREFIX,
    LEGAL_MIRROR_PREFIX,
    MIN_TLS_VERSION_VALUES,
    PQC_KEX_VALUES,
    PROVIDER_ALLOWED_KEYS,
    PROVIDER_AT_REST_PQC_VALUES,
    PROVIDER_DPA_STATUS_VALUES,
    PROVIDER_EXPECTED_KEX_VALUES,
    PROVIDER_PROCUREMENT_STATUS_VALUES,
    PROVIDER_SIGNING_PQC_VALUES,
    PROVIDER_TIER_VALUES,
    PROVIDER_WAVE1_REQUIRED_KEYS,
    ROADMAP_URL_RE,
    SAFE_HOST_RE,
    SOLEUR_ENDPOINT_ALLOWED_KEYS,
    SOLEUR_ENDPOINT_KEX_VALUES,
    SOLEUR_ENDPOINT_PROBE_STATUS_VALUES,
    SOLEUR_ENDPOINT_PROTOCOL_VALUES,
    SSH_ENDPOINT_ALLOWED_KEYS,
    SSH_ENDPOINT_KEX_VALUES,
    STORE_ALLOWED_KEYS,
    STORE_CLASS_KIND_ENUM,
    STORE_KIND_ENUM,
    TARGET_DATE_RE,
    TLS_ENDPOINT_ALLOWED_KEYS,
    TLS_ENDPOINT_KEX_VALUES,
    _ENFORCED_AT_PATH_RE,
    _LEGAL_CORPUS_EXTS,
    _TRAILING_PATH_PUNCT,
    _extract_luksformat_invocations,
    _is_test_file,
    check_legal_corpus_unlinked_pqc,
    check_templates,
    find_infra_files,
    hcl_views,
    read_text,
    validate_ledger,
)
from encryption_posture.sweep import (
    load_json,
    main as _main,
    run_sweep as _run_sweep,
)

__all__ = [
    "ASYM_ALLOWED_KEYS", "ASYM_CLASS_VALUES", "ASYM_PQC_STATUS_VALUES",
    "AT_REST_ALLOWED_KEYS", "AT_REST_PQC_STATUS_VALUES", "CERT_VERIFICATION_VALUES",
    "COMPLIANCE_POSTURE_REL", "CONNECTION_ALLOWED_KEYS", "EXCEPTION_ALLOWED_KEYS",
    "EXPENSES_REL", "IN_TRANSIT_ALLOWED_KEYS", "LEGAL_CANONICAL_PREFIX",
    "LEGAL_MIRROR_PREFIX", "MIN_TLS_VERSION_VALUES", "PQC_KEX_VALUES",
    "PROVIDER_ALLOWED_KEYS", "PROVIDER_AT_REST_PQC_VALUES", "PROVIDER_DPA_STATUS_VALUES",
    "PROVIDER_EXPECTED_KEX_VALUES", "PROVIDER_PROCUREMENT_STATUS_VALUES",
    "PROVIDER_SIGNING_PQC_VALUES", "PROVIDER_TIER_VALUES", "PROVIDER_WAVE1_REQUIRED_KEYS",
    "ROADMAP_URL_RE", "SAFE_HOST_RE", "SOLEUR_ENDPOINT_ALLOWED_KEYS",
    "SOLEUR_ENDPOINT_KEX_VALUES", "SOLEUR_ENDPOINT_PROBE_STATUS_VALUES",
    "SOLEUR_ENDPOINT_PROTOCOL_VALUES", "SSH_ENDPOINT_ALLOWED_KEYS",
    "SSH_ENDPOINT_KEX_VALUES", "STORE_ALLOWED_KEYS", "STORE_CLASS_KIND_ENUM",
    "STORE_KIND_ENUM", "TARGET_DATE_RE", "TLS_ENDPOINT_ALLOWED_KEYS",
    "TLS_ENDPOINT_KEX_VALUES",
    "_ENFORCED_AT_PATH_RE", "_LEGAL_CORPUS_EXTS", "_TRAILING_PATH_PUNCT",
    "_extract_luksformat_invocations", "_is_test_file", "check_legal_corpus_unlinked_pqc",
    "check_templates", "find_infra_files", "hcl_views", "load_json", "main",
    "read_text", "run_sweep", "validate_ledger",
]


def run_sweep(
    ledger: dict, repo_root: Path, today: date, report: bool
) -> tuple[list[str], str]:
    return _run_sweep(
        ledger,
        repo_root,
        today,
        report,
        compliance_posture_rel=COMPLIANCE_POSTURE_REL,
        expenses_rel=EXPENSES_REL,
    )


def main(argv: list[str]) -> int:
    return _main(
        argv,
        compliance_posture_rel=COMPLIANCE_POSTURE_REL,
        expenses_rel=EXPENSES_REL,
    )


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
