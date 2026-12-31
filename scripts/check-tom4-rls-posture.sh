#!/usr/bin/env bash
# check-tom4-rls-posture.sh — mechanical gate over the RLS posture that
# `knowledge-base/legal/data-processing-agreement-template.md` warrants to
# counterparties (Schedule 4 TOM categories 4 and 7, and the §9 access-control
# bullet). Schedule 4 becomes Annex II to the Module 2/3 SCCs on execution, so
# every table name and predicate in it is a contractual representation.
#
# WHY THIS EXISTS. The instrument previously asserted `auth.uid() = user_id` RLS
# on `tc_acceptances`, a table that runs RLS-enabled with ZERO policies, and
# attributed `auth.uid() = founder_id` to `scope_grants` and `audit_byok_use`,
# a predicate both lost at migration `059_workspace_keyed_rls_sweep`. Both
# survived prose review. The CLO ruling at
# `knowledge-base/legal/audits/2026-09-15-clo-ruling-dpa-schedule-4-tom-4-rls-posture.md`
# requires this gate as the anti-recurrence measure: the enumeration of table
# names stays in the instrument, and a name may not enter it without a pinned
# invariant here.
#
# TWO MEASUREMENT RULES, each earned by a wrong reading during that ruling:
#
#   (1) NET OF DROPS, KEYED BY POLICY NAME — never a cumulative count. A
#       `DROP POLICY` + `CREATE POLICY` pair leaves the count identical and the
#       predicate inverted. That is exactly how the founder-keyed claim survived
#       a count-based check twice, by two independent readers.
#   (2) REPLAY IN STATEMENT ORDER, not file-at-a-time by statement kind. The
#       corpus idiom is `DROP POLICY IF EXISTS x ON t;` immediately followed by
#       `CREATE POLICY x ON t`. A two-pass scan applies the drop AFTER the
#       create and reports a live policy as absent.
#
# The instrument self-test at A0 refuses to run unless the parser finds policies
# on five tables that certainly have them. An enumeration of things that LACK a
# property fails by failing to FIND the property, which is byte-identical to
# absence — so this script may not report an absence it has not first proven it
# can detect a presence with.
#
# Usage:  bash scripts/check-tom4-rls-posture.sh [--verbose] [--root <dir>]
#         --root points the gate at a COPY of the tree. It exists so
#         check-tom4-rls-posture.test.sh can drive every assertion red against a
#         throwaway copy without ever mutating the real migration corpus. A guard
#         that has never been driven red is vacuous, and mutating live migrations
#         to prove it reddens is not an acceptable way to find out.
# Exit:   0 = PASS, 1 = one or more assertions FAILED, 2 = instrument self-test
#         failed (no verdict was obtained — this is NOT a pass).

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT" || { printf 'FATAL: cannot cd to repo root\n' >&2; exit 2; }

VERBOSE=0
ROOT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --verbose) VERBOSE=1; shift ;;
    --root)    ROOT="${2:-}"; shift 2 ;;
    *) printf 'unknown argument: %s\n' "$1" >&2; exit 2 ;;
  esac
done
if [[ -n "$ROOT" ]]; then
  # Absolute only: the script has already cd'd to REPO_ROOT, so a relative
  # --root would silently resolve against the real tree instead of the copy.
  [[ "$ROOT" == /* ]] || { printf 'FATAL: --root must be an absolute path, got %s\n' "$ROOT" >&2; exit 2; }
  cd "$ROOT" || { printf 'FATAL: --root %s is not a directory\n' "$ROOT" >&2; exit 2; }
fi

python3 - "$VERBOSE" <<'PYEOF'
import collections, glob, os, re, sys

VERBOSE = sys.argv[1] == "1"
MIGDIR  = "apps/web-platform/supabase/migrations"
DPA     = "knowledge-base/legal/data-processing-agreement-template.md"
REGISTER= "knowledge-base/legal/article-30-register.md"
DPD     = "docs/legal/data-protection-disclosure.md"
DPD_MIR = "plugins/soleur/docs/pages/legal/data-protection-disclosure.md"

FAILURES = []
ASSERTED = 0

def check(aid, ok, what, fix):
    """Record one assertion. Never routes through a helper it backstops."""
    global ASSERTED
    ASSERTED += 1
    if ok:
        if VERBOSE:
            sys.stdout.write("  ok   %-4s %s\n" % (aid, what))
    else:
        FAILURES.append((aid, what, fix))
        sys.stderr.write("FAIL: %s %s -> %s\n" % (aid, what, fix))

# ---------------------------------------------------------------- corpus read
def read(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()

def strip_comments(text):
    """Remove `-- ...` line comments and /* ... */ blocks. A commented-out
    CREATE POLICY is not a policy, and migration 038's prose about
    FORCE ROW LEVEL SECURITY is not a FORCE clause."""
    text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
    return "\n".join(re.sub(r'--.*$', '', line) for line in text.splitlines())

MIGRATIONS = sorted(
    m for m in glob.glob(os.path.join(MIGDIR, "*.sql"))
    # Up-migrations only: a .down.sql undoes state that was never applied here.
    if not re.search(r'\.down\.sql$|rollback', os.path.basename(m), re.I)
)
if len(MIGRATIONS) < 100:
    sys.stderr.write("INSTRUMENT: only %d migrations found under %s — refusing "
                     "to report a verdict\n" % (len(MIGRATIONS), MIGDIR))
    raise SystemExit(2)

RAW     = {m: read(m) for m in MIGRATIONS}
BODY    = {m: strip_comments(RAW[m]) for m in MIGRATIONS}
ALL_RAW = "\n".join(RAW[m] for m in MIGRATIONS)
ALL     = "\n".join(BODY[m] for m in MIGRATIONS)

# A policy name is a bare identifier OR a double-quoted string that may contain
# spaces. Migration 001 has `create policy "Users can manage own API keys" on
# public.api_keys` — a bare-identifier class silently misses it and then reports
# api_keys as zero-policy, which is how an earlier enumeration named two
# correctly-policied tables. `re.I` is required: migration 001 is lower-case.
IDENT = r'(?:"[^"]+"|[A-Za-z0-9_]+)'
RX = [
    ("create_policy", re.compile(r'CREATE\s+POLICY\s+(' + IDENT + r')\s+ON\s+(?:public\.)?"?([a-z_][a-z0-9_]*)"?', re.I)),
    ("drop_policy",   re.compile(r'DROP\s+POLICY\s+(?:IF\s+EXISTS\s+)?(' + IDENT + r')\s+ON\s+(?:public\.)?"?([a-z_][a-z0-9_]*)"?', re.I)),
    # Anchored at statement start so `ALTER PUBLICATION ... DROP TABLE public.messages`
    # is not read as a table drop. Unanchored, that one line deletes `messages`
    # and every policy on it from the model — and the resulting count looks
    # plausible, which is why it went unnoticed in the ruling's own figures.
    ("create_table",  re.compile(r'(?:^|;)\s*CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?(?:public\.)?"?([a-z_][a-z0-9_]*)"?', re.I | re.M)),
    ("drop_table",    re.compile(r'(?:^|;)\s*DROP\s+TABLE\s+(?:IF\s+EXISTS\s+)?(?:public\.)?"?([a-z_][a-z0-9_]*)"?', re.I | re.M)),
    ("enable_rls",    re.compile(r'ALTER\s+TABLE\s+(?:IF\s+EXISTS\s+)?(?:public\.)?"?([a-z_][a-z0-9_]*)"?\s+ENABLE\s+ROW\s+LEVEL\s+SECURITY', re.I)),
]

live      = collections.defaultdict(dict)   # table -> {policy name: predicate text}
effective_drops = []                        # drops that actually removed a live policy
tables    = set()                           # net of DROP TABLE
rls       = set()                           # ENABLE ROW LEVEL SECURITY seen

def predicate_after(body, pos):
    """The USING / WITH CHECK text of the CREATE POLICY starting at `pos`,
    to the terminating semicolon. Assertion 20 requires the replay to carry the
    predicate, not merely the name: a rename with the same predicate and a
    re-predicate under the same name are different events."""
    end = body.find(";", pos)
    stmt = body[pos:end if end != -1 else len(body)]
    return " ".join(stmt.split())

for m in MIGRATIONS:
    body = BODY[m]
    events = []
    for kind, rx in RX:
        for mo in rx.finditer(body):
            events.append((mo.start(), kind, mo.groups()))
    # Statement order within the file, file order across the corpus.
    for pos, kind, g in sorted(events, key=lambda e: e[0]):
        if kind == "create_policy":
            live[g[1]][g[0].strip('"')] = predicate_after(body, pos)
        elif kind == "drop_policy":
            if live[g[1]].pop(g[0].strip('"'), None) is not None:
                effective_drops.append((os.path.basename(m), g[1], g[0].strip('"')))
        elif kind == "create_table":
            tables.add(g[0])
        elif kind == "drop_table":
            tables.discard(g[0]); live.pop(g[0], None); rls.discard(g[0])
        elif kind == "enable_rls":
            rls.add(g[0])

def policies(t):
    return set(live.get(t, {}).keys())

# ------------------------------------------------- A0. INSTRUMENT SELF-TEST
# Positive controls. Each of these tables certainly carries policies; if the
# parser reports zero for any of them it is broken, and every absence it would
# go on to report is unfalsifiable. Refuse to emit a verdict at all.
CONTROLS = ("conversations", "api_keys", "users", "scope_grants", "action_sends", "messages")
broken = [c for c in CONTROLS if not policies(c)]
if broken:
    sys.stderr.write("INSTRUMENT SELF-TEST FAILED: the policy parser found zero "
                     "policies on %s. An absence this parser reports is "
                     "indistinguishable from a parse failure. No verdict.\n"
                     % ", ".join(broken))
    raise SystemExit(2)
# The self-test must also prove the replay APPLIES drops; otherwise `live` is
# just `create` and the net-of-drops contract is vacuous. Test the MECHANISM
# (did any drop actually remove a live policy?), not a proxy for it. An earlier
# revision asserted that `scope_grants_owner_select` was absent — which a
# legitimate re-introduction of that policy falsifies, turning a real assertion-9
# finding into a spurious "the instrument is broken" with no actionable message.
if not effective_drops:
    sys.stderr.write("INSTRUMENT SELF-TEST FAILED: the replay applied %d policy "
                     "creations and not one effective DROP. Drops are not being "
                     "applied; net-of-drops is vacuous and every predicate below "
                     "may be a superseded one. No verdict.\n"
                     % sum(len(v) for v in live.values()))
    raise SystemExit(2)

# ------------------------------------------------------------- the pinned sets
SHAPE_IV = {  # TOM 4 shape (iv): RLS enabled, ZERO policies, Customer Data
    "tc_acceptances", "workspace_member_actions", "dsar_export_audit_pii",
    "tenant_deploy_audit", "denied_jti", "mint_rate_window", "runtime_mint_intent",
    "agent_engine_attempts", "agent_engine_recovery_checkpoints",
    "pending_checkout_sessions",  # user-keyed checkout claim marker (migration 144)
    "codex_history_transfer_acknowledgments",  # member-scoped ack ledger, RPC-only (migration 225)
    "dsar_export_proofs", "dsar_notice_snapshots",  # RPC-only web proof and account projection (migration 231)
    "codex_history_transfer_notice_issuances",  # member-linked issuance metadata, zero policies and RPC-only (migration 229)
    "workspace_egress_audit_rollup",  # per-workspace egress audit rollup, dark until PR2 (migration 162, ADR-288)
    "git_data_erasure_pending",  # workspace-id-keyed pending git-data erasure ledger (migration 182, #8211)
    "legal_reauth_event",  # single-use email-code challenge keyed on a user uuid and web session id (migration 184, #12011)
    "legal_acceptance_ack",  # pseudonymous personal data (acceptance id + time; no founder id, but joins to legal_acceptance.founder_id); zero-policy, service-role RPCs only (migration 185, #12011)
    "workspace_tree_erasure_requests",  # workspace-id-keyed cross-host erasure request ledger (migration 195, #13364)
    "workspace_tree_erasure_done",  # per-(workspace id, web host key) erasure confirmation rows (migration 195, #13364)
    "factory_runs",  # ADR-344 Factory Orchestrator run state, dark zero-row while PA-42 is NOT LIVE (migration 204, Ref #14038, CLO L-G3P-4)
    "factory_approvals",  # ADR-309/ADR-344 typed factory approval records, dark zero-row while PA-42 is NOT LIVE (migration 204, Ref #14038, CLO L-G3P-4)
    "factory_action_intents",  # ADR-344 AuthorizedActionIntent records, dark zero-row while PA-42 is NOT LIVE (migration 204, Ref #14038, CLO L-G3P-4)
    "api_key_versions",  # ADR-349 hosted OpenCode BYOK credential versions, dark zero-row while FLAG_OPENCODE_OPENROUTER_BYOK=0 (migration 207, Ref #14404)
    "api_key_leases",  # ADR-349 hosted OpenCode BYOK short-lived broker leases, dark zero-row while FLAG_OPENCODE_OPENROUTER_BYOK=0 (migration 207, Ref #14404)
    "api_key_lifecycle_events",  # ADR-349 hosted OpenCode BYOK credential lifecycle audit events, dark zero-row while FLAG_OPENCODE_OPENROUTER_BYOK=0 (migration 207, Ref #14404)
    "opencode_residency_policies",  # ADR-349 hosted OpenCode workspace residency policy, dark zero-row while FLAG_OPENCODE_OPENROUTER_BYOK=0 (migration 208, Ref #14404)
    "opencode_residency_events",  # ADR-349 hosted OpenCode workspace residency audit events, dark zero-row while FLAG_OPENCODE_OPENROUTER_BYOK=0 (migration 208, Ref #14404)
    "customer_authorization_grants",  # ADR-349 hosted OpenCode customer authorization grants, dark zero-row while FLAG_OPENCODE_OPENROUTER_BYOK=0 (migration 209, Ref #14404)
    "customer_authorization_events",  # ADR-349 hosted OpenCode customer authorization audit events, dark zero-row while FLAG_OPENCODE_OPENROUTER_BYOK=0 (migration 209, Ref #14404)
    "customer_authorization_receipts",  # ADR-349 hosted OpenCode customer authorization receipts, dark zero-row while FLAG_OPENCODE_OPENROUTER_BYOK=0 (migration 209, Ref #14404)
    "opencode_budget_policies",  # ADR-349 hosted OpenCode workspace budget caps, dark zero-row while FLAG_OPENCODE_OPENROUTER_BYOK=0 (migration 211, Ref #14404)
    "opencode_cap_reservations",  # ADR-349 hosted OpenCode per-run cap reservations, dark zero-row while FLAG_OPENCODE_OPENROUTER_BYOK=0 (migration 211, Ref #14404)
    "opencode_usage_events",  # ADR-349 hosted OpenCode micro-USD usage ledger, dark zero-row while FLAG_OPENCODE_OPENROUTER_BYOK=0 (migration 211, Ref #14404)
    "opencode_cap_events",  # ADR-349 hosted OpenCode cap-policy audit events, dark zero-row while FLAG_OPENCODE_OPENROUTER_BYOK=0 (migration 211, Ref #14404)
    "opencode_offboarding_states",  # ADR-349 hosted OpenCode W38 offboarding state machine & Art. 17(3)(e) legal-hold store, dark zero-row while FLAG_OPENCODE_OPENROUTER_BYOK=0 (migration 212, Ref #14404)
    "opencode_offboarding_events",  # ADR-349 hosted OpenCode W38 WORM offboarding audit events, dark zero-row while FLAG_OPENCODE_OPENROUTER_BYOK=0 (migration 212, Ref #14404)
}
# Zero-policy tables that hold no Customer Data. Assertion 4 requires every
# zero-policy table to sit in exactly one of these two lists, so a NEW
# zero-policy table fails the build until someone classifies it.
NOT_CUSTOMER_DATA = {
    "_schema_migrations", "flag_flip_audit", "probe_tokens",
    "processed_github_events", "processed_resend_events", "processed_stripe_events",
    "statutory_repin_send", "tool_attempts",
    "git_data_erasure_counts",  # monthly non-identifying erasure-latency counter, no id/timestamp (migration 182, #8211)
    "workspace_tree_erasure_counts",  # monthly non-identifying erasure-latency counter, no id/timestamp (migration 195, #13364)
    "workspace_tree_erasure_hosts",  # web-host roster key -> last tick heartbeat time, no person identifier (migration 197, PR #13387 R2-2/R4-1)
    "email_inbox_routes",  # inbound address -> (workspace, owner) routing config (migration 155, ADR-269); no Customer Data
    "beta_applications",  # prospective Beta Tester applications (migration 200, Ref #13980, ADR-345, PA-41); Jikigai sole controller under Art. 6(1)(b), non-account-holders, not Customer Data
    "credential_broker_b1_workspaces",  # internal-test B-1 Jikigai workspace & repo allowlist (migration 202, #11637 PR-3c, PA-43); Jikigai sole controller under Art. 6(1)(f), internal-only, not Customer Data
    "credential_broker_b1_personnel",  # internal-test B-1 Jikigai personnel user_id list (migration 202, #11637 PR-3c, PA-43); Jikigai sole controller under Art. 6(1)(f), internal Jikigai personnel only, not Customer Data
    "credential_broker_b11_notices",  # internal-test B-11 prior-information notice records (migration 202, #11637 PR-3c, PA-43); Jikigai sole controller under Art. 6(1)(f) / L.1222-4, internal Jikigai personnel only, not Customer Data
}
WORKSPACE_KEYED = {
    "scope_grants":           "scope_grants_workspace_member_select",
    "audit_byok_use":         "audit_byok_use_workspace_member_select",
    "audit_github_token_use": "audit_github_token_use_workspace_member_select",
}
BUCKETS = {"chat-attachments", "dsar-exports", "workspace-logos"}

created_rls = tables & rls
zero_policy = {t for t in rls if not policies(t)}

# ============================================================== STRUCTURAL
check("1", not (tables - rls),
      "every corpus-created public table has ENABLE ROW LEVEL SECURITY (%d/%d)"
      % (len(created_rls), len(tables)),
      "tables missing it: %s — enable RLS, or the §9/TOM-4 universal is false"
      % sorted(tables - rls))

# Anchored on the DDL form, not the bare phrase: migration 038 discusses
# FORCE ROW LEVEL SECURITY inside a `COMMENT ON TABLE ... IS '...'` string
# literal, which the `--` comment stripper cannot reach. A phrase-anchored
# check fails on the very comment that documents why the clause is absent.
force = [mo.group(0) for mo in re.finditer(
    r'ALTER\s+TABLE\s+[^;]*?\bFORCE\s+ROW\s+LEVEL\s+SECURITY', ALL, re.I | re.S)]
check("2", not force,
      "no ALTER TABLE ... FORCE ROW LEVEL SECURITY anywhere (owner-bypass is load-bearing, migration 038)",
      "found in DDL: %s — TOM 4 shape (iv) states the owner reaches these tables" % force)

# ====================================================== SHAPE (iv) ENUMERATION
check("3", zero_policy == (SHAPE_IV | NOT_CUSTOMER_DATA),
      "net-zero-policy RLS-enabled set is exactly the %d pinned tables"
      % len(SHAPE_IV | NOT_CUSTOMER_DATA),
      "unexpected: %s / missing: %s"
      % (sorted(zero_policy - SHAPE_IV - NOT_CUSTOMER_DATA),
         sorted((SHAPE_IV | NOT_CUSTOMER_DATA) - zero_policy)))

unclassified = zero_policy - SHAPE_IV - NOT_CUSTOMER_DATA
check("4", not unclassified,
      "every zero-policy table is classified (shape (iv) list, or not-Customer-Data list)",
      "UNCLASSIFIED: %s — add each to TOM 4 shape (iv) in %s, or to "
      "NOT_CUSTOMER_DATA in this script with a reason. Without this the "
      "enumeration re-stales silently and every other assertion is decoration."
      % (sorted(unclassified), DPA))

bad5 = {t: sorted(policies(t)) for t in SHAPE_IV if policies(t)}
check("5", not bad5,
      "each of the %d shape-(iv) tables has exactly zero live policies" % len(SHAPE_IV),
      "these now carry policies: %s — TOM 4 calls them service-role-only" % bad5)

# ================================================================= PRINCIPALS
def grants_to(role, obj=None):
    pat = r'GRANT\s+[^;]*?\bON\s+(?:TABLE\s+)?(?:FUNCTION\s+)?[^;]*?\bTO\s+[^;]*?\b' + role + r'\b'
    return [mo.group(0) for mo in re.finditer(pat, ALL, re.I | re.S)]

auth_admin_tables = set()
for mo in re.finditer(r'GRANT\s+[^;]*?\bON\s+(?:TABLE\s+)?(?:public\.)?"?([a-z_][a-z0-9_]*)"?\s+TO\s+[^;]*?\bsupabase_auth_admin\b',
                      ALL, re.I | re.S):
    auth_admin_tables.add(mo.group(1))
check("6", auth_admin_tables & SHAPE_IV == {"runtime_mint_intent"},
      "supabase_auth_admin reaches exactly one shape-(iv) table (runtime_mint_intent)",
      "shape-(iv) tables granted to supabase_auth_admin: %s — the corrigendum "
      "names runtime_mint_intent alone" % sorted(auth_admin_tables & SHAPE_IV))

check("7", re.search(r'GRANT\s+EXECUTE\s+ON\s+FUNCTION\s+(?:public\.)?purge_workspace_member_actions\s*\(\s*\)\s+TO\s+postgres',
                     ALL, re.I) is not None,
      "purge_workspace_member_actions is granted to postgres (the owner-bypass retention path)",
      "not found — TOM 4 shape (iv) states postgres reaches these ledgers; if "
      "that grant is gone, the instrument now overstates the principal set")

# NET of revokes, replayed in migration order — the same model granted_roles()
# uses for functions below. A raw GRANT grep cannot express the corpus's
# effective state once a later migration revokes (174 granted, 175 revoked:
# cumulative text still shows the GRANT). Assertion 8's warrant is about the
# EFFECTIVE corpus posture, so the instrument replays it.
tbl_acl = collections.defaultdict(set)  # shape-(iv) table -> effective grantee set
tbl_op = re.compile(
    r'\b(GRANT|REVOKE)\s+[^;]*?\bON\s+(?:TABLE\s+)?(?:public\.)?"?([a-z_][a-z0-9_]*)"?\s+(TO|FROM)\s+([^;]+?);',
    re.I | re.S)
for m in MIGRATIONS:
    for mo in tbl_op.finditer(BODY[m]):
        tab = mo.group(2)
        if tab not in SHAPE_IV:
            continue
        roles = {r.strip().strip('"').lower() for r in mo.group(4).split(",")}
        if mo.group(1).upper() == "GRANT":
            tbl_acl[tab] |= roles
        else:
            tbl_acl[tab] -= roles
bad8 = ["%s -> %s" % (tab, sorted(tbl_acl[tab] & {"anon", "authenticated"}))
        for tab in sorted(SHAPE_IV) if tbl_acl[tab] & {"anon", "authenticated"}]
check("8", not bad8,
      "no shape-(iv) TABLE holds an EFFECTIVE anon or authenticated grant (net of revokes, corpus order)",
      "client-reachable grantees found: %s — shape (iv) warrants that no "
      "client-held credential reaches these tables" % bad8)

rpc_only_notice_tables = {"codex_history_transfer_notice_issuances",
                          "dsar_export_proofs", "dsar_notice_snapshots"}
direct_service_table_grants = []
for mo in re.finditer(r'GRANT\s+[^;]*?\bON\s+(?:TABLE\s+)?(?:public\.)?"?([a-z_][a-z0-9_]*)"?\s+TO\s+[^;]*?;',
                      ALL, re.I | re.S):
    if mo.group(1).lower() in rpc_only_notice_tables and re.search(
            r'\bservice_role\b', mo.group(0), re.I):
        direct_service_table_grants.append(mo.group(0).strip())
check("26", not direct_service_table_grants,
      "nonce issuances, proofs and snapshots have no direct service_role TABLE grants",
      "direct grants found: %s — service_role must reach these private tables only "
      "through narrow RPCs" % direct_service_table_grants)

# ================================================================= PREDICATES
ok9 = True
detail9 = []
for tab, expected in WORKSPACE_KEYED.items():
    got = policies(tab)
    if got != {expected}:
        ok9 = False
        detail9.append("%s = %s (want {%s})" % (tab, sorted(got), expected))
    pred = live.get(tab, {}).get(expected, "")
    if "is_workspace_member" not in pred:
        ok9 = False
        detail9.append("%s: %s does not key on is_workspace_member" % (tab, expected))
    # The dropped founder policy must not be live again under its old name.
    if tab + "_owner_select" in got:
        ok9 = False
        detail9.append("%s_owner_select is LIVE again — move the table back to "
                       "TOM 4 shape (ii) in the same commit" % tab)
restrictive_059 = len(re.findall(r'AS\s+RESTRICTIVE', BODY.get(os.path.join(MIGDIR, "059_workspace_keyed_rls_sweep.sql"), ""), re.I))
if restrictive_059:
    ok9 = False
    detail9.append("059 now has %d AS RESTRICTIVE clause(s); a restrictive "
                   "policy silently inverts the combination TOM 4 describes" % restrictive_059)
check("9", ok9,
      "scope_grants / audit_byok_use / audit_github_token_use each have exactly "
      "one live policy, workspace-keyed; the *_owner_select names are not live; "
      "zero AS RESTRICTIVE in 059",
      "; ".join(detail9))

check("10", policies("template_authorizations") == {"template_authorizations_owner_select"},
      "template_authorizations carries the founder-keyed policy alone (TOM 4 shape (ii))",
      "live set is %s — shape (ii) names this table and no other"
      % sorted(policies("template_authorizations")))

as_preds = live.get("action_sends", {})
check("11", as_preds and all(re.search(r'user_id\s*=\s*auth\.uid\(\)', p) for p in as_preds.values()),
      "every action_sends policy keys on user_id = auth.uid() (TOM 4 shape (iii))",
      "predicates: %s" % sorted(as_preds))

iwm = re.search(r'CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+public\.is_workspace_member\s*\([^)]*\)(.{0,400}?)AS\s+\$\$',
                ALL, re.I | re.S)
iwm_body = iwm.group(1) if iwm else ""
check("12",
      bool(iwm)
      and re.search(r'LANGUAGE\s+plpgsql', iwm_body, re.I)
      and re.search(r'SECURITY\s+DEFINER', iwm_body, re.I)
      and re.search(r'SET\s+search_path\s*=\s*public\s*,\s*pg_temp', iwm_body, re.I),
      "is_workspace_member is LANGUAGE plpgsql + SECURITY DEFINER + search_path = public, pg_temp",
      "declaration reads: %r — a switch to `sql STABLE` lets the planner inline "
      "it and dissolves the definer boundary while every other assertion still "
      "passes (migration 053 says so in terms)" % iwm_body.strip()[:200])

# =============================================================== GRANT MATRIX
def granted_roles(fn):
    """Net EXECUTE grantees of `fn`, replayed in migration order — GRANT and
    REVOKE both. Assertion 15 is order-sensitive: migration 068 granted
    is_jti_denied to `authenticated` and 069 revoked it, so a cumulative grep
    reports a live oracle that does not exist."""
    roles = set()
    for m in MIGRATIONS:
        for mo in re.finditer(r'(GRANT|REVOKE)\s+(?:ALL|EXECUTE)[^;]*?\bON\s+FUNCTION\s+(?:public\.)?'
                              + re.escape(fn) + r'\s*\([^)]*\)\s*(?:TO|FROM)\s+([^;]+);',
                              BODY[m], re.I | re.S):
        # FROM-list and TO-list are both comma-separated role lists.
            found = {r.strip().lower() for r in mo.group(2).split(",")}
            if mo.group(1).upper() == "GRANT":
                roles |= found
            else:
                roles -= found
    return roles

def function_argument_types(raw):
    """Normalize the named simple SQL arguments used by the pinned RPCs."""
    if not raw.strip():
        return ()
    return tuple(argument.strip().split()[-1].lower() for argument in raw.split(','))

def function_signature_state(fn, signature):
    """Replay CREATE/DROP and EXECUTE ACLs for one overload, including PUBLIC's default."""
    wanted = tuple(part.strip().lower() for part in signature.split(','))
    ddl = re.compile(
        r'\b(CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION|DROP\s+FUNCTION)\s+'
        r'(?:public\.)?' + re.escape(fn) + r'\s*\(([^)]*)\)', re.I | re.S)
    acl = re.compile(
        r'\b(GRANT|REVOKE)\s+(?:ALL|EXECUTE)[^;]*?\bON\s+FUNCTION\s+'
        r'(?:public\.)?' + re.escape(fn) + r'\s*\(([^)]*)\)\s*(?:TO|FROM)\s+([^;]+);',
        re.I | re.S)
    exists = False
    roles = set()
    for migration in MIGRATIONS:
        body = BODY[migration]
        events = []
        for match in ddl.finditer(body):
            if function_argument_types(match.group(2)) == wanted:
                events.append((match.start(), 'ddl', match.group(1).upper(), None))
        for match in acl.finditer(body):
            if function_argument_types(match.group(2)) == wanted:
                events.append((match.start(), 'acl', match.group(1).upper(), match.group(3)))
        for _, kind, action, role_list in sorted(events):
            if kind == 'ddl':
                if action.startswith('DROP'):
                    exists = False
                    roles.clear()
                else:
                    # CREATE FUNCTION grants EXECUTE to PUBLIC by default.
                    # CREATE OR REPLACE preserves an existing ACL.
                    if not action.startswith('CREATE OR REPLACE') or not exists:
                        roles = {'public'}
                    exists = True
            else:
                found = {role.strip().lower() for role in role_list.split(',')}
                if action == 'GRANT':
                    roles |= found
                else:
                    roles -= found
    return exists, roles

def granted_roles_for_signature(fn, signature):
    return function_signature_state(fn, signature)[1]

legacy_ack_exists = function_signature_state(
    "record_codex_history_transfer_acknowledgment", "uuid, bigint")[0]
check("28", not legacy_ack_exists,
      "legacy two-argument acknowledgment function is absent after the notice migration",
      "the legacy overload is recreated in the migration corpus; it bypasses notice possession and delivery proof")

SERVICE_ONLY = ("accept_terms", "anonymise_tc_acceptances",
                "write_dsar_export_audit_pii", "write_tenant_deploy_audit")
bad13 = {}
for fn in SERVICE_ONLY:
    r = granted_roles(fn)
    if r - {"service_role"}:
        bad13[fn] = sorted(r)
check("13", not bad13,
      "the four shape-(iv) write RPCs are granted to service_role only",
      "these have other grantees: %s — TOM 4 warrants service-role-only writes" % bad13)

r14 = granted_roles("list_workspace_member_actions")
check("14", "authenticated" in r14,
      "list_workspace_member_actions is granted to authenticated (the one client-reachable shape-(iv) RPC)",
      "grantees are %s — TOM 4 names this RPC as the owner-checked read path" % sorted(r14))

r15 = granted_roles("is_jti_denied")
check("15", "authenticated" not in r15,
      "is_jti_denied is NOT granted to authenticated on a net replay (068 granted, 069 revoked)",
      "net grantees are %s — a live grant is an arbitrary-UUID deny-list oracle "
      "with no authorisation check" % sorted(r15))

NOTICE_RPC_SIGNATURES = {
    ("issue_codex_history_transfer_notice", "uuid, bigint, uuid, text"): {"service_role"},
    ("mark_codex_history_transfer_notice_delivered", "uuid, bigint, uuid, text"): {"service_role"},
    ("delete_codex_history_transfer_notice_issuance", "uuid, bigint, uuid, text"): {"service_role"},
    # The old two-argument overload must be absent/ungranted; the exact
    # three-argument overload is the only authenticated acknowledgment path.
    ("record_codex_history_transfer_acknowledgment", "uuid, bigint"): set(),
    ("record_codex_history_transfer_acknowledgment", "uuid, bigint, text"): {"authenticated"},
}
bad_notice_rpc_roles = {
    f"{fn}({signature})": {"got": sorted(granted_roles_for_signature(fn, signature)), "want": sorted(expected)}
    for (fn, signature), expected in NOTICE_RPC_SIGNATURES.items()
    if granted_roles_for_signature(fn, signature) != expected
}
check("27", not bad_notice_rpc_roles,
      "nonce issuance RPCs retain exact service_role/authenticated grants",
      "unexpected effective EXECUTE grantees: %s — the issue, delivery-marker "
      "and unsent-delete RPCs are service_role-only; only the three-argument "
      "acknowledgment consumer is authenticated" % bad_notice_rpc_roles)

# ======================================================== SHAPE (v) AND TOM 7
corpus_buckets = set(re.findall(r"bucket_id\s*=\s*'([a-z0-9-]+)'", ALL, re.I))
dpa_text = read(DPA)
check("16", corpus_buckets == BUCKETS and all(b in dpa_text for b in BUCKETS),
      "the storage buckets the corpus policies are exactly those TOM 4 shape (v) names",
      "corpus has %s, TOM 4 shape (v) pins %s, and each must appear in %s"
      % (sorted(corpus_buckets), sorted(BUCKETS), DPA))

worm_fns = {
    fn.lower() for fn in re.findall(
        r'CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+(?:public\.)?'
        r'([a-z_]+_(?:no_mutate|no_update|no_delete)|guard_[a-z_]+_worm)\b',
        ALL, re.I)
}
# Replay CREATE/DROP TRIGGER in migration order rather than stripping suffixes
# from function names: guard_customer_authorization_worm() guards TWO ledgers
# (customer_authorization_events and customer_authorization_receipts), so
# name-stripping undercounts ledgers (24 vs 25).
worm_trig_op = re.compile(
    r'(?:(CREATE(?:\s+OR\s+REPLACE)?\s+TRIGGER)\s+"?([a-z_][a-z0-9_]*)"?\s+'
    r'[^;]*?\bON\s+(?:public\.)?"?([a-z_][a-z0-9_]*)"?\s+[^;]*?\b'
    r'EXECUTE\s+(?:FUNCTION|PROCEDURE)\s+(?:public\.)?"?([a-z_][a-z0-9_]*)"?\s*\([^;]*?\)\s*;'
    r'|(DROP\s+TRIGGER)\s+(?:IF\s+EXISTS\s+)?"?([a-z_][a-z0-9_]*)"?\s+ON\s+(?:public\.)?"?([a-z_][a-z0-9_]*)"?(?:\s+(?:CASCADE|RESTRICT))?\s*;)',
    re.I | re.S)
live_worm_triggers = {}
worm_objects = set(worm_fns)
for m in MIGRATIONS:
    for mo in worm_trig_op.finditer(BODY[m]):
        if mo.group(1):
            tr_name, tr_tab, tr_fn = mo.group(2).lower(), mo.group(3).lower(), mo.group(4).lower()
            if tr_fn in worm_fns:
                # Unsupported DDL can remove a table from the final inventory.
                # Retain its identity for the independent trigger replay below.
                worm_objects.add(tr_tab)
                live_worm_triggers[(tr_tab, tr_name)] = tr_fn
            else:
                live_worm_triggers.pop((tr_tab, tr_name), None)
        else:
            tr_name, tr_tab = mo.group(6).lower(), mo.group(7).lower()
            live_worm_triggers.pop((tr_tab, tr_name), None)
worm_tables = {tab for (tab, _tr) in live_worm_triggers if tab in tables}
named_in_tom7 = set(re.findall(
    r'`([a-z_]+_(?:no_mutate|no_update|no_delete)|guard_[a-z_]+_worm)`', dpa_text))
check("17", len(worm_fns) == 26 and len(worm_tables) == 26 and named_in_tom7 <= worm_fns,
      "WORM trigger functions number 26 across 26 ledgers (trigger-replay net of drops), and every function TOM 7 names exists",
      "corpus has %d functions over %d ledgers; TOM 7 names these that do not "
      "exist: %s" % (len(worm_fns), len(worm_tables), sorted(named_in_tom7 - worm_fns)))

# Replay live trigger attachments as well as function definitions. A function
# definition alone proves no table is protected: a later DROP TRIGGER can leave
# the function and this count unchanged. Trigger state is keyed by table/name,
# matching PostgreSQL's trigger namespace, and replayed in migration statement
# order so a later DROP or replacement changes the result.
worm_name = re.compile(r'(?:[a-z_]+_(?:no_mutate|no_update|no_delete)|guard_[a-z_]+_worm)$', re.I)
create_trigger = re.compile(
    r'^\s*CREATE\s+TRIGGER\s+([a-z_][a-z0-9_]*)\s+(.+)$', re.I | re.S)
drop_trigger = re.compile(
    r'^\s*DROP\s+TRIGGER\s+(?:IF\s+EXISTS\s+)?([a-z_][a-z0-9_]*)\s+'
    r'ON\s+(?:public\.)?([a-z_][a-z0-9_]*)\s*$', re.I | re.S)
trigger_state = re.compile(
    r'^\s*ALTER\s+TABLE\s+(?:ONLY\s+)?(?:public\.)?([a-z_][a-z0-9_]*)\s+'
    r'(ENABLE(?:\s+(?:REPLICA|ALWAYS))?|DISABLE)\s+TRIGGER\s+'
    r'([a-z_][a-z0-9_]*|ALL|USER)\s*$', re.I | re.S)
drop_table = re.compile(
    r'^\s*DROP\s+TABLE\s+(?:IF\s+EXISTS\s+)?(?:ONLY\s+)?'
    r'(?:public\.)?([a-z_][a-z0-9_]*)\s*(?:CASCADE|RESTRICT)?\s*$', re.I | re.S)
drop_function = re.compile(
    r'^\s*DROP\s+FUNCTION\s+(?:IF\s+EXISTS\s+)?(?:public\.)?'
    r'([a-z_][a-z0-9_]*)\s*\([^;]*\)\s*(?:CASCADE|RESTRICT)?\s*$', re.I | re.S)
live_worm_triggers = {}
unmodeled_worm_ddl = []
conditional_worm_triggers = []
for migration in MIGRATIONS:
    body = BODY[migration]
    trigger_events = []
    for statement in re.finditer(r'[^;]*;', body):
        statement_body = statement.group(0)[:-1]
        create_match = create_trigger.match(statement_body)
        drop_match = drop_trigger.match(statement_body)
        state_match = trigger_state.match(statement_body)
        table_drop_match = drop_table.match(statement_body)
        function_drop_match = drop_function.match(statement_body)
        if create_match:
            trigger_body = create_match.group(2)
            table_match = re.search(r'\bON\s+(?:public\.)?([a-z_][a-z0-9_]*)\b', trigger_body, re.I)
            function_match = re.search(
                r'\bEXECUTE\s+FUNCTION\s+(?:public\.)?([a-z_][a-z0-9_]*)\s*\(',
                trigger_body, re.I)
            event_clause_match = re.search(
                r'\b(?:BEFORE|AFTER|INSTEAD\s+OF)\s+(.+?)\s+ON\b',
                trigger_body, re.I | re.S)
            if table_match and function_match and event_clause_match:
                event_clause = event_clause_match.group(1)
                events = frozenset(event.upper() for event in re.findall(
                    r'\b(INSERT|UPDATE|DELETE|TRUNCATE)\b', event_clause, re.I))
                covers_all_updates = not re.search(r'\bUPDATE\s+OF\b', event_clause, re.I)
                if (worm_name.fullmatch(function_match.group(1))
                        and re.search(r'\bWHEN\s*\(', trigger_body, re.I | re.S)):
                    # A conditional trigger does not prove that every matching
                    # mutation is blocked; treating its event list as universal
                    # coverage would let WHEN (false) satisfy TOM 7.
                    conditional_worm_triggers.append((os.path.basename(migration),
                                                      create_match.group(1)))
                trigger_events.append((statement.start(), 'create', create_match.group(1),
                                       table_match.group(1), function_match.group(1),
                                       events, covers_all_updates))
        elif drop_match:
            trigger_events.append((statement.start(), 'drop', drop_match.group(1),
                                   drop_match.group(2), None, frozenset(), False))
        elif state_match:
            trigger_events.append((statement.start(), state_match.group(2).lower(),
                                   state_match.group(3), state_match.group(1), None,
                                   frozenset(), False))
        elif table_drop_match:
            trigger_events.append((statement.start(), 'drop_table', '',
                                   table_drop_match.group(1), None, frozenset(), False))
        elif function_drop_match:
            trigger_events.append((statement.start(), 'drop_function',
                                   function_drop_match.group(1), '', None,
                                   frozenset(), False))
        statement_ddl = statement_body.strip()
        ddl_kind = re.match(
            r'^(?:CREATE\s+(?:OR\s+REPLACE\s+)?TRIGGER|DROP\s+TRIGGER|'
            r'ALTER\s+TABLE\b.*\bTRIGGER\b|DROP\s+TABLE|DROP\s+FUNCTION)\b',
            statement_ddl, re.I | re.S)
        if ddl_kind and not (create_match or drop_match or state_match
                             or table_drop_match or function_drop_match):
            identifiers = set(re.findall(r'"([^"]+)"|\b([a-z_][a-z0-9_]*)\b',
                                         statement_ddl, re.I))
            referenced = {part.lower() for pair in identifiers for part in pair if part}
            if referenced & worm_objects:
                unmodeled_worm_ddl.append((os.path.basename(migration), statement_ddl))
    for _, kind, name, table, function, events, covers_all_updates in sorted(trigger_events):
        key = (table.lower(), name.lower())
        if kind == 'drop':
            live_worm_triggers.pop(key, None)
        elif kind == 'drop_table':
            live_worm_triggers = {
                trigger_key: trigger for trigger_key, trigger in live_worm_triggers.items()
                if trigger_key[0] != table.lower()}
        elif kind == 'drop_function':
            live_worm_triggers = {
                trigger_key: trigger for trigger_key, trigger in live_worm_triggers.items()
                if trigger[1] != name.lower()}
        elif kind.startswith('enable') or kind == 'disable':
            trigger_keys = [key] if name.lower() not in ('all', 'user') else [
                existing_key for existing_key in live_worm_triggers
                if existing_key[0] == table.lower()]
            enabled_for_application = kind == 'enable' or kind == 'enable always'
            for trigger_key in trigger_keys:
                if trigger_key in live_worm_triggers:
                    existing_table, existing_function, _, existing_events, existing_update_scope = live_worm_triggers[trigger_key]
                    live_worm_triggers[trigger_key] = (
                        existing_table, existing_function, enabled_for_application,
                        existing_events, existing_update_scope)
        elif worm_name.fullmatch(function):
            live_worm_triggers[key] = (table.lower(), function.lower(), True,
                                       events, covers_all_updates)
        else:
            live_worm_triggers.pop(key, None)

active_worm_triggers = [
    (table, function, events, covers_all_updates)
    for table, function, enabled, events, covers_all_updates in live_worm_triggers.values()
    if enabled]
disabled_worm_triggers = sorted(
    (table, function) for table, function, enabled, _, _ in live_worm_triggers.values()
    if not enabled)
attached_worm_fns = {function for _, function, _, _ in active_worm_triggers}
# Match each table/function pair independently. Events on the authorization
# events table cannot stand in for coverage of the receipts table.
guard_ledgers = {
    "guard_customer_authorization_worm": {"customer_authorization_events", "customer_authorization_receipts"},
    "guard_opencode_cap_worm": {"opencode_cap_events"},
}
required_events = {}
for function in worm_fns:
    if function.startswith("guard_") and function.endswith("_worm"):
        targets = guard_ledgers.get(function, {function[len("guard_"):-len("_worm")]})
        mutations = {"UPDATE", "DELETE"}
    else:
        table, action = function.rsplit("_no_", 1)
        targets = {table}
        mutations = {"UPDATE", "DELETE"} if action == "mutate" else {action.upper()}
    for table in targets:
        required_events[(table, function)] = mutations
event_coverage = {}
for table, function, events, covers_all_updates in active_worm_triggers:
    # Legacy action_sends splits UPDATE across column-specific triggers.
    # The guard_*_worm family requires an unrestricted UPDATE event.
    if function.endswith("_worm") and not covers_all_updates:
        events = events - {"UPDATE"}
    event_coverage.setdefault((table, function), set()).update(events)
wrong_worm_attachments = sorted(event_coverage.keys() - required_events.keys())
missing_worm_attachments = sorted(worm_fns - attached_worm_fns)
unexpected_worm_attachments = sorted(attached_worm_fns - worm_fns)
missing_worm_events = sorted(
    (pair, sorted(events - event_coverage.get(pair, set())))
    for pair, events in required_events.items()
    if events - event_coverage.get(pair, set()))
worm_exclusions = rpc_only_notice_tables | {
    "agent_engine_attempts", "agent_engine_recovery_checkpoints", "pending_checkout_sessions"}
excluded_worm_attachments = sorted(
    (table, function) for table, function, _, _ in active_worm_triggers
    if table in worm_exclusions)
check("24", attached_worm_fns == worm_fns and not wrong_worm_attachments
      and not missing_worm_events
      and not excluded_worm_attachments and not disabled_worm_triggers
      and not unmodeled_worm_ddl and not conditional_worm_triggers,
      "every defined WORM function has a matching live, enabled trigger for required events",
      "missing functions: %s; unexpected attachments: %s; mismatched table/function pairs: %s; "
      "missing mutation events: %s; excluded tables with WORM attachments: %s; "
      "disabled WORM triggers: %s; unsupported WORM DDL: %s; conditional triggers: %s"
      % (missing_worm_attachments, unexpected_worm_attachments, wrong_worm_attachments,
         missing_worm_events, excluded_worm_attachments, disabled_worm_triggers,
         unmodeled_worm_ddl, conditional_worm_triggers))

# A function can stay attached under the expected name while a replacement
# silently changes it to permit mutation. Replay the last definition body for
# each WORM function and require executable exception behavior after stripping
# comments; counting function names alone does not prove that the guard remains.
function_body_re = re.compile(
    r'CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+(?:public\.)?([a-z_]+_(?:no_mutate|no_update|no_delete)|guard_[a-z_]+_worm)\s*\([^)]*\)'
    r'.*?\bAS\s+(\$[a-zA-Z_0-9]*\$)(.*?)\2', re.I | re.S)
final_worm_bodies = {}
for function_match in function_body_re.finditer(ALL):
    final_worm_bodies[function_match.group(1).lower()] = function_match.group(3)
weak_worm_functions = sorted(
    function for function in worm_fns
    if not re.search(r'\bRAISE\s+EXCEPTION\b',
                     final_worm_bodies.get(function.lower(), ''), re.I))
check("25", not weak_worm_functions,
      "the final definition of every WORM function still raises on forbidden mutations",
      "missing or non-blocking final function bodies: %s — restore explicit exception behavior"
      % weak_worm_functions)

tom7_exclusions = re.search(
    r'^7\. \*\*Integrity.*?excluding mutable operational/lifecycle tables by design \((.*?)\) — among them',
    dpa_text, re.M)
listed_exclusions = set(re.findall(r'`([a-z_]+)`', tom7_exclusions.group(1))) if tom7_exclusions else set()
check("18", worm_exclusions <= listed_exclusions,
      "TOM 7 identifies mutable TOM 4 tables outside WORM coverage",
      "missing TOM 7 exclusions: %s" % sorted(worm_exclusions - listed_exclusions))

# ================================================================= CITATIONS
cited_migrations = set(re.findall(r'`(\d{3}_[a-z0-9_]+)`', dpa_text))
on_disk = {os.path.basename(m)[:-4] for m in MIGRATIONS}
missing18 = sorted(c for c in cited_migrations if c not in on_disk)
check("19", not missing18,
      "every migration filename cited in the DPA template exists on disk",
      "cited but absent: %s" % missing18)

# ============================== 19. THE CLASS CHECK, NOT THE INSTANCE CHECK
# No universal quantifier within five words of a table noun, across all four
# documents. Indexed by PROPOSITION, not by remembered phrasing: the three real
# sites read `every table`, `every database table` and `every multi-tenant
# table`, and a sweep anchored on the first found one of three.
UNIVERSAL = re.compile(
    r'\b(every|all|each)\b(?:\W+\w+){0,5}?\W+\b(tables?)\b', re.I)
# The quantifier must range over THE SCHEMA. Three readings are not that, and
# each was a false positive on this gate's first run:
#   - a determiner before the noun ("every read of THIS table") quantifies the
#     reads, not the tables;
#   - a numeral ("all THREE tables") is a bounded enumeration, not a universal;
#   - "every table named in TOM category 4" ranges over a list, not the schema.
# The corrected scoped form ("every table the migration corpus creates in the
# public schema") is the shape this gate exists to produce, so it is exempt;
# and a passage quoting the RETRACTED claim in order to withdraw it is prose
# about history, exempted on the same footing as assertion 21's dropped-policy
# citations.
EXEMPT = re.compile(
    r'(migration corpus creates|corpus creates in the `?public`?'
    r'|every (?:co-)?member'
    r'|\b(?:every|all|each)\b(?:\W+\w+){0,5}?\W+\b(?:this|that|the|these|those|'
    r'one|two|three|four|five|six|seven|eight|nine|ten|\d+)\W+tables?\b'
    r'|\btables?\s+named\b'
    r'|\b(?:asserted|previously|prior text|retracted|withdrawn|corrected|'
    r'superseded|the prior|earlier draft)\b)', re.I)
bad19 = []
for path in (DPA, REGISTER, DPD, DPD_MIR):
    if not os.path.exists(path):
        continue
    for n, line in enumerate(read(path).splitlines(), 1):
        if not re.search(r'\b(RLS|Row[- ]Level Security|Row Level Security)\b', line, re.I):
            continue
        for mo in UNIVERSAL.finditer(line):
            window = line[max(0, mo.start() - 120):mo.end() + 120]
            if EXEMPT.search(window):
                continue
            bad19.append("%s:%d: %s" % (path, n, mo.group(0)))
check("20", not bad19,
      "no unscoped RLS universal ('every/all/each ... table') in the four legal documents",
      "unscoped universals: %s — scope each to what the migration corpus "
      "creates, or state the shape" % bad19)

# =========== 20. THE REPLAY CARRIES PREDICATES, NOT JUST NAMES (structural)
carried = sum(1 for t in live for p in live[t] if live[t][p])
check("21", carried == sum(len(v) for v in live.values()) and carried > 0,
      "the net-of-drops replay retained a predicate for every live policy (%d)" % carried,
      "some live policies carry no predicate text — assertion 22 cannot run, and "
      "a re-predicate under an unchanged name would pass unnoticed")

# ======== 21. EVERY POLICY NAME CITED IN THE LEGAL CORPUS RESOLVES TO LIVE
LEGAL_GLOBS = ("knowledge-base/legal/**/*.md", "docs/legal/**/*.md",
               "plugins/soleur/docs/pages/legal/**/*.md")
POLICY_CITE = re.compile(r'`([a-z_]+_(?:owner_select|owner_insert|owner_update|owner_delete|'
                         r'workspace_member_select|workspace_member_insert|shared_select|'
                         r'no_mutate|no_update|no_delete)|guard_[a-z_]+_worm)`')
all_live = {p for t in live for p in live[t]} | worm_fns
bad21 = []
for g in LEGAL_GLOBS:
    for path in glob.glob(g, recursive=True):
        for n, line in enumerate(read(path).splitlines(), 1):
            for mo in POLICY_CITE.finditer(line):
                name = mo.group(1)
                if name in all_live:
                    continue
                # A citation explicitly framed as dropped/superseded is correct
                # prose about history, not a stale claim.
                if re.search(r'\b(dropped|drop(?:ped|s)? |replaced|superseded|removed|'
                             r'no longer|prior text|previously|withdrawn)\b', line, re.I):
                    continue
                bad21.append("%s:%d: %s" % (path, n, name))
check("22", not bad21,
      "every policy name cited in the legal corpus is live, or is framed as dropped",
      "stale policy citations: %s — a legal document naming a policy the schema "
      "does not carry is the defect this gate exists to stop" % bad21)

# ====== 22. TOM 4's TABLE/PREDICATE ATTRIBUTIONS MATCH THE LIVE PREDICATE
SHAPES = {
    "is_workspace_member": list(WORKSPACE_KEYED),
    "founder_id":          ["template_authorizations"],
    "user_id":             ["action_sends"],
}
bad22 = []
for key, tabs in SHAPES.items():
    for t in tabs:
        preds = live.get(t, {})
        if not preds:
            bad22.append("%s: no live policy, but TOM 4 attributes %s" % (t, key))
            continue
        if not any(key in p for p in preds.values()):
            bad22.append("%s: live predicate does not mention %s (%s)"
                         % (t, key, sorted(preds)))
check("23", not bad22,
      "every table/predicate pair TOM 4 asserts matches the live predicate text",
      "mismatches: %s — a name may not stay in the instrument once its "
      "predicate has moved" % bad22)

# ------------------------------------------------------------------ verdict
# The floor and the verdict are emitted with sys.stdout.write + an explicit exit
# code, never through check() — a helper must not be the thing that reports
# whether the helper ran (ADR-193).
FLOOR = 28
if ASSERTED < FLOOR:
    sys.stderr.write("INSTRUMENT: only %d of %d assertions executed. A partial "
                     "run is not a pass.\n" % (ASSERTED, FLOOR))
    raise SystemExit(2)

if FAILURES:
    sys.stdout.write("check-tom4-rls-posture: %d assertion(s) FAILED of %d "
                     "(%d tables, %d RLS-enabled, %d zero-policy)\n"
                     % (len(FAILURES), ASSERTED, len(tables), len(rls), len(zero_policy)))
    raise SystemExit(1)

sys.stdout.write("check-tom4-rls-posture: %d/%d assertions PASS "
                 "(%d tables created, %d RLS-enabled, %d zero-policy, "
                 "%d WORM functions)\n"
                 % (ASSERTED, FLOOR, len(tables), len(rls), len(zero_policy), len(worm_fns)))
raise SystemExit(0)
PYEOF
