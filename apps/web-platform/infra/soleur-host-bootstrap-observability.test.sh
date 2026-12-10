#!/usr/bin/env bash
set -euo pipefail
# (#7024 class) a pipe into `grep -q` SIGPIPEs its producer on an early match, and pipefail
# turns that into FALSE; _qgrep reads all of its input and discards it instead.
_qgrep() { grep "$@" >/dev/null; }

# Observability probe guard for the web-2 fresh-boot blind spot (#6090).
#
# CONTEXT: web-2 never completes a fresh boot — cloud-init dies SILENTLY after the
# seed-extract, before :9000 binds. The #6076 seed-pull fix made the seed BLOCK
# observable (baked ${sentry_dsn} on_err); this PR extends that observability across
# the whole POST-seed sequence (bootstrap.sh completion + the untrapped downstream
# cloud-init region) so ONE recreate names the last-reached stage in Sentry.
#
# Load-bearing additions this guard protects:
#   - baked-DSN preference in bootstrap.sh emit path (survives a broken doppler stage)
#   - a single `bootstrap_complete` breadcrumb (distinguishes "died IN bootstrap" from
#     "bootstrap completed, died downstream")
#   - a baked `soleur-boot-emit` written by bootstrap.sh for the downstream region
#     (zero user_data cost; note the 32,768-byte cap applies to the base64gzip render, not
#     the raw file — `gzip -9 -c cloud-init.yml | base64 -w0 | wc -c` is ~17 KB, so there is
#     ~15 KB of real headroom post-#6090; the old "~0.4 KB" figure predates the gzip wrap)
#   - READINESS GATES (cloudflared_ready / webhook_bound) — the ONLY detector for an
#     async systemd-service death (enable returns 0, service never binds :9000)
#   - H3 fix: restore `set +e` after the extraction block so its `set -e` no longer
#     LEAKS into the bare downstream apt/cloudflared region (cloud-init runs runcmd as
#     ONE /bin/sh; the leak + disarmed trap = a silent whole-runcmd abort = the symptom)
#   - EU Sentry data-plane (de.sentry.io) in the recreate workflow's auto-read
#   - byte-equality lockstep of every emit `message` against the workflow QUERY

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BOOT="$DIR/soleur-host-bootstrap.sh"
CI="$DIR/cloud-init.yml"
BASTION_CI="$DIR/bastion-cloud-init.yml"  # #12866: the bastion emits the same boot-stage message
WF="$DIR/../../../.github/workflows/apply-web-platform-infra.yml"
# The fresh-host boot-trail reader, EXTRACTED from web_host_create's inline `run:` block so
# the web_host_replace path (#6969) executes the same bytes. Every assertion below that is
# about the READER's own behaviour (the QUERY literals, the EU endpoint, the Doppler token
# source, the client-side MSG_RE filter) now reads this file; the assertions about a JOB's
# WIRING stay scoped to $JOB. Splitting them that way is the point of the extraction — one
# body to pin, and a separate check that each caller still invokes it.
TRAIL="$DIR/scripts/fresh-host-boot-trail.sh"

# The birth job's own block, not the whole workflow. Every AC8/AC13/AC14/AC16
# assertion below is about what THE BIRTH PATH does, and the file holds eight other
# dispatch jobs; a whole-file grep would let a sibling job's Doppler read or Sentry
# host satisfy an assertion about this one. That is the exact shape of vacuous pass
# these five assertions were removed rather than left to become.
#
# `$0 ~ /^  [A-Za-z0-9_-]+:/` is the top-level job header; capture flips on ours and
# off at the next one. Capture ALSO closes on `^  #` — a job-level comment preamble.
# A following job's preamble is not a header, so header-only capture ran past the end
# of this job and collected the NEXT job's prose (19 lines, mentioning `terraform
# apply` and "read-only"), which is precisely the sibling-satisfies-our-assertion
# shape this extraction exists to prevent. The birth job's body is indented four
# spaces or more, so a two-space `#` is always someone else's preamble.
JOB="$(awk '/^  [A-Za-z0-9_-]+:/ { cap = ($0 ~ /^  web_host_create:/) } /^  #/ { cap = 0 } cap' "$WF" || true)"

pass=0; fail=0
ok() { pass=$((pass + 1)); echo "[ok] $1"; }
no() { fail=$((fail + 1)); echo "[FAIL] $1" >&2; }
# Instrument self-test: both helpers must move their counters, or every verdict below is void.
ok "instrument self-test (pass arm)" >/dev/null; no "instrument self-test (fail arm)" 2>/dev/null
[ "$pass" -eq 1 ] && [ "$fail" -eq 1 ] || { printf 'instrument self-test broken\n'; exit 2; }
pass=0; fail=0

# Deliberately-nonzero grep inside a command substitution must not trip `set -e`
# (accumulate-then-exit foot-gun): the trailing `|| true` keeps a no-match empty.
line_of() { { grep -nF -- "$2" "$1" 2>/dev/null | sed -n '1p' | cut -d: -f1; } || true; }

# ── AC0: the extraction above is actually job-scoped ──────────────────────────────
# Every assertion that greps $JOB inherits its correctness from this one. Measured,
# not assumed: the block must be non-empty, must open on our own header, and must
# carry no two-space `#` — the marker of another job's preamble leaking in.
if [[ -n "$JOB" ]] && head -1 <<<"$JOB" | _qgrep -E '^  web_host_create:' \
   && ! grep -qE '^  #' <<<"$JOB"; then
  ok "AC0: web_host_create block is job-scoped (opens on its header, no foreign preamble)"
else
  no "AC0: web_host_create block extraction is wrong — every \$JOB assertion below is unsound"
fi

# ── AC1 (B): cosign ENFORCE is not on the fresh-boot path (documentation guard) ──
# Since #6129 ci-deploy.sh defaults to enforce: a failed verify keeps the OLD container live on a
# running host. The fresh-boot path must stay free of cosign verify, because there is no old
# container to fall back to there. (A regression that wired enforce into cloud-init would
# reintroduce the exact silent-abort class this PR investigates.)
if grep -qE 'IMAGE_VERIFY_MODE:-enforce' "$DIR/ci-deploy.sh"; then
  ok "AC1: IMAGE_VERIFY_MODE default is enforce in ci-deploy.sh only (#6129)"
else
  no "AC1: expected IMAGE_VERIFY_MODE:-enforce default in ci-deploy.sh (#6129)"
fi
# #6122: match a cosign INVOCATION, not the word in a comment. cloud-init.yml's
# daemon.json block documents "cosign digest-pinning is the integrity guard, not TLS"
# (explaining why plain-HTTP zot is safe) — that comment is documentation, not a call.
# Exclude comment lines so the guard tracks the real invariant (no cosign VERIFY runs
# on the fresh-boot path — it lives only in ci-deploy.sh).
# #7024: capture-then-herestring, never `producer | grep -q`. Under `set -o pipefail`
# grep -q exits on its first match and closes the pipe; the upstream whole-file grep then
# takes SIGPIPE (141) and pipefail propagates it, so the `if` reads FALSE even though the
# pattern MATCHED. Intermittent by nature — it needs the producer to still be writing.
_COSIGN_LINES="$(grep -E 'cosign' "$CI" || true)"
if grep -qvE '^[[:space:]]*#' <<<"$_COSIGN_LINES" && [[ -n "$_COSIGN_LINES" ]]; then
  no "AC1: cloud-init.yml must NOT invoke cosign (verify lives only in ci-deploy.sh)"
else
  ok "AC1: no cosign call in the fresh-boot cloud-init sequence"
fi

# ── AC2: cloud-init passes the baked DSN into the bootstrap invocation ──
# shellcheck disable=SC2016
if grep -qE "SOLEUR_SENTRY_DSN='\\\$\{sentry_dsn\}'" "$CI"; then
  ok "AC2: cloud-init passes SOLEUR_SENTRY_DSN='\${sentry_dsn}' to bootstrap"
else
  no "AC2: bootstrap invocation must pass SOLEUR_SENTRY_DSN='\${sentry_dsn}' (item A)"
fi

# ── AC3: bootstrap emit path prefers the baked DSN before any doppler fetch ──
# One shared _sentry_emit resolves DSN preferring SOLEUR_SENTRY_DSN; emit_fail and the
# bootstrap_complete breadcrumb both route through it (ghcr_login_warn, its third caller, was
# deleted with the GHCR login by #8036 1d).
if grep -qE '\$\{SOLEUR_SENTRY_DSN:-' "$BOOT"; then
  ok "AC3: bootstrap resolves DSN preferring \${SOLEUR_SENTRY_DSN:-<doppler>}"
else
  no "AC3: bootstrap must prefer \${SOLEUR_SENTRY_DSN:-...} before doppler secrets get"
fi
if grep -qE '_sentry_emit' "$BOOT"; then
  ok "AC3: shared _sentry_emit helper present"
  # The doppler-fallback PREFERENCE (the `DSN="${SOLEUR_SENTRY_DSN:-}"` assignment) must live
  # in exactly one place (_sentry_emit). Note: the baked soleur-boot-emit gets its DSN via a
  # separate sed-splice (`sed …${SOLEUR_SENTRY_DSN:-}…`), which is a value-bake, not a
  # doppler-preference — so it is deliberately excluded by anchoring on the assignment form.
  n_pref=$(grep -cE 'DSN="\$\{SOLEUR_SENTRY_DSN:-\}"' "$BOOT" || true)
  if [ "$n_pref" -eq 1 ]; then
    ok "AC3: doppler-fallback DSN preference lives in exactly one place ($n_pref)"
  else
    no "AC3: DSN preference assignment should appear once (found $n_pref) — factor into _sentry_emit"
  fi
else
  no "AC3: expected a shared _sentry_emit helper used by emit_fail + the bootstrap_complete breadcrumb"
fi

# ── AC4: bootstrap_complete breadcrumb precedes the sentinel ──
bc_ln=$(line_of "$BOOT" 'bootstrap_complete')
# Anchor on the actual sentinel WRITE (`: > …`), not the header comment that also
# names the sentinel path (line ~17).
sentinel_ln=$(line_of "$BOOT" ': > /run/soleur-hostscripts.ok')
if [ -n "$bc_ln" ] && [ -n "$sentinel_ln" ] && [ "$bc_ln" -lt "$sentinel_ln" ]; then
  ok "AC4: bootstrap_complete breadcrumb (line $bc_ln) precedes the sentinel (line $sentinel_ln)"
else
  no "AC4: a bootstrap_complete breadcrumb must precede /run/soleur-hostscripts.ok (bc=$bc_ln sentinel=$sentinel_ln)"
fi

# ── AC5 (fail-open — structural enclosure, NOT per-line || true) ──
# The emit boundary is centralized in _sentry_emit; assert it is enclosed in a
# ( set +e … ) || true subshell so no emit can trip set -e and brick the boot.
if awk '/_sentry_emit\(\)/{f=1} f&&/\( set \+e/{s=1} f&&s&&/\) \|\| true/{print "found"; exit}' "$BOOT" | _qgrep found; then
  ok "AC5: _sentry_emit body is enclosed in ( set +e … ) || true (fail-open)"
else
  no "AC5: _sentry_emit must wrap its DSN-resolve+POST in ( set +e … ) || true"
fi
# emit_fail disarms the EXIT trap before emitting (so a slow curl cannot re-enter).
if awk '/^emit_fail\(\)/{f=1} f&&/trap - EXIT/{print "found"; exit}' "$BOOT" | _qgrep found; then
  ok "AC5: emit_fail runs trap - EXIT before emitting"
else
  no "AC5: emit_fail must call trap - EXIT first"
fi

# ── H3 (candidate ROOT CAUSE): restore set +e after the extraction block ──
# cloud-init joins runcmd into ONE /bin/sh; the extraction block's `set -e` (never
# restored) LEAKED into the bare downstream apt/cloudflared commands with the on_err
# trap disarmed → a transient non-zero silently aborted the whole runcmd. The fix
# restores the "runcmd is NOT under a top-level set -e" invariant the terminal block
# already assumes.
if grep -qE 'set \+e.*H3' "$CI"; then
  ok "H3: set +e restored after the extraction block (leak scoped)"
else
  no "H3: expected a 'set +e  # H3 …' restoring errexit-off after the extraction block"
fi
# Non-vacuity: the set +e must appear AFTER the extraction's rm -rf "$SEED" and
# BEFORE the bare cloudflared install (now the pinned .deb block — same "first
# leak-vulnerable downstream command" role the apt install used to fill).
rm_ln=$(line_of "$CI" 'rm -rf "$SEED"')
h3_ln=$(grep -nE 'set \+e.*H3' "$CI" | sed -n '1p' | cut -d: -f1 || true)
apt_ln=$(line_of "$CI" 'cloudflared-linux-amd64.deb')
if [ -n "$rm_ln" ] && [ -n "$h3_ln" ] && [ -n "$apt_ln" ] && [ "$rm_ln" -lt "$h3_ln" ] && [ "$h3_ln" -lt "$apt_ln" ]; then
  ok "H3: set +e (line $h3_ln) sits between extraction end ($rm_ln) and the cloudflared install ($apt_ln)"
else
  no "H3: set +e must sit after rm -rf \$SEED ($rm_ln) and before the cloudflared install ($apt_ln); h3=$h3_ln"
fi

# ── AC6 (readiness gates — the load-bearing async-death detector) ──
# The poll logic is BAKED (soleur-wait-ready, authored by bootstrap.sh → 0 user_data, the
# ~0.4 KB cap headroom forbids an inline loop); cloud-init carries only the call-sites, each
# `|| exit 1` so a never-ready service aborts the boot.
if grep -qE 'cat > /usr/local/bin/soleur-wait-ready' "$BOOT" \
   && grep -qE 'systemctl is-active --quiet "\$NAME"' "$BOOT" \
   && grep -qE 'soleur-boot-emit "\$STAGE" fatal' "$BOOT"; then
  ok "AC6: soleur-wait-ready baked with a bounded poll + fatal-on-timeout"
else
  no "AC6: bootstrap.sh must bake soleur-wait-ready (poll + soleur-boot-emit <stage> fatal + exit 1)"
fi
if grep -qE 'soleur-wait-ready service cloudflared cloudflared_ready \|\| exit 1' "$CI"; then
  ok "AC6: cloud-init calls the cloudflared_ready gate (|| exit 1 aborts boot on timeout)"
else
  no "AC6: cloud-init must call soleur-wait-ready service cloudflared cloudflared_ready || exit 1"
fi
# webhook_bound: the :9000 bind gate — the load-bearing detector for the primary symptom.
if grep -qE 'soleur-wait-ready port 9000 webhook_bound \|\| exit 1' "$CI"; then
  ok "AC6: cloud-init calls the webhook_bound :9000 gate (|| exit 1 aborts boot on timeout)"
else
  no "AC6: cloud-init must call soleur-wait-ready port 9000 webhook_bound || exit 1"
fi

# ── AC6b (no tolerance inversion + composite trap) ──
# Bare currently-tolerated commands keep their disposition (the /mnt/data mount stays survivable;
# the cloudflared apt lines are NOT wrapped in a fresh set -e + exit 1 block).
#
# #6604 RE-POINT (Q6/C10): the /mnt/data mount was pinned from the ambiguous scsi-0HC_Volume_*
# glob to the stable by-id device (once the LUKS volume attaches the glob binds the wrong device).
# The fstab line keeps `nofail`, which survives EVERY boot (not just the one runcmd pass).
# #6931 RE-POINT: the /mnt/data mount moved from the runcmd chain into the baked
# workspaces-luks-provision.sh, and its failure is now DELIBERATELY fatal (hard gate + `poweroff -f`
# before anything writes under /mnt/data) — a host whose data volume is not on the LUKS mapper must
# not serve, so the old "stays survivable" disposition is intentionally reversed for this one mount.
# What this AC still protects: no ambiguous glob, the device stays pinned by-id, fstab keeps `nofail`
# (a boot-time degrade is pageable, never a boot hang), and the fatal path is NAMED (boot-emit stage).
# The gate's PREDICATE is executed, not grepped, in fresh-boot-parity.test.sh section 20.
PROV_SH="$DIR/workspaces-luks-provision.sh"
if grep -qE 'mount /dev/disk/by-id/scsi-0HC_Volume_\* /mnt/data' "$CI"; then
  no "AC6b: the ambiguous scsi-0HC_Volume_* glob mount for /mnt/data must be REMOVED (#6604 pin by-id)"
elif _pin_line="$(grep -F 'WORKSPACES_LUKS_DEV=/dev/disk/by-id/scsi-0HC_Volume_%s' "$CI")" && [[ "$_pin_line" == *"'"'${workspaces_volume_id}'"'"* ]] \
  && grep -qE "^FSTAB_LINE='/dev/mapper/workspaces /mnt/data ext4 defaults,nofail 0 2'\$" "$PROV_SH" \
  && grep -qE 'workspaces_luks_not_mounted fatal; poweroff -f' "$CI"; then
  ok "AC6b: /mnt/data is by-id-pinned, fstab keeps nofail, and the fatal path is a NAMED fail-closed gate (#6931)"
else
  no "AC6b: /mnt/data must be by-id-pinned, keep fstab 'nofail' and fail closed through the named workspaces_luks_not_mounted gate"
fi
# plugin_seed + inngest keep a COMPOSITE trap that still calls cleanup.
n_comp=$(grep -cE "trap 'rc=\\\$\?; cleanup;" "$CI" || true)
if [ "${n_comp:-0}" -ge 2 ]; then
  ok "AC6b: plugin_seed + inngest use composite traps that still call cleanup ($n_comp)"
else
  no "AC6b: plugin_seed/inngest must use 'trap \"rc=\$?; cleanup; …\" EXIT' (found $n_comp, need >=2)"
fi

# ── AC7 (byte cap): the downstream emitter is written ONCE (baked), not duplicated ──
# soleur-boot-emit is authored by bootstrap.sh (baked → 0 user_data); cloud-init only
# CALLS it. A duplicated ~20-line emit body per block would blow the cap.
if grep -qE 'cat > /usr/local/bin/soleur-boot-emit' "$BOOT"; then
  ok "AC7: soleur-boot-emit is written once by bootstrap.sh (baked, 0 user_data body)"
else
  no "AC7: bootstrap.sh must author /usr/local/bin/soleur-boot-emit once (baked)"
fi
# cloud-init must NOT contain the emit body (no cat-of-emitter, no inline curl store).
if grep -qE 'cat > /usr/local/bin/soleur-boot-emit' "$CI"; then
  no "AC7: cloud-init must not re-author the emitter (bake it in bootstrap.sh instead)"
else
  ok "AC7: cloud-init.yml carries only soleur-boot-emit CALL sites (no duplicated body)"
fi

# ── CAPABILITY RESTORED 2026-07-26 (#6730) ────────────────────────────────────
# AC8 / AC8b / AC13 / AC14 / AC16 were asserted against the `web_2_recreate` job
# until #6575 deleted it with the web-2 dispatch sweep. It was the only consumer of
# $WF here, so the five assertions lost their subject and were removed rather than
# left to pass vacuously — with the instruction to re-add them the moment an
# automated host-create path existed. `web_host_create` is that path, and these are
# those assertions, re-pointed. Nothing about them was ever web-2-specific.
#
# The requirement they carry, restated once so the next reader does not have to
# reconstruct it from the git history: the pre-extraction boot stages emit through
# the BAKED ${sentry_dsn} and nothing else — doppler is not installed yet, so its
# fallback is dead code on a fresh host. An empty DSN at birth means the host boots
# dark: no telemetry, no page, no signal that it died. And `runcmd` is
# once-per-instance, so a host that aborts at stage=verify is not repairable by a
# reboot, only by replacement. That is why the DSN check is a precondition of the
# create rather than a check on the result.
# ------------------------------------------------------------------------------

# The block must exist at all. Every assertion below greps $JOB, and grep against an
# empty string simply finds nothing — so without this floor, deleting the job would
# turn all five into silent passes, which is precisely the failure mode #6575
# refused to leave behind.
if [ -s "$TRAIL" ]; then
  ok "AC8-16 floor: the extracted boot-trail reader $(basename "$TRAIL") exists and is non-empty"
else
  no "AC8-16 floor: $TRAIL is missing or empty — every reader-scoped assertion below greps nothing and would pass vacuously"
fi
if [ -n "$JOB" ]; then
  ok "AC8-16 floor: the web_host_create job block was extracted from $(basename "$WF")"
else
  no "AC8-16 floor: no web_host_create job in $(basename "$WF") — the five restored assertions have no subject and would all pass vacuously"
fi

# ── AC8 (lockstep, byte-equality): every emit message is a substring of the QUERY ──
# The surfacing step's QUERY is the only thing standing between a dead host and a
# green-looking dispatch, and it names the emit messages as literals. A rename on
# either side leaves the query matching nothing — a dark read that reports "the host
# emitted nothing" identically to a host that genuinely did. So the check runs in
# BOTH directions: every literal in the QUERY must be emitted somewhere, and every
# canonical emit must appear in the QUERY.
QUERY_LINE=$({ grep -nE "^\s*QUERY='" "$TRAIL" || true; } | sed -n '1p' | cut -d: -f1)
if [ -z "$QUERY_LINE" ]; then
  no "AC8: could not locate the QUERY line in $(basename "$TRAIL")"
else
  QUERY=$(sed -n "${QUERY_LINE}p" "$TRAIL")
  for msg in \
    "soleur-hostscript-seed failed" \
    "soleur-host-bootstrap failed" \
    "soleur-host-bootstrap complete" \
    "soleur-cloud-init boot stage" \
    "app image served"; do
    if printf '%s' "$QUERY" | _qgrep -F -- "$msg"; then
      ok "AC8: QUERY includes message \"$msg\""
    else
      no "AC8: the boot-trail reader's QUERY is missing message \"$msg\" (lockstep drift re-opens the blind spot)"
    fi
  done
  for pair in \
    "soleur-hostscript-seed failed:$CI" \
    "soleur-host-bootstrap failed:$BOOT" \
    "soleur-host-bootstrap complete:$BOOT" \
    "soleur-cloud-init boot stage:$BOOT" \
    "soleur-cloud-init boot stage:$BASTION_CI" \
    "app image served by zot:$CI"; do
    msg="${pair%%:*}"; src="${pair##*:}"
    if grep -qF -- "$msg" "$src"; then
      ok "AC8: message \"$msg\" is emitted in $(basename "$src")"
    else
      no "AC8: message \"$msg\" not found in $(basename "$src") (query would match nothing)"
    fi
  done

  # (#8651) The reverse pair above is the FULL `app image served by zot`, not the QUERY prefix:
  # the two GHCR messages share the prefix, so a bare-prefix pair stays green after an app_zot
  # rename. Pin that the QUERY literal IS a prefix of it (so MSG_RE still matches the beacon),
  # and that no QUERY literal carries a regex metacharacter — MSG_RE is built from them, and the
  # fallback message's `(zot miss)` would turn into a regex group.
  # Both operands are READ, not restated: the QUERY literal from the trail, the beacon message
  # from the _emit call site — two constants compared to each other can never fail.
  q_lit=$(printf '%s' "$QUERY" | grep -oE 'message:"app image served[^"]*"' | sed -E 's/message:"([^"]+)"/\1/' | sed -n '1p') || q_lit=""
  z_msg=$(grep -vE '^[[:space:]]*#' "$CI" | grep -oE '_emit "app image served by zot" "app_zot"' | sed -E 's/_emit "([^"]+)".*/\1/' | sed -n '1p') || z_msg=""
  if [ -n "$q_lit" ] && [ -n "$z_msg" ] && case "$z_msg" in "$q_lit"*) true ;; *) false ;; esac; then
    ok "AC8: the QUERY literal '$q_lit' is a prefix of the emitted app_zot message '$z_msg' (MSG_RE matches the beacon)"
  else no "AC8: QUERY literal '${q_lit:-<none>}' must be a prefix of the emitted app_zot message '${z_msg:-<none>}'"; fi
  meta=$(printf '%s' "$QUERY" | grep -oE 'message:"[^"]+"' | sed -E 's/message:"([^"]+)"/\1/' | grep -E '[][(){}.*+?^$|\\]' || true)
  n_lit=$(printf '%s' "$QUERY" | grep -oE 'message:"[^"]+"' | wc -l | tr -d ' ') || n_lit=0
  if [ -z "$meta" ] && [ "$n_lit" -ge 5 ]; then ok "AC8: no QUERY message literal carries a regex metacharacter ($n_lit literals)"
  else no "AC8: QUERY literal(s) with regex metacharacters would corrupt MSG_RE: ${meta:-<none>} (literals=$n_lit)"; fi
fi

# ── AC8b (EU data plane + always-run breadcrumb surface) ──
# The project is EU-resident (jikigai-eu); a US sentry.io query against it returns
# empty — indistinguishable from a silent host.
if grep -qE 'https://de\.sentry\.io/api/0/projects/' "$TRAIL"; then
  ok "AC8b: the boot-trail reader queries the EU Sentry host (de.sentry.io)"
else
  no "AC8b: the boot-trail reader's Sentry endpoint must be de.sentry.io (EU) — a US host returns empty"
fi
if grep -qE 'https://sentry\.io/api/0/projects/' "$TRAIL"; then
  no "AC8b: the boot-trail reader must NOT query the US sentry.io host (EU-resident project)"
else
  ok "AC8b: no US sentry.io endpoint in the boot-trail reader"
fi
# `if: always()` is what makes a GREEN dispatch informative. Without it, "the apply
# succeeded" and "the probe never ran" render identically, and a host that applied
# clean but booted dark reads as a success.
#
# SCOPED TO THE STEP, and comment lines excluded. The earlier form scanned forward from
# the step name with no terminator, so it was satisfied by the NEXT step's `if: always()`
# 87 lines below — and, once that was gone, by this assertion's own explanatory comment
# inside the job. Both were mutation-proven: deleting the real `if: always()` left the
# suite 94/0 green, and so did deleting BOTH of them. An assertion that its own
# documentation satisfies is the vacuous pass #6575 deleted these five rather than leave
# behind. `f && /^      - name:/ {exit}` bounds the scan; `!/^ *#/` rejects prose.
# PER-JOB (#6969 review): this was $JOB-scoped, so deleting `if: always()` from the REPLACE
# job's boot-trail step left every suite green. On a replace that is strictly worse than on a
# birth — the original host is already destroyed, so "the apply succeeded" and "the probe
# never ran" render identically, with nothing to fall back to.
# ONE OPTIONAL CONJUNCT, exhaustively spelled (#8209): `&& inputs.plan_only != true`. A
# plan_only dispatch is operator step O4b's REHEARSAL -- it stops before the apply, so there
# is no fresh host and no boot trail to surface; running the reader there would query Sentry
# for a host that was never created and report its silence as a finding.
#
# Spelled as a literal alternative rather than loosened to "contains always()", because the
# thing this assertion exists to catch is a condition that SUBTRACTS the failure case --
# `always() && steps.apply.outcome == 'success'` contains `always()` and reintroduces exactly
# the defect (a host that applied clean but booted dark reads as a success). Any other
# conjunct, including a second copy of this one, still reds.
for prov_job in web_host_create web_host_replace; do
  PROV="$(awk -v want="^  ${prov_job}:" '/^  [A-Za-z0-9_-]+:/ { cap = ($0 ~ want) } /^  #/ { cap = 0 } cap' "$WF" || true)"
  if [[ -n "$(awk '/- name: Surface fresh-host Sentry/{f=1; next} f && /^      - name:/{exit} f && !/^[[:space:]]*#/ && /^[[:space:]]*if:[[:space:]]*always\(\)[[:space:]]*(&&[[:space:]]*inputs\.plan_only[[:space:]]*!=[[:space:]]*true[[:space:]]*)?$/{print "y"; exit}' <<<"$PROV")" ]]; then
    ok "AC8b: ${prov_job} fresh-host Sentry surface runs if: always() (optionally minus a plan_only rehearsal)"
  else
    no "AC8b: ${prov_job} Sentry surface step must be if: always(), or always() && inputs.plan_only != true (spec-flow F4)"
  fi
done

# ── AC8d (#6969): EVERY host-provisioning dispatch job WIRES the extracted reader ──
#
# The drift the extraction newly makes possible, and the reason the reader-scoped
# assertions above are no longer sufficient on their own. Once the body lives in a script,
# every assertion about the body passes whether or not any job still CALLS it — so a job
# that silently drops the invocation keeps the suite green while losing exactly the signal
# #6969 exists to provide: web-2 booted dark and nothing said so.
#
# Both provisioning paths are named explicitly rather than discovered, so ADDING a third
# one is a deliberate edit here rather than an omission nothing notices. Scoped per job
# with the same awk extraction used for $JOB — a whole-file grep would let either job's
# invocation satisfy the assertion about the other, which is the vacuous-pass shape the
# $JOB extraction was written to prevent.
# bastion_host_create (#12866) reaches the reader through scripts/lib/bastion-boot-verify.sh, which
# #12879's replace job shares; it counts only when the job SOURCES that library and the library
# names the reader, so dropping either link turns the row red.
# Its BODY lives in the reusable bastion-host-create.yml (apply-web-platform-infra.yml is at its byte
# gate, #8361); the caller job in $WF is pinned by terraform-target-parity.test.ts.
BBV="$DIR/../../../scripts/lib/bastion-boot-verify.sh"
BWF="$DIR/../../../.github/workflows/bastion-host-create.yml"
# #12879: the replace route's body, likewise reusable (its caller job sits in $WF).
BRWF="$DIR/../../../.github/workflows/bastion-host-replace.yml"
# The birth-readiness interlock both bastion routes call (F1, #12879).
BBR="$DIR/../../../scripts/lib/bastion-birth-readiness.sh"
for prov_job in web_host_create web_host_replace bastion_host_create bastion_host_replace; do
  JWF="$WF"; [ "$prov_job" = bastion_host_create ] && JWF="$BWF"; [ "$prov_job" = bastion_host_replace ] && JWF="$BRWF"
  PROV="$(awk -v want="^  ${prov_job}:" '/^  [A-Za-z0-9_-]+:/ { cap = ($0 ~ want) } /^  #/ { cap = 0 } cap' "$JWF" || true)"
  if [ -z "$PROV" ]; then
    no "AC8d: no ${prov_job} job in $(basename "$JWF") — a provisioning path that does not exist cannot surface a boot trail"
  elif grep -qF 'apps/web-platform/infra/scripts/fresh-host-boot-trail.sh' <<<"$PROV"; then
    ok "AC8d: ${prov_job} wires the extracted boot-trail reader"
  elif grep -qE '^\s*source "\$\{GITHUB_WORKSPACE\}/scripts/lib/bastion-boot-verify\.sh"' <<<"$PROV" \
       && grep -qE '^\s*bastion_boot_verify ' <<<"$(grep -v '^\s*#' <<<"$PROV")" \
       && grep -qF 'apps/web-platform/infra/scripts/fresh-host-boot-trail.sh' "$BBV"; then
    ok "AC8d: ${prov_job} wires the boot-trail reader through scripts/lib/bastion-boot-verify.sh"
  else
    no "AC8d: ${prov_job} does not invoke scripts/fresh-host-boot-trail.sh — a green apply is not a green boot, and without this call the job cannot tell the two apart"
  fi
done

# ── AC8e (#12866): the bastion birth's step WIRING ─────────────────────────────────────────
#
# The rows above prove the reader and the library work and that the job names them. None proves
# the job CALLS them on the outcome that matters: a verify step whose `if:` drops the failed-apply
# arm leaves a half-applied, unverified bastion running with no armed heartbeat (#12879), and every
# library suite stays green (review, pattern P2-1: both that mutation and a 10-minute timeout
# survived five suites). Each row reads the COMMENT-STRIPPED job block and anchors on a whole line,
# so a comment or a second, unrelated occurrence cannot satisfy it. Each step is scoped from its own
# `- name:` line to the next, so one step's line cannot satisfy a row about another.
bjob_of() { awk '/^  bastion_host_create:/{c=1;next} c&&/^  [A-Za-z0-9_-]+:/{c=0} c' "$1" | grep -v '^[[:space:]]*#' || true; }
bstep() { # <job text> <exact step name>: that step's lines
  awk -v n="      - name: $2" '/^      - (name|uses):/{c=($0 == n)} c' <<<"$1"
}
# One predicate per property, so the mutation rows below drive the SAME code the real rows do.
ac8e_verify_if() { grep -qxF "        if: \${{ !cancelled() && (steps.apply.outcome == 'success' || steps.apply.outcome == 'failure') }}" \
  < <(bstep "$1" "Verify the bastion boot (power off on anything but ready)"); }
ac8e_apply_gated() { grep -qxF '        if: inputs.plan_only != true' < <(bstep "$1" "Terraform apply (bastion birth)"); }
BJOB="$(bjob_of "$BWF")"
[ -n "$BJOB" ] || no "AC8e: no bastion_host_create job in $(basename "$BWF")"
for id in apply verify boot_anchor cancel_poweroff; do
  if [ "$(grep -cxE "        id: ${id}" <<<"$BJOB")" -eq 1 ]; then ok "AC8e: exactly one step carries id ${id}"; else no "AC8e: step id ${id} is missing or duplicated (the summary and verify read steps.${id})"; fi
done
if ac8e_verify_if "$BJOB"; then ok "AC8e: verify runs on a SUCCESSFUL or a FAILED apply (a failed apply may still have created the server)"; else no "AC8e: the verify step's if: must be exactly !cancelled() && (apply success || apply failure)"; fi
VSTEP="$(bstep "$BJOB" "Verify the bastion boot (power off on anything but ready)")"
for kv in 'APPLY_OUTCOME: ${{ steps.apply.outcome }}' 'BOOT_TRAIL_SINCE: ${{ steps.boot_anchor.outputs.epoch }}' \
          'SENTRY_ACTIONS_RO_TOKEN: ${{ secrets.SENTRY_ACTIONS_RO_TOKEN }}' 'GH_TOKEN: ${{ github.token }}'; do
  if grep -qxF "          ${kv}" <<<"$VSTEP"; then ok "AC8e: verify binds ${kv%%:*}"; else no "AC8e: verify must bind '${kv}'"; fi
done
if grep -qxF '          bastion_boot_verify "${BOOT_TRAIL_SINCE:-}" "${APPLY_OUTCOME:-}" bastion-host-create "${PRE_IDS:-}" || rc=$?' <<<"$VSTEP" \
   && grep -qxF '          PRE_IDS: ${{ steps.preids.outputs.pre_ids }}' <<<"$VSTEP"; then
  ok "AC8e: verify calls bastion_boot_verify with the anchor, the apply outcome, the dispatch label and the pre-apply id set (#12879)"
else
  no "AC8e: verify must call bastion_boot_verify \"\${BOOT_TRAIL_SINCE:-}\" \"\${APPLY_OUTCOME:-}\" bastion-host-create \"\${PRE_IDS:-}\" with PRE_IDS bound from steps.preids"
fi
if ac8e_apply_gated "$BJOB" \
   && grep -qxF '        if: inputs.plan_only != true' < <(bstep "$BJOB" "Stamp boot-trail run anchor (bastion create)"); then
  ok "AC8e: plan_only stops the anchor and the apply (the verify, pin and cancel steps follow the apply's outcome)"
else
  no "AC8e: the anchor and apply steps must each carry if: inputs.plan_only != true"
fi
if grep -qxF "        if: \${{ cancelled() && steps.apply.outcome != 'skipped' && steps.verify.outcome != 'success' && inputs.plan_only != true }}" \
   < <(bstep "$BJOB" "Power off on cancel (unverified bastion)"); then
  ok "AC8e: a cancelled run that reached the apply powers an unverified bastion off"
else
  no "AC8e: the cancel power-off step's if: must be cancelled() && apply not skipped && verify not success && not plan_only"
fi
# The interlock's token-shape predicate is the READER's, byte for byte (LC_ALL=C included), so the
# interlock never admits a token the reader then refuses (review, simplicity 8 / pattern P3-3).
# Since #12879 (F1) the interlock body lives in scripts/lib/bastion-birth-readiness.sh, which both routes call.
want_bo="$(grep -E '^_bearer_ok\(\) \{' "$TRAIL" | head -1)" || want_bo=""
got_bo="$(grep -E '^[[:space:]]*_bearer_ok\(\) \{' "$BBR" | sed 's/^[[:space:]]*//' | head -1)" || got_bo=""
if [ -n "$want_bo" ] && [ "$got_bo" = "$want_bo" ]; then ok "AC8e: the interlock's _bearer_ok is byte-identical to the reader's"; else no "AC8e: the interlock's _bearer_ok ('${got_bo}') differs from the reader's ('${want_bo}')"; fi
if grep -qxF '          bastion_birth_readiness bastion-host-create' < <(bstep "$BJOB" "Birth-readiness interlock (emitter present, boot-trail token bound and well-formed)"); then
  ok "AC8e: the birth's interlock step calls bastion_birth_readiness bastion-host-create"
else
  no "AC8e: the birth's interlock step must call bastion_birth_readiness bastion-host-create"
fi
TO="$(awk '/^  bastion_host_create:/{c=1;next} c&&/^  [A-Za-z0-9_-]+:/{c=0} c&&/^    timeout-minutes: [0-9]+$/{print $2; exit}' "$BWF")"
if [[ "$TO" =~ ^[0-9]+$ ]] && [ "$TO" -ge 45 ]; then ok "AC8e: job timeout-minutes ($TO) is read (the budget row lives in kernel-currency.test.sh)"; else no "AC8e: bastion_host_create timeout-minutes unreadable or below 45 ('${TO}')"; fi
# Mutation rows: the two edits the review drove past five suites must now red THESE predicates.
M1="$(sed "s/ || steps.apply.outcome == 'failure')/)/" <<<"$BJOB")"
if [ "$M1" != "$BJOB" ] && ! ac8e_verify_if "$M1"; then ok "AC8e (mutation): dropping the failed-apply arm from verify's if: is caught"; else no "AC8e (mutation): dropping the failed-apply arm was NOT caught (or did not land)"; fi
M2="$(awk '/^      - name: Terraform apply \(bastion birth\)$/{a=1} a&&/^        if: inputs.plan_only != true$/{a=0; next} {print}' <<<"$BJOB")"
if [ "$M2" != "$BJOB" ] && ! ac8e_apply_gated "$M2"; then ok "AC8e (mutation): removing plan_only from the apply step is caught"; else no "AC8e (mutation): removing plan_only from the apply step was NOT caught (or did not land)"; fi
# The structural-enumeration seat's workflow mutation matrix (review, #12866): W01/W04/W11/W15 each
# survived every suite on c994a02f38. Each predicate reads the comment-stripped bastion job.
ac8e_gate_closed() { # <job> <gate fn>: `if ! <fn> tfplan.json; then` ... `exit 1` ... `fi`, no continue-on-error
  bstep "$1" "Terraform plan (scoped bastion birth) + birth gate + stock preflight" | awk -v want="          if ! $2 tfplan.json; then" '
    $0 == want { inb = 1; seen++; next }
    inb && $0 == "            exit 1" { ex = 1 }
    inb && $0 == "          fi" { inb = 0 }
    END { exit !(seen == 1 && ex) }'
}
ac8e_no_coe() { ! grep -qE '^[[:space:]]*continue-on-error:' <<<"$1"; }
ac8e_verify_exit() { grep -qxF '          exit "$rc"' < <(bstep "$1" "Verify the bastion boot (power off on anything but ready)"); }
ac8e_no_concurrency() { ! grep -qE '^[[:space:]]*concurrency:' <<<"$1"; }
for gate in bastion_host_birth_gate stock_preflight_gate; do
  if ac8e_gate_closed "$BJOB" "$gate"; then ok "AC8e: a ${gate} refusal exits 1 (the bare call is the if! condition)"; else no "AC8e: the plan step must read 'if ! ${gate} tfplan.json; then' with an 'exit 1' before its 'fi'"; fi
done
if ac8e_no_coe "$BJOB"; then ok "AC8e: no step of the bastion job carries continue-on-error (a gate's exit 1 stops the run)"; else no "AC8e: a continue-on-error in the bastion job lets a refused gate fall through to the apply"; fi
if ac8e_verify_exit "$BJOB"; then ok "AC8e: verify exits with boot-verify's own return code"; else no "AC8e: the verify step must end 'exit \"\$rc\"' (a hard-coded exit hides a not-ready verdict)"; fi
if ac8e_no_concurrency "$BJOB" && ! grep -qE '^concurrency:' "$BWF"; then
  ok "AC8e: neither the reusable file nor the bastion job declares concurrency (the caller's workflow-level group serialises it with the per-merge apply)"
else
  no "AC8e: a concurrency: in bastion-host-create.yml splits the lock (the R2 backend has no state lock) or can cancel the caller"
fi
# W01: the gate wrapped so its refusal can never reach the `if !`.
M3="$(sed 's/^          if ! bastion_host_birth_gate tfplan.json; then$/          if ! { bastion_host_birth_gate tfplan.json || true; }; then/' <<<"$BJOB")"
if [ "$M3" != "$BJOB" ] && ! ac8e_gate_closed "$M3" bastion_host_birth_gate; then ok "AC8e (mutation W01): a gate call neutered with '|| true' is caught"; else no "AC8e (mutation W01): '|| true' around the birth gate was NOT caught (or did not land)"; fi
M4="$(sed '/^      - name: Terraform plan (scoped bastion birth)/a\        continue-on-error: true' <<<"$BJOB")"
if [ "$M4" != "$BJOB" ] && ! ac8e_no_coe "$M4"; then ok "AC8e (mutation W01b): continue-on-error on the gated plan step is caught"; else no "AC8e (mutation W01b): continue-on-error on the plan step was NOT caught (or did not land)"; fi
# W04: a quoted 'true' compares a boolean input to a string, so the step runs on every rehearsal.
M5="$(sed "/^      - name: Terraform apply (bastion birth)\$/,/^        id: apply\$/ s/^        if: inputs.plan_only != true\$/        if: inputs.plan_only != 'true'/" <<<"$BJOB")"
if [ "$M5" != "$BJOB" ] && ! ac8e_apply_gated "$M5"; then ok "AC8e (mutation W04): plan_only compared to the STRING 'true' on the apply is caught"; else no "AC8e (mutation W04): != 'true' on the apply step was NOT caught (or did not land)"; fi
M6="$(sed 's/^          exit "\$rc"$/          exit 0/' <<<"$BJOB")"
if [ "$M6" != "$BJOB" ] && ! ac8e_verify_exit "$M6"; then ok "AC8e (mutation W11): verify's exit \"\$rc\" -> exit 0 is caught"; else no "AC8e (mutation W11): exit \"\$rc\" -> exit 0 was NOT caught (or did not land)"; fi
M7="$(sed 's/^    timeout-minutes: 60$/    concurrency: { group: bastion-birth, cancel-in-progress: false }\n    timeout-minutes: 60/' <<<"$BJOB")"
if [ "$M7" != "$BJOB" ] && ! ac8e_no_concurrency "$M7"; then ok "AC8e (mutation W15): a job-level concurrency: on the bastion job is caught"; else no "AC8e (mutation W15): a job-level concurrency: was NOT caught (or did not land)"; fi

# ── AC8f (#12879): the bastion REPLACE body ─────────────────────────────────────────────────────
# The replace body's step wiring (ids and order, exact if: strings, the gate/stock/TOCTOU refusals, the
# boot-verify and cancel calls, continue-on-error) is pinned by tests/scripts/test-bastion-host-replace-workflow.sh,
# which executes the real step bodies (CTO ruling Q-R4 consolidated it there). The rows kept here are
# the ones that suite does not hold: the interlock's call, no concurrency, and the job timeout.
rjob_of() { awk '/^  bastion_host_replace:/{c=1;next} c&&/^  [A-Za-z0-9_-]+:/{c=0} c' "$1" | grep -v '^[[:space:]]*#' || true; }
RJOB="$(rjob_of "$BRWF")"
[ -n "$RJOB" ] || no "AC8f: no bastion_host_replace job in $(basename "$BRWF")"
if grep -qxF '          bastion_birth_readiness bastion-host-replace' < <(bstep "$RJOB" "Birth-readiness interlock (emitter present, boot-trail token bound and well-formed)"); then
  ok "AC8f: the replace interlock step calls bastion_birth_readiness bastion-host-replace"
else
  no "AC8f: the replace interlock step must call bastion_birth_readiness bastion-host-replace"
fi
if ac8e_no_concurrency "$RJOB" && ! grep -qE '^concurrency:' "$BRWF"; then ok "AC8f: neither bastion-host-replace.yml nor its job declares concurrency"; else no "AC8f: a concurrency: in bastion-host-replace.yml splits the lock or can cancel the caller"; fi
RTO="$(awk '/^  bastion_host_replace:/{c=1;next} c&&/^  [A-Za-z0-9_-]+:/{c=0} c&&/^    timeout-minutes: [0-9]+$/{print $2; exit}' "$BRWF")"
if [[ "$RTO" =~ ^[0-9]+$ ]] && [ "$RTO" -ge 45 ]; then ok "AC8f: job timeout-minutes ($RTO) is read (the budget row lives in kernel-currency.test.sh)"; else no "AC8f: bastion_host_replace timeout-minutes unreadable or below 45 ('${RTO}')"; fi

# ── AC13 (#6090 follow-up, retargeted by #7946): the surfacing step binds its token from
# the WORKFLOW ENV, never from Doppler — and names the unbound case rather than self-skipping.
#
# History: the original AC13 pinned a `doppler secrets get SENTRY_AUTH_TOKEN -c prd_terraform`
# read because the repo secret of that name was unset and a `secrets.*` binding self-skipped
# silently. That read bound a PERSONAL, human-account-scoped token (#7797 class). #7946
# moves the reader onto the org-level `actions-read-prd` integration via the repo secret
# SENTRY_ACTIONS_RO_TOKEN, and the silent-skip class AC13 exists to prevent is closed on
# the other side: (a) the script names the unbound case in an annotation AND the summary,
# (b) the workflow is asserted to BIND the secret on both provisioning jobs, so an un-wired
# step is red here rather than dark in production.
#
# (a) The script reads the new name from its environment. Anchored on the expansion.
if grep -qE '\$\{SENTRY_ACTIONS_RO_TOKEN' "$TRAIL"; then
  ok "AC13a: the surface step reads SENTRY_ACTIONS_RO_TOKEN from its environment"
else
  no "AC13a: the surface step must read SENTRY_ACTIONS_RO_TOKEN from its environment (found no \${SENTRY_ACTIONS_RO_TOKEN expansion)"
fi
# (b) The unbound case is NAMED on two channels from ONE sentence (`msg=`): an
# `echo "::${level}::…${msg}"` CALL (reachable via `gh run view --log`) and a
# `tee -a "$GITHUB_STEP_SUMMARY"` write of the same variable. Anchored on the CALLS and the
# assignment, not the sentence alone (the AC14 lesson).
if grep -qE '^\s*msg="Sentry read skipped — SENTRY_ACTIONS_RO_TOKEN is not bound' "$TRAIL" \
   && grep -qE '^\s*echo "::\$\{level\}::\$\{WEB_HOST_KEY:-\?\}: \$\{msg\}"' "$TRAIL"; then
  ok "AC13b: the unbound case emits a ::\${level}:: annotation carrying the one not-bound sentence"
else
  no "AC13b: the unbound case must assign the not-bound sentence to \`msg=\` and emit it via \`echo \"::\${level}::…\${msg}\"\`"
fi
if grep -qF 'echo "_${msg}_" | tee -a "$GITHUB_STEP_SUMMARY"' "$TRAIL"; then
  ok "AC13c: the same sentence (\${msg}) is written to GITHUB_STEP_SUMMARY via tee -a"
else
  no "AC13c: the not-bound sentence must reach GITHUB_STEP_SUMMARY as \`echo \"_\${msg}_\" | tee -a \"\$GITHUB_STEP_SUMMARY\"\`"
fi
# (b2) The bearer is the NEW name and the retired one appears nowhere in the reader.
# The bearer rides curl's STDIN config channel (`--config -` fed by process substitution), never
# argv (#9597): BOTH Sentry reads (the org events query and the polled project read) carry it, and
# no `-H "Authorization: Bearer ...` remains on any curl line.
_ac13_stdin_form="$(grep -cF "printf 'header = \"Authorization: Bearer %s\"\\n' \"\$SENTRY_ACTIONS_RO_TOKEN\"" "$TRAIL" || true)"
_ac13_argv_form="$(grep -cE -e '-H "Authorization: Bearer' "$TRAIL" || true)"
if [[ "$_ac13_stdin_form" == "2" && "$_ac13_argv_form" == "0" ]]; then
  ok "AC13b2: both Sentry reads bear SENTRY_ACTIONS_RO_TOKEN on the stdin config channel, none on argv"
else
  no "AC13b2: both Sentry reads must send the bearer via \`--config -\` stdin (found stdin-form=$_ac13_stdin_form, argv-form=$_ac13_argv_form)"
fi
if ! grep -q 'SENTRY_AUTH_TOKEN' "$TRAIL"; then
  ok "AC13b3: the retired name SENTRY_AUTH_TOKEN appears nowhere in the reader"
else
  no "AC13b3: the reader still names the retired credential SENTRY_AUTH_TOKEN ($(grep -c 'SENTRY_AUTH_TOKEN' "$TRAIL") site(s))"
fi
# (c) No Doppler READ remains — not the token's, not SENTRY_ORG's, not SENTRY_PROJECT's.
# Anchored on the read CONSTRUCTS (`doppler secrets …`, `doppler run …`, a DOPPLER_TOKEN
# binding), not the bare word: the script legitimately names the host's `doppler_retry` /
# `doppler_download` BOOT STAGES, which are Sentry tag values in lockstep with the cloud-init
# emitters and are not reads (cq-assert-anchor-not-bare-token).
if [[ "$(grep -cE 'doppler (secrets|run)|DOPPLER_TOKEN' "$TRAIL" || true)" == "0" ]]; then
  ok "AC13d: the surface step makes no Doppler read at all (no \`doppler secrets\`/\`doppler run\`/DOPPLER_TOKEN)"
else
  no "AC13d: the surface step still carries a Doppler read ($(grep -cE 'doppler (secrets|run)|DOPPLER_TOKEN' "$TRAIL") site(s)) — every Doppler read must be gone, not only the token's"
fi
# (d) BEHAVIOURAL: run the script with the secret UNBOUND. It must emit the annotation, write
# the summary line, exit 0 (a skipped read is not a proven dark boot), and never call doppler
# — a `doppler` on PATH that records its invocation is the tripwire.
_ac13_tmp="$(mktemp -d)"
# The one owning trap in this file (lint-trap-tempfile-ownership): the block below also removes
# the directory on its normal path, so this exists for a death between allocation and that rm.
trap 'rm -rf "${_ac13_tmp:-}" "${F5_D:-}" "${PQ_D:-}"' EXIT
mkdir -p "$_ac13_tmp/bin"
printf '#!/usr/bin/env bash\necho invoked >> "%s/doppler-called"; exit 1\n' "$_ac13_tmp" > "$_ac13_tmp/bin/doppler"
chmod +x "$_ac13_tmp/bin/doppler"
: > "$_ac13_tmp/summary"
# `|| _ac13_rc=$?`: a non-zero exit is a FINDING here, and under `set -e` a bare
# `x="$(cmd)"; rc=$?` would abort the suite before the row reports it.
_ac13_rc=0
_ac13_out="$(cd "$_ac13_tmp" && env -i PATH="$_ac13_tmp/bin:$PATH" HOME="$HOME" \
  GITHUB_STEP_SUMMARY="$_ac13_tmp/summary" JOB_STATUS=success WEB_HOST_KEY=web-9 \
  bash "$TRAIL" 2>&1)" || _ac13_rc=$?
if [[ "$_ac13_rc" == "0" ]] && grep -q '::error::web-9: Sentry read skipped — SENTRY_ACTIONS_RO_TOKEN is not bound' <<<"$_ac13_out"; then
  ok "AC13e: run with the secret unbound on a SUCCESSFUL job -> ::error:: annotation on stdout and exit 0"
else
  no "AC13e: run with the secret unbound on a successful job must exit 0 with an ::error:: naming SENTRY_ACTIONS_RO_TOKEN (rc=$_ac13_rc): $(head -c 400 <<<"$_ac13_out")"
fi
_ac13_rc2=0
_ac13_out2="$(cd "$_ac13_tmp" && env -i PATH="$_ac13_tmp/bin:$PATH" HOME="$HOME" \
  GITHUB_STEP_SUMMARY="$_ac13_tmp/summary" JOB_STATUS=failure WEB_HOST_KEY=web-9 \
  bash "$TRAIL" 2>&1)" || _ac13_rc2=$?
if [[ "$_ac13_rc2" == "0" ]] && grep -q '::warning::web-9: Sentry read skipped — SENTRY_ACTIONS_RO_TOKEN is not bound' <<<"$_ac13_out2"; then
  ok "AC13e2: run with the secret unbound on a FAILED job -> ::warning:: (not error) and exit 0"
else
  no "AC13e2: run with the secret unbound on a failed job must exit 0 with a ::warning:: (rc=$_ac13_rc2): $(head -c 400 <<<"$_ac13_out2")"
fi
if grep -q 'SENTRY_ACTIONS_RO_TOKEN.*not bound' "$_ac13_tmp/summary"; then
  ok "AC13f: run with the secret unbound -> the not-bound sentence landed in GITHUB_STEP_SUMMARY"
else
  no "AC13f: the not-bound sentence did not reach GITHUB_STEP_SUMMARY: $(head -c 300 "$_ac13_tmp/summary")"
fi
if [[ ! -e "$_ac13_tmp/doppler-called" ]]; then
  ok "AC13g: run with the secret unbound made NO doppler call"
else
  no "AC13g: the script invoked doppler ($(wc -l < "$_ac13_tmp/doppler-called") time(s)) — the personal-token read path is still live"
fi
rm -rf "$_ac13_tmp"
# (e) BOTH provisioning jobs BIND the secret in the boot-trail step's env and no longer carry
# DOPPLER_TOKEN there — an `if: always()` step holding a prd_terraform-capable credential on
# every failed or cancelled apply was the wider exposure. Per job, with the AC8d extraction,
# then narrowed to the boot-trail step so a binding elsewhere in the job cannot satisfy it.
for prov_job in web_host_create web_host_replace; do
  PROV="$(awk -v want="^  ${prov_job}:" '/^  [A-Za-z0-9_-]+:/ { cap = ($0 ~ want) } /^  #/ { cap = 0 } cap' "$WF" || true)"
  STEP="$(awk '/- name: Surface fresh-host Sentry/{f=1} f && /^      - name:/ && !/Surface fresh-host Sentry/{exit} f' <<<"$PROV")"
  if [[ -z "$STEP" ]]; then
    no "AC13h: no boot-trail step found in ${prov_job} — nothing to assert the binding on (the step was renamed or removed; AC13i below is skipped for the same reason)"
  elif grep -qE '^[[:space:]]*SENTRY_ACTIONS_RO_TOKEN: \$\{\{ secrets\.SENTRY_ACTIONS_RO_TOKEN \}\}[[:space:]]*(#.*)?$' <<<"$STEP"; then
    ok "AC13h: ${prov_job} boot-trail step binds SENTRY_ACTIONS_RO_TOKEN from the repo secret"
  else
    no "AC13h: ${prov_job} boot-trail step must bind \`SENTRY_ACTIONS_RO_TOKEN: \${{ secrets.SENTRY_ACTIONS_RO_TOKEN }}\` in its env: block"
  fi
  # Anchored on the BINDING (a YAML env key), not the bare word, which a comment may carry.
  if [[ -z "$STEP" ]]; then
    no "AC13i: no boot-trail step found in ${prov_job} — cannot assert DOPPLER_TOKEN is unbound (an empty subject is not a pass)"
  elif ! grep -qE '^[[:space:]]*DOPPLER_TOKEN:' <<<"$STEP"; then
    ok "AC13i: ${prov_job} boot-trail step no longer binds DOPPLER_TOKEN"
  else
    no "AC13i: ${prov_job} boot-trail step still binds DOPPLER_TOKEN — it was there only for the Doppler reads AC13d forbids"
  fi
done

# ── AC14 (ADR-128 R1): the DSN is asserted non-empty BEFORE the host is created ──
# Anchored on an `echo "::error::` CALL carrying the message — not the message alone.
# The previous form grepped the bare sentence and its own comment claimed to be
# "anchored on the ::error:: literal"; `::error::` was not in the pattern, so replacing
# the real emit with a `#` comment carrying the same sentence left the suite 94/0 green.
# The claim was true of the intent and false of the code, which is the failure mode this
# whole block was restored to prevent.
#
# PER-JOB (#6969), for the same reason AC8d is: this was scoped to $JOB (web_host_create)
# only, while web_host_replace ships the identical assertion and needs it MORE — a replace
# DESTROYS the existing host first, so an empty baked DSN means the replacement boots dark
# with nothing to fall back to. Nothing pinned the replace copy: deleting that step left the
# suite fully green. Same half-closed wiring-drift class AC8d exists to close.
for prov_job in web_host_create web_host_replace; do
  PROV="$(awk -v want="^  ${prov_job}:" '/^  [A-Za-z0-9_-]+:/ { cap = ($0 ~ want) } /^  #/ { cap = 0 } cap' "$WF" || true)"
  if [ -z "$PROV" ]; then
    no "AC14: no ${prov_job} job in $(basename "$WF") — the DSN precondition has no subject and would pass vacuously"
  elif grep -qE '^[[:space:]]*echo "::error::SENTRY_DSN is empty in Doppler prd_terraform' <<<"$PROV"; then
    ok "AC14: ${prov_job} asserts baked SENTRY_DSN non-empty before it provisions (pre-extraction cannot go dark)"
  else
    no "AC14: ${prov_job} must assert SENTRY_DSN is non-empty BEFORE provisioning (an empty baked DSN is a silent pre-extraction blind spot)"
  fi
done

# ── AC16 (#6090): the read must NOT use the broken message: query ──
# The /projects/{org}/{proj}/events/ endpoint IGNORES the `message:` search prefix:
# a `message:"x"` query returns 0 even for events that provably exist. Passing QUERY
# to the endpoint therefore produces a confident, wrong "nothing was emitted".
# BOTH spellings, and COMMENT LINES STRIPPED FIRST. The braced-only form missed
# `query=$QUERY`, which is precisely what the job's own comment writes when explaining why
# the param must not be sent — so the unbraced form is the one a future editor is most
# likely to copy. Mutation-proven: adding `--data-urlencode "query=$QUERY"` to the curl
# left the suite 94/0 green. Widening the pattern without stripping comments then made the
# assertion false-FAIL on that same explanatory prose: the two halves of this fix are one
# change, and shipping either alone is a regression in the opposite direction.
# #7024: $TRAIL is read once, comments stripped, then matched with herestrings. The piped
# form (`grep -v … "$TRAIL" | grep -q …`) takes SIGPIPE on the producer when grep -q exits
# early, and under `set -euo pipefail` that inverts the verdict. THIS SUITE ACTUALLY FLAKED
# ON IT: CI run 30405127004 printed `grep: write error: Broken pipe` immediately before a
# spurious "[FAIL] AC16 … must derive MSG_RE from QUERY", on code that is correct.
_TRAIL_NC="$(grep -vE '^[[:space:]]*#' "$TRAIL" || true)"
if grep -qE 'query=\$\{?QUERY\}?' <<<"$_TRAIL_NC"; then
  no "AC16: the surface step still passes the broken message: query to the events endpoint (returns 0)"
else
  ok "AC16: the surface step does not pass the broken message: query to the endpoint"
fi
# COMMENTS STRIPPED, matching what the AC16 half directly above already does. `test($re)`
# appears in an explanatory comment inside the reader (the note about keeping the literal
# byte-identical for this very assertion), so the bare -qF form is satisfied by the prose that
# documents it — the assertion its own documentation satisfies (cq-assert-anchor-not-bare-token).
if grep -qF 'MSG_RE=' <<<"$_TRAIL_NC" \
   && grep -qF 'test($re)' <<<"$_TRAIL_NC"; then
  ok "AC16: the surface step filters recent events client-side via a regex derived from QUERY"
else
  no "AC16: the surface step must derive MSG_RE from QUERY and filter events client-side (test(\$re))"
fi

# ── AC8c (transport parity for the BAKED emitter) ──
# The DSN-parse + store-endpoint transport now exists in THREE copies inside bootstrap.sh:
# _sentry_emit (6-space) and the baked soleur-boot-emit body (heredoc, different indent).
# cron-egress-enforce-probe.test.sh's parity guard only covers the 6-space copy, so a
# de.sentry.io-style DSN/endpoint migration could leave the baked copy stale → the whole
# downstream region goes dark with every other guard green. Assert each transport construct
# appears in BOTH copies (indentation-agnostic substring; >=2 occurrences in bootstrap.sh).
while IFS= read -r tline; do
  [ -z "$tline" ] && continue
  cnt=$(grep -cF -- "$tline" "$BOOT" || true)
  if [ "${cnt:-0}" -ge 2 ]; then
    ok "AC8c: transport shared by _sentry_emit + baked soleur-boot-emit: $(printf '%.38s' "$tline")…"
  else
    no "AC8c: transport drift — '$tline' appears ${cnt}× in bootstrap.sh (need >=2: both copies)"
  fi
done <<'TRANSPORT'
sed -E 's#https://([^@]+)@.*#\1#'
sed -E 's#https://[^@]+@([^/]+)/.*#\1#'
curl -m 10 --retry 3 -sf -X POST "https://$SHOST/api/$PROJ/store/"
X-Sentry-Auth: Sentry sentry_version=7, sentry_key=$KEY
TRANSPORT

# ── AC9 (stage-name coverage): the terminal healthy-boot breadcrumb is name-anchored ──
# The workflow summary advertises cloud_init_complete as the expected last-reached stage; a
# typo would pass every structural guard while making the healthy-boot signal unqueryable.
if grep -qE 'soleur-boot-emit cloud_init_complete info' "$CI"; then
  ok "AC9: terminal cloud_init_complete breadcrumb present (healthy-boot last-reached signal)"
else
  no "AC9: cloud-init must emit 'soleur-boot-emit cloud_init_complete info' after the egress probe"
fi

# ── AC10 (inngest trap disarmed): the composite trap must not linger into the terminal block ──
# Without a trailing `trap - EXIT`, the inngest composite trap stays armed through the
# trap-less terminal block and mislabels a doppler_download/docker_run failure as
# stage=inngest_bootstrap — defeating the "name the exact stage" deliverable.
if awk '/soleur-boot-emit inngest_bootstrap fatal/{f=1} f&&/trap - EXIT/{print "y"; exit}' "$CI" | _qgrep y; then
  ok "AC10: inngest composite trap is disarmed (trap - EXIT) before the terminal block"
else
  no "AC10: inngest block must 'trap - EXIT' after its composite trap (else terminal failures mislabel)"
fi

# ── AC11 (webhook checksum fail-closed independent of the H3 set +e) ──
# The signed-release binary's sha256sum must abort on mismatch even though H3 restored
# set +e for the region (a mismatch must not install an unverified binary).
if awk '/sha256sum -c -/{if (/webhook_checksum|exit 1/) {print "y"; exit}}' "$CI" | _qgrep y; then
  ok "AC11: webhook checksum is fail-closed (|| exit 1) independent of the H3 set +e"
else
  no "AC11: webhook 'sha256sum -c -' must be '|| { … fatal; exit 1; }' (H3 set +e un-gates it otherwise)"
fi

# ── AC12 (#6090 follow-up): the fatal-emit trap covers the PRE-extraction install region ──
# recreate 28805034101 died with ZERO emits + :9000 unbound while every post-extraction guard
# was green — because on_err was defined/armed only inside the extraction block, leaving the
# package-audit/doppler/docker install region (which runs under the leaked `set -e`) a blind
# spot. The fix moves on_err to the TOP of runcmd and bumps STAGE per install step. Guard that:
#   (a) on_err is armed BEFORE the doppler download (early coverage), and
#   (b) on_err is defined exactly ONCE (moved, not duplicated — no transport drift / no bytes).
armln=$(grep -nE '^\s*trap on_err EXIT' "$CI" | sed -n '1p' | cut -d: -f1 || true)
dopplerln=$(line_of "$CI" 'tar xzf /tmp/doppler.tar.gz')
if [ -n "$armln" ] && [ -n "$dopplerln" ] && [ "$armln" -lt "$dopplerln" ]; then
  ok "AC12: on_err trap armed (line $armln) BEFORE the doppler install ($dopplerln) — pre-extraction covered"
else
  no "AC12: 'trap on_err EXIT' must precede the doppler install (arm=$armln doppler=$dopplerln); the install region is the blind spot"
fi
n_onerr=$(grep -cE '^\s*on_err\(\) \{' "$CI" || true)
if [ "${n_onerr:-0}" -eq 1 ]; then
  ok "AC12: on_err defined exactly once in cloud-init ($n_onerr) — moved to the top, not duplicated"
else
  no "AC12: on_err must be defined exactly once (found $n_onerr) — a second copy drifts + burns user_data bytes"
fi
# Per-step stage names so the fatal points at the exact dying install command.
for st in doppler_dl docker_apt docker_restart; do
  if grep -qE "STAGE=$st\b" "$CI"; then
    ok "AC12: install region bumps STAGE=$st (fatal names the exact command)"
  else
    no "AC12: cloud-init must set STAGE=$st in the pre-extraction install region"
  fi
done


# ── AC15 (#6090): earliest bootcmd beacon + runcmd_start breadcrumb bracket a pre-runcmd death ──
# recreate 28812931362 (on the merged pre-extraction fix) was STILL fully dark — web-2 emits
# nothing, so the death is BEFORE the top-armed runcmd trap (the cloud-init packages:/config phase)
# or the host has no Sentry egress. A bootcmd beacon (runs before packages:) + a runcmd_start
# breadcrumb (curl guaranteed) bracket it: bootcmd-only = died in packages:; neither = no-egress.
if grep -qE '^bootcmd:' "$CI" && grep -qF 'stage":"bootcmd_start"' "$CI"; then
  ok "AC15: bootcmd beacon present (earliest pre-packages: boot signal)"
else
  no "AC15: cloud-init must emit a bootcmd_start beacon in a bootcmd: block (pre-runcmd bracket)"
fi
if grep -qF '_emit "soleur-cloud-init boot stage" runcmd_start info' "$CI"; then
  ok "AC15: runcmd_start breadcrumb present (curl-guaranteed control vs the best-effort bootcmd beacon)"
else
  no "AC15: cloud-init must emit a runcmd_start breadcrumb right after arming the trap"
fi
# The runcmd transport is written ONCE (_emit), reused by on_err + the breadcrumb (no drift/bytes).
n_emit_def=$(grep -cE '^\s*_emit\(\) \{' "$CI" || true)
if [ "${n_emit_def:-0}" -eq 1 ]; then
  ok "AC15: _emit transport helper defined once in runcmd ($n_emit_def) — shared by on_err + breadcrumb"
else
  no "AC15: _emit must be defined exactly once in cloud-init runcmd (found $n_emit_def)"
fi


# ── AC17 (#6090): package install moved from the opaque config phase into instrumented runcmd ──
# recreate 28819237402 localized web-2's death to the packages:/config phase (bootcmd_start fired,
# runcmd_start never did). apt now runs under the top-armed trap with named stages + timeouts so a
# HANG becomes a NAMED fatal (stage=apt_update/apt_install), and the cloud-config packages: block
# is removed (else the hang would remain in the opaque config phase).
if grep -qE 'STAGE=apt_update' "$CI" && grep -qE 'STAGE=apt_install' "$CI"; then
  ok "AC17: apt runs in instrumented runcmd with named stages (apt_update/apt_install)"
else
  no "AC17: cloud-init must set STAGE=apt_update + STAGE=apt_install in the runcmd apt block"
fi
if grep -qE '^packages:' "$CI"; then
  no "AC17: cloud-config packages: must be REMOVED (a config-phase hang would stay opaque) — install in runcmd"
else
  ok "AC17: no cloud-config packages: block (install moved to instrumented runcmd)"
fi
if grep -qE 'timeout [0-9]+ apt-get update' "$CI" && grep -qE 'timeout [0-9]+ apt-get install' "$CI"; then
  ok "AC17: apt update+install are timeout-wrapped (a HANG becomes a named fatal, not a ~640s poll timeout)"
else
  no "AC17: apt-get update/install must be timeout-wrapped so a hang trips the trap with a named stage"
fi
# Ordering: STAGE must be set BEFORE the hang-capable command (else the fatal mis-attributes), and
# the apt block must sit AFTER the trap arm (else no emit coverage). Guards a silent regression.
su_ln=$(grep -nE '^\s*STAGE=apt_update' "$CI" | sed -n '1p' | cut -d: -f1 || true)
auu_ln=$(grep -nE 'timeout [0-9]+ apt-get update' "$CI" | sed -n '1p' | cut -d: -f1 || true)
armln2=$(grep -nE '^\s*trap on_err EXIT' "$CI" | sed -n '1p' | cut -d: -f1 || true)
if [ -n "$su_ln" ] && [ -n "$auu_ln" ] && [ -n "$armln2" ] && [ "$armln2" -lt "$su_ln" ] && [ "$su_ln" -lt "$auu_ln" ]; then
  ok "AC17: trap-arm ($armln2) < STAGE=apt_update ($su_ln) < apt-get update ($auu_ln) — covered + correctly attributed"
else
  no "AC17: need trap-arm < STAGE=apt_update < apt-get update (arm=$armln2 stage=$su_ln update=$auu_ln)"
fi
# The Cloudflare apt source + keyring are GONE (eMudhra remediation): the repo rotated
# versions, so an unpinned `apt-get install -y cloudflared` could resurrect a below-advisory-
# floor binary on a host birth. cloudflared now installs as a pinned .deb + sha256 fail-closed
# arm (soleur-boot-emit cloudflared_checksum), and the missing-keyring-before-apt-update
# ordering hazard is gone with the source. Pin all three halves: no source list, no keyring
# fetch, no unpinned install.
if ! grep -qE 'cloudflare-main\.list|cloudflare-main\.gpg|cf_apt_key' "$CI" \
   && ! grep -qF 'apt-get install -y cloudflared' "$CI"; then
  ok "AC17: no Cloudflare apt source/keyring/cf_apt_key stage and no unpinned cloudflared apt install"
else
  no "AC17: Cloudflare apt machinery must be REMOVED (cloudflared installs via pinned .deb, not the rotating apt repo)"
fi
if grep -qF 'cloudflared-linux-amd64.deb' "$CI" \
   && grep -qF 'sha256sum -c -' "$CI" \
   && grep -qF 'soleur-boot-emit cloudflared_checksum fatal' "$CI"; then
  ok "AC17: cloudflared installs via pinned .deb + sha256 fail-closed arm (cloudflared_checksum)"
else
  no "AC17: cloud-init must install cloudflared as a pinned .deb + sha256sum -c + soleur-boot-emit cloudflared_checksum fatal"
fi

# ── AC18 (#6090): ghcr_login/pull capture the host-side error into the emit `detail` tag ──
# recreate 28823498601 reached stage=pull (the private-GHCR seed-image pull). Off-host the token +
# image are valid (HTTP 200), so the failure is host-side and the silent login / bare-pull did not
# capture it. The login writes its outcome + the pull appends its stderr to /run/soleur-stage-detail,
# which _emit surfaces as a `detail` tag so the next recreate names the exact sub-cause.
if grep -qF '"detail":"%s"' "$CI" && grep -qF '/run/soleur-stage-detail' "$CI"; then
  ok "AC18: _emit includes a detail tag sourced from /run/soleur-stage-detail"
else
  no "AC18: _emit must include a detail tag from /run/soleur-stage-detail"
fi
# #8651 moved the per-login outcome into per-leg detail fields (`zot=[…]` + `ghcr=[…]` on a fatal,
# `zot_login=`/`ghcr_login=` on the app_zot beacon). INVERTED by #8036 1d: the GHCR leg is deleted,
# so its fields are residual-zero and the zot leg is the whole detail. `zot_login=` must survive
# byte-for-byte: web-fresh-boot-zot-8651.sh greps `zot_login=ok` off the success beacon.
if ! grep -vE '^[[:space:]]*#' "$CI" | _qgrep -E 'ghcr=\[|ghcr_login=' \
   && grep -qF "printf 'zot_login=%s nic=%s:%s %s'" "$CI" && grep -qF 'Z="zot=[login=$ZL,n=$ZN,cause=$C]"' "$CI"; then
  ok "AC18: the detail records the zot leg only (zot_login= / zot=[login,n,cause]); no ghcr=[ / ghcr_login= field (#8036 1d)"
else
  no "AC18: the detail must carry zot_login=%s + zot=[login=\$ZL,n=\$ZN,cause=\$C] and no ghcr=[ / ghcr_login= field"
fi
if grep -qF 'pull_err:' "$CI"; then
  ok "AC18: the pull loop appends the docker pull stderr on final failure (names the pull error)"
else
  no "AC18: the pull loop must capture the docker pull error into /run/soleur-stage-detail"
fi

# ── AC19 (#6090), INVERTED by #8036 1d: the seed block presents NO GHCR credential ──
# History: recreate 28826611336 reached stage=pull with detail=ghcr_creds_missing (doppler answered
# EMPTY at the cold-boot instant), so #6090 baked ${ghcr_read_*} into the seed ghcr_login. That
# PAT is revoked (AP-016) and #8036 1d deleted the login it fed: the bake is now residual-zero, and
# the credential the seed block DOES bake is the zot pull token (cloud-init-web-zot-seed.test.sh).
TF="$DIR/server.tf"
# (1) no baked GHCR creds and no seed ghcr_login stage (code lines only)
if ! grep -vE '^[[:space:]]*#' "$CI" | _qgrep -E '\$\{ghcr_read_(user|token)\}|STAGE=ghcr_login|GHCR_(USER|TOKEN)='; then
  ok "AC19: cloud-init bakes no \${ghcr_read_user}/\${ghcr_read_token} and has no STAGE=ghcr_login (#8036 1d)"
else
  no "AC19: cloud-init must not bake \${ghcr_read_*} or carry a STAGE=ghcr_login seed login since #8036 1d"
fi
# (2) RETIRED by #8651, asserted ABSENT: the empty-bake doppler fallback loops ran above the
# terminal `set -a` source with a bare `.` (DOPPLER_TOKEN assigned, never exported — #6985), so
# they were tokenless since birth and could only ever have fetched the revoked PAT. Baked only.
if grep -vE '^[[:space:]]*#' "$CI" | _qgrep -E 'until GHCR_(USER|TOKEN)=\$\(timeout [0-9]+ doppler'; then
  no "AC19: the dead doppler GHCR_READ_* fallback loop is back (tokenless by construction, #6985/#8651)"
else
  ok "AC19: no doppler GHCR_READ_* fallback loop (baked creds only, #8651)"
fi
if grep -qE 'timeout 15 doppler secrets get GHCR_READ' "$CI"; then
  no "AC19: stale un-hardened 'timeout 15 doppler secrets get GHCR_READ_*' fetch still present — must be replaced"
else
  ok "AC19: no stale 'timeout 15 doppler secrets get GHCR_READ_*' fetch remains"
fi
# (3) INVERTED by #8036 1d: server.tf passes neither GHCR var into the web-host templatefile map
# (P5: no templatefile() carries a GHCR credential into user_data). Scoped to the map's code lines.
TF_WEB_MAP=$(python3 - "$TF" <<'PYMAP'
import re, sys
s = "\n".join(l for l in open(sys.argv[1]).read().splitlines() if not l.lstrip().startswith("#"))
m = re.search(r'templatefile\("\$\{path\.module\}/cloud-init\.yml",\s*\{', s)
if not m:
    sys.exit(0)
i, d = m.end(), 1
while i < len(s) and d:
    d += {"{": 1, "}": -1}.get(s[i], 0); i += 1
print(s[m.end():i - 1])
PYMAP
)
if [ -n "$TF_WEB_MAP" ] && grep -qE '^\s*sentry_dsn\s*=' <<<"$TF_WEB_MAP" && ! grep -qE '^\s*ghcr_read_(user|token)\s*=' <<<"$TF_WEB_MAP"; then
  ok "AC19: server.tf's web-host templatefile map passes no ghcr_read_user/ghcr_read_token (#8036 1d)"
else
  no "AC19: server.tf's web-host templatefile map must be found and must pass no ghcr_read_* key (map_found=$([ -n "$TF_WEB_MAP" ] && echo y || echo n))"
fi

# ── AC20 (#6090), NARROWED BY #8036 1c (2026-09-23) ──
#
# CLAUSES (1) AND (2) — the cloud-init BAKE and its 0600 mode — stayed through 1c (cloud-init's
# own fresh-boot `ghcr_login` still read that file). #8036 1d deleted that login and the bake, so
# (1), (2) and the cloud-init half of (5) are INVERTED to residual-zero below.
#
# CLAUSES (3), (4) AND THE ci-deploy HALF OF (5) ARE DELETED. They asserted that
# `ci-deploy.sh`'s GHCR prelude sources the baked file, hardens its Doppler fallback for
# GHCR_READ_USER/GHCR_READ_TOKEN, and unsets the token afterwards. #8036 1c deleted the
# host-side GHCR read path outright: `ci-deploy.sh` reads neither the baked file nor either
# secret, so there is nothing left to source, harden or unset. Their extraction
# (`CD_PRELUDE_FN="$(awk '/^ghcr_prelude_and_login.../' "$CD")"`) would yield an EMPTY STRING and
# every `-ge 1` count over it would report 0 — a loud failure rather than a vacuous pass, which
# is why they are removed rather than left to rot, but removed either way.
#
# The property clause (4) protected — a Doppler read must be bounded and observable rather than
# hand-rolled — is NOT lost: `_doppler_get_observed`'s bounded-timeout construct and its 45s
# default are still asserted below, now against the SENTRY_* prefetch that still uses them.
#
# What follows is the original AC20 preamble, kept for the incident context it carries.
# ── AC20 (#6090): the app-pull GHCR login is baked too ──
# The seed-pull fix (AC19) got the host to webhook_bound, but the recreate still RED'd at
# ok_peer_fanout_degraded: ci-deploy's ghcr_prelude_and_login did a bare `doppler secrets get`
# for the app pull + cosign verify, empty on the cold host → docker login skipped → anonymous
# pull → cosign .sig 401 → verify_failed → app never binds :9000. Fix: cloud-init bakes
# /etc/default/soleur-ghcr-read; ghcr_prelude_and_login prefers it, hardened doppler fallback.
CD="$DIR/ci-deploy.sh"
# (1) INVERTED by #8036 1d: cloud-init no longer writes the GHCR cred file (code lines only).
if ! grep -vE '^[[:space:]]*#' "$CI" | _qgrep -E 'GHCR_READ_USER=%s|/etc/default/soleur-ghcr-read'; then
  ok "AC20: cloud-init writes no /etc/default/soleur-ghcr-read (the GHCR cred bake is retired, #8036 1d)"
else
  no "AC20: cloud-init must not bake /etc/default/soleur-ghcr-read since #8036 1d (no host presents a GHCR credential at boot)"
fi
# (2) INVERTED by #8036 1d: with no bake there is no file to chmod — and no boot file may create
# or read the GHCR cred file (web-1's first-boot copy is a disclosed residual; no running-host
# channel removes it, and the value is revoked).
if ! grep -vhE '^[[:space:]]*#' "$CI" "$BOOT" "$DIR/cloud-init-inngest.yml" | _qgrep -F 'soleur-ghcr-read'; then
  ok "AC20: no boot file (cloud-init.yml, soleur-host-bootstrap.sh, cloud-init-inngest.yml) touches soleur-ghcr-read"
else
  no "AC20: a boot file still creates or reads /etc/default/soleur-ghcr-read (#8036 1d residual)"
fi
# (3) DELETED by #8036 1c — and replaced by its INVERSE, which is the assertion that would catch
# the retirement being undone. ci-deploy.sh must NOT read the baked GHCR cred file at all.
# NON-COMMENT LINES ONLY. A whole-file `grep -qF` fails on `ci-deploy.sh`'s own comment
# explaining the #6090 bake's history — prose satisfying (here, falsifying) a bare-token anchor,
# which is the same `cq-assert-anchor-not-bare-token` class clause (4) below documents at length.
# The property is about what the script READS, so only executable lines can bear on it.
if ! grep -vE '^[[:space:]]*#' "$CD" | _qgrep -F '/etc/default/soleur-ghcr-read'; then
  ok "AC20: ci-deploy reads no baked GHCR credential — the host-side read path is retired (#8036 1c)"
else
  no "AC20: ci-deploy must NOT reference /etc/default/soleur-ghcr-read since #8036 1c; the deploy path reads no GHCR credential"
fi
# (4) the Doppler fallback in ci-deploy is HARDENED (bounded timeout + retry) for both GHCR creds
#
# #7095 RE-ANCHOR. This clause used to grep the INLINE shape
# (`until ghcr_user="$(timeout 45 doppler … GHCR_READ_USER`). #7095 extracted those two
# hand-rolled `until` loops into the shared `_doppler_get_or_report` helper — which is EXACTLY
# the kind of change this clause exists to survive, so it is re-anchored on the INVARIANT rather
# than on the call shape. (Extraction into a shared helper is also why the clause went red with
# the property fully intact: a guard that only recognises one spelling of a property does not
# guard the property.)
#
# Two invariants, both of them #6090's, and BOTH anchored on syntax a COMMENT CANNOT PRODUCE
# (`cq-assert-anchor-not-bare-token`). That matters here more than usual: the prose in this very
# file quotes `timeout 45` and `GHCR_READ_USER`, so a bare-token whole-file grep would pass
# vacuously off the explanatory text after the code beneath it had been gutted.
#   (a) a BOUNDED PER-ATTEMPT TIMEOUT on `doppler secrets get`. Both halves are required: the
#       `timeout "$DOPPLER_GET_TIMEOUT"` construct INSIDE `_doppler_get_observed` (scoped to that
#       function body, so a sibling call site cannot satisfy it), AND the 45-second default
#       itself. An edit that kept the construct but emptied the default would render
#       `timeout "" doppler …` — which is not a shorter timeout, it is an error, and on any shell
#       that tolerated it, no timeout at all. The default is the half a construct-only grep loses.
#   (b) both GHCR creds go through the RETRYING helper WITH THE EMPTY-RETRY ENABLED (5th
#       positional arg = 1), asserted POSITIONALLY inside `ghcr_prelude_and_login`'s own body.
#       That flag IS #6090's cold-boot property — Doppler answers EMPTY at the boot instant and
#       the retry is what recovers it — and #7095 made empty-retry opt-in (a non-zero rc retries
#       by default; an empty read does not). So a call site that silently dropped the argument
#       would keep matching a looser "calls the helper" grep while losing the whole behaviour.
CD_GET_FN="$(awk '/^_doppler_get_observed\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$CD" || true)"
# #8036 1c: the prelude was SPLIT into three named functions; the Doppler reads live in
# `prefetch_deploy_secrets`. Extracted by its own name rather than the retired one — an awk range
# over a function that no longer exists yields an empty string, and every count over it then
# reads 0, which is a failure naming the wrong cause.
CD_PREFETCH_FN="$(awk '/^prefetch_deploy_secrets\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$CD" || true)"
# `^[[:space:]]*[^#[:space:]][^#]*` = the line's first non-blank character is not `#`, and no `#`
# precedes the match — i.e. this cannot be satisfied by a comment that merely quotes the call.
AC20_TMO_USE=$(printf '%s\n' "$CD_GET_FN" | grep -cE '^[[:space:]]*[^#[:space:]][^#]*timeout "\$DOPPLER_GET_TIMEOUT" doppler secrets get ' || true)
AC20_TMO_DEF=$(grep -cE '^readonly DOPPLER_GET_TIMEOUT="\$\{DOPPLER_GET_TIMEOUT:-45\}"' "$CD" || true)
# #8036 1c: the two GHCR empty-retry counts are replaced by the SENTRY_* reads, which are what
# `prefetch_deploy_secrets` still fetches. All THREE are required, not one: a single-secret
# assertion passes against a loop that lost two of its members. The positional shape is kept —
# the 5th argument is the empty-retry flag, and these three pass 0 deliberately (an rc=0 empty
# read is the server answering cleanly with nothing, which a retry cannot fix, and they have a
# baked fallback), so the pin is on the ARITY and the helper, not on the flag's value.
AC20_SENTRY_N=$(printf '%s\n' "$CD_PREFETCH_FN" | grep -cE '^[[:space:]]*_doppler_get_or_report[[:space:]]+"\$k"[[:space:]]+[A-Za-z_][A-Za-z0-9_]*[[:space:]]+[0-9]+[[:space:]]+[0-9]+[[:space:]]+[0-9]+([[:space:]]|$)' || true)
AC20_SENTRY_LOOP=$(printf '%s\n' "$CD_PREFETCH_FN" | grep -cE '^[[:space:]]*for k in SENTRY_INGEST_DOMAIN SENTRY_PROJECT_ID SENTRY_PUBLIC_KEY; do' || true)
# The INVERSE half, and the one that catches the retirement being undone: no GHCR secret may be
# read anywhere in ci-deploy.sh, in any function.
AC20_NO_GHCR=$(grep -cE '_doppler_get_or_report[[:space:]]+GHCR_READ_(USER|TOKEN)' "$CD" || true)
if [[ "$AC20_TMO_USE" -ge 1 && "$AC20_TMO_DEF" -ge 1 && "$AC20_SENTRY_N" -ge 1 && "$AC20_SENTRY_LOOP" -ge 1 && "$AC20_NO_GHCR" -eq 0 ]]; then
  ok "AC20: ci-deploy doppler reads hardened — bounded timeout (default 45) in _doppler_get_observed, all three SENTRY_* via the observing helper, and ZERO GHCR_READ_* reads (#8036 1c)"
else
  no "AC20: ci-deploy must harden its doppler reads — a bounded per-attempt timeout with a 45s default, the three SENTRY_* secrets read via _doppler_get_or_report, and no GHCR_READ_* read at all (timeout_in_fn=$AC20_TMO_USE timeout_default_45=$AC20_TMO_DEF sentry_helper=$AC20_SENTRY_N sentry_loop=$AC20_SENTRY_LOOP ghcr_reads=$AC20_NO_GHCR)"
fi
# (5) token hygiene: baked file is deploy-owned + ci-deploy unsets the token from its env/children
# #8036 1c: the ci-deploy half ("unsets GHCR_READ_TOKEN after sourcing") is gone with the source
# — there is nothing to unset because nothing is read. The cloud-init ownership half stays, and
# the replacement for the deleted half is stronger than it was: the token must not appear in
# ci-deploy.sh's runtime at all, which an `unset` after a read never guaranteed.
AC20_CD_TOKEN=$(grep -vE '^[[:space:]]*#' "$CD" | grep -cE 'GHCR_READ_TOKEN' || true)
# #8036 1d: the cloud-init ownership half inverts with the bake — no GHCR_READ_TOKEN on any
# executable line of cloud-init.yml either.
AC20_CI_TOKEN=$(grep -vE '^[[:space:]]*#' "$CI" | grep -cE 'GHCR_READ_TOKEN|ghcr_read_token' || true)
if [[ "$AC20_CI_TOKEN" -eq 0 && "$AC20_CD_TOKEN" -eq 0 ]]; then
  ok "AC20: GHCR_READ_TOKEN appears on no executable line of cloud-init.yml (#8036 1d) or ci-deploy.sh (#8036 1c)"
else
  no "AC20: no executable GHCR_READ_TOKEN reference may remain (cloud-init=$AC20_CI_TOKEN ci-deploy=$AC20_CD_TOKEN)"
fi

# ── AC21 (#6090), INVERTED by #8036 1d: soleur-host-bootstrap.sh presents no registry login ──
# #6090 baked a third GHCR login here (for the colocated inngest-bootstrap pull) plus a zot login
# read from Doppler. #8036 1d deleted the WHOLE `STAGE=ghcr_login` subshell: the GHCR half could
# only present the revoked PAT, and the zot half duplicated the seed block's baked zot login while
# reading its inputs through tokenless Doppler calls (a bare `.` of webhook-deploy exports nothing,
# #6985). The seed block's login (root, before this script) writes the auths entry every later
# root pull reuses. Code lines only, so this history cannot satisfy or falsify the rows.
BOOT_CODE=$(grep -vE '^[[:space:]]*#' "$BOOT" || true)
# An empty extraction would pass the "no docker login" row vacuously, so it is fatal here.
[ -n "$BOOT_CODE" ] || { printf '[FATAL] no code lines extracted from %s\n' "$BOOT" >&2; exit 2; }
if ! _qgrep -E 'docker[[:space:]]+login' <<<"$BOOT_CODE"; then
  ok "AC21: soleur-host-bootstrap runs no docker login at all (GHCR and duplicate zot login deleted, #8036 1d)"
else
  no "AC21: soleur-host-bootstrap must run no docker login since #8036 1d (the seed block's baked zot login is the only one)"
fi
if ! _qgrep -E 'STAGE=(ghcr|zot)_login|ghcr_login_warn|zot_login_warn|"stage":"(ghcr|zot)_login"' <<<"$BOOT_CODE"; then
  ok "AC21: no ghcr_login/zot_login stage, warn helper or Sentry tag remains in soleur-host-bootstrap"
else
  no "AC21: the retired ghcr_login/zot_login stage, its warn helpers or their Sentry tags are back in soleur-host-bootstrap"
fi
if ! _qgrep -E 'doppler secrets get (GHCR_READ_|ZOT_REGISTRY_URL|ZOT_PULL_)' <<<"$BOOT_CODE"; then
  ok "AC21: soleur-host-bootstrap reads no GHCR_READ_* / ZOT_* secret from Doppler (tokenless by construction, #6985)"
else
  no "AC21: soleur-host-bootstrap must not read GHCR_READ_* / ZOT_REGISTRY_URL / ZOT_PULL_* from Doppler"
fi
# The stage after journald is boot_emit: emit_fail's attribution is unchanged by the deletion.
AC21_NEXT=$(grep -oE '^STAGE=[a-z_]+' "$BOOT" | grep -A1 -x 'STAGE=journald' | tail -n +2 || true)
if [ "$AC21_NEXT" = "STAGE=boot_emit" ]; then
  ok "AC21: STAGE=journald is followed directly by STAGE=boot_emit (no stage between them)"
else
  no "AC21: the stage after STAGE=journald must be STAGE=boot_emit (got: ${AC21_NEXT:-<none>})"
fi

# ── AC22 (#6396): ungated web-host Vector install (decoupled from web_colocate_inngest) ──
# ADR-100 defaulted web_colocate_inngest=false, so a fresh web host installed NO Vector and
# shipped NO logs. The shipper is now baked into soleur-host-bootstrap.sh (authors
# /usr/local/bin/soleur-vector-install) and invoked fail-open at end-of-cloud-init.
DOCKERFILE="$DIR/../Dockerfile"
VECTOR_TF="$DIR/vector.tf"
VECTOR_TOML="$DIR/vector.toml"
# (1) bootstrap authors the installer exactly once (baked, 0 user_data body)
n_vi=$( (grep -cE 'cat > /usr/local/bin/soleur-vector-install <<' "$BOOT") || true )
if [ "$n_vi" = 1 ]; then
  ok "AC22: soleur-host-bootstrap authors /usr/local/bin/soleur-vector-install once (baked)"
else
  no "AC22: bootstrap must author /usr/local/bin/soleur-vector-install exactly once (found $n_vi)"
fi
# (2) cloud-init call site: fail-open + wall-clock-bounded, at end-of-chain. The outer `timeout`
#     MUST strictly exceed the helper's inner `curl --max-time N` — else a slow cold-boot tarball
#     fetch is SIGTERM-truncated into a silently-absent Better Stack source (perf review P2).
outer_to=$( (grep -oE "timeout [0-9]+ sh -c 'soleur-vector-install'" "$CI" | sed -n '1p' | grep -oE '[0-9]+') || true )
inner_ct=$( (grep -oE 'curl -fsSL --max-time [0-9]+' "$BOOT" | sed -n '1p' | grep -oE '[0-9]+$') || true )
if grep -qE "timeout [0-9]+ sh -c 'soleur-vector-install' \|\| true" "$CI" \
   && [ -n "$outer_to" ] && [ -n "$inner_ct" ] && [ "$outer_to" -gt "$inner_ct" ]; then
  ok "AC22: cloud-init Vector install is fail-open + timeout-bounded; outer timeout ${outer_to}s > inner curl ${inner_ct}s"
else
  no "AC22: ungated Vector install must be 'timeout N sh -c … || true' with outer N (${outer_to:-?}) > inner curl --max-time (${inner_ct:-?})"
fi
# (3) the call site is the LAST runcmd — AFTER the terminal cloud_init_complete breadcrumb
vi_ln=$( (grep -nE "timeout [0-9]+ sh -c 'soleur-vector-install'" "$CI" | sed -n '1p' | cut -d: -f1) || true )
cc_ln=$( (grep -nF 'soleur-boot-emit cloud_init_complete info' "$CI" | sed -n '1p' | cut -d: -f1) || true )
if [ -n "$vi_ln" ] && [ -n "$cc_ln" ] && [ "$vi_ln" -gt "$cc_ln" ]; then
  ok "AC22: Vector install runcmd (line $vi_ln) is AFTER cloud_init_complete (line $cc_ln) — end-of-chain"
else
  no "AC22: Vector install must be end-of-chain, after cloud_init_complete (vi=$vi_ln cc=$cc_ln)"
fi
# (4) web-host unit carries EnvironmentFile=/etc/default/webhook-deploy (the DOPPLER_TOKEN source
#     — spec-flow P0; NOT the inngest-only /etc/default/inngest-server), and NO After=inngest
if grep -qE 'EnvironmentFile=/etc/default/webhook-deploy' "$BOOT" \
   && ! awk '/cat > \/usr\/local\/bin\/soleur-vector-install/,/^VINEOF$/' "$BOOT" | _qgrep -F 'After=network-online.target inngest-server.service'; then
  ok "AC22: web-host vector.service uses EnvironmentFile=/etc/default/webhook-deploy (no inngest coupling)"
else
  no "AC22: web vector.service must carry EnvironmentFile=/etc/default/webhook-deploy (DOPPLER_TOKEN source) + no After=inngest-server.service"
fi
# (4b) ExecStart resolves doppler via `command -v` — NOT a hardcoded /usr/bin/doppler. On the web
#      host doppler is tarball-installed to /usr/local/bin (cloud-init), so a hardcoded /usr/bin
#      path is a 203/EXEC crash-loop → Vector never runs → silent absent source (code-quality P1).
#      Mirrors every sibling web-host unit (cron-egress-firewall.service etc.).
if awk '/cat > "\$UNIT" <</,/^UNITEOF$/' "$BOOT" | _qgrep -F 'ExecStart=/bin/sh -c ' \
   && awk '/cat > "\$UNIT" <</,/^UNITEOF$/' "$BOOT" | _qgrep -F 'command -v doppler' \
   && ! awk '/cat > "\$UNIT" <</,/^UNITEOF$/' "$BOOT" | _qgrep -E '^ExecStart=/usr/bin/doppler'; then
  ok "AC22: web vector.service ExecStart resolves doppler via 'command -v' (no hardcoded /usr/bin/doppler crash-loop)"
else
  no "AC22: web vector.service ExecStart must resolve doppler via 'command -v' (web host has doppler at /usr/local/bin, NOT /usr/bin)"
fi
# (4c) the helper skips when an inngest-OWNED vector.service already exists (deprecated
#      web_colocate_inngest=true host) — mutual exclusion enforced at runtime, not by runcmd order.
if awk '/cat > \/usr\/local\/bin\/soleur-vector-install/,/^VINEOF$/' "$BOOT" \
   | _qgrep -E "grep -q '/etc/default/inngest-server' \"\\\$UNIT\""; then
  ok "AC22: helper skips install when an inngest-owned vector.service is present (no clobber on colocate hosts)"
else
  no "AC22: soleur-vector-install must skip when /etc/systemd/system/vector.service is inngest-owned (colocate mutual-exclusion)"
fi
# (4d) #10078 (CTO ruling) — vector.service stays DESIGNED-LOUD on /etc/default/webhook-deploy:
#      the file is written unconditionally by cloud-init before first start, so absence is a
#      real fault, and a skipped Type=simple shipper never re-evaluates the condition (no
#      self-heal). The extraction reads the UNITEOF heredoc BODY — a grep against $BOOT alone
#      would also see comments/tests, so the negative pin must scope to what ships in the unit.
VEC_UNIT_BODY="$(awk '/cat > "\$UNIT" <<'"'"'UNITEOF'"'"'/,/^UNITEOF$/' "$BOOT")"
if [ -n "$VEC_UNIT_BODY" ]; then
  ok "AC22: the web vector.service UNITEOF heredoc body extracts"
else
  no "AC22: could not extract the vector.service heredoc — the (4d) arms are vacuous"
fi
if ! printf '%s\n' "$VEC_UNIT_BODY" | _qgrep -E '^[[:space:]]*ConditionPathExists='; then
  ok "AC22: web vector.service carries zero ConditionPathExists= directives (designed-loud)"
else
  no "AC22: web vector.service gained a ConditionPathExists= — conditioning the log shipper kills its self-heal (#10078 says keep the crash-loop signal)"
fi
if printf '%s\n' "$VEC_UNIT_BODY" | _qgrep -F 'DELIBERATELY UNCONDITIONED'; then
  ok "AC22: web vector.service carries the DELIBERATELY UNCONDITIONED comment"
else
  no "AC22: web vector.service lost the designed-loud comment (must name why no ConditionPathExists)"
fi
# The designed-loud claim needs a named receiver — "loud" without "heard by whom"
# is an inference the debugging agent must make. Vector's comment must name its
# detector (Better Stack / betteruptime), mirroring §12b's detector pinning.
if grep -cqE '^[[:space:]]*#.*(Better Stack|betterstack|betteruptime)' <<<"$VEC_UNIT_BODY"; then
  ok "AC22: web vector.service designed-loud comment names its detector (Better Stack)"
else
  no "AC22: web vector.service designed-loud comment names no detector — 'loud' needs a receiver"
fi
# (5) bootstrap stages vector.toml, rendering @@HOST_NAME@@ from the TF-injected SOLEUR_HOST_NAME
if grep -qE 's\|@@HOST_NAME@@\|\$\{SOLEUR_HOST_NAME:-\$\(hostname\)\}\|g' "$BOOT"; then
  ok "AC22: bootstrap renders @@HOST_NAME@@ → \${SOLEUR_HOST_NAME:-\$(hostname)} at staging"
else
  no "AC22: bootstrap must render @@HOST_NAME@@ from SOLEUR_HOST_NAME (per-host discriminator)"
fi
# (6) cloud-init passes SOLEUR_HOST_NAME='${host_name}' to the bootstrap invocation
if grep -qF "SOLEUR_HOST_NAME='\${host_name}'" "$CI"; then
  ok "AC22: cloud-init passes SOLEUR_HOST_NAME='\${host_name}' to bootstrap (TF per-host injection)"
else
  no "AC22: bootstrap invocation must pass SOLEUR_HOST_NAME='\${host_name}'"
fi
# (7) server.tf injects the per-host host_name templatefile var (distinct per host)
if grep -qE 'host_name\s*=\s*each\.key == "web-1" \? "soleur-web-platform" : "soleur-\$\{each\.key\}"' "$TF"; then
  ok "AC22: server.tf injects per-host host_name (web-1→soleur-web-platform, web-N→soleur-web-N)"
else
  no "AC22: server.tf templatefile map must inject a per-host host_name var"
fi
# (8) delivery lockstep: vector.toml in host_script_files AND baked by the Dockerfile COPY
if awk '/host_script_files = \[/,/^  \]/' "$TF" | grep -cF -- '"vector.toml"' >/dev/null; then
  ok "AC22: vector.toml is in server.tf host_script_files"
else
  no "AC22: vector.toml must be in server.tf host_script_files (baked-set membership)"
fi
if grep -qF '/app/infra/vector.toml' "$DOCKERFILE"; then
  ok "AC22: Dockerfile bakes /app/infra/vector.toml (lockstep with host_script_files)"
else
  no "AC22: Dockerfile COPY must include /app/infra/vector.toml (host_scripts_content_hash lockstep)"
fi
# (9) vector.toml carries the @@HOST_NAME@@ sentinel (both transforms), no bare inngest literal
n_hn=$( (grep -cF '.host_name = "@@HOST_NAME@@"' "$VECTOR_TOML") || true )
if [ "$n_hn" = 2 ] && ! grep -qF '.host_name = "soleur-inngest-prd"' "$VECTOR_TOML"; then
  ok "AC22: vector.toml carries @@HOST_NAME@@ at both host_name sites (no bare soleur-inngest-prd)"
else
  no "AC22: vector.toml must carry @@HOST_NAME@@ at both host_name sites (found $n_hn; no bare literal)"
fi
# (10) inngest path renders @@HOST_NAME@@ → soleur-inngest-prd (byte-identical to pre-#6396)
if grep -qF "sed -i 's|@@HOST_NAME@@|soleur-inngest-prd|g'" "$DIR/inngest-bootstrap.sh"; then
  ok "AC22: inngest-bootstrap renders @@HOST_NAME@@ → soleur-inngest-prd (host_name unchanged)"
else
  no "AC22: inngest-bootstrap must render @@HOST_NAME@@ → soleur-inngest-prd on its Vector config"
fi
# (11) version/sha drift guard: the baked installer's pin equals vector.tf locals, with each sha
#      BOUND TO ITS ARCH case-branch (an amd64↔arm64 sha swap must go RED — presence-anywhere
#      would silently pass while the runtime `got=VEC_SHA` check fails on the mis-bound arch;
#      test-design P2). vector.tf `_arm64` line does NOT satisfy the plain `vector_sha256=` awk.
tf_ver=$( (awk -F'"' '/vector_version[[:space:]]*=/ { print $2; exit }' "$VECTOR_TF") || true )
tf_sha=$( (awk -F'"' '/vector_sha256[[:space:]]*=/ { print $2; exit }' "$VECTOR_TF") || true )
tf_sha_arm=$( (awk -F'"' '/vector_sha256_arm64[[:space:]]*=/ { print $2; exit }' "$VECTOR_TF") || true )
if [ -n "$tf_ver" ] && grep -qF "VECTOR_VERSION=\"$tf_ver\"" "$BOOT" \
   && [ -n "$tf_sha" ] && grep -qE "x86_64-unknown-linux-musl\";[[:space:]]*VEC_SHA=\"$tf_sha\"" "$BOOT" \
   && [ -n "$tf_sha_arm" ] && grep -qE "aarch64-unknown-linux-musl\";[[:space:]]*VEC_SHA=\"$tf_sha_arm\"" "$BOOT"; then
  ok "AC22: baked pins match vector.tf, each sha bound to its arch branch (version=$tf_ver; amd64+arm64 sha256)"
else
  no "AC22: baked installer version/sha must equal vector.tf locals with amd64 sha on the x86_64 branch AND arm64 sha on the aarch64 branch"
fi
# (12) hardening-directive parity between the two hand-maintained vector.service heredocs (web in
#      soleur-host-bootstrap.sh, inngest in inngest-bootstrap.sh). A future hardening add to one
#      must propagate to the other — else a dropped ProtectSystem/sandbox line is a silent
#      regression (pattern-recognition P3). Only shared sandbox directives (the intended
#      divergences — After=/EnvironmentFile=/ExecStart — are excluded).
INNGEST_BS="$DIR/inngest-bootstrap.sh"
parity_ok=1
for d in 'Type=simple' 'Restart=on-failure' 'RestartSec=10' 'User=deploy' 'Group=deploy' \
         'SupplementaryGroups=systemd-journal' 'MemoryMax=256M' 'CPUQuota=50%' \
         'ProtectSystem=strict' 'ProtectHome=read-only' 'PrivateTmp=true' \
         'ReadWritePaths=/var/lib/vector' 'ReadOnlyPaths=/etc/vector' 'TimeoutStopSec=30' \
         'WantedBy=multi-user.target'; do
  if ! grep -qF "$d" "$BOOT" || ! grep -qF "$d" "$INNGEST_BS"; then
    parity_ok=0; no "AC22: vector.service hardening directive '$d' missing from web+inngest parity set"
  fi
done
[ "$parity_ok" = 1 ] && ok "AC22: web + inngest vector.service share all 15 sandbox/hardening directives (parity)"

# ── AC23 (#6396): terminal serving-block boot-emit trap (DC-2) ──
# The cloud-init terminal docker-run block had NO named soleur-boot-emit fatal trap: a doppler
# download exit 1 / docker run set -e abort reached only the SSH-only cloud-init-output.log.
# (1) composite EXIT trap armed with a mutable stage + TMPENV-safe cleanup (arm-time TMPENV unset)
# NOTE: cloud-init.yml escapes the shell `${TMPENV:-}` as `$${TMPENV:-}` so terraform's
# templatefile() renders it back to `${TMPENV:-}` on the host (else the render fails). Match the
# SOURCE form (`$$`).
if grep -qE "trap 'rc=\\\$\?; rm -f \"\\\$\\\$\{TMPENV:-\}\"; \[ \"\\\$rc\" = 0 \] \|\| soleur-boot-emit \"\\\$stage\" fatal' EXIT" "$CI"; then
  ok "AC23: terminal-block EXIT trap armed (rm -f \$\${TMPENV:-} + soleur-boot-emit \$stage fatal)"
else
  no "AC23: terminal block must arm 'trap rc=\$?; rm -f \${TMPENV:-}; [ \$rc = 0 ] || soleur-boot-emit \$stage fatal EXIT'"
fi
# (2) armed EARLY: stage=terminal_preamble appears BEFORE the hostscripts poweroff test
tp_ln=$( (grep -nF 'stage=terminal_preamble' "$CI" | sed -n '1p' | cut -d: -f1) || true )
hs_ln=$( (grep -nF 'refusing to start app' "$CI" | sed -n '1p' | cut -d: -f1) || true )
if [ -n "$tp_ln" ] && [ -n "$hs_ln" ] && [ "$tp_ln" -lt "$hs_ln" ]; then
  ok "AC23: stage=terminal_preamble armed (line $tp_ln) before the hostscripts poweroff (line $hs_ln)"
else
  no "AC23: trap must be armed (stage=terminal_preamble) before the hostscripts poweroff (tp=$tp_ln hs=$hs_ln)"
fi
# (3) explicit hostscripts_incomplete emit BEFORE the poweroff -f (poweroff bypasses the EXIT trap)
if grep -qE 'soleur-boot-emit hostscripts_incomplete fatal;.*poweroff -f' "$CI"; then
  ok "AC23: explicit soleur-boot-emit hostscripts_incomplete fatal precedes the hostscripts poweroff -f"
else
  no "AC23: the hostscripts test must emit hostscripts_incomplete fatal BEFORE its poweroff -f (poweroff skips the trap)"
fi
# (4) mutable stage advances through doppler_download and docker_run
if grep -qF 'stage=doppler_download' "$CI" && grep -qF 'stage=docker_run' "$CI"; then
  ok "AC23: mutable stage advances (doppler_download, docker_run)"
else
  no "AC23: the trap stage must advance through doppler_download + docker_run"
fi
# (5) disarm (trap - EXIT) AFTER docker_run/rm-TMPENV, BEFORE the self-emitting egress probe
dr_ln=$( (grep -nF 'stage=docker_run' "$CI" | sed -n '1p' | cut -d: -f1) || true )
# find the disarm that sits between docker_run and the egress probe
ep_ln=$( (grep -nF 'cron-egress-enforce-probe.sh' "$CI" | sed -n '1p' | cut -d: -f1) || true )
disarm_ln=$( (awk -v a="$dr_ln" -v b="$ep_ln" 'NR>a && NR<b && /^    trap - EXIT$/ {print NR; exit}' "$CI") || true )
if [ -n "$disarm_ln" ]; then
  ok "AC23: EXIT trap disarmed (line $disarm_ln) between docker_run and the self-emitting egress probe"
else
  no "AC23: the EXIT trap must be disarmed (trap - EXIT) after docker_run and before the egress probe (dr=$dr_ln ep=$ep_ln)"
fi
# (6) all four terminal stages the Sentry issue-alert filters on are EMITTED by this block.
#     Match the EMIT construct, not the bare token (every stage also appears in comment prose, so a
#     bare `grep -qF "$st"` false-passes even if the real emit were deleted — test-design P2).
#     terminal_preamble/doppler_download/docker_run are set via `stage=<x>` (the trap emits $stage);
#     hostscripts_incomplete is the explicit `soleur-boot-emit hostscripts_incomplete fatal`.
for st in terminal_preamble doppler_download docker_run; do
  if grep -qF "stage=$st" "$CI"; then
    ok "AC23: terminal stage '$st' is a real 'stage=' assignment (trap emits it; wired to the Sentry alert)"
  else
    no "AC23: terminal stage '$st' must be a real 'stage=$st' assignment (not comment prose)"
  fi
done
if grep -qF 'soleur-boot-emit hostscripts_incomplete fatal' "$CI"; then
  ok "AC23: terminal stage 'hostscripts_incomplete' is a real soleur-boot-emit call (wired to the Sentry alert)"
else
  no "AC23: 'hostscripts_incomplete' must be a real soleur-boot-emit call (not comment prose)"
fi

# ── #9639 F5: _sentry_emit READS the webhook-deploy token; it never sources the deploy-owned file as root ──
# Behavioural, under dash (the interpreter the bootstrap runs under): extract the REAL function, rewrite the env
# path to a fixture, run it with doppler/curl stubs on PATH. A negative control swaps the read for `. fixture` and
# must execute the planted code, so the harness can see the defect.
F5_D="$(mktemp -d)"; F5_FIX="$F5_D/webhook-deploy"; F5_PLANT="$F5_D/planted"; F5_TOK="$F5_D/doppler-tok"
mkdir -p "$F5_D/bin"
awk '/^_sentry_emit\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$BOOT" > "$F5_D/fn.sh"
sed "s#/etc/default/webhook-deploy#$F5_FIX#g" "$F5_D/fn.sh" > "$F5_D/fn-fixed.sh"
sed -E "s#^( *)_t=.*#\\1. $F5_FIX#" "$F5_D/fn-fixed.sh" > "$F5_D/fn-ctrl.sh"
printf '#!/bin/sh\nprintf "%%s\\n" "${DOPPLER_TOKEN-UNSET}" >> "%s"\necho "https://k@o0.ingest.invalid/42"\n' "$F5_TOK" > "$F5_D/bin/doppler"
printf '#!/bin/sh\nexit 0\n' > "$F5_D/bin/curl"; chmod +x "$F5_D/bin/doppler" "$F5_D/bin/curl"
# The bootstrap runs under a POSIX /bin/sh (dash on the hosts): require dash, or an sh that is not bash, and say which ran.
F5_SH="$(command -v dash || true)"
if [ -z "$F5_SH" ] && [ -z "$(sh -c 'printf %s "${BASH_VERSION:-}"')" ]; then F5_SH="$(command -v sh)"; fi
if [ -n "$F5_SH" ]; then
  ok "F5: the behavioural block runs under a POSIX sh, not bash ($F5_SH)"
else
  no "F5: no dash (and /bin/sh is bash) — the behavioural block would not model the bootstrap's interpreter"
  F5_SH="$(command -v sh)"
fi
f5_run() { # <fn file> [env words...]: run the extracted function under dash with a clean env
  local fnf="$1"; shift
  : > "$F5_TOK"; rm -f "$F5_PLANT"
  { cat "$fnf"; printf '%s\n' "_sentry_emit '{}'"; } > "$F5_D/run.sh"
  env -i PATH="$F5_D/bin:/usr/bin:/bin" "$@" "$F5_SH" "$F5_D/run.sh" >/dev/null 2>&1
}
f5_tok() { tail -n 1 "$F5_TOK" 2>/dev/null || true; }
if [ -s "$F5_D/fn.sh" ] && [ "$(grep -c '_sentry_emit' "$F5_D/fn.sh")" -ge 1 ]; then
  ok "F5: the real _sentry_emit body was extracted (non-vacuity for the rows below)"
else
  no "F5: _sentry_emit extraction produced nothing (the rows below would be vacuous)"
fi
if [ "$(grep -cF "$F5_FIX" "$F5_D/fn-fixed.sh")" -ge 1 ] && [ "$(grep -cF '/etc/default/webhook-deploy' "$F5_D/fn-fixed.sh")" -eq 0 ] \
   && [ "$(grep -cE "^ *\. $F5_FIX" "$F5_D/fn-ctrl.sh")" -eq 1 ]; then
  ok "F5: the path rewrite hit and the control variant sources the fixture (injection is real)"
else
  no "F5: path rewrite or control injection did not land"
fi
printf '%s\n' 'set -x' "touch $F5_PLANT" 'DOPPLER_TOKEN=tok-from-file' > "$F5_FIX"
f5_run "$F5_D/fn-fixed.sh"
if [ ! -e "$F5_PLANT" ] && [ -s "$F5_TOK" ]; then
  ok "F5: a hostile webhook-deploy fixture (set -x + planted write) does not execute in _sentry_emit"
else
  no "F5: a hostile webhook-deploy fixture executed in _sentry_emit (planted=$([ -e "$F5_PLANT" ] && echo yes || echo no))"
fi
f5_run "$F5_D/fn-ctrl.sh"
if [ -e "$F5_PLANT" ]; then
  ok "F5: negative control — the sourcing variant DOES execute the same fixture (the harness can see the defect)"
else
  no "F5: negative control did not execute the planted write — the hostile row above is vacuous"
fi
printf '%s\n' '# DOPPLER_TOKEN=commented' 'DOPPLER_TOKEN=first' 'DOPPLER_TOKEN=last-tok' > "$F5_FIX"
f5_run "$F5_D/fn-fixed.sh" DOPPLER_TOKEN=inherited-tok
if [ "$(f5_tok)" = last-tok ] && [ "$(wc -l < "$F5_TOK")" -eq 1 ]; then
  ok "F5: a non-canonical fixture (comment, duplicate key) reads the last uncommented token, as ONE value, when the parent exported one"
else
  no "F5: expected one last-tok value in the doppler stub, got '$(f5_tok)' over $(wc -l < "$F5_TOK") line(s)"
fi
f5_run "$F5_D/fn-fixed.sh"
if [ "$(f5_tok)" = UNSET ]; then
  ok "F5: with no exported parent token the read stays unexported (same as sourcing a plain KEY=VALUE file)"
else
  no "F5: the read token leaked into the doppler child env without an export (got '$(f5_tok)')"
fi
if [ "$(grep -vE '^[[:space:]]*#' "$BOOT" | grep -cE '(^|[:;&(]|[[:space:]])(\.|source)[[:space:]]+/etc/default/webhook-deploy')" -eq 0 ]; then
  ok "F5: soleur-host-bootstrap.sh sources webhook-deploy on no code line"
else
  no "F5: soleur-host-bootstrap.sh still sources /etc/default/webhook-deploy on a code line"
fi
printf '%s\n' "DOPPLER_TOKEN=\$(touch $F5_PLANT)" > "$F5_FIX"
f5_run "$F5_D/fn-fixed.sh" DOPPLER_TOKEN=inherited-tok
if [ ! -e "$F5_PLANT" ] && [ "$(f5_tok)" = "\$(touch $F5_PLANT)" ]; then
  ok "F5: a command substitution ON the token line is data, not executed, and arrives literally"
else
  no "F5: a command substitution on the token line executed or was mangled (planted=$([ -e "$F5_PLANT" ] && echo yes || echo no), got '$(f5_tok)')"
fi
f5_run "$F5_D/fn-ctrl.sh"
if [ -e "$F5_PLANT" ]; then
  ok "F5: negative control — the sourcing variant DOES execute a command substitution on the token line"
else
  no "F5: negative control did not execute the token-line substitution — the row above is vacuous"
fi
: > "$F5_FIX"
f5_run "$F5_D/fn-fixed.sh" DOPPLER_TOKEN=inherited-tok
if [ "$(f5_tok)" = inherited-tok ]; then
  ok "F5: an empty fixture keeps the inherited token (the read assigns only when non-empty)"
else
  no "F5: an empty fixture clobbered the inherited token (got '$(f5_tok)')"
fi
rm -f "$F5_FIX"
f5_run "$F5_D/fn-fixed.sh" DOPPLER_TOKEN=inherited-tok
if [ "$(f5_tok)" = inherited-tok ]; then
  ok "F5: an absent fixture keeps the inherited token"
else
  no "F5: an absent fixture clobbered the inherited token (got '$(f5_tok)')"
fi
printf '%s\n' 'DOPPLER_TOKEN=prod-order-tok' 'DOPPLER_CONFIG_DIR=/tmp/.doppler' 'DOPPLER_ENABLE_VERSION_CHECK=false' '# DOPPLER_TOKEN=commented-after' 'DOPPLER_TOKEN_OLD=prefixed-key' > "$F5_FIX"
f5_run "$F5_D/fn-fixed.sh" DOPPLER_TOKEN=inherited-tok
if [ "$(f5_tok)" = prod-order-tok ] && [ "$(wc -l < "$F5_TOK")" -eq "$(grep -c . "$F5_TOK")" ] && [ "$(wc -l < "$F5_TOK")" -eq 1 ]; then
  ok "F5: a production-order file (token first, later keys, a trailing commented token, a prefixed key) yields exactly the real token on one line"
else
  no "F5: production-order fixture read '$(f5_tok)' over $(wc -l < "$F5_TOK") line(s)"
fi
F5_IND='(^|[;&(]|[[:space:]])(\.|source|eval|export)[[:space:]]+.*\$\{?WEBHOOK_ENV_FILE|cat[[:space:]]+"?\$\{?WEBHOOK_ENV_FILE'
if [ "$(printf '%s\n' '. "$WEBHOOK_ENV_FILE"' 'eval "$(cat "$WEBHOOK_ENV_FILE")"' | grep -cE "$F5_IND")" -eq 2 ] \
   && [ "$(grep -vE '^[[:space:]]*#' "$BOOT" | grep -cE "$F5_IND")" -eq 0 ]; then
  ok "F5: no code line sources, evals or cats the WEBHOOK_ENV_FILE variable (the pattern matches both indirect spellings, the bootstrap has none)"
else
  no "F5: the bootstrap reads the webhook-deploy file through a variable indirection, or the indirection pattern is vacuous"
fi
rm -rf "$F5_D"

# (#13770, Guard 2) cloudflared PostQuantumStrict drop-in authoring (STAGE=cloudflared_pq),
# fail-closed STAGE=assert_baked checks, and JWT-scrubbed soleur-wait-ready timeout diagnostics.
PQ_D="$(mktemp -d "${TMPDIR:-/var/tmp}/soleur-pq-boot.XXXXXXXX")"

pq_gak_ln="$(awk '!/^[[:space:]]*#/ && /chmod 0755 \/usr\/local\/bin\/soleur-github-app-key-check/{print NR; exit}' "$BOOT")"
pq_stage_ln="$(awk '!/^[[:space:]]*#/ && /^STAGE=cloudflared_pq/{print NR; exit}' "$BOOT")"
pq_assert_ln="$(awk '!/^[[:space:]]*#/ && /^STAGE=assert_baked$/{print NR; exit}' "$BOOT")"
pq_ok_ln="$(awk '!/^[[:space:]]*#/ && /\/run\/soleur-hostscripts\.ok/{ln=NR} END{print ln}' "$BOOT")"
if [ -n "$pq_gak_ln" ] && [ -n "$pq_stage_ln" ] && [ -n "$pq_assert_ln" ] && [ -n "$pq_ok_ln" ] \
   && [ "$pq_gak_ln" -lt "$pq_stage_ln" ] && [ "$pq_stage_ln" -lt "$pq_assert_ln" ] && [ "$pq_assert_ln" -lt "$pq_ok_ln" ]; then
  ok "PQ-1: STAGE=cloudflared_pq sits after soleur-github-app-key-check and before STAGE=assert_baked < hostscripts.ok"
else
  no "PQ-1: STAGE=cloudflared_pq ordering invalid (gak=$pq_gak_ln pq=$pq_stage_ln assert=$pq_assert_ln ok=$pq_ok_ln)"
fi

# Extract STAGE=cloudflared_pq block (up to STAGE=assert_baked) and run in unprivileged /bin/sh sandbox.
PQ_BIN="$PQ_D/bin"
PQ_ETC="$PQ_D/etc/systemd/system/cloudflared.service.d"
mkdir -p "$PQ_BIN" "$PQ_D/etc/systemd/system"
cat > "$PQ_BIN/install" <<'INSTEOF'
#!/bin/sh
printf '%s\n' "$*" >> "$PQ_INSTALL_LOG"
dir="" mode=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -d) shift ;;
    -o|-g) shift 2 ;;
    -m) mode="$2"; shift 2 ;;
    *) dir="$1"; shift ;;
  esac
done
[ -n "$dir" ] && mkdir -p "$dir"
[ -n "$mode" ] && [ -n "$dir" ] && chmod "$mode" "$dir"
INSTEOF
cat > "$PQ_BIN/chown" <<'CHOWNEOF'
#!/bin/sh
printf '%s\n' "$*" >> "$PQ_CHOWN_LOG"
exit 0
CHOWNEOF
chmod 0755 "$PQ_BIN/install" "$PQ_BIN/chown"

PQ_STAGE_SH="$PQ_D/stage-pq.sh"
awk '/^STAGE=cloudflared_pq/{on=1} /^STAGE=assert_baked$/{on=0} on{print}' "$BOOT" \
  | sed "s|/etc/systemd/system/cloudflared.service.d|$PQ_ETC|g" > "$PQ_STAGE_SH"

PQ_INSTALL_LOG="$PQ_D/install.log"
PQ_CHOWN_LOG="$PQ_D/chown.log"
: > "$PQ_INSTALL_LOG"
: > "$PQ_CHOWN_LOG"
pq_rc=0
if [ -s "$PQ_STAGE_SH" ]; then
  PATH="$PQ_BIN:$PATH" PQ_INSTALL_LOG="$PQ_INSTALL_LOG" PQ_CHOWN_LOG="$PQ_CHOWN_LOG" /bin/sh -eu "$PQ_STAGE_SH" || pq_rc=$?
else
  pq_rc=99
fi
PQ_CONF="$PQ_ETC/10-post-quantum.conf"
PQ_EXPECTED="$(printf '[Service]\nEnvironment=TUNNEL_POST_QUANTUM=true\nTimeoutStartSec=60')"
if [ "$pq_rc" -eq 0 ] && [ ! -L "$PQ_CONF" ] && [ -f "$PQ_CONF" ] \
   && [ "$(stat -c %a "$PQ_CONF")" = "644" ] \
   && [ "$(cat "$PQ_CONF")" = "$PQ_EXPECTED" ] \
   && grep -qF -- '-d -o root -g root -m 0755' "$PQ_INSTALL_LOG" \
   && grep -qF -- 'root:root' "$PQ_CHOWN_LOG"; then
  ok "PQ-2: STAGE=cloudflared_pq atomically authors exact 0644 root:root 10-post-quantum.conf (TUNNEL_POST_QUANTUM=true + TimeoutStartSec=60)"
else
  no "PQ-2: STAGE=cloudflared_pq sandbox authoring failed (rc=$pq_rc body=$(cat "$PQ_CONF" 2>/dev/null || echo ABSENT))"
fi

pq_leftovers="$(find "$PQ_ETC" -maxdepth 1 -name '.10-post-quantum.conf.*' 2>/dev/null | wc -l || echo 99)"
if [ "$pq_rc" -eq 0 ] && [ "$pq_leftovers" -eq 0 ]; then
  ok "PQ-2b: STAGE=cloudflared_pq leaves zero temp files after atomic rename"
else
  no "PQ-2b: leftover temp files in $PQ_ETC (rc=$pq_rc count=$pq_leftovers)"
fi

# Symlink-safety in STAGE=cloudflared_pq: pre-planted file symlink AND dir symlink must fail closed.
mkdir -p "$PQ_ETC"
PQ_SYM_TARGET="$PQ_D/sym-target.txt"
printf 'UNTOUCHED\n' > "$PQ_SYM_TARGET"
rm -f "$PQ_CONF"
ln -s "$PQ_SYM_TARGET" "$PQ_CONF"
pq_sym_rc=0
if [ -s "$PQ_STAGE_SH" ]; then
  PATH="$PQ_BIN:$PATH" PQ_INSTALL_LOG="$PQ_INSTALL_LOG" PQ_CHOWN_LOG="$PQ_CHOWN_LOG" /bin/sh -eu "$PQ_STAGE_SH" 2>/dev/null || pq_sym_rc=$?
else
  pq_sym_rc=0
fi
if [ "$pq_sym_rc" -ne 0 ] && grep -qxF 'UNTOUCHED' "$PQ_SYM_TARGET"; then
  ok "PQ-3a: STAGE=cloudflared_pq fails closed on pre-planted file symlink without clobbering target"
else
  no "PQ-3a: STAGE=cloudflared_pq did not reject pre-planted file symlink (rc=$pq_sym_rc)"
fi

PQ_SYM_DIR_TARGET="$PQ_D/sym-dir-target"
mkdir -p "$PQ_SYM_DIR_TARGET"
rm -rf "$PQ_ETC"
ln -s "$PQ_SYM_DIR_TARGET" "$PQ_ETC"
pq_dir_sym_rc=0
if [ -s "$PQ_STAGE_SH" ]; then
  PATH="$PQ_BIN:$PATH" PQ_INSTALL_LOG="$PQ_INSTALL_LOG" PQ_CHOWN_LOG="$PQ_CHOWN_LOG" /bin/sh -eu "$PQ_STAGE_SH" 2>/dev/null || pq_dir_sym_rc=$?
else
  pq_dir_sym_rc=0
fi
if [ "$pq_dir_sym_rc" -ne 0 ] && [ ! -e "$PQ_SYM_DIR_TARGET/10-post-quantum.conf" ]; then
  ok "PQ-3b: STAGE=cloudflared_pq fails closed on pre-planted directory symlink (cloudflared.service.d)"
else
  no "PQ-3b: STAGE=cloudflared_pq did not reject directory symlink (rc=$pq_dir_sym_rc)"
fi
rm -f "$PQ_ETC"
PATH="$PQ_BIN:$PATH" PQ_INSTALL_LOG="$PQ_INSTALL_LOG" PQ_CHOWN_LOG="$PQ_CHOWN_LOG" /bin/sh -eu "$PQ_STAGE_SH" 2>/dev/null

# Extract STAGE=assert_baked cloudflared-10-post-quantum.conf check block strictly INSIDE STAGE=assert_baked..hostscripts.ok
PQ_ASSERT_SH="$PQ_D/assert-pq.sh"
awk '/^STAGE=assert_baked$/{in_ab=1} /\/run\/soleur-hostscripts\.ok/{in_ab=0} in_ab && /^FAILED_FILE=cloudflared-10-post-quantum\.conf$/{on=1} on && /^$/{exit} on{print}' "$BOOT" \
  | sed "s|/etc/systemd/system/cloudflared.service.d|$PQ_ETC|g" > "$PQ_ASSERT_SH"

pq_run_assert() {
  [ -s "$PQ_ASSERT_SH" ] || return 99
  /bin/sh -eu "$PQ_ASSERT_SH" 2>/dev/null
}

if pq_run_assert; then
  ok "PQ-4a: STAGE=assert_baked passes on valid 0644 drop-in"
else
  no "PQ-4a: STAGE=assert_baked failed on valid drop-in"
fi

# Mutant 1: missing file
rm -f "$PQ_CONF"
if ! pq_run_assert; then
  ok "PQ-4b: STAGE=assert_baked rejects missing 10-post-quantum.conf"
else
  no "PQ-4b: STAGE=assert_baked accepted missing drop-in"
fi

# Mutant 2: symlink file
printf '%s\n' "$PQ_EXPECTED" > "$PQ_SYM_TARGET"
chmod 0644 "$PQ_SYM_TARGET"
ln -s "$PQ_SYM_TARGET" "$PQ_CONF"
if ! pq_run_assert; then
  ok "PQ-4c: STAGE=assert_baked rejects symlink 10-post-quantum.conf"
else
  no "PQ-4c: STAGE=assert_baked accepted symlink drop-in"
fi
rm -f "$PQ_CONF"

# Mutant 3: world-writable mode 0666
printf '%s\n' "$PQ_EXPECTED" > "$PQ_CONF"
chmod 0666 "$PQ_CONF"
if ! pq_run_assert; then
  ok "PQ-4d: STAGE=assert_baked rejects mode 0666 drop-in"
else
  no "PQ-4d: STAGE=assert_baked accepted mode 0666 drop-in"
fi

# Mutant 4: missing [Service] header
printf 'Environment=TUNNEL_POST_QUANTUM=true\nTimeoutStartSec=60\n' > "$PQ_CONF"
chmod 0644 "$PQ_CONF"
if ! pq_run_assert; then
  ok "PQ-4e: STAGE=assert_baked rejects drop-in missing [Service] header"
else
  no "PQ-4e: STAGE=assert_baked accepted drop-in missing [Service]"
fi

# Mutant 5a: wrong value false
printf '[Service]\nEnvironment=TUNNEL_POST_QUANTUM=false\nTimeoutStartSec=60\n' > "$PQ_CONF"
chmod 0644 "$PQ_CONF"
if ! pq_run_assert; then
  ok "PQ-4f: STAGE=assert_baked rejects TUNNEL_POST_QUANTUM=false"
else
  no "PQ-4f: STAGE=assert_baked accepted TUNNEL_POST_QUANTUM=false"
fi

# Mutant 5b: commented-out decoy
printf '[Service]\n# Environment=TUNNEL_POST_QUANTUM=true\nTimeoutStartSec=60\n' > "$PQ_CONF"
chmod 0644 "$PQ_CONF"
if ! pq_run_assert; then
  ok "PQ-4g: STAGE=assert_baked rejects commented # Environment=TUNNEL_POST_QUANTUM=true decoy"
else
  no "PQ-4g: STAGE=assert_baked accepted commented decoy"
fi

# Mutant 5c: wrong section order (Environment before [Service]) or trailing override
printf 'Environment=TUNNEL_POST_QUANTUM=true\n[Service]\nTimeoutStartSec=60\n' > "$PQ_CONF"
chmod 0644 "$PQ_CONF"
if ! pq_run_assert; then
  ok "PQ-4h: STAGE=assert_baked rejects out-of-order [Service] section"
else
  no "PQ-4h: STAGE=assert_baked accepted out-of-order [Service] section"
fi

# Mutant 5d: second drop-in 20-override.conf present alongside valid 10-post-quantum.conf
printf '%s\n' "$PQ_EXPECTED" > "$PQ_CONF"
chmod 0644 "$PQ_CONF"
printf '[Service]\nEnvironment=TUNNEL_POST_QUANTUM=false\n' > "$PQ_ETC/20-override.conf"
if ! pq_run_assert; then
  ok "PQ-4i: STAGE=assert_baked rejects stray 20-override.conf drop-in"
else
  no "PQ-4i: STAGE=assert_baked accepted stray 20-override.conf drop-in"
fi
rm -f "$PQ_ETC/20-override.conf"

# Mutant 5e: directory symlink on cloudflared.service.d
mv "$PQ_ETC" "$PQ_D/real-cfpq"
ln -s "$PQ_D/real-cfpq" "$PQ_ETC"
if ! pq_run_assert; then
  ok "PQ-4j: STAGE=assert_baked rejects symlink cloudflared.service.d directory"
else
  no "PQ-4j: STAGE=assert_baked accepted symlink cloudflared.service.d directory"
fi
rm -f "$PQ_ETC"
mv "$PQ_D/real-cfpq" "$PQ_ETC"

# PQ-5: soleur-wait-ready service timeout captures redacted journalctl + systemctl show (unit state LAST so tail -c 180 preserves it) BEFORE fatal emit, using strict-argv fakes.
PQ_WR="$PQ_D/soleur-wait-ready"
awk '/^cat > \/usr\/local\/bin\/soleur-wait-ready/{on=1; next} /^WAITEOF$/{on=0} on{print}' "$BOOT" > "$PQ_WR"
chmod 0755 "$PQ_WR"
PQ_WR_BIN="$PQ_D/wr-bin"
PQ_DETAIL_DIR="$PQ_D/detail"
PQ_REFUSE_LOG="$PQ_D/refuse.log"
mkdir -p "$PQ_WR_BIN" "$PQ_DETAIL_DIR"
: > "$PQ_REFUSE_LOG"
cat > "$PQ_WR_BIN/systemctl" <<'SYSEOF'
#!/bin/sh
printf '%s\n' "$*" >> "$PQ_SYS_LOG"
if [ "$*" = "is-active --quiet cloudflared" ]; then
  exit 3
elif [ "$*" = "show -p ActiveState,SubState,Result,ExecMainStatus cloudflared" ]; then
  printf 'ActiveState=activating\nSubState=auto-restart\nResult=exit-code\nExecMainStatus=1\n'
  exit 0
else
  printf 'REFUSED systemctl: %s\n' "$*" >> "$PQ_REFUSE_LOG"
  exit 64
fi
SYSEOF
cat > "$PQ_WR_BIN/journalctl" <<'JRNEOF'
#!/bin/sh
if [ "$*" != "-u cloudflared -n 5 --no-pager -o cat" ]; then
  printf 'REFUSED journalctl: %s\n' "$*" >> "$PQ_REFUSE_LOG"
  exit 64
fi
printf 'Starting cloudflared --token="eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJhIjoiYiJ9.eq_sig_123"\n'
printf 'ENV TUNNEL_TOKEN="tok_raw_secret_value_999" {"a":"acct","t":"tid","s":"c2VjcmV0K2Jhc2U2NC9wYWQ="}\n'
printf 'BareJWT eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.bare+sig/val=\n'
printf 'ERR Failed to establish QUIC PQ handshake with edge (padded diagnostic line 1234567890123456789012345678901234567890)\n'
exit 0
JRNEOF
cat > "$PQ_WR_BIN/sleep" <<'SLPEOF'
#!/bin/sh
exit 0
SLPEOF
cat > "$PQ_WR_BIN/soleur-boot-emit" <<'EMITEOF'
#!/bin/sh
printf '%s\n' "$*" > "$PQ_EMIT_ARGS"
if [ -s "$SOLEUR_STAGE_DETAIL_DIR/$1" ]; then
  printf 'PRESENT\n' > "$PQ_EMIT_PRE_DETAIL"
else
  printf 'MISSING\n' > "$PQ_EMIT_PRE_DETAIL"
fi
exit 0
EMITEOF
chmod 0755 "$PQ_WR_BIN/systemctl" "$PQ_WR_BIN/journalctl" "$PQ_WR_BIN/sleep" "$PQ_WR_BIN/soleur-boot-emit"

PQ_SYS_LOG="$PQ_D/sys.log"
PQ_EMIT_ARGS="$PQ_D/emit.args"
PQ_EMIT_PRE_DETAIL="$PQ_D/emit.pre_detail"
: > "$PQ_SYS_LOG"
: > "$PQ_EMIT_ARGS"
: > "$PQ_EMIT_PRE_DETAIL"
wr_rc=0
PATH="$PQ_WR_BIN:$PATH" SOLEUR_STAGE_DETAIL_DIR="$PQ_DETAIL_DIR" PQ_SYS_LOG="$PQ_SYS_LOG" \
  PQ_EMIT_ARGS="$PQ_EMIT_ARGS" PQ_EMIT_PRE_DETAIL="$PQ_EMIT_PRE_DETAIL" PQ_REFUSE_LOG="$PQ_REFUSE_LOG" \
  /bin/sh "$PQ_WR" service cloudflared cloudflared_ready || wr_rc=$?
PQ_DET_FILE="$PQ_DETAIL_DIR/cloudflared_ready"
PQ_TAIL180="$(tail -c 180 "$PQ_DET_FILE" 2>/dev/null || true)"
if [ "$wr_rc" -eq 1 ] && [ ! -s "$PQ_REFUSE_LOG" ] \
   && grep -qxF 'cloudflared_ready fatal' "$PQ_EMIT_ARGS" \
   && grep -qxF 'PRESENT' "$PQ_EMIT_PRE_DETAIL" \
   && grep -qF 'ActiveState=activating' <<<"$PQ_TAIL180" \
   && grep -qF 'ExecMainStatus=1' <<<"$PQ_TAIL180" \
   && grep -qF 'QUIC PQ handshake' "$PQ_DET_FILE"; then
  ok "PQ-5a: soleur-wait-ready writes detail BEFORE fatal emit with strict argv and unit state surviving tail -c 180"
else
  no "PQ-5a: soleur-wait-ready detail/ordering failed (rc=$wr_rc refuse=$(cat "$PQ_REFUSE_LOG") pre=$(cat "$PQ_EMIT_PRE_DETAIL") tail180=$PQ_TAIL180)"
fi

if [ -s "$PQ_DET_FILE" ] \
   && [ "$(stat -c %a "$PQ_DETAIL_DIR")" = "700" ] \
   && [ "$(stat -c %a "$PQ_DET_FILE")" = "600" ] \
   && ! grep -qF 'eyJhbGci' "$PQ_DET_FILE" \
   && ! grep -qF 'eq_sig_123' "$PQ_DET_FILE" \
   && ! grep -qF 'tok_raw_secret_value_999' "$PQ_DET_FILE" \
   && ! grep -qF 'c2VjcmV0K2Jhc2U2NC9wYWQ=' "$PQ_DET_FILE" \
   && ! grep -qF 'bare+sig/val=' "$PQ_DET_FILE" \
   && grep -qF -- '--token REDACTED' "$PQ_DET_FILE" \
   && grep -qF 'TUNNEL_TOKEN=REDACTED' "$PQ_DET_FILE" \
   && grep -qF '"s":"REDACTED"' "$PQ_DET_FILE" \
   && grep -qF 'REDACTED_JWT' "$PQ_DET_FILE"; then
  ok "PQ-5b: soleur-wait-ready writes 0700/0600 detail and scrubs quoted --token=, TUNNEL_TOKEN=, JSON secret s, and bare Base64 JWTs"
else
  no "PQ-5b: soleur-wait-ready perms or redaction failed (dmode=$(stat -c %a "$PQ_DETAIL_DIR" 2>/dev/null) fmode=$(stat -c %a "$PQ_DET_FILE" 2>/dev/null) det=$(cat "$PQ_DET_FILE" 2>/dev/null || echo ABSENT))"
fi

# PQ-5c: Directly exercise extracted soleur-boot-emit central BRE redactor on quoted --token, TUNNEL_TOKEN, JSON "s", and Base64 JWTs
PQ_BE="$PQ_D/soleur-boot-emit"
awk '/^cat > \/usr\/local\/bin\/soleur-boot-emit/{on=1; next} /^EMITEOF$/{on=0} on{print}' "$BOOT" \
  | sed -e 's|@@SOLEUR_SENTRY_DSN@@|https://pub@o1.ingest.de.sentry.io/1|' -e 's|@@SOLEUR_HOST_NAME@@|soleur-web-3|' > "$PQ_BE"
chmod 0755 "$PQ_BE"
PQ_BE_BIN="$PQ_D/be-bin"
PQ_BE_DET="$PQ_D/be-detail"
PQ_BE_BODY="$PQ_D/be-body.json"
mkdir -p "$PQ_BE_BIN" "$PQ_BE_DET"
cat > "$PQ_BE_BIN/curl" <<'CURLEOF'
#!/bin/sh
while [ "$#" -gt 0 ]; do
  if [ "$1" = "-d" ]; then printf '%s' "$2" > "$PQ_BE_BODY"; shift 2; else shift; fi
done
exit 0
CURLEOF
chmod 0755 "$PQ_BE_BIN/curl"
printf 'run --token="tok_quoted_1" TUNNEL_TOKEN="tt_quoted_2" {"s":"c2VjcmV0K2Jhc2U2NC8="} eyJhbGciOiJIUzI1NiJ9.eyJhIjoiYiJ9.sig+val/pad=\n' > "$PQ_BE_DET/cloudflared_ready"
PATH="$PQ_BE_BIN:$PATH" SOLEUR_STAGE_DETAIL_DIR="$PQ_BE_DET" PQ_BE_BODY="$PQ_BE_BODY" /bin/sh "$PQ_BE" cloudflared_ready fatal
if [ -s "$PQ_BE_BODY" ] \
   && ! grep -qF 'tok_quoted_1' "$PQ_BE_BODY" \
   && ! grep -qF 'tt_quoted_2' "$PQ_BE_BODY" \
   && ! grep -qF 'c2VjcmV0K2Jhc2U2NC8=' "$PQ_BE_BODY" \
   && ! grep -qF 'sig+val/pad=' "$PQ_BE_BODY" \
   && grep -qF -- '--token REDACTED' "$PQ_BE_BODY" \
   && grep -qF 'TUNNEL_TOKEN=REDACTED' "$PQ_BE_BODY" \
   && grep -qF 'REDACTED_JWT' "$PQ_BE_BODY"; then
  ok "PQ-5c: extracted soleur-boot-emit central BRE redactor scrubs quoted --token, TUNNEL_TOKEN, JSON secret s, and Base64 JWTs"
else
  no "PQ-5c: soleur-boot-emit central BRE redactor leaked or failed (body=$(cat "$PQ_BE_BODY" 2>/dev/null || echo ABSENT))"
fi

rm -rf "$PQ_D"

# ADR-193 floor at the MEASURED green count (187 after #13770 PQ Guard 2 hardened rows; 164 after the #12866 review AC8e rows and W-matrix; 138 after #12866 bastion rows; 124 after #9639 F5; 113 on 2026-09-11, #7946 review): a lower bound,
# so adding rows never trips it, and a gutted suite (a deleted block, an extraction that
# matched nothing and skipped every row inside its `if`) cannot report 0 failed over nothing.
# Reported with printf + exit 1 DIRECTLY, never through ok()/no() -- the floor polices those.
MIN_ASSERTIONS=187
if (( pass + fail < MIN_ASSERTIONS )); then
  printf '[FATAL] only %d assertions ran; floor is %d -- the suite was gutted\n' "$((pass + fail))" "$MIN_ASSERTIONS" >&2
  exit 1
fi
echo "=== soleur-host-bootstrap-observability: $pass passed, $fail failed ==="
[ "$fail" -eq 0 ]
