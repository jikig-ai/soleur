#!/usr/bin/env bash
# inngest-dedicated-host-classify.sh — pure classifier for the DEDICATED inngest host's
# SOLEUR_INNGEST_SERVER_PROBE row (#7674). SOURCED by
# .github/workflows/scheduled-inngest-health.yml (5 arguments), by
# scripts/inngest-probe-heartbeat-feeder.sh (4 arguments) and by
# apps/web-platform/infra/inngest-dedicated-host-classify.test.sh; also directly executable (see
# the last block). No network, no side effects: given a row count plus three extracted fields
# (and optional flip-guard evidence) it echoes exactly one verdict token.
#
# WHY THIS EXISTS. inngest-server-probe.sh has emitted SOLEUR_INNGEST_SERVER_PROBE hourly since
# #6617a, and until now NOTHING read it. Measured 2026-08-25: the dedicated host had been
# `server_active=inactive` for 5.4 days on one unchanged boot_id, and every one of those ~130
# rows ALSO carried `cutover_flag=rolled-back` — symptom and cause in the same line, unread.
# Meanwhile scheduled-inngest-health.yml polled the WEB host and stayed green, because the web
# host was genuinely healthy. A dead dedicated host was invisible by construction.
#
# WHY THE BRAKE GETS ITS OWN VERDICT. `inactive` with a standing rollback flag is not a fault —
# it is the flip FSM's `rollback` arm having done exactly what it was told, then no-op'ing on
# every 30s tick since. Collapsing it into a generic "not serving" would page for a deliberate
# state while burying the one field that explains it. The remediations are disjoint: a brake is
# released by a cutover, an unexplained stop is a diagnosis.
#
# Verdicts:
#   healthy             server_active=active AND http_code=200
#   stopped-by-brake    not serving, AND cutover_flag ∈ {rollback, rolled-back} — the flag
#                       explains the stop; no restart can fix it, only a cutover releases it
#   awaiting-resume     server_active=activating AND cutover_flag=done AND owner_evidence is
#                       exactly `seen` (#13534): this host generation inherited
#                       INNGEST_CUTOVER_FLIP=done without its root-disk done-owner marker, so
#                       inngest-server-flip-guard refuses every start. The documented
#                       post-replace state; its one recovery is cutover-inngest.yml op=resume
#   not-serving         not serving, and neither the flag nor the guard evidence explains it —
#                       a genuine unknown
#   probe-unavailable   no row in the window, an unreadable query, or a row whose fields did
#                       not parse. NEVER "healthy": a missing signal must not read as a
#                       working one (the probe_unavailable discipline of the sibling
#                       classifier, scripts/inngest-liveness-classify.sh)
#
# NOTE ON ORDERING: the brake and awaiting-resume arms are evaluated only AFTER the serving
# check, so a host that is genuinely serving is never laundered into `stopped-by-brake` or
# `awaiting-resume` by a stale flag, and a flag can never launder a non-200 into health.
#
# WHY awaiting-resume NEEDS EVIDENCE, NOT JUST TWO FIELDS (#13534, CTO rulings F1/R5/R8). Its
# detail recommends `cutover-inngest.yml -f op=resume`, and op=resume WRITES `flushed` (runbook
# inngest-server.md § Inherited `done` after a host replace). It may only be recommended when the
# flip guard is provably the cause NOW: the 5th argument is `seen` only when the newest
# host-isolated, emitter-anchored flip-guard row is the done-owner BLOCK. Every other value —
# absent (the heartbeat feeder's 4-argument call), `none` (no such row, or a newer ALLOW/other
# BLOCK), `unread` (the evidence read or its selector could not run) — falls through to the
# existing table, so activating + done without evidence stays `not-serving`.

# $1 = row count from the Better Stack read, or __UNREADABLE__ when the query failed
# $2 = server_active field   $3 = http_code field   $4 = cutover_flag field
# $5 = OPTIONAL inherited-done owner evidence: seen | none | unread (absent = not read)
classify_dedicated_host() {
  local rows="$1" active="$2" code="$3" flag="$4" owner="${5:-}"

  # Absence and unreadability both fail to "cannot tell", never to health. A non-decimal count
  # reaches here only from a query failure sentinel, so it joins them rather than being coerced.
  case "$rows" in
    ''|*[!0-9]*) echo "probe-unavailable"; return 0 ;;
  esac
  if [[ "$rows" -eq 0 ]]; then echo "probe-unavailable"; return 0; fi

  # Rows existed but the fields did not parse — a shape change in the marker, or a row from a
  # renderer we do not understand. Same direction: cannot tell.
  if [[ -z "$active" || -z "$code" ]]; then echo "probe-unavailable"; return 0; fi

  if [[ "$active" == "active" && "$code" == "200" ]]; then echo "healthy"; return 0; fi

  # Exactly `seen` — never a default, never "non-empty". See WHY awaiting-resume NEEDS EVIDENCE.
  if [[ "$active" == "activating" && "$flag" == "done" && "$owner" == "seen" ]]; then
    echo "awaiting-resume"; return 0
  fi

  case "$flag" in
    rollback|rolled-back) echo "stopped-by-brake"; return 0 ;;
  esac

  echo "not-serving"
}

# DIRECT EXECUTION (#13534): `bash scripts/inngest-dedicated-host-classify.sh 1 activating 000 done
# seen` prints the verdict (the plan's pipe-free discoverability test). It MUST stay an `if … fi`
# block: the heartbeat feeder SOURCES this file and fails closed on a non-zero `source`, and a
# `[[ … ]] && { … }` tail would return 1 when sourced, stopping the heartbeat. Sourced, this block is
# skipped and the file's status is 0. Executed with fewer than the four required operands it prints a
# usage line and exits 2: with no arguments the classifier would otherwise answer `probe-unavailable`,
# a verdict, for a call that measured nothing.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  if [[ $# -lt 4 ]]; then
    echo "usage: $0 rows server_active http_code cutover_flag [owner_evidence seen|none|unread]" >&2
    exit 2
  fi
  classify_dedicated_host "$@"
  exit 0
fi
