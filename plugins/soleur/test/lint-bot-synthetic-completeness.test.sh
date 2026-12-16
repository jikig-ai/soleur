#!/usr/bin/env bash

# Tests for scripts/lint-bot-synthetic-completeness.sh
# Run: bash plugins/soleur/test/lint-bot-synthetic-completeness.test.sh
#
# Round-4 contract (#12885): the lint is a CONTAINMENT scan — inline bot-PR
# creation and inline check-run/status fabrication capability are forbidden
# in workflow shell because they may exist only inside the byte-pinned
# composite action. These fixtures pin the violation classes, the green
# negatives (reads, comments, echo data), the content-pinned exemption
# mechanism, scan-error fail-closed paths, and every lexer-evasion regression
# the round-3 adversarial review seats demonstrated.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./test-helpers.sh
# Owning trap installed BEFORE the helper is sourced: test-helpers.sh composes its
# incident-sandbox cleanup over an existing EXIT trap, whereas a trap installed
# afterwards replaces it and leaks the sandbox on every direct run (#8659). The
# `:-` guard keeps it a no-op if the suite exits before allocating the scratch dir
# (e.g. the git-location tripwire's exit 97 inside the source line itself).
trap '[[ -z "${TMPDIR_BASE:-}" ]] || rm -rf "$TMPDIR_BASE"' EXIT
source "$SCRIPT_DIR/test-helpers.sh"

# Resolve lint script relative to repo root (3 levels up from plugins/soleur/test/)
REPO_ROOT="$SCRIPT_DIR/../../.."
LINT_SCRIPT="$REPO_ROOT/scripts/lint-bot-synthetic-completeness.sh"

echo "=== lint-bot-synthetic-completeness Tests ==="
echo ""

TMPDIR_BASE=$(mktemp -d)

setup_wf_dir() {
  local dir="$TMPDIR_BASE/$1/.github/workflows"
  mkdir -p "$dir"
  echo "$dir"
}

# Run the lint against one generated workflow body. Usage:
#   run_case <name> <workflow-yaml-file> ; captures RC and OUT.
run_case() {
  local wfdir="$1"
  OUT=""
  RC=0
  OUT=$(WORKFLOW_DIR="$wfdir" bash "$LINT_SCRIPT" 2>&1) || RC=$?
}

# Write a workflow wrapping the given run-block body lines.
write_wf() {
  local path="$1" body="$2"
  {
    printf 'name: T\non: schedule\njobs:\n  j:\n    steps:\n      - name: s\n        run: |\n'
    printf '%s\n' "$body" | sed 's/^/          /'
  } > "$path"
}

# --- Group 1: core violation classes ---

# Test (a): inline gh pr create is red
echo "Test (a): inline gh pr create is forbidden"
WF=$(setup_wf_dir "a")
write_wf "$WF/inline-create.yml" 'gh pr create --title test --base main'
run_case "$WF"
assert_eq "1" "$RC" "(a) inline creation exits red"
assert_contains_sanitized "$OUT" "creates PRs inline" "(a) names the creation violation"
echo ""

# Test (b): gh api check-runs POST is red
echo "Test (b): gh api check-runs POST is forbidden"
WF=$(setup_wf_dir "b")
write_wf "$WF/inline-post.yml" 'gh api repos/x/y/check-runs -f name=test -f head_sha=z -f status=completed -f conclusion=success'
run_case "$WF"
assert_eq "1" "$RC" "(b) inline check-runs posting exits red"
assert_contains_sanitized "$OUT" "POSTs check-runs inline" "(b) names the fabrication violation"
echo ""

# Test (c): gh api statuses POST is red
echo "Test (c): gh api statuses POST is forbidden"
WF=$(setup_wf_dir "c")
write_wf "$WF/inline-status.yml" 'gh api repos/x/y/statuses/deadbeef -f state=success -f context=test'
run_case "$WF"
assert_eq "1" "$RC" "(c) inline statuses posting exits red"
assert_contains_sanitized "$OUT" "POSTs commit statuses inline" "(c) names the status violation"
echo ""

# Test (d): gh api /pulls POST is red
echo "Test (d): gh api /pulls POST is forbidden"
WF=$(setup_wf_dir "d")
write_wf "$WF/inline-pulls.yml" 'gh api repos/x/y/pulls -f title=t -f head=h -f base=main'
run_case "$WF"
assert_eq "1" "$RC" "(d) inline /pulls POST exits red"
assert_contains_sanitized "$OUT" "POSTs to the /pulls endpoint inline" "(d) names the pulls violation"
echo ""

# Test (e): curl POST to check-runs is red
echo "Test (e): curl POST to the checks API is forbidden"
WF=$(setup_wf_dir "e")
write_wf "$WF/inline-curl.yml" 'curl -X POST -H "Authorization: bearer $T" https://api.github.com/repos/x/y/check-runs -d @body.json'
run_case "$WF"
assert_eq "1" "$RC" "(e) curl fabrication exits red"
assert_contains_sanitized "$OUT" "via curl inline" "(e) names the curl violation"
echo ""

# --- Group 2: green negatives ---

# Test (f): composite consumer without inline capability is green
echo "Test (f): composite-action consumer is green"
WF=$(setup_wf_dir "f")
cat > "$WF/composite.yml" <<'YAML'
name: T
on: schedule
jobs:
  j:
    steps:
      - uses: ./.github/actions/bot-pr-with-synthetic-checks
        with:
          pr-token: x
YAML
run_case "$WF"
assert_eq "0" "$RC" "(f) composite consumer exits green"
echo ""

# Test (g): GET reads of sensitive endpoints are green
echo "Test (g): GET reads of check-runs/pulls/statuses are green"
WF=$(setup_wf_dir "g")
write_wf "$WF/reads.yml" 'gh api "repos/x/y/check-runs/123/annotations" --jq .x
gh api "repos/x/y/pulls/5/files?per_page=100" --paginate
gh api repos/x/y/commits/abc/check-runs'
run_case "$WF"
assert_eq "0" "$RC" "(g) plain GET reads exit green"
echo ""

# Test (h): explicit -X GET with field params is green
echo "Test (h): -X GET with query-param fields is green"
WF=$(setup_wf_dir "h")
write_wf "$WF/xget.yml" 'gh api -X GET repos/x/y/check-runs -f per_page=100'
run_case "$WF"
assert_eq "0" "$RC" "(h) explicit-GET field reads exit green"
echo ""

# Test (i): POSTing issue comments is green (not a sensitive endpoint)
echo "Test (i): POSTing issue comments is green"
WF=$(setup_wf_dir "i")
write_wf "$WF/comments.yml" 'gh api -X POST "repos/x/y/issues/5/comments" -f body="$B"'
run_case "$WF"
assert_eq "0" "$RC" "(i) comment posting exits green"
echo ""

# Test (j): comments mentioning the tokens are green; echo of the literal
# chain is RED BY DESIGN. Round-5 anywhere-in-segment detection trades this
# false-red away deliberately: shell compound commands (if/while/function
# bodies) place real invocations away from the segment head, and telling a
# quoted echo argument from a live invocation IS the enumeration game the
# containment model exists to avoid. Echoing the literal chain byte-for-byte
# is rare and legitimately suspicious; the cost is documented in the header.
echo "Test (j): comments are green, literal-chain echo reds by design"
WF=$(setup_wf_dir "j")
write_wf "$WF/docdata.yml" '# gh pr create
# gh api repos/x/check-runs -f name=test
echo "creating PRs is contained, see the composite"'
run_case "$WF"
assert_eq "0" "$RC" "(j) comment-only token mentions exit green"
WF2=$(setup_wf_dir "j2")
write_wf "$WF2/echochain.yml" 'echo gh api repos/x/check-runs -f name=test'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF2" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(j2) literal-chain echo fails closed (deliberate over-detection)"
echo ""

# Test (k): prompt-block-only mention is green
echo "Test (k): prompt-block mentions are green"
WF=$(setup_wf_dir "k")
cat > "$WF/prompt.yml" <<'YAML'
name: T
on: schedule
jobs:
  j:
    steps:
      - uses: some/ai-action@v1
        with:
          prompt: |
            Then run gh pr create --title x and gh api repos/x/check-runs -f name=test
YAML
run_case "$WF"
assert_eq "0" "$RC" "(k) prompt-block text exits green"
echo ""

# Test (l): curl GET reads are green
echo "Test (l): curl GET reads are green"
WF=$(setup_wf_dir "l")
write_wf "$WF/curlget.yml" 'curl -H "Authorization: bearer $T" https://api.github.com/repos/x/y/check-runs'
run_case "$WF"
assert_eq "0" "$RC" "(l) curl GET exits green"
echo ""

# --- Group 3: content-pinned exemptions ---

# Test (m): pin-matching file with violations skips green
echo "Test (m): pin-matching exemption skips green"
WF=$(setup_wf_dir "m")
write_wf "$WF/exempt-me.yml" 'gh pr create --title test'
SHA=$(sha256sum "$WF/exempt-me.yml" | cut -d' ' -f1)
run_case "$WF"
# without the pin: red baseline proving the violation is real
assert_eq "1" "$RC" "(m) unpinned file reds first (anti-vacuity)"
OUT=""
RC=0
# env -u GITHUB_ACTIONS: the override is test-only and refused under the CI marker,
# which CI sets ambiently — fixture exercises of the path scrub it (zv7 pins the refusal).
OUT=$(env -u GITHUB_ACTIONS WORKFLOW_DIR="$WF" EXEMPTIONS_OVERRIDE="$SHA  exempt-me.yml  # test pin" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "0" "$RC" "(m) pin-matching file exits green"
assert_contains_sanitized "$OUT" "content-pinned exemption" "(m) skip line names the pin"
echo ""

# Test (n): pin mismatch with violations is red with the drift message
echo "Test (n): pin-mismatched exemption is red with drift diagnostic"
WF=$(setup_wf_dir "n")
write_wf "$WF/drifted.yml" 'gh pr create --title test'
run_case "$WF"
OUT=""
RC=0
OUT=$(env -u GITHUB_ACTIONS WORKFLOW_DIR="$WF" EXEMPTIONS_OVERRIDE="0000000000000000000000000000000000000000000000000000000000000000  drifted.yml  # stale pin" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(n) drifted content exits red"
assert_contains_sanitized "$OUT" "does not transfer to edited content" "(n) drift diagnostic present"
echo ""

# --- Group 4: scan-error fail-closed paths ---

# Test (o): malformed YAML reds, never disappears
echo "Test (o): malformed YAML fails red"
WF=$(setup_wf_dir "o")
printf 'name: T\njobs:\n  j:\n    steps: [unclosed\n' > "$WF/broken.yml"
run_case "$WF"
assert_eq "1" "$RC" "(o) malformed YAML exits red"
assert_contains_sanitized "$OUT" "could not be parsed" "(o) parse failure diagnostic"
echo ""

# Test (p): non-string run scalar fails closed
echo "Test (p): non-string run scalar fails red"
WF=$(setup_wf_dir "p")
printf 'name: T\non: schedule\njobs:\n  j:\n    steps:\n      - run: yes\n' > "$WF/nonstring.yml"
run_case "$WF"
assert_eq "1" "$RC" "(p) YAML 1.1/1.2 scalar-type differential exits red"
assert_contains_sanitized "$OUT" "could not be parsed" "(p) classification failure diagnostic"
echo ""

# Test (q): missing PyYAML exits loud with the PyYAML diagnostic
echo "Test (q): scanner exit 2 surfaces the PyYAML diagnostic"
WF=$(setup_wf_dir "q")
write_wf "$WF/any.yml" 'echo hello'
FAKEBIN="$TMPDIR_BASE/q/bin"
mkdir -p "$FAKEBIN"
cat > "$FAKEBIN/python3" <<'SHIM'
#!/usr/bin/env bash
exit 2
SHIM
chmod +x "$FAKEBIN/python3"
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" PATH="$FAKEBIN:$PATH" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(q) missing PyYAML exits 1 loud"
assert_contains_sanitized "$OUT" "PyYAML is required" "(q) PyYAML diagnostic present"
echo ""

# Test (r): .yaml extension is scanned
echo "Test (r): .yaml extension files are scanned"
WF=$(setup_wf_dir "r")
write_wf "$WF/dotyaml.yaml" 'gh pr create --title test'
run_case "$WF"
assert_eq "1" "$RC" "(r) .yaml discovery exits red"
assert_contains_sanitized "$OUT" "dotyaml.yaml" "(r) names the .yaml file"
echo ""

# --- Group 5: lexer-evasion regression fixtures (all must be red) ---
# Each shape was demonstrated against bash ground truth by the round-3
# adversarial review seats. The positive control in each fixture is real
# shell the runner would execute; a scanner miss here is a proven false-skip.

evasion_case() {
  # usage: evasion_case <id> <description> <body> <expected-violation-message>
  local id="$1" desc="$2" body="$3" msg="$4"
  echo "Test ($id): $desc"
  local wf
  wf=$(setup_wf_dir "$id")
  write_wf "$wf/evasion.yml" "$body"
  run_case "$wf"
  assert_eq "1" "$RC" "($id) exits red"
  assert_contains_sanitized "$OUT" "$msg" "($id) violation classified"
  echo ""
}

evasion_case "t" "redirection interspersed in argv" \
  'gh 2>/dev/null pr create --title test' "creates PRs inline"
evasion_case "u" "dynamic-fd redirection" \
  'gh {fd}>/tmp/x pr create --title test' "creates PRs inline"
evasion_case "v" "ANSI-C NUL truncation reconstructs gh" \
  'gh$'"'"'\0junk'"'"' pr create --title test' "creates PRs inline"
evasion_case "w" "process substitution inner command" \
  'cat <(gh pr create --title test)' "creates PRs inline"
evasion_case "x" "nested bash -c payload" \
  "bash -c 'gh pr create --title test'" "creates PRs inline"
evasion_case "y" "eval single-word payload" \
  "eval 'gh pr create --title test'" "creates PRs inline"
evasion_case "z" "heredoc body fed to bash" \
  'bash <<EOF
gh pr create --title test
EOF' "creates PRs inline"
evasion_case "za" "unquoted heredoc command substitution executes" \
  'cat <<EOF
$(gh pr create --title test)
EOF' "creates PRs inline"
evasion_case "zc" "empty-delimiter heredoc terminates at blank line" \
  "cat <<''

gh pr create --title test" "creates PRs inline"
evasion_case "ze" "quote concatenation reconstructs gh" \
  "g'h' pr create --title test" "creates PRs inline"
evasion_case "zf" "line continuation inside chain" \
  'gh pr\
 create --title test' "creates PRs inline"
evasion_case "zg" "path invocation /usr/bin/gh" \
  '/usr/bin/gh pr create --title test' "creates PRs inline"
evasion_case "zh" "env wrapper transparency" \
  'env gh pr create --title test' "creates PRs inline"
evasion_case "zi" "assignment prefix stripping" \
  'X=1 gh pr create --title test' "creates PRs inline"
evasion_case "zj" "ANSI-C hex escape reconstructs create" \
  'gh pr cr$'"'"'\x65'"'"'ate --title test' "creates PRs inline"

# Test (zk): template expression in command position is a detection wildcard
echo "Test (zk): standalone \${{ }} in command position fails closed"
WF=$(setup_wf_dir "zk")
write_wf "$WF/template.yml" '${{ format('{0}h', 'g') }} pr create --title test' 
run_case "$WF"
assert_eq "1" "$RC" "(zk) template-wildcard chain exits red"
assert_contains_sanitized "$OUT" "creates PRs inline" "(zk) violation classified"
echo ""

# Test (zb): quoted heredoc bodies are inert — negative control
echo "Test (zb): quoted heredoc command substitution is inert (negative control)"
WF=$(setup_wf_dir "zb")
write_wf "$WF/quoted.yml" "cat <<'EOF'
\$(gh pr create --title test)
EOF"
run_case "$WF"
assert_eq "0" "$RC" "(zb) quoted-delimiter body exits green"
echo ""

# --- Group 6: documented residuals pinned as negatives ---
# These shapes evade detection BY DESIGN (documented in the lint header:
# visible-in-review adversarial constructs outside the guardrail threat
# model). Pinning the negative documents the boundary deliberately.

# Test (zl): brace expansion is a documented residual
echo "Test (zl): brace expansion is the documented residual (negative pin)"
WF=$(setup_wf_dir "zl")
write_wf "$WF/brace.yml" 'gh pr {,create} --title test'
run_case "$WF"
assert_eq "0" "$RC" "(zl) brace expansion stays invisible (documented residual)"
echo ""

# Test (zm): multi-word template expansion is a documented residual
echo "Test (zm): multi-word template expansion is the documented residual (negative pin)"
WF=$(setup_wf_dir "zm")
write_wf "$WF/multiword.yml" '${{ format('{0}h pr create', 'g') }} --title test'
run_case "$WF"
assert_eq "0" "$RC" "(zm) multi-word expression expansion stays invisible (documented residual)"
echo ""

# Test (zn): alias amplification budget fails closed
echo "Test (zn): alias amplification fails red"
WF=$(setup_wf_dir "zn")
python3 - "$WF/amplified.yml" <<'PY'
import sys
chunk = "x" * 4000
body = "name: T\non: schedule\njobs:\n  j:\n    steps:\n      - run: &a0 |\n          " + chunk + "\n"
for i in range(1, 601):
    body += "      - run: *a0\n"
open(sys.argv[1], "w").write(body)
PY
run_case "$WF"
assert_eq "1" "$RC" "(zn) amplification over budget exits red"
assert_contains_sanitized "$OUT" "could not be parsed" "(zn) budget diagnostic"
echo ""

# Test (zo): YAML aliases resolve — a violation reachable ONLY through the
# alias must be detected. The anchor deliberately sits on a non-run scalar
# so a scanner that fails to resolve aliases never sees the content.
echo "Test (zo): aliased run scalar is scanned"
WF=$(setup_wf_dir "zo")
cat > "$WF/aliased.yml" <<'YAML'
name: T
on: schedule
jobs:
  j:
    env:
      script: &s |
        gh pr create --title test
    steps:
      - run: *s
YAML
run_case "$WF"
assert_eq "1" "$RC" "(zo) aliased violation exits red"
assert_contains_sanitized "$OUT" "creates PRs inline" "(zo) violation classified through the alias"
echo ""

# Test (zp): graphql mutations are fabrication capability; read-only queries are green
echo "Test (zp): graphql mutation detection"
WF=$(setup_wf_dir "zp")
write_wf "$WF/gqlmut.yml" "gh api graphql -f query='mutation { createCheckRun(input:{}) { clientMutationId } }'"
run_case "$WF"
assert_eq "1" "$RC" "(zp) graphql mutation exits red"
assert_contains_sanitized "$OUT" "graphql mutation" "(zp) violation classified"
WF2=$(setup_wf_dir "zp2")
write_wf "$WF2/gqlread.yml" 'gh api graphql -f query='"'"'{repository(owner:"x"){mergeQueue{entries}}}'"'"
run_case "$WF2"
assert_eq "0" "$RC" "(zp) read-only graphql query exits green"
echo ""

# --- Group 7: branch-coverage fixtures for detection semantics ---

# Test (zq1): template wildcard in NON-command chain positions — the wm()
# matcher must fill pr/create/api positions, not only command position.
echo "Test (zq1): template wildcards in pr/create positions fail closed"
WF=$(setup_wf_dir "zq1")
write_wf "$WF/tw1.yml" 'gh ${{ format('{0}r', 'p') }} create --title test'
run_case "$WF"
assert_eq "1" "$RC" "(zq1) wildcard in pr position exits red"
WF=$(setup_wf_dir "zq1b")
write_wf "$WF/tw2.yml" 'gh pr ${{ format('{0}reate', 'c') }} --title test'
run_case "$WF"
assert_eq "1" "$RC" "(zq1b) wildcard in create position exits red"
echo ""

# Test (zq2): POST-shape determination branches
echo "Test (zq2): POST-shape branches — input/method/glued forms"
WF=$(setup_wf_dir "zq2")
write_wf "$WF/input.yml" 'gh api repos/x/y/check-runs --input body.json'
run_case "$WF"
assert_eq "1" "$RC" "(zq2a) --input implies POST"
WF=$(setup_wf_dir "zq2b")
write_wf "$WF/method.yml" 'gh api --method=POST repos/x/y/check-runs'
run_case "$WF"
assert_eq "1" "$RC" "(zq2b) --method=POST glued form"
WF=$(setup_wf_dir "zq2c")
write_wf "$WF/xpost.yml" 'gh api -XPOST repos/x/y/check-runs'
run_case "$WF"
assert_eq "1" "$RC" "(zq2c) -XPOST glued form"
WF=$(setup_wf_dir "zq2d")
write_wf "$WF/fglued.yml" 'gh api repos/x/y/check-runs -fname=x'
run_case "$WF"
assert_eq "1" "$RC" "(zq2d) -fname glued shorthand implies POST"
echo ""

# Test (zq3): curl surface branches
echo "Test (zq3): curl POST-shape and endpoint branches"
WF=$(setup_wf_dir "zq3")
write_wf "$WF/c1.yml" 'curl --data-raw x https://api.github.com/repos/x/y/check-runs'
run_case "$WF"
assert_eq "1" "$RC" "(zq3a) curl --data-raw implies POST"
WF=$(setup_wf_dir "zq3b")
write_wf "$WF/c2.yml" 'curl -XPOST https://api.github.com/repos/x/y/check-runs'
run_case "$WF"
assert_eq "1" "$RC" "(zq3b) curl glued -XPOST"
WF=$(setup_wf_dir "zq3c")
write_wf "$WF/c3.yml" 'curl -d x https://api.github.com/repos/x/y/statuses/abc'
run_case "$WF"
assert_eq "1" "$RC" "(zq3c) curl statuses endpoint"
WF=$(setup_wf_dir "zq3d")
write_wf "$WF/c4.yml" 'curl -d x https://api.github.com/repos/x/y/pulls'
run_case "$WF"
assert_eq "1" "$RC" "(zq3d) curl pulls endpoint"
echo ""

# Test (zq4): eval multi-word concatenation — shell eval joins argv with spaces
echo "Test (zq4): eval multi-word concatenation"
WF=$(setup_wf_dir "zq4")
write_wf "$WF/ev.yml" 'eval gh pr create --title test'
run_case "$WF"
assert_eq "1" "$RC" "(zq4) eval multi-word exits red"
echo ""

# Test (zq5): wrapper chains strip transparently
echo "Test (zq5): wrapper chains"
WF=$(setup_wf_dir "zq5")
write_wf "$WF/wrap.yml" 'env env gh pr create --title test'
run_case "$WF"
assert_eq "1" "$RC" "(zq5) double-wrapper chain exits red"
echo ""

# Test (zq6): heredoc backward attribution — a command FOLLOWS the heredoc,
# so forward-attribution mutants are discriminated.
echo "Test (zq6): heredoc backward attribution"
WF=$(setup_wf_dir "zq6")
write_wf "$WF/attr.yml" 'bash <<EOF
gh pr create --title test
EOF
echo next'
run_case "$WF"
assert_eq "1" "$RC" "(zq6) backward attribution exits red"
echo ""

# Test (zq7): <<- tab-stripped heredoc terminator
echo "Test (zq7): <<- tab stripping"
WF=$(setup_wf_dir "zq7")
printf 'name: T\non: schedule\njobs:\n  j:\n    steps:\n      - run: |\n' > "$WF/tabs.yml"
printf "          cat <<-EOF\n          \tdata\n          \tEOF\n          gh pr create --title test\n" >> "$WF/tabs.yml"
run_case "$WF"
assert_eq "1" "$RC" "(zq7) tab-stripped delimiter terminates, following command red"
echo ""

# Test (zq8): duplicate exemption basenames are a loud config error
echo "Test (zq8): duplicate exemption entries fail loud"
WF=$(setup_wf_dir "zq8")
write_wf "$WF/x.yml" 'echo hello'
OUT=""
RC=0
OUT=$(env -u GITHUB_ACTIONS WORKFLOW_DIR="$WF" EXEMPTIONS_OVERRIDE="$(printf 'aaa  x.yml\nbbb  x.yml\n')" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zq8) duplicate table entries exit 1"
assert_contains_sanitized "$OUT" "duplicate basename" "(zq8) config-error diagnostic present"
echo ""

# Tests (zr1)-(zr16): round-5 security-seat regression pins — compound commands,
# substitution execution, flag placement, graphql closure, curl forms. Each pins
# a shape the round-4 security review demonstrated scanning clean.
echo "Test (zr): round-5 evasion-shape regression pins"
WF=$(setup_wf_dir "zr1")
write_wf "$WF/t.yml" 'if gh pr create --title x --body y; then echo created; fi'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zr1) compound-if fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zr2")
write_wf "$WF/t.yml" 'f() { gh pr create --title x --body y; }
f'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zr2) function-body fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zr3")
write_wf "$WF/t.yml" 'bash -lc '\''gh pr create --title x --body y'\'''
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zr3) bash-flag-cluster fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zr4")
write_wf "$WF/t.yml" 'x=`gh pr create --title x --body y`
echo done'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zr4) backtick-substitution fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zr5")
write_wf "$WF/t.yml" 'x=$(gh pr create --title x --body y)
echo done'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zr5) dollar-paren-substitution fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zr6")
write_wf "$WF/t.yml" 'gh --repo o/r pr create --title x --body y'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zr6) global-flag-before-subcommand fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zr7")
write_wf "$WF/t.yml" 'gh pr --repo o/r create --title x --body y'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zr7) flag-between-subcommands fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zr8")
write_wf "$WF/t.yml" 'gh api graphql --input body.json'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zr8) graphql-input-file fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zr9")
write_wf "$WF/t.yml" 'gh api graphql -f owner=x'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zr9) graphql-missing-query fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zr10")
write_wf "$WF/t.yml" 'curl --json '\''{}'\'' https://api.github.com/repos/o/r/check-runs'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zr10) curl-json-flag fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zr11")
write_wf "$WF/t.yml" 'curl -d{} https://api.github.com/repos/o/r/check-runs'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zr11) curl-glued-data fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zr12")
write_wf "$WF/t.yml" 'curl -d x https://API.GITHUB.COM/repos/o/r/check-runs'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zr12) curl-case-insensitive-host fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zr13")
write_wf "$WF/t.yml" 'while gh pr create --title x --body y; do echo x; done'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zr13) compound-while fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zr14")
write_wf "$WF/t.yml" '/usr/bin/env gh pr create --title x --body y'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zr14) env-path-wrapper fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zr15")
write_wf "$WF/t.yml" 'gh api graphql -f query='"'"'
  query($owner:String!) {
    repository(owner:$owner) { name }
  }'"'"''
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "0" "$RC" "(zr15) static read-only graphql query stays green"
rm -rf "$WF"
WF=$(setup_wf_dir "zr16")
write_wf "$WF/t.yml" 'gh api graphql -f query='"'"'{ viewer { login } }'"'"''
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "0" "$RC" "(zr16) brace-prefixed read-only graphql query stays green"
rm -rf "$WF"

# Tests (zs1)-(zs20): round-5 correctness-seat regression pins — graphql closure,
# control-flow command positions, curl/gh option-parser forms, dotfile discovery,
# endpoint wildcards, depth-exhaustion, false-positive controls.
echo "Test (zs): round-5 correctness-seat regression pins"
WF=$(setup_wf_dir "zs1")
write_wf "$WF/t.yml" 'curl -d '\''{"query":"mutation { x }"}'\'' https://api.github.com/graphql'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs1) curl-graphql-post"
rm -rf "$WF"
WF=$(setup_wf_dir "zs2")
write_wf "$WF/t.yml" 'gh api graphql --input=body.json'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs2) graphql-input-eq-file"
rm -rf "$WF"
WF=$(setup_wf_dir "zs3")
write_wf "$WF/t.yml" 'for x in 1; do gh pr create --title test; done'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs3) for-loop command position"
rm -rf "$WF"
WF=$(setup_wf_dir "zs4")
write_wf "$WF/t.yml" 'until gh pr create --title test; do break; done'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs4) until-loop command position"
rm -rf "$WF"
WF=$(setup_wf_dir "zs5")
write_wf "$WF/t.yml" '! gh pr create --title test'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs5) bang-prefixed command"
rm -rf "$WF"
WF=$(setup_wf_dir "zs6")
write_wf "$WF/t.yml" 'coproc gh pr create --title test'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs6) coproc command position"
rm -rf "$WF"
WF=$(setup_wf_dir "zs7")
write_wf "$WF/t.yml" '{ gh pr create --title test; }'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs7) brace-group command position"
rm -rf "$WF"
WF=$(setup_wf_dir "zs8")
write_wf "$WF/t.yml" 'curl -d@body.json https://api.github.com/repos/x/y/check-runs'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs8) curl glued data-at-file"
rm -rf "$WF"
WF=$(setup_wf_dir "zs9")
write_wf "$WF/t.yml" 'curl -sd x https://api.github.com/repos/x/y/check-runs'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs9) curl boolean-clustered data flag"
rm -rf "$WF"
WF=$(setup_wf_dir "zs10")
write_wf "$WF/t.yml" 'curl --request=POST https://api.github.com/repos/x/y/check-runs'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs10) curl --request=POST equals form"
rm -rf "$WF"
WF=$(setup_wf_dir "zs11")
write_wf "$WF/t.yml" 'curl -d x HTTPS://API.GITHUB.COM/repos/x/y/check-runs'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs11) curl uppercase host"
rm -rf "$WF"
WF=$(setup_wf_dir "zs12")
write_wf "$WF/t.yml" 'curl -d x https://api.github.com/repos/x/y/pulls?per_page=1'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs12) curl query-string pulls endpoint"
rm -rf "$WF"
WF=$(setup_wf_dir "zs13")
write_wf "$WF/t.yml" 'gh api repos/x/y/check-runs --input=/dev/null'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs13) gh --input= equals form"
rm -rf "$WF"
WF=$(setup_wf_dir "zs14")
write_wf "$WF/t.yml" 'gh api -X=POST repos/x/y/check-runs'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs14) gh -X=POST equals form"
rm -rf "$WF"
WF=$(setup_wf_dir "zs15")
write_wf "$WF/t.yml" 'gh api -ifname=x repos/x/y/check-runs'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs15) gh boolean-clustered field flag"
rm -rf "$WF"
WF=$(setup_wf_dir "zs16")
write_wf "$WF/t.yml" 'gh api repos/x/y/pulls?per_page=1 -F title=x'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs16) gh query-string pulls endpoint"
rm -rf "$WF"
WF=$(setup_wf_dir "zs17")
write_wf "$WF/.hidden.yml" 'gh pr create --title test'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zs17) dotfile workflow scanned and fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zs18")
write_wf "$WF/t.yml" 'gh api repos/x/y/issues/5/comments -f body="see check-runs for details"'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "0" "$RC" "(zs18) endpoint mention inside a field value stays green"
rm -rf "$WF"
WF=$(setup_wf_dir "zs19")
write_wf "$WF/t.yml" 'curl -d "see https://api.github.com/repos/x/y/check-runs" https://api.github.com/repos/x/y/issues/5/comments'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "0" "$RC" "(zs19) endpoint mention inside curl data stays green"
rm -rf "$WF"
if grep -q "recursion-budget-exhausted" "$LINT_SCRIPT"; then PASS=$((PASS + 1)); echo "  PASS: (zs20) recursion-budget exhaustion fails closed loud"; else FAIL=$((FAIL + 1)); echo "  FAIL: (zs20) recursion-budget exhaustion path missing"; fi

# Tests (zt1)-(zt4): round-5 test-design-seat mutation survivors — each pins a
# mutant that survived the suite green (curl --url collection, graphql
# static-provability, behavioral depth exhaustion).
echo "Test (zt): round-5 mutation-survivor pins"
WF=$(setup_wf_dir "zt1")
write_wf "$WF/t.yml" 'curl -d x --url https://api.github.com/repos/x/y/check-runs'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zt1) curl --url space form fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zt2")
write_wf "$WF/t.yml" 'curl -d x --url=https://api.github.com/repos/x/y/check-runs'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zt2) curl --url= equals form fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zt3")
write_wf "$WF/t.yml" 'gh api graphql -f query="$QUERY"'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zt3) non-static graphql query value fails opaque"
assert_contains_sanitized "$OUT" "graphql" "(zt3) graphql diagnostic present"
rm -rf "$WF"
WF=$(setup_wf_dir "zt4")
write_wf "$WF/t.yml" 'eval eval eval eval eval '"'"'echo hello'"'"''
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zt4) benign deep nesting fails closed on the recursion budget"
assert_contains_sanitized "$OUT" "recursion budget" "(zt4) exhaustion diagnostic present"
rm -rf "$WF"

# Tests (zu1)-(zu11): round-5 correctness-seat regression pins — gh/curl option
# arity completeness, substitution extraction shell-correctness, trap scanning,
# curl globbing fail-closed, wildcard consistency.
echo "Test (zu): round-5 correctness-seat regression pins"
WF=$(setup_wf_dir "zu1")
write_wf "$WF/t.yml" 'gh api -p x repos/x/y/check-runs -f a=b'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zu1) gh -p/--preview value no longer swallows the endpoint"
rm -rf "$WF"
WF=$(setup_wf_dir "zu2")
write_wf "$WF/t.yml" 'gh api -t '\''{{.}}'\'' repos/x/y/check-runs -f a=b'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zu2) gh -t/--template value no longer swallows the endpoint"
rm -rf "$WF"
WF=$(setup_wf_dir "zu3")
write_wf "$WF/t.yml" 'gh api -p -f graphql -f query='\''mutation { createCheckRun(input:{}) { clientMutationId } }'\'''
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zu3) gh -p consuming an -f value cannot hide the graphql endpoint"
rm -rf "$WF"
WF=$(setup_wf_dir "zu4")
write_wf "$WF/t.yml" 'x="lit'\'' $(gh pr create --title x) end"'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zu4) apostrophe inside double quotes does not mask substitution scanning"
rm -rf "$WF"
WF=$(setup_wf_dir "zu5")
write_wf "$WF/t.yml" 'x="$(echo '\'')'\'' ; gh pr create --title x)"'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zu5) quoted close-paren does not truncate the substitution span"
rm -rf "$WF"
WF=$(setup_wf_dir "zu6")
write_wf "$WF/t.yml" 'curl --cookie-jar -d https://api.github.com/repos/x/y/check-runs -d x'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zu6) curl --cookie-jar arity cannot hide the positional endpoint"
rm -rf "$WF"
WF=$(setup_wf_dir "zu7")
write_wf "$WF/t.yml" 'trap '\''gh pr create --title x'\'' EXIT'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zu7) trap payload is scanned recursively"
rm -rf "$WF"
WF=$(setup_wf_dir "zu8")
write_wf "$WF/t.yml" 'curl -d x https://api.github.com/repos/x/y/check-run[s-s]'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zu8) curl URL globbing fails closed"
rm -rf "$WF"
WF=$(setup_wf_dir "zu9")
write_wf "$WF/t.yml" 'curl -sg -d x https://api.github.com/repos/x/y/issues'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "0" "$RC" "(zu9) globoff + non-sensitive endpoint stays green"
rm -rf "$WF"
WF=$(setup_wf_dir "zu10")
write_wf "$WF/t.yml" 'curl -d x --user-agent -g https://api.github.com/repos/x/y/check-run[s-s]'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zu10) -g in a flag VALUE does not disarm globbing fail-closed"
rm -rf "$WF"

# Tests (zv1)-(zv7): round-5 security-seat regression pins — nested-shell option
# arity, absolute gh api URL normalization, CI override refusal.
echo "Test (zv): round-5 security-seat regression pins"
WF=$(setup_wf_dir "zv1")
write_wf "$WF/t.yml" 'bash -o posix -c '\''gh pr create --title x'\'''
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zv1) bash -o posix cannot hide a -c payload"
rm -rf "$WF"
WF=$(setup_wf_dir "zv2")
write_wf "$WF/t.yml" 'bash --init-file /dev/null -c '\''gh pr create --title x'\'''
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zv2) bash --init-file cannot hide a -c payload"
rm -rf "$WF"
WF=$(setup_wf_dir "zv3")
write_wf "$WF/t.yml" 'gh api https://api.github.com/graphql -f query='\''mutation { createCheckRun(input:{}) { clientMutationId } }'\'''
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zv3) absolute graphql URL hits the same operation gate"
rm -rf "$WF"
WF=$(setup_wf_dir "zv4")
write_wf "$WF/t.yml" 'gh api https://api.github.com/repos/x/y/check-runs -f a=b'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zv4) absolute REST URL normalizes to the sensitive route"
rm -rf "$WF"
WF=$(setup_wf_dir "zv5")
write_wf "$WF/t.yml" 'bash -c '\''echo hello'\'''
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "0" "$RC" "(zv5) plain bash -c with benign payload stays green"
rm -rf "$WF"
WF=$(setup_wf_dir "zv6")
write_wf "$WF/t.yml" 'bash script.sh arg1'
OUT=""
RC=0
OUT=$(WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "0" "$RC" "(zv6) bash script-file invocation stays green"
rm -rf "$WF"
WF=$(setup_wf_dir "zv7")
write_wf "$WF/t.yml" 'echo hello'
OUT=""
RC=0
OUT=$(GITHUB_ACTIONS=true EXEMPTIONS_OVERRIDE=xx WORKFLOW_DIR="$WF" bash "$LINT_SCRIPT" 2>&1) || RC=$?
assert_eq "1" "$RC" "(zv7) EXEMPTIONS_OVERRIDE refused in CI"
rm -rf "$WF"

print_results 148
