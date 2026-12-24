#!/usr/bin/env bash
# Mutation battery for web-host-provisioner-parity.test.sh (#7000).
#
# WHY THIS EXISTS. The guard is GREEN against the tree it ships with, as every drift guard is
# on the day it lands. Green says nothing about whether it CAN go red. This battery breaks
# each invariant on a SANDBOX COPY and requires the guard to fail -- and to fail for the RIGHT
# REASON.
#
# THE ATTRIBUTION RULE IS THE POINT. The first version of this battery credited any non-zero
# exit. Review proved that scored nine unrelated checks as covered (one mutation tripped a
# floor plus ten §2 failures, so neutering the check it was named for changed nothing), and
# scored a `UnicodeDecodeError` crash as a detection. Every case here therefore names the
# ANCHOR it expects in the guard's own failure text, and the RED is credited only if that
# anchor appears. A mutation whose label and anchor disagree is a mutation that proves nothing.
#
# Anti-vacuity properties this battery holds itself to:
#   1. It drives the REAL guard against a sandbox (via SOLEUR_INFRA_DIR), never a
#      re-declaration of its logic. A battery that tests a copy of the good idiom proves the
#      copy is good.
#   2. Every mutation is proven to have LANDED (mutated text must differ from PRISTINE) before
#      the RED is credited, so a no-op `str.replace` cannot masquerade as a result.
#   3. Every RED is attributed to a named check, and the anchor must appear ON A [FAIL] LINE.
#      Matching anywhere in combined output is weaker than it looks: a guard whose §2 emitted
#      its findings as plain prints while an unrelated floor supplied the exit code would still
#      satisfy a substring test. The anchor check is mutation_scorer_failed_on
#      (lib/mutation-scorer.sh), which captures the [FAIL] lines once and matches in bash -- no pipe.
#   4. TWO POSITIVE CONTROLS, in both directions: a benign edit stays GREEN, and a
#      legitimately dual-delivered NEW artifact stays GREEN. Without the second, a guard that
#      over-fires on any addition would score a clean run.
#   5. The sandboxed INPUT SET is DERIVED from the guard, not copied (#7014). A hand-kept copy
#      lets a newly-added, tolerantly-read input sit outside the sandbox, so every check over
#      it runs against an empty string and this battery scores a clean pass over a check that
#      never executed.
#   6. Anything the guard asserts that NO edit to those input files can reach is unproven no
#      matter how green the run looks. §5's ALLOWLIST hygiene was exactly that -- structurally
#      unreachable -- and is now driven through a guard-side probe (P1-P3) that can only ADD
#      failures, never suppress one.
#
# Assertion predicates read a FILE or use bash `[[ ]]`; none pipe into `grep -q`, whose
# SIGPIPE-on-early-match fails OPEN under `set -o pipefail`.

# shellcheck disable=SC2016
# ^ Every mutator below is a PYTHON program passed as a single-quoted bash string. Shell
#   expansion inside them would be a bug, not a feature: `$` and backticks belong to the
#   python source. File-scoped because all mutators share the shape.

set -uo pipefail

# Default TMPDIR to /var/tmp (disk-backed), mirroring scripts/test-all.sh and
# run-registered-suites.sh. Those two cover the CI path; a DIRECT invocation of this file --
# the documented inner loop while editing the guard -- inherited the bare /tmp default and so
# put its sandbox on the machine-global 4 GiB tmpfs that parallel worktrees share. At 94% full
# the sandbox copies start failing, and this battery's verdicts become a function of another
# session's disk usage. Respects an explicit caller value.
export TMPDIR="${TMPDIR:-/var/tmp}"

ROOT="$(git rev-parse --show-toplevel)" || exit 2
REAL_INFRA="$ROOT/apps/web-platform/infra"
# The scorer is located from THIS file, never from the cwd's checkout (`git rev-parse` would load
# another checkout's copy when run from there).
# shellcheck source=apps/web-platform/infra/lib/mutation-scorer.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/mutation-scorer.sh" \
  || { echo "HARNESS ABORT: could not source mutation-scorer.sh" >&2; exit 2; }
GUARD="$REAL_INFRA/web-host-provisioner-parity.test.sh"
[[ -f "$GUARD" ]] || { echo "FATAL: $GUARD not found" >&2; exit 2; }

# ── INPUTS: DERIVED from the guard, never copied (#7014 gap 4) ───────────────────────
# A hand-kept duplicate of the guard's input list is a silent-vacuity vector: if the guard
# gains a fifth input and reads it TOLERANTLY (`try/except FileNotFoundError: return ""` --
# the realistic shape for an optional input such as the Dockerfile COPY set), the sandbox
# never carries that file, every check over it sees an empty string, and this battery reports
# a full pass over a check that never executed. So the list is parsed out of the guard's own
# preflight loop and reconciled against what is written here; a divergence is FATAL, not a
# warning, because a battery running on the wrong file set proves nothing.
#
# EXPECTED_INPUTS is not redundant with the derivation, but the split of labour is narrower than
# it first looks and the first version of this comment overstated it. The derivation does NOT
# keep the battery correct under drift -- on any divergence the battery ABORTS. What the pair
# buys is that adding an input is a deliberate two-file edit whose omission is loud, rather than
# a silent widening of what the sandbox covers.
EXPECTED_INPUTS=(server.tf cloud-init.yml web-probe-envwrite.sh soleur-host-bootstrap.sh webhook.service)

mapfile -t DERIVED_INPUTS < <(
  sed -n 's/^for f in \(.*\); do$/\1/p' "$GUARD" | sed -n '1p' | tr ' ' '\n' | sed '/^$/d'
)
if [[ "${DERIVED_INPUTS[*]-}" != "${EXPECTED_INPUTS[*]}" ]]; then
  echo "FATAL: the guard's preflight input list has drifted." >&2
  echo "  derived from $GUARD: ${DERIVED_INPUTS[*]-<none>}" >&2
  echo "  expected by this battery: ${EXPECTED_INPUTS[*]}" >&2
  echo "  Update EXPECTED_INPUTS and confirm every new input is genuinely mutated below." >&2
  exit 2
fi
INPUTS=("${DERIVED_INPUTS[@]}")

# The preflight loop only proves which files the guard REQUIRES. What it READS is the second
# half, and a read that bypasses the loop reopens the same hole from the other side.
#
# The first version of this block asserted (a) exactly one `os.path.join(INFRA` and (b) every
# `read("<literal>")` site names a sandboxed input -- and TWO review agents independently drove
# a fifth, unsandboxed input straight past both, to a green 43/43, using the exact shape #7014
# gap 4 describes. Neither assertion constrains a read whose filename is NOT a literal at the
# call site (`read(_FIFTH)`), nor a helper that wraps `read` under a different name, nor a bare
# `open(f"{INFRA}/x")` which contains neither matched token.
#
# So the invariant is now stated positively and closed on all three: the guard opens files ONLY
# through `def read(n)`, and EVERY call site passes a string literal.
# (#7226) The guard now runs TWO python programs. These read()-discipline invariants are about
# the §0-§5 parity program, whose inputs are the five files above, so they are scoped to its
# heredoc. Guard 2 is a separate program with its own universe (every tracked *.tf / *.tf.json
# in the REPOSITORY, found by `git ls-files`); its read discipline is pinned separately below, and
# the sandbox is a scratch git repository carrying every such file at its repo path, so its
# checks run against the real file set.
MAIN_PROG="$(mktemp -t provparity-main.XXXXXXXX)" || exit 2
G2_PROG="$(mktemp -t provparity-g2.XXXXXXXX)" || exit 2
sed -n "/<<'PYEOF'\$/,/^PYEOF\$/p" "$GUARD" > "$MAIN_PROG"
sed -n "/<<'G2EOF'\$/,/^G2EOF\$/p" "$GUARD" > "$G2_PROG"
if [[ ! -s "$MAIN_PROG" || ! -s "$G2_PROG" ]]; then
  echo "FATAL: could not extract the guard's PYEOF and G2EOF programs -- the scoping below would be vacuous." >&2
  exit 2
fi
# Exact OCCURRENCE counts for the pinned spellings below (the earlier grep -c
# idiom counts LINES -- two call sites on one line read as 1 and the bound
# passes vacuously). `[[:space:]]*\(` absorbs the legal `name ()` spelling
# evasion; `tr -d` strips BSD wc -l padding.
_sites() { grep -oE "$1" "$2" | wc -l | tr -d '[:space:]'; }

n_join=$(_sites 'os\.path\.join[[:space:]]*\(INFRA' "$MAIN_PROG")
if [[ "$n_join" != "1" ]]; then
  echo "FATAL: expected exactly one 'os.path.join(INFRA' in the guard (the read() helper), found $n_join." >&2
  echo "  A second reader can take an input this battery never sandboxes. Route it through read()." >&2
  exit 2
fi

# No `open(` outside the read() helper. The helper's own line is the single permitted match.
n_open=$(_sites 'open[[:space:]]*\(' "$MAIN_PROG")
if [[ "$n_open" != "1" ]]; then
  echo "FATAL: expected exactly one 'open(' in the guard (inside def read), found $n_open." >&2
  echo "  A direct open() bypasses read() and can take an input this battery never sandboxes." >&2
  exit 2
fi

# Every `read(` call site passes a STRING LITERAL. `read[[:space:]]*\(` counts the `def read(n)`
# line too, so the literal-site count must be exactly one fewer. A `read(SOME_VAR)` breaks this
# (6 vs 4) while leaving the two assertions above satisfied -- that is the bypass review drove.
# The `[^.a-zA-Z_]` prefix excludes `.read(` (the open().read() method call on
# the def line is not the helper); `read_text(` never matched anyway.
n_read_call=$(_sites '(^|[^.a-zA-Z_])read[[:space:]]*\(' "$MAIN_PROG")
n_read_lit=$(_sites '(^|[^.a-zA-Z_])read[[:space:]]*\("' "$MAIN_PROG")
if [[ "$((n_read_call - 1))" != "$n_read_lit" ]]; then
  echo "FATAL: the guard has $((n_read_call - 1)) read() call sites but only $n_read_lit pass a" >&2
  echo "  string literal. A non-literal filename is invisible to the sandbox-membership check" >&2
  echo "  below, so this battery would run clean over a check that never executed." >&2
  exit 2
fi
# The two PRODUCTION ALLOWLIST wirings, asserted by presence rather than by behaviour -- and
# that weakness is the point of this comment, not something it hides.
#
# `ALLOWLIST` is deliberately empty, so `check_allowlist(ALLOWLIST, …)` iterates zero entries
# and `if dest in ALLOWLIST: continue` never fires. Neither produces any output a mutation could
# observe: review confirmed both lines can be deleted with the battery at 43/43. P1-P7 exercise
# `check_allowlist` through the PROBE call site, which proves the FUNCTION works and says
# nothing about whether it is still wired to the real list.
#
# The obvious way to make them observable -- letting the probe feed `ALLOWLIST` -- is exactly
# the fail-open P4 exists to forbid, so it is not available. A presence assertion pins spelling,
# not behaviour, which is a real limitation; it is chosen because it is the strongest instrument
# that does not reintroduce a suppression path.
while IFS= read -r wiring; do
  grep -qF -- "$wiring" "$GUARD" || {
    echo "FATAL: the guard no longer contains a pinned production wiring:" >&2
    echo "  $wiring" >&2
    echo "  The §5 hygiene checks / §2 allowlist consult and the EXT_RESIDENCE" >&2
    echo "  unclassifiable consult are unobservable from .tf mutation, so this" >&2
    echo "  presence check is the only thing standing between them and deletion." >&2
    exit 2
  }
done <<'WIRINGS'
check_allowlist(ALLOWLIST, "ALLOWLIST")
if dest in ALLOWLIST: continue
isinstance(entry, dict) and entry.get("unclassifiable")
WIRINGS

n_reads=0
while IFS= read -r rf; do
  n_reads=$((n_reads + 1))
  case " ${INPUTS[*]} " in
    *" $rf "*) ;;
    *) echo "FATAL: the guard reads '$rf', which is not in the sandboxed input set." >&2; exit 2 ;;
  esac
done < <(grep -oE 'read\("[^"]+"\)' "$MAIN_PROG" | sed -e 's/^read("//' -e 's/")$//' | sort -u)
if [[ "$n_reads" -lt "${#INPUTS[@]}" ]]; then
  echo "FATAL: found only $n_reads read() call sites for ${#INPUTS[@]} declared inputs -- the" >&2
  echo "  read()-site extraction drifted, so this assertion is passing vacuously." >&2
  exit 2
fi

# Guard 2 reads files ONLY through one `git ls-files` enumeration and one read_text() on its
# results, and stats them ONLY through the pin check's is_file()/is_symlink()/resolve() trio
# (the other two .resolve() sites are the REPO/INFRA argv canonicalization).
# A second reader (open/read_bytes/read(...)), enumerator (iterdir/walk/...),
# stat spelling (os.path.*, stat-family, access...), writer (write_text/mkdir/
# symlink...) or exec channel (subprocess/Popen/eval...) could take or plant a
# file the scratch repository below does not carry, so the plausible natural
# spellings are pinned by occurrence -- `symlink(` alone is bound at 1 (it is
# the is_symlink call's own substring). This is a tripwire over spellings, not
# a closed sequence (the file's own lesson: per-line allow-lists admit
# permitted-shape bypasses) -- `group(`, `str.replace(` and os.path.*-via-
# from-import spellings cannot be pinned without colliding with legitimate
# code, and a deliberate hostile edit defeats any grep; the real bound is the
# sandbox + this list's fail-loud drift.
if [[ "$(_sites '"ls-files"' "$G2_PROG")" != 1 \
      || "$(_sites 'read_text[[:space:]]*\(' "$G2_PROG")" != 1 \
      || "$(_sites 'is_file[[:space:]]*\(' "$G2_PROG")" != 1 \
      || "$(_sites 'is_symlink[[:space:]]*\(' "$G2_PROG")" != 1 \
      || "$(_sites '\.resolve[[:space:]]*\(' "$G2_PROG")" != 3 \
      || "$(_sites 'subprocess\.run[[:space:]]*\(' "$G2_PROG")" != 1 \
      || "$(_sites 'open[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'read[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'read_bytes' "$G2_PROG")" != 0 \
      || "$(_sites 'glob[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'iterdir[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'walk[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'scandir[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'listdir[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'stat[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'statvfs' "$G2_PROG")" != 0 \
      || "$(_sites 'statfs' "$G2_PROG")" != 0 \
      || "$(_sites 'exists[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'access[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'getxattr' "$G2_PROG")" != 0 \
      || "$(_sites 'listxattr' "$G2_PROG")" != 0 \
      || "$(_sites 'isfile[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'islink[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'isdir[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'ismount[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'is_junction[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'is_dir[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'is_socket[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'is_fifo[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'is_mount[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'is_block_device[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'is_char_device[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'samefile[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'readlink[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'getsize[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'getmtime[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'getatime[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'getctime[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'realpath[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'abspath[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'owner[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'write_text' "$G2_PROG")" != 0 \
      || "$(_sites 'write_bytes' "$G2_PROG")" != 0 \
      || "$(_sites 'touch[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'mkdir[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'makedirs' "$G2_PROG")" != 0 \
      || "$(_sites 'symlink[[:space:]]*\(' "$G2_PROG")" != 1 \
      || "$(_sites 'symlink_to[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'hardlink_to' "$G2_PROG")" != 0 \
      || "$(_sites 'rename[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'unlink[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'rmdir[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'shutil\.' "$G2_PROG")" != 0 \
      || "$(_sites 'os\.path\.' "$G2_PROG")" != 0 \
      || "$(_sites 'Popen' "$G2_PROG")" != 0 \
      || "$(_sites 'check_output' "$G2_PROG")" != 0 \
      || "$(_sites 'check_call' "$G2_PROG")" != 0 \
      || "$(_sites 'subprocess\.call[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'os\.system' "$G2_PROG")" != 0 \
      || "$(_sites 'os\.popen' "$G2_PROG")" != 0 \
      || "$(_sites 'os\.spawn' "$G2_PROG")" != 0 \
      || "$(_sites 'os\.exec' "$G2_PROG")" != 0 \
      || "$(_sites 'eval[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'exec[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites 'getattr[[:space:]]*\(' "$G2_PROG")" != 0 \
      || "$(_sites '__import__' "$G2_PROG")" != 0 \
      || "$(_sites 'importlib' "$G2_PROG")" != 0 \
      || "$(_sites 'socket\.' "$G2_PROG")" != 0 \
      || "$(_sites 'urllib' "$G2_PROG")" != 0 \
      || "$(_sites 'requests\.' "$G2_PROG")" != 0 ]]; then
  echo "FATAL: Guard 2 must read files only via one git ls-files enumeration and one read_text()," >&2
  echo "  and touch paths only via the pin check's is_file()/is_symlink()/resolve() sites --" >&2
  echo "  a second reader, enumerator, stat spelling, writer or exec channel drifted in." >&2
  exit 2
fi
# Every tracked (or new, unignored) .tf / .tf.json in the repo, as a path RELATIVE TO THE INFRA
# DIR: web-platform infra files keep their short name (server.tf), the rest are reached through
# ../../../ so the same SANDBOX/PRISTINE-relative copy loop carries them.
mapfile -t TF_FILES < <(git -C "$ROOT" ls-files --cached --others --exclude-standard -- '*.tf' '*.tf.json' \
  | grep -v '/\.terraform/' | sed -e 's#^apps/web-platform/infra/##' -e t -e 's#^#../../../#' | LC_ALL=C sort)
if (( ${#TF_FILES[@]} < 70 )); then
  echo "FATAL: found only ${#TF_FILES[@]} .tf/.tf.json files to sandbox for Guard 2 (expected >= 70)." >&2
  exit 2
fi
# server.tf is already an INPUT; the rest are Guard 2-only.
SANDBOX_FILES=("${INPUTS[@]}")
for f in "${TF_FILES[@]}"; do
  [[ " ${INPUTS[*]} " == *" $f "* ]] || SANDBOX_FILES+=("$f")
done

# ── EXT_RESIDENCE pin files (#10147) ─────────────────────────────────────────
# Every EXT_RESIDENCE entry's `pin` is a repo-relative `*.test.sh`/`*.test.ts`
# path verified at guard runtime (suffix, resolve()-inside-REPO, not a symlink,
# extant), so the scratch repository must carry each pin file at its repo path
# -- an unsandboxed pin fails loudly on the baseline row. The list is DERIVED from the guard's own `"pin"` values and
# reconciled against the hardcoded G2_PIN_INPUTS -- the EXPECTED_INPUTS/
# DERIVED_INPUTS pattern: a new EXT_RESIDENCE entry is a deliberate two-file
# edit whose omission is loud, not a silent widening of what the sandbox covers.
G2_PIN_INPUTS=(
  apps/web-platform/infra/luks-monitor-install.test.sh
  apps/web-platform/infra/workspaces-boot-unlock.test.sh
  plugins/soleur/test/terraform-target-parity.test.ts
)
mapfile -t DERIVED_PINS < <(
  grep -oE '"pin": "[^"]+"' "$G2_PROG" | sed 's/^"pin": "//; s/"$//' | LC_ALL=C sort -u
)
if [[ "${DERIVED_PINS[*]-}" != "${G2_PIN_INPUTS[*]}" ]]; then
  echo "FATAL: the guard's EXT_RESIDENCE pin set has drifted." >&2
  echo "  derived from $GUARD: ${DERIVED_PINS[*]-<none>}" >&2
  echo "  expected by this battery: ${G2_PIN_INPUTS[*]}" >&2
  echo "  Update G2_PIN_INPUTS and confirm every new pin file is sandboxed." >&2
  exit 2
fi
# Repo-relative -> infra-relative: infra pins keep their short name, the rest
# are reached through ../../../ (the TF_FILES convention).
for p in "${G2_PIN_INPUTS[@]}"; do
  rel="${p#apps/web-platform/infra/}"
  [[ "$rel" == "$p" ]] && rel="../../../$p"
  SANDBOX_FILES+=("$rel")
done

pass=0
fail=0
# The INDEPENDENT case counter (ADR-193 #2). `ok`/`no` are the VERDICT helpers and must never
# touch it: a counter that moves inside them moves WITH the verdict, so stubbing one drops the
# row and its count together and the conservation identity below holds under the exact fault it
# exists to catch. It is incremented once per assertion in the ASSERTION helpers (expect_red,
# expect_green, expect_probe_red, expect_probe_green) and at the two inline call sites that
# reach `ok`/`no` without one (the baseline and M33b). Never inside `$( )` -- a subshell
# discards it.
cases=0
ok() { pass=$((pass + 1)); echo "[ok] $1"; }
no() { fail=$((fail + 1)); echo "[FAIL] $1" >&2; }

# The sandbox is apps/web-platform/infra INSIDE a scratch git repository (TF_REPO), so Guard 2's
# repo-wide `git ls-files` walk sees the sandboxed server.tf and every other Terraform root.
TF_REPO="$(mktemp -d -t provparity.XXXXXXXX)" || exit 2
PRISTINE_REPO="$(mktemp -d -t provparity-pristine.XXXXXXXX)" || exit 2
SANDBOX="$TF_REPO/apps/web-platform/infra"
PRISTINE="$PRISTINE_REPO/apps/web-platform/infra"
mkdir -p "$SANDBOX" "$PRISTINE" || exit 2
# `git_fixture_env` exports the ceiling (the parent of $TF_REPO, which also holds the sibling
# PRISTINE_REPO), a synthesized identity and config hermeticity into THIS shell, so the scratch
# repository's `git init` and the guard's `git ls-files` inside it cannot reach an enclosing repo.
# shellcheck source=../../../plugins/soleur/test/lib/git-fixture-env.sh
source "$ROOT/plugins/soleur/test/lib/git-fixture-env.sh" \
  || { echo "FATAL: could not source the fixture git environment" >&2; exit 2; }
git_fixture_env "$TF_REPO" || { echo "FATAL: git_fixture_env refused the fixture root $TF_REPO" >&2; exit 2; }
git -C "$TF_REPO" init -q || exit 2
OUT="$(mktemp -t provparity-out.XXXXXXXX)" || exit 2
trap 'rm -rf "$TF_REPO" "$PRISTINE_REPO" "$OUT" "$MAIN_PROG" "$G2_PROG"' EXIT INT TERM HUP

for f in "${SANDBOX_FILES[@]}"; do
  mkdir -p "$(dirname "$SANDBOX/$f")" "$(dirname "$PRISTINE/$f")" || exit 2
  cp "$REAL_INFRA/$f" "$SANDBOX/$f" || exit 2
  cp "$REAL_INFRA/$f" "$PRISTINE/$f" || exit 2
done

# Runs the real guard against the sandbox; combined output lands in $OUT for attribution.
run_guard() { SOLEUR_INFRA_DIR="$SANDBOX" SOLEUR_TF_REPO="$TF_REPO" bash "$GUARD" >"$OUT" 2>&1; }
# restore() FAILS LOUDLY. An unchecked `cp` here is a silent-corruption vector, not a tidiness
# nit: when it fails, the sandbox keeps the PREVIOUS case's mutation and every later case runs
# against a fixture nobody chose. The observable symptom is a case reporting "guard still PASSED
# with the invariant broken" or "mutator errored" -- i.e. a real-looking verdict about the guard,
# produced by a broken harness. Measured while /tmp sat at 94% under sibling test-all.sh runs:
# three different failure sets across three consecutive runs of an unchanged tree.
#
# One recursive copy, not one `cp` per file: that was ~144 processes, twice per case (#14278).
# `cp -R` returns 0 when a file is missing from its source and leaves the mutated copy in place,
# so completeness is checked first. It also copies anything extra in PRISTINE_REPO: leave nothing
# there when restore() runs.
restore() {
  local f missing=""
  for f in "${SANDBOX_FILES[@]}"; do [[ -f "$PRISTINE/$f" ]] || missing="$f"; done
  if [[ -n "$missing" ]] || ! cp -R "$PRISTINE_REPO/." "$TF_REPO/"; then
    echo "FATAL: could not restore ${missing:-the sandbox} (disk pressure? $TMPDIR)." >&2
    echo "  Every result after this point would be measured against the previous case's" >&2
    echo "  mutation, so the run is void rather than red." >&2
    exit 2
  fi
}

apply_mutation() {
  local file="$1" script="$2"
  # Compile-check the mutator BEFORE running the battery cycle: the canonical
  # mistake is an extra-needle arg landing in the script slot (a needle string
  # is not python) — fail fast and named rather than 'mutator errored' mid-run.
  python3 -c 'import ast,sys; ast.parse(sys.argv[1])' "$script" || {
    printf '\n[FATAL] mutator script is not valid python for %s -- expected a mutator, got: %.60s...\n' \
      "$file" "$script" >&2
    exit 1
  }
  python3 - "$SANDBOX/$file" <<PYEOF
import sys
p = sys.argv[1]
s = open(p).read()
$script
open(p, 'w').write(s)
PYEOF
}

mutations_run=0

# expect_red <label> <file> <expected-anchor> <mutator> [<extra-needle>...]
# The Python mutator is always the 4th argument; extra needles trail it. Every extra
# needle must be a substring of the guard's [FAIL] output (mutation_scorer_failed_on
# all-of semantics) — used when a mutation is expected to red via MORE than one
# diagnostic arm (M4j pins uncovered + stale).
expect_red() {
  local label="$1" file="$2" anchor="$3" script="$4"
  shift 4
  local extra_needles=("$@")
  cases=$((cases + 1))
  restore
  if ! apply_mutation "$file" "$script"; then
    no "$label: mutator errored (anchor drifted?) -- the mutation never landed"; restore; return
  fi
  if cmp -s "$SANDBOX/$file" "$PRISTINE/$file"; then
    no "$label: mutation did NOT land ($file byte-identical to pristine)"; restore; return
  fi
  mutations_run=$((mutations_run + 1))
  if run_guard; then
    no "$label: guard still PASSED with the invariant broken -- it cannot detect this"
  elif mutation_scorer_failed_on "$OUT" '\[FAIL\]' "$anchor" ${extra_needles[@]+"${extra_needles[@]}"}; then
    ok "$label: guard went RED on '$anchor'"
  else
    no "$label: guard went red but NOT via '$anchor'. Either it failed for an unrelated reason
      (so this mutation proves nothing about the check it is named for), or a count baked into
      the anchor drifted because the infra files legitimately changed -- several anchors below
      encode a baseline-derived number. Compare against the output. Output: $(<"$OUT")"
  fi
  restore
}

# expect_green <label> <file> <mutator> -- direction control
expect_green() {
  local label="$1" file="$2" script="$3"
  cases=$((cases + 1))
  restore
  if ! apply_mutation "$file" "$script"; then no "$label: mutator errored"; restore; return; fi
  if cmp -s "$SANDBOX/$file" "$PRISTINE/$file"; then
    no "$label: control edit did not land -- it proves nothing"; restore; return
  fi
  if run_guard; then ok "$label: guard stayed GREEN (no over-fire)"
  else no "$label: guard went RED on a legitimate edit -- it over-fires. Output: $(<"$OUT")"; fi
  restore
}

# ── Baseline ─────────────────────────────────────────────────────────────────────────
restore
cases=$((cases + 1))
if run_guard; then
  ok "baseline: guard is GREEN against the unmutated tree"
  G2_BASE="$(sed -n 's/^\[ok\] G2: swept \([0-9]*\) SSH connection blocks.*/\1/p' "$OUT")"
else
  no "baseline: guard is RED against the UNMUTATED tree; every RED below is meaningless"
  echo "=== provisioner-parity mutation: $pass passed, $fail failed ===" >&2
  exit 1
fi

# ── §1: resource enumeration and host-pinning ────────────────────────────────────────
expect_red "M1 (§1 floor: a provisioner deleted)" server.tf \
  "1: swept only 32 SSH-connected" '
import re
m = re.search(r"resource \"terraform_data\" \"orphan_reaper_install\" \{", s)
assert m, "anchor missing"
end = s.index("\nresource ", m.end())
s = s[:m.start()] + s[end+1:]
'

expect_red "M2 (§1: fanned out over var.web_hosts -- the #7000 change)" server.tf \
  "fanned(for_each-or-count)=['disk_monitor_install']" '
old = "resource \"terraform_data\" \"disk_monitor_install\" {"
assert old in s
s = s.replace(old, old + "\n  for_each = var.web_hosts", 1)
'

# The OTHER fan-out/kill-switch meta-arg: `count = 0` silently disables the sibling with
# every row green (review enumeration 3i). Swept together with for_each.
expect_red "M2b (§1: count = 0 silently disables the web-2 sibling)" server.tf \
  "fanned(for_each-or-count)=['deploy_pipeline_fix_web2']" '
old = "resource \"terraform_data\" \"deploy_pipeline_fix_web2\" {"
assert old in s
s = s.replace(old, old + "\n  count = 0", 1)
'

# §1 has TWO clauses -- `fanned` (M2) and `unpinned`. Nothing covered `unpinned`, so it was
# deletable. This is the shape it exists for: the host is repointed away from web-1 WITHOUT a
# for_each, so the fan-out check does not fire and only the pin check can catch it.
expect_red "M3 (§1: host repointed off web-1 without for_each)" server.tf \
  "not-web-1-or-web-2-pinned=" '
old = "    host        = hcloud_server.web[\"web-1\"].ipv4_address\n    user        = \"root\"\n    private_key = var.ci_ssh_private_key         # null in operator-local context"
assert old in s
s = s.replace(old, "    host        = local.web1_ip\n    user        = \"root\"\n    private_key = var.ci_ssh_private_key         # null in operator-local context", 1)
'

# ── #9151: the web-2 sibling class (§1's second host clause + the credential boundary) ────
# Repointing the sibling's dial to web-1 removes it from W2_DIALERS, so the presence check
# (deploy_pipeline_fix_web2 present=) fires -- the class rule, not the pin check.
expect_red "M4a (§1: web-2 sibling repointed to web-1)" server.tf \
  "web-2 dialers=['deploy_pipeline_fix_web2', 'disk_monitor_install_web2', 'egress_gateway_web2', 'host_kernel_marker_install_web2', 'journald_persistent_web2', 'nonlocal_bind_sysctl_web2', 'webhook_tls_ca_web2', 'webhook_tls_install_web2']" '
old = "    host        = hcloud_server.web[\"web-2\"].ipv4_address"
assert old in s
s = s.replace(old, "    host        = hcloud_server.web[\"web-1\"].ipv4_address", 1)
'

# Credential material in the sibling body: a copy-pasted bootstrap carries
# webhook_doppler_token_env, and only the credential-exclusion check sees it.
expect_red "M4b (§1: credential material injected into the web-2 sibling)" server.tf \
  "credential-material references" '
old = "    file(\"${path.module}/web-2-ssh-host-key.pub\"),"
assert old in s
s = s.replace(old, "    local.webhook_doppler_token_env,\n" + old, 1)
'

# The RAW variable spelling (review enumeration 1g): the four-token list named
# `webhook_doppler_token_env` but not `var.doppler_token` itself — the widened
# `doppler_token|DOPPLER_TOKEN` set must catch it.
expect_red "M4c (§1: raw var.doppler_token injected into the web-2 sibling)" server.tf \
  "credential-material references" '
old = "    file(\"${path.module}/web-2-ssh-host-key.pub\"),"
assert old in s
s = s.replace(old, "    var.doppler_token,\n" + old, 1)
'

# The pre-encoded twin spelling (review enumeration 1h): `local.soleur_doppler_token_env_b64`
# is base64'd credential material spelled with underscores, invisible to a
# `webhook_doppler_token_env`-only grep.
expect_red "M4d (§1: soleur_doppler_token_env_b64 injected into the web-2 sibling)" server.tf \
  "credential-material references" '
old = "    file(\"${path.module}/web-2-ssh-host-key.pub\"),"
assert old in s
s = s.replace(old, "    local.soleur_doppler_token_env_b64,\n" + old, 1)
'

# The hooks.json channel (review enumeration 1j): the sibling delivers local.hooks_json
# verbatim, so a credential reference added to its templatefile arg map rides a
# SANCTIONED delivery — the block-level grep cannot see it.
expect_red "M4e (§1: credential arg injected into hooks_json templatefile)" server.tf \
  "templatefile args gained a credential reference" '
old = "hooks_json = templatefile(\"${path.module}/hooks.json.tmpl\", {\n    webhook_deploy_secret      = var.webhook_deploy_secret\n    webhook_deploy_secret_next = var.webhook_deploy_secret_next\n  })"
assert old in s
s = s.replace(old, "hooks_json = templatefile(\"${path.module}/hooks.json.tmpl\", {\n    webhook_deploy_secret      = var.webhook_deploy_secret\n    webhook_deploy_secret_next = var.webhook_deploy_secret_next\n    doppler_token = var.doppler_token\n  })", 1)
'

# `script`/`scripts` remote-exec args (review enumeration 2a): an uploaded script writes
# arbitrary paths the inline sweep cannot see — reported, never swept.
expect_red "M4f (§2: a remote-exec scripts= arg is unprovable, not skippable)" server.tf \
  "uses remote-exec" '
old = "  provisioner \"remote-exec\" {\n    inline = [\n      \"set -e\",\n      \"mkdir -p /etc/soleur /etc/systemd/system/vector.service.d /etc/systemd/system/inngest-heartbeat.service.d /etc/systemd/system/inngest-server.service.d /etc/systemd/system/inngest-redis.service.d\","
assert old in s
s = s.replace(old, "  provisioner \"remote-exec\" {\n    scripts = [\"${path.module}/web-probe-envwrite.sh\"]\n    inline = [\n      \"set -e\",\n      \"mkdir -p /etc/soleur /etc/systemd/system/vector.service.d /etc/systemd/system/inngest-heartbeat.service.d /etc/systemd/system/inngest-server.service.d /etc/systemd/system/inngest-redis.service.d\",", 1)
'

# A same-line `inline = ["..."]` (review enumeration 2b): the old `\n\s*\]` terminator
# missed single-line arrays entirely.
expect_red "M4g (§2: single-line inline array is still swept)" server.tf \
  "/etc/soleur/singleline-inline.conf is written by" '
old = "  provisioner \"remote-exec\" {\n    inline = [\n      \"set -e\",\n      \"mkdir -p /etc/soleur /etc/systemd/system/vector.service.d /etc/systemd/system/inngest-heartbeat.service.d /etc/systemd/system/inngest-server.service.d /etc/systemd/system/inngest-redis.service.d\","
assert old in s
s = s.replace(old, "  provisioner \"remote-exec\" {\n    inline = [\"install /tmp/x /etc/soleur/singleline-inline.conf\"]\n  }\n  provisioner \"remote-exec\" {\n    inline = [\n      \"set -e\",\n      \"mkdir -p /etc/soleur /etc/systemd/system/vector.service.d /etc/systemd/system/inngest-heartbeat.service.d /etc/systemd/system/inngest-server.service.d /etc/systemd/system/inngest-redis.service.d\",", 1)
'

# #9534: a NEW web-1-only SSH dialer must be forced through the fleet-sibling
# classification — without it a running sibling silently never receives the artifact.
expect_red "M4h (§1: unclassified web-1-only dialer reds)" server.tf \
  "uncovered=['phantom_w1_probe@web-2']" '
old = "resource \"terraform_data\" \"egress_gateway_web2\" {"
assert old in s
s = s.replace(old, """resource "terraform_data" "phantom_w1_probe" {
  triggers_replace = { h = timestamp() }
  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    host_key    = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" { inline = ["set -e", "true"] }
}

""" + old, 1)
'

# #9534 N-host: a web-3 SSH dialer reds on EVERY guard at once — the host-pinning
# allow-set, the fleet roster (dialers on undeclared hosts), and G2's host_key
# allow-set. The roster is declared, not discovered, so a fleet grow is a deliberate
# edit with all three tripwires live.
expect_red "M4i (§1: a web-3 dialer hits the undeclared-host clause)" server.tf \
  "dialers on undeclared hosts" '
old = "resource \"terraform_data\" \"egress_gateway_web2\" {"
assert old in s
s = s.replace(old, """resource "terraform_data" "phantom_w3_probe" {
  triggers_replace = { h = timestamp() }
  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-3"].ipv4_address
    user        = "root"
    host_key    = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" { inline = ["set -e", "true"] }
}

""" + old, 1)
'

# Terraform identifiers legally contain uppercase and hyphens. With `_norm()` normalizing
# at the classification boundary (lower + hyphen->underscore) (#9970), `Cosign-Trusted_Root`
# and `cosign_trusted_root` resolve to ONE resource identity — this rename is swept AND
# stays justified, so the correct verdict is GREEN. The row pins that transparency:
# deleting `_norm` re-breaks it via `uncovered` + `stale`, and narrowing the `hcl_blocks`
# `([^"]+)` name capture to `[a-z_0-9]+` re-breaks it via `stale` + the swept floors
# (an unswept resource can never be `uncovered`; the second `_all_tf_names` capture
# feeds only the twin-base exemption — control-D below pins its `_norm` call site).
expect_green "control-C (uppercase/hyphen rename is swept by the classification)" server.tf '
old = "resource \"terraform_data\" \"cosign_trusted_root\" {"
assert old in s
s = s.replace(old, "resource \"terraform_data\" \"Cosign-Trusted_Root\" {", 1)
'

# Normalization must not swallow detection (#9970): a rename landing on a normalized-UNIQUE
# name still lands in `ssh_resources` but loses its `ONLY_JUSTIFIED` key, so the
# classification must still RED it — `uncovered` for the new name plus `stale` for the
# vacated one (both needles pinned).
expect_red "M4j (§1: a normalized-unique rename is uncovered+stale)" server.tf \
  "uncovered=['cosign_trusted_root_v2@web-2']" '
old = "resource \"terraform_data\" \"cosign_trusted_root\" {"
assert old in s
s = s.replace(old, "resource \"terraform_data\" \"cosign_trusted_root_v2\" {", 1)
' "stale entries=['cosign_trusted_root@web-2']"

# The collision emit (names collide after normalization) is the only diagnostic that names
# the collision — two SSH resources whose spellings normalize to ONE key, the later block
# silently shadowing the earlier key. `stale` and the two swept floors co-fire as
# side-effects, but none discriminates: deleting the collide check alone flips this row
# to red-not-via-anchor. Rename onto apparmor_bwrap_profile's normalized identity (#9970).
expect_red "M4k (§1: two names normalizing to one key collide)" server.tf \
  "collide after normalization" '
old = "resource \"terraform_data\" \"cosign_trusted_root\" {"
assert old in s
s = s.replace(old, "resource \"terraform_data\" \"Apparmor-Bwrap_Profile\" {", 1)
'

# `_all_tf_names` is normalized at the same boundary (#9970): the non-SSH twin base
# `deploy_pipeline_fix` (local-exec, never enters `ssh_resources`) supplies `_base`
# coverage for `deploy_pipeline_fix_web2` only via the NORMALIZED name — a case/hyphen
# rename must stay GREEN; deleting `_norm` at the `_all_tf_names` call site re-breaks
# the web-2 twin as `uncovered`.
expect_green "control-D (case/hyphen rename of a non-SSH twin base stays covered)" server.tf '
old = "resource \"terraform_data\" \"deploy_pipeline_fix\" {"
assert old in s
s = s.replace(old, "resource \"terraform_data\" \"Deploy-Pipeline_Fix\" {", 1)
'

# ── §2: the destination sweep (the load-bearing invariant) ───────────────────────────
expect_red "M5 (§2: provisioner-file destination with no fresh-boot writer)" server.tf \
  "/etc/soleur/phantom-file.conf is written by" '
anchor = """  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/usr/local/bin/disk-monitor.sh"
  }"""
assert anchor in s
s = s.replace(anchor, anchor + """

  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/etc/soleur/phantom-file.conf"
  }""", 1)
'

# The FIFTH CHANNEL. `echo >` existed in server.tf already and the channel-keyed guard was
# blind to it; destination-keying makes the verb irrelevant.
expect_red "M6 (§2: echo-redirect -- the fifth channel)" server.tf \
  "/etc/default/phantom-echo-env is written by" '
old = "      \"chmod 600 /etc/default/disk-monitor\","
assert old in s
s = s.replace(old, "      \"echo AUTH_TOKEN=xyz > /etc/default/phantom-echo-env\",\n" + old, 1)
'

expect_red "M7 (§2: install-redirect -- also previously invisible)" server.tf \
  "/etc/soleur/phantom-installed.conf is written by" '
old = "      \"chmod 600 /etc/default/resource-monitor\","
assert old in s
s = s.replace(old, "      \"install -m 0644 /tmp/x /etc/soleur/phantom-installed.conf\",\n" + old, 1)
'

expect_red "M8 (§2: tee -- another verb the channel model never enumerated)" server.tf \
  "/etc/soleur/phantom-teed.conf is written by" '
old = "      \"chmod 600 /etc/default/container-restart-monitor\","
assert old in s
s = s.replace(old, "      \"cat /tmp/x | tee /etc/soleur/phantom-teed.conf\",\n" + old, 1)
'

# Prose must NOT satisfy delivery. These are the holes review demonstrated on the old guard:
# a comment in cloud-init / the bootstrap justified an artifact and the guard went green.
# Targets /etc/docker/daemon.json specifically because cloud-init is its ONLY fresh-boot
# writer (cloud-init.yml says so in-line: "the ONLY daemon.json write for FRESH hosts").
# A destination with a second real writer would stay green for a legitimate reason and the
# case would prove nothing about comment-handling.
expect_red "M9 (§2: cloud-init COMMENT does not count as delivery)" cloud-init.yml \
  "/etc/docker/daemon.json is written by" '
out = []
for L in s.split("\n"):
    if "/etc/docker/daemon.json" in L and not L.lstrip().startswith("#"):
        out.append(L.replace("/etc/docker/daemon.json", "/etc/docker/RENAMED.json"))
    else:
        out.append(L)
out.insert(5, "  # historical: this host once wrote /etc/docker/daemon.json at boot")
s = "\n".join(out)
'

# M10 and M11 test genuinely different properties -- a stripped COMMENT, and a systemd
# ExecStart CONSUMER reference -- but both used to anchor on /etc/webhook/hooks.json, so each
# credited the other: neutering the check either was named for left the other's RED in place
# and the battery still scored both (#7014 gap 5). They now use DIFFERENT destinations, which
# is what makes the two anchors discriminating. M10 takes an install-loop artifact whose only
# remaining mention is prose; M11 keeps hooks.json, whose ExecStart consumer lives in
# cloud-init.yml and is deliberately left intact.
# M10 REQUIRES a brand-new artifact on the SSH path and then "delivers" it ONLY through a
# TRAILING comment in the bootstrap. That makes the comment LOAD-BEARING, which the previous
# version was not: it renamed the real install and merely inserted a comment alongside, so the
# RED came from the rename and the comment was inert -- review proved the anchor still fired
# with the comment deleted AND with strip_comments reduced to `return text`, i.e. the case was
# a duplicate of M25 wearing a comment-handling label while `strip_comments` had NO coverage at
# all. Reverting comment stripping to its v1 behaviour is a LIVE fail-open (measured: this
# fixture goes GREEN against a v1 guard, RED against the shipped one), and nothing pinned it.
expect_red "M10 (§2: a trailing COMMENT is not delivery -- pins strip_comments)" soleur-host-bootstrap.sh \
  "/etc/soleur/comment-covered.conf is written by" '
import os
sp = os.path.join(os.path.dirname(p), "server.tf")
t = open(sp).read()
blk = """  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/usr/local/bin/disk-monitor.sh"
  }"""
assert blk in t
add = """

  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/etc/soleur/comment-covered.conf"
  }"""
open(sp, "w").write(t.replace(blk, blk + add, 1))
o = "install -D -m 0644 -o root -g root " + chr(34) + "$SEED/journald-soleur.conf" + chr(34) + " /etc/systemd/journald.conf.d/00-soleur.conf"
assert o in s
c = "   # install -D -m 0644 " + chr(34) + "$SEED/disk-monitor.sh" + chr(34) + " " + chr(34) + "/etc/soleur/comment-covered.conf" + chr(34)
s = s.replace(o, o + c, 1)
'

# A CONSUMER reference (systemd ExecStart) is not a producer. The old guard credited exactly
# this as proof that cloud-init rendered hooks.json. Every bootstrap mention is renamed --
# comments included -- so the ONLY surviving fresh-boot reference is cloud-init.yml s
# `ExecStart=/usr/local/bin/webhook ... -hooks /etc/webhook/hooks.json`. The precondition is
# asserted rather than assumed: if that consumer line ever moves, this case must fail as a
# FIXTURE error, not pass as a phantom detection.
expect_red "M11 (§2: a systemd ExecStart consumer reference is not delivery)" soleur-host-bootstrap.sh \
  "/etc/webhook/hooks.json is written by" '
import os
cip = os.path.join(os.path.dirname(p), "cloud-init.yml")
ci = open(cip).read()
assert "ExecStart=/usr/local/bin/webhook" in ci
assert "/etc/webhook/hooks.json" in ci
assert "/etc/webhook/hooks.json" in s
s = s.replace("/etc/webhook/hooks.json", "/etc/webhook/RENAMED.json")
'

# ── §3: installed-but-not-baked (the other direction from §2) ────────────────────────
expect_red "M12 (§3: bootstrap installs a seed file that is not baked)" server.tf \
  "3: soleur-host-bootstrap.sh installs from" '
old = "    \"orphan-reaper.sh\",\n"
assert old in s
s = s.replace(old, "", 1)
'

# ── §4: byte-identity of dual-written unit bodies ────────────────────────────────────
expect_red "M13 (§4: heredoc body drifts, server.tf side)" server.tf \
  "4: /etc/systemd/system/disk-monitor.service DRIFTED" '
old = "Description=Disk space monitor"
assert old in s
s = s.replace(old, "Description=Disk space monitor DRIFTED", 1)
'

expect_red "M14 (§4: same body drifts from the cloud-init side)" cloud-init.yml \
  "4: /etc/systemd/system/disk-monitor.timer DRIFTED" '
old = "Description=Run disk monitor every 5 minutes"
assert old in s
s = s.replace(old, "Description=Run disk monitor every 4 minutes", 1)
'

# A write_files entry whose body does not parse must be a §4 FAILURE, not a silent skip --
# otherwise `content: |-` / `encoding: b64` makes a dual-written unit uncomparable and green.
expect_red "M15 (§4: unparseable write_files body is not a free pass)" cloud-init.yml \
  "with no parseable" '
old = "  - path: /etc/systemd/system/disk-monitor.service\n"
assert old in s
i = s.index(old)
j = s.index("  - path:", i + len(old))
s = s[:i] + old + "    owner: root:root\n    permissions: \"0644\"\n" + s[j:]
'

# ── §0: the parse floors themselves ──────────────────────────────────────────────────
expect_red "M16 (§0: bake list truncated below its floor)" server.tf \
  "0: local.host_script_files parsed to only" '
import re
m = re.search(r"host_script_files = \[(.*?)\n  \]", s, re.S)
assert m
s = s[:m.start(1)] + "\n    \"disk-monitor.sh\",\n" + s[m.end(1):]
'

expect_red "M17 (§0: bootstrap install-loop parse broken)" soleur-host-bootstrap.sh \
  "0: soleur-host-bootstrap.sh parsed to only" '
s = s.replace("install -D -m 0755 -o root -g root \"$SEED/$f\"", "cp \"$SEED/$f\"")
s = s.replace("install -D -m 0644 -o root -g root \"$SEED/$f\"", "cp \"$SEED/$f\"")
'


# ── Review round 2: the 12 hostile mutations that defeated the v2 destination-keyed guard ──
# Every one was GREEN against v2 and is pinned here so the fix cannot silently regress.
# M18-M24 are EXTRACTION misses: v2 enumerated write VERBS, so an unlisted verb meant the
# destination never entered the set at all -- a SILENT fail-open (a channel-keyed miss at
# least failed loudly). M25-M28 are over-CREDITS on the coverage side.

expect_red "M18 (§2 extraction: QUOTED redirect target)" server.tf \
  "/etc/soleur/quoted-artifact.conf is written by" '
old = "      \"chmod 600 /etc/default/disk-monitor\","
assert old in s
s = s.replace(old, "      \"printf %s hello > \\\"/etc/soleur/quoted-artifact.conf\\\"\"," + chr(10) + old, 1)
'

expect_red "M19 (§2 extraction: install to a new destination)" server.tf \
  "/etc/soleur/install-artifact.conf is written by" '
old = "      \"chmod 600 /etc/default/disk-monitor\","
assert old in s
s = s.replace(old, "      \"install -m 0644 /tmp/staged.conf /etc/soleur/install-artifact.conf\"," + chr(10) + old, 1)
'

expect_red "M20 (§2 extraction: mv -- the atomic-rename idiom)" server.tf \
  "/etc/soleur/moved-artifact.conf is written by" '
old = "      \"chmod 600 /etc/default/disk-monitor\","
assert old in s
s = s.replace(old, "      \"mv /tmp/staged.conf /etc/soleur/moved-artifact.conf\"," + chr(10) + old, 1)
'

expect_red "M21 (§2 extraction: dd of=)" server.tf \
  "/etc/soleur/dd-artifact.conf is written by" '
old = "      \"chmod 600 /etc/default/disk-monitor\","
assert old in s
s = s.replace(old, "      \"dd if=/tmp/staged.conf of=/etc/soleur/dd-artifact.conf\"," + chr(10) + old, 1)
'

expect_red "M22 (§2 extraction: curl -o)" server.tf \
  "/etc/soleur/curl-artifact.conf is written by" '
old = "      \"chmod 600 /etc/default/disk-monitor\","
assert old in s
s = s.replace(old, "      \"curl -fsSL https://example.com/x -o /etc/soleur/curl-artifact.conf\"," + chr(10) + old, 1)
'

expect_red "M23 (§2 extraction: python3 - /path (the bootstrap's own hooks.json idiom))" server.tf \
  "/etc/soleur/py-artifact.json is written by" '
old = "      \"chmod 600 /etc/default/disk-monitor\","
assert old in s
s = s.replace(old, "      \"python3 - /etc/soleur/py-artifact.json < /dev/null\"," + chr(10) + old, 1)
'

expect_red "M24 (§2: an INTERPOLATED destination is unprovable, not skippable)" server.tf \
  "an INTERPOLATED destination this guard cannot" '
a = """  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/usr/local/bin/disk-monitor.sh"
  }"""
assert a in s
s = s.replace(a, a + """

  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "${local.soleur_etc}/interp.conf"
  }""", 1)
'

# Break the ONLY real writer of /opt/soleur/vector.toml. v2 stayed GREEN because the NEXT
# line names that path as the SOURCE argument of an install, which made the entire vector
# delivery chain unfalsifiable -- the very chain the guard's variable resolver exists for.
expect_red "M25 (§2 coverage: a SOURCE argument is not a write)" soleur-host-bootstrap.sh \
  "/opt/soleur/vector.toml is written by" '
old = "> /opt/soleur/vector.toml"
assert s.count(old) == 1
s = s.replace(old, "> /opt/soleur/vector-TYPO.toml", 1)
'

expect_red "M26 (§2 coverage: install -d creates a DIRECTORY, not an artifact)" server.tf \
  "/etc/soleur/dironly is written by" '
a = """  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/usr/local/bin/disk-monitor.sh"
  }"""
assert a in s
s = s.replace(a, a + """

  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/etc/soleur/dironly"
  }""", 1)
'

expect_red "M27 (§2 coverage: a stray VAR= assignment must not credit a destination)" server.tf \
  "/etc/soleur/brand-new-thing.conf is written by" '
a = """  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/usr/local/bin/disk-monitor.sh"
  }"""
assert a in s
s = s.replace(a, a + """

  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/etc/soleur/brand-new-thing.conf"
  }""", 1)
'

# A write inside a heredoc body that authors a script NOBODY RUNS. Dead code certifying
# coverage -- structurally the same defect as v1's ExecStart-as-producer row.
expect_red "M28 (§2 coverage: dead-code heredoc body is not delivery)" soleur-host-bootstrap.sh \
  "/etc/soleur/deadcode-artifact.conf is written by" '
import os
# Two-file mutation: the artifact must be REQUIRED (a server.tf destination) before the
# dead-code "delivery" can be tested. Mutating only the bootstrap would be vacuous -- there
# would be nothing for the guard to check, and the green would prove nothing.
sp = os.path.join(os.path.dirname(p), "server.tf")
t = open(sp).read()
a = chr(34) * 3
blk = "  provisioner " + chr(34) + "file" + chr(34) + " {" + chr(10) \
    + "    source      = " + chr(34) + "${path.module}/disk-monitor.sh" + chr(34) + chr(10) \
    + "    destination = " + chr(34) + "/usr/local/bin/disk-monitor.sh" + chr(34) + chr(10) + "  }"
assert blk in t
add = chr(10) + chr(10) + "  provisioner " + chr(34) + "file" + chr(34) + " {" + chr(10) \
    + "    source      = " + chr(34) + "${path.module}/disk-monitor.sh" + chr(34) + chr(10) \
    + "    destination = " + chr(34) + "/etc/soleur/deadcode-artifact.conf" + chr(34) + chr(10) + "  }"
open(sp, "w").write(t.replace(blk, blk + add, 1))
s += chr(10) + "cat > /usr/local/bin/never-invoked.sh <<" + chr(39) + "DEADEOF" + chr(39) + chr(10)
s += "install -m 0644 /opt/x /etc/soleur/deadcode-artifact.conf" + chr(10) + "DEADEOF" + chr(10)
'

# ── Review round 3 (#7014): the assertion sites that were DELETABLE with a green battery ──
# Round 2 proved the guard detects every hostile mutation aimed at it. Round 3 asked the other
# question -- which of the guard's OWN assertion sites could be neutered without this battery
# noticing -- and found five. None was a fail-open at the time; each was a future erosion that
# would have gone uncaught. Every case below was verified by deleting the named assertion from
# the guard and watching this battery go red on the missing anchor.

# The FLOOR_DESTS erosion window, from the other side. Converting `destination = "/abs"` to
# `destination = local.dest_N` is an ordinary HCL refactor, and a bare HCL reference is not a
# quoted string, so the destination did not become a finding -- it LEFT THE SWEEP. Two such
# conversions fitted inside the old floor's slack. This adds one rather than converting one, so
# the case isolates the new extraction branch instead of also moving the sweep count.
#
# THREE members, not one. The property quantifies over "every non-string-literal HCL expression",
# and a single `local.`-shaped fixture is a sample, not a proof: review narrowed the branch to
# `destination\s*=\s*(local\.\S*)` and the battery stayed fully green while `var.x`, `each.value`,
# `module.a.b` and every function call remained silently droppable. Each case anchors on its own
# expression text so they cannot credit one another.
expect_red "M29a (§2 extraction: a local.* reference must not vanish silently)" server.tf \
  "sets destination = local.phantom_dest" '
a = """  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/usr/local/bin/disk-monitor.sh"
  }"""
assert a in s
s = s.replace(a, a + """

  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = local.phantom_dest
  }""", 1)
'

# The EMPTY destination. `destination = ""` satisfies neither a 1+-char quoted capture nor the
# non-quote-initial pattern, so before the quoted branch was widened to `([^"]*)` it evaded BOTH
# and left the sweep in silence. The guard fix shipped without this case and the neuter matrix
# scored the widened capture UNCOVERED -- a fix with nothing behind it, which is the shape this
# whole PR exists to remove.
expect_red "M29d (§2 extraction: an EMPTY destination must not vanish silently)" server.tf \
  "delivers to '', an INTERPOLATED" '
a = """  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/usr/local/bin/disk-monitor.sh"
  }"""
assert a in s
s = s.replace(a, a + """

  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = ""
  }""", 1)
'

expect_red "M29b (§2 extraction: a var.* reference must not vanish silently)" server.tf \
  "sets destination = var.phantom_dest" '
a = """  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/usr/local/bin/disk-monitor.sh"
  }"""
assert a in s
s = s.replace(a, a + """

  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = var.phantom_dest
  }""", 1)
'

expect_red "M29c (§2 extraction: a FUNCTION CALL must not vanish silently)" server.tf \
  "sets destination = trimsuffix(" '
a = """  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/usr/local/bin/disk-monitor.sh"
  }"""
assert a in s
s = s.replace(a, a + """

  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = trimsuffix(local.etc, "/")
  }""", 1)
'

# FLOOR_DESTS itself. Deleting ONE delivered artifact is the realistic erosion; it fires because
# the floor is pinned at the exact baseline. §2 reports no UNCOVERED entry (the destination
# leaves both sides of the comparison), but §3's floor co-fires: FLOOR_SEEDED is pinned at its
# own exact baseline too, so removing a bootstrap-installed destination moves the intersection.
# Measured: 2 [FAIL] lines. That is the deliberate cost of margin-zero floors on overlapping
# sweeps -- the anchor still attributes this case to FLOOR_DESTS, which is what the rule requires.
# The expected count tracks FLOOR_DESTS - 1 and must be re-derived whenever the baseline
# moves: 56 while the baseline was 57, 58 since #7539 took it to 59, 78 since #9534 took
# it to 79, 83 since #10455 took it to 84, 84 since #12167 PR-G took it to 85, 87 since #12007 took it to 88, 88 since #12742 took it to 89, 95 since #13782 took it to 96. A stale literal here does
# not fail loudly -- the guard still goes red, just via a different message -- so the battery
# reports "red but NOT via <expected>" and the mutation stops being attributed to this floor.
expect_red "M30 (§2 floor: one delivered artifact removed)" server.tf \
  "2: swept only 95 destinations" '
blk = """  provisioner "file" {
    source      = "${path.module}/cron-egress-alarm@.service"
    destination = "/etc/systemd/system/cron-egress-alarm@.service"
  }

"""
assert blk in s
s = s.replace(blk, "", 1)
'

# FLOOR_IDENTITY had margin ZERO and no mutation, so the floor line was deletable. A whitespace
# reformat of the heredoc opener is enough: §4 stops recognising the construct, byte-identity
# quietly covers 3 units instead of 4, and §2 still extracts the destination from the surviving
# `>` redirect -- so ONLY the floor can catch it.
expect_red "M31 (§4 floor: heredoc opener reformatted out of the identity check)" server.tf \
  "4: byte-identity checked on only 4 bodies" '
q = chr(39)
old = "cat > /etc/systemd/system/disk-monitor.timer << " + q + "TIMEREOF" + q
assert old in s
s = s.replace(old, "cat >/etc/systemd/system/disk-monitor.timer <<" + q + "TIMEREOF" + q, 1)
'

# The cloud-init write_files floor. `- path:` must be the FIRST key of the list item for the
# extraction to see it, but cloud-init accepts keys in any order -- so a reordering refactor
# silently shrinks the parsed path set. The four entries chosen are the only write_files paths
# that are NOT also SSH destinations, so the floor fires alone.
expect_red "M32 (§0 floor: write_files key order hides paths from the extraction)" cloud-init.yml \
  "0: cloud-init write_files parsed to only 10 paths" '
for tgt in ["/etc/ssh/sshd_config.d/01-hardening.conf",
            "/etc/sudoers.d/deploy-chown",
            "/etc/systemd/system/webhook.service",
            "/etc/systemd/network/99-soleur-private-fallback.network"]:
    old = "  - path: " + tgt + "\n"
    assert old in s, tgt
    s = s.replace(old, "  - defer: false\n    path: " + tgt + "\n", 1)
'

# §0 early-exit. The bake-list extraction failing is the one condition under which the guard
# abandons the run rather than reporting a clean sweep, and nothing exercised that branch.
expect_red "M33 (§0 early exit: the bake-list opener is renamed away)" server.tf \
  "0: could not parse local.host_script_files" '
old = "host_script_files = ["
assert old in s
s = s.replace(old, "host_script_files_v2 = [", 1)
'

# M33 pins the MESSAGE, not the EXIT. M33b pins the exit -- but NOT via the summary line, which
# was the first attempt and was measured NOT load-bearing: `print(summary)` runs BEFORE
# `sys.exit(1)`, so neutering the exit alone still emits "0 passed, 1 failed" and the assertion
# passed with the site removed.
#
# What the early exit actually buys is a CLEAN named failure. Without it the next statement
# dereferences the None match and the run dies on an AttributeError traceback -- still non-zero,
# still carrying M33's anchor, but the operator now reads a Python stack trace instead of the
# sentence the guard wrote for exactly this case. So the discriminating assertion is the ABSENCE
# of a traceback alongside the presence of the summary.
restore
cases=$((cases + 1))
if apply_mutation server.tf '
old = "host_script_files = ["
assert old in s
s = s.replace(old, "host_script_files_v2 = [", 1)
' && ! cmp -s "$SANDBOX/server.tf" "$PRISTINE/server.tf"; then
  mutations_run=$((mutations_run + 1))
  run_guard
  if grep -qF "Traceback (most recent call last)" "$OUT"; then
    no "M33b (§0 early exit ABORTS cleanly): the guard continued past an unparseable bake list
      and died on a traceback instead of the named failure it had already composed.
      Output: $(<"$OUT")"
  elif grep -qF "0 passed, 1 failed" "$OUT"; then
    ok "M33b (§0 early exit ABORTS cleanly): guard stopped at §0, no traceback"
  else
    no "M33b (§0 early exit ABORTS cleanly): unexpected output. Output: $(<"$OUT")"
  fi
else
  no "M33b: mutation did not land"
fi
restore

# §4 extraction failure. Adds a FIFTH dual-written heredoc whose body cannot be extracted (a
# trailing newline before the closing quote), so the four real identity checks still pass and
# the floor stays satisfied -- the extraction-failure branch is the only thing that can fire.
expect_red "M34 (§4: an unextractable heredoc body is a finding, not a skip)" server.tf \
  "4: could not extract the /etc/default/disk-monitor heredoc body" '
bs = chr(92); dq = chr(34); sq = chr(39)
old = "      " + dq + "chmod 600 /etc/default/disk-monitor" + dq + ","
assert old in s
ins = ("      " + dq + "cat > /etc/default/disk-monitor << " + sq + "ENVEOF" + sq
       + bs + "nRESEND_API_KEY=x" + bs + "nENVEOF" + bs + "n" + dq + "," + chr(10))
s = s.replace(old, ins + old, 1)
'

# §3 non-vacuity floor. Relabelling the install loop destination directory keeps bs_installs at
# full size (so §0 stays green) while emptying most of its overlap with what the SSH path writes
# -- the exact "clean sweep of nothing" the new floor exists to name. §2 co-fires with fifteen
# uncovered destinations, which is inherent: §3 quantifies over an intersection §2 also owns.
expect_red "M35 (§3 floor: the seed-baked check quietly stops checking anything)" soleur-host-bootstrap.sh \
  "3: the seed-baked check ran over only 35" '
old = "install -D -m 0644 -o root -g root \"$SEED/$f\" \"/etc/systemd/system/$f\""
assert old in s
s = s.replace(old, "install -D -m 0644 -o root -g root \"$SEED/$f\" \"/etc/systemd/units.d/$f\"", 1)
'

# ── §5 ALLOWLIST hygiene: reachable only through the guard-side probe (#7014 gap 2) ──
# ALLOWLIST is empty, so no edit to the four input FILES can produce an entry and both hygiene
# checks asserted nothing. The probe feeds a synthetic entry set through the same function.
# It can only ADD failures -- it is never merged into the ALLOWLIST §2 consults -- so this hook
# cannot be turned into a way to silence a real finding.
probes_run=0
probe_reds=0
ext_probes_run=0
ext_probe_reds=0

# Shared probe-row machinery (#10147): the §5 pair and the EXT_RESIDENCE pair were
# ~46 lines each of the same dance, differing only in env-var name and which
# counter family they feed. One impl keeps the families in lockstep.
#   _probe_row_red_impl  <env-var> <run-var> <red-var> <label> <anchor> <json> [mutator-file] [mutator-script]
#   _probe_row_green_impl <env-var> <run-var> <label> <json>
# The optional mutation runs FIRST, so a case can require the guard to reach a
# real verdict and THEN check what the probe did or did not do to it (P4, X6).
_probe_row_red_impl() {
  local varname="$1" runvar="$2" redvar="$3" label="$4" anchor="$5" probe="$6" mfile="${7:-}" mscript="${8:-}"
  cases=$((cases + 1))
  restore
  if [[ -n "$mfile" ]]; then
    if ! apply_mutation "$mfile" "$mscript"; then
      no "$label: mutator errored -- the mutation never landed"; restore; return
    fi
    if cmp -s "$SANDBOX/$mfile" "$PRISTINE/$mfile"; then
      no "$label: mutation did NOT land ($mfile byte-identical to pristine)"; restore; return
    fi
  fi
  local -n _run="$runvar" _red="$redvar"
  _run=$((_run + 1))
  _red=$((_red + 1))
  if env SOLEUR_INFRA_DIR="$SANDBOX" SOLEUR_TF_REPO="$TF_REPO" "$varname=$probe" bash "$GUARD" >"$OUT" 2>&1; then
    no "$label: guard still PASSED with the hygiene rule broken -- the check asserts nothing"
  elif mutation_scorer_failed_on "$OUT" '\[FAIL\]' "$anchor"; then
    ok "$label: guard went RED on '$anchor'"
  else
    no "$label: guard went red but NOT via '$anchor' -- unrelated reason. Output: $(<"$OUT")"
  fi
  restore
}

_probe_row_green_impl() {
  local varname="$1" runvar="$2" label="$3" probe="$4"
  cases=$((cases + 1))
  restore
  local -n _run="$runvar"
  _run=$((_run + 1))
  if env SOLEUR_INFRA_DIR="$SANDBOX" SOLEUR_TF_REPO="$TF_REPO" "$varname=$probe" bash "$GUARD" >"$OUT" 2>&1; then
    ok "$label: guard stayed GREEN on a well-formed probe entry"
  else
    no "$label: guard went RED on a WELL-FORMED probe entry, so the REDs above prove only
      that ANY probe reddens -- not that the hygiene rules discriminate. Output: $(<"$OUT")"
  fi
}

# expect_probe_red <label> <anchor> <json> [mutator-file] [mutator-script]
expect_probe_red()       { _probe_row_red_impl SOLEUR_PARITY_ALLOWLIST_PROBE probes_run probe_reds "$@"; }
expect_probe_green()     { _probe_row_green_impl SOLEUR_PARITY_ALLOWLIST_PROBE probes_run "$@"; }
expect_ext_probe_red()   { _probe_row_red_impl SOLEUR_PARITY_EXT_RESIDENCE_PROBE ext_probes_run ext_probe_reds "$@"; }
expect_ext_probe_green() { _probe_row_green_impl SOLEUR_PARITY_EXT_RESIDENCE_PROBE ext_probes_run "$@"; }

expect_probe_red "P1 (§5: an entry with a blank reason)" \
  "ALLOWLIST probe entry '/usr/local/bin/disk-monitor.sh' has no stated reason" \
  '{"/usr/local/bin/disk-monitor.sh": "   "}'

expect_probe_red "P2 (§5: an entry naming a path nothing writes)" \
  "ALLOWLIST probe names /etc/soleur/never-written.conf but no SSH provisioner writes it" \
  '{"/etc/soleur/never-written.conf": "documented reason"}'

expect_probe_green "P3 (§5 control: a well-formed entry is accepted)" \
  '{"/usr/local/bin/disk-monitor.sh": "parity verified by fresh-boot-parity.test.sh"}'

# ── EXT_RESIDENCE probe family (#10147/#10148) ────────────────────────────────
# Same contract as the §5 family, a different env var:
# SOLEUR_PARITY_EXT_RESIDENCE_PROBE feeds a synthetic {file: {type.name: entry}}
# table through the guard's ext_residence_hygiene() -- additive-only, NEVER
# merged into the fleet_elsewhere/unclassifiable exemption consults (X6 is the
# negative control). Its rows feed their own counters (ext_probes_run /
# ext_probe_reds) with their own floors, so one family's silent deletion cannot
# be masked by the other. The X rows themselves sit after the mutation rows.

# P4 is the NEGATIVE CONTROL for the whole probe design, and the only case here that can catch
# the probe becoming a fail-open switch. The guard claims twice, in prose, that the probe "can
# only ADD failures, never suppress one". Review demonstrated that claim was verified by nothing:
# adding a single line that merges the probe into the real ALLOWLIST made an uncovered
# destination disappear, and P1/P2/P3 all still scored 3/3. So: break §2 for real (M5's phantom
# destination), then hand the probe an entry naming that exact path. The §2 finding must survive.
expect_probe_red "P4 (§5 negative control: the probe cannot SUPPRESS a §2 finding)" \
  "/etc/soleur/phantom-file.conf is written by" \
  '{"/etc/soleur/phantom-file.conf": "try to suppress me"}' \
  server.tf '
anchor = """  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/usr/local/bin/disk-monitor.sh"
  }"""
assert anchor in s
s = s.replace(anchor, anchor + """

  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/etc/soleur/phantom-file.conf"
  }""", 1)
'

# P5/P6 reach the two input-validation branches. Commit 1d19bcb73 added the shape check and
# review found NO case reached it -- P1-P3 all pass well-formed JSON objects, so both the
# isinstance guard and the except-branch were deletable with the battery at 43/43.
expect_probe_red "P5 (§5: a non-object probe is named, not a traceback)" \
  "must be a JSON object" '["/usr/local/bin/disk-monitor.sh"]'

expect_probe_red "P6 (§5: unparseable JSON is named, not a traceback)" \
  "is not parseable JSON" '{oops'

# A non-string VALUE reaches `reason.strip()`. Before the value-type check this raised
# AttributeError -- non-zero exit, zero [FAIL] lines, i.e. exactly the unexplained failure the
# shape check exists to replace.
expect_probe_red "P7 (§5: a non-string reason is named, not a traceback)" \
  "must be a JSON object" '{"/usr/local/bin/disk-monitor.sh": null}'

# ── POSITIVE CONTROLS: both directions ───────────────────────────────────────────────
expect_green "control-A (benign comment-only edit)" server.tf '
old = "resource \"terraform_data\" \"disk_monitor_install\" {"
assert old in s
s = s.replace(old, "# benign comment added by the mutation battery\n" + old, 1)
'

# An ADDITION that IS legitimately dual-delivered must stay green, or a guard that reddens on
# any new destination scores a perfect run. It must also MOVE a number the guard prints --
# /usr/local/bin/orphan-reaper.sh was the obvious pick and is useless, because it is ALREADY an
# SSH destination, so the sweep iterated the identical key set and the control asserted nothing.
# cat-deploy-state.sh is bootstrap-installed but NOT currently SSH-written, so this genuinely
# takes the sweep 52 -> 53 and still resolves.
expect_green "control-B (new destination WITH a real fresh-boot writer)" server.tf '
anchor = """  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/usr/local/bin/disk-monitor.sh"
  }"""
assert anchor in s
s = s.replace(anchor, anchor + """

  provisioner "file" {
    source      = "${path.module}/cat-deploy-state.sh"
    destination = "/usr/local/bin/cat-deploy-state.sh"
  }""", 1)
'

# The braced spelling is the one written_by() token no real file uses, so nothing else here would
# notice if its line filter stopped looking for it (#14278).
expect_green "control-E (a fresh-boot writer that spells its destination \${CFG})" soleur-host-bootstrap.sh '
old = """install -m 0644 /opt/soleur/vector.toml "$CFG\""""
assert s.count(old) == 1
s = s.replace(old, old.replace("$CFG", "${CFG}"), 1)
'

# ── §4b: webhook.service REPO-UNIT vs CLOUD-INIT MIRROR drift (#7220 review) ──────────
#
# webhook.service is dual-written — a `provisioner "file"` from the committed repo file to web-1,
# an inline cloud-init write_files body on a fresh host — and nothing compared the two, though
# BOTH carried a "MUST stay in lockstep" comment. §4 could not reach it because §4 only pairs
# HEREDOC-written units against write_files.
#
# The comparison is directive-wise: measured, the two bodies are NOT byte-identical (the mirror
# carries an abbreviated comment because cloud-init.yml is base64gzip'd against a Hetzner
# user_data byte cap) while all 20 directives match. So a mutation must move a DIRECTIVE; a
# comment-only edit to the mirror is legitimate and is the green control below.
expect_red "I1 (a directive added to the repo unit only)" webhook.service '/etc/systemd/system/webhook.service DRIFTED' '
old = "StartLimitIntervalSec=0"
assert old in s
s = s.replace(old, old + "\nStartLimitBurst=99", 1)
'

expect_red "I2 (a directive DROPPED from the cloud-init mirror only)" cloud-init.yml '/etc/systemd/system/webhook.service DRIFTED' '
old = "      After=network.target\n"
assert old in s
s = s.replace(old, "", 1)
'

# The green control that keeps the directive-wise choice honest: a comment-only divergence is
# EXPECTED between these two copies and must not fire. A byte-identity implementation would fail
# here, and the pressure to clear it would push comments back into the byte-capped file.
expect_green "I3 (a comment-only edit to the byte-capped mirror)" cloud-init.yml '
old = "      Description=Webhook deploy listener"
assert old in s
s = s.replace(old, "      # mirror-only note added by the mutation battery\n" + old, 1)
'

# ── PRIVILEGE-WRAPPER AND sudo-LIST-MODE CLASSIFICATION (#7220 review) ───────────────
#
# The `sudo -l` exemption and the wrapper handling had NO fixture in EITHER direction, and both
# were wrong. Measured against the pre-fix guard, with the phantom path grepped out of the
# output so the branch's pre-existing failure could not be mistaken for a detection:
#
#   * the exemption searched the WHOLE segment for `-\w*l`, so four real root deliveries were
#     silently exempted — the old guard did not name any of them;
#   * and the segment was classified on the WRAPPER, so
#     `runuser -u deploy -- sudo -n /usr/bin/systemctl daemon-reload` (a probe THIS PR adds) was
#     credited as DELIVERING /usr/bin/systemctl, demanding a fresh-boot writer for a binary the
#     base image ships. That is the branch's real 12-passed/1-failed state against main's 13/0.
#
# Both directions are fixtured, because a guard that only over-fires and a guard that only
# under-fires are equally broken and the two fixes pull against each other.

# --- direction 1: QUERIES and INVOCATIONS must stay GREEN ---
# Under the pre-fix guard each of these credited a system binary as a delivered artifact.
expect_green "W1 (a wrapper chain around a READ verb is not a delivery)" server.tf '
anchor = "    inline = ["
i = s.index("resource \"terraform_data\" \"disk_monitor_install\" {")
j = s.index(anchor, i) + len(anchor)
s = s[:j] + "\n      \"runuser -u deploy -- sudo -n /usr/bin/systemctl is-active vector.service >/dev/null || true\"," + s[j:]
'

expect_green "W2 (sudo list mode via an absolute /usr/bin/sudo)" server.tf '
anchor = "    inline = ["
i = s.index("resource \"terraform_data\" \"disk_monitor_install\" {")
j = s.index(anchor, i) + len(anchor)
s = s[:j] + "\n      \"/usr/bin/sudo -l -U deploy /usr/bin/systemctl daemon-reload >/dev/null\"," + s[j:]
'

expect_green "W3 (sudo list mode as a BUNDLED option run, -ln)" server.tf '
anchor = "    inline = ["
i = s.index("resource \"terraform_data\" \"disk_monitor_install\" {")
j = s.index(anchor, i) + len(anchor)
s = s[:j] + "\n      \"sudo -ln -U deploy /usr/bin/systemctl daemon-reload >/dev/null\"," + s[j:]
'

# --- direction 2: REAL DELIVERIES wearing an `l` option must go RED ---
# Each phantom path has no fresh-boot writer, so §2 must name it. Verified that the pre-fix
# guard named NONE of them.
expect_red "W4 (sudo cp -al is a delivery, not a list)" server.tf '/usr/local/bin/phantom-cp.sh' '
anchor = "    inline = ["
i = s.index("resource \"terraform_data\" \"disk_monitor_install\" {")
j = s.index(anchor, i) + len(anchor)
s = s[:j] + "\n      \"sudo cp -al /tmp/staged /usr/local/bin/phantom-cp.sh\"," + s[j:]
'

expect_red "W5 (sudo rsync -al is a delivery)" server.tf '/usr/local/bin/phantom-rsync.sh' '
anchor = "    inline = ["
i = s.index("resource \"terraform_data\" \"disk_monitor_install\" {")
j = s.index(anchor, i) + len(anchor)
s = s[:j] + "\n      \"sudo rsync -al /tmp/staged /usr/local/bin/phantom-rsync.sh\"," + s[j:]
'

# `bash`/`sh` stay in READONLY_VERBS so `bash /usr/local/bin/x.sh` (an INVOCATION) is not a
# delivery; the `-c` payload is unwrapped instead. Dropping bash/sh from READONLY_VERBS outright
# also passes the real corpus, and is rejected precisely because this distinction would be lost.
expect_red "W6 (sudo bash -cl unwraps its -c payload)" server.tf '/usr/local/bin/phantom-shc.sh' '
anchor = "    inline = ["
i = s.index("resource \"terraform_data\" \"disk_monitor_install\" {")
j = s.index(anchor, i) + len(anchor)
s = s[:j] + "\n      \"sudo bash -cl \\\"install -m0755 /tmp/staged /usr/local/bin/phantom-shc.sh\\\"\"," + s[j:]
'

expect_red "W7 (sudo useradd -l is a delivery, not a list)" server.tf '/usr/local/bin/phantom-useradd.sh' '
anchor = "    inline = ["
i = s.index("resource \"terraform_data\" \"disk_monitor_install\" {")
j = s.index(anchor, i) + len(anchor)
s = s[:j] + "\n      \"sudo useradd -l -d /usr/local/bin/phantom-useradd.sh svcuser\"," + s[j:]
'

# ── GUARD 2 (#7226, ADR-237): every Terraform connection block pins host_key ─────────────
# Rows 1-6 of the plan's Guard 2 matrix, each attributed to its own [FAIL] text. Row 3's floor is
# reached by renaming server.tf's blocks away (ci-ssh-key.tf's two blocks and workspaces-luks.tf's three
# remain, so the walk reports 5 -- #8632 added the second, #8706 the third, #9123 the fourth
# (workspaces_boot_unlock_install), #10582 the fifth (root_authorized_keys_web2)). Row 4 edits a DIFFERENT .tf, which only Guard 2's directory walk can see.
expect_red "G2-1 (host_key deleted from the FIRST block)" server.tf "(host_key x0)" '
old = "    host_key    = local.web_1_ssh_host_key\n"
assert old in s
s = s.replace(old, "", 1)
'

expect_red "G2-2 (host_key deleted from the LAST block only)" server.tf "(host_key x0)" '
old = "    host_key    = local.web_1_ssh_host_key\n"
i = s.rindex(old)
s = s[:i] + s[i + len(old):]
'

expect_red "G2-3 (floor: the walk stops finding server.tf blocks)" server.tf \
  "G2: swept only 5 SSH connection blocks" '
assert s.count("  connection {\n") >= 19
s = s.replace("  connection {\n", "  connexion {\n")
'

# A web-2 DIALER born outside server.tf (review enumeration 1k/2h): G2's host_key rules
# would keep it pinned, but §1's sibling-class credential/destination checks are
# server.tf-scoped — the residence rule fires instead.
expect_red "G2-18 (a web-2-dialing connection block in a DIFFERENT .tf)" tunnel.tf \
  "outside server.tf" '
s += """
resource "terraform_data" "g2_phantom_web2" {
  connection {
    type = "ssh"
    host = hcloud_server.web["web-2"].ipv4_address
    user = "root"
    host_key = local.web_2_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["set -e", "true"]
  }
}
"""
' "g2_phantom_web2"

# A web-1 dialer WITH the correct local in a DIFFERENT .tf satisfies every host_key
# arm but escapes §1's server.tf-scoped census — the fleet residence arm fires
# (#9998: G2-18 proved web-2; this is the symmetric web-1 escape).
expect_red "G2-19 (a web-1-dialing block WITH the correct local in a DIFFERENT .tf)" tunnel.tf \
  "outside server.tf" '
s += """
resource "terraform_data" "g2_phantom_web1" {
  connection {
    type = "ssh"
    host = hcloud_server.web["web-1"].ipv4_address
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["set -e", "true"]
  }
}
"""
' "g2_phantom_web1"

# The EXT_RESIDENCE allowance is (file, type.name)-scoped: workspaces-luks.tf is an
# allowlisted FILE, but a NEW phantom resource inside it matches no declared member.
expect_red "G2-20 (a second phantom web-1 dialer in an allowlisted file)" workspaces-luks.tf \
  "outside server.tf" '
s += """
resource "terraform_data" "g2_phantom_wl" {
  connection {
    type = "ssh"
    host = hcloud_server.web["web-1"].ipv4_address
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["set -e", "true"]
  }
}
"""
' "g2_phantom_wl"

# And host-scoped: workspaces-luks.tf's entries cover web-1 only, so a web-2
# dialer in the same allowlisted file is still an escape.
expect_red "G2-21 (a web-2 dialer in an allowlisted file)" workspaces-luks.tf \
  "outside server.tf" '
s += """
resource "terraform_data" "g2_phantom_wl2" {
  connection {
    type = "ssh"
    host = hcloud_server.web["web-2"].ipv4_address
    user = "root"
    host_key = local.web_2_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["set -e", "true"]
  }
}
"""
' "g2_phantom_wl2"

# The stale-allowance arm: delete the connection block an EXT_RESIDENCE entry
# covers and the entry no longer sweeps a matching dial (#9998 G2-22).
# NB: no `swept only` co-fire needle -- whether the block floor also trips
# depends on the SANDBOX's whole-repo census (untracked .tf artifacts from
# sibling suites differ between local and CI), so the co-fire is
# environment-dependent and must not gate the row (CI leg 4, 2026-10-12).
expect_red "G2-22 (residence allowance entry gone stale)" ci-ssh-key.tf \
  "stale EXT_RESIDENCE" '
old = """  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
    script_path = "/root/tf-root-authorized-keys-%RAND%.sh"
    timeout     = "5m"
  }
"""
assert old in s
s = s.replace(old, "", 1)
'

# The exemption is keyed on the full `type.name`, not the resource name alone: a
# same-name/different-type resource is a DIFFERENT resource and must not claim
# terraform_data.root_authorized_keys' entry (design-pass P2, #9998).
expect_red "G2-23 (a same-name/different-type phantom in an allowlisted file)" ci-ssh-key.tf \
  "outside server.tf" '
s += """
resource "null_resource" "root_authorized_keys" {
  connection {
    type = "ssh"
    host = hcloud_server.web["web-1"].ipv4_address
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["set -e", "true"]
  }
}
"""
' "null_resource.root_authorized_keys"

# Attribution is span-bounded, not nearest-header: a connection {} inside a
# `data` block after root_authorized_keys is in NO resource span -> unattributed
# -> flagged (design-pass P2: nearest-header would have claimed the entry).
expect_red "G2-24 (a web-1 dialer inside a data block in an allowlisted file)" ci-ssh-key.tf \
  "outside server.tf" '
s += """
data "external" "g2_phantom_data" {
  program = ["true"]
  connection {
    type = "ssh"
    host = hcloud_server.web["web-1"].ipv4_address
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
}
"""
' "unattributed"

# A fake `resource "t" "member"` literal inside a phantom's OWN heredoc produces a
# span nested inside the phantom's real span. Outermost-first resolution + the
# nested-span drop mean the fake can never outrank the real container — the
# phantom's connection attributes to the phantom, not the member (design-pass P3).
expect_red "G2-25 (a heredoc-spoofed member header inside a phantom)" ci-ssh-key.tf \
  "outside server.tf" '
s += """
resource "terraform_data" "g2_spoof_hdr" {
  provisioner "local-exec" {
    command = <<-EOF
      echo deploying
      resource "terraform_data" "root_authorized_keys" {
      provisioner "x" {
    EOF
  }
  connection {
    type = "ssh"
    host = hcloud_server.web["web-1"].ipv4_address
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["set -e", "true"]
  }
}
"""
' "g2_spoof_hdr"

# Span-capture laundering (security review P2-1): a fake member header inside a
# NON-resource construct's heredoc used to open a span that swallowed the NEXT
# real resource. blank_heredocs now makes the fake invisible entirely — the
# phantom's own resource is what the residence arm flags.
expect_red "G2-26 (a member-name literal inside a locals heredoc)" workspaces-luks.tf \
  "outside server.tf" '
s += """
locals {
  spoof = <<-EOF
    padding
    resource "terraform_data" "luks_monitor_install" {
    filler {
    filler2 {
  EOF
}
resource "terraform_data" "g2_span_capture" {
  connection {
    type = "ssh"
    host = hcloud_server.web["web-1"].ipv4_address
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["set -e", "true"]
  }
}
"""
' "g2_span_capture"

# A same-`type.name` duplicate resource attributes its blocks to the member's
# address — exempt for free without the collision arm (§1 name-collision
# precedent; pattern-review P2). Invalid HCL, but the guard does not outsource
# identity to `terraform validate`.
expect_red "G2-27 (a duplicate same-address member resource)" ci-ssh-key.tf \
  "duplicate resource address" '
s += """
resource "terraform_data" "root_authorized_keys" {
  connection {
    type = "ssh"
    host = hcloud_server.web["web-1"].ipv4_address
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["set -e", "true"]
  }
}
"""
'

# §1's census is terraform_data-typed, so the residence carve-out inside
# server.tf only covers terraform_data.* blocks — a null_resource dialer there
# escapes BOTH enumerations without the refinement (enum U3, the largest hole).
expect_red "G2-28 (a null_resource web-1 dialer inside server.tf)" server.tf \
  "outside server.tf" '
s += """
resource "null_resource" "g2_srv_phantom" {
  connection {
    type = "ssh"
    host = hcloud_server.web["web-1"].ipv4_address
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["set -e", "true"]
  }
}
"""
' "g2_srv_phantom"

# `type = "winrm"` exempts a block from the host_key arms (winrm has no ssh
# host_key) but must not exempt it from residence — a winrm-labeled fleet dialer
# is a one-line bypass (enum U1).
expect_red "G2-29 (a winrm-labeled web-1 dialer outside server.tf)" tunnel.tf \
  "outside server.tf" '
s += """
resource "terraform_data" "g2_winrm" {
  connection {
    type = "winrm"
    host = hcloud_server.web["web-1"].ipv4_address
    user = "Administrator"
  }
}
"""
' "g2_winrm"

# `dynamic "connection"` previously matched no sweep token — the whole dynamic
# block is now swept and its inner host/host_key lines seen (enum U2).
expect_red "G2-30 (a dynamic-spelled web-1 dialer outside server.tf)" tunnel.tf \
  "outside server.tf" '
s += """
resource "terraform_data" "g2_dyn" {
  dynamic "connection" {
    for_each = ["x"]
    content {
      type = "ssh"
      host = hcloud_server.web["web-1"].ipv4_address
      user = "root"
      host_key = local.web_1_ssh_host_key
    }
  }
}
"""
' "g2_dyn"

# A fake member header nested inside a NON-resource construct's braces (not a
# heredoc) plus a stray top-level connection {} could claim the member's
# exemption: the non-resource span drop now deletes the fake span entirely and
# reports it (enum U7). The stray connection is separately unattributed.
expect_red "G2-31 (stray connection + member-name literal in output braces)" ci-ssh-key.tf \
  "inside a containing block span" '
s += """
output "spoof" {
  value = { a = 1 }
  resource "terraform_data" "root_authorized_keys" {
    filler = { x = 1 }
  }
}
connection {
  type = "ssh"
  host = hcloud_server.web["web-1"].ipv4_address
  user = "root"
  host_key = local.web_1_ssh_host_key
}
"""
'

# blank_heredocs is comment/string-aware: a `<<TAG` inside a # comment (or a
# quoted string) must NOT pair with a later bare TAG line -- pre-fix that
# pairing blanked REAL code and hid the phantom from every arm (fix-round N1).
expect_red "G2-32 (a <<TAG inside a comment must not blank real code)" tunnel.tf \
  "outside server.tf" '
s += """
# the marker below uses <<-X
resource "terraform_data" "g2_blank_spoof" {
  connection {
    type = "ssh"
    host = hcloud_server.web["web-1"].ipv4_address
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["set -e", "true"]
  }
}
locals {
  real = <<-X
    body
  X
}
"""
' "g2_blank_spoof"

# A `resource` header nested inside a non-resource construct whose brace opens
# on the NEXT line (locals\n{) must still hit the drop arm — the nonres span
# regex accepts one newline before `{` (fix-round N2).
expect_red "G2-33 (a member-name literal inside locals-next-line-brace)" ci-ssh-key.tf \
  "inside a containing block span" '
s += """
locals
{
  filler = 1
  resource "terraform_data" "root_authorized_keys" {
    nested = { x = 1 }
  }
}
"""
'

# The server.tf carve-out delegates to §1's census, which speaks a narrower
# dialect: literal `connection {}` + `type = "ssh"` inside terraform_data only.
# A dynamic-spelled connection inside a server.tf terraform_data is invisible
# to §1 — the carve-out must not exempt spellings §1 cannot see (enum RES-A).
expect_red "G2-34 (a dynamic-spelled dialer inside server.tf terraform_data)" server.tf \
  "outside server.tf" '
s += """
resource "terraform_data" "g2_dyn_srv" {
  dynamic "connection" {
    for_each = ["x"]
    content {
      type = "ssh"
      host = hcloud_server.web["web-1"].ipv4_address
      user = "root"
      host_key = local.web_1_ssh_host_key
    }
  }
}
"""
' "g2_dyn_srv"

# Same dialect gap, RES-B: a winrm-typed block inside server.tf terraform_data
# is invisible to §1 (requires type = "ssh") — the carve-out must not exempt it.
expect_red "G2-35 (a winrm-typed block inside server.tf terraform_data)" server.tf \
  "outside server.tf" '
s += """
resource "terraform_data" "g2_winrm_srv" {
  connection {
    type = "winrm"
    host = hcloud_server.web["web-1"].ipv4_address
    user = "Administrator"
  }
}
"""
' "g2_winrm_srv"

# The carve-out only exempts blocks §1's census can see — which requires the
# literal `type = "ssh"` token (terraform's default IS ssh, so a type-less
# connection is a real SSH dialer that §1 cannot see; fix-round verifier A).
expect_red "G2-36 (a type-less connection inside server.tf terraform_data)" server.tf \
  "outside server.tf" '
s += """
resource "terraform_data" "g2_typeless_srv" {
  connection {
    host = hcloud_server.web["web-1"].ipv4_address
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
}
"""
' "g2_typeless_srv"

# Blank line(s) between a non-resource keyword and its brace must not slip the
# nonres span regex (locals\n\n{); the drop arm must still fire (verifier B).
expect_red "G2-37 (a member-name literal inside locals-blank-line-brace)" ci-ssh-key.tf \
  "inside a containing block span" '
s += """
locals

{
  filler = 1
  resource "terraform_data" "root_authorized_keys" {
    nested = { x = 1 }
  }
}
"""
'

# Membership is per-RESOURCE by design: a second same-host connection inside a
# member (a second resource-level connection) stays in declared scope. A future
# per-block tightening must deliberately flip this control.
expect_green "G2-C5 (a second web-1 connection INSIDE a member stays exempt)" ci-ssh-key.tf '
old = """  provisioner "remote-exec" {
    inline = [
      local.ci_ssh_authorized_keys_reconcile_script,
    ]
  }"""
assert old in s
s = s.replace(old, """  connection {
    type     = "ssh"
    host     = hcloud_server.web["web-1"].ipv4_address
    user     = "root"
    agent    = true
    host_key = local.web_1_ssh_host_key
  }

""" + old, 1)
'

# CLOSED RESIDUAL (was the declared-residual control G2-C6): #10148's
# unclassifiable-dial arm landed, so the indirect dialer this row adds now reds
# via `unclassifiable` — the pinned gap became the pinned coverage, exactly as
# the control's note prescribed. Same mutator, flipped expectation.
expect_red "G2-38 (an indirect (non-literal) host dial outside server.tf is unclassifiable)" tunnel.tf \
  "unclassifiable connection dial" '
s += """
resource "terraform_data" "g2_indirect" {
  connection {
    type = "ssh"
    host = local.web_1_ipv4
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["set -e", "true"]
  }
}
"""
'

# Arm isolation: a valid pinned host_key keeps every host_key arm green, so only
# the unclassifiable arm can fire on a raw-IP dialer.
expect_red "G2-39 (a raw-IP dialer with a valid host_key outside server.tf)" tunnel.tf \
  "unclassifiable connection dial" '
s += """
resource "terraform_data" "g2_rawip" {
  connection {
    type = "ssh"
    host = "203.0.113.10"
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["set -e", "true"]
  }
}
"""
'

# Iteration completeness: the arm does not stop at the first unclassifiable
# block -- both members of the file are named in the finding.
expect_red "G2-40 (two unclassifiable dialers in one file are both named)" tunnel.tf \
  "unclassifiable connection dial" '
s += """
resource "terraform_data" "g2_indirect_a" {
  connection {
    type = "ssh"
    host = var.web1_ip
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["true"]
  }
}
resource "terraform_data" "g2_indirect_b" {
  connection {
    type = "ssh"
    host = each.value.ipv4
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["true"]
  }
}
"""
' "g2_indirect_a" "g2_indirect_b"

# #10147 must-PASS control: the bound is the DECLARED pin requirement, not
# in-guard content matching -- a provisioner-body edit inside an EXT_RESIDENCE
# member changes swept member content but keeps the guard GREEN (the declared
# pin suite owns body coverage).
expect_green "G2-C7 (a provisioner-body edit inside an EXT_RESIDENCE member stays GREEN)" workspaces-luks.tf '
old = "      \"df -P /etc | tail -1 || true\","
assert old in s
s = s.replace(old, old + "\n      \"echo g2-c7 benign member-content edit\",", 1)
'

# DECLARED RESIDUAL (CTO ruling, #10148): the unclassifiable arm scopes to blocks
# OUTSIDE server.tf, so a non-terraform_data resource inside server.tf dialing
# through indirection engages no classification arm (§1's census is
# terraform_data-typed; fleet_elsewhere needs a literal dial). This pins the
# gap GREEN deliberately -- the same instrument G2-C6 was for the pre-#10148
# outside-server.tf gap. If the residual is ever closed, this flips RED.
expect_green "G2-C8 (a non-terraform_data indirect dialer inside server.tf stays GREEN -- declared residual)" server.tf '
s += """
resource "null_resource" "g2_residual" {
  connection {
    type = "ssh"
    host = var.web1_ip
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["true"]
  }
}
"""
'

expect_red "G2-4 (a new connection block without host_key in a DIFFERENT .tf)" tunnel.tf \
  "tunnel.tf:" '
s += """
resource "terraform_data" "g2_phantom" {
  connection {
    type = "ssh"
    host = hcloud_server.web["web-1"].ipv4_address
    user = "root"
  }
  provisioner "remote-exec" {
    inline = ["set -e", "true"]
  }
}
"""
'

expect_red "G2-5 (host_key MOVED between blocks: totals equal, per-block check fires)" server.tf \
  "(host_key x2)" '
old = "    host_key    = local.web_1_ssh_host_key\n"
assert s.count(old) >= 2
i = s.index(old)
s = s[:i] + s[i + len(old):]
j = s.index(old)
s = s[:j] + old + s[j:]
'

expect_red "G2-6 (a web-1 block pins host_key to something other than the local)" server.tf \
  "G2: web-1 connection block pins host_key to something other than" '
old = "    host_key    = local.web_1_ssh_host_key\n"
assert old in s
s = s.replace(old, "    host_key    = var.ci_ssh_private_key\n", 1)
'

expect_red "G2-7 (the local loses one(): a second key line would slip through)" server.tf \
  "local.web_1_ssh_host_key (apps/web-platform/infra/server.tf:" '
old = "    one([for l in split("
assert old in s
s = s.replace(old, "    element([for l in split(", 1).replace("startswith(trimspace(l), \"#\")]),\n  )", "startswith(trimspace(l), \"#\")], 0),\n  )", 1)
'

# Must-PASS controls: attribute order and spacing are free, and comments are not blocks.
expect_green "G2-C1 (host_key first, unaligned spacing, still one per block)" server.tf '
old = "  connection {\n    type        = \"ssh\"\n"
assert old in s
s = s.replace("    host_key    = local.web_1_ssh_host_key\n", "", 1)
s = s.replace(old, "  connection {\n    host_key=local.web_1_ssh_host_key\n    type        = \"ssh\"\n", 1)
'

# Allow-set rows: null, "" and an ad-hoc expression are each outside it.
expect_red "G2-8 (host_key = null)" server.tf "G2: host_key outside the allow-set" '
old = "    host_key    = local.web_1_ssh_host_key\n"
assert old in s
s = s.replace(old, "    host_key    = null\n", 1)
'
expect_red "G2-9 (host_key = \"\")" server.tf "(host_key = \"\")" '
old = "    host_key    = local.web_1_ssh_host_key\n"
assert old in s
s = s.replace(old, "    host_key    = \"\"\n", 1)
'
# Repo-wide walk: a Terraform root OUTSIDE apps/web-platform/infra. Only `git ls-files` over the
# whole repository reaches it; the old INFRA.rglob walk did not.
expect_red "G2-10 (a non-web-1 block in infra/github with an ad-hoc host_key)" ../../../infra/github/main.tf \
  "infra/github/main.tf:" '
s += """
resource "terraform_data" "g2_elsewhere" {
  connection {
    type     = "ssh"
    host     = "192.0.2.10"
    host_key = var.some_other_key
  }
  provisioner "remote-exec" {
    inline = ["true"]
  }
}
"""
'
expect_red "G2-11 (a connection block with NO host_key in infra/github)" ../../../infra/github/main.tf \
  "(host_key x0)" '
s += "\nresource \"terraform_data\" \"g2_nokey\" {\n  connection {\n    host = \"192.0.2.11\"\n  }\n}\n"
'
# Whitespace normalisation: `hcloud_server.web[ "web-1" ]` still names web-1. Anchored on the
# web-1-specific message, which only fires when the reference is recognised.
expect_red "G2-12 (web-1 reference with inner whitespace, host_key not the web-1 local)" server.tf \
  "G2: web-1 connection block pins host_key to something other than" '
old = "    host        = hcloud_server.web[\"web-1\"].ipv4_address\n"
assert old in s
i = s.index(old)
s = s[:i] + "    host        = hcloud_server.web[ \"web-1\" ].ipv4_address\n" + s[i + len(old):]
key = "    host_key    = local.web_1_ssh_host_key\n"
j = s.index(key, i)
s = s[:j] + "    host_key    = var.ci_ssh_private_key\n" + s[j + len(key):]
'

# ── #9151 web-2 rows: the sibling's own pin rules, mutation-proven like the web-1 set ────
expect_red "G2-15 (web-2 sibling connection without host_key)" server.tf "(host_key x0)" '
old = "    host_key    = local.web_2_ssh_host_key\n"
assert old in s
s = s.replace(old, "", 1)
'

expect_red "G2-16 (web-2 block pins the web-1 local -- the cross-host swap)" server.tf \
  "G2: web-2 connection block pins host_key to something other than" '
old = "    host_key    = local.web_2_ssh_host_key\n"
assert old in s
s = s.replace(old, "    host_key    = local.web_1_ssh_host_key\n", 1)
'

expect_red "G2-17 (web_2 local loses one(): a second key line would slip through)" server.tf \
  "local.web_2_ssh_host_key (apps/web-platform/infra/server.tf:" '
i = s.index("web_2_ssh_host_key = regex(")
j = s.index("one([for l in split(", i)
s = s[:j] + "element([for l in split(" + s[j + len("one([for l in split("):]
k = s.index("startswith(trimspace(l), \"#\")]),\n  )", j)
s = s[:k] + "startswith(trimspace(l), \"#\")], 0),\n  )" + s[k + len("startswith(trimspace(l), \"#\")]),\n  )"):]
'

expect_green "G2-C4 (a comment-only edit inside the web-2 sibling is not a violation)" server.tf '
i = s.index("resource \"terraform_data\" \"deploy_pipeline_fix_web2\" {")
j = s.index("\n  triggers_replace", i)
s = s[:j] + "  # benign comment added by the mutation battery\n" + s[j:]
'

# .tf.json: a NEW file (so it is created and removed inline, not through restore()).
G2_JSON="$SANDBOX/zz-g2.tf.json"
# want==green is currently unreachable by construction (#10148): every .tf.json
# connection block outside server.tf dials something the guard cannot classify,
# so no green shape remains -- the branch stays because the helper is generic
# and a future .tf.json EXT_RESIDENCE entry could make one.
_g2_json_row() { # <label> <json> <expect: red|green> <anchor>
  local label="$1" json="$2" want="$3" anchor="${4:-}"
  cases=$((cases + 1))
  restore
  printf '%s\n' "$json" > "$G2_JSON"
  mutations_run=$((mutations_run + 1))
  if run_guard; then
    if [[ "$want" == green ]]; then ok "$label: guard stayed GREEN"
    else no "$label: guard still PASSED -- a .tf.json connection block is invisible to it"; fi
  elif [[ "$want" == red ]] && mutation_scorer_failed_on "$OUT" '\[FAIL\]' "$anchor"; then
    ok "$label: guard went RED on '$anchor'"
  else
    no "$label: unexpected verdict (want $want, anchor '$anchor'). Output: $(<"$OUT")"
  fi
  rm -f "$G2_JSON"
  restore
}
_g2_json_row "G2-13 (.tf.json connection without host_key)" \
  '{"resource":{"terraform_data":{"j":{"connection":{"type":"ssh","host":"192.0.2.12"}}}}}' red "zz-g2.tf.json:"
_g2_json_row "G2-14 (.tf.json connection with host_key null)" \
  '{"resource":{"terraform_data":{"j":{"connection":[{"host":"192.0.2.13","host_key":null}]}}}}' red "(host_key = null)"
# G2-C3 converted green -> red (#10148): after the unclassifiable-dial arm there
# is no green .tf.json-outside-server.tf shape left — a raw-IP dial in a
# .tf.json block is unclassifiable by construction. The mutation it was meant to
# kill is preserved, re-scored.
_g2_json_row "G2-C3 (.tf.json connection pinned to the local is unclassifiable)" \
  '{"resource":{"terraform_data":{"j":{"connection":{"host":"192.0.2.14","host_key":"${local.web_1_ssh_host_key}"}}}}}' red "unclassifiable connection dial"

cases=$((cases + 1))
restore
if apply_mutation tunnel.tf '
s += "\n# connection { host = x }\n// connection {\n/* connection {\n  host_key = 1\n} */\n"
' && ! cmp -s "$SANDBOX/tunnel.tf" "$PRISTINE/tunnel.tf"; then
  mutations_run=$((mutations_run + 1))
  if run_guard && grep -qF "[ok] G2: swept ${G2_BASE:-?} SSH connection blocks" "$OUT"; then
    ok "G2-C2 (comment mentions of 'connection {' in tunnel.tf are not counted: still ${G2_BASE})"
  else
    no "G2-C2: commented 'connection {' text changed the verdict or the count (baseline ${G2_BASE:-unset}). Output: $(<"$OUT")"
  fi
else
  no "G2-C2: mutation did not land"
fi
restore

# ── EXT_RESIDENCE probe rows X1-X7 (#10147/#10148) ───────────────────────────
# The table's own invariants (mandatory pin, swept-block resolution, the
# unclassifiable flag's discipline) are unreachable from .tf mutation — they are
# driven through SOLEUR_PARITY_EXT_RESIDENCE_PROBE, additive-only like §5's
# ALLOWLIST probe: X6 is the negative control proving a probe entry can never
# suppress a real unclassifiable finding.
expect_ext_probe_red "X1 (EXT probe: unparseable JSON is named, not a traceback)" \
  "not parseable JSON" '{oops'

expect_ext_probe_red "X2 (EXT probe: an entry missing its pin)" \
  "EXT_RESIDENCE probe pin" \
  '{"apps/web-platform/infra/ci-ssh-key.tf":{"terraform_data.root_authorized_keys":{"hosts":["web-1"],"reason":"probe"}}}'

expect_ext_probe_red "X3 (EXT probe: a pin naming a dangling path)" \
  "EXT_RESIDENCE probe pin" \
  '{"apps/web-platform/infra/ci-ssh-key.tf":{"terraform_data.root_authorized_keys":{"hosts":["web-1"],"reason":"probe","pin":"apps/web-platform/infra/nope.test.sh"}}}'

expect_ext_probe_red "X4 (EXT probe: a pin lacking the *.test.sh/*.test.ts suffix)" \
  "EXT_RESIDENCE probe pin" \
  '{"apps/web-platform/infra/ci-ssh-key.tf":{"terraform_data.root_authorized_keys":{"hosts":["web-1"],"reason":"probe","pin":"apps/web-platform/infra/server.tf"}}}'

expect_ext_probe_red "X5 (EXT probe: an unclassifiable-flagged entry over no swept block)" \
  "stale EXT_RESIDENCE probe" \
  '{"apps/web-platform/infra/workspaces-luks.tf":{"terraform_data.g2_probe_phantom":{"hosts":[],"reason":"probe","pin":"apps/web-platform/infra/luks-monitor-install.test.sh","unclassifiable":true}}}'

# X6 is the P4 analog: break the real invariant (the G2-38 phantom), then hand
# the probe a well-formed `unclassifiable: true` entry covering exactly that
# (file, type.name). The finding must survive -- the probe is never merged into
# the exemption consults.
expect_ext_probe_red "X6 (EXT probe negative control: a probe entry cannot suppress an unclassifiable finding)" \
  "unclassifiable connection dial" \
  '{"apps/web-platform/infra/tunnel.tf":{"terraform_data.g2_indirect":{"hosts":[],"reason":"probe","pin":"apps/web-platform/infra/luks-monitor-install.test.sh","unclassifiable":true}}}' \
  tunnel.tf '
s += """
resource "terraform_data" "g2_indirect" {
  connection {
    type = "ssh"
    host = local.web_1_ipv4
    user = "root"
    host_key = local.web_1_ssh_host_key
  }
  provisioner "remote-exec" {
    inline = ["set -e", "true"]
  }
}
"""
'

expect_ext_probe_green "X7 (EXT probe control: a well-formed entry is accepted)" \
  '{"apps/web-platform/infra/ci-ssh-key.tf":{"terraform_data.root_authorized_keys":{"hosts":["web-1"],"reason":"probe green control","pin":"apps/web-platform/infra/luks-monitor-install.test.sh"}}}'

# X8-X20 close the probe-family's own coverage of every hygiene branch (review
# found the shape-check, the malformed arms, each conjunct of the field gate,
# per-entry iteration, and the pin-bound clauses all deletable under X1-X7).
expect_ext_probe_red "X8 (EXT probe: a non-object probe is named, not a traceback)" \
  "must be a JSON object" '["x"]'

# The ghost member's own name is the discriminating anchor: it appears in the
# finding only if iteration reached the second entry (the well-formed first
# member resolves clean, so only the ghost can red).
expect_ext_probe_red "X9 (EXT probe: hygiene iterates EVERY entry -- a second member sweeping nothing)" \
  "terraform_data.ghost" '
{
  "apps/web-platform/infra/ci-ssh-key.tf": {
    "terraform_data.root_authorized_keys": {"hosts": ["web-1"], "reason": "probe", "pin": "apps/web-platform/infra/luks-monitor-install.test.sh"},
    "terraform_data.ghost": {"hosts": [], "reason": "probe", "pin": "apps/web-platform/infra/luks-monitor-install.test.sh", "unclassifiable": true}
  }
}
'

expect_ext_probe_red "X10 (EXT probe: a non-dict member map is malformed)" \
  "malformed EXT_RESIDENCE probe member map" \
  '{"apps/web-platform/infra/ci-ssh-key.tf": 5}'

expect_ext_probe_red "X11 (EXT probe: a non-dict entry is malformed)" \
  "(malformed entry)" \
  '{"apps/web-platform/infra/ci-ssh-key.tf": {"terraform_data.root_authorized_keys": "y"}}'

expect_ext_probe_red "X12 (EXT probe: empty hosts without unclassifiable: true is malformed)" \
  "empty hosts" \
  '{"apps/web-platform/infra/ci-ssh-key.tf": {"terraform_data.root_authorized_keys": {"hosts": [], "reason": "probe", "pin": "apps/web-platform/infra/luks-monitor-install.test.sh"}}}'

expect_ext_probe_red "X13 (EXT probe: a non-bool unclassifiable flag is malformed)" \
  "(malformed entry," \
  '{"apps/web-platform/infra/ci-ssh-key.tf": {"terraform_data.root_authorized_keys": {"hosts": ["web-1"], "reason": "probe", "pin": "apps/web-platform/infra/luks-monitor-install.test.sh", "unclassifiable": "yes"}}}'

expect_ext_probe_red "X14 (EXT probe: a non-set hosts field is malformed)" \
  "(malformed entry," \
  '{"apps/web-platform/infra/ci-ssh-key.tf": {"terraform_data.root_authorized_keys": {"hosts": "web-1", "reason": "probe", "pin": "apps/web-platform/infra/luks-monitor-install.test.sh"}}}'

expect_ext_probe_red "X15 (EXT probe: an empty reason is malformed)" \
  "(malformed entry," \
  '{"apps/web-platform/infra/ci-ssh-key.tf": {"terraform_data.root_authorized_keys": {"hosts": ["web-1"], "reason": "", "pin": "apps/web-platform/infra/luks-monitor-install.test.sh"}}}'

# `hosts ⊆ dialed` with swept >= 1: G2-22 fires `not swept` simultaneously, so
# only a probe row over the real member isolates the over-declared-hosts clause.
expect_ext_probe_red "X16 (EXT probe: an over-declared hosts set pre-authorizes a future dial)" \
  "stale EXT_RESIDENCE probe" \
  '{"apps/web-platform/infra/ci-ssh-key.tf": {"terraform_data.root_authorized_keys": {"hosts": ["web-1", "web-9"], "reason": "probe", "pin": "apps/web-platform/infra/luks-monitor-install.test.sh"}}}'

# The absolute pin must name an EXISTING file so only the startswith("/")
# conjunct can reject it -- a dangling one would red via is_file() regardless.
expect_ext_probe_red "X17 (EXT probe: an absolute pin path escapes the repo-relative bound)" \
  "EXT_RESIDENCE probe pin" \
  "{\"apps/web-platform/infra/ci-ssh-key.tf\": {\"terraform_data.root_authorized_keys\": {\"hosts\": [\"web-1\"], \"reason\": \"probe\", \"pin\": \"$TF_REPO/apps/web-platform/infra/luks-monitor-install.test.sh\"}}}"

# The traversal resolves onto an EXISTING in-tree .test.ts pin -- only the
# ".."-in-parts conjunct can reject it (is_file() would pass post-resolution).
expect_ext_probe_red "X18 (EXT probe: a parent-traversal pin path escapes the repo-relative bound)" \
  "EXT_RESIDENCE probe pin" \
  '{"apps/web-platform/infra/ci-ssh-key.tf": {"terraform_data.root_authorized_keys": {"hosts": ["web-1"], "reason": "probe", "pin": "apps/../plugins/soleur/test/terraform-target-parity.test.ts"}}}'

# The wrong-extension file is created in the scratch repo first -- only the
# *.test.sh/*.test.ts endswith conjunct can reject it (is_file() would pass).
X19_FILE="$TF_REPO/apps/web-platform/infra/x19-notes.test.txt"
touch "$X19_FILE" || { echo "FATAL: X19 setup could not create $X19_FILE" >&2; exit 2; }
expect_ext_probe_red "X19 (EXT probe: a pin with a non-test extension is rejected)" \
  "EXT_RESIDENCE probe pin" \
  '{"apps/web-platform/infra/ci-ssh-key.tf": {"terraform_data.root_authorized_keys": {"hosts": ["web-1"], "reason": "probe", "pin": "apps/web-platform/infra/x19-notes.test.txt"}}}'
rm -f "$X19_FILE"

# X20 exercises the is_symlink() clause: a committed-symlink pin would satisfy
# the existence stat while naming nothing in-tree. The link is created in the
# scratch repo and removed before restore.
cases=$((cases + 1))
restore
ext_probes_run=$((ext_probes_run + 1))
ext_probe_reds=$((ext_probe_reds + 1))
ln -s luks-monitor-install.test.sh "$TF_REPO/apps/web-platform/infra/x20-pin-link.test.sh"   || { echo "FATAL: X20 setup could not create the symlink" >&2; exit 2; }
[[ -L "$TF_REPO/apps/web-platform/infra/x20-pin-link.test.sh" ]]   || { echo "FATAL: X20 setup produced no symlink (fs rejects links?)" >&2; exit 2; }
if SOLEUR_INFRA_DIR="$SANDBOX" SOLEUR_TF_REPO="$TF_REPO" \
   SOLEUR_PARITY_EXT_RESIDENCE_PROBE='{"apps/web-platform/infra/ci-ssh-key.tf": {"terraform_data.root_authorized_keys": {"hosts": ["web-1"], "reason": "probe", "pin": "apps/web-platform/infra/x20-pin-link.test.sh"}}}' \
   bash "$GUARD" >"$OUT" 2>&1; then
  no "X20 (EXT probe: a symlink pin is rejected): guard still PASSED"
elif mutation_scorer_failed_on "$OUT" '\[FAIL\]' "EXT_RESIDENCE probe pin"; then
  ok "X20 (EXT probe: a symlink pin is rejected): guard went RED on 'EXT_RESIDENCE probe pin'"
else
  no "X20 (EXT probe: a symlink pin is rejected): guard went red but NOT via the pin arm. Output: $(<"$OUT")"
fi
rm -f "$TF_REPO/apps/web-platform/infra/x20-pin-link.test.sh"
restore

# X21: `reason` non-str conjunct. Deleting `not isinstance(reason, str)` leaves
# `5.strip()` → AttributeError traceback → red without the anchor → row fails.
expect_ext_probe_red "X21 (EXT probe: a non-string reason is malformed)" \
  "(malformed entry," \
  '{"apps/web-platform/infra/ci-ssh-key.tf": {"terraform_data.root_authorized_keys": {"hosts": ["web-1"], "reason": 5, "pin": "apps/web-platform/infra/luks-monitor-install.test.sh"}}}'

# X22: an unhashable hosts member stays a list through normalization so the
# malformed arm names it -- deleting the `except TypeError: pass` leaves an
# uncaught TypeError → red without the anchor.
expect_ext_probe_red "X22 (EXT probe: an unhashable hosts member is malformed, not a traceback)" \
  "(malformed entry," \
  '{"apps/web-platform/infra/ci-ssh-key.tf": {"terraform_data.root_authorized_keys": {"hosts": [["web-1"]], "reason": "probe", "pin": "apps/web-platform/infra/luks-monitor-install.test.sh"}}}'

# X23: outer-loop iteration -- a phantom member in a SECOND file key only reds
# if hygiene iterates every fpath, not just the first.
expect_ext_probe_red "X23 (EXT probe: hygiene iterates EVERY file entry -- a phantom in file two)" \
  "workspaces-luks.tf:terraform_data.ghost" '
{
  "apps/web-platform/infra/ci-ssh-key.tf": {
    "terraform_data.root_authorized_keys": {"hosts": ["web-1"], "reason": "probe", "pin": "apps/web-platform/infra/luks-monitor-install.test.sh"}
  },
  "apps/web-platform/infra/workspaces-luks.tf": {
    "terraform_data.ghost": {"hosts": [], "reason": "probe", "pin": "apps/web-platform/infra/luks-monitor-install.test.sh", "unclassifiable": true}
  }
}
'

# X24 exercises the resolve()-containment clause: the pin leaf is a REAL file
# reached through a symlinked DIRECTORY component escaping REPO -- leaf
# is_symlink() and is_file() both pass, only the resolve() bound rejects it.
# The escape target lives under PRISTINE_REPO: per-run (no shared-TMPDIR name
# collision), outside REPO (the discrimination the row needs), and inside the
# EXIT trap's cleanup set. It is removed below BEFORE the next restore(), which
# would otherwise copy it into the sandbox of every later row.
cases=$((cases + 1))
restore
ext_probes_run=$((ext_probes_run + 1))
ext_probe_reds=$((ext_probe_reds + 1))
X24_TARGET="$PRISTINE_REPO/x24-target.test.sh"
touch "$X24_TARGET" || { echo "FATAL: X24 setup could not create $X24_TARGET" >&2; exit 2; }
ln -s "$PRISTINE_REPO" "$TF_REPO/apps/web-platform/infra/x24-out" \
  || { echo "FATAL: X24 setup could not create the dir symlink" >&2; exit 2; }
[[ -L "$TF_REPO/apps/web-platform/infra/x24-out" && -f "$X24_TARGET" ]] \
  || { echo "FATAL: X24 setup did not land" >&2; exit 2; }
if SOLEUR_INFRA_DIR="$SANDBOX" SOLEUR_TF_REPO="$TF_REPO" \
   SOLEUR_PARITY_EXT_RESIDENCE_PROBE='{"apps/web-platform/infra/ci-ssh-key.tf": {"terraform_data.root_authorized_keys": {"hosts": ["web-1"], "reason": "probe", "pin": "apps/web-platform/infra/x24-out/x24-target.test.sh"}}}' \
   bash "$GUARD" >"$OUT" 2>&1; then
  no "X24 (EXT probe: a pin resolving through an out-of-repo dir symlink is rejected): guard still PASSED"
elif mutation_scorer_failed_on "$OUT" '\[FAIL\]' "EXT_RESIDENCE probe pin"; then
  ok "X24 (EXT probe: a pin resolving through an out-of-repo dir symlink is rejected): guard went RED on 'EXT_RESIDENCE probe pin'"
else
  no "X24 (EXT probe: a pin resolving through an out-of-repo dir symlink is rejected): guard went red but NOT via the pin arm. Output: $(<"$OUT")"
fi
rm -f "$TF_REPO/apps/web-platform/infra/x24-out" "$X24_TARGET"
restore

# ── Accounting conservation (ADR-193 #3) ────────────────────────────────────────────────
# Ordered BEFORE the five floor checks (ADR-193 #4): mutations + the two per-family probe pairs. A neutered `ok` deflates `pass` while `cases`
# keeps moving, so the floors would ALSO trip and would report "anchors drifted" -- a diagnosis
# that sends the reader to the guard's failure text when the fault is in this battery's own
# accounting. This says "a verdict was discarded" instead.
#
# Reported with printf >&2 + exit 1 DIRECTLY, never through `ok`/`no`. A check that reports by
# calling the verdict helper increments the very counter the trailer's exit status reads, so
# neutering the helper silences the assertion rows AND the check meant to notice the silence:
# the battery prints a clean total and exits 0. The literal `[FATAL] accounting` is load-bearing
# -- guard-vacuity-floor's ARM 10 builds its conservation population by grepping that exact
# string, so different wording is invisible to it (#7588).
if [[ $((pass + fail)) -ne "$cases" ]]; then
  printf '\n[FATAL] accounting: pass+fail (%d) != cases (%d).\n' "$((pass + fail))" "$cases" >&2
  if [[ $((pass + fail)) -lt "$cases" ]]; then
    printf '  An assertion was counted but its verdict was not recorded -- that is what a neutered ok()/no() looks like.\n' >&2
  else
    printf '  A verdict was recorded at a call site with no `cases=$((cases + 1))` before it. This is a harness bug, not a product failure: add the increment at that call site.\n' >&2
  fi
  echo "=== provisioner-parity mutation: $pass passed, $fail failed, $cases cases ===" >&2
  exit 1
fi

# ── Non-vacuity floors on the battery itself (ADR-193 #1) ───────────────────────────────
# All three report with printf >&2 + exit 1 DIRECTLY. They previously called `ok`/`no`, which is
# the ADR-193 defect: a floor whose failure arm routes through the suite's own verdict helper
# cannot witness that helper being neutered -- the assertion rows go quiet AND so does the floor
# meant to notice the quiet. Each carries a DISTINCT message so a failure says WHICH tripped.
FLOOR=98  # floor = census (test-design review): 93 expect_red + M33b + 3 _g2_json_row + G2-C2 = 98 mutations_run. Slack lets rows vanish unflagged; G2-C5/G2-C7/G2-C8 (expect_green) do not increment, G2-C2/C3 DO. Prior derivation: +5 #9151 (M4a,M4b,G2-15..17) +7 review-pass (M2b,M4c..g,G2-18) +1 net #9970 (control-C -> green -1, M4j+M4k +2) +15 #9998 (G2-19..33) +3 #10148 (G2-C6->G2-38 red conversion + G2-39/G2-40; G2-C3 red conversion already counted). Re-derive from the battery log when adding rows.
if (( mutations_run < FLOOR )); then
  printf '\n[FATAL] anti-vacuity floor (mutations): only %d landed, attributed mutation(s) ran, expected >= %d.\n' \
    "$mutations_run" "$FLOOR" >&2
  printf '  Anchors drifted or arms were deleted; the untested invariants are unproven.\n' >&2
  echo "=== provisioner-parity mutation: $pass passed, $fail failed, $cases cases ===" >&2
  exit 1
fi

# The probes are counted separately: a probe row's own bookkeeping is not a
# landed-vs-pristine proof, so folding them into `mutations_run` would weaken
# it. (P4 and X6 DO apply a file mutation first -- but the probe assertion, not
# the mutation, is what the row exists to score.)
#
# RED probes are counted separately AGAIN. The first version floored `probes_run`, which
# `expect_probe_green` also increments -- so three GREEN controls would have satisfied a floor
# whose failure text claims the RED arms ran. A floor that a passing control can satisfy is not
# a floor on the thing it names.
#
# Per-FAMILY floors (review, #10147): a single aggregate bound would let the
# first future slack row mask the silent deletion of a whole family, so each
# probe family carries its own run/red pair.
PROBE_FLOOR=7   # P1-P7 (§5 ALLOWLIST family) = 7 probes_run
PROBE_RED_FLOOR=6  # 6 §5 reds; the GREEN control cannot satisfy it
EXT_PROBE_FLOOR=24   # X1-X24 (EXT_RESIDENCE family) = 24 ext_probes_run
EXT_PROBE_RED_FLOOR=23  # 23 EXT reds; X7's GREEN control cannot satisfy it
if (( probes_run < PROBE_FLOOR )); then
  printf '\n[FATAL] anti-vacuity floor (probes): only %d §5-hygiene probe(s) ran, expected >= %d.\n' \
    "$probes_run" "$PROBE_FLOOR" >&2
  printf '  §5 is unproven: the probe arms were deleted or never reached.\n' >&2
  echo "=== provisioner-parity mutation: $pass passed, $fail failed, $cases cases ===" >&2
  exit 1
fi
if (( probe_reds < PROBE_RED_FLOOR )); then
  printf '\n[FATAL] anti-vacuity floor (probe RED arms): only %d §5 RED-arm probe(s) ran, expected >= %d.\n' \
    "$probe_reds" "$PROBE_RED_FLOOR" >&2
  printf '  The GREEN controls cannot stand in for them; §5 failure arms are unproven.\n' >&2
  echo "=== provisioner-parity mutation: $pass passed, $fail failed, $cases cases ===" >&2
  exit 1
fi
if (( ext_probes_run < EXT_PROBE_FLOOR )); then
  printf '\n[FATAL] anti-vacuity floor (EXT probes): only %d EXT_RESIDENCE probe(s) ran, expected >= %d.\n' \
    "$ext_probes_run" "$EXT_PROBE_FLOOR" >&2
  printf '  The EXT_RESIDENCE hygiene surface is unproven: probe rows were deleted or never reached.\n' >&2
  echo "=== provisioner-parity mutation: $pass passed, $fail failed, $cases cases ===" >&2
  exit 1
fi
if (( ext_probe_reds < EXT_PROBE_RED_FLOOR )); then
  printf '\n[FATAL] anti-vacuity floor (EXT probe RED arms): only %d EXT RESIDENCE RED-arm probe(s) ran, expected >= %d.\n' \
    "$ext_probe_reds" "$EXT_PROBE_RED_FLOOR" >&2
  printf '  The GREEN controls cannot stand in for them; EXT_RESIDENCE failure arms are unproven.\n' >&2
  echo "=== provisioner-parity mutation: $pass passed, $fail failed, $cases cases ===" >&2
  exit 1
fi

echo "=== provisioner-parity mutation: $pass passed, $fail failed ($cases cases) ==="
[[ "$fail" -eq 0 ]]
