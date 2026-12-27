#!/usr/bin/env bash
# Mutation harness for Guard 1 (tests/scripts/test-no-tofu-ssh.sh), #7226 / ADR-237.
#
# Every row runs the REAL guard against a TEMP COPY of the tree (tracked + new files,
# minus knowledge-base/**), mutated one way, then restored from the copy's index. The
# real worktree is never written. Files holding nothing the guard looks for are emptied in the copy (_slim_copy).
#
#   (SHKC = the StrictHost-KeyChecking option, UKHF = the UserKnown-HostsFile option,
#   KHC = the KnownHosts-Command option; spelled split here so this header is not itself
#   a Guard 1 hit)
#
#   row  mutation                                                        expected
#   1    the generator's pinned `SHKC yes` (write-ssh-config.sh's       RED
#        `Host *` block) flipped back to accept-new
#   2    enumeration over an empty tree (0 files scanned): guard 1's     RED
#        floor, guard 2's dial and census floors, guard 7's 0-bridge-job floor
#   3    bridge compliant; lower-case `shkc no` in a NEW file            RED
#   4    ssh_config-form `UKHF /dev/null` in git-data-cutover.yml        RED
#   5    a TOFU literal re-added to git-auth.ts (no allow-list entry     RED
#        since #5914 deleted the fallback arm)
#   5b   a third literal on git-data-ownership.test.sh's allow-listed     RED (per-match count)
#        line (2 compliant hits there already)
#   6    an allow-list entry for a path with zero hits                   RED
#   7    keyscan appended into "$KH" in a workflow                       RED
#   8    quoted space form  -o "SHKC accept-new"                         RED
#   9    GIT_SSH_COMMAND carrying SHKC=no in a script                    RED
#   10   ssh_config GlobalKnownHostsFile /dev/null alone                 PASS
#   A*   one NEW file per header arm (each file matches only that arm):  RED
#        tee -a, pipe on a known-hosts line, `SHKC off`, `=false`, `UKHF none`, YAML
#        `SHKC: no`, `1>`, `|& tee`, `| sudo -n tee`, `| dd of=`, `| sponge`,
#        KHC=<command>
#   A-pass  ssh_config KHC none                                          PASS
#   D-<dir> one hit planted in a new file under plugins/ apps/ scripts/ .github/ tests/  RED
#   H-a  guard's verdict stubbed to `exit 0`: the row-1 must-RED check must itself fail
#
#   Guard 2 (J-a, #12867: no raw dial outside the generator; no role field)
#   G2-1  `-o HostKey-Alias=web-1` added to a workflow ssh line (luks-verify)  RED (per-file count)
#   G2-1b `-o UserKnown-HostsFile=` appended to the same line                  RED (override arm)
#   G2-2  compliant files, then `-W 10.0.1.11:22` in a second, NEW script      RED (that file)
#   G2-3  an allow-listed file loses its hit (server.tf's comment)             RED (zero-hit entry)
#   G2-4  `jump = true` added back to a tftest fixture                         RED (role-field census)
#   G2-5  the dispatch: 0 files scanned                                        RED (row 2's run)
#   G2-P* one NEW file per dial pattern (-W, alias, proxy, 127.0.0.1 login,    RED once per pattern
#         --to-ports 22NN; #20: localhost, -l root / -p 22NN, a second --hostname ssh., -W $VAR)
#         and per override pattern (-o pin, -J)
#   G2-ok a proxy directive added INSIDE the generator, and `-j REDIRECT`      PASS
#   G2-D7-1  `-L 127.0.0.1:2232:10.0.1.11:22` local forward                    RED (dial arm)
#   G2-D7-2a `-o Port=2222` command-line port override                         RED (override arm)
#   G2-D7-2b `-o "UKHF /tmp/kh"` space-form override                           RED (override arm)
#   G2-D7-3a `-W"${HOST}":22` quoted-variable -W                               RED (dial arm)
#   G2-D7-3b `-W web-2:ssh` named-port -W                                      RED (dial arm)
#   G2-D7-4  `--hostname=ssh.example.test` equals-form cloudflared listener    RED (dial arm)
#   G2-D7-5  Terraform `connection {}` `bastion_host =` in a `.tf` file        RED (tf bastion census)
#   G2-D7-6  raw dial in an un-allowlisted `scripts/zz-helper.test.sh`         RED (no blanket test glob)
#   G2-D7-6b stale zero-hit entry in `G2_DIAL_TESTS`                           RED (stale allowlist)
#   G2-D7-6c override (`-o Port=2222`) planted in a `G2_DIAL_TESTS`-only file  RED (T4 DIAL/OVR independence)
#   G2-D7-6d stale zero-hit entry in `G2_OVR_TESTS`                            RED (stale allowlist)
#   G2-D7-6e stale zero-hit entry in `OVERRIDE_EXEMPT`                         RED (stale exemption)
#   G2-TSV-* TSV allow-list loader fail-closed rows (missing file, extra tab,  RED once per row
#            trailing tab, unknown arm, unsafe pathspec wildcard, empty arm)
#   G2-S3-*  bundled flags (-NL, -fNL, -nW, -nJ, -no), attached -Jjump,        RED once per pattern
#            quoted -W "10.0.1.11:22", -W web-2:22, -o LocalForward, $PORT
#   G2-S7-1  Terraform `.tf.json` `"bastion_host":`                            RED (tf bastion census)
#   G2-D7-ok `curl -L https://example.test`, `curl -L localhost:22`,           PASS
#            `tar -xJf` / `tar -xJvf`, and `bastion_host_ssh` in `.tf`/`.tf.json`
#
#   Guard 7 (J-a, T9: every bridge job tears the bridge down with teardown.sh)
#   G7-1  a bridge job's teardown step loses `if: always()` (jump-dial-probe)  RED
#   G7-2  the W13 `env -i` teardown omits BRIDGE_NAT_RULES                     RED (env-pass row)
#   G7-3  a bridge job's teardown no longer runs teardown.sh (luks-verify)     RED
#   G7-4  a step AFTER the teardown dials ${WEB_HOST_SSH}                      RED
#   G7-5  the dispatch: the sweep finds 0 bridge jobs                          RED (row 2's run)
#   G7-6  a bash-mode bridge caller omits `with.allowed-hosts` (luks-verify)   RED (TD-4 allowed-hosts pin)
#   G7-7  a Terraform-mode bridge caller sets `with.allowed-hosts`             RED (TD-4 allowed-hosts pin)
#
#   Guard 8 (J-b1, #12867: only jump-dial-probe.yml passes the rehearsal flag)
#   G8-1  a third caller (a bridge workflow) passes the flag                    RED
#   G8-2  the probe workflow no longer passes it                                RED (both must be found)
#   G8-3  the flag planted in a helper under tests/ (not an RH_TESTS suite)     RED
#   H-b  ssh_config SHKC yes + UKHF /tmp/kh                              PASS
#   K-pass  keyscan into a variable / into ssh-keygen -lf                PASS
#
# Every banned literal below is built by concatenation, so this file has zero Guard 1
# hits and needs no allow-list entry.
#
# The unmutated copy must be GREEN first; a RED baseline aborts (a RED row proves
# nothing when the tree is already red).
#
# Env: NO_TOFU_SRC  tree to copy (default: this repo's toplevel).
set -euo pipefail
unset NO_TOFU_SCANNER

export TMPDIR="${TMPDIR:-/var/tmp}"
SRC="${NO_TOFU_SRC:-$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)}"
GUARD_REL="tests/scripts/test-no-tofu-ssh.sh"

SHKC="StrictHost""KeyChecking"
UKHF="UserKnown""HostsFile"
GKHF="GlobalKnown""HostsFile"
KHC="KnownHosts""Command"
KS="ssh-""keyscan"
AN="accept""-new"
KH_REF='"$''KH"'                 # the text "$KH", as a workflow would spell it
GT='>'                             # a redirect operator, kept out of this file's own code

pass=0; fail=0; FAILURES=()
_report() {
  if [[ "$2" == ok ]]; then pass=$((pass + 1)); echo "[ok] $1"
  else fail=$((fail + 1)); FAILURES+=("$1"); echo "[FAIL] $1 ${3:-}" >&2; fi
}
# Instrument self-test (ADR-193): both reporter arms must move a counter, then unwind.
_report "instrument self-test (pass arm)" ok
_report "instrument self-test (fail arm)" bad "(expected; unwound)"
(( pass == 1 && fail == 1 )) || { echo "FAIL: reporter self-test" >&2; exit 1; }
pass=0; fail=0; FAILURES=()

WORK="$(mktemp -d "$TMPDIR/no-tofu-mut.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
COPY="$WORK/tree"; EMPTY="$WORK/empty"
mkdir -p "$COPY" "$EMPTY"

git -C "$SRC" ls-files -z --cached --others --exclude-standard -- . ':(exclude)knowledge-base/**' \
  | (cd "$SRC" && tar --null --ignore-failed-read -T - -cf - 2>/dev/null) | tar -C "$COPY" -xf -
# Every git call from here on targets the scratch trees under $WORK. `git_fixture_env` exports the
# ceiling (the parent of $WORK), a synthesized identity and config hermeticity into THIS shell, so
# neither `git init` can walk up into an enclosing repository.
# shellcheck source=../../plugins/soleur/test/lib/git-fixture-env.sh
source "${SRC}/plugins/soleur/test/lib/git-fixture-env.sh" \
  || { echo "FATAL: could not source the fixture git environment" >&2; exit 2; }
git_fixture_env "$WORK" || { echo "FATAL: git_fixture_env refused the fixture root $WORK" >&2; exit 2; }
git -C "$COPY" init -q
git -C "$COPY" -c core.compression=0 -c core.looseCompression=0 add -A >/dev/null 2>&1
git -C "$EMPTY" init -q

GUARD="$COPY/$GUARD_REL"
[[ -r "$GUARD" ]] || { echo "FAIL: guard not found in copy at $GUARD_REL" >&2; exit 1; }

_PLANTED_FILES=()
_PLANTED_DIRS=()
_MODIFIED_FILES=()
declare -A _MODIFIED_SET=()

_record_new_dirs() {
  local _d _i
  local -a _chain=()
  _d="$(dirname "$1")"
  while [[ "$_d" != "." && "$_d" != "/" && ! -d "$COPY/$_d" ]]; do
    _chain+=("$_d")
    _d="$(dirname "$_d")"
  done
  for (( _i=${#_chain[@]}-1; _i>=0; _i-- )); do
    _PLANTED_DIRS+=("${_chain[$_i]}")
  done
}

# _plant_prepare <relpath>: reserve a brand-new path inside $COPY for writing without overwriting tracked files.
_plant_prepare() {
  local _rel="$1"
  if [[ -e "$COPY/$_rel" || -L "$COPY/$_rel" ]]; then
    echo "FATAL: _plant_prepare refuses to overwrite existing path '$_rel'" >&2
    exit 2
  fi
  _record_new_dirs "$_rel"
  mkdir -p "$(dirname "$COPY/$_rel")"
  _PLANTED_FILES+=("$_rel")
}

# _plant <relpath> <content>: write content into a NEW file of the copy.
_plant() {
  _plant_prepare "$1"
  printf '%s\n' "$2" > "$COPY/$1"
}

# _plant_symlink <relpath> <target>: create a NEW symlink inside the copy.
_plant_symlink() {
  _plant_prepare "$1"
  ln -s "$2" "$COPY/$1"
}

# _track_edit <path>: record a tracked file inside $COPY before mutating or unlinking it.
_track_edit() {
  local _rel="${1#"$COPY"/}"
  if [[ -z "$_rel" || "$_rel" == /* ]]; then
    echo "FATAL: _track_edit expects a path inside \$COPY, got '$1'" >&2
    exit 2
  fi
  if [[ -f "$COPY/$_rel" && ! -s "$COPY/$_rel" ]]; then
    echo "FATAL: '$_rel' was emptied by _slim_copy; add it to SLIM_KEEP so this row mutates the real file" >&2
    exit 2
  fi
  if [[ -z "${_MODIFIED_SET[$_rel]:-}" ]]; then
    _MODIFIED_SET["$_rel"]=1
    _MODIFIED_FILES+=("$_rel")
  fi
}

_restore() {
  local _f _i
  if (( ${#_PLANTED_FILES[@]} > 0 )); then
    for _f in "${_PLANTED_FILES[@]}"; do rm -f "$COPY/$_f"; done
  fi
  if (( ${#_PLANTED_DIRS[@]} > 0 )); then
    for (( _i=${#_PLANTED_DIRS[@]}-1; _i>=0; _i-- )); do
      rmdir "$COPY/${_PLANTED_DIRS[$_i]}" 2>/dev/null || true
    done
  fi
  if (( ${#_MODIFIED_FILES[@]} > 0 )); then
    GIT_LITERAL_PATHSPECS=1 git -C "$COPY" checkout -q -- "${_MODIFIED_FILES[@]}"
  fi
  _PLANTED_FILES=()
  _PLANTED_DIRS=()
  _MODIFIED_FILES=()
  _MODIFIED_SET=()
}

_run_guard() { bash "$GUARD" >"$WORK/out" 2>&1; }   # rc of the guard

# expect_red LABEL: the guard must exit non-zero. Returns 0 when that held.
_check_red()  { if _run_guard; then return 1; else return 0; fi; }
_check_pass() { _run_guard; }

# _row_red LABEL NEEDLE: RED, and RED for this mutation (the output names NEEDLE).
_row_red() {
  local label="$1" needle="$2"
  if _check_red; then
    if grep -qF -- "$needle" "$WORK/out"; then _report "$label -> RED" ok
    else _report "$label -> RED for the right reason" bad "(output does not name '$needle')"; sed 's/^/    /' "$WORK/out" >&2; fi
  else _report "$label -> RED" bad "(guard PASSED on a mutated tree)"; sed 's/^/    /' "$WORK/out" >&2; fi
  _restore
}
_row_pass() {
  local label="$1"
  if _check_pass; then _report "$label -> PASS" ok
  else _report "$label -> PASS" bad "(guard failed)"; sed 's/^/    /' "$WORK/out" >&2; fi
  _restore
}

_HAS_RG=0
if command -v rg >/dev/null 2>&1 \
   && env -u RIPGREP_CONFIG_PATH rg --no-config --version 2>/dev/null | awk 'NR==1 && /^ripgrep / {ok=1} END{exit !ok}'; then
  _HAS_RG=1
fi
if [[ "${CI:-}" == "true" ]]; then
  if (( _HAS_RG )); then
    _report "CI ripgrep available" ok
  else
    _report "CI ripgrep available" bad "(CI=true requires ripgrep so mutation harness does not silently degrade to git mode)"
  fi
fi

# Baseline: the unmutated copy must be green. Pin NO_TOFU_SCANNER=rg when ripgrep is present so
# PARITY-baseline can never degrade into a tautological git-vs-git comparison.
# This run's `rg` is a pass-through that also records what the guard's stage 1 selected (_slim_copy).
if (( _HAS_RG )); then
  mkdir -p "$WORK/tee-rg-bin"
  _REAL_RG="$(command -v rg)"
  cat > "$WORK/tee-rg-bin/rg" <<SHIM
#!/usr/bin/env bash
for _a in "\$@"; do
  [[ "\$_a" != "--version" ]] || exec "$_REAL_RG" "\$@"
done
rc=0
"$_REAL_RG" "\$@" > "$WORK/rg.out" || rc=\$?
cat "$WORK/rg.out" >> "$WORK/rg-selected.z"
cat "$WORK/rg.out"
exit "\$rc"
SHIM
  chmod +x "$WORK/tee-rg-bin/rg"
  _base_ok=0
  PATH="$WORK/tee-rg-bin:$PATH" NO_TOFU_SCANNER=rg _run_guard || _base_ok=$?
  if (( _base_ok != 0 )); then
    echo "FAIL: baseline copy is RED under NO_TOFU_SCANNER=rg, so no mutation row can be interpreted. Guard output:" >&2
    sed 's/^/    /' "$WORK/out" >&2
    exit 1
  fi
else
  if ! _check_pass; then
    echo "FAIL: baseline copy is RED, so no mutation row can be interpreted. Guard output:" >&2
    sed 's/^/    /' "$WORK/out" >&2
    exit 1
  fi
fi
cp "$WORK/out" "$WORK/baseline-rg.out"
_report "baseline (unmutated copy) -> PASS" ok

# _slim_copy: make each row cheap WITHOUT changing what the guard decides. Both scanners have now read the
# full copy (rg above, git here, compared in PARITY-baseline). Every row would read the same ~9k unmutated
# files again, and all but a few dozen hold nothing the guard looks at. Those are emptied, never removed, so
# the universe, its counts and its floors stay the same. Kept whole: what the guard's own stage 1 selected
# (above), every .github file naming the bridge (guard 7), and SLIM_KEEP. Proof, on every run: the guard's output
# over the slim copy must be byte-identical to the full copy's, or the harness stops.
SLIM_KEEP=(
  "$GUARD_REL"
  tests/scripts/test-no-tofu-ssh-allowlist.tsv
  # Files a row edits (_track_edit refuses an emptied one).
  apps/web-platform/infra/tests/bastion-jump-locals.tftest.hcl
  apps/web-platform/package.json
  apps/web-platform/server/git-auth.ts
  scripts/jump-flip-preflight.test.sh
)
_slim_copy() {
  { cat "$WORK/rg-selected.z"; git -C "$COPY" grep -lzF -e cf-tunnel-ssh-bridge -- .github; printf '%s\0' "${SLIM_KEEP[@]}"; } > "$WORK/slim-keep.z"
  git -C "$COPY" ls-files -z > "$WORK/slim-all.z"
  python3 -I - "$COPY" "$WORK/slim-keep.z" "$WORK/slim-all.z" <<'PY'
import os, stat, sys
root = os.fsencode(sys.argv[1])
keep, every = ({p.removeprefix(b"./") for p in open(f, "rb").read().split(b"\0") if p} for f in sys.argv[2:4])
for rel in every - keep:
    path = os.path.join(root, rel)
    if stat.S_ISREG(os.lstat(path).st_mode):
        os.truncate(path, 0)
PY
  git -C "$COPY" add -A >/dev/null 2>&1
}
if (( _HAS_RG )); then
  _pg_rc=0
  NO_TOFU_SCANNER=git bash "$GUARD" >"$WORK/baseline-git.out" 2>&1 || _pg_rc=$?
  _slim_copy
  if ! _check_pass || ! cmp -s "$WORK/out" "$WORK/baseline-rg.out"; then
    echo "FAIL: the guard reads the slim copy differently from the full copy, so no mutation row can be interpreted:" >&2
    diff "$WORK/baseline-rg.out" "$WORK/out" | sed 's/^/    /' >&2 || true
    exit 1
  fi
fi

# Since J-a (#12867) the bridge's ONLY ssh_config writer is the generator; its final `Host *` block
# prints the pin as the quoted directive `'SHKC yes'` (one printf argument per directive).
BRIDGE="$COPY/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh"
_mutate_bridge() {
  _track_edit "$BRIDGE"
  cp "$BRIDGE" "$WORK/bridge.orig"
  sed -i "s/'${SHKC} yes'/'${SHKC} ${AN}'/" "$BRIDGE"
  ! cmp -s "$BRIDGE" "$WORK/bridge.orig"
}

# Row 1
if _mutate_bridge; then _row_red "row 1 generator pin flipped to ${AN}" "cf-tunnel-ssh-bridge/write-ssh-config.sh"
else _report "row 1 precondition" bad "(generator carries no '${SHKC} yes' to flip)"; _restore; fi

# Row 2: empty enumeration (0 files). Run the copy's guard pointed at an empty repo.
if NO_TOFU_ROOT="$EMPTY" bash "$GUARD" >"$WORK/out" 2>&1; then
  _report "row 2 empty enumeration -> RED" bad "(guard PASSED over 0 files)"
elif grep -q 'scanned files: 0' "$WORK/out" && grep -q 'scanned-file floor' "$WORK/out" \
     && grep -q 'expects 1 hit(s) and has 0' "$WORK/out"; then
  _report "row 2 empty enumeration -> RED (floor + zero-hit allow-list)" ok
else
  _report "row 2 empty enumeration -> RED for the right reasons" bad; sed 's/^/    /' "$WORK/out" >&2
fi
# G2-5 / G7-5: the same empty-tree run, read for the J-a guards' own floors.
if grep -q 'guard 2 scanned-file floor: 0 <' "$WORK/out" && grep -q 'guard 2 role-field census floor: 0 <' "$WORK/out"; then
  _report "G2-5 guard 2 over 0 files -> RED (dial and census floors)" ok
else _report "G2-5 guard 2 over 0 files -> RED" bad; sed 's/^/    /' "$WORK/out" >&2; fi
if grep -q 'TEARDOWN floor: 0 bridge job(s) found' "$WORK/out"; then
  _report "G7-5 guard 7 over 0 bridge jobs -> RED (floor)" ok
else _report "G7-5 guard 7 over 0 bridge jobs -> RED" bad; sed 's/^/    /' "$WORK/out" >&2; fi

# Row 3
# lower-case key, space-separated value, in a brand-new ssh_config-shaped file
_plant scripts/zz-new-mutation.conf "$(printf 'Host x\n  %s no' "${SHKC,,}")"
_row_red "row 3 lower-case ${SHKC,,} no in a new file" "zz-new-mutation.conf"

# Row 4
_track_edit ".github/workflows/git-data-cutover.yml"
printf '            %s /dev/null\n' "$UKHF" >> "$COPY/.github/workflows/git-data-cutover.yml"
_row_red "row 4 ssh_config ${UKHF} /dev/null in cutover.yml" "git-data-cutover.yml:"

# Row 5: #5914 deleted git-auth.ts's fallback arm and its allow-list entry, so ONE literal
# re-added there is a non-allow-listed hit.
_track_edit "apps/web-platform/server/git-auth.ts"
printf 'const MUTATION_OPTS = ["-o", "%s=%s"];\n' "$SHKC" "$AN" >> "$COPY/apps/web-platform/server/git-auth.ts"
_row_red "row 5 TOFU literal re-added to git-auth.ts" "apps/web-platform/server/git-auth.ts: 1 unpinned SSH host-key hit(s)"

# Row 5b: a third literal lands on git-data-ownership.test.sh's allow-listed line itself (it
# carries 2). A per-LINE count stays at 1; only the per-MATCH count sees 3.
GO="$COPY/apps/web-platform/infra/git-data-ownership.test.sh"
_track_edit "$GO"
cp "$GO" "$WORK/go.orig"
sed -i "s|${UKHF}=/dev/null -o BatchMode|${UKHF}=/dev/null -o ${SHKC}=no -o BatchMode|" "$GO"
# Positional precondition, not just "the file changed": same line count, still exactly ONE
# matching line, and three matches on it (a literal landing on a NEW line fails this).
go_lines_before="$(wc -l < "$WORK/go.orig")"; go_lines_after="$(wc -l < "$GO")"
go_hit_lines="$(grep -ciE "${SHKC}|${UKHF}" "$GO" || true)"
go_hits="$({ grep -oiE "${SHKC}=no|${UKHF}=/dev/null" "$GO" || true; } | wc -l)"
if cmp -s "$GO" "$WORK/go.orig" || [[ "$go_lines_before" != "$go_lines_after" ]] \
   || [[ "$go_hit_lines" != 1 ]] || [[ "$go_hits" -ne 3 ]]; then
  _report "row 5b precondition" bad "(lines ${go_lines_before}->${go_lines_after}, hit lines ${go_hit_lines}, hits ${go_hits})"; _restore
else _row_red "row 5b third literal on the SAME allow-listed line" "expects 2 hit(s) and has 3"; fi

# Row 6
_track_edit "$GUARD"
sed -i "/^ALLOWLIST=/a apps/web-platform/package.json|1|mutation row 6 (zero hits)" "$GUARD"
_row_red "row 6 zero-hit allow-list entry" "'apps/web-platform/package.json' (mutation row 6 (zero hits)) expects 1 hit(s) and has 0"

# Row 7
_plant .github/workflows/zz-mutation.yml "      - run: $KS 10.0.1.10 ${GT}${GT} ${KH_REF}"
_row_red "row 7 keyscan appended into \$KH in a workflow" "zz-mutation.yml"

# Row 8
_plant scripts/zz-mutation-8.sh "ssh -o \"${SHKC} ${AN}\" host true"
_row_red "row 8 quoted space form" "zz-mutation-8.sh"

# Row 9
_plant scripts/zz-mutation-9.sh "GIT_SSH_COMMAND=\"ssh -o ${SHKC}=no\" git fetch"
_row_red "row 9 GIT_SSH_COMMAND with =no" "zz-mutation-9.sh"

# A*: one NEW file per arm the header promises. Each line matches only its own arm, so a
# deleted arm leaves its row GREEN and this harness RED.
_arm() { # <n> <label> <line>
  _plant "scripts/zz-arm-$1.txt" "$3"
  _row_red "A$1 $2" "zz-arm-$1.txt"
}
_arm 1  "keyscan | tee -a"                 "$KS -t ecdsa h | tee -a ${KH_REF}"
_arm 2  "keyscan pipe on a known-hosts line" "$KS h 2${GT}/dev/null | install -m 600 /dev/stdin ~/.ssh/known""_hosts"
_arm 3  "ssh_config ${SHKC} off"           "  ${SHKC} off"
_arm 4  "${SHKC}=false"                    "ssh -o ${SHKC}=false host true"
_arm 5  "${UKHF} none"                     "  ${UKHF} none"
_arm 6  "YAML ${SHKC}: no"                 "    ${SHKC}: no"
_arm 7  "keyscan 1${GT}\$KH"               "$KS h 1${GT}${KH_REF}"
_arm 8  "keyscan |& tee"                   "$KS h |& tee kh"
_arm 9  "keyscan | sudo -n tee"            "$KS h | sudo -n tee -a /etc/ssh/pinned"
_arm 10 "keyscan | dd of="                 "$KS h | dd of=/root/.ssh/kh status=none"
_arm 11 "keyscan | sponge"                 "$KS h | sponge /root/.ssh/kh"
_arm 12 "${KHC}=<command>"                 "ssh -o ${KHC}=/usr/local/bin/print-keys host true"
_arm 13 "ssh_config ${KHC} <command>"      "  ${KHC} /usr/local/bin/print-keys %H"
# The guard-1 PASS rows (A-pass, row 10, H-b) use ssh_config directive syntax (CTO Ruling T4): guard 1
# scans ssh_config spellings identically to `-o`, while guard 2's override arm only targets command-line
# `-o` overrides, so these PASS rows need no blanket test-file exclusion.
_plant scripts/zz-arm-pass.conf "$(printf 'Host x\n  %s none' "$KHC")"
_row_pass "A-pass ${KHC} none (ssh_config)"

# D-<dir>: the enumeration reaches every top-level code directory.
for d in plugins apps scripts .github tests; do
  _plant "$d/zz-dir-probe.sh" "ssh -o ${SHKC}=no host true"
  _row_red "D-$d one hit planted under $d/" "$d/zz-dir-probe.sh"
done

# Row 10
_plant scripts/zz-mutation-10.conf "$(printf 'Host x\n  %s /dev/null' "$GKHF")"
_row_pass "row 10 ${GKHF} /dev/null alone (ssh_config)"

# H-b
_plant scripts/zz-mutation-hb.conf "$(printf 'Host x\n  %s yes\n  %s /tmp/kh' "$SHKC" "$UKHF")"
_row_pass "H-b ${SHKC} yes + ${UKHF} /tmp/kh (ssh_config)"

# K-pass: a keyscan captured by command substitution (the capture-script shape) and a
# keyscan piped into ssh-keygen for a fingerprint write no known-hosts file.
# shellcheck disable=SC2016  # the $(...) is literal text written into the planted file
_plant scripts/zz-mutation-kpass.sh "$(printf 'pin="$(%s -T 10 -t ecdsa 192.0.2.1 2>/dev/null)"\n%s -t ecdsa 192.0.2.1 2>/dev/null | ssh-keygen -lf -' "$KS" "$KS")"
_row_pass "K-pass keyscan into a variable / into ssh-keygen -lf"

# ── Guard 2 (J-a) ─────────────────────────────────────────────────────────────────────────────────
HKA="HostKey""Alias"; PJ="Proxy""Jump"; PC="Proxy""Command"; LO="root""@127.0.0.1"; TP="--to""-ports"
LV="$COPY/.github/workflows/workspaces-luks-verify.yml"
LV_LINE='            ${WEB_HOST_SSH} -o ConnectTimeout=15 -o ServerAliveInterval=15 -o ServerAliveCountMax=4 \'
# _mutate_line <file> <exact-line> <replacement>: replace ONE whole line; fails when the line is absent.
_mutate_line() {
  _track_edit "$1"
  python3 -I - "$1" "$2" "$3" <<'PY'
import sys
p, old, new = sys.argv[1:4]
lines = open(p).read().split("\n")
hits = [i for i, l in enumerate(lines) if l == old]
if len(hits) != 1: sys.exit(1)
lines[hits[0]] = new
open(p, "w").write("\n".join(lines))
PY
}
if _mutate_line "$LV" "$LV_LINE" "${LV_LINE% \\} -o ${HKA}=web-1 \\"; then
  _row_red "G2-1 -o ${HKA}=web-1 added to a workflow ssh line" ".github/workflows/workspaces-luks-verify.yml: 1 raw SSH dial hit(s)"
else _report "G2-1 precondition" bad "(the luks-verify bounded ssh line is absent)"; _restore; fi
if _mutate_line "$LV" "$LV_LINE" "${LV_LINE% \\} -o ${UKHF}=/tmp/kh \\"; then
  _row_red "G2-1b -o ${UKHF}= appended to a generated-config dial" "guard 2 override arm: 1 line(s)"
else _report "G2-1b precondition" bad "(the luks-verify bounded ssh line is absent)"; _restore; fi
_plant scripts/zz-g2-compliant.sh 'ssh -F "$BRIDGE_SSH_CONFIG" web-2 true'
_plant scripts/zz-g2-dial.sh "ssh -F cfg -""W 10.0.1.11:22 jump"
_row_red "G2-2 a -W to a private host in a second, NEW script" "scripts/zz-g2-dial.sh: 1 raw SSH dial hit(s)"
ST="$COPY/apps/web-platform/infra/server.tf"
if grep -q "${PC}" "$ST"; then
  _track_edit "$ST"
  sed -i "s/${PC}/proxy settings/" "$ST"
  _row_red "G2-3 an allow-listed file loses its hit (zero-hit entry)" "guard 2 dial allow-list entry 'apps/web-platform/infra/server.tf'"
else _report "G2-3 precondition" bad "(server.tf carries no ${PC} comment)"; _restore; fi
_track_edit "apps/web-platform/infra/tests/bastion-jump-locals.tftest.hcl"
printf '\n# mutation G2-4\n# web_hosts = { w = { jump = true } }\n%s\n' "ju""mp = true" >> "$COPY/apps/web-platform/infra/tests/bastion-jump-locals.tftest.hcl"
_row_red "G2-4 jump = true added back to a tftest fixture" "guard 2 role-field census: a web host carries a jump role field"
_g2p() { # <n> <label> <line>
  _plant "scripts/zz-g2p-$1.sh" "$3"
  _row_red "G2-P$1 $2" "scripts/zz-g2p-$1.sh"
}
_g2p 1 "-W to a private host"        "ssh -""W 10.0.1.20:22 web"
_g2p 2 "${HKA} git-data (ssh_config)" "  ${HKA} git-data"
_g2p 3 "${PJ}"                       "  ${PJ} web-1"
_g2p 4 "${PC}"                       "  ${PC} nc %h %p"
_g2p 5 "a login to the jump listener" "ssh ${LO} -p 2222 true"
_g2p 6 "a ${TP} 22NN NAT"            "sudo iptables -t nat -A OUTPUT -d 1.2.3.4 -p tcp --dport 22 -j REDIRECT ${TP} 2232"
_g2p 7 "-o ${GKHF}= (override)"      "ssh -o ${GKHF}=/dev/null -F cfg web-2 true"
_g2p 8 "-o ${SHKC}=no (override)"    "ssh -F cfg -o ${SHKC}=no web-2 true"
_g2p 9 "-J (override)"               "ssh -""J jump web-2 true"
# P10, P11 and P14 each match ONE pattern (fix round 3, test-design F4): a line matching two kept a row red when one arm
# was reverted, so the localhost, -l root and -p 22NN arms were each unguarded.
_g2p 10 "a login to localhost (#20)"  "ssh root""@localhost true"
_g2p 11 "-l root (#20)"               "ssh -""l root host true"
_g2p 14 "-p 22NN (#20)"               "ssh -""p 2223 host true"
_g2p 12 "a second ssh. listener (#20)" "cloudflared access tcp --host""name ssh.example.test --url 127.0.0.1:2223"
_g2p 13 "-W to a variable host (#20)" "ssh -""W \"\${HOST}:22\" web"
_track_edit "$BRIDGE"
printf '# %s jump: a comment inside the generator\n' "$PJ" >> "$BRIDGE"
_plant scripts/zz-g2-iptables.sh "sudo iptables -t nat -D OUTPUT -d 1.2.3.4 -p tcp --dport 22 -j REDIRECT"
_row_pass "G2-ok a proxy directive inside the generator, and iptables -j alone"

# Review D7 (#13764) six Guard 2 gaps + controls
_plant scripts/zz-g2-d7-1.sh "ssh -""L 127.0.0.1:2232:10.0.1.11:22 jump"
_row_red "G2-D7-1 -L local forward to private :22" "scripts/zz-g2-d7-1.sh: 1 raw SSH dial hit(s)"
_plant scripts/zz-g2-d7-2a.sh "ssh -""o Port=2222 web-2 true"
_row_red "G2-D7-2a -o Port=2222 (override)" "scripts/zz-g2-d7-2a.sh"
_plant scripts/zz-g2-d7-2b.sh "ssh -""o \"${UKHF} /tmp/kh\" web-2 true"
_row_red "G2-D7-2b -o \"${UKHF} /tmp/kh\" (space-form override)" "scripts/zz-g2-d7-2b.sh"
# shellcheck disable=SC2016  # literal ${HOST} written into the planted fixture
_plant scripts/zz-g2-d7-3a.sh 'ssh -''W"${HOST}":22 jump'
# shellcheck disable=SC2016  # literal ${HOST} in the row label
_row_red 'G2-D7-3a -W"${HOST}":22 (quoted var)' "scripts/zz-g2-d7-3a.sh: 1 raw SSH dial hit(s)"
_plant scripts/zz-g2-d7-3b.sh "ssh -""W web-2:ssh jump"
_row_red "G2-D7-3b -W web-2:ssh (named port)" "scripts/zz-g2-d7-3b.sh: 1 raw SSH dial hit(s)"
_plant scripts/zz-g2-d7-4.sh "cloudflared access tcp --host""name=ssh.example.test --url 127.0.0.1:2223"
_row_red "G2-D7-4 --hostname=ssh. (= form)" "scripts/zz-g2-d7-4.sh: 1 raw SSH dial hit(s)"
_plant apps/web-platform/infra/zz-g2-d7-5.tf 'resource "null_resource" "x" { connection { bastion_''host = "10.0.1.70" } }'
_row_red "G2-D7-5 Terraform connection bastion_host" "apps/web-platform/infra/zz-g2-d7-5.tf"
_plant scripts/zz-helper.test.sh "ssh -""W 10.0.1.11:22 jump"
_row_red "G2-D7-6 raw dial in un-allowlisted *.test.sh" "scripts/zz-helper.test.sh: 1 raw SSH dial hit(s)"
_track_edit "tests/scripts/test-no-tofu-ssh-allowlist.tsv"
printf 'dial\tapps/web-platform/package.json\tmutation G2-D7-6b (zero hits)\n' >> "$COPY/tests/scripts/test-no-tofu-ssh-allowlist.tsv"
_row_red "G2-D7-6b stale zero-hit entry in G2_DIAL_TESTS" "guard 2 dial test allow-list entry 'apps/web-platform/package.json' has 0 dial hit(s)"
# TD-3 (T4 DIAL/OVR independence + G2_OVR_TESTS stale-hole) & PAT-8 (OVERRIDE_EXEMPT stale-hole)
_track_edit "scripts/jump-flip-preflight.test.sh"
printf '\n# mutation G2-D7-6c\nssh -%so Port=2222 web-2 true\n' "" >> "$COPY/scripts/jump-flip-preflight.test.sh"
_row_red "G2-D7-6c -o override in a G2_DIAL_TESTS-only file" "guard 2 override arm:"
_track_edit "tests/scripts/test-no-tofu-ssh-allowlist.tsv"
printf 'ovr\tapps/web-platform/package.json\tmutation G2-D7-6d (zero hits)\n' >> "$COPY/tests/scripts/test-no-tofu-ssh-allowlist.tsv"
_row_red "G2-D7-6d stale zero-hit entry in G2_OVR_TESTS" "guard 2 override test allow-list entry 'apps/web-platform/package.json' has 0 override hit(s)"
_track_edit "$GUARD"
sed -i '/^OVERRIDE_EXEMPT=(/a \  "apps/web-platform/package.json|mutation G2-D7-6e (zero hits)"' "$GUARD"
_row_red "G2-D7-6e stale zero-hit entry in OVERRIDE_EXEMPT" "guard 2 override exemption 'apps/web-platform/package.json' has 0 override hit(s)"

# TD-TSV-2 & SEC-ESC-01: TSV allow-list loader fail-closed mutation rows
_track_edit "tests/scripts/test-no-tofu-ssh-allowlist.tsv"
rm -f "$COPY/tests/scripts/test-no-tofu-ssh-allowlist.tsv"
_row_red "G2-TSV-1 missing allowlist TSV" "guard 2 test allow-list file 'tests/scripts/test-no-tofu-ssh-allowlist.tsv' is missing or unreadable."
_track_edit "tests/scripts/test-no-tofu-ssh-allowlist.tsv"
printf 'dial\t\tapps/web-platform/package.json\tconsecutive tabs\n' >> "$COPY/tests/scripts/test-no-tofu-ssh-allowlist.tsv"
_row_red "G2-TSV-2a consecutive-tab row in allowlist TSV" "expected exactly 3 tab-separated fields"
_track_edit "tests/scripts/test-no-tofu-ssh-allowlist.tsv"
printf 'dial\tapps/web-platform/package.json\ttrailing tab\t\n' >> "$COPY/tests/scripts/test-no-tofu-ssh-allowlist.tsv"
_row_red "G2-TSV-2b trailing-tab row in allowlist TSV" "expected exactly 3 tab-separated fields"
_track_edit "tests/scripts/test-no-tofu-ssh-allowlist.tsv"
printf 'bogus\tapps/web-platform/package.json\tunknown arm\n' >> "$COPY/tests/scripts/test-no-tofu-ssh-allowlist.tsv"
_row_red "G2-TSV-3 unknown arm in allowlist TSV" "unknown arm 'bogus'"
_track_edit "tests/scripts/test-no-tofu-ssh-allowlist.tsv"
printf 'dial\tscripts/*.sh\twildcard path\n' >> "$COPY/tests/scripts/test-no-tofu-ssh-allowlist.tsv"
_row_red "G2-TSV-4 wildcard pathspec in allowlist TSV" "unsafe path 'scripts/*.sh'"
_track_edit "tests/scripts/test-no-tofu-ssh-allowlist.tsv"
sed -i '/^ovr\t/d' "$COPY/tests/scripts/test-no-tofu-ssh-allowlist.tsv"
_row_red "G2-TSV-5 empty ovr arm in allowlist TSV" "has 0 ovr entries."

# SEC-03 & SEC-07: bundled short flags, attached -J, quoted/fleet -W, -o LocalForward, $PORT, .tf.json bastion_host
_plant scripts/zz-g2-s3-1.sh "ssh -""NL 127.0.0.1:2232:10.0.1.11:22 jump"
_row_red "G2-S3-1 bundled -NL local forward" "scripts/zz-g2-s3-1.sh: 1 raw SSH dial hit(s)"
_plant scripts/zz-g2-s3-2.sh "ssh -""fNL 2232:10.0.1.11:22 jump"
_row_red "G2-S3-2 bundled -fNL short local forward" "scripts/zz-g2-s3-2.sh: 1 raw SSH dial hit(s)"
_plant scripts/zz-g2-s3-3.sh "ssh -""nW 10.0.1.11:22 jump"
_row_red "G2-S3-3 bundled -nW direct-tcpip" "scripts/zz-g2-s3-3.sh: 1 raw SSH dial hit(s)"
_plant scripts/zz-g2-s3-4.sh "ssh -""nJ jump web-2 true"
_row_red "G2-S3-4 bundled -nJ override" "scripts/zz-g2-s3-4.sh"
_plant scripts/zz-g2-s3-5.sh "ssh -""no ${UKHF}=/tmp/kh web-2 true"
_row_red "G2-S3-5 bundled -no ${UKHF} override" "scripts/zz-g2-s3-5.sh"
_plant scripts/zz-g2-s3-6.sh "ssh -F cfg -""Jjump web-2 true"
_row_red "G2-S3-6 attached -Jjump override" "scripts/zz-g2-s3-6.sh"
_plant scripts/zz-g2-s3-6b.sh "ssh -""nJw-1 web-2 true"
_row_red "G2-S3-6b bundled attached -nJw-1 override" "scripts/zz-g2-s3-6b.sh"
_plant scripts/zz-g2-s3-6c.sh 'ssh -''nJ"-host" web-2 true'
_row_red 'G2-S3-6c bundled attached -nJ"-host" override' "scripts/zz-g2-s3-6c.sh"
_plant scripts/zz-g2-s3-7.sh 'ssh -''W "10.0.1.11:22" jump'
_row_red 'G2-S3-7 quoted -W "10.0.1.11:22"' "scripts/zz-g2-s3-7.sh: 1 raw SSH dial hit(s)"
_plant scripts/zz-g2-s3-8.sh "ssh -""W web-2:22 jump"
_row_red "G2-S3-8 fleet hostname -W web-2:22" "scripts/zz-g2-s3-8.sh: 1 raw SSH dial hit(s)"
_plant scripts/zz-g2-s3-9.sh "ssh -""o \"Local""Forward 127.0.0.1:2232 10.0.1.11:22\" jump"
_row_red "G2-S3-9 -o LocalForward override" "scripts/zz-g2-s3-9.sh"
# shellcheck disable=SC2016  # literal $PORT written into the planted fixtures
_plant scripts/zz-g2-s3-10.sh 'ssh -''o Port="$PORT" web-2 true'
# shellcheck disable=SC2016  # literal $PORT in the row label
_row_red 'G2-S3-10 -o Port="$PORT" override' "scripts/zz-g2-s3-10.sh"
# shellcheck disable=SC2016  # literal $PORT written into the planted fixtures
_plant scripts/zz-g2-s3-11.sh 'ssh -''L 127.0.0.1:2232:10.0.1.11:"$PORT" jump'
# shellcheck disable=SC2016  # literal $PORT in the row label
_row_red 'G2-S3-11 -L ...:"$PORT" local forward' "scripts/zz-g2-s3-11.sh: 1 raw SSH dial hit(s)"
_plant apps/web-platform/infra/zz-g2-s7-1.tf.json '{"resource":{"null_resource":{"x":{"connection":{"bastion_''host":"10.0.1.70"}}}}}'
_row_red "G2-S7-1 Terraform .tf.json connection bastion_host" "apps/web-platform/infra/zz-g2-s7-1.tf.json"

_plant scripts/zz-g2-d7-curl-https.sh "curl -""L https://example.test"
_plant scripts/zz-g2-d7-curl-lo.sh "curl -""L localhost:22"
_plant scripts/zz-g2-d7-tar-xz.sh 'tar -xJf archive.tar.xz && tar -xJvf archive.tar.xz'
_plant apps/web-platform/infra/zz-g2-d7-tf-ok.tf "$(printf 'locals {\n  bastion_host_ssh = "ok"\n}\n')"
_plant apps/web-platform/infra/zz-g2-d7-tf-ok.tf.json '{"locals":{"bastion_host_ssh":"ok"}}'
_row_pass "G2-D7-ok curl -L https/localhost:22, tar -xJf/-xJvf, and bastion_host_ssh in .tf/.tf.json"

# ── Guard 7 (J-a) ─────────────────────────────────────────────────────────────────────────────────
PR="$COPY/.github/workflows/jump-dial-probe.yml"
if _mutate_line "$PR" "        if: always()" "        if: success()"; then
  _row_red "G7-1 a bridge job's teardown loses if: always()" "jump-dial-probe.yml job=probe: the teardown step 'Tear down the SSH bridge' is not if: always()"
else _report "G7-1 precondition" bad "(jump-dial-probe.yml carries no single if: always() line)"; _restore; fi
GD="$COPY/.github/workflows/git-data-cutover.yml"
if grep -qF ' BRIDGE_NAT_RULES="${BRIDGE_NAT_RULES:-}"' "$GD"; then
  _track_edit "$GD"
  sed -i 's/ BRIDGE_NAT_RULES="${BRIDGE_NAT_RULES:-}"//' "$GD"
  _row_red "G7-2 the W13 env -i teardown omits BRIDGE_NAT_RULES" "does not pass BRIDGE_NAT_RULES"
else _report "G7-2 precondition" bad "(git-data-cutover.yml passes no BRIDGE_NAT_RULES)"; _restore; fi
if [[ "$(grep -c 'run: bash .github/actions/cf-tunnel-ssh-bridge/teardown.sh' "$LV")" == 1 ]]; then
  _track_edit "$LV"
  sed -i 's|run: bash .github/actions/cf-tunnel-ssh-bridge/teardown.sh|run: echo "teardown skipped"|' "$LV"
  _row_red "G7-3 a bridge job's teardown no longer runs teardown.sh" "workspaces-luks-verify.yml job=verify: no step after the bridge runs"
else _report "G7-3 precondition" bad "(luks-verify has no single teardown.sh step)"; _restore; fi
_track_edit "$PR"
# shellcheck disable=SC2016  # the ${WEB_HOST_SSH} is literal workflow text
printf '\n      - name: late dial\n        run: ${WEB_HOST_SSH} "$WEB_HOST" true\n' >> "$PR"
_row_red "G7-4 a step after the teardown dials through the bridge" "step 'late dial' dials through the bridge AFTER its teardown"
if _mutate_line "$LV" "          allowed-hosts: web-1" "          # allowed-hosts omitted"; then
  _row_red "G7-6 bash-mode bridge caller omits with.allowed-hosts" "bash-mode bridge step 'CF Tunnel SSH bridge' sets server-ip without with.allowed-hosts"
else _report "G7-6 precondition" bad "(luks-verify has no single allowed-hosts: web-1 line)"; _restore; fi
AD="$COPY/.github/workflows/apply-deploy-pipeline-fix.yml"
if _mutate_line "$AD" "          cloudflared-sha256: \${{ env.CLOUDFLARED_SHA256 }}" $'          cloudflared-sha256: ${{ env.CLOUDFLARED_SHA256 }}\n          allowed-hosts: web-1'; then
  _row_red "G7-7 Terraform-mode bridge caller sets with.allowed-hosts" "Terraform-mode bridge step 'CF Tunnel SSH bridge' sets with.allowed-hosts without server-ip"
else _report "G7-7 precondition" bad "(apply-deploy-pipeline-fix has no single cloudflared-sha256 line)"; _restore; fi

# Guard 8. The flag text is built by concatenation, like the banned literals above.
RHF="--rehearsal""-via"
_track_edit ".github/workflows/workspaces-luks-verify.yml"
printf '\n      - run: bash .github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh %s web-2\n' "$RHF" >> "$COPY/.github/workflows/workspaces-luks-verify.yml"
_row_red "G8-1 a third caller passes the rehearsal flag" "guard 8 rehearsal census"
if grep -qF -- "$RHF" "$PR"; then
  _track_edit "$PR"
  sed -i "s/$RHF/--rehearsal-off/g" "$PR"
  _row_red "G8-2 the probe workflow no longer passes the rehearsal flag" "guard 8 rehearsal census"
else _report "G8-2 precondition" bad "(jump-dial-probe.yml carries no rehearsal flag)"; _restore; fi
_plant tests/scripts/lib/x.sh "bash write-ssh-config.sh --holder bastion ${RHF} web-2"
_row_red "G8-3 the flag planted in a helper under tests/" "tests/scripts/lib/x.sh"

# H-a: neuter the guard's verdict, then apply row 1. The must-RED check must now FAIL
# (return non-zero), proving the harness cannot be satisfied by a guard that always passes.
_track_edit "$GUARD"
sed -i '0,/^set -euo pipefail$/s//set -euo pipefail\nexit 0/' "$GUARD"
if _mutate_bridge; then
  if _check_red; then _report "H-a stubbed guard is caught" bad "(must-RED check still succeeded)"
  else _report "H-a stubbed guard (exit 0) fails the row-1 must-RED check" ok; fi
else
  _report "H-a precondition" bad "(generator carries no '${SHKC} yes' to flip)"
fi
_restore

# ── Differential rg-vs-git parity, fail-closed scanner, symlink & long-line rows (#13881) ────────
# 1-file tracked mini-repo so SCAN-auto-fallback, SCAN-auto-selects-rg, SCAN-rg-stage1-error, and
# PERF-longline exercise Stage-1 rg non-vacuously without full-repo timing noise.
MINI="$WORK/mini"
mkdir -p "$MINI"
git -C "$MINI" init -q
printf 'ssh -o %s=no host true\n' "$SHKC" > "$MINI/mini-hit.sh"
git -C "$MINI" add -A >/dev/null 2>&1

# SCAN-invalid: unknown NO_TOFU_SCANNER value must fail closed (rc >= 2).
_sc_rc=0
NO_TOFU_SCANNER=bogus NO_TOFU_ROOT="$EMPTY" bash "$GUARD" >"$WORK/out" 2>&1 || _sc_rc=$?
if (( _sc_rc >= 2 )) && grep -qF "unsupported NO_TOFU_SCANNER" "$WORK/out"; then
  _report "SCAN-invalid bogus NO_TOFU_SCANNER -> fail-closed (rc=$_sc_rc)" ok
else
  _report "SCAN-invalid bogus NO_TOFU_SCANNER" bad "(rc=$_sc_rc)"; sed 's/^/    /' "$WORK/out" >&2
fi

# Shims: (a) ugrep-bin/rg rejects --version as ugrep and exits 99 on any scan call (kills never-fallback mutant);
# (b) no-rg-bin excludes rg entirely; (c) stage1-err-bin/rg passes --version as ripgrep and exits 2 on scan;
# (d) rec-rg-bin/rg records invocation and execs real rg (kills always-git mutant).
mkdir -p "$WORK/ugrep-bin" "$WORK/no-rg-bin" "$WORK/stage1-err-bin" "$WORK/rec-rg-bin"
cat > "$WORK/ugrep-bin/rg" <<'SHIM'
#!/usr/bin/env bash
for _a in "$@"; do
  if [[ "$_a" == "--version" ]]; then
    printf 'ugrep 6.0.0\n'
    exit 0
  fi
done
exit 99
SHIM
chmod +x "$WORK/ugrep-bin/rg"

cat > "$WORK/stage1-err-bin/rg" <<'SHIM'
#!/usr/bin/env bash
for _a in "$@"; do
  if [[ "$_a" == "--version" ]]; then
    printf 'ripgrep 14.0.0\n'
    exit 0
  fi
done
printf 'simulated stage-1 I/O error\n' >&2
exit 2
SHIM
chmod +x "$WORK/stage1-err-bin/rg"

for _tool in bash git python3 awk sed grep sort cat wc tr mktemp rm dirname head cut env nproc sysctl; do
  _tpath="$(command -v "$_tool" 2>/dev/null || true)"
  [[ -n "$_tpath" ]] && ln -sf "$_tpath" "$WORK/no-rg-bin/$_tool"
done

_sc_rc=0
PATH="$WORK/ugrep-bin:$PATH" NO_TOFU_SCANNER=rg NO_TOFU_ROOT="$EMPTY" bash "$GUARD" >"$WORK/out" 2>&1 || _sc_rc=$?
if (( _sc_rc >= 2 )) && grep -qF "not available" "$WORK/out"; then
  _report "SCAN-rg-ugrep fake ugrep shim rejected under NO_TOFU_SCANNER=rg (rc=$_sc_rc)" ok
else
  _report "SCAN-rg-ugrep fake ugrep shim rejected" bad "(rc=$_sc_rc)"; sed 's/^/    /' "$WORK/out" >&2
fi

_sc_rc=0
PATH="$WORK/no-rg-bin" NO_TOFU_SCANNER=rg NO_TOFU_ROOT="$EMPTY" bash "$GUARD" >"$WORK/out" 2>&1 || _sc_rc=$?
if (( _sc_rc >= 2 )) && grep -qF "not available" "$WORK/out"; then
  _report "SCAN-rg-missing absent rg rejected under NO_TOFU_SCANNER=rg (rc=$_sc_rc)" ok
else
  _report "SCAN-rg-missing absent rg rejected" bad "(rc=$_sc_rc)"; sed 's/^/    /' "$WORK/out" >&2
fi

_sc_rc=0
PATH="$WORK/ugrep-bin:$PATH" NO_TOFU_SCANNER=auto NO_TOFU_ROOT="$MINI" \
  NO_TOFU_MIN_FILES=0 NO_TOFU_DIAL_MIN_FILES=0 NO_TOFU_CENSUS_MIN_FILES=0 \
  NO_TOFU_MIN_BRIDGE_JOBS=0 NO_TOFU_MIN_BASH_BRIDGE_STEPS=0 \
  bash "$GUARD" >"$WORK/out" 2>&1 || _sc_rc=$?
if (( _sc_rc == 1 )) && grep -qF "mini-hit.sh: 1 unpinned SSH host-key hit(s)" "$WORK/out"; then
  _report "SCAN-auto-fallback ugrep shim falls back to git on 1-file repo (rc=1, mini-hit.sh caught)" ok
else
  _report "SCAN-auto-fallback ugrep shim falls back to git" bad "(rc=$_sc_rc)"; sed 's/^/    /' "$WORK/out" >&2
fi

_sc_rc=0
PATH="$WORK/stage1-err-bin:$PATH" NO_TOFU_SCANNER=rg NO_TOFU_ROOT="$MINI" \
  NO_TOFU_MIN_FILES=0 NO_TOFU_DIAL_MIN_FILES=0 NO_TOFU_CENSUS_MIN_FILES=0 \
  NO_TOFU_MIN_BRIDGE_JOBS=0 NO_TOFU_MIN_BASH_BRIDGE_STEPS=0 \
  bash "$GUARD" >"$WORK/out" 2>&1 || _sc_rc=$?
if (( _sc_rc == 2 )) && grep -qF "stage-1 rg" "$WORK/out"; then
  _report "SCAN-rg-stage1-error Stage-1 rg rc=2 fails closed (rc=2)" ok
else
  _report "SCAN-rg-stage1-error Stage-1 rg rc=2 fails closed" bad "(rc=$_sc_rc)"; sed 's/^/    /' "$WORK/out" >&2
fi

if (( _HAS_RG )); then
  _REAL_RG="$(command -v rg)"
  cat > "$WORK/rec-rg-bin/rg" <<SHIM
#!/usr/bin/env bash
for _a in "\$@"; do
  if [[ "\$_a" == "--version" ]]; then
    exec "$_REAL_RG" "\$@"
  fi
done
: > "$WORK/rg-invoked"
exec "$_REAL_RG" "\$@"
SHIM
  chmod +x "$WORK/rec-rg-bin/rg"
  rm -f "$WORK/rg-invoked"
  _sc_rc=0
  PATH="$WORK/rec-rg-bin:$PATH" NO_TOFU_SCANNER=auto NO_TOFU_ROOT="$MINI" \
    NO_TOFU_MIN_FILES=0 NO_TOFU_DIAL_MIN_FILES=0 NO_TOFU_CENSUS_MIN_FILES=0 \
    NO_TOFU_MIN_BRIDGE_JOBS=0 NO_TOFU_MIN_BASH_BRIDGE_STEPS=0 \
    bash "$GUARD" >"$WORK/out" 2>&1 || _sc_rc=$?
  if (( _sc_rc == 1 )) && [[ -f "$WORK/rg-invoked" ]] && grep -qF "mini-hit.sh: 1 unpinned SSH host-key hit(s)" "$WORK/out"; then
    _report "SCAN-auto-selects-rg auto dispatches real rg on 1-file repo (rc=1, marker written)" ok
  else
    _report "SCAN-auto-selects-rg auto dispatches real rg" bad "(rc=$_sc_rc invoked=$([[ -f "$WORK/rg-invoked" ]] && echo yes || echo no))"
    sed 's/^/    /' "$WORK/out" >&2
  fi

  # PARITY-baseline (both baselines ran over the FULL copy, before _slim_copy): byte-identical stdout.
  if (( _pg_rc == 0 )) && cmp -s "$WORK/baseline-rg.out" "$WORK/baseline-git.out"; then
    _report "PARITY-baseline rg vs git byte-identical stdout -> PASS" ok
  else
    _report "PARITY-baseline rg vs git" bad "(rc_git=$_pg_rc)"
    diff -u "$WORK/baseline-git.out" "$WORK/baseline-rg.out" | head -n 40 | sed 's/^/    /' >&2 || true
  fi

  # PARITY-multi-red (1x rg vs 1x git across 8 simultaneous violation classes, incl. root `-`).
  _plant scripts/zz-par-g1.sh "ssh -o ${SHKC}=no host true"
  _plant scripts/zz-par-g2.sh "ssh -""W 10.0.1.11:22 -""o Port=2222 jump"
  _plant scripts/zz-par-g8.sh "bash write-ssh-config.sh ${RHF} web-2"
  _plant 'scripts/zz-glob-[id]/evil.sh' "ssh -o ${SHKC}=no host true"
  _plant "-" "ssh -o ${SHKC}=no host true"
  _plant_prepare scripts/zz-par-bom.sh
  _plant_prepare scripts/zz-par-nul8k.sh
  python3 -I - "$COPY/scripts/zz-par-bom.sh" "$COPY/scripts/zz-par-nul8k.sh" "$SHKC" <<'PY'
import sys
bom_p, nul_p, shkc = sys.argv[1:4]
line = f"ssh -o {shkc}=no host true\n".encode("ascii")
with open(bom_p, "wb") as fh:
    fh.write(b"\xff\xfe\n" + line)
with open(nul_p, "wb") as fh:
    fh.write(b"a" * 8100 + b"\x00\n" + line)
PY
  _plant knowledge-base/zz-par-kb.tf "$(printf 'resource "null_resource" "p" { connection { %s = "10.0.1.70" } }\nlocals { %s = true }' "bastion_""host" "ju""mp")"

  _rg_rc=0; NO_TOFU_SCANNER=rg bash "$GUARD" >"$WORK/par-rg.out" 2>&1 || _rg_rc=$?
  _gt_rc=0; NO_TOFU_SCANNER=git bash "$GUARD" >"$WORK/par-git.out" 2>&1 || _gt_rc=$?
  LC_ALL=C sort "$WORK/par-rg.out" >"$WORK/par-rg.sorted"
  LC_ALL=C sort "$WORK/par-git.out" >"$WORK/par-git.sorted"
  _par_missing=""
  for _needle in \
    "scripts/zz-par-g1.sh" \
    "scripts/zz-par-g2.sh" \
    "scripts/zz-par-g8.sh" \
    "scripts/zz-glob-[id]/evil.sh" \
    "-: 1 unpinned SSH host-key hit(s)" \
    "scripts/zz-par-bom.sh" \
    "scripts/zz-par-nul8k.sh" \
    "knowledge-base/zz-par-kb.tf"; do
    if ! grep -qF -- "$_needle" "$WORK/par-rg.out" || ! grep -qF -- "$_needle" "$WORK/par-git.out"; then
      _par_missing="${_par_missing:+${_par_missing}, }$_needle"
    fi
  done
  if (( _rg_rc == 1 && _gt_rc == 1 )) && [[ -z "$_par_missing" ]] && cmp -s "$WORK/par-rg.sorted" "$WORK/par-git.sorted"; then
    _report "PARITY-multi-red rg vs git exact sorted diagnostics across 8 classes -> RED" ok
  else
    _report "PARITY-multi-red rg vs git" bad "(rg_rc=$_rg_rc git_rc=$_gt_rc missing=[$_par_missing])"
    diff -u "$WORK/par-git.sorted" "$WORK/par-rg.sorted" | head -n 40 | sed 's/^/    /' >&2 || true
  fi
  _restore

  # SYM-parity (non-vacuous): leaf dir/file-hit/dangling/tracked-swap + ancestor-dir symlink swap
  # (exercises ancestors_ok() where os.lstat on the leaf follows the intermediate symlink to S_ISREG).
  _plant_symlink scripts/zz-sym-dir ../apps/web-platform/infra
  _plant_symlink scripts/zz-sym-hit ../tests/scripts/test-no-tofu-ssh.sh
  _plant_symlink scripts/zz-sym-dangling /nonexistent-no-tofu-target
  _track_edit apps/web-platform/package.json
  rm -f "$COPY/apps/web-platform/package.json"
  ln -s ../../tests/scripts/test-no-tofu-ssh.sh "$COPY/apps/web-platform/package.json"
  mkdir -p "$WORK/evil-ancestor-dir"
  printf 'ssh -o %s=no host true\n' "$SHKC" > "$WORK/evil-ancestor-dir/sample-stream.ndjson"
  _track_edit scripts/dogfood/fixtures
  rm -rf "$COPY/scripts/dogfood/fixtures"
  ln -s "$WORK/evil-ancestor-dir" "$COPY/scripts/dogfood/fixtures"
  _sym_rc=0; NO_TOFU_SCANNER=rg bash "$GUARD" >"$WORK/out" 2>&1 || _sym_rc=$?
  rm -f "$COPY/scripts/dogfood/fixtures"
  if (( _sym_rc == 0 )) && grep -qF "[ok] allow-list tests/scripts/test-no-tofu-ssh.sh = 5" "$WORK/out"; then
    _report "SYM-parity non-vacuous symlinks (dir/file-hit/dangling/tracked-swap/ancestor-dir) -> PASS" ok
  else
    _report "SYM-parity non-vacuous symlinks" bad "(rc=$_sym_rc)"; sed 's/^/    /' "$WORK/out" >&2
  fi
  _restore

  # PERF-longline: ~160 KB single line of benign flags ending in a Guard 1 hit in an isolated 1-file
  # repo so elapsed time measures only the long-line scan without full-repo or Guard-7 clock noise.
  LONGLINE_REPO="$WORK/longline"
  mkdir -p "$LONGLINE_REPO"
  git -C "$LONGLINE_REPO" init -q
  _ll="-o ConnectTimeout=5 -p 8080 -j ACCEPT "
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do _ll="${_ll}${_ll}"; done
  printf '%sssh -o %s=no host\n' "$_ll" "$SHKC" > "$LONGLINE_REPO/zz-perf-longline.sh"
  git -C "$LONGLINE_REPO" add -A >/dev/null 2>&1
  _ll_t0="$(date +%s)"
  _ll_rc=0
  NO_TOFU_SCANNER=rg NO_TOFU_ROOT="$LONGLINE_REPO" \
    NO_TOFU_MIN_FILES=0 NO_TOFU_DIAL_MIN_FILES=0 NO_TOFU_CENSUS_MIN_FILES=0 \
    NO_TOFU_MIN_BRIDGE_JOBS=0 NO_TOFU_MIN_BASH_BRIDGE_STEPS=0 \
    bash "$GUARD" >"$WORK/out" 2>&1 || _ll_rc=$?
  _ll_dt=$(( $(date +%s) - _ll_t0 ))
  if (( _ll_rc == 1 && _ll_dt < 5 )) && grep -qF "zz-perf-longline.sh" "$WORK/out"; then
    _report "PERF-longline (~160KB single line in isolated repo -> RED in ${_ll_dt}s)" ok
  else
    _report "PERF-longline" bad "(rc=$_ll_rc elapsed=${_ll_dt}s)"; sed 's/^/    /' "$WORK/out" >&2
  fi
fi

# End-of-suite cleanliness invariant: proves targeted _restore left zero drift or stray files/dirs.
# $COPY uses `git init && git add -A` with no HEAD commit, so pristine files show `A  ` in porcelain;
# any unstaged edit/delete (`git diff --name-only`) or leftover untracked file (`ls-files --others`) is dirty.
_dirty_diff="$(git -C "$COPY" diff --name-only)"
_dirty_untracked="$(git -C "$COPY" ls-files --others --exclude-standard)"
if [[ -z "$_dirty_diff" && -z "$_dirty_untracked" \
   && ! -e "$COPY/tests/scripts/lib/x.sh" \
   && ! -d "$COPY/scripts/zz-glob-[id]" \
   && ! -d "$COPY/knowledge-base" ]]; then
  _report "targeted _restore cleanliness (0 unstaged diffs, 0 untracked files, 0 stray dirs)" ok
else
  _report "targeted _restore cleanliness" bad "(diff=[$_dirty_diff] untracked=[$_dirty_untracked])"
fi

echo "test-no-tofu-ssh-mutation: $pass passed, $fail failed"
if (( fail )); then printf '  - %s\n' "${FAILURES[@]}" >&2; exit 1; fi
