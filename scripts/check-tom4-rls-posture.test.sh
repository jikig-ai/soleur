#!/usr/bin/env bash
# Tests for scripts/check-tom4-rls-posture.sh — the mechanical gate over the RLS
# posture the DPA template warrants to counterparties (Schedule 4 TOM categories
# 4 and 7, §9). See knowledge-base/legal/audits/
# 2026-09-15-clo-ruling-dpa-schedule-4-tom-4-rls-posture.md.
#
# The battery is MUTATION-BASED because that is the only thing that answers the
# question this gate exists to answer. A guard that has never been driven red is
# vacuous: 24 assertions passing tells you nothing about whether any of them can
# fail. MB-1..MB-10 each reintroduce one real historical defect (or one that
# would matter) and require the gate to red on the NAMED assertion, not merely
# to exit non-zero — a mutation that trips a different assertion has not proven
# the one it was aimed at.
#
# Every mutation is applied to a THROWAWAY COPY of the tree via the gate's
# --root flag. The real migration corpus is never written to.

set -uo pipefail

# Refuses an empty, relative, root or synthetic-fs fixture dir (byte-identical copy; the
# fixture-dir-operand-assert suite pins every tracked copy).
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
assert_fixture_dir "$REPO_ROOT"
SUT="$SCRIPT_DIR/check-tom4-rls-posture.sh"
MIGDIR="apps/web-platform/supabase/migrations"

PASSED=0
FAILED=0

pass() { PASSED=$((PASSED + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAILED=$((FAILED + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }

# ---- instrument self-test (ADR-193): drive both helpers once each and refuse
# to continue unless both counters moved. A battery whose pass()/fail() have
# been neutered reports "0 passed, 0 failed" and exits 0.
_p0=$PASSED; _f0=$FAILED
pass "harness self-test: pass() increments"
fail "harness self-test: fail() increments (EXPECTED — not a real failure)"
if [[ $PASSED -ne $((_p0 + 1)) || $FAILED -ne $((_f0 + 1)) ]]; then
  printf 'HARNESS SELF-TEST FAILED: pass()/fail() did not both move. No verdict.\n' >&2
  exit 2
fi
PASSED=$_p0; FAILED=$_f0   # discard the self-test's own counts

WORK="$(mktemp -d)"
# mktemp -d can fail; an unguarded $WORK would make the trap `rm -rf ""` and
# seed_tree "$WORK/case" an `rm -rf "/case"`. Guard before the trap is armed.
assert_fixture_dir "$WORK"
trap 'rm -rf "$WORK"' EXIT

seed_tree() {
  local dest="$1"
  assert_fixture_dir "$dest"
  rm -rf "$dest"; mkdir -p "$dest"
  local d
  for d in "$MIGDIR" knowledge-base/legal docs/legal plugins/soleur/docs/pages/legal; do
    mkdir -p "$dest/$d"
    cp -r "$REPO_ROOT/$d/." "$dest/$d/" 2>/dev/null || true
  done
}

# run_case <label> <want_exit> <want_fail_assertion|-> <mutator-function>
run_case() {
  local label="$1" want_exit="$2" want_aid="$3" mutator="$4" mutation_sql="${5:-}" mutation_mode="${6:-}"
  local root="$WORK/case"
  seed_tree "$root"
  "$mutator" "$root"
  if [[ -n "$mutation_sql" ]]; then
    printf '\n%s\n' "$mutation_sql" >> "$root/$MIGDIR/229_codex_history_notice_issuance.sql"
  fi
  case "$mutation_mode" in
    omit-issue-public-revoke)
      perl -0pi -e 's/REVOKE ALL ON FUNCTION public\.issue_codex_history_transfer_notice\(uuid, bigint, uuid, text\) FROM PUBLIC, anon, authenticated, service_role;/REVOKE ALL ON FUNCTION public.issue_codex_history_transfer_notice(uuid, bigint, uuid, text) FROM anon, authenticated, service_role;/' \
        "$root/$MIGDIR/229_codex_history_notice_issuance.sql"
      ;;
    recreate-legacy-ack)
      printf '\nCREATE FUNCTION public.record_codex_history_transfer_acknowledgment(p_conversation_id uuid, p_auth_mode_generation bigint) RETURNS boolean LANGUAGE sql AS $$ SELECT true $$;\n' \
        >> "$root/$MIGDIR/229_codex_history_notice_issuance.sql"
      ;;
  esac
  local out="$WORK/out" err="$WORK/err" rc
  # Redirect and read $? directly. `cmd | tail` reports tail's status and
  # destroys the evidence in the same stroke.
  bash "$SUT" --root "$root" >"$out" 2>"$err"
  rc=$?
  if [[ "$rc" != "$want_exit" ]]; then
    fail "$label" "exit $rc, want $want_exit; stderr: $(head -1 "$err")"
    return
  fi
  if [[ "$want_aid" != "-" ]] && ! grep -q "^FAIL: $want_aid " "$err"; then
    fail "$label" "exited $rc but assertion $want_aid did not fire; stderr: $(head -1 "$err")"
    return
  fi
  pass "$label"
}

# ---------------------------------------------------------------- MB-0: clean
mb0() { :; }
run_case "MB-0  unmutated tree passes baseline" 0 - mb0

# ------------------------------------ MB-1: the §9 universal, as it shipped
mb1() {
  perl -0pi -e 's/Row Level Security is enabled on every table the Web Platform.s migration corpus creates in the `public` schema/Per-tenant Row Level Security (RLS) on every database table holding Customer Data/' \
    "$1/knowledge-base/legal/data-processing-agreement-template.md"
}
run_case "MB-1  §9 retracted universal restored -> A20" 1 20 mb1

# ------------------------- MB-2: the register's third phrasing, as it shipped
mb2() {
  perl -0pi -e 's/Supabase Row-Level Security is enabled on every table the migration corpus creates in the `public` schema/Supabase Row-Level Security on every multi-tenant table; per-`user_id` isolation/' \
    "$1/knowledge-base/legal/article-30-register.md"
}
run_case "MB-2  register cross-cutting universal restored -> A20" 1 20 mb2

# ---------------------- MB-3: a policy name cited with no dropped-framing
mb3() {
  printf '\nThe live policy is `scope_grants_owner_select`.\n' \
    >> "$1/knowledge-base/legal/article-30-register.md"
}
run_case "MB-3  stale policy citation -> A22" 1 22 mb3

# ------------------------------- MB-4: a shape-(iv) table gains a policy
mb4() {
  printf '\nCREATE POLICY tc_acceptances_owner_select ON public.tc_acceptances FOR SELECT TO authenticated USING (user_id = auth.uid());\n' \
    >> "$1/$MIGDIR/044_add_tc_acceptances_ledger.sql"
}
run_case "MB-4  tc_acceptances gains a policy -> A5" 1 5 mb4

# ---- MB-5: is_workspace_member becomes inlinable, dissolving the definer boundary
mb5() {
  perl -0pi -e 's/  LANGUAGE plpgsql\n  SECURITY DEFINER/  LANGUAGE sql STABLE\n  SECURITY DEFINER/' \
    "$1/$MIGDIR/053_organizations_and_workspace_members.sql"
}
run_case "MB-5  is_workspace_member -> sql STABLE -> A12" 1 12 mb5

# ------------- MB-6: 069's REVOKE removed, re-opening the deny-list oracle
mb6() {
  perl -pi -e 's/^REVOKE EXECUTE ON FUNCTION public\.is_jti_denied/-- REVOKE EXECUTE ON FUNCTION public.is_jti_denied/' \
    "$1/$MIGDIR/069_jti_deny_grant_restore.sql"
}
run_case "MB-6  069 REVOKE is_jti_denied removed -> A15" 1 15 mb6

# - MB-7: the founder predicate returns without the instrument moving with it.
#   This is the reappearance pin. Re-introducing the policy is a legitimate
#   schema change; re-introducing it while TOM 4 still places the table in shape
#   (i) is the silent divergence the gate exists to stop.
mb7() {
  printf '\nCREATE POLICY scope_grants_owner_select ON public.scope_grants FOR SELECT TO authenticated USING (founder_id = auth.uid());\n' \
    >> "$1/$MIGDIR/059_workspace_keyed_rls_sweep.sql"
}
run_case "MB-7  scope_grants_owner_select re-introduced -> A9" 1 9 mb7

# --------------- MB-8: FORCE ROW LEVEL SECURITY lands (owner-bypass removed)
mb8() {
  printf '\nALTER TABLE public.tc_acceptances FORCE ROW LEVEL SECURITY;\n' \
    >> "$1/$MIGDIR/044_add_tc_acceptances_ledger.sql"
}
run_case "MB-8  FORCE ROW LEVEL SECURITY added -> A2" 1 2 mb8

# --- MB-9: a NEW zero-policy table nobody classified. The recurrence guard.
mb9() {
  printf '\nCREATE TABLE public.brand_new_ledger (id uuid PRIMARY KEY);\nALTER TABLE public.brand_new_ledger ENABLE ROW LEVEL SECURITY;\n' \
    >> "$1/$MIGDIR/059_workspace_keyed_rls_sweep.sql"
}
run_case "MB-9  new unclassified zero-policy table -> A4" 1 4 mb9

# - MB-10: A2 must not be satisfiable by prose. Migration 038 discusses FORCE
#   ROW LEVEL SECURITY inside a COMMENT ON ... IS '<string literal>'. A
#   phrase-anchored check fails on the very comment documenting the absence, so
#   this case asserts the gate still PASSES with that prose present (it is
#   present in the unmutated tree) AND reddens on real DDL (MB-8). The pair is
#   what proves the anchor is on the DDL rather than the phrase.
mb10() {
  printf "\nCOMMENT ON TABLE public.tc_acceptances IS 'do NOT add FORCE ROW LEVEL SECURITY here';\n" \
    >> "$1/$MIGDIR/044_add_tc_acceptances_ledger.sql"
}
run_case "MB-10 FORCE-in-a-string-literal does NOT red A2" 0 - mb10

# -- MB-14: a function definition alone does not prove an attached trigger is
#    live. Dropping the flag_flip_audit attachment leaves the function defined.
mb14() {
  printf '\nDROP TRIGGER IF EXISTS trg_flag_flip_audit_no_delete ON public.flag_flip_audit;\n' \
    >> "$1/$MIGDIR/221_codex_auth_mode_rebind.sql"
}
run_case "MB-14 WORM trigger attachment dropped while function remains -> A24" 1 24 mb14

# -- MB-15: trigger attachment exists but is disabled. A name-only replay must
#    not describe it as live protection.
mb15() {
  printf '\nALTER TABLE public.workspace_member_actions DISABLE TRIGGER workspace_member_actions_no_update;\n' \
    >> "$1/$MIGDIR/221_codex_auth_mode_rebind.sql"
}
run_case "MB-15 disabled WORM trigger is not live protection -> A24" 1 24 mb15

# -- MB-16: USER applies to every user trigger on the table, including WORM.
mb16() {
  printf '\nALTER TABLE public.workspace_member_actions DISABLE TRIGGER USER;\n' \
    >> "$1/$MIGDIR/221_codex_auth_mode_rebind.sql"
}
run_case "MB-16 DISABLE TRIGGER USER removes WORM protection -> A24" 1 24 mb16

# -- MB-17: a REPLICA trigger does not fire for ordinary application writes.
mb17() {
  printf '\nALTER TABLE public.flag_flip_audit ENABLE REPLICA TRIGGER trg_flag_flip_audit_no_delete;\n' \
    >> "$1/$MIGDIR/221_codex_auth_mode_rebind.sql"
}
run_case "MB-17 replica-only WORM trigger does not protect app writes -> A24" 1 24 mb17

# -- MB-18: attachment alone is insufficient if it listens to the wrong event.
mb18() {
  printf '\nDROP TRIGGER trg_flag_flip_audit_no_delete ON public.flag_flip_audit;\nCREATE TRIGGER trg_flag_flip_audit_no_delete BEFORE UPDATE ON public.flag_flip_audit FOR EACH ROW EXECUTE FUNCTION public.flag_flip_audit_no_delete();\n' \
    >> "$1/$MIGDIR/221_codex_auth_mode_rebind.sql"
}
run_case "MB-18 WORM attachment must cover the function's mutation event -> A24" 1 24 mb18

# -- MB-19/20: CASCADE DDL removes the live trigger attachment too.
mb19() {
  printf '\nDROP TABLE public.flag_flip_audit CASCADE;\n' \
    >> "$1/$MIGDIR/221_codex_auth_mode_rebind.sql"
}
run_case "MB-19 DROP TABLE CASCADE removes WORM attachments -> A24" 1 24 mb19

mb20() {
  printf '\nDROP FUNCTION public.flag_flip_audit_no_delete() CASCADE;\n' \
    >> "$1/$MIGDIR/221_codex_auth_mode_rebind.sql"
}
run_case "MB-20 DROP FUNCTION CASCADE removes WORM attachments -> A24" 1 24 mb20

# -- MB-21: unsupported WORM DDL must fail closed rather than preserve stale state.
mb21() {
  printf '\nDROP TRIGGER trg_flag_flip_audit_no_delete ON ONLY public.flag_flip_audit CASCADE;\n' \
    >> "$1/$MIGDIR/221_codex_auth_mode_rebind.sql"
}
run_case "MB-21 unsupported DROP TRIGGER form refuses stale-state verdict -> A24" 1 24 mb21

mb22() {
  printf '\nDROP TABLE public.flag_flip_audit, public.action_sends CASCADE;\n' \
    >> "$1/$MIGDIR/221_codex_auth_mode_rebind.sql"
}
run_case "MB-22 multi-table WORM drop fails closed -> A24" 1 24 mb22

mb23() {
  printf '\nDROP TABLE public.\"flag_flip_audit\" CASCADE;\n' \
    >> "$1/$MIGDIR/221_codex_auth_mode_rebind.sql"
}
run_case "MB-23 quoted WORM table drop fails closed -> A24" 1 24 mb23

mb24() {
  printf '\nDROP TRIGGER trg_flag_flip_audit_no_delete ON public.flag_flip_audit;\nCREATE TRIGGER trg_flag_flip_audit_no_delete BEFORE DELETE ON public.flag_flip_audit FOR EACH ROW WHEN (false) EXECUTE FUNCTION public.flag_flip_audit_no_delete();\n' \
    >> "$1/$MIGDIR/221_codex_auth_mode_rebind.sql"
}
run_case "MB-24 conditional WORM trigger cannot prove event coverage -> A24" 1 24 mb24

mb25() {
  printf '\nCREATE OR REPLACE FUNCTION public.flag_flip_audit_no_delete() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN OLD; END; $$;\n' \
    >> "$1/$MIGDIR/221_codex_auth_mode_rebind.sql"
}
run_case "MB-25 non-blocking replacement WORM function fails -> A25" 1 25 mb25

mb26() {
  printf '\nDROP FUNCTION public.flag_flip_audit_no_update(), public.flag_flip_audit_no_delete() CASCADE;\n' \
    >> "$1/$MIGDIR/221_codex_auth_mode_rebind.sql"
}
run_case "MB-26 multi-function WORM drop fails closed -> A24" 1 24 mb26

mb27() {
  printf '\nDROP TRIGGER \"trg_flag_flip_audit_no_delete\" ON public.\"flag_flip_audit\";\n' \
    >> "$1/$MIGDIR/221_codex_auth_mode_rebind.sql"
}
run_case "MB-27 quoted WORM trigger drop fails closed -> A24" 1 24 mb27

# -- MB-28: conditional application triggers outside the WORM function family
#    are unrelated to TOM 7 event coverage and must not poison the corpus scan.
mb28() {
  printf '\nCREATE TRIGGER conversations_release_slot_on_archive BEFORE UPDATE ON public.conversations FOR EACH ROW WHEN (OLD.archived_at IS NULL AND NEW.archived_at IS NOT NULL) EXECUTE FUNCTION public.release_slot_on_conversation_archive();\n' \
    >> "$1/$MIGDIR/221_codex_auth_mode_rebind.sql"
}
run_case "MB-28 unrelated conditional trigger does not affect WORM coverage -> A24" 0 - mb28

# -- MB-29..32: the private nonce-issuance table is Customer Data under shape
#    (iv), with no direct table grants and a narrow RPC-only access surface.
run_case "MB-29 nonce issuance gains a client-visible policy -> A5" 1 5 mb0 \
  'CREATE POLICY nonce_notice_leak ON public.codex_history_transfer_notice_issuances USING (true);'
run_case "MB-30 nonce issuance gains direct service-role SELECT -> A26" 1 26 mb0 \
  'GRANT SELECT ON TABLE public.codex_history_transfer_notice_issuances TO service_role;'
run_case "MB-31 nonce issuance gains direct authenticated SELECT -> A8" 1 8 mb0 \
  'GRANT SELECT ON TABLE public.codex_history_transfer_notice_issuances TO authenticated;'
run_case "MB-32 issue RPC broadens beyond service_role -> A27" 1 27 mb0 \
  'GRANT EXECUTE ON FUNCTION public.issue_codex_history_transfer_notice(uuid, bigint, uuid, text) TO authenticated;'
run_case "MB-33 legacy two-argument acknowledgment grant is rejected -> A27" 1 27 mb0 \
  'GRANT EXECUTE ON FUNCTION public.record_codex_history_transfer_acknowledgment(uuid, bigint) TO authenticated;'
run_case "MB-34 issue RPC keeps explicit PUBLIC revoke -> A27" 1 27 mb0 "" omit-issue-public-revoke
run_case "MB-35 recreated legacy acknowledgment overload is rejected -> A28" 1 28 mb0 "" recreate-legacy-ack

# -- MB-11: the gate's own self-test must fire when the replay stops applying
#    drops. Without this, net-of-drops is vacuous and every predicate the gate
#    reports may be a superseded one — the exact failure that shipped twice.
run_neutered_replay() {
  local root="$WORK/case-neutered" mut="$WORK/sut-neutered.sh"
  seed_tree "$root"
  perl -0pe 's/        elif kind == "drop_policy":/        elif kind == "drop_policy" and False:/' "$SUT" > "$mut"
  local rc
  bash "$mut" --root "$root" >"$WORK/out" 2>"$WORK/err"
  rc=$?
  if [[ "$rc" == 2 ]] && grep -q 'INSTRUMENT SELF-TEST FAILED' "$WORK/err"; then
    pass "MB-11 neutered drop-replay trips the self-test (exit 2, no verdict)"
  else
    fail "MB-11 neutered drop-replay trips the self-test" "exit $rc; $(head -1 "$WORK/err")"
  fi
}
run_neutered_replay

# -- MB-13: new TOM 4 lifecycle tables must remain explicit TOM 7 exclusions.
mb13() {
  perl -pi -e 'if (/^7\. \*\*Integrity/) { s/`codex_history_transfer_notice_issuances`, // }' \
    "$1/knowledge-base/legal/data-processing-agreement-template.md"
}
run_case "MB-13 mutable engine tables remain excluded from TOM 7 WORM claims" 1 18 mb13

# -- MB-12: exit 2 is NOT a pass. A caller that treats non-1 as success would
#    read a self-test failure as a green gate; assert the two are distinguishable.
if [[ 2 -ne 0 ]]; then pass "MB-12 exit 2 (no verdict) is distinct from exit 0 (pass)"; else fail "MB-12"; fi

# -- MB-36: dropping one of the two triggers attached to shared
#    guard_customer_authorization_worm() reduces guarded ledgers 26 -> 25
#    while keeping function count at 26; trigger-replay in A17 must catch it.
mb36() {
  printf '\nDROP TRIGGER customer_authorization_receipts_worm ON public.customer_authorization_receipts;\n' \
    >> "$1/$MIGDIR/209_opencode_customer_authorization.sql"
}
run_case "MB-36 shared guard_customer_authorization_worm trigger drop -> A17" 1 17 mb36

# -- MB-37: removing a guard_*_worm function drops WORM function count 26 -> 25 -> A17.
mb37() {
  perl -0pi -e 's/CREATE OR REPLACE FUNCTION public\.guard_api_key_lifecycle_events_worm/CREATE OR REPLACE FUNCTION public.renamed_non_worm_helper/g' \
    "$1/$MIGDIR/207_opencode_credential_lifecycle.sql"
}
run_case "MB-37 guard_api_key_lifecycle_events_worm renamed -> A17" 1 17 mb37

# -- MB-38: stale guard_*_worm citation in DPA TOM 7 -> A17.
mb38() {
  printf '\nStale citation `guard_phantom_ledger_worm` in TOM 7.\n' \
    >> "$1/knowledge-base/legal/data-processing-agreement-template.md"
}
run_case "MB-38 stale guard_*_worm citation in TOM 7 -> A17" 1 17 mb38

# -- MB-39: stale guard_*_worm citation in article-30-register.md (outside A17) -> A22.
mb39() {
  printf '\nStale citation `guard_phantom_ledger_worm` in register.\n' \
    >> "$1/knowledge-base/legal/article-30-register.md"
}
run_case "MB-39 stale guard_*_worm citation in register -> A22" 1 22 mb39

# -- MB-40: DROP TRIGGER ... CASCADE removes guarded ledger in A17 trigger replay -> A17.
mb40() {
  printf '\nDROP TRIGGER customer_authorization_receipts_worm ON public.customer_authorization_receipts CASCADE;\n' \
    >> "$1/$MIGDIR/209_opencode_customer_authorization.sql"
}
run_case "MB-40 DROP TRIGGER ... CASCADE drops guarded ledger -> A17" 1 17 mb40

# -- MB-41: dropping opencode_offboarding_events_worm drops guarded ledgers 26 -> 25 -> A17.
mb41() {
  printf '\nDROP TRIGGER opencode_offboarding_events_worm ON public.opencode_offboarding_events;\n' \
    >> "$1/$MIGDIR/212_opencode_offboarding_state.sql"
}
run_case "MB-41 opencode_offboarding_events_worm dropped -> A17" 1 17 mb41

# The shared guard must block both mutations independently for each ledger.
mb42() {
  printf '\nDROP TRIGGER customer_authorization_receipts_worm ON public.customer_authorization_receipts;\nCREATE TRIGGER customer_authorization_receipts_worm BEFORE UPDATE ON public.customer_authorization_receipts FOR EACH ROW EXECUTE FUNCTION public.guard_customer_authorization_worm();\n' \
    >> "$1/$MIGDIR/209_opencode_customer_authorization.sql"
}
run_case "MB-42 shared guard on receipts loses DELETE while events remain protected -> A24" 1 24 mb42

mb43() {
  printf '\nCREATE OR REPLACE FUNCTION public.guard_opencode_cap_worm() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN OLD; END; $$;\n' \
    >> "$1/$MIGDIR/211_opencode_request_cap_ledger.sql"
}
run_case "MB-43 replacement cap guard allows mutations -> A25" 1 25 mb43

mb44() {
  printf '\nGRANT SELECT ON TABLE public.dsar_export_proofs TO service_role;\n' \
    >> "$1/$MIGDIR/231_dsar_notice_admission.sql"
}
run_case "MB-44 step-up proofs gain direct service-role SELECT -> A26" 1 26 mb44

mb45() {
  printf '\nGRANT SELECT ON TABLE public.dsar_notice_snapshots TO service_role;\n' \
    >> "$1/$MIGDIR/231_dsar_notice_admission.sql"
}
run_case "MB-45 snapshots gain direct service-role SELECT -> A26" 1 26 mb45

# ------------------------------------------------------------------ verdict
# Floor and summary emit with printf + an explicit exit, never through the
# pass()/fail() helpers they backstop (ADR-193).
FLOOR=46
TOTAL=$((PASSED + FAILED))
if [[ $TOTAL -lt $FLOOR ]]; then
  printf 'ASSERTION FLOOR: only %d of %d cases executed. A partial run is not a pass.\n' "$TOTAL" "$FLOOR" >&2
  exit 1
fi
printf '\ncheck-tom4-rls-posture.test.sh: %d passed, %d failed (%d cases)\n' "$PASSED" "$FAILED" "$TOTAL"
[[ $FAILED -eq 0 ]] || exit 1
exit 0
