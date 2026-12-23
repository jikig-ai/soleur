#!/usr/bin/env bash
#
# (#7025) Drift-guards for the rung-2 rehearsal route.
#
# WHAT THIS PROTECTS. The rehearsal boots the real git-data cloud-init on a throwaway host so
# the FIRST real boot of that template is not the production host holding every connected
# user's source code. Its safety rests on a small number of properties that are individually
# cheap to break and collectively catastrophic to lose:
#
#   1. The rehearsal root references NO production git-data address. `-target` is TRANSITIVE
#      ON DEPENDENCIES, so a single reference could drag hcloud_server.git_data into a
#      rehearsal apply's plan closure — birthing production from a workflow whose approval
#      prompt said "rehearsal".
#   2. The workflow cannot commit its own evidence. A route that writes its own
#      gate-releasing file converts a two-human-gate birth into a one-dispatch birth.
#   3. The dry-run default. `dry_run: false` as a default makes "just check the plan" spend a
#      real host.
#   4. The concurrency literal. GitHub does not error on divergent group strings — they
#      silently fail to serialize — so a rehearsal and a birth would race the same R2 state
#      object, which has no lock (`use_lockfile = false`; R2 lacks conditional writes).
#   5. The rehearsal name prefix's TRAILING HYPHEN. `soleur-git-data` is a prefix of
#      `soleur-git-data-rehearsal-<id>`, so a match written without it reports the PRODUCTION
#      host as a leaked rehearsal — and the remedy an operator reaches for on that report is
#      a destroy.
#
# EVERY ASSERTION OVER HCL OR YAML STRIPS COMMENTS FIRST. This route's rationale legitimately
# NAMES the production addresses it must not reference (explaining why it does not reference
# them), and a bare grep would refuse the files for the sentences that make them reviewable.
# That is cq-assert-anchor-not-bare-token, and it is not hypothetical here: the four
# prod-address strings in rung2-rehearsal/*.tf are all prose.
#
# Presence under apps/web-platform/infra/ IS registration — derived and run by run-registered-suites.sh (#8736).
# from that workflow by run-registered-suites.sh, whose extraction character class excludes
# `/`, which is why this file is at the infra root and NOT inside rung2-rehearsal/. Nested,
# it would be silently underived AND exempt from the orphan report: invisible twice.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${DIR}/../../.." && pwd)"
REH="${DIR}/rung2-rehearsal"
MOD="${DIR}/modules/git-data-userdata"
WF="${ROOT}/.github/workflows/git-data-rung2-rehearsal.yml"
APPLY_WF="${ROOT}/.github/workflows/apply-web-platform-infra.yml"
DRIFT_WF="${ROOT}/.github/workflows/scheduled-terraform-drift.yml"
GATE="${ROOT}/tests/scripts/lib/git-data-birth-readiness-gate.sh"

passes=0
fails=0
# THE INDEPENDENT CASE COUNTER (ADR-193 #2). Incremented AT THE CALL SITE — never inside
# pass()/fail(), and never inside `$( )` (a subshell discards it). The floor below used to
# read `_ran=$((passes + fails))`, a total DERIVED from the verdicts: it moved WITH the
# verdict, so a neutered fail() dropped the row and its count together and both the floor and
# the conservation identity held under the exact fault they exist to catch. `cases` moves
# whether or not the verdict is recorded, which is the entire difference between a check that
# can see a discarded verdict and one that cannot.
#
# Placement rule, uniform across this file: one increment per VERDICT. Statement-position
# calls carry it inline (`cases=$((cases + 1)); pass "…"`); the `cond \ && pass … \ || fail …`
# compounds carry ONE hoisted increment on the line above, because exactly one of the two arms
# can run. Branches that record no verdict (the bare `if …; then fail …; fi` guards) carry it
# only on the branch that does.
cases=0
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL %s\n' "$1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; return 0; }

printf '\n=== git-data-rung2-rehearsal ===\n\n'

for f in "$WF" "$APPLY_WF" "$DRIFT_WF" "$GATE" "$MOD/main.tf"; do
  [[ -f "$f" ]] || { cases=$((cases + 1)); fail "required file missing: $f"; }
done
[[ -d "$REH" ]] || { cases=$((cases + 1)); fail "rehearsal root missing: $REH"; printf '\n=== git-data-rung2-rehearsal: %d passed, %d failed ===\n\n' "$passes" "$fails"; exit 1; }

# Comment-stripped HCL for every content assertion below.
REH_CODE="$(mktemp -t gdr2code.XXXXXXXX)" || exit 2
trap 'rm -f "$REH_CODE" "${DRIFT_CODE:-}"' EXIT
sed 's/^[[:space:]]*#.*$//' "$REH"/*.tf > "$REH_CODE"

# ── 1. ROOT PURITY ─────────────────────────────────────────────────────────────────
#
# THE ALLOWLIST COVERS DECLARATIONS; `data`/`import`/`moved` REACH PRODUCTION WITHOUT ONE.
# Measured (#7066 review): appending
#   data "doppler_secrets" "prod_git_data" { project = "soleur"  config = "prd_git_data" }
# to rehearsal.tf left this suite 39/0 green while pulling production's GIT_DATA_LUKS_KEY
# into the rehearsal tfstate. `data` blocks resolve cross-root; managed `resource` references
# do not, which is why this is the live half. `import`/`moved` adopt production state into
# this root and carry no address the allowlist can score, so they are refused outright.
_adopt=$(grep -cE '^[[:space:]]*(import|moved)[[:space:]]*\{' "$REH_CODE" || true)
if [[ "$_adopt" -eq 0 ]]; then
  cases=$((cases + 1)); pass "the rehearsal root declares no import/moved block (it cannot adopt production state)"
else
  cases=$((cases + 1)); fail "the rehearsal root declares ${_adopt} import/moved block(s)" \
    "these adopt existing state into this root and are invisible to the address allowlist"
fi
# NO `\b` AFTER `git_data`. In an ERE `\b` is a word BOUNDARY and `_` is a word
# character, so `git_data\b` does not match `git_data_luks` — the production LUKS volume,
# which lines 87-89 of rehearsal.tf specifically name as an address this guard must catch.
# Dropping the anchor is safe here because every legitimate address in this root is
# `rehearsal`-scoped, so there is nothing beginning `git_data` that belongs.
n_prod=$(grep -cE 'hcloud_(server|volume|firewall)\.git_data|terraform_remote_state' "$REH_CODE" || true)
if [[ "$n_prod" -eq 0 ]]; then
  cases=$((cases + 1)); pass "the rehearsal root references NO production git-data address (comments stripped)"
else
  cases=$((cases + 1)); fail "the rehearsal root references ${n_prod} production git-data address(es)/remote state" \
    "$(grep -nE 'hcloud_(server|volume|firewall)\.git_data\b|terraform_remote_state' "$REH_CODE" | head -5)"
fi

# VERIFY-THE-VERIFIER. Without this, arm 1 is satisfied by a stripper that ate the whole
# file. Inject a violating line into a copy and require the same predicate to flip.
_mut="$(mktemp -t gdr2mut.XXXXXXXX)" || exit 2
{ cat "$REH_CODE"; printf 'volume_id = hcloud_volume.git_data.id\n'; } > "$_mut"
if [[ "$(grep -cE 'hcloud_(server|volume|firewall)\.git_data\b|terraform_remote_state' "$_mut" || true)" -ne 0 ]]; then
  cases=$((cases + 1)); pass "the purity predicate CAN fail (a synthetic prod reference is detected)"
else
  cases=$((cases + 1)); fail "the purity predicate is vacuous — a synthetic prod reference was not detected"
fi
rm -f "$_mut"

# THE ALLOWLIST FORM, not a deny-grep. A deny list enumerates the prod addresses someone
# thought of; the allowlist refuses anything that is not demonstrably rehearsal-scoped, which
# is the closed form. (The plan's original `grep -c … == 0` AC was BOTH false-failing on
# comments and blind to hcloud_volume.git_data_luks, doppler_service_token.git_data and five
# more — a deny list that had already missed seven addresses when it was written.)
_bad_addr=""
while IFS= read -r addr; do
  [[ -z "$addr" ]] && continue
  case "$addr" in
    rehearsal|rehearsal_*) ;;
    *) _bad_addr="${_bad_addr} ${addr}" ;;
  esac
done < <(grep -oE '^[[:space:]]*(resource|data)[[:space:]]+"(hcloud|doppler)_[a-z_]+"[[:space:]]+"[a-z0-9_]+"' "$REH_CODE" \
         | sed -E 's/.*" *"([a-z0-9_]+)"$/\1/')
if [[ -z "$_bad_addr" ]]; then
  cases=$((cases + 1)); pass "every hcloud_*/doppler_* address in the rehearsal root is rehearsal-scoped"
else
  cases=$((cases + 1)); fail "non-rehearsal-scoped address(es) in the rehearsal root:${_bad_addr}"
fi

_n_addr=$(grep -cE '^resource "(hcloud|doppler)_[a-z_]+" "[a-z0-9_]+"' "$REH_CODE" || true)
# A FLOOR, so it reports directly (ADR-193 #1) rather than through fail(): its whole job is to
# notice that the enumeration above went empty, and a detector routed through the verdict
# helper is silenced by the same fault that silences the rows.
if [[ "$_n_addr" -lt 10 ]]; then
  printf '\n[FATAL] anti-vacuity floor: only %s hcloud_*/doppler_* resource(s) found in the rehearsal root, expected >= 10.\n' "$_n_addr" >&2
  printf '  The extraction drifted; an empty enumeration passes the address-allowlist arm above trivially.\n' >&2
  exit 1
fi
cases=$((cases + 1)); pass "the address enumeration is non-vacuous (${_n_addr} hcloud_*/doppler_* resources)"

# ── 2. A DISTINCT STATE KEY — the control, not a guard ─────────────────────────────
reh_key="$(grep -oE '^[[:space:]]*key[[:space:]]*=[[:space:]]*"[^"]+"' "$REH_CODE" | sed -n '1p' | sed 's/.*"\([^"]*\)"$/\1/')"
par_key="$(sed 's/^[[:space:]]*#.*$//' "$DIR/main.tf" | grep -oE '^[[:space:]]*key[[:space:]]*=[[:space:]]*"[^"]+"' | sed -n '1p' | sed 's/.*"\([^"]*\)"$/\1/')"
if [[ -n "$reh_key" && -n "$par_key" && "$reh_key" != "$par_key" ]]; then
  cases=$((cases + 1)); pass "the rehearsal backend key (${reh_key}) is DISTINCT from the parent root's (${par_key})"
else
  cases=$((cases + 1)); fail "the rehearsal and parent roots share a backend key, or one could not be extracted" \
    "rehearsal='${reh_key}' parent='${par_key}'"
fi

# ── 3. NO NETWORK ATTACHMENT (R2) ──────────────────────────────────────────────────
# Dropping the private-net attachment removes the leak vector structurally rather than
# guarding it. hcloud_firewall.git_data's own comment records that the firewall never covered
# the private surface anyway ("open by network membership"), so re-adding an attachment
# behind a deny-all firewall would restore the vector while looking like a control.
if ! grep -qE '^[[:space:]]*resource "hcloud_server_network"' "$REH_CODE"; then
  cases=$((cases + 1)); pass "the rehearsal root attaches to NO private network (R2)"
else
  cases=$((cases + 1)); fail "the rehearsal root declares hcloud_server_network — the prod private net is reachable from a rehearsal host"
fi

# ── 4. NO ignore_changes ANYWHERE ──────────────────────────────────────────────────
# The host is cattle by construction. Suppressing user_data drift in particular would let a
# rehearsal re-report a stale boot as a fresh one.
if ! grep -qE 'ignore_changes' "$REH_CODE"; then
  cases=$((cases + 1)); pass "the rehearsal root suppresses no drift (no ignore_changes)"
else
  cases=$((cases + 1)); fail "the rehearsal root carries ignore_changes — a stale boot could re-report as fresh"
fi

# ── 5. BOTH ROOTS CALL THE ONE MODULE ──────────────────────────────────────────────
# This is what makes the evidence meaningful: the bytes that boot on the rehearsal host are
# the same template and the same nine payloads the rung-2 gate hashes. If either root stopped
# calling the module, the hash would attest a render that root does not produce.
if grep -qE 'source[[:space:]]*=[[:space:]]*"\.\./modules/git-data-userdata"' "$REH_CODE"; then
  cases=$((cases + 1)); pass "the rehearsal root renders through the SHARED module"
else
  cases=$((cases + 1)); fail "the rehearsal root does not call ../modules/git-data-userdata — it would attest a render it does not produce"
fi
# Herestring, not a pipe: under pipefail an early match makes `sed | grep -q` return the
# producer's SIGPIPE rather than grep's success once the body passes 64 KiB (#6649).
_git_data_code="$(sed 's/^[[:space:]]*#.*$//' "$DIR/git-data.tf")"
if grep -qE 'source[[:space:]]*=[[:space:]]*"\./modules/git-data-userdata"' <<<"$_git_data_code"; then
  cases=$((cases + 1)); pass "the production root renders through the SAME shared module"
else
  cases=$((cases + 1)); fail "git-data.tf does not call ./modules/git-data-userdata"
fi

# ── 6. THE DIVERGENCE SET THE REHEARSAL PASSES IS THE SET THE GATE PERMITS ──────────
#
# The gate refuses any declared divergence outside its identity-only allowlist. The rehearsal
# root is what actually diverges. If the root diverged on a var the gate refuses, a perfect
# rehearsal would produce evidence that cannot release — a real host spent for nothing.
# shellcheck source=/dev/null
source "$GATE"
_module_block="$(awk '/^module "git_data_userdata"/{i=1} i{print} i&&/^}/{exit}' "$REH_CODE")"
# The vars the rehearsal binds to something OTHER than a var./literal shared with prod are
# the ones that diverge. Read them by shape from the block's own assignments.
_declared_div=""
while IFS= read -r k; do
  [[ -z "$k" ]] && continue
  case " $GIT_DATA_RUNG2_DIVERGENCE_ALLOWLIST " in
    *" $k "*) _declared_div="${_declared_div} ${k}" ;;
  esac
done < <(printf '%s\n' "$_module_block" | grep -oE '^[[:space:]]+[a-z_]+[[:space:]]*=' | tr -d ' =')
if [[ -n "$_declared_div" ]]; then
  cases=$((cases + 1)); pass "the rehearsal binds$(printf '%s' "$_declared_div") — all on the gate's divergence allowlist"
else
  cases=$((cases + 1)); fail "no allowlisted divergence var found in the rehearsal's module block — the extraction drifted"
fi

# The MUST-MATCH set is the sharp one: these change WHAT the host does, not WHICH host it is.
# `git_data_server_type` heads the list because the module derives the Doppler download arch
# AND its checksum from it (#7025 R7) — a divergence there rehearses a different boot-brick
# surface than production has (#6570).
#
# doppler_arch/doppler_sha256 are deliberately ABSENT: R7 removed them from the module's
# variable surface entirely, so pinning them here would assert that two names which can no
# longer exist are not on an allowlist — two arms that pass and can never meaningfully fail.
# 7d pins their absence structurally; this loop pins the inputs that DO exist.
for _pin in git_data_server_type sentry_dsn betterstack_ingest_url; do
  case " $GIT_DATA_RUNG2_DIVERGENCE_ALLOWLIST " in
    *" $_pin "*) cases=$((cases + 1)); fail "${_pin} is on the divergence allowlist — it changes WHAT the host does, not WHICH host it is" ;;
    *) cases=$((cases + 1)); pass "${_pin} is NOT permitted to diverge" ;;
  esac
done

# (#7226, ADR-237) THE SSH HOST KEY IS AN IDENTITY DIVERGENCE, AND THE REHEARSAL MINTS ITS OWN.
# The pair names WHICH host identity boots, never WHAT boots, so it sits on the allowlist; and
# the rehearsal must bind a key minted in ITS root — never production's, which would put a second
# copy of the key every pinned consumer trusts on a throwaway host. Both halves from ONE key.
for _hk in host_ssh_ed25519_private_key host_ssh_ed25519_public_key; do
  case " $GIT_DATA_RUNG2_DIVERGENCE_ALLOWLIST " in
    *" $_hk "*) cases=$((cases + 1)); pass "${_hk} is a declarable (identity) divergence" ;;
    *) cases=$((cases + 1)); fail "${_hk} is missing from the divergence allowlist — every rehearsal diverges on it by construction" ;;
  esac
done
if printf '%s\n' "$_module_block" | grep -cE '^[[:space:]]+host_ssh_ed25519_private_key[[:space:]]*=[[:space:]]*tls_private_key\.rehearsal_host_ssh\.private_key_openssh[[:space:]]*$' >/dev/null \
   && printf '%s\n' "$_module_block" | grep -cE '^[[:space:]]+host_ssh_ed25519_public_key[[:space:]]*=[[:space:]]*trimspace\(tls_private_key\.rehearsal_host_ssh\.public_key_openssh\)[[:space:]]*$' >/dev/null \
   && grep -qE '^resource "tls_private_key" "rehearsal_host_ssh"' "$REH_CODE"; then
  cases=$((cases + 1)); pass "the rehearsal mints its own SSH host key and binds both halves from it"
else
  cases=$((cases + 1)); fail "the rehearsal does not bind a host key minted in its own root (tls_private_key.rehearsal_host_ssh, private_key_openssh + trimspace(public_key_openssh))"
fi

# VARS WHOSE VALUE-PARITY IS PROVEN BELOW, accumulated BY THE PASSING ARM rather than
# declared. 7c compares the two roots' module bindings as TEXT, and two separate Terraform
# roots cannot reach a shared value by the same expression — the rehearsal reads `var.X`
# where production reads `local.Y`. Those are expression divergences that are not value
# divergences, and the arms below are what establish the difference. Granting the exemption
# from the proof (not from a literal) keeps it fail-closed: if arm 7 fails, betterstack is
# NOT exempt and 7c fails too, rather than one arm quietly excusing the other.
_value_proven=""

# ── 7. THE BETTER STACK INGEST URL IS THE PRODUCTION ONE ───────────────────────────
#
# A SECOND COPY of a literal, so it is guarded rather than trusted. Both sides extracted BY
# SHAPE from their own file: a hardcoded expectation here would pass while prod moved.
#
# (#7772) THE PROD SIDE MOVED FILES, AND THAT IS WHY THIS ARM IS BY-SHAPE ON BOTH SIDES.
# git-data has its own Better Stack source since item 1, so production's literal is
# `local.git_data_betterstack_ingest_url` in git-data.tf, NOT
# `local.betterstack_logs_ingest_url` in zot-registry.tf. That older local still EXISTS and
# still serves the four non-git-data consumers, so an arm left aimed at zot-registry.tf would
# keep extracting a real, well-formed URL and keep passing -- while comparing the wrong pair.
# A green arm over the wrong operand is the failure mode here, not a red one.
reh_ingest="$(sed 's/^[[:space:]]*#.*$//' "$REH/variables.tf" \
  | awk '/^variable "betterstack_ingest_url"/{i=1} i&&/^[[:space:]]*default[[:space:]]*=/{print;exit} i&&/^}/{exit}' \
  | sed 's/.*"\([^"]*\)".*/\1/')"
prod_ingest="$(sed 's/^[[:space:]]*#.*$//' "$DIR/git-data.tf" \
  | grep -oE 'git_data_betterstack_ingest_url[[:space:]]*=[[:space:]]*"[^"]+"' | sed -n '1p' \
  | sed 's/.*"\([^"]*\)"$/\1/')"
if [[ -n "$reh_ingest" && -n "$prod_ingest" && "$reh_ingest" == "$prod_ingest" ]]; then
  _value_proven="${_value_proven} betterstack_ingest_url"
  cases=$((cases + 1)); pass "the rehearsal's betterstack_ingest_url default matches production's literal"
else
  cases=$((cases + 1)); fail "betterstack ingest URL DRIFTED between the rehearsal default and prod's local" \
    "rehearsal='${reh_ingest}' prod='${prod_ingest}'"
fi

# ── 7b. MUST-MATCH DEFAULTS ARE COMPARED, NOT JUST DESCRIBED ───────────────────────
#
# Caught in review: `location` carried the description "MUST match prod's" and shipped as
# `fsn1` against production's `hel1`. Nothing compared them, so the rehearsal would have booted
# in the wrong datacenter and the evidence would have been silent about it. A description is
# not a guard.
#
# Both sides extracted BY SHAPE from their own variables.tf — a hardcoded expectation here
# would pass while production moved.
# COMMENTS STRIPPED, BLOCK HEADER ANCHORED, and the value taken from the ASSIGNMENT rather
# than from `$NF`. All three were live defects in the first version of this helper:
#
#   default = "fsn1" # must equal production hel1
#
# made `$NF` (after `gsub(/[",]/,"")`) evaluate to `hel1` — the comment's last word — so the
# guard reported "match production byte-for-byte" while the rehearsal was pinned to fsn1.
# Measured: 35/0 green with the divergence live. That is the exact defect this arm was added
# to catch, re-enabled by the single most likely accompanying edit (documenting the intended
# value). `index($0,v)` was also unanchored, so `variable "location_extra"` would match.
_var_default() {  # $1=file $2=variable name
  sed 's/[[:space:]]#.*$//' "$1" \
    | awk -v v="^variable \"$2\" \\{" '
        $0 ~ v {i=1; next}
        i && /^[[:space:]]*default[[:space:]]*=/{
          sub(/^[^=]*=[[:space:]]*/, ""); gsub(/[",[:space:]]/, ""); print; exit
        }
        i && /^}/{exit}'
}
_mm_drift=""; _mm_checked=0
for _v in location git_data_server_type; do
  _rv="$(_var_default "$REH/variables.tf" "$_v")"
  _pv="$(_var_default "$DIR/variables.tf" "$_v")"
  [[ -z "$_rv" || -z "$_pv" ]] && continue
  _mm_checked=$((_mm_checked + 1))
  [[ "$_rv" != "$_pv" ]] && _mm_drift="${_mm_drift} ${_v}(rehearsal=${_rv},prod=${_pv})"
done
# EXTRACTION FLOOR, reported directly (ADR-193 #1) — it exists to notice that the comparison
# below has nothing to compare, which is exactly the state a fail()-routed detector cannot
# witness once fail() is the thing that broke.
if [[ "$_mm_checked" -lt 2 ]]; then
  printf '\n[FATAL] anti-vacuity floor: MUST-MATCH default extraction found only %s of 2 variables.\n' "$_mm_checked" >&2
  printf '  The awk extraction drifted; an empty comparison is vacuous.\n' >&2
  exit 1
fi
if [[ -z "$_mm_drift" ]]; then
  # DELIBERATELY NOT added to _value_proven. This arm compares variables.tf DEFAULTS; 7c
  # compares module BINDINGS. Granting a binding-level exemption on the strength of a
  # default-level proof is a category error, and `git_data_server_type` became a module
  # binding in this very change — so adding it here (which an earlier revision did, for
  # "consistency") put the one var that selects the download arch into 7c's exemption shadow.
  cases=$((cases + 1)); pass "location and git_data_server_type defaults match production byte-for-byte"
else
  cases=$((cases + 1)); fail "a MUST-MATCH default DIVERGED from production:${_mm_drift}" \
    "the rehearsal would boot on different hardware/DC than the host it attests for"
fi

# sentry_dsn IS COMPARED TOO. It is the fourth MUST-MATCH member and, until this arm, the one
# nothing checked: 7c sees `var.sentry_dsn` on both sides and calls that agreement, while a
# `default` on the rehearsal root's variable would silently point the fatal channel — the very
# channel the rehearsal exists to prove — at a different Sentry project. Both roots must leave
# it defaulted to the same value (prod's is ""), so the workflow's injected var is the only
# source. The suite header's own thesis applies: a description is not a guard.
_reh_dsn="$(_var_default "$REH/variables.tf" sentry_dsn)"
_prod_dsn="$(_var_default "$DIR/variables.tf" sentry_dsn)"
if [[ "$_reh_dsn" == "$_prod_dsn" ]]; then
  cases=$((cases + 1)); pass "sentry_dsn defaults agree between the two roots (the fatal channel cannot be silently re-pointed)"
else
  cases=$((cases + 1)); fail "the rehearsal's sentry_dsn default DIVERGED from production's" \
    "rehearsal='${_reh_dsn}' prod='${_prod_dsn}' — the rehearsal would prove a fatal channel production does not use"
fi

# ── 7c. THE DECLARED DIVERGENCE SET MATCHES WHAT ACTUALLY DIVERGES ─────────────────
#
# THE TAUTOLOGY, THIRD ATTEMPT. R6 refuses declared-divergence outside an identity-only
# allowlist. That is only meaningful if the DECLARED set tracks reality: the capture script
# originally echoed the allowlist back (allowlist ⊆ allowlist), the fix moved the literal
# into the workflow, and the workflow literal was then set byte-identical to the whole
# allowlist — so the tautology moved rather than closed. Measured both times.
#
# This arm DERIVES the divergence set: for every var the two roots' module blocks both
# bind, compare the bound expressions; the vars whose expressions differ ARE the
# divergence. Then assert the workflow's declared set equals it. A new divergence on a
# non-identity var (sentry_dsn, git_data_server_type) now changes the derived set, this arm
# fails, and the author must declare it — at which point R6 refuses it. The loop is closed by
# comparison against the artifacts, not by a literal anyone can edit to agree with itself.
#
# TWO KEYS ARE EXCLUDED, and neither exclusion is a hole — each is pinned harder elsewhere,
# which is the only reason it may be dropped here:
#
#   source — a module META-ARGUMENT, not a templatefile argument. The divergence set records
#     which ARGUMENTS the rehearsal diverged on (the axis the evidence hash does not bind);
#     `source` selects the module itself, and both roots' values are asserted by NAME above
#     (`../modules/git-data-userdata` and `./modules/git-data-userdata`), which is a stricter
#     check than "these two strings differ". Left in, it would sit in the derived set forever
#     and could only be silenced by declaring it — putting a non-identity key on the
#     allowlist R6 exists to keep closed.
#
#   value-proven vars — a second Terraform root cannot reference the parent root's `local`,
#     so `betterstack_ingest_url = var.betterstack_ingest_url` against
#     `= local.betterstack_logs_ingest_url` is an expression divergence that is NOT a value
#     divergence. Arm 7 compares the two VALUES; the exemption is granted by that arm passing
#     (see _value_proven), so a drift in the value fails arm 7 AND unexempts the var here.
# CONTINUATION-JOINED, because the tokenizer IS the membership rule. The first version read
# one physical line per binding, so any binding split across lines was invisible to the
# comparison — not flagged, not counted, silently exempt. Measured: writing
# `sentry_dsn = coalesce(` + a differing second line in the rehearsal root only left this arm
# reporting "the declared divergence set equals what actually diverges (11 vars compared)"
# while the two roots rendered DIFFERENT Sentry DSNs — a var the module's own variables.tf
# labels MUST MATCH PROD BYTE-FOR-BYTE. The same divergence written on one line was caught.
# The blindness was the tokenizer, not the arm's logic, which is the whole point: a claim
# about "every binding" enforced over "every binding I can lex" is a claim about my lexer.
#
# Bracket depth is tracked so a multi-line call/object collapses into its single logical
# binding, and an unbalanced tail fails the arm loudly rather than emitting a phantom key.
_module_binds() {  # $1 = .tf containing a `module "git_data_userdata"` block -> "key=expr" lines
  sed 's/[[:space:]]#.*$//' "$1" \
    | awk '
        /^module "git_data_userdata"/{i=1; next}
        # `k=""` before exit is load-bearing: awk RUNS THE END BLOCK on `exit`, so printing
        # here and again in END emitted the final binding TWICE — which then double-counted
        # it downstream (measured: the exemption set read betterstack,betterstack).
        i && /^}/{ if (k != "") print k "=" e; k=""; exit }
        i {
          line=$0
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
          if (line == "") next
          if (d == 0 && line ~ /^[a-z0-9_]+[[:space:]]*=/) {
            if (k != "") print k "=" e
            k=line; sub(/[[:space:]]*=.*$/, "", k)
            e=line; sub(/^[^=]*=[[:space:]]*/, "", e)
          } else if (k != "") {
            e = e " " line
          }
          n=gsub(/[({[]/, "&", line); m=gsub(/[)}\]]/, "&", line)
          d += n - m
          if (d < 0) d = 0
        }
        END { if (k != "") print k "=" e }' | sort
}
_reh_binds="$(_module_binds "$REH/rehearsal.tf")"
_prod_binds="$(_module_binds "$DIR/git-data.tf")"

# THE CALLER→MODULE BINDING IS PINNED SEPARATELY, and this is the assertion whose absence was
# the sharpest finding of the #7025 R7 review. A16b (git-data-luks.test.sh) compares the two
# arch ternaries as TEXT — and both sides literally spell `var.git_data_server_type`, in
# DIFFERENT SCOPES. Text equality of the expressions says nothing about equality of their
# inputs, so nothing observed what each root actually BINDS into the module.
#
# Measured on a sandbox: changing only `git_data_server_type = "cax11"` at the two call sites,
# with the roots' own `server_type` left at cpx22, kept BOTH suites fully green (luks 101/0,
# rung2 38/0) while the module derived arm64, downloaded the arm64 Doppler tarball, and
# verified it against the CORRECT arm64 checksum. The phantom-arch precondition passed too —
# it reads the root local, which was still amd64. The result is an arm64 ELF on an x86 host:
# `doppler` never execs, so the `doppler run` heredoc holding `cryptsetup luksFormat` runs
# zero times and the host boots dark. That is #6570 verbatim, through the one seam the R7
# module extraction opened: A18 used to pin `doppler_arch = local.git_data_arch` IN git-data.tf
# and thereby guarded this edge incidentally; moving it into the module left the edge bare.
_bind_drift=""
for _f in "$DIR/git-data.tf" "$REH/rehearsal.tf"; do
  grep -qE '^[[:space:]]*git_data_server_type[[:space:]]*=[[:space:]]*var\.git_data_server_type[[:space:]]*$' \
    <(sed 's/[[:space:]]#.*$//' "$_f") \
    || _bind_drift="${_bind_drift} $(basename "$_f")"
done
if [[ -z "$_bind_drift" ]]; then
  cases=$((cases + 1)); pass "both roots bind git_data_server_type = var.git_data_server_type into the module (the arch the precondition validates IS the arch the module derives)"
else
  cases=$((cases + 1)); fail "a root does not bind git_data_server_type from its own var:${_bind_drift}" \
    "the module would derive an arch the caller's phantom-arch precondition never validates — #6570 with the tripwire green"
fi

# LEG 3: THE SERVER'S OWN `server_type`. The arm above pins var -> MODULE; the phantom-arch
# precondition pins var -> DATA SOURCE. Both legs key on `var.git_data_server_type`, and
# NEITHER says anything about the type the server is actually CREATED with — a third,
# independent reference to the same var.
#
# Measured on a sandbox: pinning `server_type = "cax11"` on hcloud_server.git_data while the
# var stayed cpx22 kept git-data-luks.test.sh at 101/0. The data source still reads the var
# (cpx22 -> x86), the module still derives amd64, so the precondition compares x86 == x86 and
# passes; the host is ARM and downloads the amd64 tarball, which verifies against the amd64
# checksum the same wrong derivation selected. #6570 verbatim, every guard green — the
# identical class the arm above closed, through the leg it did not cover.
#
# `^[[:space:]]*server_type` cannot match the module-input line, which starts with
# `git_data_server_type`. Scoped to the hcloud_server block so a match elsewhere in the root
# cannot satisfy it, and comment-stripped (trailing form included) so prose cannot either.
_srv_drift=""
for _pair in "$DIR/git-data.tf:git_data" "$REH/rehearsal.tf:rehearsal"; do
  _f="${_pair%%:*}"; _res="${_pair##*:}"
  _blk="$(sed 's/[[:space:]]#.*$//; s/^[[:space:]]*#.*$//' "$_f" \
          | awk -v r="$_res" '$0 ~ "^resource \"hcloud_server\" \""r"\"" {i=1} i; i&&/^}/{exit}')"
  if [[ -z "$_blk" ]]; then
    _srv_drift="${_srv_drift} $(basename "$_f")(no hcloud_server.${_res} block)"
  elif ! printf '%s\n' "$_blk" | grep -cE '^[[:space:]]*server_type[[:space:]]*=[[:space:]]*var\.git_data_server_type[[:space:]]*$' >/dev/null; then
    _srv_drift="${_srv_drift} $(basename "$_f")"
  fi
done
if [[ -z "$_srv_drift" ]]; then
  cases=$((cases + 1)); pass "both roots create the server with server_type = var.git_data_server_type (the arch validated IS the arch the host is born on)"
else
  cases=$((cases + 1)); fail "a root pins its server_type independently of its own var:${_srv_drift}" \
    "the host would be born on a type the precondition never validated — #6570 with every guard green"
fi

# LEG 4 (#13777 Guard 3): OS `image` LITERAL PARITY BETWEEN git-data.tf AND rung2-rehearsal/rehearsal.tf.
# git_data_rung2_rehearsal_gate hashes templates and payloads, never the server's `image` attribute,
# so a cross-OS drift between production and the rehearsal root would pass every hash check while
# rehearsing a different Ubuntu LTS. Block-scoped (depth == 1 inside resource "hcloud_server" "<name>"),
# comment-stripped (`#`, `//`, and `/* ... */`), and refuses *_override.tf files in both roots so neither
# prose, nested labels={}, nor a sibling hcloud_server block can spoof the match.
_gdr2_extract_server_image() {
  python3 - "$1" "$2" <<'PY'
import re, sys
res = sys.argv[1]
src = sys.argv[2]
# Strip /* ... */ block comments first, then line comments (# or //) outside quoted strings.
out = []
i, n, in_str, esc = 0, len(src), False, False
while i < n:
    c = src[i]
    if in_str:
        out.append(c)
        if esc:
            esc = False
        elif c == "\\":
            esc = True
        elif c == '"':
            in_str = False
        i += 1
    elif c == '"':
        in_str = True
        out.append(c)
        i += 1
    elif c == "/" and i + 1 < n and src[i + 1] == "*":
        end = src.find("*/", i + 2)
        if end == -1:
            sys.exit(1)
        out.append("\n" * src[i:end + 2].count("\n"))
        i = end + 2
    elif c == "#" or (c == "/" and i + 1 < n and src[i + 1] == "/"):
        nl = src.find("\n", i)
        if nl == -1:
            break
        i = nl
    else:
        out.append(c)
        i += 1
cleaned = "".join(out)
hdr = re.compile(r'^\s*resource\s+"hcloud_server"\s+"' + re.escape(res) + r'"\s*\{')
img_re = re.compile(r'^\s*image\s*=\s*"([^"]+)"\s*$')
in_blk, depth, imgs = False, 0, []
for line in cleaned.splitlines():
    if not in_blk:
        if hdr.match(line):
            in_blk = True
            depth = line.count("{") - line.count("}")
            if depth <= 0:
                in_blk = False
        continue
    if depth == 1:
        m = img_re.match(line)
        if m:
            imgs.append(m.group(1))
    depth += line.count("{") - line.count("}")
    if depth <= 0:
        break
if len(imgs) != 1:
    sys.exit(1)
print(imgs[0])
PY
}
_gdr2_check_image_parity() {
  local _prod_hcl="$1" _reh_hcl="$2" _p_img _r_img
  _p_img="$(_gdr2_extract_server_image "git_data" "$_prod_hcl")" || return 1
  _r_img="$(_gdr2_extract_server_image "rehearsal" "$_reh_hcl")" || return 1
  [[ -n "$_p_img" && "$_p_img" == "$_r_img" ]] || return 1
  printf '%s\n' "$_p_img"
}
_prod_tf_raw="$(cat "$DIR/git-data.tf")"
_reh_tf_raw="$(cat "$REH/rehearsal.tf")"
_ovr_files="$(find "$DIR" "$REH" -maxdepth 1 -name '*_override.tf' -o -name 'override.tf' 2>/dev/null || true)"
cases=$((cases + 1))
if [[ -z "$_ovr_files" ]] && _shared_img="$(_gdr2_check_image_parity "$_prod_tf_raw" "$_reh_tf_raw")" && [[ "$_shared_img" == "ubuntu-26.04" ]]; then
  pass "git-data.tf and rung2-rehearsal/rehearsal.tf pin identical OS image (${_shared_img}) with no override.tf (Guard 3)"
else
  _prod_img="$(_gdr2_extract_server_image "git_data" "$_prod_tf_raw" || true)"
  _reh_img="$(_gdr2_extract_server_image "rehearsal" "$_reh_tf_raw" || true)"
  fail "git-data.tf (${_prod_img:-missing}) and rung2-rehearsal/rehearsal.tf (${_reh_img:-missing}) OS image parity/26.04 check failed (overrides=${_ovr_files:-none}) (Guard 3)"
fi
# Guard 3 Mutation 1 (dispatch vacuity): empty or missing hcloud_server block must fail.
cases=$((cases + 1))
if ! _gdr2_check_image_parity "" 'resource "hcloud_server" "rehearsal" {
  image = "ubuntu-26.04"
}' >/dev/null; then
  pass "Guard 3 mutant 1 (empty/missing hcloud_server block) rejected"
else
  fail "Guard 3 mutant 1 (empty/missing hcloud_server block) was not rejected"
fi
# Guard 3 Mutation 2 (cross-OS drift): 26.04 prod vs 24.04 rehearsal must fail.
cases=$((cases + 1))
if ! _gdr2_check_image_parity 'resource "hcloud_server" "git_data" {
  image = "ubuntu-26.04"
}' 'resource "hcloud_server" "rehearsal" {
  image = "ubuntu-24.04"
}' >/dev/null; then
  pass "Guard 3 mutant 2 (cross-OS drift 26.04 vs 24.04) rejected"
else
  fail "Guard 3 mutant 2 (cross-OS drift 26.04 vs 24.04) was not rejected"
fi
# Guard 3 Mutation 3a (sibling resource decoy): sibling block with ubuntu-26.04 and empty rehearsal block must fail.
cases=$((cases + 1))
if ! _gdr2_check_image_parity 'resource "hcloud_server" "git_data" {
  image = "ubuntu-26.04"
}' 'resource "hcloud_server" "other" {
  image = "ubuntu-26.04"
}
resource "hcloud_server" "rehearsal" {
}' >/dev/null; then
  pass "Guard 3 mutant 3a (sibling hcloud_server decoy with empty rehearsal block) rejected"
else
  fail "Guard 3 mutant 3a (sibling hcloud_server decoy with empty rehearsal block) was not rejected"
fi
# Guard 3 Mutation 3b (comment-only decoy): #, //, and /* ... */ commented image lines inside rehearsal must fail.
cases=$((cases + 1))
if ! _gdr2_check_image_parity 'resource "hcloud_server" "git_data" {
  image = "ubuntu-26.04"
}' 'resource "hcloud_server" "rehearsal" {
  # image = "ubuntu-26.04"
  // image = "ubuntu-26.04"
  /* image = "ubuntu-26.04" */
}' >/dev/null; then
  pass "Guard 3 mutant 3b (comment-only #, //, /* */ decoy inside rehearsal) rejected"
else
  fail "Guard 3 mutant 3b (comment-only #, //, /* */ decoy inside rehearsal) was not rejected"
fi
# Guard 3 Mutation 3c (nested labels decoy): labels = { image = "ubuntu-26.04" } at depth 2 must fail.
cases=$((cases + 1))
if ! _gdr2_check_image_parity 'resource "hcloud_server" "git_data" {
  image = "ubuntu-26.04"
}' 'resource "hcloud_server" "rehearsal" {
  labels = {
    image = "ubuntu-26.04"
  }
}' >/dev/null; then
  pass "Guard 3 mutant 3c (nested labels image decoy at depth 2) rejected"
else
  fail "Guard 3 mutant 3c (nested labels image decoy at depth 2) was not rejected"
fi
# Guard 3 Mutation 4 (non-canonical must-PASS with trailing comments): matching non-26.04 literal with trailing #, //, /* */ comments passes.
cases=$((cases + 1))
if _gdr2_check_image_parity 'resource "hcloud_server" "git_data" {
  image = "ubuntu-28.04" # pinned
}' 'resource "hcloud_server" "rehearsal" {
  image = "ubuntu-28.04" /* pinned */ // mirror
}' >/dev/null; then
  pass "Guard 3 mutant 4 (non-canonical matching ubuntu-28.04 with trailing comments) passes parity"
else
  fail "Guard 3 mutant 4 (non-canonical matching ubuntu-28.04 with trailing comments) unexpectedly failed"
fi

_derived=""
_common=0
_exempted_keys=""
_onesided=""
while IFS= read -r _line; do
  [[ -z "$_line" ]] && continue
  _k="${_line%%=*}"; _rexpr="${_line#*=}"
  # `source` is a module META-ARGUMENT, not a templatefile argument, and both roots' values
  # are asserted BY NAME in arm 5 — a stricter check than "these two strings differ".
  [[ "$_k" == "source" ]] && continue
  _pexpr="$(printf '%s\n' "$_prod_binds" | grep -E "^${_k}=" | sed -n '1p' | sed "s/^${_k}=//")"
  # A ONE-SIDED binding is a divergence, not a skip. The original `continue` meant any input
  # the rehearsal overrides and production does not (or vice versa) never entered _derived,
  # never entered _common, and so could never reach REHEARSAL_DIVERGENCE for R6 to refuse.
  if [[ -z "$_pexpr" ]]; then
    _onesided="${_onesided} ${_k}"
    _derived="${_derived}${_derived:+,}${_k}"
    continue
  fi
  _common=$((_common + 1))
  if [[ "$_rexpr" != "$_pexpr" ]]; then
    case " $_value_proven " in
      *" $_k "*) _exempted_keys="${_exempted_keys} ${_k}" ;;
      *) _derived="${_derived}${_derived:+,}${_k}" ;;
    esac
  fi
done <<< "$_reh_binds"
# Production-side one-sided bindings too — the loop above only walks the rehearsal's keys.
while IFS= read -r _line; do
  [[ -z "$_line" ]] && continue
  _k="${_line%%=*}"
  [[ "$_k" == "source" ]] && continue
  printf '%s\n' "$_reh_binds" | grep -cE "^${_k}=" >/dev/null && continue
  _onesided="${_onesided} ${_k}"
  _derived="${_derived}${_derived:+,}${_k}"
done <<< "$_prod_binds"
# PIN THE EXEMPTION SET, NOT ITS CARDINALITY. A count catches the set GROWING; it does not
# catch the slot being REASSIGNED. Measured: making the rehearsal's betterstack binding
# byte-identical to production's (so it stops being divergent and frees the slot) while
# diverging git_data_server_type left `_exempted == 1` and the whole suite green, with the
# rehearsal deriving arm64 and production amd64 — the exemption transferred to a var whose
# value-parity proof (arm 7b, over variables.tf DEFAULTS) says nothing about a BINDING that
# references neither default.
_exempted_sorted="$(printf '%s' "${_exempted_keys# }" | tr ' ' '\n' | sort | paste -sd, - )"
if [[ "$_exempted_sorted" != "betterstack_ingest_url" && -n "$_exempted_sorted" ]]; then
  cases=$((cases + 1)); fail "the value-proven exemption was consumed by an unexpected var: ${_exempted_sorted}" \
    "only betterstack_ingest_url's exemption is justified (arm 7 compares its VALUES); every other var must diverge into the declared set"
fi
if [[ -n "$_onesided" ]]; then
  cases=$((cases + 1)); fail "module input(s) bound by only ONE root:${_onesided}" \
    "a one-sided binding is a render divergence; counted into the derived set so R6 must refuse it rather than never seeing it"
fi
_declared="$(grep -oE '^[[:space:]]*REHEARSAL_DIVERGENCE:[[:space:]]*\S+' "$WF" | sed -n '1p' | awk '{print $2}')"
# Sort both sides: the derived set comes out of `sort`, the declared literal is hand-ordered.
_derived_sorted="$(printf '%s' "$_derived" | tr ',' '\n' | sort | paste -sd, -)"
_declared_sorted="$(printf '%s' "$_declared" | tr ',' '\n' | sort | paste -sd, -)"
# EXTRACTION FLOOR, reported directly (ADR-193 #1).
if [[ "$_common" -lt 8 ]]; then
  printf '\n[FATAL] anti-vacuity floor: module-binding comparison found only %s shared var(s), expected >= 8.\n' "$_common" >&2
  printf '  The awk extraction drifted; an empty comparison makes the divergence-set arm vacuous.\n' >&2
  exit 1
fi
if [[ "$_derived_sorted" == "$_declared_sorted" ]]; then
  cases=$((cases + 1)); pass "the workflow's declared divergence set equals what actually diverges (${_common} vars compared)"
else
  cases=$((cases + 1)); fail "REHEARSAL_DIVERGENCE does not match the actual divergence between the two module blocks" \
    "declared=${_declared_sorted} derived=${_derived_sorted}"
fi

# ── 7d. THE DOPPLER CHECKSUM PAIR IS UNEXPRESSIBLE PER-ROOT, NOT MERELY EQUAL ──────
#
# The defect: each root derived doppler_arch/doppler_sha256 with its OWN ternary and passed
# the result in, so the checksum literals existed in git-data.tf AND in rehearsal.tf,
# compared by nothing. The existing A15 parity predicate reads the canon sites
# (inngest-host.tf, zot-registry.tf) — never this root. Measured: a Doppler version bump
# applied to git-data.tf alone left EVERY suite green (54/0, 28/0, 35/0, 97/0, 129/0) while
# the rehearsal downloaded and verified a DIFFERENT binary than production. That is the
# #6570 boot-brick class, in the rehearsal that exists to rule it out, and R6 cannot see it
# either because doppler_sha256 is not a divergence anyone declares.
#
# The fix DERIVES the pair inside the shared module, so this arm asserts the STRUCTURAL
# property rather than an equality between two copies: the literals live in the module and
# in neither caller, and the pair is not on the module's variable surface — so a caller
# cannot reintroduce the divergence even by trying, and it can never appear in
# RUNG2_VAR_DIVERGENCE. An equality check between two copies would still pass the day
# someone adds a third.
# GLOBBED, NOT ENUMERATED, and COMMENT-STRIPPED. Both were live holes. The first version read
# exactly three named files, so appending a `locals` block holding a divergent 64-hex to
# rung2-rehearsal/main.tf — or a 64-hex output to the module's outputs.tf — satisfied it at
# 38/0; and it did not strip comments, contradicting this file's own header, so gutting the
# real derivation while leaving both literals in a trailing comment also passed. A claim
# quantified over "anywhere in either root" cannot be enforced over three filenames.
_shas() { sed 's/[[:space:]]#.*$//' "$@" 2>/dev/null | grep -oE '[0-9a-f]{64}' | sort -u; }
_n_mod="$(_shas "$MOD"/*.tf | grep -c . || true)"
_n_reh="$(_shas "$REH"/*.tf | grep -c . || true)"
_n_prod="$(_shas "$DIR"/git-data.tf | grep -c . || true)"
if [[ "$_n_mod" -ne 2 ]]; then
  cases=$((cases + 1)); fail "the shared module carries ${_n_mod} distinct sha256 literal(s) across its *.tf; the per-arch Doppler pair is exactly 2" \
    "either the derivation left the module (each caller is then an uncompared copy) or a third literal joined it"
elif [[ "$_n_reh" -ne 0 || "$_n_prod" -ne 0 ]]; then
  cases=$((cases + 1)); fail "a caller root carries a sha256 literal (rehearsal=${_n_reh} prod=${_n_prod}); both must be 0" \
    "a per-root literal is a copy nothing compares — the exact shape that let a version bump land on one root only"
else
  cases=$((cases + 1)); pass "the Doppler checksum pair exists exactly once, in the shared module's *.tf, and nowhere in either caller root"
fi
# THE MODULE'S INPUT SURFACE IS PINNED WHOLE, not screened against two forbidden names.
#
# The first version grepped for `variable "doppler_arch"|"doppler_sha256"` — a two-name
# DENY-LIST behind a claim of unexpressibility. Measured: adding `variable "doppler_sha256_pin"`
# and threading it through a nested ternary in the module reopened the exact divergence at
# 38/0, because a deny-list only ever refuses the names someone already thought of. A deny
# list cannot make anything unexpressible; only a closed input surface can. Any NEW module
# input is now RED until it is added here deliberately — which is the point at which someone
# has to argue that it may diverge, in front of R6's identity-only allowlist.
# `[A-Za-z0-9_-]`, NOT `[a-z_]`. The first version's character class had no DIGITS, so the
# very mutation this arm exists to catch — `variable "doppler_sha256_pin"` — did not match the
# extraction at all and the arm reported "exactly the pinned 11" against a 12-input module.
# Measured. Terraform identifiers admit digits, hyphens and capitals; a pin whose pattern is
# narrower than the namespace it pins is a pin over the names I happened to imagine, which is
# the same defect one level down as the two-name deny-list this arm replaced.
#
# The trailing count check is the non-vacuity control: an extraction that silently matched
# NOTHING would compare "" against the expected list and fail loudly, but an extraction that
# matched a SUBSET is exactly what the digit hole produced, so the count is asserted too.
_mod_var_names="$(sed 's/[[:space:]]#.*$//' "$MOD"/*.tf 2>/dev/null \
  | grep -oE '^variable "[A-Za-z0-9_-]+"' | sed -E 's/^variable "//; s/"$//' | sort | paste -sd, -)"
_mod_var_declared="$(sed 's/[[:space:]]#.*$//' "$MOD"/*.tf 2>/dev/null | grep -cE '^variable "' || true)"
_mod_var_extracted="$(printf '%s' "$_mod_var_names" | tr ',' '\n' | grep -c . || true)"
if [[ "$_mod_var_declared" -ne "$_mod_var_extracted" ]]; then
  cases=$((cases + 1)); fail "the module-input extraction saw ${_mod_var_extracted} of ${_mod_var_declared} declared variable blocks" \
    "the name pattern is narrower than the identifiers actually in use; the set comparison below would be over a subset"
fi
# 11 -> 12 (#7460): betterstack_logs_token. This pin exists so a new module input cannot appear
# unreviewed, so widening it IS the review point — not a formality cleared to make a suite pass.
# The new input is NOT a declarable divergence: prod and rehearsal deliberately ship to the SAME
# Better Stack source, exactly as sentry_dsn and betterstack_ingest_url already do, and neither of
# those is on the divergence allowlist either. See the parity arms below.
# 12 -> 14 (#7226, ADR-237): host_ssh_ed25519_private_key / host_ssh_ed25519_public_key, the
# Terraform-minted SSH HOST key cloud-init installs. Reviewed as MAY DIVERGE (identity class):
# they name WHICH host identity boots, never WHAT boots, and each root mints its own key — a
# rehearsal holding production's host private key would be a second copy of the key every
# pinned consumer trusts. Both are therefore on the divergence allowlist below.
# 14 -> 15 (B-2, #13890): keyward_label, reviewed as MAY DIVERGE (identity class): WHICH keyward
# label the host enrolls under (prd | rehearsal), never what boots. On the gate's divergence allowlist.
_mod_var_expected="betterstack_ingest_url,betterstack_logs_token,doppler_config_name,doppler_token,git_data_luks_volume_id,git_data_server_type,git_data_volume_id,git_provision_pubkey,git_remove_pubkey,git_transport_pubkey,host_name,host_ssh_ed25519_private_key,host_ssh_ed25519_public_key,keyward_label,sentry_dsn"
if [[ "$_mod_var_names" == "$_mod_var_expected" ]]; then
  cases=$((cases + 1)); pass "the module's input surface is exactly the pinned 15 — no doppler arch/checksum input exists, and no new input can appear unreviewed"
else
  cases=$((cases + 1)); fail "the module's input surface drifted from the pinned set" \
    "expected=${_mod_var_expected} actual=${_mod_var_names}"
fi

# ── 8. THE WORKFLOW CONTRACT ───────────────────────────────────────────────────────
if command -v python3 >/dev/null 2>&1; then
  _wf_out="$(python3 - "$WF" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
on = d.get(True) or d.get("on")
ins = on["workflow_dispatch"]["inputs"]
print("TRIGGERS=%s" % ",".join(sorted(on.keys())))
print("DRYRUN_DEFAULT=%s" % ins.get("dry_run", {}).get("default"))
print("TEARDOWN_PRESENT=%s" % ("dry_run" in ins and "teardown_only" in ins))
print("FAULT_INJECTION=%s" % ("fault_injection" in ins))
print("GROUP=%s" % d.get("concurrency", {}).get("group"))
print("CANCEL=%s" % d.get("concurrency", {}).get("cancel-in-progress"))
# JOB-LEVEL permissions OVERRIDE workflow-level, and EVERY job counts. Measured (#7066
# review): adding `permissions: {contents: write}` to the rehearse job, and separately
# appending a whole second job that git-commits the evidence, each left this suite 39/0 green
# while it printed "structurally CANNOT commit its own evidence". Merge the workflow-level map
# with every job-level map so any write scope anywhere is visible.
perms = dict(d.get("permissions") or {})
for _jn, _j in (d.get("jobs") or {}).items():
    for _k, _v in (_j.get("permissions") or {}).items():
        perms["%s@%s" % (_k, _jn)] = _v
print("PERMS=%s" % ",".join("%s:%s" % kv for kv in sorted(perms.items())))
print("JOBS=%s" % ",".join(sorted((d.get("jobs") or {}).keys())))
# (#5274) THE TEARDOWN JOB, examined here because every other arm reads `rehearse` only.
import re as _re
_td = (d.get("jobs") or {}).get("teardown") or {}
print("TD_ENV=%s" % _td.get("environment"))
print("TD_NEEDS=%s" % _td.get("needs"))
print("TD_IF=%s" % " ".join(str(_td.get("if", "")).split()))
_td_uses = [s.get("uses", "") for s in (_td.get("steps") or []) if s.get("uses")]
print("TD_USES_UNPINNED=%d" % sum(1 for u in _td_uses if not (u.startswith("./") or _re.search(r"@[0-9a-f]{40}$", u))))
_td_run = "\n".join(str(s.get("run", "")) for s in (_td.get("steps") or []))
print("TD_GITWRITE=%d" % len(_re.findall(r"\bgit\s+(commit|push|tag)\b|gh\s+pr\s+create", _td_run)))
print("TD_DESTROY=%d" % len(_re.findall(r"terraform destroy -auto-approve -input=false", _td_run)))
print("TD_SURVIVOR=%d" % _td_run.count("startswith($p)"))
print("R_DESTROY=%d" % "\n".join(str(s.get("run", "")) for s in d["jobs"]["rehearse"]["steps"] if s.get("name") != "Teardown only (recovery arm)").count("terraform destroy"))
# (#5274 review W1) The teardown's credential loader must carry the SAME inputs as the rehearse
# job's — above all the Tier-B DOPPLER_TOKEN_INFRA_PRIVILEGED — or its destroy runs credential-less
# once O10 evicts HCLOUD_TOKEN/DOPPLER_TOKEN_TF from prd_terraform.
def _loader_with(job):
    for _st in (job.get("steps") or []):
        if str(_st.get("uses", "")) == "./.github/actions/infra-credentials":
            return dict(_st.get("with") or {})
    return None
_tdw, _rhw = _loader_with(_td), _loader_with(d["jobs"]["rehearse"])
print("TD_LOADER_SAME=%s" % (bool(_tdw) and _tdw == _rhw))
print("TD_LOADER_PRIV=%s" % " ".join(str((_tdw or {}).get("doppler-token-infra-privileged", "")).split()))
j = d["jobs"]["rehearse"]
print("ENVIRONMENT=%s" % j.get("environment"))
# A `./`-prefixed LOCAL composite action has no SHA to pin, by construction: it is resolved
# from the checked-out tree, so it is already pinned -- to this very commit -- and there is no
# third-party supply chain for a tag to be moved under. Requiring `@<40 hex>` of one makes the
# repo's own composite actions unusable here, which is what #8209's credential loader
# (`./.github/actions/infra-credentials`) ran into.
#
# Counted separately rather than silently dropped, and a THIRD-PARTY floor kept below: the
# exemption must not be able to empty the population it exempts from. If every `uses:` in this
# job became local, `unpinned` would be empty for the wrong reason and this assertion would
# pass while proving nothing.
uses = [s["uses"] for s in j["steps"] if "uses" in s]
local = [u for u in uses if u.startswith("./")]
third = [u for u in uses if not u.startswith("./")]
unpinned = [u for u in third if ("@" not in u) or len(u.split("@")[1]) != 40]
print("UNPINNED=%s" % ",".join(unpinned))
print("LOCAL_USES=%d" % len(local))
print("THIRD_PARTY_USES=%d" % len(third))
PY
)" || _wf_out=""

  _wf() { printf '%s\n' "$_wf_out" | sed -n "s/^$1=//p"; }

  cases=$((cases + 1))
  [[ "$(_wf TRIGGERS)" == "workflow_dispatch" ]] \
    && pass "the rehearsal workflow is workflow_dispatch ONLY (no push/schedule can fire it)" \
    || fail "the rehearsal workflow has non-dispatch triggers: $(_wf TRIGGERS)"

  cases=$((cases + 1))
  [[ "$(_wf DRYRUN_DEFAULT)" == "True" ]] \
    && pass "dry_run defaults to TRUE (a default-false makes 'just check the plan' spend a real host)" \
    || fail "dry_run does not default to true (got '$(_wf DRYRUN_DEFAULT)')"

  cases=$((cases + 1))
  [[ "$(_wf TEARDOWN_PRESENT)" == "True" ]] \
    && pass "the teardown_only recovery arm exists (R12 — detection without recovery leaves a paying host)" \
    || fail "the teardown_only input is missing — teardown failure would have no automated remedy"

  cases=$((cases + 1))
  [[ "$(_wf FAULT_INJECTION)" == "False" ]] \
    && pass "no fault_injection input (cut: injecting a fault alters what boots, so the output can never be evidence)" \
    || fail "a fault_injection input is present — it is incoherent with the hash binding"

  # THE CONCURRENCY LITERAL, compared against the birth jobs' rather than hardcoded. A
  # distinct group PERMITS a rehearsal and a birth to run at once, which inverts the point.
  _birth_groups=$(grep -cE '^[[:space:]]{6}group: git-data-state[[:space:]]*$' "$APPLY_WF" || true)
  if [[ "$(_wf GROUP)" == "git-data-state" && "$_birth_groups" -eq 2 ]]; then
    cases=$((cases + 1)); pass "the rehearsal JOINS the birth/replace concurrency group (git-data-state, ${_birth_groups} sibling jobs)"
  else
    cases=$((cases + 1)); fail "concurrency group mismatch: rehearsal='$(_wf GROUP)', sibling jobs on git-data-state=${_birth_groups}" \
      "GitHub does not error on divergent group strings — they silently fail to serialize"
  fi
  cases=$((cases + 1))
  [[ "$(_wf CANCEL)" == "False" ]] \
    && pass "cancel-in-progress is false (cancelling mid-apply orphans a half-created host)" \
    || fail "cancel-in-progress is not false (got '$(_wf CANCEL)')"

  # THE STRUCTURAL NO-AUTO-COMMIT GUARANTEE. Evidence is the release artifact for the birth
  # interlock; a workflow that could push it to main would be self-approving.
  # The map now merges workflow-level with EVERY job-level block, so a job-scoped
  # `contents: write` shows up as `contents@<job>:write` and breaks this exact-match.
  # (keyward B-2, C7/B10) The rehearse job adds exactly `actions: read`: the watcher interlock reads
  # scheduled-keyward-host-watch.yml's run records with the job's own GITHUB_TOKEN. Read-only; the
  # job-level block REPLACES the workflow-level one, so contents:read is restated there. Any other
  # scope, or any write, still breaks this exact match.
  cases=$((cases + 1))
  [[ "$(_wf PERMS)" == "actions@rehearse:read,contents:read,contents@rehearse:read" ]] \
    && pass "permissions are contents:read (+ actions:read on rehearse for the watcher interlock) — the workflow structurally CANNOT commit its own evidence" \
    || fail "workflow permissions are '$(_wf PERMS)', not exactly contents:read plus rehearse's actions:read — it may be able to commit the file that releases the birth interlock"
  # AND THE JOB SET IS PINNED. Every job-scoped arm below reads d["jobs"]["rehearse"], so an
  # APPENDED job is unexamined by all of them: measured, a second job carrying contents:write,
  # an unpinned checkout, no environment, and `git commit && git push` left this suite green.
  # A new job is a deliberate change; it should have to come here and say so.
  cases=$((cases + 1))
  # (#5274) `teardown` joined deliberately: with three boots the rehearse job's ceiling grew, and
  # a ceiling reached inside it starved an in-job always() teardown. It is examined below.
  [[ "$(_wf JOBS)" == "rehearse,teardown" ]] \
    && pass "the workflow declares exactly two jobs (rehearse, teardown) — no unexamined sibling job" \
    || fail "the workflow declares jobs '$(_wf JOBS)', expected exactly 'rehearse,teardown'" \
         "every job-scoped assertion in this suite reads the rehearse job only, so a sibling job is unexamined"

  # (#5274) THE TEARDOWN JOB: runs after rehearse on EVERY outcome (T15), commits nothing, pins
  # its actions, destroys the rehearsal root and verifies against Hetzner; and the rehearse job no
  # longer destroys anything outside its manual recovery arm. (review W1) Its environment is
  # `infra-privileged` — zero reviewers, so no second approval strands a paid host, and main-only,
  # so it can carry DOPPLER_TOKEN_INFRA_PRIVILEGED — and its loader passes that token exactly as the
  # rehearse job's does. With no environment the destroy ran on the legacy token alone and, after
  # O10, would have destroyed nothing.
  cases=$((cases + 1))
  [[ "$(_wf TD_NEEDS)" == "rehearse" && "$(_wf TD_IF)" == *"always()"* && "$(_wf TD_IF)" == *"inputs.teardown_only || !inputs.dry_run"* ]] \
    && pass "teardown needs rehearse and runs if: always() on every non-dry dispatch (T15)" \
    || fail "teardown is not needs: rehearse + if: always() (needs='$(_wf TD_NEEDS)' if='$(_wf TD_IF)')"
  cases=$((cases + 1))
  [[ "$(_wf TD_ENV)" == "infra-privileged" && "$(_wf TD_LOADER_SAME)" == "True" \
     && "$(_wf TD_LOADER_PRIV)" == '${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}' \
     && "$(_wf TD_USES_UNPINNED)" == 0 && "$(_wf TD_GITWRITE)" == 0 ]] \
    && pass "teardown: environment infra-privileged (no reviewer, main-only), loader carries the Tier-B token exactly as rehearse's does, every action pinned, no git write" \
    || fail "teardown: env='$(_wf TD_ENV)' loader-same=$(_wf TD_LOADER_SAME) loader-priv='$(_wf TD_LOADER_PRIV)' unpinned=$(_wf TD_USES_UNPINNED) gitwrites=$(_wf TD_GITWRITE)"
  cases=$((cases + 1))
  [[ "$(_wf TD_DESTROY)" == 1 && "$(_wf TD_SURVIVOR)" == 1 && "$(_wf R_DESTROY)" == 0 ]] \
    && pass "teardown destroys the rehearsal root and asks Hetzner for survivors; rehearse destroys nothing outside its recovery arm" \
    || fail "teardown shape: destroy=$(_wf TD_DESTROY) survivor-check=$(_wf TD_SURVIVOR) rehearse-destroys=$(_wf R_DESTROY)"

  cases=$((cases + 1))
  [[ "$(_wf ENVIRONMENT)" == "web-platform-infra-apply" ]] \
    && pass "the job declares the reviewed environment (DP-11 F8: a zero-reviewer environment auto-approves)" \
    || fail "environment is '$(_wf ENVIRONMENT)', not web-platform-infra-apply"

  cases=$((cases + 1))
  [[ -z "$(_wf UNPINNED)" ]] \
    && pass "every third-party action is SHA-pinned ($(_wf THIRD_PARTY_USES) examined, $(_wf LOCAL_USES) repo-local exempt)" \
    || fail "unpinned action(s): $(_wf UNPINNED)"

  # ANTI-VACUITY for the exemption above. A `./` action carries no SHA by construction, so the
  # exemption is correct -- but it is also the shape that would let this assertion pass over an
  # empty set. Require at least one third-party `uses:` to have actually been examined.
  cases=$((cases + 1))
  [[ "$(_wf THIRD_PARTY_USES)" -ge 1 ]] \
    && pass "the SHA-pin assertion examined at least one third-party action (it is not vacuous)" \
    || fail "no third-party action in the rehearse job — the SHA-pin assertion above examined NOTHING" \
         "every uses: is repo-local, so the exemption swallowed the whole population"

  # ── 13. THE CAPTURE POLL ACTUALLY POLLS (behavioural — this arm EXECUTES the step) ──
  #
  # THE 43 ASSERTIONS THAT PRECEDED THIS ARM WERE ALL GREEN AGAINST A POLL THAT COULD NOT
  # POLL. Measured (production run 30560266736, dry_run=false): the capture step printed
  # exactly one `--- capture attempt 1/20 ---` and exited 2 FOUR SECONDS after it started.
  # GitHub invokes a bare `run:` as `bash -e {0}`, and the step's own `set -uo pipefail` does
  # NOT clear that inherited -e — omitting a flag from `set` cannot unset what the invocation
  # already applied. With pipefail on, the TRANSIENT rc=2 that this poll EXISTS to retry
  # killed the step on attempt 1. Everything after the pipeline was dead code on that path:
  # the PIPESTATUS read, the doppler-auth-vs-boot sentinel, attempts 2..20, the deadline
  # break, capture_rc, the whole summary block, and `exit "$rc"`. Confirmed downstream — the
  # upload step evaluated `steps.capture.outputs.capture_rc == '0'` against an EMPTY string.
  #
  # A NAIVE TEXT GUARD CANNOT SEE THIS. Measured: grep counts for `seq 1 N`, `PIPESTATUS`
  # and `capture_rc` are IDENTICAL (1/1/1) in the fixed body and the broken one. A CAREFUL
  # text guard can — arm 13d, below, catches both known shapes statically. What only an
  # EXECUTING guard catches is an arbitrary NEW errexit landmine anywhere in this body, and
  # given this rule has now recurred despite four learnings and eight in-workflow comments,
  # the next instance will not be a PIPESTATUS-adjacency violation.
  #
  # KEYED ON `id: capture`, NOT THE STEP NAME. The name is free text with zero consumers, so
  # keying on it would make this guard one cosmetic rename away from a spurious red. The id
  # is load-bearing: the upload step gates on `steps.capture.outputs.capture_rc`, so renaming
  # it breaks the workflow visibly and independently of this suite.
  #
  # THESE ARMS SHARE THE BODY'S HARDCODED /tmp/rung2 and therefore CANNOT RUN CONCURRENTLY
  # with each other or with a real dispatch on the same runner. Each clears it first.
  _CAP_RUNROOT="$(mktemp -d -t gdr2runs.XXXXXXXX)" || exit 2
  trap 'rm -f "$REH_CODE" "${DRIFT_CODE:-}"; rm -rf "${_CAP_RUNROOT:-}"' EXIT
  _cap_body="$(mktemp -t gdr2cap.XXXXXXXX)" || exit 2
  _cap_env="$(mktemp -t gdr2env.XXXXXXXX)" || exit 2
  python3 - "$WF" "$_cap_body" "$_cap_env" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
j = d["jobs"]["rehearse"]
step = next((s for s in j["steps"] if s.get("id") == "capture"), None)
if step is None or not step.get("run"):
    sys.exit(3)
open(sys.argv[2], "w").write(step["run"])
# The env is DERIVED from workflow|job|step scope rather than hardcoded: the seven values the
# body reads come from three different places (REHEARSAL_DIVERGENCE is workflow-level,
# REHEARSAL_HOST is step-level, the GITHUB_* are runner-provided), so a single added `env:`
# reference would otherwise fail the arm under `set -u` pointing at the wrong thing.
env = {}
for scope in (d.get("env") or {}, j.get("env") or {}, step.get("env") or {}):
    env.update(scope)
with open(sys.argv[3], "w") as fh:
    for k, v in sorted(env.items()):
        v = str(v)
        if "${{" in v:            # a runner-substituted expression -> fixture placeholder
            v = "fixture-" + k.lower()
        fh.write("%s='%s'\n" % (k, v.replace("'", "'\\''")))
PY
  _cap_extract_rc=$?

  if [[ "$_cap_extract_rc" -ne 0 || ! -s "$_cap_body" ]]; then
    cases=$((cases + 1)); fail "could not extract the capture step body keyed on 'id: capture'" \
      "an empty extraction must FAIL, never silently skip — the upload step gates on steps.capture.outputs.capture_rc, so that id is load-bearing"
  else
    # Executes the extracted body under `bash -e` (what GitHub actually uses) with `doppler`
    # and `sleep` stubbed on PATH. EXECUTED, never sourced: `deadline=$(( SECONDS + 16*60 ))`
    # reads the shell's own SECONDS, and sourcing would leak this suite's elapsed time and
    # could fire the deadline immediately.
    # Echoes: "<exit>|<attempt-count>|<stub-invocations>|<outdir>".
    _run_capture() {
      local body="$1" mode="$2" outdir rc attempts invocations
      # Under ONE reaped root. An un-removed `mktemp -d` per call leaked ~6 dirs per suite
      # run into TMPDIR, and this suite runs on every infra-validation.
      outdir="$(mktemp -d -p "$_CAP_RUNROOT" run.XXXXXXXX)" || return 2
      mkdir -p "$outdir/bin"
      {
        printf '%s\n' '#!/usr/bin/env bash'
        printf '%s\n' 'n=$(( $(cat "$STUB_COUNT" 2>/dev/null || echo 0) + 1 )); printf "%s" "$n" > "$STUB_COUNT"'
        printf '%s\n' 'case "$STUB_MODE" in'
        # TRANSIENT twice, then PASS — so a body that stops early can never reach the PASS.
        printf '%s\n' '  pass_on_3) if [ "$n" -lt 3 ]; then echo "RUNG2_CAPTURE_VERDICT=2"; exit 2; fi'
        printf '%s\n' '             echo "RUNG2_CAPTURE_VERDICT=0"; exit 0 ;;'
        # A wrapper auth failure: rc=1 and NO verdict sentinel, which is exactly how the
        # step's own comment says doppler reports a bad token.
        printf '%s\n' '  wrapper_auth) echo "doppler: unable to authenticate"; exit 1 ;;'
        # A GENUINE HOST FAIL: rc=1 WITH the sentinel. It differs from wrapper_auth by exactly
        # the byte the sentinel block keys on, which is why the FAIL branch needs its own
        # fixture: without one, deleting the sentinel test reports a real host failure as a
        # credential problem and nothing reds.
        printf '%s\n' '  host_fail) echo "RUNG2_CAPTURE_VERDICT=1"; exit 1 ;;'
        # ONE wrapper blip, then a real verdict. The far-side-of-the-fast-fail fixture: the
        # only shape that can show the fast-fail is not TOO aggressive.
        printf '%s\n' '  blip_then_pass) if [ "$n" -eq 1 ]; then echo "doppler: transient"; exit 1; fi'
        printf '%s\n' '                  if [ "$n" -eq 2 ]; then echo "RUNG2_CAPTURE_VERDICT=2"; exit 2; fi'
        printf '%s\n' '                  echo "RUNG2_CAPTURE_VERDICT=0"; exit 0 ;;'
        printf '%s\n' 'esac'
      } > "$outdir/bin/doppler"
      printf '%s\n%s\n' '#!/usr/bin/env bash' 'exit 0' > "$outdir/bin/sleep"
      chmod +x "$outdir/bin/doppler" "$outdir/bin/sleep"
      : > "$outdir/count"
      rm -rf /tmp/rung2
      (
        cd "$ROOT" || exit 2
        export PATH="$outdir/bin:$PATH"
        export STUB_COUNT="$outdir/count" STUB_MODE="$mode"
        export GITHUB_OUTPUT="$outdir/gh_output" GITHUB_STEP_SUMMARY="$outdir/gh_summary"
        export GITHUB_SERVER_URL="https://github.com"
        export GITHUB_REPOSITORY="jikig-ai/soleur"
        export GITHUB_RUN_ID="30560266736"
        set -a; . "$_cap_env"; set +a
        bash -e "$body"
      ) > "$outdir/stdout" 2>&1
      rc=$?
      attempts=$(grep -c -- '--- capture attempt' "$outdir/stdout" || true)
      invocations=$(cat "$outdir/count" 2>/dev/null || echo 0)
      printf '%s|%s|%s|%s\n' "$rc" "$attempts" "${invocations:-0}" "$outdir"
      return 0
    }

    # Every field is DEFAULTED. `[[ "" -eq 0 ]]` and `[[ "" -le 2 ]]` are both TRUE in bash
    # arithmetic, so an aborted `_run_capture` (a failed mktemp returns with no stdout) made
    # two assertions pass VACUOUSLY on a total harness failure — verified by injecting an
    # early return. A sentinel that cannot be mistaken for a real rc closes that.
    _cap_field() { local v="${1:-}"; printf '%s' "${v:-99999}"; }

    # ── Arm 13 — the poll polls, and reaches the terminal PASS on attempt 3. ──────────
    _cap_t0=$SECONDS
    _r13="$(_run_capture "$_cap_body" pass_on_3)"
    _rc13="$(_cap_field "${_r13%%|*}")"; _rest13="${_r13#*|}"
    _att13="$(_cap_field "${_rest13%%|*}")"; _rest13="${_rest13#*|}"
    _inv13="$(_cap_field "${_rest13%%|*}")"; _out13="${_rest13#*|}"
    _cap_elapsed=$(( SECONDS - _cap_t0 ))

    # THE SLEEP STUB, ASSERTED BY WALL CLOCK rather than by `command -v`. The previous form
    # built a throwaway dir, put a `sleep` in it, and checked that PATH lookup found it —
    # a property of bash, constant-true, and it never touched the dir `_run_capture` uses.
    # The real body sleeps 30 s between attempts, so three attempts unstubbed is 60 s+.
    cases=$((cases + 1))
    [[ "$_cap_elapsed" -lt 10 ]] \
      && pass "arm 13's three attempts completed in ${_cap_elapsed}s — the sleep stub is genuinely shadowing (unstubbed would be 60s+)" \
      || fail "arm 13 took ${_cap_elapsed}s — the sleep stub is NOT shadowing, so this arm is silently a minute-long test"

    if grep -q -- '--- capture attempt 2/20' "$_out13/stdout"; then
      cases=$((cases + 1)); pass "the capture poll REACHES ATTEMPT 2 (the whole defect: production stopped at 1/20)"
    else
      cases=$((cases + 1)); fail "the capture poll never reached attempt 2/20 (ran ${_att13} attempt(s))" \
        "GitHub runs this step as \`bash -e {0}\`; without an explicit \`set +e\` the TRANSIENT rc=2 this poll exists to retry kills it on attempt 1"
    fi

    cases=$((cases + 1))
    [[ "$_rc13" -eq 0 ]] \
      && pass "a terminal PASS exits 0 (the poll ran to a real verdict instead of dying on a retryable one)" \
      || fail "the capture body exited ${_rc13} on a stub that PASSes on attempt 3"

    if grep -q '^capture_rc=0$' "$_out13/gh_output" 2>/dev/null; then
      cases=$((cases + 1)); pass "capture_rc=0 is written to \$GITHUB_OUTPUT (the upload step's gate reads exactly this)"
    else
      cases=$((cases + 1)); fail "capture_rc was not written as 0 to \$GITHUB_OUTPUT" \
        "in production it was never written at all, so the upload gate compared against an empty string"
    fi

    if grep -q 'Rung-2 rehearsal: PASS' "$_out13/gh_summary" 2>/dev/null; then
      cases=$((cases + 1)); pass "the PASS verdict reaches \$GITHUB_STEP_SUMMARY"
    else
      cases=$((cases + 1)); fail "no PASS line reached \$GITHUB_STEP_SUMMARY"
    fi

    # Without this, a future edit that drops `doppler run` entirely leaves the stub unused and
    # the arm passes for reasons that have nothing to do with the poll.
    cases=$((cases + 1))
    [[ "${_inv13:-0}" -gt 0 ]] \
      && pass "the doppler stub was actually invoked (${_inv13}x) — the arm is exercising the real call, not an empty loop" \
      || fail "the doppler stub was never invoked — arm 13 passed without executing the capture call"

    # ── Arm 13b — MUTATION: strip `set +e`. Must collapse to the production failure. ──
    # Discharges "first prove the check can fail; then care that it didn't".
    _mut_b="$(mktemp -t gdr2mutb.XXXXXXXX)" || exit 2
    grep -v '^[[:space:]]*set +e[[:space:]]*$' "$_cap_body" > "$_mut_b"
    _rb="$(_run_capture "$_mut_b" pass_on_3)"
    _rcb="${_rb%%|*}"; _restb="${_rb#*|}"; _attb="${_restb%%|*}"; _outb="${_restb#*|}"; _outb="${_outb#*|}"
    if [[ "$_attb" -eq 1 && "$_rcb" -ne 0 ]]; then
      cases=$((cases + 1)); pass "MUTATION 13b (set +e stripped): collapses to 1 attempt and exits ${_rcb} — the guard can go RED"
    else
      cases=$((cases + 1)); fail "MUTATION 13b did NOT reproduce the bug: ${_attb} attempt(s), exit ${_rcb}" \
        "a guard that cannot fail is not a guard; this mutation IS the production defect"
    fi
    rm -f "$_mut_b"

    # ── Arm 13c — MUTATION: re-arm `set -e` BEFORE the PIPESTATUS read. ──────────────
    # THE SINGLE MOST DANGEROUS EDIT ANYONE CAN MAKE TO THE FIXED STEP, and it fails silently
    # toward PASS. `set -e` is a builtin — therefore a pipeline — so bash RESETS PIPESTATUS
    # after it. Re-arming before the read makes rc always 0: exit 0, one attempt,
    # capture_rc=0, a green PASS summary, on a host that never booted. Strictly worse than
    # the bug being fixed, which at least fails loudly.
    _mut_c="$(mktemp -t gdr2mutc.XXXXXXXX)" || exit 2
    python3 - "$_cap_body" "$_mut_c" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
# Swap the adjacent `rc=${PIPESTATUS[0]}` / `set -e` pair so the re-arm precedes the read.
pat = re.compile(r'^([ \t]*)(rc=\$\{PIPESTATUS\[0\]\})[ \t]*\n([ \t]*)(set -e)[ \t]*$', re.M)
out, n = pat.subn(lambda m: "%s%s\n%s%s" % (m.group(3), m.group(4), m.group(1), m.group(2)), src)
open(sys.argv[2], "w").write(out)
sys.exit(0 if n == 1 else 4)
PY
    _mut_c_rc=$?
    if [[ "$_mut_c_rc" -ne 0 ]]; then
      cases=$((cases + 1)); fail "could not construct mutation 13c (no adjacent 'rc=\${PIPESTATUS[0]}' + 'set -e' pair found)" \
        "the ordering this arm protects is not present in the extracted body — the fix is missing or was reshaped"
    else
      _rcc_all="$(_run_capture "$_mut_c" pass_on_3)"
      _rcc="${_rcc_all%%|*}"; _restc="${_rcc_all#*|}"; _attc="${_restc%%|*}"; _restc="${_restc#*|}"; _outc="${_restc#*|}"
      if [[ "$_attc" -eq 1 && "$_rcc" -eq 0 ]] || grep -c 'Rung-2 rehearsal: PASS' >/dev/null "$_outc/gh_summary" 2>/dev/null; then
        cases=$((cases + 1)); pass "MUTATION 13c (set -e before the read): produces the SILENT FALSE PASS — ${_attc} attempt(s), exit ${_rcc}; the ordering is load-bearing and pinned"
      else
        cases=$((cases + 1)); fail "MUTATION 13c did not reproduce the false-PASS shape (${_attc} attempt(s), exit ${_rcc})" \
          "if this stops reproducing, the ordering guarantee this arm exists to pin has moved — re-derive it before deleting the arm"
      fi
    fi
    rm -f "$_mut_c"

    # ── Arm 13e — a WRAPPER auth failure stops fast instead of burning a paid host. ──
    # The sentinel correctly detects a doppler auth failure (rc=1, no verdict) and downgrades
    # it to 2 so it is not mis-blamed on the host — but 2 means "retry", and an auth failure
    # is not transient. Measured against the patched body without this fast-fail: ALL 20
    # ATTEMPTS BURNED, ~16 minutes on a paid Hetzner host, reporting the least actionable of
    # the verdicts. Pre-fix a bad token died in 4 seconds.
    _re="$(_run_capture "$_cap_body" wrapper_auth)"
    _rce="$(_cap_field "${_re%%|*}")"; _reste="${_re#*|}"
    _atte="$(_cap_field "${_reste%%|*}")"; _reste="${_reste#*|}"; _oute="${_reste#*|}"
    # `-eq 2`, NOT `-le 2`: the loose form also passes at ONE attempt, which is the original
    # errexit bug's signature — so arm 13e would have stayed green if that bug returned.
    if [[ "$_atte" -eq 2 ]]; then
      cases=$((cases + 1)); pass "a no-sentinel rc=1 (wrapper auth failure) stops after exactly 2 attempts, not 20 — no 16-minute burn on a paid host"
    else
      cases=$((cases + 1)); fail "a wrapper auth failure ran ${_atte} attempt(s), expected exactly 2" \
        "more means retrying a bad credential for ~16 minutes on a paid Hetzner host; ONE means the errexit bug is back"
    fi
    # The NUMERIC contract of the new class, not just its display prose: a copy edit to the
    # summary should not be the only thing this arm can detect.
    cases=$((cases + 1))
    [[ "$_rce" -eq 3 ]] \
      && pass "the wrapper-failure class exits 3 (distinct from 1 FAIL and 2 TRANSIENT)" \
      || fail "the wrapper-failure path exited ${_rce}, expected 3"
    if grep -q '^capture_rc=3$' "$_oute/gh_output" 2>/dev/null; then
      cases=$((cases + 1)); pass "capture_rc=3 is written to \$GITHUB_OUTPUT"
    else
      cases=$((cases + 1)); fail "capture_rc=3 was not written to \$GITHUB_OUTPUT"
    fi
    if grep -q 'WRAPPER FAILURE' "$_oute/gh_summary" 2>/dev/null; then
      cases=$((cases + 1)); pass "the wrapper failure gets its own summary class, naming the credential rather than the host"
    else
      cases=$((cases + 1)); fail "no WRAPPER FAILURE summary class — a bad doppler token reports as TRANSIENT" \
        "whose own text says 'This is NOT evidence the host booted dark', sending the operator to the one place the answer is not"
    fi

    # ── Arm 13f — a GENUINE host FAIL is terminal, exits 1, and says FAIL. ───────────
    # Without this fixture the whole FAIL branch was unexercised, and three single-token
    # mutations survived: deleting the `! grep -q RUNG2_CAPTURE_VERDICT=` sentinel (a real
    # host failure then reports as WRAPPER FAILURE, sending the operator to check a
    # credential while the template is broken), renaming the `elif [[ "$rc" -eq 1 ]]` branch
    # so FAIL falls through to TRANSIENT, and — worst — `exit "$rc"` -> `exit 0`, which makes
    # the JOB GO GREEN on a host that booted dark. That last one is the exact outcome this
    # whole interlock exists to prevent, and nothing in the suite could see it.
    _rf="$(_run_capture "$_cap_body" host_fail)"
    _rcf="$(_cap_field "${_rf%%|*}")"; _restf="${_rf#*|}"
    _attf="$(_cap_field "${_restf%%|*}")"; _restf="${_restf#*|}"; _outf="${_restf#*|}"
    cases=$((cases + 1))
    [[ "$_rcf" -eq 1 ]] \
      && pass "a host FAIL (rc=1 WITH the verdict sentinel) exits 1 — the step goes red, so the job cannot report success over a dark boot" \
      || fail "a host FAIL exited ${_rcf}, expected 1" \
           "if this is 0 the job goes GREEN on a host that booted dark — the failure the interlock exists to catch"
    cases=$((cases + 1))
    [[ "$_attf" -eq 1 ]] \
      && pass "a host FAIL is TERMINAL — it is not retried (retrying a real finding would turn it into a timeout)" \
      || fail "a host FAIL ran ${_attf} attempts; a terminal verdict must not be retried"
    if grep -q 'Rung-2 rehearsal: FAIL' "$_outf/gh_summary" 2>/dev/null; then
      cases=$((cases + 1)); pass "a host FAIL reports the FAIL class, not TRANSIENT or WRAPPER FAILURE"
    else
      cases=$((cases + 1)); fail "a host FAIL did not print the FAIL summary class" \
        "it is being reported as some other class — the sentinel or the rc branch has drifted"
    fi

    # ── Arm 13g — ONE wrapper blip must NOT stop the poll. ──────────────────────────
    # The far side of the fast-fail. Every other arm asserts "stop" or "keep going" from one
    # direction only, so nothing could show the fast-fail was not TOO aggressive: deleting
    # the `else wrapper_fails=0` reset (making the counter cumulative rather than
    # consecutive) and tightening `-ge 2` to `-ge 1` BOTH left the suite fully green, and
    # either would abort a live paid rehearsal on a single transient blip.
    _rg="$(_run_capture "$_cap_body" blip_then_pass)"
    _rcg="$(_cap_field "${_rg%%|*}")"; _restg="${_rg#*|}"
    _attg="$(_cap_field "${_restg%%|*}")"; _restg="${_restg#*|}"; _outg="${_restg#*|}"
    cases=$((cases + 1))
    [[ "$_rcg" -eq 0 ]] \
      && pass "a single wrapper blip followed by a real verdict still reaches PASS (the fast-fail is consecutive, not cumulative)" \
      || fail "one wrapper blip aborted the run (exit ${_rcg}) — the fast-fail is too aggressive" \
           "a transient doppler failure on attempt 1 would end a rehearsal that has already spent a paid host"
    cases=$((cases + 1))
    [[ "$_attg" -ge 3 ]] \
      && pass "the poll continued past the blip (${_attg} attempts) instead of treating it as terminal" \
      || fail "the poll stopped after ${_attg} attempt(s) on a single blip"

    rm -rf /tmp/rung2
  fi
  rm -f "$_cap_body" "$_cap_env"

  # ── 13d. IN-WORKFLOW ERREXIT POSTURE (text-level, THIS workflow only) ─────────────
  #
  # Scoped deliberately. A standalone repo-wide lint was measured over 631 `run:` bodies and
  # cut: its rule matches exactly ONE body — this bug — and none of the three sibling bugs
  # this PR fixes. It also CERTIFIES the false-PASS shape (set +e -> pipeline -> set -e ->
  # read satisfies "contains set +e before the read" while being exactly arm 13c's mutation),
  # which is why this arm keys on the NEAREST PRECEDING TOGGLE, not on mere presence.
  _posture="$(python3 - "$WF" <<'PY'
import re, sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
scanned = violations = matched = 0
for jn, j in (d.get("jobs") or {}).items():
    for s in j.get("steps") or []:
        body = s.get("run")
        if not body:
            continue
        scanned += 1
        # COMMENT-STRIPPED, like every other assertion in this file. Measured while writing
        # it: an audit script over the whole workflow directory reported this exact rule
        # matching a body in follow-through-closure-guard.yml whose ONLY `PIPESTATUS[` was
        # inside a comment explaining why that site deliberately uses `|| true` instead of a
        # bracket. The fix for this class documents the class, and a bare-token scan then
        # reports the documentation as the violation (cq-assert-anchor-not-bare-token).
        # DROPPED, not blanked: a comment or a blank line between the pipeline and the read
        # is harmless at runtime, so adjacency is computed over real COMMANDS only.
        lines = [ln for ln in body.splitlines()
                 if ln.strip() and not re.match(r'^[ \t]*#', ln)]
        for i, ln in enumerate(lines):
            if "PIPESTATUS[" not in ln:
                continue
            matched += 1
            # ANY `set` line that changes errexit counts, not just a bare `set +e`/`set -e`.
            # An earlier version matched only the bare forms, so `set +e` ... `set -euo
            # pipefail` ... PIPESTATUS resolved to `+e` and PASSED -- the false-PASS
            # direction -- because the re-arming line was invisible to it.
            toggle = None
            for prev in reversed(lines[:i]):
                m = re.match(r'^[ \t]*set\s+([-+])([a-uw-z]*e[a-uw-z]*)(\s|$)', prev)
                if m:
                    toggle = m.group(1) + "e"
                    break
                m = re.match(r'^[ \t]*set\s+([-+])o\s+errexit(\s|$)', prev)
                if m:
                    toggle = m.group(1) + "e"
                    break
            if toggle != "+e":
                violations += 1
                print("VIOLATION=%s/%s: nearest toggle before a PIPESTATUS read is %r"
                      % (jn, s.get("id") or s.get("name"), toggle))
                continue
            # NOTHING may sit between the pipeline and the read -- and "nothing" means NO
            # COMMAND AT ALL, not merely no `set`. EVERY simple command resets PIPESTATUS,
            # which is the same fact arm 13c pins. Measured:
            #   bash -c 'set +e; (exit 7) | cat; echo marker; echo "${PIPESTATUS[*]}"'  -> 0
            #   ...without the echo                                                     -> 7 0
            # An earlier version of this check tested `prev_cmd.startswith("set ")`, which
            # reported VIOLATIONS=0 against a body with `echo` between the pipeline and the
            # read -- a clean pass on the exact silent-false-PASS shape, from an assertion
            # whose message said "with nothing between". So require the previous command to
            # BE the pipeline: an unquoted `|` outside quotes.
            prev_cmd = lines[i - 1].strip() if i else ""
            depth = {"'": False, '"': False}
            piped = False
            for ch in prev_cmd:
                if ch == "'" and not depth['"']:
                    depth["'"] = not depth["'"]
                elif ch == '"' and not depth["'"]:
                    depth['"'] = not depth['"']
                elif ch == "|" and not depth["'"] and not depth['"']:
                    piped = True
            if not piped:
                violations += 1
                print("VIOLATION=%s/%s: the command before the PIPESTATUS read is not the "
                      "pipeline (%r) -- it resets PIPESTATUS"
                      % (jn, s.get("id") or s.get("name"), prev_cmd))
print("SCANNED=%d VIOLATIONS=%d MATCHED=%d" % (scanned, violations, matched))
PY
)"
  _scanned="$(printf '%s' "$_posture" | sed -n 's/.*SCANNED=\([0-9]*\).*/\1/p')"
  _violations="$(printf '%s' "$_posture" | sed -n 's/.*VIOLATIONS=\([0-9]*\).*/\1/p')"
  _matched="$(printf '%s' "$_posture" | sed -n 's/.*MATCHED=\([0-9]*\).*/\1/p')"
  # SCANNED alone is the WRONG denominator: it counts `run:` bodies, and this workflow has 12
  # of them while exactly ONE reads PIPESTATUS. So "SCANNED=12, VIOLATIONS=0" is satisfied by
  # a workflow containing ZERO PIPESTATUS reads -- the rule would fire zero times and still
  # report clean. MATCHED counts the reads actually examined, which is what the rule
  # quantifies over.
  cases=$((cases + 1))
  [[ "${_matched:-0}" -ge 1 ]] \
    && pass "the errexit-posture rule examined ${_matched} PIPESTATUS read(s) across ${_scanned} run: bodies (non-vacuous)" \
    || fail "the errexit-posture rule examined ZERO PIPESTATUS reads (scanned ${_scanned:-0} bodies) — a vacuous pass" \
         "the capture step must read \${PIPESTATUS[0]}; if it no longer does, this arm is guarding nothing"
  cases=$((cases + 1))
  [[ "${_violations:-1}" -eq 0 ]] \
    && pass "every PIPESTATUS read in this workflow sits under \`set +e\` with nothing between the pipeline and the read" \
    || fail "${_violations} run: body/bodies read PIPESTATUS under the wrong errexit posture" \
         "$(printf '%s' "$_posture" | grep VIOLATION= | head -3)"

  # ── 13h. EVERY NON-PASS-GATED STEP CARRIES A STATUS FUNCTION ─────────────────────
  #
  # A step `if:` containing no status-check function (`always()`, `failure()`,
  # `!cancelled()`) has `success()` implicitly ANDed by GitHub. The capture step ends
  # `exit "$rc"`, so EVERY path where `capture_rc != '0'` is a path where that step FAILED —
  # making `success() && capture_rc != '0'` a contradiction. Shipped that way, the capture-log
  # upload and its redaction step were skipped on 100% of the runs they exist for, while the
  # job summary and the runbook both told the operator to download the artifact.
  #
  # The sibling evidence upload needs no status function: its `== '0'` gate coincides with a
  # green capture step, which is exactly why THAT one worked and hid the class.
  _statusfn_bad=""
  while IFS=$'\t' read -r _sname _sif; do
    [[ "$_sif" == *"capture_rc != '0'"* ]] || continue
    [[ "$_sif" == *"always()"* || "$_sif" == *"failure()"* || "$_sif" == *"cancelled()"* ]] \
      || _statusfn_bad="${_statusfn_bad} ${_sname}"
  done < <(python3 - "$WF" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
for s in d["jobs"]["rehearse"]["steps"]:
    if s.get("if"):
        print("%s\t%s" % (s.get("name") or s.get("id"), " ".join(str(s["if"]).split())))
PY
)
  cases=$((cases + 1))
  [[ -z "$_statusfn_bad" ]] \
    && pass "every step gated on a NON-PASS capture_rc carries a status function — none is silently ANDed with success()" \
    || fail "step(s) gated on capture_rc != '0' with no status function:${_statusfn_bad}" \
         "GitHub ANDs an implicit success(); the capture step exits non-zero on exactly those paths, so the gate is a contradiction and the step never runs"

  # THE COUPLING THAT ACTUALLY FAILED IN PRODUCTION: the upload gates on capture_rc, and
  # capture_rc is written by the step this suite's arm 13 executes. Retained from the review's
  # cut of a speculative continue-on-error assertion — this one is measured, not hypothesised.
  if grep -qE "steps\.capture\.outputs\.capture_rc == '0'" "$WF"; then
    cases=$((cases + 1)); pass "the evidence upload still gates on steps.capture.outputs.capture_rc == '0'"
  else
    cases=$((cases + 1)); fail "the evidence upload no longer gates on steps.capture.outputs.capture_rc == '0'" \
      "in production that comparison ran against an empty string because the step died before writing it"
  fi
else
  cases=$((cases + 1)); fail "python3 absent — the workflow-contract arms did NOT run" \
    "a gate that cannot run must not report success"
fi

# ── 9. THE CONFIRM TOKEN IS DISTINCT FROM THE BIRTH TOKEN ──────────────────────────
#
# So a token typed for a rehearsal can never authorize a birth, and vice versa.
#
# ANCHORED ON THE COMPARISON, NOT ON THE BARE TOKEN, and this suite MEASURED why: the first
# form here was `grep -q REHEARSE-GIT-DATA && ! grep -q BIRTH-GIT-DATA`, and it FAILED against
# a correct workflow — because the step's own error message explains that the token is
# "distinct from the birth path's BIRTH-GIT-DATA". A bare-token deny-grep cannot tell a
# comparison from the sentence explaining it, so it refuses the file for being documented.
# That is cq-assert-anchor-not-bare-token, caught by this suite on its own author.
if grep -qE '\!=[[:space:]]*"REHEARSE-GIT-DATA"' "$WF"; then
  cases=$((cases + 1)); pass "the rehearsal workflow COMPARES the confirm input against REHEARSE-GIT-DATA"
else
  cases=$((cases + 1)); fail "no confirm-token comparison against REHEARSE-GIT-DATA in the rehearsal workflow"
fi
if ! grep -qE '[=!]=[[:space:]]*"BIRTH-GIT-DATA"' "$WF"; then
  cases=$((cases + 1)); pass "the rehearsal workflow never COMPARES against the birth token (prose mentioning it is fine)"
else
  cases=$((cases + 1)); fail "the rehearsal workflow compares against BIRTH-GIT-DATA — a token typed for one path could authorize the other"
fi

# ── 10. THE PREFIX LITERAL AND ITS TRAILING HYPHEN ─────────────────────────────────
#
# Replicated across three files by necessity (a Terraform local, a workflow env, a scheduled
# sweep) and compared here rather than trusted. The TRAILING HYPHEN is the load-bearing part:
# `soleur-git-data` is a prefix of the rehearsal names, so a match written without it reports
# the PRODUCTION host as a leaked rehearsal.
_pfx_tf="$(grep -oE 'rehearsal_host_name[[:space:]]*=[[:space:]]*"[^"]*"' "$REH_CODE" | sed -n '1p' | sed 's/.*"\(.*\)"$/\1/')"
_pfx_wf="$(grep -oE '^[[:space:]]*REHEARSAL_PREFIX:[[:space:]]*\S+' "$WF" | sed -n '1p' | awk '{print $2}')"
_pfx_drift="$(grep -oE '^[[:space:]]*REHEARSAL_PREFIX:[[:space:]]*\S+' "$DRIFT_WF" | sed -n '1p' | awk '{print $2}')"
if [[ "$_pfx_wf" == "soleur-git-data-rehearsal-" && "$_pfx_drift" == "soleur-git-data-rehearsal-" ]]; then
  cases=$((cases + 1)); pass "the rehearsal prefix agrees in the dispatch workflow and the orphan sweep"
else
  cases=$((cases + 1)); fail "rehearsal prefix DRIFTED: workflow='${_pfx_wf}' drift-sweep='${_pfx_drift}'"
fi
# THE TERRAFORM COPY IS THE ONE THAT NAMES THE HOST, and it was shape-checked but never
# COMPARED to the two literals the sweeps match against. Measured (#7066 review): renaming
# rehearsal.tf's host to `soleur-gitdata-r2-rehearsal-${var.rehearsal_run_id}` kept this suite
# 39/0 while BOTH sweeps went on matching `soleur-git-data-rehearsal-` — against zero servers,
# each printing "teardown verified / no survivors" while a paying host with a LUKS volume ran
# on. A shape check cannot see a prefix change; only a comparison can.
if [[ "$_pfx_tf" == "${_pfx_wf}"* ]]; then
  cases=$((cases + 1)); pass "the Terraform host name starts with the prefix both sweeps match on (${_pfx_wf})"
else
  cases=$((cases + 1)); fail "the Terraform host name '${_pfx_tf}' does not start with the sweeps' prefix '${_pfx_wf}'" \
    "both orphan sweeps would match zero servers and report success while a rehearsal host runs"
fi
for _p in "$_pfx_wf" "$_pfx_drift"; do
  case "$_p" in
    *-) : ;;
    *) cases=$((cases + 1)); fail "rehearsal prefix '${_p}' has NO trailing hyphen — it would also match the production host soleur-git-data" ;;
  esac
done
if [[ "$_pfx_wf" == *- && "$_pfx_drift" == *- ]]; then
  cases=$((cases + 1)); pass "both prefixes carry the load-bearing trailing hyphen"
fi
# A FOURTH COPY (#7227 item 4): the evidence-capture script now refuses any --host-name that
# does not carry this prefix, so its regex is a consumer of the same literal and drifts the
# same way. Folded into this existing chain rather than given its own arm — the comparison
# here is already "every replica of one literal agrees", and a fourth comparand costs one
# extraction, where a parallel arm would duplicate the rationale and the mutation.
# ANCHORED ON THE `=~` CONDITION, NOT THE BARE LITERAL. The capture script names this prefix
# TWICE — once in the real `[[ ! "$HOST_NAME" =~ ^… ]]` test and once in the refusal message
# that explains it — so a bare-token grep is satisfied by the prose. Demonstrated: reverting
# the constraint to `^[A-Za-z0-9._-]+$` (re-admitting the production host) left this arm GREEN.
# Same class the confirm-token arm 30 lines above already documents, and the same class
# #7204's learning is named for. The runtime arm 6b in the capture suite is what actually
# caught the revert; this arm is the drift guard and must not be the one that lies.
_pfx_cap="$(grep -oE '=~[[:space:]]*\^soleur-git-data-rehearsal-' \
  "${ROOT}/scripts/followthroughs/git-data-rung2-evidence-capture.sh" | sed -n '1p' | sed 's/.*\^//')"
if [[ "$_pfx_cap" == "$_pfx_wf" ]]; then
  cases=$((cases + 1)); pass "the evidence-capture script's --host-name constraint pins the same rehearsal prefix"
else
  cases=$((cases + 1)); fail "the evidence-capture --host-name constraint does not pin the rehearsal prefix (got '${_pfx_cap:-none}', want '${_pfx_wf}')" \
    "Unconstrained, the capture script can be aimed at the production host soleur-git-data and project its boot telemetry into a PUBLIC Actions log."
fi
if [[ "$_pfx_tf" == *"rehearsal-\${var.rehearsal_run_id}"* ]]; then
  cases=$((cases + 1)); pass "the Terraform host name is prefix + run id (unique per rehearsal, so a leak cannot be adopted)"
else
  cases=$((cases + 1)); fail "the rehearsal host name is not prefix+run_id (got '${_pfx_tf}')"
fi

# ── 11. THE PARENT APPLY DOES NOT FIRE ON A REHEARSAL-ONLY EDIT (R10) ──────────────
if grep -qE '^[[:space:]]*-[[:space:]]*"!apps/web-platform/infra/rung2-rehearsal/\*\*"' "$APPLY_WF"; then
  cases=$((cases + 1)); pass "the parent apply's push filter EXCLUDES the rehearsal subdir (R10)"
else
  cases=$((cases + 1)); fail "apply-web-platform-infra.yml still fires on apps/web-platform/infra/** without excluding rung2-rehearsal/" \
    "a rehearsal-only edit would trigger a PRODUCTION apply of the parent root"
fi
# The module must NOT be excluded — the production host really does render from it, so an
# edit there is a genuine production change.
if grep -qE 'rung2-rehearsal' "$APPLY_WF" && ! grep -qE '!apps/web-platform/infra/modules' "$APPLY_WF"; then
  cases=$((cases + 1)); pass "modules/ is NOT excluded from the parent apply (the production host renders from it)"
else
  cases=$((cases + 1)); fail "the parent apply excludes modules/ — a real production render change would not trigger an apply"
fi

# ── 11b. PROVIDER VERSIONS ARE PINNED TO THE PARENT ROOT'S, NOT MERELY CONSTRAINED ──
#
# main.tf claims the rehearsal is "PINNED TO THE PARENT ROOT'S VERSIONS", and a `~> 1.49`
# CONSTRAINT does not deliver that — the LOCK does. Measured while building this: a fresh
# `terraform init` in the rehearsal root resolved hetznercloud/hcloud to 1.68.0 while the
# parent's lock pins 1.63.0, so the two roots would have rendered and attached under
# DIFFERENT provider versions while the ADR claimed they matched.
#
# Both sides extracted BY SHAPE from their own lock file; a hardcoded expectation here would
# pass while the parent moved. Compared over the INTERSECTION, since the parent legitimately
# carries providers this root does not (cloudflare, github, better-uptime).
_lock_par="$DIR/.terraform.lock.hcl"
_lock_reh="$REH/.terraform.lock.hcl"
if [[ ! -f "$_lock_par" || ! -f "$_lock_reh" ]]; then
  cases=$((cases + 1)); fail "a committed .terraform.lock.hcl is missing" "parent=${_lock_par} rehearsal=${_lock_reh}"
else
  _lock_ver() {  # $1=lockfile $2=provider path -> version
    awk -v p="provider \"registry.terraform.io/$2\" {" '
      index($0,p){i=1; next} i && /version[[:space:]]*=/{gsub(/[",]/,""); print $NF; exit}' "$1"
  }
  _drift=""; _checked=0
  for _prov in hetznercloud/hcloud hashicorp/random hashicorp/tls dopplerhq/doppler; do
    _pv="$(_lock_ver "$_lock_par" "$_prov")"
    _rv="$(_lock_ver "$_lock_reh" "$_prov")"
    [[ -z "$_pv" || -z "$_rv" ]] && continue
    _checked=$((_checked + 1))
    [[ "$_pv" != "$_rv" ]] && _drift="${_drift} ${_prov}(parent=${_pv},rehearsal=${_rv})"
  done
  # EXTRACTION FLOOR, reported directly (ADR-193 #1).
  if [[ "$_checked" -lt 4 ]]; then
    printf '\n[FATAL] anti-vacuity floor: provider-lock parity extraction found only %s shared provider(s), expected >= 4.\n' "$_checked" >&2
    printf '  The awk extraction drifted; an empty intersection makes the parity comparison vacuous.\n' >&2
    exit 1
  fi
  if [[ -z "$_drift" ]]; then
    cases=$((cases + 1)); pass "all ${_checked} shared provider versions are locked identically in both roots"
  else
    cases=$((cases + 1)); fail "provider-lock DRIFT between the rehearsal root and production:${_drift}" \
      "the rehearsal would render/attach under a different provider than the host it attests for"
  fi
fi

# ── 12. THE ORPHAN SWEEP EXISTS AND FAILS CLOSED ───────────────────────────────────
# `terraform plan` reports on resources IN STATE, so a host the rehearsal state has forgotten
# is invisible to every plan in this repository. Only Hetzner can see it.
#
# COMMENT-STRIPPED, like every other assertion in this file. Measured (#7066 review): these
# were the only two greps that read $DRIFT_WF raw, so replacing the whole sweep job body with
# `run: echo "noop"` while leaving a comment that named the job and the URL kept this suite
# 39/0 green — the guard was satisfied by prose describing the thing it had just lost.
DRIFT_CODE="$(mktemp -t gdr2drift.XXXXXXXX)" || exit 2
sed 's/^[[:space:]]*#.*$//; s/[[:space:]]#.*$//' "$DRIFT_WF" > "$DRIFT_CODE"
if grep -q 'rung2-rehearsal-orphan-sweep' "$DRIFT_CODE"; then
  cases=$((cases + 1)); pass "the scheduled drift workflow carries a rung-2 orphan sweep"
else
  cases=$((cases + 1)); fail "no rung-2 orphan sweep — a leaked rehearsal host would be invisible to every terraform plan"
fi
# Anchored on the CALL, not on a bare URL: the sweep now iterates resource kinds
# (servers/volumes/ssh_keys/firewalls) because a partial teardown strands volumes and the
# scratch Doppler config far more often than it strands the box.
if grep -qE 'api\.hetzner\.cloud/v1/\$\{_kind\}' "$DRIFT_CODE"; then
  cases=$((cases + 1)); pass "the sweep asks HETZNER, not terraform state (state cannot see what it has forgotten)"
else
  cases=$((cases + 1)); fail "the orphan sweep does not query the Hetzner API"
fi

# ── 14. THIS SUITE RUNS WHEN THE WORKFLOWS IT GUARDS ARE EDITED ────────────────────
#
# infra-validation.yml is `paths:`-filtered. Every assertion above reads one of three
# workflows, and NONE of the three was in that filter until #7025 -- so a PR editing only
# `git-data-rung2-rehearsal.yml` did not run the suite whose entire job is protecting it.
# PR #7094 ran it only incidentally, because it also touched apps/web-platform/infra/.
#
# That is the same defect the #6454 and #6178 comments in infra-validation.yml already
# describe ("the job that proves the gate works would be skipped by the very PR changing the
# gate") -- patched three times for other workflows and still open for this one. Derived from
# the SUITE's own variables rather than a hardcoded list, so adding a fourth workflow to this
# file reds here until its path is registered.
INFRA_VALIDATION_WF="${ROOT}/.github/workflows/infra-validation.yml"
if [[ ! -f "$INFRA_VALIDATION_WF" ]]; then
  cases=$((cases + 1)); fail "infra-validation.yml is missing — cannot verify this suite is registered against the workflows it reads"
elif ! command -v python3 >/dev/null 2>&1; then
  cases=$((cases + 1)); fail "python3 absent — the path-registration arm did NOT run" \
    "a gate that cannot run must not report success"
else
  # ASK THE OPERATIONAL QUESTION, not a textual one: "would a PR editing ONLY this file
  # trigger this workflow?" Ten mutations defeated the textual form and every one is
  # realistic: the path in a COMMENT (this file is dense with comments naming paths, so
  # deleting an entry while leaving its rationale comment read as registered); the path in
  # a `run:` body; `- "!<path>"`, GitHub's EXCLUSION idiom used two files away in
  # apply-web-platform-infra.yml, which makes the entry never fire while the substring is
  # still present; `paths:` renamed to `paths-ignore:`, inverting the filter for the WHOLE
  # workflow; and the three entries moved to a `push:` block, so the suite runs only after
  # merge — when the route is already broken.
  #
  # Matching against the PARSED pull_request filter with fnmatch closes all of them by
  # construction, and mirrors the in-repo instrument infra-validation.yml's own comment
  # block cites: apply-inngest-rls-workflow.test.sh's `routes()`.
  #
  # The guarded set is DERIVED by grepping this file's own `*_WF=` assignments — not a
  # restated triple. An earlier version hardcoded three variable NAMES while its comment
  # claimed derivation; adding a fourth `*_WF` left it reporting "all 3" and silently
  # uncovered, and pointing two vars at one file left it counting 3 distinct when there
  # were 2.
  _paths_probe="$(python3 - "$INFRA_VALIDATION_WF" "$0" <<'PY'
import fnmatch, os, re, sys, yaml

wf_file, suite_file = sys.argv[1], sys.argv[2]
d = yaml.safe_load(open(wf_file))
on = d.get(True) or d.get("on") or {}
pr = on.get("pull_request") or {}
declared = [str(x) for x in (pr.get("paths") or [])]

def routes(path):
    """Would a PR whose ONLY changed file is `path` trigger this workflow?"""
    if any(fnmatch.fnmatch(path, p[1:]) for p in declared if p.startswith("!")):
        return False                      # an explicit `!` exclusion wins
    return any(fnmatch.fnmatch(path, p) for p in declared if not p.startswith("!"))

# Derive the guarded workflows from the suite's OWN assignments.
src = open(suite_file).read()
guarded = set()
for m in re.finditer(r'^[A-Z_]*WF="\$\{ROOT\}/(\.github/workflows/[^"]+)"', src, re.M):
    guarded.add(m.group(1))

print("DECLARED=%d" % len(declared))
print("GUARDED=%d" % len(guarded))
for g in sorted(guarded):
    if not os.path.isfile(os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(wf_file))), g)):
        print("NOFILE=%s" % g)
    elif not routes(g):
        print("MISSING=%s" % g)
# NEGATIVE CONTROL: a path that must NOT route, so a filter that matched everything
# (paths-ignore, a stray "**") cannot satisfy this arm vacuously.
print("CONTROL_ROUTES=%d" % (1 if routes("README.md") else 0))
PY
)" || _paths_probe="PROBE_FAILED=1"
  _pguarded="$(printf '%s\n' "$_paths_probe" | sed -n 's/^GUARDED=//p')"
  _pmissing="$(printf '%s\n' "$_paths_probe" | sed -n 's/^MISSING=//p' | tr '\n' ' ')"
  _pnofile="$(printf '%s\n' "$_paths_probe" | sed -n 's/^NOFILE=//p' | tr '\n' ' ')"
  _pcontrol="$(printf '%s\n' "$_paths_probe" | sed -n 's/^CONTROL_ROUTES=//p')"
  if printf '%s' "$_paths_probe" | grep -c 'PROBE_FAILED=1' >/dev/null; then
    cases=$((cases + 1)); fail "could not parse infra-validation.yml's pull_request filter — refusing to read an unparseable filter as coverage"
  # EXTRACTION FLOOR, reported directly (ADR-193 #1). Kept in ITS ORIGINAL CHAIN POSITION:
  # an unparseable probe leaves _pguarded empty, so hoisting this above the PROBE_FAILED arm
  # would report a drifted extraction where the real fault is an unreadable filter.
  elif [[ "${_pguarded:-0}" -lt 3 ]]; then
    printf '\n[FATAL] anti-vacuity floor: derived only %s guarded workflow(s) from this suite own *_WF= assignments, expected >= 3.\n' "${_pguarded:-0}" >&2
    printf '  The extraction drifted; this arm would be comparing against an incomplete set and would pass over an unregistered workflow.\n' >&2
    exit 1
  elif [[ "${_pcontrol:-1}" -ne 0 ]]; then
    cases=$((cases + 1)); fail "NEGATIVE CONTROL FAILED: a PR touching only README.md would trigger infra-validation" \
      "the filter matches everything (paths-ignore, or a stray '**'), so this arm's pass would be vacuous"
  elif [[ -n "$_pnofile" ]]; then
    cases=$((cases + 1)); fail "a *_WF= assignment names a file that does not exist: ${_pnofile}" \
      "cannot verify registration for a workflow that is not on disk"
  elif [[ -z "$_pmissing" ]]; then
    cases=$((cases + 1)); pass "a PR editing ONLY any of the ${_pguarded} workflows this suite reads WOULD trigger infra-validation (parsed filter, negative control held)"
  else
    cases=$((cases + 1)); fail "editing ONLY these workflow(s) would NOT trigger infra-validation: ${_pmissing}" \
      "this suite guards them, so a PR changing one would skip the guard entirely — check for a missing entry, a '!' exclusion, paths-ignore, or a push-only block"
  fi
fi

# ── 20 (#7204). THE FAIL ARTIFACT MUST CARRY A CAUSE, NOT ONLY A VERDICT ───────────
#
# Rehearsal run 30649892865 reported `stage:luks_open level:fatal` and nothing else. The
# cause — mount(2) returning ESRCH — was in the same Better Stack row the whole time;
# HOST_SQL simply never projected it, so diagnosing a FAIL required hand-writing a new query.
# These arms pin the projection so the artifact stays self-diagnosing.
_CAP="${ROOT}/scripts/followthroughs/git-data-rung2-evidence-capture.sh"
if [[ -r "$_CAP" ]]; then
  # Slice HOST_SQL so a `detail` appearing anywhere else in the script (prose, the FAIL-arm
  # message) cannot satisfy these — cq-assert-anchor-not-bare-token.
  _hostsql="$(awk '/^HOST_SQL="/{f=1} f{print} f&&/FORMAT JSONEachRow"/{exit}' "$_CAP")"

  if printf '%s' "$_hostsql" | grep -cE "JSONExtractString\(raw,'detail'\)" >/dev/null; then
    cases=$((cases + 1)); pass "20a HOST_SQL projects detail"
  else
    cases=$((cases + 1)); fail "20a HOST_SQL does not project detail" \
         "A FAIL artifact then carries a verdict with no cause — the #7204 defect."
  fi
  if printf '%s' "$_hostsql" | grep -cE "JSONExtractString\(raw,'rc'\)" >/dev/null; then
    cases=$((cases + 1)); pass "20b HOST_SQL projects rc"
  else
    cases=$((cases + 1)); fail "20b HOST_SQL does not project rc" \
         "rc rides in \$TAGS, which the emitter concatenates at TOP LEVEL of the Better Stack body, so raw.rc resolves. It is the mount(8) exit status — 32 for the ESRCH class."
  fi

  # MUTATION for both: strip the projections and prove the arms flip. Without this the two
  # greps above are satisfied by any file that happens to contain the strings.
  _mut="$(printf '%s' "$_hostsql" | sed -E "/JSONExtractString\(raw,'(detail|rc)'\)/d")"
  if printf '%s' "$_mut" | grep -cE "JSONExtractString\(raw,'(detail|rc)'\)" >/dev/null; then
    cases=$((cases + 1)); fail "20c MUTATION did not land — the projections survived deletion" \
         "20a/20b certify nothing; re-anchor the slice."
  else
    cases=$((cases + 1)); pass "20c MUTATION lands (projections are deletable, so 20a/20b are real)"
  fi

  # ── D11: HOST_SQL's key set ⊆ the keys something actually EMITS ──────────────────
  # A static grep for `detail` proves the column is SELECTED, never that it is POPULATED:
  # rename the emitter's field and the SQL keeps selecting an always-empty column with this
  # suite still green. So every projected key must be traceable to a producer.
  #
  # Producers: cloud-init-git-data.yml's git-data-emit writes a FLAT Better Stack body
  # (message/stage/level/host_name/detail) with $TAGS concatenated at top level; tag keys
  # come from its callers — `rc=` from the luks_err trap, and the four assertion booleans
  # from git-data-bootstrap.sh's boot_complete emit.
  #
  # KNOWN EXCEPTION, enumerated rather than left as folklore: luks_mounted/repo_root/
  # hooks_path/provision are emitted ONLY on a stage:boot_complete row. They are structurally
  # empty on every FAIL row, so their presence in the projection is not evidence about how far
  # a failed boot got. #7204's source brief read four blanks as "died before mount" — the
  # `stage` tag is the only positional fact in a FAIL row.
  _emit_src="${DIR}/cloud-init-git-data.yml"
  _boot_src="${DIR}/git-data-bootstrap.sh"
  # (#8210) THE PRODUCER SET IS DERIVED, NOT ENUMERATED. It was this pair, which was exactly
  # the payload that called git-data-emit at the time; the boot-reopen unit pair added two more
  # callers (the script's success row and the OnFailure reporter's fatal), and their tags —
  # `action=`, `restarts=` — read as unproduced against a hardcoded pair. Deriving it from
  # "every payload file that calls the emitter" means the next caller enrols itself.
  _tag_srcs=()
  while IFS= read -r _f; do [[ -n "$_f" ]] && _tag_srcs+=("$_f"); done < <(
    grep -rlF 'git-data-emit' "${DIR}"/git-data-*.sh "${DIR}"/git-data-*.service "$_emit_src" 2>/dev/null | sort -u
  )
  [[ "${#_tag_srcs[@]}" -ge 3 ]] || _tag_srcs=("$_emit_src" "$_boot_src")
  # ANCHORED ON THE EMISSION SITE, not on a bare-token scan of two whole files. The previous
  # form `grep -cE "\"${_k}\"|${_k}="` was satisfied by shell locals and prose: renaming the
  # Better Stack `detail` field to `diag` — which makes JSONExtractString(raw,'detail')
  # permanently empty — still matched 3x via `_detail=` in luks_err and via `"detail"` in the
  # SENTRY body, a channel HOST_SQL never reads. `rc` matched 16x, mostly `rc=$?` locals and
  # a comment reading "measured: dash rc=2". The arm whose stated purpose is "a static grep
  # proves the column is SELECTED, never that it is POPULATED" reproduced exactly that.
  #
  # A key is PRODUCED iff it appears either:
  #   (a) as a field of the BETTER STACK body — the `--data-raw` line, which is what
  #       betterstack-query.sh reads (the Sentry body nests under "tags" and is NOT queried), or
  #   (b) as a k=v TAG ARGUMENT at a git-data-emit call site, i.e. the literal `"<key>=`.
  # The body is a shell-escaped JSON literal (\"detail\":\"$DETAIL\"), so strip backslashes
  # before matching — otherwise every field reads as unproduced and 20d fails CLOSED on a
  # correct emitter, which is the opposite error but still a broken gate.
  _bs_body="$(grep -F -- '--data-raw' "$_emit_src" 2>/dev/null | tr -d '\\' || true)"
  if [[ -z "$_bs_body" ]]; then
    cases=$((cases + 1)); fail "20d could not locate the emitter's --data-raw line in ${_emit_src}" \
         "The producer scan has no anchor; treating that as 'all keys produced' would be the fail-open this arm exists to close."
  else
  _unproduced=""
  while IFS= read -r _k; do
    [[ -n "$_k" ]] || continue
    _in_body=$(printf '%s\n' "$_bs_body" | grep -cF -- "\"${_k}\":" || true)
    _in_tags=$(cat "${_tag_srcs[@]}" 2>/dev/null | grep -cF -- "\"${_k}=" || true)
    [[ "${_in_body:-0}" -ge 1 || "${_in_tags:-0}" -ge 1 ]] || _unproduced="${_unproduced} ${_k}"
  done < <(printf '%s' "$_hostsql" | sed -nE "s/.*JSONExtractString\(raw,'([a-z_]+)'\).*/\1/p" | sort -u)
  if [[ -z "$_unproduced" ]]; then
    cases=$((cases + 1)); pass "20d every HOST_SQL key is produced by the emitter body or a tag argument"
  else
    cases=$((cases + 1)); fail "20d HOST_SQL projects key(s) nothing emits:${_unproduced}" \
         "An always-empty column reads as 'the host did not report it' rather than 'we never asked correctly'. Either wire the producer or drop the column."
  fi
  fi
  # LOOSENESS CONTROL — `_detail` is a real shell local in luks_err (`_detail="$GIT_DATA_...`)
  # and is NOT an emitted field. Under the old bare-token scan it matched and would have been
  # reported as produced; under the anchored scan it must not. A maximally-implausible token
  # (`zzz_no_such_field`) could only ever prove the scan is not matching literally everything —
  # it cannot detect looseness against locals or prose, which is the actual failure mode.
  _ctl_body=$(printf '%s\n' "$_bs_body" | grep -cF -- '"_detail":' || true)
  _ctl_tags=$(cat "$_emit_src" "$_boot_src" 2>/dev/null | grep -cF -- '"_detail=' || true)
  _ctl_loose=$(cat "$_emit_src" "$_boot_src" 2>/dev/null | grep -cE '"_detail"|_detail=' || true)
  if [[ "${_ctl_body:-0}" -eq 0 && "${_ctl_tags:-0}" -eq 0 && "${_ctl_loose:-0}" -ge 1 ]]; then
    cases=$((cases + 1)); pass "20e LOOSENESS control: a shell local (_detail) is correctly NOT counted as a producer"
  else
    cases=$((cases + 1)); fail "20e LOOSENESS control failed (body=${_ctl_body:-?} tags=${_ctl_tags:-?} loose=${_ctl_loose:-?})" \
         "Expected: _detail present in the files (loose>=1) but NOT counted as an emitted field (body=0, tags=0). A non-zero body/tags means 20d's scan is still matching locals; loose=0 means the control itself no longer exercises anything."
  fi
else
  cases=$((cases + 1)); fail "20 capture script not readable at ${_CAP}"
  cases=$((cases + 1)); fail "20: skipped (capture script missing)"; cases=$((cases + 1)); fail "20: skipped (capture script missing)"
  cases=$((cases + 1)); fail "20: skipped (capture script missing)"; cases=$((cases + 1)); fail "20: skipped (capture script missing)"
fi

# ── Accounting conservation (ADR-193 #3) ───────────────────────────────────────────
# ORDERED BEFORE THE FLOOR (ADR-193 #4). A neutered pass()/fail() deflates the verdict counts
# while `cases` keeps its full value, so on that fault BOTH checks can trip — and whichever
# runs first is the diagnosis the operator reads. Conservation first makes the run say "a
# verdict was discarded" instead of the misleading "arms were deleted".
#
# The floor catches "no assertions RAN". It cannot catch "assertions ran and their verdicts
# were DISCARDED": `cases` keeps its full value when fail() is a no-op. Every assertion
# records exactly one verdict, so passes+fails MUST equal cases, and the identity is
# non-tautological only because `cases` moves at the CALL SITE rather than inside the verdict
# helpers.
#
# Reported with `printf >&2` + `exit 1` DIRECTLY, never through fail(). A check that reports
# by calling the verdict helper increments the very counter the exit status reads, so
# neutering fail() silences the rows AND the check meant to notice the silence. The literal
# `[FATAL] accounting` is load-bearing — guard-vacuity-floor's ARM 10 builds its conservation
# population by grepping that exact string (#7588).
# (#7460) MOVED BELOW EVERY ARM. It used to sit here, ABOVE the arms this PR appended, so
# those four were outside its coverage entirely: replacing an arm's whole verdict with a bare
# `passes=$((passes + 1))` -- the exact fails->passes swap that bit PR A -- left the suite at
# 75/0 green, because conservation had already been evaluated before the arm ever ran. A check
# that runs before the last assertion only ever conserves the assertions that predate it.

if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf '\n[FATAL] accounting: passes+fails (%d) != cases (%d).\n' \
    "$((passes + fails))" "$cases" >&2
  if [[ $((passes + fails)) -lt "$cases" ]]; then
    printf '  An assertion was counted but its verdict was not recorded — that is what a neutered pass()/fail() looks like.\n' >&2
  else
    printf '  A verdict was recorded at a call site with no `cases=$((cases + 1))` before it. This is a harness bug, not a product failure: add the increment at that call site.\n' >&2
  fi
  printf '\n=== git-data-rung2-rehearsal: %d passed, %d failed (%d cases) ===\n\n' "$passes" "$fails" "$cases"
  exit 1
fi

# ── Minimum-cardinality floor (ADR-193 #1) ─────────────────────────────────────────
# A floor, not an equality: developer-incremented, so `-eq` would redden the suite on every
# legitimately added arm and train the next person to bump it unread.
#
# READS `cases`, NOT `passes + fails`. The derived total was the ADR-193 §3 tautology in its
# sharpest form, and it reported by doing `fails=$((fails + 1))` and falling through to the
# trailer — so with the assertion machinery neutered the floor "fired" into a counter nobody
# read before exit, and the suite printed a clean total and exited 0. A floor enforced through
# the suspect cannot witness the suspect, so this one reports `printf >&2` + `exit 1` directly.
#
# RAISED 65 -> 70 WITH THE ARMS THAT MADE IT NECESSARY (#7204: arms 20a-20e — HOST_SQL
# projects detail and rc, the projections are deletable so those greps are real, and every
# projected key is traceable to a producer with an unproduced-key control).
#
# RAISED 28 -> 39 -> 43 -> 65 WITH THE ARMS THAT MADE IT NECESSARY (#7025 R7; the 43 -> 56
# step is the behavioural capture-poll block, arms 13/13b/13c/13d/13e). At 28 the slack had grown
# to exceed the work it was guarding: deleting arms 6, 7, 7b, 7c and 7d — every arm that
# compares the two roots, i.e. the suite's entire reason for existing — landed on exactly 28
# and printed `ok anti-vacuity floor: 28 assertions ran`, exit 0. Measured. A floor that does
# not move with the suite only ever guards the work that predates it, and the deletion it
# most needs to catch is the one that removes the arms someone just argued for.
#
# ── ARMS 72–75 (#7460): the baked ingest token's bindings ──────────────────────────
#
# 5.5 RESIDENCY. The issue asks for an assertion that trips red if the credential's scope is
# later narrowed. Targeted at the TERRAFORM DECLARATION rather than at a live Doppler config:
# this suite is hermetic (no credentials, runs on every PR and in CI) and must not read a
# live config — the host was born 2026-09-14, but the declaration is what a PR can change.
_luks_tf="${DIR}/git-data-luks.tf"
_bs_res="$(sed 's/[[:space:]]#.*$//' "$_luks_tf" 2>/dev/null \
  | awk '/^resource "doppler_secret" "git_data_betterstack_logs_token"/{f=1} f{print} f&&/^}/{exit}')"
cases=$((cases + 1))
# name+config alone is not SCOPE, which is what the issue asked for. Measured: rescoping
# `project` to another Doppler project, or replacing `value` with a placeholder literal, both
# left this arm green. `ignore_changes = [value]` is the load-bearing one -- baked copy and
# Doppler copy come from the SAME variable, so that single line is the entire reason a Better
# Stack rotation "degrades coverage rather than breaking it". Delete it and the next apply
# silently restores the stale token on BOTH paths, with BS_TOKEN_SOURCE=env suppressing the
# 5.3 mirror: total darkness, green rehearsal. Nothing else in the repo pins it.
_res_ok=1
for _need in 'name[[:space:]]*=[[:space:]]*"BETTERSTACK_LOGS_TOKEN"' \
             'config[[:space:]]*=[[:space:]]*doppler_config\.git_data_prd\.name' \
             'project[[:space:]]*=[[:space:]]*doppler_config\.git_data_prd\.project' \
             'value[[:space:]]*=[[:space:]]*var\.git_data_betterstack_logs_token' \
             'ignore_changes[[:space:]]*=[[:space:]]*\[value\]'; do
  [[ "$(grep -cE "$_need" <<<"$_bs_res" || true)" -ge 1 ]] || _res_ok=0
done
if [[ "$_res_ok" -eq 1 ]]; then
  pass "git-data-luks.tf still provisions BETTERSTACK_LOGS_TOKEN into the git-data prd config, unrescoped, from the shared var, with ignore_changes"
else
  fail "git-data-luks.tf still provisions BETTERSTACK_LOGS_TOKEN into the git-data prd config, unrescoped, from the shared var, with ignore_changes" \
       "renamed, rescoped to another project/config, given a placeholder value, or lost ignore_changes = [value]"
fi

# 5.6a THE DIVERGENCE ALLOWLIST MUST NOT HAVE GROWN. Adding betterstack_logs_token to it would
# permit a rehearsal that shipped its stage markers to a DIFFERENT sink than production while
# still producing hash-valid evidence — the one thing the allowlist exists to refuse.
#
# (#7772, D1) THE PREMISE'S WORDING CHANGED; THE PIN DID NOT. This arm used to be justified as
# "prod and rehearsal share one sink", meaning the SHARED source 2457081. Since item 1 they
# share git-data's OWN source (2734275) instead — a different sink, still exactly one, so the
# assertion this arm makes is unchanged and the allowlist is NOT widened. The briefing framed
# this as widen-or-weaken; it is neither. What made that possible is renaming the rehearsal
# root's variable in lockstep: this root resolves inputs by Doppler name transformation, so
# re-pointing prod alone would have left the rehearsal on the shared credential while every
# structural arm here stayed green.
# Asserted
# as ABSENCE of this name, not as an exact-set pin: the set legitimately changes for identity
# vars, and pinning it whole here would duplicate the gate's own authority.
# NO `head -1`. Shell assignment is LAST-WINS, so reading only the first occurrence let a
# second assignment -- or a `+=` append -- put the name in the effective allowlist while this
# arm kept reading a clean first line. Measured: appending one line survived the arm.
_allow="$(grep -oE 'GIT_DATA_RUNG2_DIVERGENCE_ALLOWLIST(\+)?=("[^"]*"|[^[:space:]]+)' "$GATE" || true)"
cases=$((cases + 1))
if [[ -n "$_allow" ]] && ! grep -q 'betterstack_logs_token' <<<"$_allow"; then
  pass "betterstack_logs_token is NOT a declarable divergence (prod and rehearsal share one sink)"
else
  fail "betterstack_logs_token is NOT a declarable divergence (prod and rehearsal share one sink)" \
       "allowlist=${_allow:-<not found>}"
fi

# 5.6b STRUCTURAL PARITY, and the plan is honest that this is weaker than value equality.
# The gate refuses DECLARED divergences; nothing asserts the two roots pass the same VALUE, and
# a value assertion is not implementable here — the value is a secret resolved at apply time and
# this suite must never read it. What IS checkable: each root passes its OWN root variable into
# the module, and both root variables are declared with NO default, so neither can silently fall
# back to something else. That is the same binding sentry_dsn already has. The residual is
# tracked (render-arg values are bound by declaration, not by the evidence).
_prod_tf="${DIR}/git-data.tf"
_reh_tf="${DIR}/rung2-rehearsal/rehearsal.tf"
cases=$((cases + 1))
# `grep -cE`, NOT `grep -qE` ON A PIPE. Under `set -o pipefail` a piped `grep -q` that matches
# EARLY closes the pipe, the producer takes SIGPIPE (141), and pipefail propagates it — so a real
# match reads as a MISS. Measured here: both predicates return 1 standalone and the arm still
# failed. `-c` reads all input, so there is no early close. (#6649 documents this class.)
# SCOPED TO THE MODULE BLOCK. Grepping the whole file measured "this line appears somewhere",
# not "the root passes it into the module": moving the assignment into a top-level `locals`
# block left this arm green while its named property was false, and two PRE-EXISTING arms were
# what actually caught it.
_modblk() {  # $1 = root .tf ; prints the git-data-userdata module block only
  sed 's/[[:space:]]#.*$//' "$1" \
    | awk '/^module "/{blk=""; inb=1} inb{blk=blk $0 ORS} inb&&/^}/{inb=0; if (blk ~ /git-data-userdata/) printf "%s", blk}'
}
_prod_blk="$(_modblk "$_prod_tf")"; _reh_blk="$(_modblk "$_reh_tf")"
[[ -n "$_prod_blk" && -n "$_reh_blk" ]] || { _prod_blk=""; _reh_blk=""; }
_prod_pass="$(grep -cE '^[[:space:]]*betterstack_logs_token[[:space:]]*=[[:space:]]*var\.git_data_betterstack_logs_token[[:space:]]*$' <<<"$_prod_blk" || true)"
_reh_pass="$(grep -cE '^[[:space:]]*betterstack_logs_token[[:space:]]*=[[:space:]]*var\.git_data_betterstack_logs_token[[:space:]]*$' <<<"$_reh_blk" || true)"
if [[ "$_prod_pass" -ge 1 && "$_reh_pass" -ge 1 ]]; then
  pass "both roots pass their own var.git_data_betterstack_logs_token into the module"
else
  fail "both roots pass their own var.git_data_betterstack_logs_token into the module" \
       "one root hardcodes it, renames it, or does not pass it at all"
fi

# NO DEFAULT on either root variable. A default is how the two roots silently diverge: one
# resolves from Doppler, the other falls back to a literal, and every structural check above
# still passes.
_novar_default() {  # $1 = variables.tf path ; 0 = no default declared
  local _blk _n
  _blk="$(sed 's/[[:space:]]#.*$//' "$1" \
    | awk '/^variable "git_data_betterstack_logs_token"/{f=1} f{print} f&&/^}/{exit}')"
  # `-n "$_blk"` FIRST. An absent variable block is an empty string, which has zero `default`
  # lines and so PASSED -- "neither root declares a default" was satisfied by "neither root
  # declares the variable". Measured: deleting the block from BOTH roots left 75/0 green.
  [[ -n "$_blk" ]] || return 1
  _n="$(grep -cE '^[[:space:]]*default[[:space:]]*=' <<<"$_blk" || true)"
  [[ "$_n" -eq 0 ]]
}
cases=$((cases + 1))
if _novar_default "${DIR}/variables.tf" && _novar_default "${DIR}/rung2-rehearsal/variables.tf"; then
  pass "neither root declares a default for git_data_betterstack_logs_token (no silent fallback)"
else
  fail "neither root declares a default for git_data_betterstack_logs_token (no silent fallback)" \
       "a default lets one root resolve a different value while every structural check still passes"
fi

# RAISED 70 -> 71 WITH THE ARM THAT MADE IT NECESSARY (#7227 item 4): arm 10's comparison
# chain gained a FOURTH replica of the rehearsal prefix — the evidence-capture script's
# `--host-name` constraint, which is now a consumer of the same literal and drifts the same
# way. Folded into the existing chain rather than given its own arm plus mutation, because
# that chain's whole property is already "every replica of one literal agrees".
# 70 + 1 = 71. Measured: 71 passed, 0 failed.
#
# RAISED 71 -> 75 (#7460): four arms binding the baked ingest token — its Doppler residency, its
# ABSENCE from the divergence allowlist, both roots passing their own root variable, and neither
# root declaring a default. 71 + 4 = 75. Measured: 75 passed, 0 failed.
# ── INSTRUMENT SELF-TEST (#7772 review) ───────────────────────────────────────────
# THIS SUITE'S FLOOR IS DENOMINATED IN A THIRD COUNTER AND CANNOT SEE EITHER HELPER. `cases` is
# incremented at each arm, independently of pass() and fail(), so a neutered fail() leaves the
# floor perfectly satisfied. Measured against a real injected regression (`default = ""` added
# to git_data_betterstack_logs_token in rung2-rehearsal/variables.tf, which reds one arm):
#
#   fail() { passes=$((passes + 1)); ... }  -> 75 passed, 0 failed, rc=0 — BYTE-IDENTICAL to a
#                                              clean run
#   fail() { :; }                           -> 74 passed, 0 failed, rc=0, and the floor still
#                                              printed `ok anti-vacuity floor: 75 assertions ran`
#
# The second case prints `74` and `75` on adjacent lines and nothing compares them. Both checks
# below close that: the canary proves the helpers still dispatch, and the reconciliation proves
# every counted case actually reached one of them.
_can_p0=$passes; _can_f0=$fails
pass "CANARY — instrument self-test, not a real assertion" >/dev/null
fail "CANARY — instrument self-test, not a real failure" >/dev/null
if [[ "$passes" -ne $((_can_p0 + 1)) || "$fails" -ne $((_can_f0 + 1)) ]]; then
  printf '\n[FATAL] CANARY: driving pass()/fail() once each moved passes %d->%d (want +1) and fails %d->%d (want +1).\n' \
    "$_can_p0" "$passes" "$_can_f0" "$fails" >&2
  printf '  An assertion helper has been neutered. The cases floor below counts a SEPARATE\n' >&2
  printf '  variable and is structurally blind to this.\n' >&2
  exit 1
fi
passes=$_can_p0; fails=$_can_f0

# RECONCILIATION: every counted case must have reached exactly one helper. Without this, a
# no-op fail() shows up only as a silent one-per-failure gap between `passes + fails` and
# `cases` — printed, adjacent, and compared by nobody.
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf '\n[FATAL] accounting: %d passed + %d failed = %d, but %d case(s) were counted.\n' \
    "$passes" "$fails" "$((passes + fails))" "$cases" >&2
  printf '  Every arm increments `cases` and then calls pass() or fail(). A gap means an arm\n' >&2
  printf '  counted itself and reached neither helper — an assertion that ran and said nothing.\n' >&2
  exit 1
fi

# ── (#7855) THE TRANSIENT SUMMARY MUST DISCRIMINATE, NOT SEND THE OPERATOR LOOKING ───────
#
# The capture now pairs its target read with a control read against a different source, so a
# failed read resolves to one of three states with three different next actions — and two of
# them are not about the rehearsal host at all. Before this, all three printed one sentence
# telling the operator to go and read the capture log to work out which had happened. Run
# 33888071954 was the dark-warehouse case and burned twenty attempts saying nothing.
#
# ANCHORED ON THE SENTENCE THE CAPTURE ACTUALLY EMITS. These three literals are the contract
# between the two files: the capture prints them, the workflow greps for them. A drift in
# either direction silently restores the single-sentence behaviour, so both sides are pinned
# here and in tests/scripts/test-git-data-rung2-evidence-capture.sh.
CAPTURE_SH="${ROOT}/scripts/followthroughs/git-data-rung2-evidence-capture.sh"
for _phrase in 'DARK FOR EVERY PRODUCER' 'NEVER STORED A ROW' 'CONTROL READ ALSO FAILED'; do
  cases=$((cases + 1))
  if grep -qF "$_phrase" "$WF" && grep -qF "$_phrase" "$CAPTURE_SH"; then
    pass "TRANSIENT state '${_phrase}' is emitted by the capture AND branched on by the workflow"
  else
    fail "TRANSIENT state '${_phrase}' is not pinned on both sides" \
         "capture=$(grep -cF "$_phrase" "$CAPTURE_SH") workflow=$(grep -cF "$_phrase" "$WF")"
  fi
done

# PAIRING, not just presence. The loop above asserts each phrase exists on both sides and the
# check below asserts the headings are distinct — but neither pins WHICH phrase gates WHICH
# heading. Swap two and every assertion stays green while the operator is handed the wrong next
# action, and the actions genuinely differ (wait on #7811 / check the source name / the query
# path is the suspect). Assert that each phrase's grep is followed by the heading that matches it.
declare -A _pair=(
  ['DARK FOR EVERY PRODUCER']='dark for EVERY producer'
  ['NEVER STORED A ROW']='never stored a row'
  ['CONTROL READ ALSO FAILED']='instrument itself is unusable'
)
for _ph in "${!_pair[@]}"; do
  cases=$((cases + 1))
  # The heading echo is the first `### Rung-2 rehearsal: TRANSIENT` line AFTER the phrase's grep.
  _got=$(awk -v ph="$_ph" '
    index($0, ph) && /grep -q/ { hunting = 1; next }
    hunting && /### Rung-2 rehearsal: TRANSIENT/ { print; exit }
  ' "$WF")
  if [[ "$_got" == *"${_pair[$_ph]}"* ]]; then
    pass "TRANSIENT branch '${_ph}' gates the heading that matches it"
  else
    fail "TRANSIENT branch '${_ph}' gates the WRONG heading" "got: ${_got:-<none>}"
  fi
done

# D1: THE BRANCHES MUST READ THE FILE THE CAPTURE WRITES. All three greps are
# `grep -q ... 2>/dev/null`, so a wrong path is permanently false and every run falls through to
# the generic `else` -- the exact pre-#7855 behaviour, restored silently, with the suite green.
# Nothing tied the reader's path to the writer's until this arm.
cases=$((cases + 1))
_cap_written=$(grep -oE 'tee /tmp/[A-Za-z0-9_/.-]+' "$WF" | sed -n '1p' | awk '{print $2}')
_cap_read=$(grep -oE "grep -q '[^']+' /tmp/[A-Za-z0-9_/.-]+" "$WF" | grep -oE '/tmp/[A-Za-z0-9_/.-]+' | sort -u)
_cap_read_n=$(printf '%s\n' "$_cap_read" | grep -c . || true)
if [[ -n "$_cap_written" && "$_cap_read_n" -eq 1 && "$_cap_read" == "$_cap_written" ]]; then
  pass "the TRANSIENT branches read the capture log the workflow actually writes (${_cap_written})"
else
  fail "capture-log path drift: workflow writes '${_cap_written:-<none>}' but the branches read '${_cap_read:-<none>}' (${_cap_read_n} distinct)"
fi

# The three branches must produce THREE DIFFERENT headings. Identical headings would satisfy
# the greps above while restoring exactly the single-sentence behaviour this replaces.
cases=$((cases + 1))
_n_head=$(grep -cE '^\s*echo "### Rung-2 rehearsal: TRANSIENT' "$WF")
_n_uniq=$(grep -oE '^\s*echo "### Rung-2 rehearsal: TRANSIENT[^"]*' "$WF" | sort -u | wc -l)
if [[ "$_n_head" -ge 4 && "$_n_head" -eq "$_n_uniq" ]]; then
  pass "each TRANSIENT branch carries a distinct heading (${_n_head} branches, ${_n_uniq} distinct)"
else
  fail "TRANSIENT headings are not distinct" "branches=${_n_head} distinct=${_n_uniq}"
fi

# ══ (#8210) THE REBOOT ARM ═════════════════════════════════════════════════════════
#
# The birth boot proves nothing about the SECOND boot: cloud-init's runcmd opens the mapper once
# per instance, so a first boot passes whether or not anything would reopen it. These arms pin
# the wiring that makes the reboot claim measured rather than asserted.

# (a) BOTH rcs gate the upload. Gating on capture_rc alone would publish evidence from a
# rehearsal whose host never reopened its mapper — the exact artifact the arm exists to refuse.
cases=$((cases + 1))
if grep -qE "steps\.reboot_probe\.outputs\.reboot_rc == '0'" "$WF"; then
  pass "the evidence upload gates on the reboot probe's rc as well as the capture's"
else
  fail "the evidence upload does not gate on steps.reboot_probe.outputs.reboot_rc == '0'" \
    "evidence that the birth booted but the mapper never reopened unattended must not be publishable"
fi
cases=$((cases + 1))
_upload_if=$(awk '/name: Upload the evidence file as an artifact/{f=1} f&&/^        if:/{print; exit}' "$WF")
if [[ "$_upload_if" == *"capture_rc == '0'"* && "$_upload_if" == *"reboot_rc == '0'"* ]]; then
  pass "both rcs are ANDed on the upload step itself, not merely present somewhere in the file"
else
  fail "the upload step's own if: does not carry both rcs" "got: ${_upload_if:-<none>}"
fi

# (b) EXACT-NAME RESOLUTION. A prefix match would resolve the PRODUCTION host (whose name is the
# prefix without the run id) or a leftover survivor from an earlier rehearsal, and this step
# POWER-CYCLES what it resolves.
cases=$((cases + 1))
_reset_body=$(awk '/id: reset$/{f=1} f{print} f&&/^      - name: Probe the unattended reopen/{exit}' "$WF")
if [[ -n "$_reset_body" ]] \
   && grep -qF 'servers?name=${REHEARSAL_HOST}' <<<"$_reset_body" \
   && grep -qF 'select(.name == $n)' <<<"$_reset_body"; then
  pass "the reset step resolves its target by EXACT name (server?name= plus an == filter)"
else
  fail "the reset step does not resolve by exact name" \
    "a startswith(prefix) resolution reaches soleur-git-data and any survivor; this step resets what it resolves"
fi
cases=$((cases + 1))
if grep -vE '^\s*#' <<<"$_reset_body" | grep -cF 'startswith' >/dev/null; then
  fail "the reset step uses a prefix match" "$_reset_body"
else
  pass "the reset step carries no prefix match"
fi
cases=$((cases + 1))
if grep -qE 'if \[\[ "\$n" -ne 1 \]\]' <<<"$_reset_body"; then
  pass "the reset step refuses unless EXACTLY one server resolved"
else
  fail "the reset step does not assert exactly one resolved id" "zero or many must both refuse"
fi

# (c) ORDER: the `since` timestamp is recorded BEFORE the reset POST. Taken afterwards it can
# land after the host has already booted and emitted, so the probe's window would exclude the
# very row it looks for and every healthy reset would read TRANSIENT.
cases=$((cases + 1))
_since_at=$(grep -n 'RUNG2_REBOOT_SINCE=\$(date' <<<"$_reset_body" | sed -n '1p' | cut -d: -f1)
_post_at=$(grep -n 'actions/reset"' <<<"$_reset_body" | sed -n '1p' | cut -d: -f1)
if [[ -n "$_since_at" && -n "$_post_at" && "$_since_at" -lt "$_post_at" ]]; then
  pass "RUNG2_REBOOT_SINCE is recorded BEFORE the reset POST (line ${_since_at} < ${_post_at})"
else
  fail "RUNG2_REBOOT_SINCE is not recorded before the reset POST" "since=${_since_at:-none} post=${_post_at:-none}"
fi

# (d) A HARD reset, not a graceful reboot: the ext4 journal replay on the mapper is part of what
# this arm measures, and an ACPI shutdown leaves whether systemd unmounted cleanly unanswered.
cases=$((cases + 1))
if grep -qF 'actions/reset' <<<"$_reset_body" && ! grep -qE 'actions/(reboot|shutdown)' <<<"$_reset_body"; then
  pass "the reset step uses the HARD reset action, never reboot/shutdown"
else
  fail "the reset step does not use actions/reset exclusively" "$_reset_body"
fi

# (e) THE SETTLE. boot_complete fires before cloud-final claims its scripts-user semaphore; a
# reset inside that window re-runs the whole runcmd on the next boot, so the mapper would be
# reopened by the BIRTH heredoc rather than by the unit under test and the arm would pass
# without the unit existing.
cases=$((cases + 1))
_settle=$(awk '/name: Settle before the reset/{f=1} f{print} f&&/^      - name: Hard-reset/{exit}' "$WF")
# Read the VALUE and compare numerically, rather than matching a 3-digit shape: a shape match
# reports "no settle step" for a settle that was merely shortened, which is the likelier drift
# and the one whose message would misdirect. `${_settle_s:-0}` keeps a missing step at 0 rather
# than making this arm itself a syntax error under set -u.
_settle_s=$(grep -oE '^\s*sleep [0-9]+$' <<<"$_settle" | grep -oE '[0-9]+' | sed -n '1p')
if [[ "${_settle_s:-0}" -ge 100 ]]; then
  pass "a settle of >= 100s precedes the reset (${_settle_s}s)"
else
  fail "the settle before the reset is ${_settle_s:-absent}, not >= 100s" \
    "a reset before cloud-final claims its semaphore replays the whole runcmd, so the birth heredoc — not the unit under test — would reopen the mapper"
fi

# (f) THE PROBE calls the capture script's reboot mode with the recorded timestamp — not a
# freshly computed one, which would silently re-open the window after the boot.
cases=$((cases + 1))
_probe=$(awk '/id: reboot_probe$/{f=1} f{print} f&&/reboot_rc=/{exit}' "$WF")
if grep -qF -- '--reboot-since "${RUNG2_REBOOT_SINCE}"' <<<"$_probe" \
   && grep -qF 'git-data-rung2-evidence-capture.sh' <<<"$_probe"; then
  pass "the probe runs the capture script in --reboot-since mode with the recorded timestamp"
else
  fail "the probe does not call the capture script with the recorded --reboot-since" "${_probe:-<step not found>}"
fi
cases=$((cases + 1))
if grep -qE '^\s*\[\[ "\$rc" -ne 2 \]\] && break$' <<<"$_probe"; then
  pass "the probe's poll treats 0 and 1 as terminal and retries only 2"
else
  fail "the probe's poll does not stop on a terminal verdict" "retrying a FAIL turns a finding into a timeout"
fi

# (f2) THE ACK DECISION IS EMITTED EXACTLY ONCE, AFTER THE RESET AND REPLACE PROBES (#8010, #5274).
#
# git_data_rung2_rehearsal_gate HOLDs on an UNAVAILABLE Sentry cross-check unless the operator
# appends `RUNG2_SENTRY_CROSSCHECK_ACK=<this run id>:<reason>`. Whether that is needed depends
# on a value only this run can see -- the evidence is an artifact, not a commit -- so the run
# has to answer it rather than print a conditional for the operator to evaluate. EXACTLY ONE
# line is the property: two would mean the operator picks, and zero means they go and look.
#
# EXECUTED, not grepped. The step has three branches and a CR/LF strip; a text guard would pass
# against a body that emits both lines, or against one whose strip was deleted ($GITHUB_STEP_
# SUMMARY is line-oriented, so a single CR from the evidence file splits the line in two).
# The body is extracted by `id: sentry_ack` -- free-text names have no consumers, ids do.
_ack_body="$(mktemp -t gdr2ack.XXXXXXXX)" || exit 2
python3 - "$WF" "$_ack_body" <<'ACKPY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
step = next((s for s in d["jobs"]["rehearse"]["steps"] if s.get("id") == "sentry_ack"), None)
if step is None or not step.get("run"):
    sys.exit(3)
open(sys.argv[2], "w").write(step["run"])
ACKPY
_ack_x=$?
if [[ "$_ack_x" -ne 0 || ! -s "$_ack_body" ]]; then
  cases=$((cases + 1))
  fail "could not extract the ack-decision step body keyed on 'id: sentry_ack'" \
    "an empty extraction must FAIL, never silently skip: this step is the only place the run tells the operator whether the gate needs an acknowledgement"
else
  # `bash -n` ON THE EXTRACTED SNIPPET, never on the YAML (task 3.11): `bash -n` over a
  # workflow file parses YAML as shell and reports nothing useful in either direction.
  cases=$((cases + 1))
  if bash -n "$_ack_body" 2>/dev/null; then
    pass "the ack-decision run: body is syntactically valid bash (bash -n on the extracted snippet)"
  else
    fail "the ack-decision run: body does not parse as bash" "$(bash -n "$_ack_body" 2>&1 | head -3)"
  fi

  # Shares the body's hardcoded /tmp/rung2 with the capture arms above, so it clears it first
  # and cannot run concurrently with them or with a real dispatch on the same runner.
  _ACK_ROOT="$(mktemp -d -t gdr2ackr.XXXXXXXX)" || exit 2
  # $1 = boot #1's verdict (RUNG2_SENTRY_CROSSCHECK), or __NOFILE__ for no evidence file at all;
  # $2 = boot #2's (RUNG2_REPLACE_SENTRY_CROSSCHECK, #5274), default CLEAN, __NONE__ to omit the
  # line. Echoes the summary file path.
  _ack_run() {
    local v="$1" v2="${2:-CLEAN}" od
    od="$(mktemp -d -p "$_ACK_ROOT" ack.XXXXXXXX)" || return 2
    rm -rf /tmp/rung2; mkdir -p /tmp/rung2
    if [[ "$v" != "__NOFILE__" ]]; then
      # A TRAILING CR IS PLANTED DELIBERATELY. The evidence is written by a script whose reads
      # cross two HTTP APIs; a CR that reaches $GITHUB_STEP_SUMMARY splits the ack line, and
      # the strip is what this fixture makes load-bearing.
      printf 'RUNG2_BOOT_REHEARSAL=PASS\r\nRUNG2_SENTRY_CROSSCHECK=%s\r\n' "$v" \
        > /tmp/rung2/git-data-rung2-boot-evidence.env
      if [[ "$v2" != "__NONE__" ]]; then
        printf 'RUNG2_REPLACE_BOOT=PASS\r\nRUNG2_REPLACE_SENTRY_CROSSCHECK=%s\r\n' "$v2" \
          >> /tmp/rung2/git-data-rung2-boot-evidence.env
      fi
    fi
    GITHUB_STEP_SUMMARY="$od/summary" GITHUB_RUN_ID=30560266736 \
      bash -e "$_ack_body" >/dev/null 2>&1
    printf '%s\n' "$od/summary"
  }
  _ack_count() { grep -cE '^ACK (NOT )?REQUIRED' "$1" 2>/dev/null || true; }

  _ack_u="$(_ack_run UNAVAILABLE)"
  cases=$((cases + 1))
  if [[ "$(_ack_count "$_ack_u")" -eq 1 ]] \
     && grep -q '^ACK REQUIRED .* RUNG2_SENTRY_CROSSCHECK_ACK=30560266736:' "$_ack_u"; then
    pass "UNAVAILABLE emits EXACTLY ONE ack line, and it is the run-id-pinned ACK REQUIRED one"
  else
    fail "UNAVAILABLE did not emit exactly one run-id-pinned ACK REQUIRED line" \
      "got: $(cat "$_ack_u" 2>/dev/null || echo '<no summary>')"
  fi
  # THE CR-STRIP, asserted on the bytes rather than on the presence of the expression: the
  # fixture's verdict carries a trailing CR, so an unstripped value lands mid-line.
  cases=$((cases + 1))
  if ! grep -q $'\r' "$_ack_u" 2>/dev/null; then
    pass "the summary line carries no CR - the value is stripped before it reaches \$GITHUB_STEP_SUMMARY"
  else
    fail "a CR from the evidence file reached \$GITHUB_STEP_SUMMARY" \
      "the summary is line-oriented; a CR splits the one line the operator is supposed to read"
  fi

  _ack_c="$(_ack_run CLEAN)"
  cases=$((cases + 1))
  if [[ "$(_ack_count "$_ack_c")" -eq 1 ]] && grep -q 'cross-check CLEAN$' "$_ack_c"; then
    pass "CLEAN emits EXACTLY ONE ack line, and it is ACK NOT REQUIRED"
  else
    fail "CLEAN did not emit exactly one ACK NOT REQUIRED line" \
      "got: $(cat "$_ack_c" 2>/dev/null || echo '<no summary>')"
  fi

  # NOT_RUN is neither of the two the plan names, and it is the one an ack must NOT rescue --
  # the gate refuses it outright. It still owes the operator exactly one decision line.
  _ack_n="$(_ack_run NOT_RUN)"
  cases=$((cases + 1))
  if [[ "$(_ack_count "$_ack_n")" -eq 1 ]] && grep -q 'no acknowledgement can rescue' "$_ack_n"; then
    pass "NOT_RUN emits EXACTLY ONE ack line, and it says no acknowledgement rescues it"
  else
    fail "NOT_RUN did not emit exactly one ack line naming it unrescuable" \
      "got: $(cat "$_ack_n" 2>/dev/null || echo '<no summary>')"
  fi

  # NO EVIDENCE FILE AT ALL. `set -euo pipefail` over a `grep` that matches nothing is the
  # ordinary way a step like this dies silently and emits zero lines.
  _ack_m="$(_ack_run __NOFILE__)"
  cases=$((cases + 1))
  if [[ "$(_ack_count "$_ack_m")" -eq 1 ]]; then
    pass "an unreadable evidence file still emits exactly one ack decision, not zero"
  else
    fail "an unreadable evidence file emitted $(_ack_count "$_ack_m") ack line(s)" \
      "a step that dies on its own grep leaves the operator with no decision at all"
  fi

  # (#5274 review W7) BOOT #2's CROSS-CHECK IS HELD TO THE SAME RULE. The replace arm appends
  # RUNG2_REPLACE_SENTRY_CROSSCHECK; a step that read only boot #1's key reported CLEAN over an
  # UNAVAILABLE boot #2 — the #8010 silent release, one boot later.
  _ack_r2u="$(_ack_run CLEAN UNAVAILABLE)"
  cases=$((cases + 1))
  if [[ "$(_ack_count "$_ack_r2u")" -eq 1 ]] \
     && grep -q '^ACK REQUIRED .*boot #2.* RUNG2_SENTRY_CROSSCHECK_ACK=30560266736:' "$_ack_r2u"; then
    pass "boot #1 CLEAN + boot #2 UNAVAILABLE emits EXACTLY ONE line, the run-id-pinned ACK REQUIRED naming boot #2"
  else
    fail "an UNAVAILABLE boot-#2 cross-check did not require the acknowledgement" \
      "got: $(cat "$_ack_r2u" 2>/dev/null || echo '<no summary>')"
  fi
  _ack_r2n="$(_ack_run CLEAN NOT_RUN)"
  cases=$((cases + 1))
  if [[ "$(_ack_count "$_ack_r2n")" -eq 1 ]] \
     && grep -q 'RUNG2_REPLACE_SENTRY_CROSSCHECK=NOT_RUN, which no acknowledgement can rescue' "$_ack_r2n"; then
    pass "boot #1 CLEAN + boot #2 NOT_RUN emits EXACTLY ONE line, naming boot #2's key as unrescuable"
  else
    fail "a NOT_RUN boot-#2 cross-check was not reported unrescuable in exactly one line" \
      "got: $(cat "$_ack_r2n" 2>/dev/null || echo '<no summary>')"
  fi

  rm -rf "$_ACK_ROOT"; rm -rf /tmp/rung2
fi
rm -f "$_ack_body"


# ── (#5274) THE THREE-BOOT REHEARSAL: seed -> payload -> replace ─────────────────────────
_VARS_TF="$REH/variables.tf"; _SEED="$REH/seed-dirty-journal.sh"
# AC10 — the phase variable has NO default and validates seed|payload.
cases=$((cases + 1))
_pv_block=$(awk '/^variable "rehearsal_phase"/{f=1} f{print} f&&/^}/{exit}' "$_VARS_TF")
if [[ -n "$_pv_block" ]] && ! grep -qE '^[[:space:]]*default[[:space:]]*=' <<<"$_pv_block" \
   && grep -qF 'contains(["seed", "payload"], var.rehearsal_phase)' <<<"$_pv_block"; then
  pass "rehearsal_phase exists, has NO default, and validates seed|payload"
else
  fail "rehearsal_phase is missing, has a default, or does not validate seed|payload" "$_pv_block"
fi
# The payload arm is the UNMODIFIED module render; the seed arm renders only seed-dirty-journal.sh
# with the rehearsal plaintext volume's OWN id (never a variable: this root runs in prod's project).
cases=$((cases + 1))
_ud=$(sed 's/^[[:space:]]*#.*$//' "$REH/rehearsal.tf" | awk '/user_data = var.rehearsal_phase == "seed"/{f=1} f{print} f&&/: base64gzip\(module.git_data_userdata.rendered\)$/{exit}')
if grep -qE '\)\) : base64gzip\(module\.git_data_userdata\.rendered\)$' <<<"$_ud" \
   && grep -qE 'templatefile\("\$\{path\.module\}/seed-dirty-journal\.sh"' <<<"$_ud" \
   && grep -qE '^[[:space:]]*volume_id[[:space:]]*=[[:space:]]*hcloud_volume\.rehearsal\.id$' <<<"$_ud" \
   && ! grep -q 'rehearsal_luks' <<<"$_ud"; then
  pass "user_data: payload = the unmodified module render; seed = seed-dirty-journal.sh fed hcloud_volume.rehearsal.id only"
else
  fail "user_data does not have the seed/payload shape" "$_ud"
fi
# The seed: plaintext only, sysrq o, never umount, no tracing, no insecure curl, token via -K - only.
_seed_code=$(grep -vE '^[[:space:]]*#' "$_SEED" 2>/dev/null)
cases=$((cases + 1))
if [[ -n "$_seed_code" ]] && grep -qxF 'echo o > /proc/sysrq-trigger' <<<"$_seed_code" \
   && ! grep -qE '(^|[[:space:];|&])umount([[:space:]]|$)' <<<"$_seed_code" \
   && grep -qF "DEV='/dev/disk/by-id/scsi-0HC_Volume_\${volume_id}'" <<<"$_seed_code" \
   && ! grep -qiE 'luks|cryptsetup' <<<"$_seed_code"; then
  pass "seed: mounts only the plaintext volume, powers off with sysrq o, never unmounts, never names LUKS"
else
  fail "seed does not have the dirty-journal shape (sysrq o / no umount / plaintext only)" "$_seed_code"
fi
cases=$((cases + 1))
_tok_uses=$(grep -c 'betterstack_logs_token' <<<"$_seed_code" || true)
if ! grep -qE 'set -[a-z]*x|set -o xtrace|curl[^|]*[[:space:]](-v|-k|--insecure|--verbose)([[:space:]]|$)' <<<"$_seed_code" \
   && [[ "$_tok_uses" == 1 ]] && [[ "$(grep 'betterstack_logs_token' <<<"$_seed_code")" == *'Authorization: Bearer %s'* ]] \
   && grep -qE '^[[:space:]]+-K -[[:space:]]*\\$' <<<"$_seed_code"; then
  pass "seed: no set -x, no curl -v/-k, and the token is used once, on curl's stdin (-K -), never argv"
else
  fail "seed hygiene: tracing, an insecure curl, or the token outside the -K - header ($_tok_uses use(s))" "$_seed_code"
fi
# The seed is a templatefile: render it with Terraform's two real escapes and nothing else, then
# bash -n the RESULT. A `%{` anywhere fails the render outright.
cases=$((cases + 1))
_seed_r="$(mktemp -t seedr.XXXXXXXX)"
if python3 - "$_SEED" "$_seed_r" <<'PY2'
import re, sys
s = open(sys.argv[1]).read()
if "%{" in s.replace("%%{", ""):
    sys.exit(3)
vals = {"volume_id": "123456789", "betterstack_ingest_url": "https://x.invalid/", "betterstack_logs_token": "tok", "host_name": "soleur-git-data-rehearsal-1-seed"}
def sub(m):
    k = m.group(1)
    if k not in vals:
        sys.exit(4)
    return vals[k]
s = re.sub(r"(?<!\$)\$\{([a-z_]+)\}", sub, s).replace("$${", "${").replace("%%{", "%{")
open(sys.argv[2], "w").write(s)
PY2
then
  if bash -n "$_seed_r" 2>/dev/null; then pass "seed: the templatefile render parses as bash"; else fail "seed: the rendered script does not parse" "$(bash -n "$_seed_r" 2>&1)"; fi
else
  fail "seed: the templatefile render failed (a bare %{ or an unknown \${var})"
fi
rm -f "$_seed_r"
# Root purity: the seed is rehearsal-only.
cases=$((cases + 1))
_seed_refs=$(grep -rlF 'seed-dirty-journal' "$DIR/modules/git-data-userdata" "$DIR/git-data.tf" 2>/dev/null | wc -l)
if [[ "$_seed_refs" == 0 ]]; then pass "seed-dirty-journal.sh is referenced from nowhere in modules/git-data-userdata/ or git-data.tf"
else fail "the production module or root references the rehearsal seed ($_seed_refs file(s))"; fi
# AC8 — ONE chokepoint: plan-shape at all three plans, in order, and no inline shape jq left.
cases=$((cases + 1))
_ps_modes=$(grep -oE 'git-data-rung2-plan-shape\.sh" /tmp/plan-[a-z]+\.json [a-z-]+' "$WF" | awk '{print $2":"$3}' | tr '\n' ' ')
if [[ "$_ps_modes" == "/tmp/plan-seed.json:additive /tmp/plan-payload.json:host-only /tmp/plan-replace.json:host-only " ]] \
   && ! grep -qF '.resource_changes[]' "$WF"; then
  pass "plan-shape is called at seed (additive), payload and replace (host-only), and no inline shape jq remains"
else
  fail "plan-shape call sites are not seed:additive, payload:host-only, replace:host-only (got '${_ps_modes}'), or inline jq remains"
fi
# AC9b — the replace arm: its window is stamped BEFORE its apply into its OWN variable, the probe
# passes it as --replace-since, RUNG2_SENTRY_SINCE is written exactly once, and the upload gates on it.
cases=$((cases + 1))
_ar=$(awk '/id: apply_replace$/{f=1} f{print} f&&/^      - name: Capture the replace boot/{exit}' "$WF")
_st=$(grep -n 'RUNG2_REPLACE_SINCE=\$(date' <<<"$_ar" | sed -n '1p' | cut -d: -f1)
_ap=$(grep -n 'terraform apply -auto-approve -input=false tfplan-replace' <<<"$_ar" | sed -n '1p' | cut -d: -f1)
_ss_writes=$(grep -c 'RUNG2_SENTRY_SINCE=\$(date' "$WF" || true)
if [[ -n "$_st" && -n "$_ap" && "$_st" -lt "$_ap" && "$_ss_writes" == 1 ]] \
   && grep -qF -- '--replace-since "${RUNG2_REPLACE_SINCE}"' "$WF"; then
  pass "replace arm: RUNG2_REPLACE_SINCE stamped before its apply, passed as --replace-since; RUNG2_SENTRY_SINCE written once"
else
  fail "replace arm window wiring (stamp=${_st:-none} apply=${_ap:-none} sentry-since writes=${_ss_writes})"
fi
cases=$((cases + 1))
_up_if=$(awk '/name: Upload the evidence file as an artifact/{f=1} f&&/^        if:/{print; exit}' "$WF")
if [[ "$_up_if" == *"replace_rc == '0'"* ]]; then pass "the evidence upload also gates on steps.replace_probe.outputs.replace_rc == '0'"
else fail "the evidence upload does not gate on the replace arm" "got: ${_up_if:-<none>}"; fi

# ── (#5274 review W2) GUARD 3's COUPLING, PER PLAN/SHAPE/APPLY PAIR ─────────────────────
#
# The AC8 row above greps the plan-shape CALL SITES. It is green against a workflow whose guard
# guards nothing, and three single-token mutants proved it (116/0 each): the payload shape step
# ending `exit 0`; the replace shape step's `if:` flipped so it skips on real runs while
# apply_replace still runs; `terraform apply … tfplan-seed` losing its plan file (so the apply
# re-plans and applies something the shape step never saw). The coupling is the guard, so it is
# asserted per pair, read from the parsed YAML by step id:
#   - order plan < shape < apply, and no `continue-on-error` on any of the three;
#   - the plan writes -out=X, the shape step reads `terraform show -json X` into J and hands J to
#     the plan-shape script, and the apply applies EXACTLY X (no other positional, no -var/-target);
#   - the shape step ends `exit "$rc"` and `rc` is assigned ONLY on the plan-shape call line;
#   - the shape step's `if:` conjuncts are a subset of its apply's, differing at most by the seed's
#     `!inputs.dry_run` (the seed guard also runs on a dry run), so the shape step runs whenever
#     the apply does; and no apply `if:` carries a status function that could outlive a refusal.
# The checker then runs over three in-suite mutants — the three that survived — and must see each.
_W2PY="$(mktemp -t gdr2w2.XXXXXXXX)" || exit 2
cat > "$_W2PY" <<'W2PY'
import re, sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
steps = d["jobs"]["rehearse"]["steps"]
idx = {s.get("id"): i for i, s in enumerate(steps) if s.get("id")}
PAIRS = [("plan_seed", "shape_seed", "apply_seed"), ("plan", "shape_payload", "apply"),
         ("plan_replace", "shape_replace", "apply_replace")]
CALL = re.compile(r'^rc=0; bash "\$\{GITHUB_WORKSPACE\}/scripts/git-data-rung2-plan-shape\.sh" (\S+) (additive|host-only) \|\| rc=\$\?$')
ASSIGN = re.compile(r'(?<![\w$])rc\s*[-+*/]?=')
DECL = re.compile(r'\b(read|declare|let|local|export|typeset|readonly)\b[^\n]*\brc\b')
bad = []
def code(body):
    body = re.sub(r'\\\n\s*', ' ', str(body or ""))
    return [l.strip() for l in body.splitlines() if l.strip() and not l.strip().startswith("#")]
def conj(expr):
    e = " ".join(str(expr or "").split())
    e = re.sub(r'^\$\{\{\s*|\s*\}\}$', '', e).strip().strip("'").strip()
    return e, {c.strip() for c in e.split("&&") if c.strip()}
for p, sh, ap in PAIRS:
    if not all(k in idx for k in (p, sh, ap)):
        bad.append("%s/%s/%s: a step id is missing" % (p, sh, ap)); continue
    P, S, A = steps[idx[p]], steps[idx[sh]], steps[idx[ap]]
    if not idx[p] < idx[sh] < idx[ap]:
        bad.append("%s: order is not plan < shape < apply" % sh)
    for st in (P, S, A):
        if "continue-on-error" in st:
            bad.append("%s: continue-on-error" % st.get("id"))
    outs = re.findall(r'(?<!\S)-out=(\S+)', " ".join(code(P.get("run"))))
    if len(outs) != 1:
        bad.append("%s: expected exactly one -out=, got %r" % (p, outs)); continue
    X = outs[0]
    sc = code(S.get("run"))
    shows = [re.match(r'^terraform show -json (\S+) > (\S+)$', l) for l in sc]
    shows = [m for m in shows if m]
    calls = [m for m in (CALL.match(l) for l in sc) if m]
    if len(shows) != 1 or shows[0].group(1) != X:
        bad.append("%s: does not read exactly the saved plan %s (show lines %r)" % (sh, X, [m.group(0) for m in shows]))
    if len(calls) != 1 or not shows or calls[0].group(1) != shows[0].group(2):
        bad.append("%s: the plan-shape call does not read the JSON its own `terraform show` wrote" % sh)
    if not sc or sc[-1] != 'exit "$rc"':
        bad.append("%s: does not end `exit \"$rc\"` (last line %r)" % (sh, sc[-1] if sc else None))
    call_lines = {m.group(0) for m in calls}
    for l in sc:
        if (ASSIGN.search(l) or DECL.search(l)) and l not in call_lines:
            bad.append("%s: rc is set outside the plan-shape call: %r" % (sh, l))
    se, sconj = conj(S.get("if"))
    ae, aconj = conj(A.get("if"))
    if "||" in se or "||" in ae:
        bad.append("%s/%s: an `||` in the if: defeats the conjunct comparison" % (sh, ap))
    if sconj - aconj or (aconj - sconj) - {"!inputs.dry_run"} or not aconj:
        bad.append("%s runs on a different condition than %s (shape=%r apply=%r)" % (sh, ap, se, ae))
    if re.search(r'\b(always|failure|cancelled)\s*\(', ae + " " + se):
        bad.append("%s/%s: a status function in the if: lets the apply outlive a refused plan" % (sh, ap))
    ac = [l for l in code(A.get("run")) if re.search(r'(?<![-\w])terraform\s+apply(?![-\w])', l)]
    if len(ac) != 1:
        bad.append("%s: expected exactly one terraform apply, got %d" % (ap, len(ac))); continue
    toks = ac[0].split("terraform apply", 1)[1].split()
    pos = [t for t in toks if not t.startswith("-")]
    flags = [t for t in toks if t.startswith("-")]
    if pos != [X] or set(flags) - {"-auto-approve", "-input=false", "-no-color"}:
        bad.append("%s: does not apply exactly the saved plan %s (args %r)" % (ap, X, toks))
for b in bad:
    print("VIOLATION=%s" % b)
print("PAIRS=%d VIOLATIONS=%d" % (len(PAIRS), len(bad)))
W2PY
_w2() { python3 "$_W2PY" "$1" 2>&1 || true; }
_w2_real="$(_w2 "$WF")"
cases=$((cases + 1))
if grep -qx 'PAIRS=3 VIOLATIONS=0' <<<"$_w2_real"; then
  pass "Guard 3 coupling: each of the 3 plan/shape/apply pairs reads, shapes and applies ONE saved plan, exits the script's rc, and shares its apply's condition"
else
  fail "Guard 3 coupling is broken on the live workflow" "$(grep -m3 VIOLATION <<<"$_w2_real" || printf '%s' "$_w2_real" | head -3)"
fi
# The three mutants that survived the call-site row. Each is built from the LIVE workflow by an
# exact-once edit; an edit that does not land is itself a failure (the anchor drifted).
_W2M="$(mktemp -d -t gdr2w2m.XXXXXXXX)" || exit 2
_w2_mutant() {  # $1 name, $2 old, $3 new -> checker output, or MUTANT_DID_NOT_LAND
  python3 - "$WF" "$_W2M/$1.yml" "$2" "$3" <<'W2M' || { echo MUTANT_DID_NOT_LAND; return 0; }
import sys
src, dst, old, new = sys.argv[1:5]
s = open(src).read()
if s.count(old) != 1:
    sys.exit(1)
open(dst, "w").write(s.replace(old, new))
W2M
  _w2 "$_W2M/$1.yml"
}
_w2_ma="$(_w2_mutant exit0 $'          rm -f /tmp/plan-payload.json\n          exit "$rc"' $'          rm -f /tmp/plan-payload.json\n          exit 0')"
cases=$((cases + 1))
if grep -q '^VIOLATION=shape_payload: does not end' <<<"$_w2_ma"; then
  pass "Guard 3 coupling MUTANT (payload shape step 'exit \"\$rc\"' -> 'exit 0') is caught"
else
  fail "Guard 3 coupling MUTANT (payload shape step exits 0) was not caught" "$(head -3 <<<"$_w2_ma")"
fi
_w2_mb="$(_w2_mutant ifflip $'        id: shape_replace\n        if: ${{ !inputs.teardown_only && !inputs.dry_run' $'        id: shape_replace\n        if: ${{ !inputs.teardown_only && inputs.dry_run')"
cases=$((cases + 1))
if grep -q '^VIOLATION=shape_replace runs on a different condition than apply_replace' <<<"$_w2_mb"; then
  pass "Guard 3 coupling MUTANT (replace shape step's if: flipped to dry-run-only while apply_replace runs) is caught"
else
  fail "Guard 3 coupling MUTANT (replace shape if: flipped) was not caught" "$(head -3 <<<"$_w2_mb")"
fi
_w2_mc="$(_w2_mutant noplan 'terraform apply -auto-approve -input=false tfplan-seed' 'terraform apply -auto-approve -input=false')"
cases=$((cases + 1))
if grep -q '^VIOLATION=apply_seed: does not apply exactly the saved plan tfplan-seed' <<<"$_w2_mc"; then
  pass "Guard 3 coupling MUTANT (seed apply without its saved plan file) is caught"
else
  fail "Guard 3 coupling MUTANT (seed apply without tfplan-seed) was not caught" "$(head -3 <<<"$_w2_mc")"
fi
rm -rf "$_W2M"

# ── (#5274 review W4) THE REPLACE PROBE DOES NOT BLAME THE HOST FOR ITS OWN WRAPPER ──────
# `doppler run` exits 1 on its own auth/config failures — the capture script's FAIL code — and the
# replace probe treated that as terminal and printed "the LUKS adopt arm is the suspect". EXECUTED
# (by `id: replace_probe`) with a stubbed doppler, both ways round, as ONE row: a no-sentinel rc=1
# must end as the wrapper class (rc 3, replace_rc=3, no host blame), and a genuine sentinel-carrying
# FAIL must still end rc 1 and still name the adopt arm — so neither half can pass by breaking the other.
_step_extract() {  # $1 step id, $2 body out, $3 env out — env derived from workflow|job|step scope
  python3 - "$WF" "$1" "$2" "$3" <<'STEPPY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
j = d["jobs"]["rehearse"]
st = next((s for s in j["steps"] if s.get("id") == sys.argv[2]), None)
if st is None or not st.get("run"):
    sys.exit(3)
open(sys.argv[3], "w").write(st["run"])
env = {}
for scope in (d.get("env") or {}, j.get("env") or {}, st.get("env") or {}):
    env.update(scope)
with open(sys.argv[4], "w") as fh:
    for k, v in sorted(env.items()):
        v = str(v)
        if "${{" in v:
            v = "fixture-" + k.lower()
        fh.write("%s='%s'\n" % (k, v.replace("'", "'\\''")))
STEPPY
}
_RP_ROOT="$(mktemp -d -t gdr2rp.XXXXXXXX)" || exit 2
_rp_run() {  # $1 = stub mode (wrapper_auth | host_fail) -> "<exit>|<outdir>"
  local od; od="$(mktemp -d -p "$_RP_ROOT" rp.XXXXXXXX)" || { echo "99999|"; return 0; }
  mkdir -p "$od/bin"
  printf '%s\n' '#!/usr/bin/env bash' \
    'case "$STUB_MODE" in' \
    '  wrapper_auth) echo "doppler: unable to authenticate"; exit 1 ;;' \
    '  host_fail) echo "FAIL (replace arm): boot #2 reported a fatal"; echo "RUNG2_CAPTURE_VERDICT=1"; exit 1 ;;' \
    'esac' > "$od/bin/doppler"
  printf '%s\n%s\n' '#!/usr/bin/env bash' 'exit 0' > "$od/bin/sleep"
  chmod +x "$od/bin/doppler" "$od/bin/sleep"
  rm -rf /tmp/rung2
  (
    cd "$ROOT" || exit 2
    export PATH="$od/bin:$PATH" STUB_MODE="$1"
    export GITHUB_OUTPUT="$od/gh_output" GITHUB_STEP_SUMMARY="$od/gh_summary"
    export GITHUB_SERVER_URL="https://github.com" GITHUB_REPOSITORY="jikig-ai/soleur" GITHUB_RUN_ID="30560266736"
    set -a
    # shellcheck source=/dev/null
    . "$_rp_env"
    set +a
    export RUNG2_REPLACE_SINCE="2026-09-24T12:00:00"
    bash -e "$_rp_body" </dev/null
  ) > "$od/stdout" 2>&1
  printf '%s|%s\n' "$?" "$od"
}
_rp_body="$(mktemp -p "$_RP_ROOT" body.XXXXXXXX)"; _rp_env="$(mktemp -p "$_RP_ROOT" env.XXXXXXXX)"
cases=$((cases + 1))
if ! _step_extract replace_probe "$_rp_body" "$_rp_env" || [[ ! -s "$_rp_body" ]]; then
  fail "could not extract the replace-probe body keyed on 'id: replace_probe'"
else
  _rpw="$(_rp_run wrapper_auth)"; _rpw_rc="${_rpw%%|*}"; _rpw_od="${_rpw#*|}"
  _rph="$(_rp_run host_fail)"; _rph_rc="${_rph%%|*}"; _rph_od="${_rph#*|}"
  if [[ "$_rpw_rc" == 3 ]] && grep -qx 'replace_rc=3' "$_rpw_od/gh_output" 2>/dev/null \
     && grep -q 'WRAPPER FAILURE' "$_rpw_od/gh_summary" 2>/dev/null \
     && ! grep -q 'adopt arm is the suspect' "$_rpw_od/gh_summary" 2>/dev/null \
     && [[ "$_rph_rc" == 1 ]] && grep -qx 'replace_rc=1' "$_rph_od/gh_output" 2>/dev/null \
     && grep -q 'adopt arm is the suspect' "$_rph_od/gh_summary" 2>/dev/null; then
    pass "replace probe: a no-verdict rc=1 ends as WRAPPER FAILURE (rc 3, no host blame); a sentinel FAIL still ends rc 1 blaming the adopt arm"
  else
    fail "replace probe mis-classifies a wrapper failure or a host FAIL (wrapper rc=${_rpw_rc}, host rc=${_rph_rc})" \
      "wrapper summary: $(tr '\n' ' ' < "$_rpw_od/gh_summary" 2>/dev/null | cut -c1-200) | host summary: $(tr '\n' ' ' < "$_rph_od/gh_summary" 2>/dev/null | cut -c1-200)"
  fi
fi
rm -rf "$_RP_ROOT" /tmp/rung2

# ── (#5274 review W5) THE SEED POWER-OFF POLL: an empty token fails fast; every request is bounded
# EXECUTED (by `id: seed_off`) with a stub curl that logs its argv and stdin and reports `off`.
# (#5274) Fixture-operand guard (fixture-relative-assert): a stub path must be absolute and inside a
# fixture root before anything is redirected into it.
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
_SO_ROOT="$(mktemp -d -t gdr2so.XXXXXXXX)" || exit 2
_so_body="$(mktemp -p "$_SO_ROOT" body.XXXXXXXX)"; _so_env="$(mktemp -p "$_SO_ROOT" env.XXXXXXXX)"
_so_run() {  # $1 = HCLOUD_TOKEN value -> "<exit>|<outdir>"
  local od; od="$(mktemp -d -p "$_SO_ROOT" so.XXXXXXXX)" || { echo "99999|"; return 0; }
  assert_fixture_dir "$od"
  mkdir -p "$od/bin"
  cat > "$od/bin/curl" <<'SO_CURL'
#!/usr/bin/env bash
printf "%s\n" "$*" >> "$STUB_DIR/argv"
cat >> "$STUB_DIR/stdin" 2>/dev/null || true
printf "{\"servers\":[{\"name\":\"%s\",\"status\":\"off\"}]}" "${REHEARSAL_PREFIX}${GITHUB_RUN_ID}"
SO_CURL
  printf '%s\n%s\n' '#!/usr/bin/env bash' 'exit 0' > "$od/bin/sleep"
  chmod +x "$od/bin/curl" "$od/bin/sleep"; : > "$od/argv"; : > "$od/stdin"
  (
    export PATH="$od/bin:$PATH" STUB_DIR="$od" GITHUB_RUN_ID="30560266736"
    set -a
    # shellcheck source=/dev/null
    . "$_so_env"
    set +a
    export HCLOUD_TOKEN="$1"
    bash -e "$_so_body" </dev/null
  ) > "$od/stdout" 2>&1
  printf '%s|%s\n' "$?" "$od"
}
if ! _step_extract seed_off "$_so_body" "$_so_env" || [[ ! -s "$_so_body" ]]; then
  cases=$((cases + 1)); fail "could not extract the seed power-off poll keyed on 'id: seed_off'"
  cases=$((cases + 1)); fail "seed power-off poll: skipped (no body)"
else
  _soe="$(_so_run "")"; _soe_rc="${_soe%%|*}"; _soe_od="${_soe#*|}"
  cases=$((cases + 1))
  if [[ "$_soe_rc" == 1 ]] && [[ ! -s "$_soe_od/argv" ]] && grep -q '::error::HCLOUD_TOKEN is empty' "$_soe_od/stdout"; then
    pass "seed power-off poll: an EMPTY HCLOUD_TOKEN fails at once (exit 1, zero API calls), named as a credential fault"
  else
    fail "seed power-off poll: an empty HCLOUD_TOKEN did not fail fast (exit ${_soe_rc}, $(grep -c . "$_soe_od/argv" 2>/dev/null || echo 0) curl call(s))" \
      "it would poll with a blank bearer for the whole deadline and blame the seed host"
  fi
  _sot_tok="fixture-hcloud-token-0123456789abcdef"
  _sot="$(_so_run "$_sot_tok")"; _sot_rc="${_sot%%|*}"; _sot_od="${_sot#*|}"
  _sot_n="$(grep -c . "$_sot_od/argv" 2>/dev/null || echo 0)"
  _sot_unbounded="$(awk '!(/(^| )--disable( |$)/ && /(^| )--noproxy /)' "$_sot_od/argv" 2>/dev/null | grep -c . || true)"
  _sot_untimed="$(awk '!(/(^| )--connect-timeout [0-9]+( |$)/ && /(^| )(-m|--max-time) [0-9]+( |$)/)' "$_sot_od/argv" 2>/dev/null | grep -c . || true)"
  _sot_unbounded=$(( ${_sot_unbounded:-1} + ${_sot_untimed:-1} ))
  cases=$((cases + 1))
  if [[ "$_sot_rc" == 0 && "$_sot_n" -ge 1 && "${_sot_unbounded:-1}" == 0 ]] \
     && ! grep -qF "$_sot_tok" "$_sot_od/argv" && grep -qF "$_sot_tok" "$_sot_od/stdin"; then
    pass "seed power-off poll: every request carries --disable --noproxy '*' --connect-timeout and -m, and the token rides stdin, never argv (${_sot_n} call(s))"
  else
    fail "seed power-off poll: an unbounded request or a token in argv (exit ${_sot_rc}, ${_sot_n} call(s), ${_sot_unbounded:-?} unbounded)" \
      "$(head -2 "$_sot_od/argv" 2>/dev/null | sed "s/${_sot_tok}/<token>/g")"
  fi
fi
rm -rf "$_SO_ROOT"

# ── (#5274 review W8) THE SEED'S PINS HOLD AT PLAN TIME, AND ALL COPIES AGREE ─────────────
# seed-dirty-journal.sh refuses an unpinned URL or host label and exits WITHOUT emitting, so a
# mis-render used to surface only as the 10-minute off-poll timing out. The rehearsal root now
# validates the URL and preconditions the seed host label; this row requires the three URL copies
# (variable default, validation literal, seed BS_URL_PINNED) and the two label patterns to agree,
# and the seed templatefile to be fed the very local the precondition checks.
_w8_vb=$(sed 's/^[[:space:]]*#.*$//' "$REH/variables.tf" | awk '/^variable "betterstack_ingest_url"/{f=1} f{print} f&&/^}/{exit}')
_w8_val=$(grep -oE 'condition[[:space:]]*=[[:space:]]*var\.betterstack_ingest_url[[:space:]]*==[[:space:]]*"[^"]+"' <<<"$_w8_vb" | sed 's/.*"\([^"]*\)"$/\1/')
_w8_seed_url=$(grep -vE '^[[:space:]]*#' "$_SEED" | grep -oE '^readonly BS_URL_PINNED="[^"]+"' | sed 's/.*"\([^"]*\)"$/\1/')
_w8_seed_re=$(grep -vE '^[[:space:]]*#' "$_SEED" | grep -oE '\[\[ ! "\$SEED_HOST" =~ [^ ]+ \]\]' | awk '{print $5}')
_w8_rt=$(sed 's/^[[:space:]]*#.*$//' "$REH/rehearsal.tf")
_w8_pre=$(awk '/^resource "hcloud_server" "rehearsal"/{f=1} f{print} f&&/^}/{exit}' <<<"$_w8_rt" \
  | awk '/precondition[[:space:]]*\{/{f=1} f{print} f&&/^[[:space:]]*}[[:space:]]*$/{exit}')
_w8_pre_re=$(grep -oE 'regex\("[^"]+", local\.rehearsal_seed_host_name\)' <<<"$_w8_pre" | sed 's/^regex("\([^"]*\)".*/\1/')
cases=$((cases + 1))
if [[ -n "$_w8_val" && "$_w8_val" == "$reh_ingest" && "$_w8_val" == "$_w8_seed_url" ]] \
   && [[ -n "$_w8_pre_re" && "$_w8_pre_re" == "$_w8_seed_re" ]] \
   && grep -qE 'var\.rehearsal_phase != "seed" \|\|' <<<"$_w8_pre" \
   && grep -qE '^[[:space:]]*host_name[[:space:]]*=[[:space:]]*local\.rehearsal_seed_host_name$' <<<"$_ud"; then
  pass "seed pins hold at plan time: the URL validation, default and seed pin agree; the host-label precondition uses the seed's own pattern on the local the templatefile receives"
else
  fail "the seed's URL/host-label pins are not enforced at plan time, or the copies disagree" \
    "validation='${_w8_val}' default='${reh_ingest}' seed='${_w8_seed_url}' precondition-re='${_w8_pre_re}' seed-re='${_w8_seed_re}'"
fi

# ── (#5274 review W9) THE SEED PROVES REPLAY, NOT ONLY THE needs_recovery FLAG ─────────────
# `sync -f` is syncfs: it writes the home blocks, so a seed whose only flush is `sync -f` AFTER
# the probe's rmdir leaves nothing for a replay to do — the payload's count of 0 would hold with
# or without one. The order that makes replay observable is mkdir probe -> sync -f (probe in the
# home blocks) -> rmdir probe -> fsync ONLY (removal in the journal, home blocks stale) -> sysrq.
# Comment-stripped command lines, positions taken from the seed script itself.
_w9_lines=$(grep -vE '^[[:space:]]*(#|$)' "$_SEED")
_w9_at() { grep -nE -- "$1" <<<"$_w9_lines" | cut -d: -f1 | tr '\n' ' ' | sed 's/ $//'; }
_w9_mk=$(_w9_at 'mkdir "\$MNT/repositories/seed-probe\.git"')
_w9_sf=$(_w9_at '(^|[^[:alnum:]_-])sync -f ')
_w9_rm=$(_w9_at 'rmdir "\$MNT/repositories/seed-probe\.git"')
_w9_fs=$(_w9_at '(^|[^[:alnum:]_-])sync "\$MNT/repositories"')
_w9_so=$(_w9_at '^echo o > /proc/sysrq-trigger$')
cases=$((cases + 1))
if [[ "$_w9_mk" =~ ^[0-9]+$ && "$_w9_sf" =~ ^[0-9]+$ && "$_w9_rm" =~ ^[0-9]+$ && "$_w9_fs" =~ ^[0-9]+$ && "$_w9_so" =~ ^[0-9]+$ ]] \
   && (( _w9_mk < _w9_sf && _w9_sf < _w9_rm && _w9_rm < _w9_fs && _w9_fs < _w9_so )); then
  pass "seed order: mkdir probe (${_w9_mk}) -> sync -f (${_w9_sf}) -> rmdir probe (${_w9_rm}) -> fsync repositories/ (${_w9_fs}) -> sysrq o (${_w9_so})"
else
  fail "seed order is not mkdir -> sync -f -> rmdir -> fsync -> sysrq, each exactly once" \
    "mkdir='${_w9_mk}' sync-f='${_w9_sf}' rmdir='${_w9_rm}' fsync='${_w9_fs}' sysrq='${_w9_so}'"
fi
# Between the rmdir and the power-off: fsync ONLY. No syncfs, no global `sync`, no emit (a network
# round-trip widens the writeback window), and the fsync is the command immediately before sysrq.
_w9_tail=$(sed -n "${_w9_rm:-1},${_w9_so:-1}p" <<<"$_w9_lines" | sed '1d;$d')
_w9_before_so=$(sed -n "$(( ${_w9_so:-2} - 1 ))p" <<<"$_w9_lines")
cases=$((cases + 1))
if [[ "$_w9_rm" =~ ^[0-9]+$ && "$_w9_so" =~ ^[0-9]+$ && -n "$_w9_tail" ]] \
   && ! grep -qE '(^|[^[:alnum:]_-])sync(-f| -f|[[:space:]]*;|[[:space:]]*$)' <<<"$_w9_tail" \
   && ! grep -qE '(^|[;&|[:space:]])(emit [a-z_]+ info|curl)([[:space:]]|$)' <<<"$_w9_tail" \
   && grep -qE '^if ! sync "\$MNT/repositories"( "[^"]+")*; then .*exit 1; fi$' <<<"$_w9_before_so"; then
  pass "seed: after the probe's rmdir only an fsync of repositories/ runs, immediately followed by sysrq o"
else
  fail "seed: something other than an fsync sits between the probe's rmdir and the power-off" "${_w9_tail:-<no region>}"
fi

# ── (#10138) LATE-ATTACH GUARD: THE REHEARSAL'S LATE ATTACHMENT IS PAYLOAD-ONLY AND DEFAULTS TO ZERO ──
# (Not the runbook's hash-bound "Guard 4".) rehearsal.tf holds two `terraform_data` delay resources and
# each hcloud_volume_attachment depends on one, so the paid payload boot sees its volumes arrive late
# (LUKS about half the delay, the plaintext volume the full delay) and the bootstrap's bounded wait
# has to run. The delay must be unable to touch the seed boot (sleep 0 unless the phase is
# `payload`), unset means 0, and the sleep length must stay out of `triggers_replace` (a `-var` that
# differs between the plan and a later destroy would otherwise replace the resource). `_la_verdict`
# reads comment-stripped HCL and prints one tag per failed property; the rows below assert a
# category is absent from the pristine code, then flip one property at a time and require that exact
# tag to appear (a check that cannot fail is a comment).
_la_norm() { sed -E 's/^[[:space:]]+//; s/[[:space:]]+/ /g; /^$/d'; }
_la_block() { awk -v hdr="$1" 'index($0, hdr) == 1 {f=1} f{print} f&&/^}/{exit}' <<<"$2" | _la_norm; }
_la_verdict() { # $1 = comment-stripped rehearsal-root HCL
  local code="$1" bad="" sfx att blk
  for sfx in luks pt; do
    if [[ "$sfx" == luks ]]; then att='resource "hcloud_volume_attachment" "rehearsal_luks" {'; else att='resource "hcloud_volume_attachment" "rehearsal" {'; fi
    blk=$(_la_block "resource \"terraform_data\" \"rehearsal_attach_delay_${sfx}\" {" "$code")
    if [[ -z "$blk" ]]; then bad+=" structure-${sfx} triggers-${sfx} gate-${sfx}"; else
      # no count/for_each: a `[0]` address would be refused by plan-shape's create regex
      grep -qE '^(count|for_each) ' <<<"$blk" && bad+=" structure-${sfx}-meta"
      [[ "$(grep -c '^triggers_replace' <<<"$blk")" == 1 && "$(grep '^triggers_replace' <<<"$blk")" == 'triggers_replace = hcloud_server.rehearsal.id' ]] || bad+=" triggers-${sfx}"
      # the payload-phase gate AND the stagger (LUKS gets half, rounded down; the plaintext volume the full delay)
      grep -qF 'var.rehearsal_phase == "payload"' <<<"$blk" || bad+=" gate-${sfx}"
      # the delay COMMAND must really sleep for the variable (a `sleep 0` makes the paid run vacuous)
      grep -qxF 'command = "sleep $REHEARSAL_ATTACH_DELAY_S"' <<<"$blk" || bad+=" command-${sfx}"
      if [[ "$sfx" == luks ]]; then grep -qxF 'REHEARSAL_ATTACH_DELAY_S = tostring(var.rehearsal_phase == "payload" ? floor(var.rehearsal_attach_delay_s / 2) : 0)' <<<"$blk" || bad+=" gate-luks-stagger"
      else { grep -qF 'var.rehearsal_attach_delay_s' <<<"$blk" && ! grep -qF 'floor(' <<<"$blk"; } || bad+=" gate-pt-stagger"; fi
    fi
    blk=$(_la_block "$att" "$code")
    grep -qxF "depends_on = [terraform_data.rehearsal_attach_delay_${sfx}]" <<<"$blk" || bad+=" depends-${sfx}"
  done
  blk=$(_la_block 'variable "rehearsal_attach_delay_s" {' "$code")
  grep -qxF 'default = 0' <<<"$blk" || bad+=" variable-default"
  # the cap is a PROPERTY, not a literal: it must stay below the heredoc's 300-pass wait, or a paid run
  # would wait past the window and spend a rehearsal failing
  local cap; cap=$(sed -nE 's/.*<= ([0-9]+).*/\1/p' <<<"$blk" | tail -1)
  { [[ "$cap" =~ ^[0-9]+$ ]] && [[ "$cap" -lt 300 ]]; } || bad+=" variable-cap"
  printf '%s' "$bad"
}
_la_pristine=$(_la_verdict "$(cat "$REH_CODE")")
for _la_cat in structure triggers gate command depends variable; do
  cases=$((cases + 1))
  if ! grep -qE "(^| )${_la_cat}-" <<<"$_la_pristine"; then
    pass "late-attach (${_la_cat}): the rehearsal root satisfies every ${_la_cat} pin of the late-attachment delay"
  else
    fail "late-attach (${_la_cat}): the late-attachment delay is missing or malformed" "failed pins:${_la_pristine}"
  fi
done
# Mutants: one property each, and the landed edit must produce exactly the tag it targets.
_la_mut() { # <name> <expected-tag> <old> <new>
  local out
  out=$(python3 - "$REH_CODE" "$3" "$4" <<'LAPY'
import sys
s = open(sys.argv[1]).read()
old, new = sys.argv[2], sys.argv[3]
if s.count(old) < 1:
    sys.exit(3)
sys.stdout.write(s.replace(old, new, 1))
LAPY
  ) || { cases=$((cases + 1)); fail "late-attach mutant '$1' did not land (anchor drifted)"; return; }
  cases=$((cases + 1))
  if grep -qE "(^| )$2( |$)" <<<"$(_la_verdict "$out")"; then
    pass "late-attach mutant '$1' is caught (${2})"
  else
    fail "late-attach mutant '$1' is NOT caught: the pin for ${2} is vacuous" "verdict:$(_la_verdict "$out")"
  fi
}
_la_mut "phase gate removed" gate-pt \
  'tostring(var.rehearsal_phase == "payload" ? var.rehearsal_attach_delay_s : 0)' 'tostring(var.rehearsal_attach_delay_s)'
_la_mut "variable default raised" variable-default 'default     = 0' 'default     = 30'
_la_mut "delay command no longer sleeps" command-luks 'command = "sleep $REHEARSAL_ATTACH_DELAY_S"' 'command = "sleep 0"'
_la_mut "delay cap raised past the wait" variable-cap '<= 240' '<= 2400'
_la_mut "seed boot given a LUKS delay" gate-luks-stagger 'floor(var.rehearsal_attach_delay_s / 2) : 0)' 'floor(var.rehearsal_attach_delay_s / 2) : 30)'
_la_mut "delay value in triggers_replace" triggers-luks \
  'triggers_replace = hcloud_server.rehearsal.id' 'triggers_replace = [hcloud_server.rehearsal.id, var.rehearsal_attach_delay_s]'
# terraform_data is outside the hcloud_/doppler_ allowlist in arm 1, so its own scope check.
_la_td_bad=""
while IFS= read -r _la_a; do
  [[ -z "$_la_a" ]] && continue
  case "$_la_a" in rehearsal|rehearsal_*) ;; *) _la_td_bad="${_la_td_bad} ${_la_a}" ;; esac
done < <(grep -oE '^[[:space:]]*(resource|data)[[:space:]]+"terraform_data"[[:space:]]+"[a-z0-9_]+"' "$REH_CODE" | sed -E 's/.*" *"([a-z0-9_]+)"$/\1/')
cases=$((cases + 1))
if [[ -z "$_la_td_bad" ]] && [[ "$(grep -cE '^resource "terraform_data" "rehearsal_' "$REH_CODE" || true)" -eq 2 ]]; then
  pass "late-attach: the rehearsal root declares exactly two terraform_data resources, both rehearsal-scoped"
else
  fail "late-attach: terraform_data addresses are not exactly the two rehearsal-scoped delay resources" "unscoped:${_la_td_bad:- none}"
fi
# The workflow sets the delay once, with no rationale prose (ADR-231 byte budget).
_la_wf_n=$(grep -cE '^[[:space:]]*TF_VAR_rehearsal_attach_delay_s: "150"[[:space:]]*$' "$WF" || true)
_la_wf_all=$(grep -c 'TF_VAR_rehearsal_attach_delay_s' "$WF" || true)
cases=$((cases + 1))
if [[ "$_la_wf_n" -eq 1 && "$_la_wf_all" -eq 1 ]]; then
  pass "late-attach: the workflow sets TF_VAR_rehearsal_attach_delay_s to 150 exactly once, in one line"
else
  fail "late-attach: expected exactly one TF_VAR_rehearsal_attach_delay_s: \"150\" line (matching=${_la_wf_n}, any mention=${_la_wf_all})"
fi


# (g) THE JOB BUDGET is the SUM OF EVERY STEP'S OWN BOUND (review W6), read from the parsed YAML.
# The previous arm summed the poll DEADLINES plus the three apply timeouts and certified a ceiling
# against that — while init, the three plans, the three shape steps and every curl ran unbounded,
# so "the ceiling is the sum of its bounds" was true only of the steps someone had bounded. Now:
# every rehearse step carries `timeout-minutes`, the job ceiling is >= their sum, and every
# deadline-bounded poll's step bound is STRICTLY above its deadline (an attempt may start just
# before the deadline, and a step bound at the deadline kills the summary that follows the loop).
_w6="$(python3 - "$WF" <<'W6PY'
import re, sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
j = d["jobs"]["rehearse"]
steps = j["steps"]
unb = [s.get("id") or s.get("name") or s.get("uses") for s in steps
       if not isinstance(s.get("timeout-minutes"), int) or s["timeout-minutes"] <= 0]
total = sum(s["timeout-minutes"] for s in steps if isinstance(s.get("timeout-minutes"), int))
polls = short = 0
for s in steps:
    for n in re.findall(r'deadline=\$\(\( SECONDS \+ ([0-9]+) \* 60 \)\)', str(s.get("run") or "")):
        polls += 1
        if not (isinstance(s.get("timeout-minutes"), int) and s["timeout-minutes"] > int(n)):
            short += 1
            print("SHORT=%s deadline %s min, step bound %r" % (s.get("id") or s.get("name"), n, s.get("timeout-minutes")))
print("STEPS=%d UNBOUNDED=%d SUM=%d JOB=%s POLLS=%d SHORT=%d" % (len(steps), len(unb), total, j.get("timeout-minutes"), polls, short))
for u in unb[:5]:
    print("UNB=%s" % u)
W6PY
)"
_w6_line=$(grep '^STEPS=' <<<"$_w6")
_w6f() { tr ' ' '\n' <<<"$_w6_line" | sed -n "s/^$1=//p" | sed -n '1p'; }
_w6_steps=$(_w6f STEPS); _w6_unb=$(_w6f UNBOUNDED); _w6_sum=$(_w6f SUM); _w6_job=$(_w6f JOB)
_w6_polls=$(_w6f POLLS); _w6_short=$(_w6f SHORT)
cases=$((cases + 1))
if [[ "${_w6_steps:-0}" -ge 20 && "${_w6_unb:-1}" == 0 && "${_w6_job:-0}" =~ ^[0-9]+$ && "${_w6_sum:-0}" -ge 60 ]] \
   && (( _w6_job >= _w6_sum )); then
  pass "every one of the ${_w6_steps} rehearse steps carries timeout-minutes, and the job ceiling (${_w6_job}) >= their sum (${_w6_sum})"
else
  fail "the rehearse job's ceiling is not the sum of bounded steps (steps=${_w6_steps:-?} unbounded=${_w6_unb:-?} sum=${_w6_sum:-?} job=${_w6_job:-?})" \
    "$(grep '^UNB=' <<<"$_w6" | head -3 | tr '\n' ' ')"
fi
cases=$((cases + 1))
if [[ "${_w6_polls:-0}" -ge 4 && "${_w6_short:-1}" == 0 ]]; then
  pass "each of the ${_w6_polls} deadline-bounded polls sits inside a step bound strictly above its deadline"
else
  fail "a deadline-bounded poll is not inside a step bound above its deadline (polls=${_w6_polls:-?} short=${_w6_short:-?})" \
    "$(grep '^SHORT=' <<<"$_w6" | head -3 | tr '\n' ' ')"
fi

# ══ (keyward B-2, plan §6; rulings C7, T4(iv), S11, PR-D3, A6) THE KEYWARD ARMS ═══════════════
#
# The rehearsal cannot read a rehearsal window (T4(iv)), so its evidence must carry the keyward
# facts themselves: a keyward_enroll_ok row (label rehearsal) from payload boot #1, a reopen row
# with unlock_path=keyward after the hard reset (plus its unlock_ms, the --key-slot measurement),
# and a keyward_enroll_ok row from boot #2 inside a SECOND, operator-opened window that this run
# prints and waits 30 min for (S11). B10 (C7) refuses before any host is spent unless the newest
# completed scheduled run of the bump watcher on main succeeded within 48 h; A6 runs the pinned
# asset precondition first. Steps are found by `id:` (free-text names have no consumers) and the
# gate-bearing ones are EXECUTED against stubbed collaborators, not grepped.
_KW_ROOT="$(mktemp -d -t gdr2kw.XXXXXXXX)" || exit 2
assert_fixture_dir "$_KW_ROOT"
_kw_meta="$(python3 - "$WF" <<'KWPY'
import re, sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
j = d["jobs"]["rehearse"]
steps = j["steps"]
ids = [str(s.get("id") or "") for s in steps]
def at(i):
    return ids.index(i) if i in ids else -1
for i in ["kw_watch", "kw_assets", "plan_seed", "apply_seed", "apply", "capture", "kw_enroll1", "reset",
          "reboot_probe", "kw_reboot", "kw_window2_cmd", "plan_replace", "apply_replace", "replace_probe", "kw_window2"]:
    print("AT_%s=%d" % (i, at(i)))
up = next((n for n, s in enumerate(steps) if s.get("name") == "Upload the evidence file as an artifact"), -1)
print("AT_upload=%d" % up)
print("UPLOAD_IF=%s" % (" ".join(str(steps[up].get("if", "")).split()) if up >= 0 else ""))
kw = [s for s in steps if str(s.get("id", "")).startswith("kw_")]
print("KW_N=%d" % len(kw))
print("KW_BAD_SET=%s" % ",".join(s["id"] for s in kw if not str(s.get("run", "")).lstrip().startswith("set -euo pipefail")))
print("KW_BAD_EXPR=%s" % ",".join(s["id"] for s in kw if "${{" in str(s.get("run", ""))))
w = next((s for s in steps if s.get("id") == "kw_watch"), {})
print("WATCH_HAS_IF=%s" % ("if" in w))
print("PERM_REHEARSE=%s" % ",".join("%s:%s" % kv for kv in sorted((j.get("permissions") or {}).items())))
rp = next((s for s in steps if s.get("id") == "reboot_probe"), {})
m = re.search(r'deadline=\$\(\( SECONDS \+ ([0-9]+) \* 60 \)\)', str(rp.get("run", "")))
print("REBOOT_DEADLINE_MIN=%s" % (m.group(1) if m else ""))
w2 = next((s for s in steps if s.get("id") == "kw_window2"), {})
m = re.search(r'keyward_enroll_readback rehearsal "\$sid" "\$RUNG2_REPLACE_SINCE_EPOCH" ([0-9]+) ([0-9]+) ', str(w2.get("run", "")))
print("W2_DEADLINE_MIN=%s" % (int(m.group(1)) * int(m.group(2)) / 60 if m else ""))
KWPY
)" || _kw_meta=""
_kwm() { printf '%s\n' "$_kw_meta" | sed -n "s/^$1=//p" | sed -n '1p'; }
_kw_lt() { local a b; a="$(_kwm "AT_$1")"; b="$(_kwm "AT_$2")"; [[ "$a" =~ ^[0-9]+$ && "$b" =~ ^[0-9]+$ ]] && (( a < b )); }

# K1 — B10 and the asset precondition run BEFORE anything is planned or applied, and B10 is
# unconditional (a skipped interlock reads as a pass; teardown_only is exempted INSIDE the body).
cases=$((cases + 1))
if _kw_lt kw_watch kw_assets && _kw_lt kw_assets plan_seed && _kw_lt plan_seed apply_seed && [[ "$(_kwm WATCH_HAS_IF)" == "False" ]]; then
  pass "keyward: the watcher interlock (no if:) and the asset precondition run before the seed plan and every apply"
else
  fail "keyward: kw_watch/kw_assets missing, conditional, or not before plan_seed/apply_seed" "$(printf '%s\n' "$_kw_meta" | grep -E '^(AT_kw_watch|AT_kw_assets|AT_plan_seed|WATCH_HAS_IF)=' | tr '\n' ' ')"
fi
# K2 — boot #1 enroll is asserted BEFORE the reset (a reset mid-enroll strands a keyslot, S10),
# and the keyward reopen check follows the reboot probe and precedes the replace arm.
cases=$((cases + 1))
if _kw_lt capture kw_enroll1 && _kw_lt kw_enroll1 reset && _kw_lt reboot_probe kw_reboot && _kw_lt kw_reboot plan_replace; then
  pass "keyward: boot #1 enroll is asserted after capture and before the reset; the reopen check sits between the reboot probe and the replace plan"
else
  fail "keyward: kw_enroll1/kw_reboot are missing or out of order" "$(printf '%s\n' "$_kw_meta" | grep -E '^AT_(capture|kw_enroll1|reset|reboot_probe|kw_reboot|plan_replace)=' | tr '\n' ' ')"
fi
# K3 — the second-window command is printed BEFORE the replace plan, and the wait follows the
# replace boot's capture and precedes the evidence upload.
cases=$((cases + 1))
if _kw_lt kw_window2_cmd plan_replace && _kw_lt apply_replace replace_probe && _kw_lt replace_probe kw_window2 && _kw_lt kw_window2 upload; then
  pass "keyward: the second-window command prints before the replace plan; the 30-min wait runs after the replace capture and before the upload"
else
  fail "keyward: kw_window2_cmd/kw_window2 are missing or out of order" "$(printf '%s\n' "$_kw_meta" | grep -E '^AT_(kw_window2_cmd|plan_replace|replace_probe|kw_window2|upload)=' | tr '\n' ' ')"
fi
# K4 — no releasing evidence unless every keyward arm succeeded (named on the upload's own if:).
cases=$((cases + 1))
_kw_uif="$(_kwm UPLOAD_IF)"
if [[ "$_kw_uif" == *"steps.kw_enroll1.outcome == 'success'"* && "$_kw_uif" == *"steps.kw_reboot.outcome == 'success'"* \
      && "$_kw_uif" == *"steps.kw_window2.outcome == 'success'"* ]]; then
  pass "keyward: the evidence upload's if: requires kw_enroll1, kw_reboot and kw_window2 to have succeeded"
else
  fail "keyward: the evidence upload does not gate on all three keyward arms" "got: ${_kw_uif:-<none>}"
fi
# K5 — hygiene: six kw_ steps, each run: opens with set -euo pipefail and carries no ${{ }}.
cases=$((cases + 1))
if [[ "$(_kwm KW_N)" == 6 && -z "$(_kwm KW_BAD_SET)" && -z "$(_kwm KW_BAD_EXPR)" ]]; then
  pass "keyward: all 6 kw_ steps open with set -euo pipefail and take inputs/outputs only through env:"
else
  fail "keyward: kw_ step hygiene (n=$(_kwm KW_N), no-set='$(_kwm KW_BAD_SET)', inline-expr='$(_kwm KW_BAD_EXPR)')"
fi
# K6 — the rehearse job's own permissions are exactly contents:read + actions:read.
cases=$((cases + 1))
if [[ "$(_kwm PERM_REHEARSE)" == "actions:read,contents:read" ]]; then
  pass "keyward: the rehearse job carries exactly contents:read + actions:read (the watcher run list)"
else
  fail "keyward: rehearse job permissions are '$(_kwm PERM_REHEARSE)', expected 'actions:read,contents:read'"
fi
# K7 — static anchors: the asset call, the exact second-window command, the 30-min wait (S11).
_kw_body() { python3 - "$WF" "$1" <<'KWB'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
st = next((s for s in d["jobs"]["rehearse"]["steps"] if s.get("id") == sys.argv[2]), {})
sys.stdout.write(str(st.get("run", "")))
KWB
}
cases=$((cases + 1))
_kw_ab="$(_kw_body kw_assets)"
if grep -qF 'source "${GITHUB_WORKSPACE}/scripts/lib/git-data-keyward-preconditions.sh"' <<<"$_kw_ab" \
   && grep -qxE '[[:space:]]*kw_pre_assets_check "\$\{GITHUB_WORKSPACE\}/apps/web-platform/infra"' <<<"$_kw_ab"; then
  pass "keyward: kw_assets sources the preconditions lib and calls kw_pre_assets_check on the infra root (A6)"
else
  fail "keyward: kw_assets does not call kw_pre_assets_check from the preconditions lib" "$_kw_ab"
fi
cases=$((cases + 1))
_kw_w2c="$(_kw_body kw_window2_cmd)"
if grep -qxF "cmd='bun apps/keyward/bin/keyward-window-line.ts --label rehearsal --no-pin'" <<<"$_kw_w2c" && grep -qF 'then run the window line it prints' <<<"$_kw_w2c" \
   && ! grep -qE -- '--expect-kek|--discard-unacked-recovery|keyward-admin\.ts window' <<<"$_kw_w2c"; then
  pass "keyward: the replace arm prints the window-line helper and 'then run the window line it prints', never fixed window flags (D-3)"
else
  fail "keyward: kw_window2_cmd does not print the keyward-window-line.ts helper (D-3)" "$_kw_w2c"
fi
cases=$((cases + 1))
if [[ "$(_kwm W2_DEADLINE_MIN)" == 30.0 ]]; then
  pass "keyward: the second-window wait is bounded at exactly 30 min of polls x interval (S11)"
else
  fail "keyward: the second-window wait deadline is '$(_kwm W2_DEADLINE_MIN)' min, expected 30"
fi
# K8 — A2 re-derivation: one full reopen start (TimeoutStartSec, read from the unit) plus a boot
# allowance of 90 s must fit inside the reboot probe's deadline, whatever the unit's value is.
cases=$((cases + 1))
_kw_tss="$(sed -n 's/^TimeoutStartSec=\([0-9]\+\)$/\1/p' "$DIR/git-data-luks-reopen.service" | sed -n '1p')"
_kw_rdl="$(_kwm REBOOT_DEADLINE_MIN)"
if [[ "$_kw_tss" =~ ^[0-9]+$ && "$_kw_rdl" =~ ^[0-9]+$ ]] && (( _kw_rdl * 60 >= _kw_tss + 90 )); then
  pass "keyward: the reboot probe's ${_kw_rdl}-min deadline holds one full reopen start (TimeoutStartSec=${_kw_tss}) plus 90 s of boot (A2 re-derived)"
else
  fail "keyward: the reboot probe deadline (${_kw_rdl:-?} min) is shorter than TimeoutStartSec (${_kw_tss:-?} s) + 90 s"
fi

# The executed arms. One fixture workspace: a stub readback lib, the real bearer-curl.sh, and a
# stub curl answering the Hetzner exact-name read. The stub lib honours the parent's contract:
# keyward_enroll_row_present -> 0 present / 1 absent / 2 unreadable; keyward_enroll_readback prints
# the ack-recovery line only for an ok row (an enroll-failure row prints the ::error:: instead);
# keyward_reopen_verify -> 0 + `unlock_path=keyward … unlock_ms=N` / 1 otherwise.
_kw_ws="$_KW_ROOT/ws"; mkdir -p "$_kw_ws/scripts/lib" "$_KW_ROOT/bin"
cp "$ROOT/scripts/lib/bearer-curl.sh" "$_kw_ws/scripts/lib/bearer-curl.sh"
cat > "$_kw_ws/scripts/lib/keyward-enroll-readback.sh" <<'KWLIB'
keyward_enroll_row_present() { printf 'row_present %s\n' "$*" >> "$STUB_DIR/calls"; case "${STUB_ROW:-present}" in present) return 0 ;; absent) return 1 ;; *) return 2 ;; esac; }
keyward_enroll_readback() {
  printf 'readback %s\n' "$*" >> "$STUB_DIR/calls"
  case "${STUB_RB:-ok}" in
    ok) printf 'host_key_fp=SHA256:fixture kek_version=1 keyslots=3\n'
        printf 'pass show keyward/age-identity | bun apps/keyward/bin/keyward-admin.ts ack-recovery --label %s --expect-r-sha256 %s --expect-age-r-sha256 %s\n' "$1" "$(printf 'a%.0s' $(seq 64))" "$(printf 'b%.0s' $(seq 64))" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
        printf 'ack deadline: 2026-12-15T12:00:00Z\n' ;;
    err) printf 'readback 1/%s: answered, no keyward enroll row from server_id=%s yet\n' "$4" "$2"
         printf '::error title=keyward enroll failed::class=terminal reason=no_window op=enroll rc=19 (server_id=%s). No ack-recovery line is printed from a failure row.\n' "$2" ;;
    none) printf 'readback 1/%s: answered, no keyward enroll row from server_id=%s yet\n' "$4" "$2"
          printf '::warning title=keyward enroll readback::no keyward enroll row from server_id=%s (label=%s) within %s reads (last class=none). The replace stands. Re-run the readback alone\n' "$2" "$1" "$4" ;;
    unread) printf '::warning title=keyward enroll readback::no keyward enroll row from server_id=%s (label=%s) within %s reads (last class=timeout). The replace stands. Re-run the readback alone\n' "$2" "$1" "$4" ;;
  esac
  return 0
}
keyward_reopen_verify() {
  printf 'reopen %s\n' "$*" >> "$STUB_DIR/calls"
  case "${STUB_RV:-ok}" in
    ok) printf 'unlock_path=keyward reason=opened unlock_ms=1234\n'; return 0 ;;
    noms) printf 'unlock_path=keyward reason=opened\n'; return 0 ;;
    *) printf 'unlock_path=doppler reason=local_not_enrolled unlock_ms=0\n'; return 1 ;;
  esac
}
KWLIB
cat > "$_KW_ROOT/bin/curl" <<'KWCURL'
#!/usr/bin/env bash
cat > /dev/null
case "${STUB_SERVERS:-one}" in
  one) printf '{"servers":[{"id":%s,"name":"%s"}]}' "${STUB_SID:-4242}" "$REHEARSAL_HOST" ;;
  two) printf '{"servers":[{"id":1,"name":"%s"},{"id":2,"name":"%s"}]}' "$REHEARSAL_HOST" "$REHEARSAL_HOST" ;;
esac
KWCURL
cat > "$_KW_ROOT/bin/gh" <<'KWGH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/gh_argv"
case "${STUB_GH:-}" in
  fail) echo "gh: HTTP 403" >&2; exit 1 ;;
  garbage) echo "not json" ;;
  empty) echo "[]" ;;
  *) printf '[{"conclusion":"%s","createdAt":"%s","databaseId":777}]\n' "${STUB_GH%%@*}" "${STUB_GH#*@}" ;;
esac
KWGH
printf '%s\n%s\n' '#!/usr/bin/env bash' 'exit 0' > "$_KW_ROOT/bin/sleep"
chmod +x "$_KW_ROOT/bin/curl" "$_KW_ROOT/bin/gh" "$_KW_ROOT/bin/sleep"
_KW_HOST="soleur-git-data-rehearsal-30560266736"
_KW_EV=/tmp/rung2/git-data-rung2-boot-evidence.env
_kw_run() {  # $1 step id, then VAR=value overrides -> "<exit>|<outdir>"
  local id="$1" od; shift
  od="$(mktemp -d -p "$_KW_ROOT" run.XXXXXXXX)" || { echo "99999|"; return 0; }
  assert_fixture_dir "$od"
  if ! _step_extract "$id" "$od/body" "$od/env" || [[ ! -s "$od/body" ]]; then echo "98|$od"; return 0; fi
  : > "$od/calls"; : > "$od/gh_argv"
  rm -rf /tmp/rung2; mkdir -p /tmp/rung2; printf 'RUNG2_BOOT_REHEARSAL=PASS\n' > "$_KW_EV"
  (
    export PATH="$_KW_ROOT/bin:$PATH" STUB_DIR="$od"
    export GITHUB_OUTPUT="$od/gh_output" GITHUB_STEP_SUMMARY="$od/gh_summary" GITHUB_WORKSPACE="$_kw_ws"
    export GITHUB_SERVER_URL="https://github.com" GITHUB_REPOSITORY="jikig-ai/soleur" GITHUB_RUN_ID="30560266736"
    set -a
    # shellcheck source=/dev/null
    . "$od/env"
    set +a
    export HCLOUD_TOKEN="fixture-hcloud-token-0123456789abcdef" REHEARSAL_HOST="$_KW_HOST"
    export RUNG2_APPLY_SINCE_EPOCH=1765000000 RUNG2_REBOOT_SINCE_EPOCH=1765000600 RUNG2_REPLACE_SINCE_EPOCH=1765001200
    local kv; for kv in "$@"; do export "${kv?}"; done
    bash -e "$od/body" </dev/null
  ) > "$od/stdout" 2>&1
  local rc=$?
  cp "$_KW_EV" "$od/evidence" 2>/dev/null || : > "$od/evidence"
  printf '%s|%s\n' "$rc" "$od"
}
_kw_rc() { printf '%s' "${1%%|*}"; }
_kw_od() { printf '%s' "${1#*|}"; }

# K9 — B10 executed: a green scheduled run inside 48 h passes, read with the exact filters.
_kw_now1="$(date -u -d '-1 hour' +%Y-%m-%dT%H:%M:%SZ)"; _kw_now47="$(date -u -d '-47 hours' +%Y-%m-%dT%H:%M:%SZ)"
_kw_now49="$(date -u -d '-49 hours' +%Y-%m-%dT%H:%M:%SZ)"
_r="$(_kw_run kw_watch TEARDOWN_ONLY=false "STUB_GH=success@${_kw_now1}")"; _o="$(_kw_od "$_r")"
_r47="$(_kw_run kw_watch TEARDOWN_ONLY=false "STUB_GH=success@${_kw_now47}")"
cases=$((cases + 1))
if [[ "$(_kw_rc "$_r")" == 0 && "$(_kw_rc "$_r47")" == 0 ]] \
   && grep -qE -- '--workflow scheduled-keyward-host-watch\.yml' "$_o/gh_argv" && grep -qE -- '--branch main' "$_o/gh_argv" \
   && grep -qE -- '--event schedule' "$_o/gh_argv" && grep -qE -- '--status completed' "$_o/gh_argv" && grep -qE -- '--limit 1( |$)' "$_o/gh_argv"; then
  pass "B10: a green scheduled watcher run 1 h / 47 h old passes, read with --workflow/--branch main/--event schedule/--status completed/--limit 1"
else
  fail "B10: a green recent run did not pass, or the read lacks its filters (rc=$(_kw_rc "$_r")/$(_kw_rc "$_r47"))" "$(cat "$_o/gh_argv" "$_o/stdout" 2>/dev/null | head -5)"
fi
# K10 — B10 fails closed on a red, stale, absent, unreadable or garbled answer.
_kw_b10_bad=""
for _m in "failure@${_kw_now1}:watcher_not_green" "success@${_kw_now49}:watcher_stale" "empty:watcher_absent" "fail:watcher_unreadable" "garbage:watcher_unreadable"; do
  _r="$(_kw_run kw_watch TEARDOWN_ONLY=false "STUB_GH=${_m%:*}")"; _o="$(_kw_od "$_r")"
  { [[ "$(_kw_rc "$_r")" == 1 ]] && grep -q "verdict=${_m##*:}" "$_o/stdout"; } || _kw_b10_bad+=" ${_m##*:}(rc=$(_kw_rc "$_r"))"
done
cases=$((cases + 1))
if [[ -z "$_kw_b10_bad" ]]; then
  pass "B10: a failed, 49-h-old, absent, unreadable or non-JSON watcher answer each refuses with its own verdict"
else
  fail "B10: did not fail closed:${_kw_b10_bad}"
fi
# K10b (K4.8) — the absent and stale remedies say a dispatched run does not count and name the enable.
_kw_b10r=""
for _m in "success@${_kw_now49}" "empty"; do
  _r="$(_kw_run kw_watch TEARDOWN_ONLY=false "STUB_GH=${_m}")"; _o="$(_kw_od "$_r")"
  { grep -qF 'remedy: ' "$_o/stdout" && grep -qF 'a workflow_dispatch run does not count' "$_o/stdout" \
      && grep -qF 'gh workflow enable scheduled-keyward-host-watch.yml' "$_o/stdout" && grep -qF 'scheduled run to succeed' "$_o/stdout"; } || _kw_b10r+=" ${_m%%@*}"
done
cases=$((cases + 1))
if [[ -z "$_kw_b10r" ]]; then
  pass "B10: watcher_absent/watcher_stale remedies say a dispatched run does not count and name gh workflow enable + the schedule (K4.8)"
else
  fail "B10: remedy lacks the dispatch/enable/schedule guidance:${_kw_b10r}"
fi
# K11 — the teardown_only recovery arm is never blocked by B10 and reads nothing.
_r="$(_kw_run kw_watch TEARDOWN_ONLY=true STUB_GH=fail)"; _o="$(_kw_od "$_r")"
cases=$((cases + 1))
if [[ "$(_kw_rc "$_r")" == 0 && ! -s "$_o/gh_argv" ]]; then
  pass "B10: teardown_only skips the interlock without reading the run list (recovery is never held)"
else
  fail "B10: teardown_only was held or read the run list (rc=$(_kw_rc "$_r"))"
fi

# K12 — boot #1: an ok enroll row passes, records RUNG2_KEYWARD_ENROLL=PASS, reads THIS server
# after THIS apply, and does NOT print boot #1's ack-recovery line (boot #2's enroll supersedes R).
_r="$(_kw_run kw_enroll1 STUB_RB=ok)"; _o="$(_kw_od "$_r")"
cases=$((cases + 1))
if [[ "$(_kw_rc "$_r")" == 0 ]] && grep -qx 'RUNG2_KEYWARD_ENROLL=PASS' "$_o/evidence" \
   && [[ "$(cat "$_o/calls")" == 'readback rehearsal 4242 1765000000 52 30' ]] \
   && grep -qx 'server_id=4242' "$_o/gh_output" && ! grep -q 'ack-recovery' "$_o/stdout"; then
  pass "boot #1: ONE readback call (52 x 30 s, server 4242 after the apply epoch) passes, records RUNG2_KEYWARD_ENROLL=PASS, prints no superseded ack line (K4.3)"
else
  fail "boot #1: the ok path is wrong (rc=$(_kw_rc "$_r"))" "$(cat "$_o/calls" "$_o/stdout" 2>/dev/null | head -8)"
fi
cases=$((cases + 1))
if [[ "$(_kw_rc "$_r")" == 0 ]] && ! grep -q 'ack-recovery' "$_o/gh_summary" 2>/dev/null; then
  pass "boot #1: the superseded ack line never reaches the step summary (K2.5)"
else
  fail "boot #1: the step summary carries boot #1's superseded ack line (K2.5)" "$(grep -c ack-recovery "$_o/gh_summary" 2>/dev/null)"
fi
# K13 — boot #1 refusals: an enroll-failure row, no row within the deadline, an unreadable read,
# and an ambiguous server resolution each fail and record nothing.
_kw_e1_bad=""
for _m in "STUB_RB=err:keyward enroll failed" "STUB_RB=none:keyward-window-line.ts --label rehearsal --no-pin" "STUB_RB=unread:last class=timeout). A class other than none means the reads were unreadable" "STUB_SERVERS=two:exactly one server"; do
  # shellcheck disable=SC2086
  _r="$(_kw_run kw_enroll1 ${_m%%:*})"; _o="$(_kw_od "$_r")"
  { [[ "$(_kw_rc "$_r")" == 1 ]] && grep -qF "${_m#*:}" "$_o/stdout" && ! grep -q 'RUNG2_KEYWARD_ENROLL' "$_o/evidence"; } || _kw_e1_bad+=" [${_m%%:*}](rc=$(_kw_rc "$_r"))"
done
cases=$((cases + 1))
if [[ -z "$_kw_e1_bad" ]]; then
  pass "boot #1: an enroll-failure row, no row, an unreadable read and two same-named servers each fail and record nothing"
else
  fail "boot #1: refusal arms wrong:${_kw_e1_bad}"
fi
# K14 — the reboot: unlock_path=keyward passes and records RUNG2_KEYWARD_REBOOT=PASS plus unlock_ms.
_r="$(_kw_run kw_reboot SERVER_ID=4242 STUB_RV=ok)"; _o="$(_kw_od "$_r")"
cases=$((cases + 1))
if [[ "$(_kw_rc "$_r")" == 0 ]] && grep -qx 'RUNG2_KEYWARD_REBOOT=PASS' "$_o/evidence" && grep -qx 'RUNG2_KEYWARD_UNLOCK_MS=1234' "$_o/evidence" \
   && grep -qE '^reopen rehearsal 4242 1765000600 verify( |$)' "$_o/calls"; then
  pass "reboot: unlock_path=keyward passes in verify mode after the reset epoch and records RUNG2_KEYWARD_REBOOT=PASS + RUNG2_KEYWARD_UNLOCK_MS"
else
  fail "reboot: the keyward path is wrong (rc=$(_kw_rc "$_r"))" "$(cat "$_o/calls" "$_o/stdout" 2>/dev/null | head -6)"
fi
# K15 — a Doppler-path reopen fails the rehearsal and records nothing.
_r="$(_kw_run kw_reboot SERVER_ID=4242 STUB_RV=doppler)"; _o="$(_kw_od "$_r")"
cases=$((cases + 1))
if [[ "$(_kw_rc "$_r")" == 1 ]] && ! grep -q 'RUNG2_KEYWARD_' "$_o/evidence"; then
  pass "reboot: a reopen that did not take unlock_path=keyward fails and records nothing"
else
  fail "reboot: a Doppler-path reopen did not fail closed (rc=$(_kw_rc "$_r"))"
fi
# K15b (K2.12) — a keyward row without unlock_ms reaches its own diagnostic (pipefail does not kill the step first).
_r="$(_kw_run kw_reboot SERVER_ID=4242 STUB_RV=noms)"; _o="$(_kw_od "$_r")"
cases=$((cases + 1))
if [[ "$(_kw_rc "$_r")" == 1 ]] && grep -qF 'carries no numeric unlock_ms' "$_o/stdout" && ! grep -q 'RUNG2_KEYWARD_' "$_o/evidence"; then
  pass "reboot: a keyward row with no unlock_ms fails with its own diagnostic and records nothing (K2.12)"
else
  fail "reboot: a missing unlock_ms did not reach its diagnostic (rc=$(_kw_rc "$_r"))" "$(tail -3 "$_o/stdout")"
fi
# K16 — boot #2: an ok row inside the second window passes, prints the binding ack-recovery line
# and the ack deadline (PR-D3), reads the NEW server after the replace epoch.
_r="$(_kw_run kw_window2 STUB_SID=5151 STUB_RB=ok)"; _o="$(_kw_od "$_r")"
cases=$((cases + 1))
if [[ "$(_kw_rc "$_r")" == 0 ]] && grep -qx 'RUNG2_KEYWARD_REPLACE_ENROLL=PASS' "$_o/evidence" \
   && [[ "$(cat "$_o/calls")" == 'readback rehearsal 5151 1765001200 60 30' ]] \
   && grep -qF 'ack-recovery --label rehearsal' "$_o/stdout" && grep -qF 'ack deadline' "$_o/stdout"; then
  pass "boot #2: an ok enroll row passes, prints the exact ack-recovery line and its deadline for server 5151 after the replace epoch"
else
  fail "boot #2: the ok path is wrong (rc=$(_kw_rc "$_r"))" "$(cat "$_o/calls" "$_o/stdout" 2>/dev/null | head -8)"
fi
# K17 — boot #2 refusals: no row in 30 min (no second window) and a no_window failure row.
_kw_w2_bad=""
for _m in "STUB_RB=none:verdict=no_window" "STUB_RB=err:keyward enroll failed"; do
  # shellcheck disable=SC2086
  _r="$(_kw_run kw_window2 STUB_SID=5151 ${_m%%:*})"; _o="$(_kw_od "$_r")"
  { [[ "$(_kw_rc "$_r")" == 1 ]] && grep -qF "${_m#*:}" "$_o/stdout" && ! grep -q 'RUNG2_KEYWARD_REPLACE_ENROLL' "$_o/evidence"; } || _kw_w2_bad+=" [${_m%%:*}](rc=$(_kw_rc "$_r"))"
done
cases=$((cases + 1))
if [[ -z "$_kw_w2_bad" ]]; then
  pass "boot #2: no enroll row within 30 min (no_window) and an enroll-failure row each fail the rehearsal and record nothing"
else
  fail "boot #2: refusal arms wrong:${_kw_w2_bad}"
fi
# K17b (FR-AN1/FR-S1) — a failure row after early "no row yet" poll lines keeps its class= line on
# stdout and takes the failure-row verdict, not no_window; a no-row verdict never tells the
# operator to re-run the readback against a host the teardown job destroys (FR-AN6).
_kw_fr_bad=""
for _s in kw_enroll1 kw_window2; do
  _r="$(_kw_run "$_s" STUB_SID=5151 STUB_RB=err)"; _o="$(_kw_od "$_r")"
  { [[ "$(_kw_rc "$_r")" == 1 ]] && grep -qF '::error title=keyward enroll failed::class=terminal reason=no_window op=enroll rc=19' "$_o/stdout" \
      && grep -qF 'has no valid keyward_enroll_ok row' "$_o/stdout" && ! grep -qF 'within 26 min' "$_o/stdout" && ! grep -qF 'verdict=no_window' "$_o/stdout"; } \
    || _kw_fr_bad+=" [$_s err](rc=$(_kw_rc "$_r"))"
  _r="$(_kw_run "$_s" STUB_SID=5151 STUB_RB=none)"; _o="$(_kw_od "$_r")"
  { [[ "$(_kw_rc "$_r")" == 1 ]] && grep -qF 'no keyward_enroll row was emitted by boot #' "$_o/stdout" \
      && ! grep -qiF 're-run the readback' "$_o/stdout"; } || _kw_fr_bad+=" [$_s none](rc=$(_kw_rc "$_r"))"
done
cases=$((cases + 1))
if [[ -z "$_kw_fr_bad" ]]; then
  pass "boot #1/#2: a failure row's class= line survives to stdout and decides after early poll lines; no-row says no row was emitted, never re-run the readback"
else
  fail "boot #1/#2: failure-row/no-row arms wrong:${_kw_fr_bad}"
fi
rm -rf "$_KW_ROOT" /tmp/rung2

# RAISED 166 -> 171 (#13777 Guard 3), ITEMISED: +1 live OS image parity/26.04 check between
# git-data.tf and rung2-rehearsal/rehearsal.tf; +4 Guard 3 mutation rows (empty block, cross-OS
# drift, comment/sibling decoy, non-canonical matching ubuntu-28.04). 166 + 5 = 171.
# RAISED 165 -> 166 (fix round 1), ITEMISED: K17b failure-row class survives + anchored no-row
# verdict (FR-AN1/FR-S1/FR-AN6, 1). Measured: 166 ran.
# RAISED 162 -> 165 (B-2 review K2/K4), ITEMISED: K10b watcher remedy (K4.8, 1); K12b boot #1 summary
# (K2.5, 1); K15b missing unlock_ms (K2.12, 1). D-3 and K4.3 changed rows in place (0). Measured: 165 ran.
# RAISED 143 -> 162 (keyward B-2, §6), ITEMISED: the PERMS row changed in place (0); K1-K6 layout
# and hygiene (6); K7 three static anchors (3); K8 the A2 reboot-window re-derivation (1); K9-K11
# B10 executed (3); K12-K13 boot #1 enroll executed (2); K14-K15 reboot keyward executed (2);
# K16-K17 boot #2 second window executed (2). 143 + 19 = 162.
# RAISED 94 -> 100 (#8010), ITEMISED — arm (f2), the ack decision after the reset probe:
#     1  the step body is extractable by `id: sentry_ack` and parses as bash (`bash -n` on the
#        EXTRACTED snippet, never on the YAML — task 3.11)
#     1  UNAVAILABLE  => exactly one ack line, and it is the run-id-pinned ACK REQUIRED one
#     1  ...and no CR reaches $GITHUB_STEP_SUMMARY (the fixture plants one)
#     1  CLEAN        => exactly one ack line, ACK NOT REQUIRED
#     1  NOT_RUN      => exactly one ack line, naming it unrescuable by any acknowledgement
#     1  no evidence file => still exactly one decision, never zero
#   ----
#     6   (measured against the as-written file: 94 + 6 = 100 = 100 passed, 0 failed)
# RAISED 104 -> 116 (#5274), ITEMISED: the job-set pin changed in place (0); +3 teardown-job rows;
# +9 three-boot rows (phase var, user_data shape, seed shape, seed hygiene, seed render, root
# purity, plan-shape call sites, replace window, replace upload gate). The step-timeout cardinality
# check lives inside the budget arm and is not its own case. Measured: 116 ran.
# RAISED 116 -> 129 (#5274 review), ITEMISED: the teardown row changed in place (0); +4 Guard 3
# coupling (live workflow + the three surviving mutants); +1 replace-probe wrapper/host
# classification; +2 seed power-off poll (empty token, bounded requests); +1 seed plan-time pins;
# +2 seed replay order (order, fsync-only tail); the budget arm 1 -> 2 (+1); +2 boot-#2 ack rows.
# Measured: 129 ran.
# RAISED 129 -> 143 (#10138, late-attach guard), ITEMISED: +6 category rows (structure, triggers, gate,
# command, depends, variable) over the late-attachment delay; +6 mutant rows (phase gate removed, default
# raised, delay command no longer sleeps, cap raised past the 300 s wait, seed boot given a LUKS delay,
# delay value in triggers_replace); +1 the terraform_data scope row; +1 the workflow's single TF_VAR
# line. The floor is the measured total (143 ran), so slack is zero.
#
# CONSERVATION AGAIN, HERE. The check above runs before the three-boot arms and the ack arm, so
# a verdict discarded in any of them was invisible to it; this one covers every row in the file.
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf '\n[FATAL] accounting: %d passed + %d failed = %d, but %d case(s) were counted (tail arms).\n' \
    "$passes" "$fails" "$((passes + fails))" "$cases" >&2
  exit 1
fi
if [[ "$cases" -lt 173 ]]; then
  printf '\n[FATAL] anti-vacuity floor: only %d assertion(s) ran, floor is 173.\n' "$cases" >&2
  printf '  Arms were deleted, skipped, or the suite exited early.\n' >&2
  printf '\n=== git-data-rung2-rehearsal: %d passed, %d failed (%d cases) ===\n\n' "$passes" "$fails" "$cases"
  exit 1
fi
printf '  ok   anti-vacuity floor: %d assertions ran (floor 173)\n' "$cases"

printf '\n=== git-data-rung2-rehearsal: %d passed, %d failed ===\n\n' "$passes" "$fails"
# `exit $(( fails > 0 ))`, NOT a trailing `[[ "$fails" -eq 0 ]]`. A bare final test expression
# makes the suite's exit status a property of whichever line happens to be last: appending a
# single `printf` after it turned a run printing "74 passed, 1 failed" into rc=0. Measured.
# #7460 fixed exactly this in git-data-emit.test.sh and claimed "the sibling suites already
# carry the explicit form" -- false: this suite and git-data-luks.test.sh did not, and this is
# the one carrying the four arms that PR added.
exit $(( fails > 0 ))
