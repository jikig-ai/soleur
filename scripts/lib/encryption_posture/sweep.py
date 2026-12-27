"""Sweep orchestration, row checks, parity table, and template validation."""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from datetime import date, datetime, timezone
from pathlib import Path

from .constants import (
    EXPECTED_TEMPLATE_SECTIONS,
    MIN_ANCHOR_LEN,
    PROVIDER_WAVE1_ALL_KEYS,
    PROVIDER_WAVE1_REQUIRED_KEYS,
)
from .guards_pqc import (
    check_app_layer_envelope,
    check_disclosed_as_resolves,
    check_enforced_at_paths,
    check_exception_block,
    check_legal_corpus_unlinked_pqc,
    check_pqc_overclaim,
    check_provider_managed,
    does_not_defend_check,
)
from .guards_providers import check_providers, check_soleur_endpoints
from .infra import (
    check_live_coverage_floor,
    check_positive_work_floor,
    check_redis_client_dependency,
    check_no_tf_json,
    check_resource_partition,
    find_infra_files,
    find_tf_files,
    read_text,
    scan_tf_inventory,
)
from .luks import (
    check_apparatus_pins,
    check_bind_mounted_luks_row,
    check_consumer_attachment_totality,
    check_luks_row,
    check_password_claims,
)
from .luks_cipher import check_luks_cipher_flags
from .schema import validate_ledger

def check_asymmetric_primitives(
    ledger: dict,
    repo_root: Path,
    cited_line_spans: dict[str, set[tuple[int, int]]],
    fails: list[str],
    *,
    cache: dict | None = None,
) -> None:
    """Validate optional `asymmetric_primitives[]` rows: `does_not_defend`,
    `disclosed_as` resolution + Guard 1 anti-overclaim, and Guard 3 `enforced_at`."""
    if "asymmetric_primitives" not in ledger:
        return
    prims = ledger["asymmetric_primitives"]
    if not prims:
        fails.append(
            "FAIL: asymmetric_primitives[] is empty -> populate asymmetric_primitives[] "
            "in scripts/encryption-posture-ledger.json"
        )
        return
    for row in prims:
        label = f"asymmetric_primitive {row['primitive']}"
        does_not_defend_check(label, row.get("does_not_defend", ""), fails)
        disclosed = row.get("disclosed_as")
        cited_lines: list[str] = []
        check_disclosed_as_resolves(
            label,
            disclosed,
            repo_root,
            fails,
            cache=cache,
            cited_lines=cited_lines,
            cited_line_spans=cited_line_spans,
        )
        pqc_status = row["pqc_status"]
        pqc_tier = "full-pqc" if pqc_status in {"hybrid-pqc", "pqc-only"} else "unverified"
        check_pqc_overclaim(
            label,
            pqc_tier,
            f"asymmetric_primitives pqc_status={pqc_status!r}",
            cited_lines,
            disclosed,
            fails,
        )
        check_enforced_at_paths(label, row["enforced_at"], repo_root, fails)


def check_disclosed_as_not_encrypted(
    store: str, regions: list[str], disclosed, fails: list[str]
) -> None:
    """R5: a plaintext-exception row whose disclosed_as citation resolves to
    text asserting encryption is exactly the `#6588` join gap. `regions` comes
    from check_disclosed_as_resolves() (every occurrence, canonical AND mirror),
    which already reported an unresolvable citation once."""
    # MUTATION-TARGET: MB-11 start
    if any(re.search(r"LUKS|encrypt", r, re.IGNORECASE) for r in regions):
        fails.append(
            f"FAIL: {store} disclosed_as {disclosed} asserts encryption while "
            "mechanism is plaintext-exception -> correct the disclosure to "
            "match reality or fix the mechanism"
        )
    # MUTATION-TARGET: MB-11 end


def check_at_rest(
    row: dict,
    today: date,
    repo_root: Path,
    fails: list[str],
    cache: dict | None = None,
    cited_line_spans: dict[str, set[tuple[int, int]]] | None = None,
) -> None:
    store = row["store"]
    ar = row["at_rest"]
    mech = ar["mechanism"]
    does_not_defend_check(f"{store} at_rest", ar.get("does_not_defend", ""), fails)
    cited_lines: list[str] = []
    regions: list[str] = []
    regions = check_disclosed_as_resolves(store, ar.get("disclosed_as"), repo_root, fails, cache=cache, cited_lines=cited_lines, cited_line_spans=cited_line_spans)
    pqc_status = ar.get("pqc_status")
    if pqc_status == "hybrid-pqc":
        pqc_tier = "full-pqc"
    elif pqc_status == "symmetric-256-grover-safe":
        pqc_tier = "grover-symmetric"
    else:
        pqc_tier = "unverified"
    check_pqc_overclaim(
        store,
        pqc_tier,
        f"at_rest pqc_status={pqc_status!r}",
        cited_lines,
        ar.get("disclosed_as"),
        fails,
    )
    if mech == "plaintext-exception" and pqc_status is not None and pqc_status != "plaintext-exception":
        fails.append(
            f"FAIL: {store} at_rest.mechanism is 'plaintext-exception' but pqc_status "
            f"is {pqc_status!r} -> set pqc_status to 'plaintext-exception'"
        )
    if pqc_status == "plaintext-exception" and mech != "plaintext-exception":
        fails.append(
            f"FAIL: {store} at_rest.pqc_status is 'plaintext-exception' but mechanism "
            f"is {mech!r} -> set mechanism to 'plaintext-exception' or fix pqc_status"
        )
    if (
        mech == "plaintext-exception"
        or pqc_status in {"plaintext-exception", "unverified", "classical-only"}
    ) and "symmetric_key_bits" in ar:
        fails.append(
            f"FAIL: {store} ({pqc_status or mech}) row must not carry symmetric_key_bits "
            "-> omit symmetric_key_bits on plaintext-exception/unverified/classical-only rows"
        )
    if pqc_status in {"symmetric-256-grover-safe", "hybrid-pqc"}:
        bits = ar.get("symmetric_key_bits")
        if not isinstance(bits, int) or isinstance(bits, bool) or bits < 256:
            fails.append(
                f"FAIL: {store} at_rest.pqc_status {pqc_status!r} requires "
                f"symmetric_key_bits >= 256 (got {bits!r}) -> set symmetric_key_bits to 256 "
                "or downgrade pqc_status to 'unverified'"
            )
        if pqc_status == "hybrid-pqc":
            ev = ar.get("evidence")
            if mech == "luks" or not isinstance(ev, str) or len(ev.strip()) < MIN_ANCHOR_LEN:
                fails.append(
                    f"FAIL: {store} at_rest.pqc_status 'hybrid-pqc' requires verified "
                    f"non-luks evidence (>= {MIN_ANCHOR_LEN} chars) -> provide verified "
                    "hybrid-pqc evidence or downgrade pqc_status"
                )
    if mech != "plaintext-exception" and "exception" in ar:
        fails.append(
            f"FAIL: {store} carries an exception block but needs none (mechanism {mech}) "
            "-> if the store really is plaintext, set mechanism: plaintext-exception and "
            "keep the exception; otherwise remove it and record any residual in "
            "does_not_defend"
        )
    if mech == "luks":
        return  # resolved separately by check_luks_row()
    if mech.startswith("provider-managed:"):
        check_provider_managed(store, ar, today, fails)
        return
    if mech == "plaintext-exception":
        check_exception_block(store, ar, today, fails)
        check_disclosed_as_not_encrypted(store, regions, ar.get("disclosed_as"), fails)
        return
    if mech.startswith("app-layer-envelope:"):
        check_app_layer_envelope(store, ar, repo_root, cache if cache is not None else {}, fails)
        return
    fails.append(
        f"FAIL: {store} at_rest.mechanism '{mech}' is not a recognized "
        "mechanism -> use luks | provider-managed:<attestation> | "
        "app-layer-envelope:<scheme> | plaintext-exception"
    )


def check_connection(
    conn: dict,
    today: date,
    repo_root: Path,
    fails: list[str],
    cited_line_spans: dict[str, set[tuple[int, int]]] | None = None,
    cache: dict | None = None,
) -> None:
    label = conn["connection"]
    it = conn["in_transit"]
    does_not_defend_check(f"{label} in_transit", it.get("does_not_defend", ""), fails)
    check_enforced_at_paths(label, conn.get("enforced_at", ""), repo_root, fails)
    # disclosed_as is optional on a connection: an ABSENT key claims nothing, but a
    # present one (even "" or null) is checked like any other.
    regions = []
    if "disclosed_as" in it:
        cited_lines: list[str] = []
        regions = check_disclosed_as_resolves(
            label,
            it["disclosed_as"],
            repo_root,
            fails,
            cache=cache,
            cited_lines=cited_lines,
            cited_line_spans=cited_line_spans,
        )
        pqc_kex = it.get("pqc_kex")
        pqc_tier = "full-pqc" if pqc_kex in {"hybrid-mlkem", "hybrid-sntrup"} else "unverified"
        check_pqc_overclaim(
            label,
            pqc_tier,
            f"in_transit pqc_kex={pqc_kex!r}",
            cited_lines,
            it["disclosed_as"],
            fails,
        )
    if it.get("cert_verification") != "off" and "exception" in it:
        fails.append(
            f"FAIL: {label} in_transit carries an exception block but needs none "
            f"(cert_verification {it.get('cert_verification')}) -> if verification really "
            "is off, set cert_verification: off and keep the exception; otherwise remove "
            "it and record any residual in does_not_defend"
        )
    if it.get("cert_verification") == "off":
        check_exception_block(f"{label} in_transit", it, today, fails)
        if any(re.search(r"LUKS|encrypt|TLS|verifi", r, re.IGNORECASE) for r in regions):
            fails.append(
                f"FAIL: {label} disclosed_as {it.get('disclosed_as')} asserts secure "
                "transport while cert_verification is off -> correct the "
                "disclosure to match reality or fix cert_verification"
            )
    # MUTATION-TARGET: MB-P2 start (owned classical-exception vs vendor-blocked pqc_exception polarity & inverse n/a consistency)
    pqc_kex = it.get("pqc_kex")
    min_tls = it.get("min_tls_version")
    cert_v = it.get("cert_verification")
    has_pqc_exc = "pqc_exception" in it
    if pqc_kex == "classical-exception":
        check_exception_block(f"{label} in_transit", it, today, fails, key="pqc_exception")
    elif has_pqc_exc:
        fails.append(
            f"FAIL: {label} in_transit carries a pqc_exception block while pqc_kex is "
            f"{pqc_kex!r} (only owned classical-exception rows may carry pqc_exception; "
            "vendor-blocked rows must never carry a 90-day merge-freeze clock) -> "
            "remove pqc_exception"
        )
    if pqc_kex == "n/a-plaintext-exception" and cert_v != "off":
        fails.append(
            f"FAIL: {label} in_transit sets pqc_kex 'n/a-plaintext-exception' while "
            f"cert_verification is {cert_v!r} -> use 'n/a-plaintext-exception' only when "
            "cert_verification is 'off'"
        )
    if cert_v == "off" and pqc_kex is not None and pqc_kex != "n/a-plaintext-exception":
        fails.append(
            f"FAIL: {label} in_transit has cert_verification 'off' but pqc_kex is "
            f"{pqc_kex!r} -> set pqc_kex to 'n/a-plaintext-exception'"
        )
    if min_tls == "none" and cert_v != "off":
        fails.append(
            f"FAIL: {label} in_transit sets min_tls_version 'none' while cert_verification "
            f"is {cert_v!r} -> set min_tls_version to 1.2|1.3|ssh-2 or cert_verification 'off'"
        )
    if pqc_kex == "hybrid-mlkem" and min_tls not in {"1.3", "ssh-2"}:
        fails.append(
            f"FAIL: {label} in_transit sets pqc_kex 'hybrid-mlkem' with min_tls_version "
            f"{min_tls!r} -> hybrid-mlkem requires min_tls_version '1.3' or 'ssh-2'"
        )
    if pqc_kex == "hybrid-sntrup" and min_tls != "ssh-2":
        fails.append(
            f"FAIL: {label} in_transit sets pqc_kex 'hybrid-sntrup' with min_tls_version "
            f"{min_tls!r} -> hybrid-sntrup requires min_tls_version 'ssh-2'"
        )
    if pqc_kex in {"vendor-blocked", "hybrid-mlkem", "hybrid-sntrup"}:
        pqc_ev = it.get("pqc_evidence")
        if not isinstance(pqc_ev, str) or len(pqc_ev.strip()) < MIN_ANCHOR_LEN:
            fails.append(
                f"FAIL: {label} in_transit with pqc_kex {pqc_kex!r} requires "
                f"pqc_evidence (>= {MIN_ANCHOR_LEN} chars) -> add pqc_evidence"
            )
    # MUTATION-TARGET: MB-P2 end


def check_pqc_completeness(ledger: dict, fails: list[str]) -> None:
    """All-or-nothing PQC metadata completeness: once any store sets `pqc_status`
    (or any connection sets `pqc_kex`), every sibling row in that array must set
    it too — preventing silent evasion of a 90-day `pqc_exception` clock by
    deleting `pqc_kex` from a single row while keeping minimal legacy fixtures
    backwards-compatible."""
    stores = ledger.get("stores") or []
    if any("pqc_status" in s.get("at_rest", {}) for s in stores):
        for s in stores:
            if "pqc_status" not in s["at_rest"]:
                fails.append(
                    f"FAIL: {s['store']} at_rest omits pqc_status while sibling stores "
                    "populate PQC metadata -> set at_rest.pqc_status on every store"
                )
    conns = ledger.get("connections") or []
    if any("pqc_kex" in c.get("in_transit", {}) for c in conns):
        for c in conns:
            if "pqc_kex" not in c["in_transit"]:
                fails.append(
                    f"FAIL: {c['connection']} in_transit omits pqc_kex while sibling "
                    "connections populate PQC metadata -> set in_transit.pqc_kex on "
                    "every connection"
                )
    provs = ledger.get("providers") or []
    if any(any(k in p for k in PROVIDER_WAVE1_ALL_KEYS) for p in provs):
        for p in provs:
            missing = [k for k in PROVIDER_WAVE1_REQUIRED_KEYS if k not in p]
            if missing:
                fails.append(
                    f"FAIL: provider '{p['provider']}' omits Wave 1 PQC field(s) "
                    f"{missing} while sibling providers populate Wave 1 metadata -> "
                    "set all required Wave 1 fields on every providers[] row"
                )


# --- Parity table (--report) --------------------------------------------------


def print_parity_table(
    ledger: dict, tf_inventory: dict[str, list[str]]
) -> None:
    print("\n-- encryption-posture parity --")
    ledgered_by_type: dict[str, int] = {}
    for s in ledger["stores"]:
        t = s["store"].split(".", 1)[0] if "." in s["store"] else "(non-iac)"
        ledgered_by_type[t] = ledgered_by_type.get(t, 0) + 1
    print(f"{'type':32} {'in *.tf':>8} {'ledgered':>9}")
    for t in sorted(set(tf_inventory) | set(ledgered_by_type)):
        tf_n = len(tf_inventory.get(t, []))
        led_n = ledgered_by_type.get(t, 0)
        print(f"{t:32} {tf_n:>8} {led_n:>9}")
    print(f"non_iac_stores catalog: {len(ledger['non_iac_stores'])}")
    print("\n-- encryption-posture PQC summary --")
    store_pqc: dict[str, int] = {}
    for s in ledger["stores"]:
        k = s["at_rest"].get("pqc_status", "(unset)")
        store_pqc[k] = store_pqc.get(k, 0) + 1
    conn_pqc: dict[str, int] = {}
    for c in ledger["connections"]:
        k = c["in_transit"].get("pqc_kex", "(unset)")
        conn_pqc[k] = conn_pqc.get(k, 0) + 1
    prims = ledger.get("asymmetric_primitives") or []
    prim_pqc: dict[str, int] = {}
    for p in prims:
        k = p["pqc_status"]
        prim_pqc[k] = prim_pqc.get(k, 0) + 1
    provs = ledger.get("providers") or []
    prov_dpa: dict[str, int] = {}
    for p in provs:
        k = p["dpa_status"]
        prov_dpa[k] = prov_dpa.get(k, 0) + 1
    fmt = lambda d: ", ".join(f"{k}={v}" for k, v in sorted(d.items())) or "none"
    print(f"stores.pqc_status ({len(ledger['stores'])}): {fmt(store_pqc)}")
    print(f"connections.pqc_kex ({len(ledger['connections'])}): {fmt(conn_pqc)}")
    print(f"asymmetric_primitives ({len(prims)}): {fmt(prim_pqc)}")
    print(f"providers.dpa_status ({len(provs)}): {fmt(prov_dpa)}")
    soleur_eps = ledger.get("soleur_endpoints") or []
    if soleur_eps:
        sep_status: dict[str, int] = {}
        for ep in soleur_eps:
            k = ep["probe_status"]
            sep_status[k] = sep_status.get(k, 0) + 1
        print(f"soleur_endpoints ({len(soleur_eps)}): {fmt(sep_status)}")


# --- Sweep orchestration ------------------------------------------------------


def run_sweep(
    ledger: dict,
    repo_root: Path,
    today: date,
    report: bool,
    *,
    compliance_posture_rel: str,
    expenses_rel: str,
) -> tuple[list[str], str]:
    fails: list[str] = []
    schema_errs = validate_ledger(ledger)
    if schema_errs:
        for e in schema_errs:
            fails.append(
                f"FAIL: ledger schema: {e} -> fix scripts/encryption-posture-"
                "ledger.json against scripts/encryption-posture-ledger.schema.json"
            )
        summary = (
            f"encryption-posture: schema invalid ({len(schema_errs)} error(s)) "
            "-> FAIL"
        )
        return fails, summary

    cache: dict = {}
    tf_files = find_tf_files(repo_root)
    check_no_tf_json(repo_root, fails)
    infra_files = find_infra_files(repo_root)
    tf_inventory = scan_tf_inventory(tf_files, cache)
    tf_store_count = check_resource_partition(ledger, tf_inventory, fails)
    check_positive_work_floor(ledger, tf_store_count, fails)
    check_redis_client_dependency(ledger, repo_root, fails)
    check_live_coverage_floor(ledger, fails)
    check_pqc_completeness(ledger, fails)
    check_password_claims(ledger, tf_files, cache, fails)
    check_apparatus_pins(ledger, fails)

    stores_by_name: dict[str, list[dict]] = {}
    for row in ledger["stores"]:
        stores_by_name.setdefault(row["store"], []).append(row)

    cited_line_spans: dict[str, set[tuple[int, int]]] = {}
    checked_luks_cipher_files: set[Path] = set()

    for row in ledger["stores"]:
        mech = row["at_rest"]["mechanism"]
        if mech == "luks":
            if row.get("device_binding"):
                check_luks_row(
                    row,
                    tf_files,
                    infra_files,
                    cache,
                    fails,
                    repo_root,
                    checked_luks_cipher_files=checked_luks_cipher_files,
                )
            elif row.get("bind_mounted_onto"):
                check_bind_mounted_luks_row(
                    row,
                    stores_by_name,
                    ledger,
                    tf_inventory,
                    infra_files,
                    cache,
                    fails,
                    repo_root,
                )
            else:
                fails.append(
                    f"FAIL: {row['store']} mechanism:luks requires device_binding"
                    "{volume,attachment,mapper} or bind_mounted_onto"
                    "{mapper,stores,mount_points,enforced_by} -> add device_binding "
                    "(IaC volume) or bind_mounted_onto (non-IaC bind mount) to the stores[] row"
                )
        check_at_rest(
            row, today, repo_root, fails, cache=cache, cited_line_spans=cited_line_spans
        )

    check_consumer_attachment_totality(ledger, tf_files, cache, fails)

    # Belt-and-suspenders Guard 4 sweep across remaining non-test infra files
    check_luks_cipher_flags(
        "infra luksFormat sweep",
        infra_files,
        repo_root,
        cache,
        fails,
        require_non_empty=False,
        checked_files=checked_luks_cipher_files,
    )

    for conn in ledger["connections"]:
        check_connection(
            conn, today, repo_root, fails, cited_line_spans=cited_line_spans, cache=cache
        )

    check_asymmetric_primitives(ledger, repo_root, cited_line_spans, fails, cache=cache)
    check_legal_corpus_unlinked_pqc(repo_root, cited_line_spans, fails, cache=cache)
    check_providers(
        ledger,
        repo_root,
        today,
        fails,
        compliance_posture_rel=compliance_posture_rel,
        expenses_rel=expenses_rel,
    )
    check_soleur_endpoints(ledger, fails)

    n_stores = len(ledger["stores"])
    n_connections = len(ledger["connections"])
    n_unledgered = sum(1 for f in fails if f.startswith("FAIL: unledgered store"))
    status = "PASS" if not fails else "FAIL"
    summary = (
        f"encryption-posture: {n_stores} stores, {n_connections} connections, "
        f"{n_unledgered} unledgered, {len(fails)} failing checks -> {status}"
    )

    if report:
        print_parity_table(ledger, tf_inventory)

    return fails, summary


# --- --check-templates --------------------------------------------------------


def check_templates(repo_root: Path, templates_rel: str) -> int:
    path = repo_root / templates_rel
    if not path.is_file():
        print(
            f"note: {templates_rel} not found -> --check-templates SKIP "
            "(templates not yet present)"
        )
        return 0
    text = read_text(path)
    if "## Encryption Posture" not in text:
        print(
            "note: '## Encryption Posture' heading not yet present in "
            f"{templates_rel} -> --check-templates SKIP (templates not yet present)"
        )
        return 0

    fails: list[str] = []
    blocks = re.findall(r"## Encryption Posture.*?```yaml(.*?)```", text, re.DOTALL)
    if not blocks:
        fails.append(
            "FAIL: --check-templates: '## Encryption Posture' heading present "
            "but no fenced yaml block found -> add a ```yaml block matching "
            "encryption-posture-ledger.schema.json"
        )
    for idx, block in enumerate(blocks):
        top_keys = set(re.findall(r"^([a-z_]+):", block, re.MULTILINE))
        missing = EXPECTED_TEMPLATE_SECTIONS - top_keys
        if missing:
            fails.append(
                f"FAIL: --check-templates: block {idx + 1} missing top-level "
                f"section(s) {sorted(missing)} -> sync {templates_rel} with "
                "encryption-posture-ledger.schema.json"
            )
    for f in fails:
        print(f, file=sys.stderr)
    if fails:
        print(f"encryption-posture --check-templates: {len(fails)} failing -> FAIL")
        return 1
    print(f"encryption-posture --check-templates: {len(blocks)} block(s) OK -> PASS")
    return 0


# --- CLI -----------------------------------------------------------------------


def load_json(path: Path):
    return json.loads(read_text(path))


def main(
    argv: list[str],
    *,
    compliance_posture_rel: str,
    expenses_rel: str,
) -> int:
    parser = argparse.ArgumentParser(
        description="Layer A encryption-posture detector (mechanically resolves "
        "the encryption-posture ledger against real code)."
    )
    parser.add_argument("--repo-sweep", action="store_true", help="Default mode.")
    parser.add_argument(
        "--report", action="store_true", help="repo-sweep + always print the parity table."
    )
    parser.add_argument(
        "--check-templates", action="store_true", help="Validate plan-issue-templates.md blocks."
    )
    parser.add_argument(
        "--json", action="store_true", help="Emit the schema-validated ledger as JSON."
    )
    parser.add_argument("--repo-root", default=".", help="Repo root to scan (default: cwd).")
    parser.add_argument(
        "--ledger", default=None, help="Ledger path (default: <repo-root>/scripts/encryption-posture-ledger.json)."
    )
    parser.add_argument(
        "--templates-file",
        default="plugins/soleur/skills/plan/references/plan-issue-templates.md",
        help="Path (relative to --repo-root) of the templates file for --check-templates.",
    )
    parser.add_argument(
        "--today",
        default=None,
        help="YYYY-MM-DD to treat as 'today' for offline date arithmetic (R3/R9). "
        "Defaults to $EP_TODAY, else the real date.",
    )
    args = parser.parse_args(argv)

    repo_root = Path(args.repo_root).resolve()

    today_str = (
        args.today
        or os.environ.get("EP_TODAY")
        or datetime.now(timezone.utc).date().isoformat()
    )
    try:
        today = date.fromisoformat(today_str)
    except ValueError:
        print(
            f"ERROR: --today value '{today_str}' is not a valid YYYY-MM-DD date",
            file=sys.stderr,
        )
        return 2

    if args.check_templates:
        return check_templates(repo_root, args.templates_file)

    default_ledger = not args.ledger
    ledger_path = (
        Path(args.ledger) if args.ledger else repo_root / "scripts" / "encryption-posture-ledger.json"
    )
    if not ledger_path.is_file():
        if not default_ledger:
            print(f"ERROR: --ledger {ledger_path} not found", file=sys.stderr)
            return 2
        # FAIL, not a graceful skip (#6907). The skip existed while the seed
        # ledger was a separate deliverable; since the sweep blocks merge
        # through `test`, reading a missing ledger as a pass would make
        # deleting it a one-line bypass of the gate.
        print(
            "FAIL: encryption-posture ledger missing "
            "(scripts/encryption-posture-ledger.json absent) -> restore it; "
            "the sweep is merge-blocking and cannot pass without a ledger",
            file=sys.stderr,
        )
        return 1

    try:
        ledger = load_json(ledger_path)
    except (json.JSONDecodeError, OSError) as exc:
        print(
            f"FAIL: ledger {ledger_path} could not be parsed: {exc} -> fix the JSON",
            file=sys.stderr,
        )
        return 1

    if args.json:
        schema_errs = validate_ledger(ledger)
        if schema_errs:
            for e in schema_errs:
                print(f"FAIL: ledger schema: {e}", file=sys.stderr)
            return 1
        print(json.dumps(ledger, indent=2, sort_keys=True))
        return 0

    fails, summary = run_sweep(
        ledger,
        repo_root,
        today,
        report=args.report,
        compliance_posture_rel=compliance_posture_rel,
        expenses_rel=expenses_rel,
    )
    for f in fails:
        print(f, file=sys.stderr)
    print(summary)
    return 0 if not fails else 1

