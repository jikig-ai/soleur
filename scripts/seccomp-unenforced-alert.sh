#!/usr/bin/env bash
# seccomp-unenforced-alert.sh — actionable, no-SSH alert when the item-4 seccomp
# remediation redeploy terminally fails, leaving the running container's seccomp profile
# UNENFORCED (#6512, ADR-079 Fix 2a). SOURCED by
# .github/workflows/apply-deploy-pipeline-fix.yml AND scripts/seccomp-unenforced-alert.test.sh.
#
# WHY two surfaces: a red CI job among a page of green is invisible to a non-technical
# founder (the #6454/#6512 shape). operator-digest harvests action-required GitHub issues —
# never PR bodies or red jobs — so the GitHub issue is the primary operator-readable surface;
# the Sentry event is the secondary alerting plane.
#   1. Plain-language GitHub issue (label ci/seccomp-unenforced), deduped to ONE open issue
#      at a time — comment on the open one if present, else create.
#   2. Sentry event (feature:agent-sandbox op:seccomp-remediation-failed) → the dedicated
#      seccomp_remediation_failed issue-alert (apps/web-platform/infra/sentry/issue-alerts.tf).
#      This is an EVENT-driven emit, deliberately NOT a cron-monitor check-in — an event-driven
#      check-in to a cadence monitor's slug resets its missed-check-in clock and masks a
#      genuinely-missed scheduled beat (code-simplicity MEDIUM).
#
# FAIL-OPEN by contract: this runs on the failure path immediately before the workflow's own
# `exit 1`, so a telemetry hiccup must NEVER mask the real failure or abort the caller's
# strict-mode (`set -euo pipefail`) shell. Every external call is guarded; the function always
# returns 0.
#
# Env (all optional except a working `gh`): SENTRY_INGEST_DOMAIN / SENTRY_PROJECT_ID /
# SENTRY_PUBLIC_KEY (Sentry emit skipped if any is unset); SECCOMP_ALERT_RUN_URL /
# SECCOMP_ALERT_SHA (context woven into the issue body / recurrence comment); GH_TOKEN for `gh`.

# Refuse under xtrace (#7797): -x would print the Sentry curl, whose header expands
# SENTRY_PUBLIC_KEY (GH_TOKEN is only read by gh from the environment, never expanded here).
# `return` ends a `source` without killing the workflow step; `exit` covers direct execution.
case "$-" in
  *x*)
    printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2
    return 78 2>/dev/null || exit 78
    ;;
esac

seccomp_unenforced_alert() {
  local detail="${1:-unspecified}"
  local run_url="${SECCOMP_ALERT_RUN_URL:-}"
  local sha="${SECCOMP_ALERT_SHA:-}"

  # 1. Sentry event (dedicated seccomp_remediation_failed issue-alert). Fail-open.
  # Destination pin (#13331, the Rule D shape of apps/web-platform/infra/ci-deploy.sh): the key is
  # forwarded to "https://${SENTRY_INGEST_DOMAIN}/api/${SENTRY_PROJECT_ID}/store/", and both halves
  # are env-settable. A value outside the shape Sentry issues skips the emit (fail-open: the GitHub
  # issue below still files) instead of sending the key to an arbitrary host.
  if [[ -n "${SENTRY_INGEST_DOMAIN:-}" ]] && ! [[ "$SENTRY_INGEST_DOMAIN" =~ ^o[0-9]+\.ingest\.(de\.|us\.)?sentry\.io$ ]]; then
    echo "::warning::seccomp-unenforced: SENTRY_INGEST_DOMAIN is not a Sentry ingest host; Sentry event skipped"
  elif [[ -n "${SENTRY_PROJECT_ID:-}" ]] && ! [[ "$SENTRY_PROJECT_ID" =~ ^[0-9]+$ ]]; then
    echo "::warning::seccomp-unenforced: SENTRY_PROJECT_ID is not numeric; Sentry event skipped"
  elif [[ -n "${SENTRY_INGEST_DOMAIN:-}" && -n "${SENTRY_PROJECT_ID:-}" && -n "${SENTRY_PUBLIC_KEY:-}" ]]; then
    local payload=""
    payload="$(jq -n --arg d "$detail" \
      '{message: ("seccomp remediation redeploy failed — running container left UNENFORCED: " + $d),
        level: "error", platform: "other", logger: "apply-deploy-pipeline-fix",
        tags: {feature: "agent-sandbox", op: "seccomp-remediation-failed"},
        extra: {detail: $d}}' 2>/dev/null || true)"
    if [[ -n "$payload" ]]; then
      curl --disable --noproxy '*' -s -o /dev/null --max-time 10 -X POST \
        "https://${SENTRY_INGEST_DOMAIN}/api/${SENTRY_PROJECT_ID}/store/" \
        -H "Content-Type: application/json" \
        -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=${SENTRY_PUBLIC_KEY}" \
        -d "$payload" 2>/dev/null || echo "::warning::seccomp-unenforced: Sentry POST failed"
    fi
  fi

  # 2. Plain-language GitHub issue (the operator-readable surface). Dedupe: at most one open
  #    ci/seccomp-unenforced issue — comment on it if present, else create a fresh one.
  local existing=""
  existing="$(gh issue list --label ci/seccomp-unenforced --state open \
    --json number --jq '.[0].number // empty' 2>/dev/null || true)"

  if [[ -n "$existing" ]]; then
    gh issue comment "$existing" \
      --body "Recurred${sha:+ on \`${sha}\`} — ${detail}.${run_url:+ CI run: ${run_url}}" \
      2>/dev/null || echo "::warning::seccomp-unenforced: failed to comment on #${existing}"
  else
    local body
    body="$(cat <<EOF
The security profile that isolates tenant agent sessions on the production server is **not being enforced**, and the automatic fix just failed.

**What this means:** the container sandbox is running with a wider system-call surface than intended — a security-hardening gap. The website itself stays up; there is no user-facing outage.

**What happens next:** no manual server access is needed. Re-running the **Apply deploy-pipeline-fix** workflow (via *Run workflow*), once the image pull path is healthy, will re-enforce the profile. This issue auto-updates if the failure recurs; close it once the profile is enforced again.

**Detail:** ${detail}${sha:+
**Commit:** \`${sha}\`}${run_url:+
**CI run:** ${run_url}}
EOF
)"
    # Idempotently ensure the labels exist before filing — `gh issue create` HARD-FAILS on an
    # unknown label, and this call is fail-open, so a missing label would silently drop the PRIMARY
    # operator surface (the issue) down to an invisible CI ::warning:: — the exact #6454/#6512
    # invisibility this fix exists to eliminate. Self-bootstrapping (fresh clone / tenant repo /
    # label deletion), matching the scheduled-inngest-health.yml precedent.
    gh label create ci/seccomp-unenforced --color B60205 \
      --description "seccomp profile not enforced on the server; auto-remediation failed (#6512)" \
      2>/dev/null || true
    gh label create domain/engineering 2>/dev/null || true
    gh label create priority/p1-high 2>/dev/null || true
    gh issue create \
      --label ci/seccomp-unenforced --label domain/engineering --label priority/p1-high \
      --title "Security profile (seccomp) not enforced on the server — auto-remediation failed" \
      --body "$body" \
      2>/dev/null || echo "::warning::seccomp-unenforced: failed to file ci/seccomp-unenforced issue"
  fi
  return 0
}

# Direct execution writes only under --apply (#13331): a bare invocation -- by a person, or by an
# agent executing every path a data file lists -- must not file an issue or post to Sentry. The
# workflow SOURCES this file and calls seccomp_unenforced_alert directly, so the gate lives here, outside the
# function, and the sourced path is unchanged.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  USAGE="usage: seccomp-unenforced-alert.sh --apply <detail>
  Files (or comments on) a GitHub alert issue and posts a Sentry event. Without --apply it writes
  nothing and exits 64 (--help alone prints this and exits 0). The workflow sources this file;
  direct execution is for a person only."
  if [[ "${1:-}" == --apply && $# -eq 2 && -n "${2}" && "${2}" != -* ]]; then
    seccomp_unenforced_alert "${2}"
  elif [[ $# -eq 1 && ( "${1}" == -h || "${1}" == --help ) ]]; then
    printf '%s\n' "$USAGE"; exit 0
  else
    printf '%s\n' "$USAGE" >&2; exit 64
  fi
fi
