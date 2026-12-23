#!/usr/bin/env bash
# SDK-bump sandbox gate — #5875 item 3 / ADR-079.
#
# The #5849 P0 shipped GREEN because a routine @anthropic-ai/claude-agent-sdk bump
# (0.2.85→0.3.197) split bwrap's unshare() and nothing FORCED a human to look. This
# gate closes that class deterministically (no model turn, no creds — ADR-079
# option (b)): it runs BLOCKING in ci.yml's `lockfile-sync` member step of `guards-ruleset` (a branch-protection
# required check) on every PR.
#
# Two assertions:
#
#   1. PRESENCE — BOTH @anthropic-ai/claude-agent-sdk AND @anthropic-ai/claude-code
#      MUST resolve in package-lock.json.
#
#      This was PARITY (package-lock vs bun.lock) until ADR-191 made npm the single
#      lockfile of record; with bun.lock deleted there is no second lockfile to compare
#      against, so the cross-lockfile half is retired.
#
#      The remaining arm is NOT vestigial and must not be deleted with the other half.
#      Section 2's bump detection is `[[ -n "$base_v" && -n "$head_v" && … ]]`, which
#      SHORT-CIRCUITS TO GREEN on an empty `head_v` — an SDK package that vanishes from
#      the lockfile silently satisfies the gate. The `[[ -z "$pv" ]]` arm below is the
#      only thing that catches that, so retiring it would reopen the #5849 "a routine
#      SDK bump shipped green because nothing forced a look" class this gate exists to
#      close. lint-dual-lockfile.test.sh row 8 asserts the arm is still here.
#
#   2. BUMP DETECTION + ACK (ADR-079 guardrail 2 — "no silent green on a detected
#      bump"). When either SDK package's resolved version in package-lock.json changes
#      vs the base branch, the merge is GATED until a commit in the branch carries the
#      `sdk-bump-verified:` acknowledgement token. The faithful real-argv validation
#      (drive the bumped SDK's real bwrap argv against the committed seccomp profile)
#      is deferred to a creds-gated follow-up (ADR-079 deferral B); until it is wired,
#      the ack is a REQUIRED maintainer attestation that the committed profile was
#      validated against the new SDK by hand. A silent skip is forbidden (it would
#      re-create #5849's silent-green).
#      Beside the ack, a bump of @anthropic-ai/claude-agent-sdk itself prints one advisory line naming the allow-cache
#      re-measure command (#12906); it never changes the gate's result.
#
# Env overrides (for apps/web-platform/scripts/sdk-bump-sandbox-gate.test.sh — the
# gate is otherwise zero-config against the real repo):
#   SDK_GATE_PKG_LOCK       path to head package-lock.json      (default: apps/web-platform/package-lock.json)
#   SDK_GATE_BASE_REF       git ref for the merge base          (default: origin/main)
#   SDK_GATE_BASE_PKG_LOCK  path to base package-lock.json      (default: `git show $BASE_REF:...`)
#   SDK_GATE_ACK_TEXT       commit-message text to scan for ack (default: `git log $BASE_REF..HEAD --format=%B`)

set -euo pipefail
case "$-" in
  *x*)
    if [ -n "${ACK_TOKEN:+x}${ANTHROPIC_API_KEY:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

PKG_LOCK="${SDK_GATE_PKG_LOCK:-apps/web-platform/package-lock.json}"
BASE_REF="${SDK_GATE_BASE_REF:-origin/main}"
ACK_TOKEN="sdk-bump-verified"

SDK_PACKAGES=("@anthropic-ai/claude-agent-sdk" "@anthropic-ai/claude-code")

# Branch commit messages for the ack scan. MUST distinguish "no ack on the
# branch" from "the range could not be read": the previous
# `git log … 2>/dev/null || true` conflated them, so a shallow BASE_REF (the
# workflow fetched origin/main at --depth=1) produced an EMPTY ack_text and the
# gate reported a missing acknowledgement no matter what the author wrote — the
# ack was unreachable, not absent. Reproduced: with a depth-1 base, `git log
# base..HEAD` exits 128 "unknown revision". Fail loudly and name the cause.
read_branch_messages() {
  local out rc
  # `if` (not `; rc=$?`): under `set -e` a failed `git log` aborts before the
  # read -- the error arm below would never name the shallow-fetch cause.
  if out="$(git log "${BASE_REF}..HEAD" --format=%B 2>/dev/null)"; then rc=0; else rc=$?; fi
  if (( rc != 0 )); then
    echo "::error::sdk-bump-gate: could not read the commit range '${BASE_REF}..HEAD' (git exit ${rc})." >&2
    echo "::error::This is NOT a missing acknowledgement — the range is unreadable, usually because '${BASE_REF}' was fetched shallow so there is no merge base. Deepen the fetch (drop --depth on the 'git fetch origin main'), or pass SDK_GATE_ACK_TEXT." >&2
    return 1
  fi
  printf '%s' "$out"
}

# Resolved version from a package-lock.json (npm v3 lockfile: packages map keyed by
# node_modules/<pkg>). Prints "" (never errors) when the package or file is absent.
pkglock_version() { # $1=lockfile $2=pkg
  [[ -f "$1" ]] || { printf ''; return 0; }
  jq -r --arg k "node_modules/$2" '.packages[$k].version // ""' "$1" 2>/dev/null || printf ''
}

fail=0

# --- 1. PRESENCE -----------------------------------------------------------------
for pkg in "${SDK_PACKAGES[@]}"; do
  pv="$(pkglock_version "$PKG_LOCK" "$pkg")"
  if [[ -z "$pv" ]]; then
    echo "::error::sdk-bump-gate: ${pkg} not found in ${PKG_LOCK} (deploy-authoritative lockfile). Section 2's bump detection short-circuits to green on an empty resolved version, so this arm is what stops a vanished SDK package from passing silently (#5849)."
    fail=1
    continue
  fi
  echo "sdk-bump-gate: presence OK — ${pkg} @ ${pv} (package-lock.json, deploy-authoritative)."
done

# --- 2. BUMP DETECTION + ACK -----------------------------------------------------
# Resolve the base package-lock.json (fixture override, else `git show`).
base_pkglock_content() {
  if [[ -n "${SDK_GATE_BASE_PKG_LOCK:-}" ]]; then
    cat "$SDK_GATE_BASE_PKG_LOCK" 2>/dev/null || true
  else
    git show "${BASE_REF}:apps/web-platform/package-lock.json" 2>/dev/null || true
  fi
}

BASE_TMP=""
BASE_CONTENT="$(base_pkglock_content)"
if [[ -n "$BASE_CONTENT" ]]; then
  BASE_TMP="$(mktemp)"
  printf '%s' "$BASE_CONTENT" > "$BASE_TMP"
fi

bumped_pkgs=()
agent_sdk_new=""
if [[ -n "$BASE_TMP" ]]; then
  for pkg in "${SDK_PACKAGES[@]}"; do
    head_v="$(pkglock_version "$PKG_LOCK" "$pkg")"
    base_v="$(pkglock_version "$BASE_TMP" "$pkg")"
    if [[ -n "$base_v" && -n "$head_v" && "$head_v" != "$base_v" ]]; then
      echo "sdk-bump-gate: DETECTED bump — ${pkg}: ${base_v} → ${head_v}"
      bumped_pkgs+=("$pkg")
      [[ "$pkg" == "@anthropic-ai/claude-agent-sdk" ]] && agent_sdk_new="$head_v"
    fi
  done
  if [[ -n "$agent_sdk_new" ]]; then
    # #12906: printed once per run, only when the Agent SDK itself moved (the script takes an Agent SDK version and
    # measures its bundled CLI; a claude-code-only bump has nothing to pass it), whether or not the ack trailer is
    # present. ADR-278 records why. The version comes from the PR's lockfile: anything but a semver prints as a placeholder.
    remeasure_v="<new-version>"
    if [[ "$agent_sdk_new" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then remeasure_v="$agent_sdk_new"; fi
    echo "sdk-bump-gate: re-measure the SandboxNetworkAccess allow cache on the new SDK before adopting it (ADR-278, #12906): mkdir -p /var/tmp/remeasure-sdk-${remeasure_v} && bash apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh ${remeasure_v} --out /var/tmp/remeasure-sdk-${remeasure_v}/verdict.json --markdown /var/tmp/remeasure-sdk-${remeasure_v}"
  fi
  rm -f "$BASE_TMP"
else
  echo "::warning::sdk-bump-gate: could not resolve the base package-lock.json (ref='${BASE_REF}'); skipping bump-vs-base detection. Presence is still enforced above. (In CI, ensure origin/main is fetched.)"
fi

if [[ "${#bumped_pkgs[@]}" -gt 0 ]]; then
  # Scan branch commit messages for the ack token (fixture override, else git log).
  if [[ -n "${SDK_GATE_ACK_TEXT+x}" ]]; then
    ack_text="${SDK_GATE_ACK_TEXT}"
  else
    ack_text="$(read_branch_messages)" || exit 1
  fi
  if grep -qiE "\b${ACK_TOKEN}\b" < <(printf '%s' "$ack_text"); then
    echo "sdk-bump-gate: SDK bump acknowledged (\`${ACK_TOKEN}\` present) — a maintainer attests the committed seccomp profile was validated against the new SDK. Proceeding."
  else
    echo "::error::sdk-bump-gate: an SDK version bump was detected (${bumped_pkgs[*]}) but NO \`${ACK_TOKEN}:\` acknowledgement is present in the branch commit messages."
    echo "::error::An SDK bump is exactly what caused the #5873 P0 (a split unshare() the seccomp profile did not allow). The #5913 canary replays the SDK's REAL bwrap argv but CANNOT reproduce the #5849 split-unshare EPERM (bwrap 0.11.x combines namespaces — see sandbox-canary-regression.test.sh layer B), so a human MUST still validate the committed profile (apps/web-platform/infra/seccomp-bwrap.json) against the new SDK, then add a commit trailer line: 'sdk-bump-verified: <how it was validated>'."
    fail=1
  fi
fi

# --- 3. CAPTURE GATE (ADR-079 deferral B / #5913) --------------------------------
# Only runs where explicitly enabled (SANDBOX_CANARY_GATE_ENABLED=1) — a dedicated
# creds-bearing CI job (bun + npm ci + ANTHROPIC_API_KEY). The always-run
# `lockfile-sync` member leaves this OFF so sections 1+2 (presence + bump-ack) run on
# every PR (incl. forks) WITHOUT the paid capture turn, and a routine edit to the
# canary script never trips a false ack-fallback. Fork PRs get no secrets → the
# capture job is skipped. TRUST-BOUNDARY NOTE (security review #5913 L1): a fork's
# fixture-ONLY edit (no SDK bump) is therefore NOT covered by any automated
# integrity check here — section 2's bump-ack fires only on a version bump. For
# fork PRs, fixture-edit integrity rests on HUMAN MERGE REVIEW (the fixture only
# executes post-merge, in bwrap, in the canary container). This is acceptable
# while the capture gate is dark-launch; if it is promoted to a required check,
# add a fork-safe fixture-integrity path (e.g. a maintainer re-verify on the base
# ref). See ci.yml `sandbox-canary-capture-gate` member step of `guards-advisory`.
if [[ "${SANDBOX_CANARY_GATE_ENABLED:-0}" == "1" ]]; then
# Re-capture + byte-diff the committed CANONICAL fixture when the diff touches a
# capture input. Block ONLY on `argv_drift` (deterministic once captured). Every
# other outcome — capture-mechanism failure, or absent creds on a fork PR — falls
# back to the `sdk-bump-verified:` ack (never hard-block on a flaky/paid model
# turn; never silent-green). The #5849 split-unshare discrimination is NOT here
# (bwrap combines namespaces so argv replay can't reproduce it); this gate's
# block signal is drift, and the deploy-time prod-container replay is the
# authoritative #5873-shape fleet-outage detector. Independent of check 2's
# bump-ack (a soft-degraded capture must never REMOVE the ack requirement).
# No colon in the default: an explicitly-empty SDK_GATE_CHANGED_FILES means "no
# relevant changes" (test injection); only an UNSET var falls back to the diff.
# The git arm is a SELECT reader: -z keeps a C-quoted name exact, --no-renames lists a rename's OLD path (moving a
# gated file away is a change to it), --ignore-submodules=none lists a hidden gitlink, and the pipefail scope makes a
# git failure the capture's status. A FAILED diff must not read as "no relevant changes" (the old `|| true` did):
# it sets git_failed, OR-ed into capture_trigger below (a separate flag: the `capture_trigger=0` line after this
# would clobber an assignment made here). A subshell inside `${VAR-...}` could not set a flag, hence the if/elif.
git_failed=0
if [[ -n "${SDK_GATE_CHANGED_FILES+x}" ]]; then
  CHANGED="$SDK_GATE_CHANGED_FILES"
elif ! CHANGED="$(set -o pipefail; git diff -z --no-renames --ignore-submodules=none --name-only "${BASE_REF}...HEAD" | tr '\0' '\n')"; then
  CHANGED=""
  git_failed=1
  echo "::warning::sdk-bump-gate: could not read the changed-file list (git diff ${BASE_REF}...HEAD failed); treating the capture gate as triggered."
fi
capture_trigger=0
[[ "${#bumped_pkgs[@]}" -gt 0 ]] && capture_trigger=1
[[ "$git_failed" -eq 1 ]] && capture_trigger=1
# Fixture-only edits are IN the trigger set: a hand-edit to sandbox-canary-argv.json
# is a command-injection sink into the prod canary container (ci-deploy.sh replay),
# so on a SAME-REPO PR (creds present) force a re-verify, else fail closed to the
# ack. NOTE: this only runs when the flag is set (same-repo capture job) — a fork's
# fixture-only edit reaches neither; see the trust-boundary note above.
# grep exits 0 on a match, 1 on none, above 1 when it could not run (a bad pattern): only a CLEAN miss may skip the gate. A
# failed here-string redirect also returns 1, so this routing does not cover a redirect failure.
ct_rc=0
# The #5863 outer-wrap mechanism joins the trigger set — argv builder,
# fixture, canary script, and (enumeration-seat) the files that define WHAT
# the gate measures: the in-image verify script that executes it, the shared
# isolation payload that defines `pass`, the interpose installer, and the
# Dockerfile that establishes the file-cap posture. A change to any of those
# silently retunes the mechanism without tripping the gate.
grep -qE 'apps/web-platform/(Dockerfile|server/agent-runner-sandbox-config\.ts|server/agent-auth-env-vars\.ts|server/c4-staging-root\.ts|server/agent-outer-wrap\.ts|server/agent-runner-query-options\.ts|scripts/sandbox-canary\.mjs|scripts/sandbox-canary-verify-in-image\.sh|scripts/lib/in-image-bwrap-recorder\.sh|infra/bwrap-shim/bwrap|scripts/tenant-isolation-inner-probe\.sh|infra/sandbox-canary-argv\.json|test/fixtures/sandbox-captured-calls\.json|infra/agent-outer-wrap-argv\.json)' <<<"$CHANGED" || ct_rc=$?
if (( ct_rc != 1 )); then
  capture_trigger=1
fi

require_capture_ack=0
if [[ "$capture_trigger" -eq 1 ]]; then
  if [[ -n "${ANTHROPIC_API_KEY:-}" ]]; then
    VERIFY_CMD="${SDK_GATE_VERIFY_CMD:-SANDBOX_CANARY_CAPTURE=1 bun apps/web-platform/scripts/sandbox-canary.mjs --verify apps/web-platform/infra/sandbox-canary-argv.json}"
    # stderr is deliberately NOT discarded. Under the CI override (ci.yml sets
    # SDK_GATE_VERIFY_CMD to sandbox-canary-verify-in-image.sh) the in-image copy
    # prints "FATAL: in-image copy failed" there on a truncated tree (#7007); the
    # DEFAULT command on the line above runs sandbox-canary.mjs directly and never
    # reaches that copy, so locally there is nothing new to see. `$( )` captures
    # stdout only, so letting stderr through cannot pollute the verdict.
    # Pinned by T15 in sdk-bump-sandbox-gate.test.sh — every other arm's VERIFY_CMD
    # is silent on stderr, so without T15 re-adding `2>/dev/null` stays green.
    # `|| true` stays — the ack-fallback below is intentional (tracked in issue 7043).
    verdict_json="$(bash -c "$VERIFY_CMD" | tail -1 || true)"
    v_verdict="$(printf '%s' "$verdict_json" | jq -r '.verdict // ""' 2>/dev/null || echo "")"
    v_reason="$(printf '%s' "$verdict_json" | jq -r '.reason // ""' 2>/dev/null || echo "")"
    if [[ "$v_reason" == "argv_drift" ]]; then
      echo "::error::sdk-bump-gate: a committed capture (infra/sandbox-canary-argv.json or test/fixtures/sandbox-captured-calls.json) is STALE vs a fresh SDK capture (argv_drift; the verdict above names the file). Re-run --capture and commit both refreshed files."
      fail=1
    elif [[ "$v_verdict" == "smoke_fail" ]]; then
      # #5863 T3.6: the vendored CLI failed to launch inside the real outer
      # wrap mount table — a bump (or our own table drift) added a path the
      # derived binds miss. Blocking: this is exactly the class the smoke
      # exists to catch; the deploy replay is the authoritative EPERM arm.
      echo "::error::sdk-bump-gate: outer-wrap CLI smoke FAILED (${v_reason}) — the vendored CLI cannot launch inside the #5863 outer mount table. Diff the bump's fs needs against server/agent-outer-wrap.ts bind set and the infra/agent-outer-wrap-argv.json fixture."
      fail=1
    elif [[ "$v_verdict" == "verify_ok" ]]; then
      echo "sdk-bump-gate: capture --verify OK — committed canonical fixture matches a fresh capture."
    else
      echo "::warning::sdk-bump-gate: canary --verify did not complete (verdict='${v_verdict}' reason='${v_reason}') — automated capture gave up; falling back to the \`${ACK_TOKEN}\` ack (now load-bearing for this change)."
      require_capture_ack=1
    fi
  else
    echo "::warning::sdk-bump-gate: ANTHROPIC_API_KEY absent (fork PR?) — cannot re-verify the canary fixture; falling back to the \`${ACK_TOKEN}\` ack."
    require_capture_ack=1
  fi
fi

if [[ "$require_capture_ack" -eq 1 ]]; then
  if [[ -n "${SDK_GATE_ACK_TEXT+x}" ]]; then
    ack_text="${SDK_GATE_ACK_TEXT}"
  else
    ack_text="$(read_branch_messages)" || exit 1
  fi
  if grep -qiE "\b${ACK_TOKEN}\b" < <(printf '%s' "$ack_text"); then
    echo "sdk-bump-gate: capture-gate ack present (\`${ACK_TOKEN}\`) — proceeding on the maintainer attestation."
  else
    echo "::error::sdk-bump-gate: the canary capture could not be verified automatically (see warning above) AND no \`${ACK_TOKEN}:\` ack is present. A maintainer must validate the committed profile against the SDK's real argv and add the ack trailer."
    fail=1
  fi
fi
fi  # SANDBOX_CANARY_GATE_ENABLED

if [[ "$fail" -ne 0 ]]; then
  exit 1
fi
echo "sdk-bump-gate: OK."
