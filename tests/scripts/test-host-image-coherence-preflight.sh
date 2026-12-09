#!/usr/bin/env bash
# Tests for apps/web-platform/infra/scripts/host-image-coherence-preflight.sh — the
# LOAD-BEARING coherence preflight (AC10b, spec-flow P1-2/P1-4). Drives the script
# through its test seams (HOST_SCRIPTS_SEED_DIR + HOST_SCRIPTS_WANT_HASH) so a
# mismatching-digest scenario asserts a non-zero exit WITHOUT any prod write /
# docker / network. Synthesized fixtures only (cq-test-fixtures-synthesized-only).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PREFLIGHT="$REPO_ROOT/apps/web-platform/infra/scripts/host-image-coherence-preflight.sh"
pass=0; fail=0
VALID_DIGEST="sha256:$(printf 'a%.0s' {1..64})"
VALID_PINNED="ghcr.io/jikig-ai/soleur-web-platform@${VALID_DIGEST}"

_report() {
  local label="$1" status="$2" detail="${3:-}"
  if [[ "$status" == "ok" ]]; then
    pass=$((pass + 1)); echo "[ok] $label"
  else
    fail=$((fail + 1)); echo "[FAIL] $label $detail" >&2
  fi
}

if [[ ! -f "$PREFLIGHT" ]]; then
  echo "ERROR: $PREFLIGHT does not exist — RED phase expected this." >&2
  exit 1
fi

# A synthesized "baked host-scripts" seed dir + its BOOT-IDENTICAL recomputed hash
# (same pipeline as the `GOT=$(cd "$SEED"` line in cloud-init.yml and the script
# under test).
make_seed() {
  local d; d="$(mktemp -d)"
  printf 'ci-deploy stub\n' > "$d/ci-deploy.sh"
  printf 'bootstrap stub\n' > "$d/soleur-host-bootstrap.sh"
  printf 'hooks tmpl stub\n' > "$d/hooks.json.tmpl"
  echo "$d"
}
seed_hash() {
  ( cd "$1" && find . -type f -exec sha256sum {} + | awk '{print $1}' | LC_ALL=C sort | tr -d '\n' | sha256sum | awk '{print $1}' )
}

# Every scratch dir is created HERE, under the cleanup trap that is armed before the first mktemp,
# so an abort anywhere below (set -euo pipefail) leaks nothing.
SEED="" STUB_DIR="" EMPTY_INFRA="" EMPTY_SEED="" DOCKER_STUB_DIR="" DOCKER_TMP="" COH_STUB_DIR="" COH_TMP=""
trap 'rm -rf "$SEED" "$STUB_DIR" "$EMPTY_INFRA" "$EMPTY_SEED" "$DOCKER_STUB_DIR" "$DOCKER_TMP" "$COH_STUB_DIR" "$COH_TMP"' EXIT
SEED="$(make_seed)"
STUB_DIR="$(mktemp -d)"
EMPTY_INFRA="$(mktemp -d)"
EMPTY_SEED="$(mktemp -d)"
DOCKER_STUB_DIR="$(mktemp -d)"
DOCKER_TMP="$(mktemp -d)"
COH_STUB_DIR="$(mktemp -d)"
COH_TMP="$(mktemp -d)"
MATCH_HASH="$(seed_hash "$SEED")"
# A different-but-well-formed 64-hex hash (drift/mismatch).
MISMATCH_HASH="$(printf 'deadbeef%.0s' {1..8})"
# T8 fixtures: an empty INFRA_DIR and a strict stub `terraform`. The stub is a child
# process, so the hash and log paths are baked into its body here; it logs argv, stdin
# and $PWD, and exits 64 unless asked exactly `console -input=false` for
# local.host_scripts_content_hash.
{
  printf '#!/usr/bin/env bash\n'
  printf 'HASH=%q\nLOG_DIR=%q\n' "$MATCH_HASH" "$STUB_DIR"
  cat <<'STUB'
printf '%s\n' "$*" > "$LOG_DIR/argv.log"
in="$(cat)"
printf '%s\n' "$in" > "$LOG_DIR/stdin.log"
printf '%s' "$PWD" > "$LOG_DIR/pwd.log"
[[ "$#" -eq 2 && "$1" == "console" && "$2" == "-input=false" ]] || exit 64
[[ "$in" == "local.host_scripts_content_hash" ]] || exit 64
printf '"%s"\n' "$HASH"
STUB
} > "$STUB_DIR/terraform"
chmod +x "$STUB_DIR/terraform"

# T1: coherent digest (WANT == recomputed GOT) → exit 0.
t_coherent_passes() {
  if PINNED="$VALID_PINNED" HOST_SCRIPTS_SEED_DIR="$SEED" HOST_SCRIPTS_WANT_HASH="$MATCH_HASH" \
      bash "$PREFLIGHT" >/dev/null 2>&1; then
    _report "T1 coherent digest (GOT==WANT) exits 0" ok
  else
    _report "T1 coherent digest (GOT==WANT) exits 0" fail "expected exit 0"
  fi
}

# T2 (core AC10b): mismatching applied hash → non-zero exit BEFORE any -replace.
# Assert the DISCRIMINATING reason (COHERENCE MISMATCH), not just rc≠0 — otherwise
# the test stays green if the script exits non-zero for an unrelated reason (e.g.
# format-validation firing first), masking a regression in the load-bearing check.
t_mismatch_aborts() {
  local rc=0 err
  err=$(PINNED="$VALID_PINNED" HOST_SCRIPTS_SEED_DIR="$SEED" HOST_SCRIPTS_WANT_HASH="$MISMATCH_HASH" \
    bash "$PREFLIGHT" 2>&1 >/dev/null) || rc=$?
  # The refusal carries its own provenance (review AN-8): an annotation reader never sees the log lines.
  if [[ "$rc" -ne 0 && "$err" == *"COHERENCE MISMATCH"* \
        && "$err" == *"(WANT from environment (HOST_SCRIPTS_WANT_HASH); GOT from TEST SEAM HOST_SCRIPTS_SEED_DIR)"* ]]; then
    _report "T2 hash mismatch aborts on COHERENCE MISMATCH (the durable :latest fix, pre-destruction)" ok
  else
    _report "T2 hash mismatch aborts on COHERENCE MISMATCH" fail "rc=$rc err='$err'"
  fi
}

# T3: malformed PINNED (a bare tag, no @digest) → non-zero, on the digest-shape reason.
t_bare_tag_aborts() {
  local rc=0 err
  err=$(PINNED="ghcr.io/jikig-ai/soleur-web-platform:latest" HOST_SCRIPTS_SEED_DIR="$SEED" \
    HOST_SCRIPTS_WANT_HASH="$MATCH_HASH" bash "$PREFLIGHT" 2>&1 >/dev/null) || rc=$?
  if [[ "$rc" -ne 0 && "$err" == *"immutable digest ref"* ]]; then
    _report "T3 bare tag (no @sha256 digest) aborts on 'immutable digest ref'" ok
  else
    _report "T3 bare tag aborts on 'immutable digest ref'" fail "rc=$rc err='$err'"
  fi
}

# T4: malformed digest hex (not 64 hex) → non-zero, on the hex-shape reason.
t_bad_digest_hex_aborts() {
  local rc=0 err
  err=$(PINNED="ghcr.io/jikig-ai/soleur-web-platform@sha256:notahex" HOST_SCRIPTS_SEED_DIR="$SEED" \
    HOST_SCRIPTS_WANT_HASH="$MATCH_HASH" bash "$PREFLIGHT" 2>&1 >/dev/null) || rc=$?
  if [[ "$rc" -ne 0 && "$err" == *"refusing to proceed"* ]]; then
    _report "T4 malformed digest hex aborts on 'refusing to proceed'" ok
  else
    _report "T4 malformed digest hex aborts on 'refusing to proceed'" fail "rc=$rc err='$err'"
  fi
}

# T5: malformed WANT hash (terraform-console-failure shape) → non-zero, on the WANT reason.
t_bad_want_aborts() {
  local rc=0 err
  err=$(PINNED="$VALID_PINNED" HOST_SCRIPTS_SEED_DIR="$SEED" HOST_SCRIPTS_WANT_HASH="not-a-hash" \
    bash "$PREFLIGHT" 2>&1 >/dev/null) || rc=$?
  if [[ "$rc" -ne 0 && "$err" == *"applied hash WANT"* ]]; then
    _report "T5 malformed applied-hash WANT aborts on 'applied hash WANT'" ok
  else
    _report "T5 malformed applied-hash WANT aborts on 'applied hash WANT'" fail "rc=$rc err='$err'"
  fi
}

# T5b (review F2): a WANT carrying a newline must not inject a second workflow command. The runner
# reads `::error::` only at a line start, so a raw value printed inside the refusal would emit the
# text after its newline as an annotation of its own. The refusal prints the value through %q and
# names the WANT source.
t_newline_want_no_injection() {
  local rc=0 err n
  err=$(PINNED="$VALID_PINNED" HOST_SCRIPTS_SEED_DIR="$SEED" \
    HOST_SCRIPTS_WANT_HASH=$'deadbeef\n::error::injected annotation' bash "$PREFLIGHT" 2>&1 >/dev/null) || rc=$?
  n="$(grep -c '^::error::' <<<"$err" || true)"
  if [[ "$rc" -ne 0 && "$n" -eq 1 ]] && grep -qF "applied hash WANT=" <<<"$err" \
     && grep -qF "(WANT from environment (HOST_SCRIPTS_WANT_HASH))" <<<"$err" \
     && ! grep -q '^::error::injected' <<<"$err"; then
    _report "T5b a newline in WANT emits exactly one annotation line and names the WANT source" ok
  else
    _report "T5b a newline in WANT emits exactly one annotation line and names the WANT source" fail \
      "rc=$rc annotation-lines=$n err='$err'"
  fi
}

# T5c (escalated review E-1/E2): a newline in the REPO part of PINNED (only the digest after the last `@` is
# validated) must not forge a workflow command on stdout, which the runner parses too. The docker path prints the
# GOT source line, then a stub docker refuses `create`; stdout and stderr are merged, and the only `::` line allowed
# is the script's own %q'd refusal.
t_newline_pinned_no_injection() {
  local rc=0 out forged
  mkdir -p "$DOCKER_STUB_DIR/fail"
  printf '#!/usr/bin/env bash\nexit 64\n' > "$DOCKER_STUB_DIR/fail/docker"
  chmod +x "$DOCKER_STUB_DIR/fail/docker"
  out=$(env -u HOST_SCRIPTS_SEED_DIR PATH="$DOCKER_STUB_DIR/fail:$PATH" TMPDIR="$DOCKER_STUB_DIR/fail" \
    PINNED=$'ghcr.io/x\n::warning::forged@'"$VALID_DIGEST" HOST_SCRIPTS_WANT_HASH="$MATCH_HASH" bash "$PREFLIGHT" 2>&1) || rc=$?
  forged="$(grep '^::' <<<"$out" | grep -v '^::error::host-image-coherence-preflight: ' || true)"
  if [[ "$rc" -ne 0 && -z "$forged" ]] && grep -qF "GOT source: docker image \$'ghcr.io/x\\n::warning::forged@${VALID_DIGEST}'" <<<"$out" \
     && grep -q '^::error::host-image-coherence-preflight: docker create from ' <<<"$out"; then
    _report "T5c a newline in PINNED's repo part forges no workflow command on stdout or stderr" ok
  else
    _report "T5c a newline in PINNED's repo part forges no workflow command on stdout or stderr" fail "rc=$rc forged='$forged' out='$out'"
  fi
}

# T6: missing PINNED → non-zero (required input), on the ':?' required-var reason.
t_missing_pinned_aborts() {
  local rc=0 err
  err=$(HOST_SCRIPTS_SEED_DIR="$SEED" HOST_SCRIPTS_WANT_HASH="$MATCH_HASH" \
    bash "$PREFLIGHT" 2>&1 >/dev/null) || rc=$?
  if [[ "$rc" -ne 0 && "$err" == *"is required"* ]]; then
    _report "T6 missing PINNED aborts on 'is required'" ok
  else
    _report "T6 missing PINNED aborts on 'is required'" fail "rc=$rc err='$err'"
  fi
}

# T7: every image boots against the tree hash. Line-exact, not substring (review of #13708).
#  - server.tf: user_data renders cloud-init.yml through one fixed templatefile() call, one of
#    whose arguments (the pinned one, not the only one) is exactly
#    `host_scripts_content_hash = local.host_scripts_content_hash`; the local
#    is exactly the three-line tree hash; the file list it hashes is string literals only; no
#    image-keyed exception identifiers remain.
#  - cloud-init.yml (cloud_init_failures, read the way templatefile(), YAML and sh read it): lines
#    split on a newline only, with no other line separator, odd whitespace or control character;
#    every template token in the file is a form of a closed subset (bare `${name}`, `%{ if name ~}`
#    / `%{ else ~}` / `%{ endif ~}` alone on a line, the `$${` / `%%{` escapes); the extraction
#    block holds no directive, uses only server.tf templatefile() args (BLOCK_VAR_COUNT distinct),
#    and sits at directive depth 0; `STAGE=verify`,
#    the boot-identical recompute and the compare are three adjacent lines between BEGIN and END;
#    the file rendered with every `if` true and with every `if` false parses as YAML with exactly
#    one top-level runcmd item running those three lines; `SEED=` and `GOT=` each appear on one
#    code line; HOST_SCRIPTS_HASH is touched by its assignment and the compare only. A self-test
#    runs render() on a probe and the whole check on known-bad edits of the real file.
#    Line 1 is exactly `#cloud-config`, so cloud-init does not run Jinja (a fourth reader) first.
#  - server.tf: no `/*` on a code line, strings included, or on a `#` line holding `${` / `%{`;
#    the user_data expression is the pinned opening line, one-line attributes in a checked subset
#    (one item per line under a bare-identifier key, no `\`, no `<<`, no comment, no bracket in a
#    string but `${name.attr}`, balanced code brackets), then `}))`; `user_data =` appears on one
#    code line only.
# Contract limits (not guarded here; another .tf rendering cloud-init.yml or defining the hash
# local is T17's): the values server.tf passes for the block's other template variables; if-valuations
# other than all-true and all-false; shell that rebinds SEED or GOT other than by `NAME=` (`read`,
# `for`, `printf -v`); shell control flow (`if false; then` ... `fi`, an early `exit 0`) around
# the verify lines, inside the block or wrapped around it from outside (the block's own shell has
# loops and ifs, so this is not a closed list a line pin can state); and server.tf HCL semantics
# beyond these line pins (which resource and for_each hold user_data, `lifecycle` ignore_changes,
# a construct Terraform accepts that the subset above does not model). server.tf is read line by
# line, not as HCL; the `terraform plan` in apply-web-platform-infra.yml is its HCL judge.
# Tracked in #13829.
t_boot_hash_is_tree_hash() {
  local detail rc=0
  detail=$(python3 -I - "$REPO_ROOT" 2>&1 <<'PY'
import re
import sys
from pathlib import Path

import yaml

root = Path(sys.argv[1])
failures = []

def check(name, condition):
    if not condition:
        failures.append(name)

# Instrument self-test: check() must record a failure, or every verdict below is vacuous.
check("self-test", False)
if failures != ["self-test"]:
    print("instrument self-test: check() did not record a failure")
    sys.exit(2)
failures.clear()

def code_lines(path):
    # Split on "\n" only, the one line break /bin/sh, YAML's block scalar and this test agree on.
    # Python's splitlines() also breaks on \r, \x0b, \x0c, \x1c-\x1e, \x85, \u2028 and \u2029; a
    # separator like that inside a `#` comment line would show this test the verify lines while sh
    # reads them as one comment. So refuse every whitespace character other than space, tab and
    # newline, and every other control character, anywhere in the file (comments included).
    # newline="": read_text() would turn \r\n into \n and hide a CR that sh reads.
    text = (root / path).open(encoding="utf-8", newline="").read()
    odd = sorted({f"U+{ord(c):04X}" for c in text
                  if (c.isspace() and c not in " \t\n") or (ord(c) < 0x20 and c not in "\t\n") or ord(c) == 0x7F})
    check(f"{path}: no line separator, odd whitespace or control character (found {odd})", not odd)
    return [l.strip() for l in text.split("\n")]

def is_comment(line):
    return line.startswith("#") or line.startswith("//")

def exact(lines, want):
    return [i for i, l in enumerate(lines) if l == want]

server = code_lines("apps/web-platform/infra/server.tf")
# Any `/*` on a code line, strings included: a string-aware cut is beaten by `${"#"}` inside a
# string hiding a real `/*` after it (verification of #13708). A `/*` in a string reds here; that
# false red is the accepted cost. A `#` / `//` line is exempt only when it holds no `${` / `%{`:
# inside a heredoc such a line is template text, and `# ${"" /*` opens a real block comment. Inside
# an open interpolation a `#` / `//` line is a line comment, so its `/*` is inert.
slash_star = [i + 1 for i, l in enumerate(server)
              if "/*" in l and (not is_comment(l) or "${" in l or "%{" in l)]
check(f"server.tf: no `/*` on a code line or on a `#` line holding `${{` / `%{{`, strings included "
      f"(a commented-out definition would satisfy the pins; in a string, write the glob without "
      f"the two characters adjacent): lines {slash_star}", not slash_star)
code = [l for l in server if not is_comment(l)]
check("templatefile arg is exactly `host_scripts_content_hash = local.host_scripts_content_hash`",
      len([l for l in code if re.fullmatch(r"host_scripts_content_hash\s*=\s*local\.host_scripts_content_hash", l)]) == 1)
check("host_scripts_content_hash appears on exactly 2 code lines (definition + templatefile arg)",
      len([l for l in code if "host_scripts_content_hash" in l]) == 2)
d = exact(server, 'host_scripts_content_hash = sha256(join("", sort([')
check("tree-hash definition is the exact three-line form",
      len(d) == 1 and server[d[0] + 1:d[0] + 3] == [
          'for f in local.host_script_files : filesha256("${path.module}/${f}")', '])))'])
check("user_data renders cloud-init.yml through the one fixed templatefile() call",
      len(exact(server, 'user_data = base64gzip(templatefile("${path.module}/cloud-init.yml", {')) == 1
      and len([l for l in code if "templatefile(" in l and "cloud-init.yml" in l]) == 1)
# The whole expression, not only its opening line: a rewritten tail (`}) == "" ? "" : "<other>")`)
# or an args line that closes the call and opens another (`x = 1 })) == "" ? "" :
# base64gzip(templatefile("other.yml", {`) replaces user_data with every other pin intact. So the
# args are one-line `name = expr` attributes in a subset this check reads exactly: no `\` and no
# `<<` (an escaped quote shifts the string split; a heredoc body can hold a fake `}))`), and no
# bracket inside a string except a plain `${name.attr}` interpolation (`"{(("` would pre-pay the
# `}))` a splice needs). Outside strings, (), {} and [] balance with no prefix closing more than
# it opened, so closing the map, which takes a `}` first, goes below zero. The first other code
# line is exactly `}))`, and server.tf assigns `user_data` on that one line only (a decoy block
# holding the pinned expression would otherwise leave the real host's user_data free).
SIMPLE_INTERP = re.compile(r"\$\{[A-Za-z_][A-Za-z0-9_.]*\}")
def arg_line_ok(line):
    if "\\" in line or "<<" in line:
        return False
    parts = line.split('"')
    if len(parts) % 2 == 0:
        return False
    if any(set("(){}[]") & set(SIMPLE_INTERP.sub("", p)) for p in parts[1::2]):
        return False
    code_part = "".join(parts[0::2])
    # No comment on an arg line: its text is not code, and `{ # }))` would balance the count.
    if "#" in code_part or "//" in code_part or "/*" in code_part:
        return False
    for a, z in ("()", "{}", "[]"):
        d = 0
        for c in code_part:
            d += (c == a) - (c == z)
            if d < 0:
                return False
        if d:
            return False
    # One item per line: a comma outside every bracket starts a second item, and a later duplicate
    # key (`zz = 1, "host_scripts_${local.sfx}" = "evil"`) silently overrides a pinned argument.
    depth = 0
    for c in code_part:
        depth += (c in "({[") - (c in ")}]")
        if c == "," and depth == 0:
            return False
    return True
ud = exact(server, 'user_data = base64gzip(templatefile("${path.module}/cloud-init.yml", {')
ud_ok, ud_bad, UD_ARGS = len(ud) == 1, [], set()
if ud_ok:
    k = ud[0] + 1
    while k < len(server) and (not server[k] or is_comment(server[k])
                               # A bare identifier, then `=` that is not `==`: `true == x ? a : b = v`
                               # is an expression key that can override a pinned arg.
                               or re.match(r"[a-z_][a-z0-9_]*\s*=(?!=)", server[k])):
        l = server[k]
        if l and not is_comment(l):
            if not arg_line_ok(l):
                ud_bad.append(k + 1)
            UD_ARGS.add(re.match(r"[a-z_][a-z0-9_]*", l).group(0))
        k += 1
    if k < len(server) and server[k] != "}))":
        ud_bad.append(k + 1)
    ud_ok = k < len(server) and server[k] == "}))" and not ud_bad
check(f"user_data's templatefile() args are one-line attributes in the checked subset, closed by "
      f"exactly `}}))` (refused lines {ud_bad})", ud_ok)
ud_lines = [i + 1 for i, l in enumerate(server) if not is_comment(l) and re.search(r"\buser_data\s*=", l)]
check(f"server.tf assigns user_data on exactly one code line (found lines {ud_lines})", len(ud_lines) == 1)
lst = exact(server, "host_script_files = [")
items_ok = len(lst) == 1
if items_ok:
    i = lst[0] + 1
    while i < len(server) and server[i] != "]":
        l = server[i]
        if l and not is_comment(l) and not re.fullmatch(r'"[A-Za-z0-9@._/-]+",?(\s+#.*)?', l):
            items_ok = False
        i += 1
    items_ok = items_ok and i < len(server)
check("host_script_files is a literal list of file names", items_ok)
for ident in ("host_scripts_boot_hash", "zot_bridge_recovery"):
    check(f"identifier {ident} absent from server.tf", not any(ident in l for l in server))

CMP = '[ "$GOT" = "$HOST_SCRIPTS_HASH" ] || exit 1'
GOT_LINE = "GOT=$(cd \"$SEED\" && find . -type f -exec sha256sum {} + | awk '{print $1}' | LC_ALL=C sort | tr -d '\\n' | sha256sum | awk '{print $1}')"
BEGIN_PREFIX = "# BEGIN host-script extraction (#5921)"
END_LINE = "# END host-script extraction (#5921)"
# The block's template variables: names server.tf's pinned templatefile() call passes (UD_ARGS),
# and exactly BLOCK_VAR_COUNT distinct ones. Adding a `${name}` the block does not already use
# changes the count (review it, then update the count). Replacing one with an arg the block does
# not already use does not: it changes only a value, which is the header's "the values server.tf
# passes for the block's other template variables" limit. Swapping one for a name already in use
# drops the count, and the check catches that. (Derived, not listed: a literal
# list would name a deploy-channel credential in a file that also pins a `doppler run` line,
# which the deploy-channel trio census reads as a new consumer needing a baseline row.)
BLOCK_VARS = UD_ARGS
BLOCK_VAR_COUNT = 9
# The closed template subset this test models exactly. cloud-init.yml uses nothing else today. A
# new form needs a rule in DEPTH and in render() below, or a template can open before BEGIN and
# close after END with this test green (a `%{ for }` added to DIRECTIVE alone does exactly that).
NAME = r"[A-Za-z_][A-Za-z0-9_]*"
INTERP = re.compile(r"\$\{(" + NAME + r")\}")
DIRECTIVE = re.compile(r"%\{ (if " + NAME + r"|else|endif) ~\}")
DEPTH = {"if": 1, "else": 0, "endif": -1}
PLACEHOLDER = "T7PLACEHOLDER"


def odd_chars(text):
    # Python's splitlines() breaks on \r, \x0b, \x0c, \x1c-\x1e, \x85,   and  ; /bin/sh,
    # YAML's block scalar and Terraform break on "\n" only. A separator inside a `#` comment line
    # would show this test the verify lines while sh reads them as one comment.
    return sorted({f"U+{ord(c):04X}" for c in text
                   if (c.isspace() and c not in " \t\n") or (ord(c) < 0x20 and c not in "\t\n")
                   or ord(c) == 0x7F})


def subst(line):
    # Terraform's lexer, left to right, over the closed subset: `$${` and `%%{` are escapes.
    out, j = [], 0
    while j < len(line):
        if line.startswith("$${", j) or line.startswith("%%{", j):
            out.append(line[j + 1:j + 3])
            j += 3
            continue
        m = INTERP.match(line, j) if line.startswith("${", j) else None
        if m:
            out.append(PLACEHOLDER)
            j = m.end()
            continue
        out.append(line[j])
        j += 1
    return "".join(out)


def render(raw, value):
    # A directive is alone on its line and ends in `~}`, which strips that line's newline, so the
    # line renders as nothing (measured with `terraform console`). Every `if` takes `value`.
    out, stack = [], []
    for line in raw:
        m = DIRECTIVE.fullmatch(line)
        if m:
            kw = m.group(1).split()[0]
            if kw == "if":
                stack.append(value)
            elif kw == "else" and stack:
                stack[-1] = not stack[-1]
            elif kw == "endif" and stack:
                stack.pop()
            continue
        if all(stack):
            out.append(subst(line))
    return "\n".join(out)


def cloud_init_failures(text):
    fails = []

    def need(name, condition):
        if not condition:
            fails.append(name)

    odd = odd_chars(text)
    # cloud-init picks its renderer from line 1: `## template: jinja` runs Jinja before YAML, a
    # fourth reader that could drop the verify lines (`{% if false %}` in a shell comment).
    need("cloud-init: line 1 is exactly `#cloud-config` (no Jinja or other template header)",
         text.split("\n", 1)[0] == "#cloud-config")
    need(f"cloud-init: no line separator, odd whitespace or control character (found {odd})", not odd)
    raw = text.split("\n")
    ci = [l.strip() for l in raw]
    assign = exact(ci, "HOST_SCRIPTS_HASH='${host_scripts_content_hash}'")
    got = exact(ci, GOT_LINE)
    cmp = exact(ci, CMP)
    for label, hits in (("rendered-hash assignment", assign), ("recompute", got), ("compare", cmp)):
        need(f"cloud-init: {label} line present exactly once (found {len(hits)})", len(hits) == 1)
    need("cloud-init: `STAGE=verify`, recompute and compare are three adjacent lines",
         len(got) == 1 and got[0] >= 1 and ci[got[0] - 1] == "STAGE=verify"
         and got[0] + 1 < len(ci) and ci[got[0] + 1] == CMP)
    # The marker's stable prefix, as the sibling suites match it; the count still refuses a duplicate.
    b = [i for i, l in enumerate(ci) if l.startswith(BEGIN_PREFIX)]
    e = exact(ci, END_LINE)
    # Every line, comments included: templatefile() renders template code on a `#` line too.
    block = ci[b[0]:e[0]] if len(b) == len(e) == 1 and b[0] < e[0] else None
    need("cloud-init: exactly one host-script extraction block", block is not None)
    need("cloud-init: rendered hash, recompute and compare sit between BEGIN and END",
         block is not None and len(assign) == len(got) == len(cmp) == 1
         and b[0] < assign[0] < got[0] < cmp[0] < e[0])
    # Inside the block: no directive, and `${...}` only for BLOCK_VARS.
    logic = [l for l in (block or []) if "%{" in l
             or any(x not in BLOCK_VARS for x in re.findall(r"(?<!\$)\$\{([^}]*)\}", l))]
    need(f"cloud-init: template code inside the extraction block outside server.tf's templatefile() "
         f"args (no directive belongs here): {logic}", not logic)
    used = {x for l in (block or []) for x in re.findall(r"(?<!\$)\$\{([^}]*)\}", l)}
    need(f"cloud-init: the extraction block uses exactly BLOCK_VAR_COUNT={BLOCK_VAR_COUNT} distinct "
         f"template variables (found {len(used)}; review a new one, then update the count)",
         len(used) == BLOCK_VAR_COUNT)
    # Every line of the file, left to right, the way Terraform's lexer reads it: `$${` and `%%{`
    # are escapes, every other `${` / `%{` must be a form of the closed subset above, and a
    # directive is alone on its line at column 0.
    depth, depth_at_b, bad, unbalanced = 0, None, [], []
    for i, l in enumerate(raw):
        if len(b) == 1 and i == b[0]:
            depth_at_b = depth
        j = 0
        while j < len(l):
            if l.startswith("$${", j) or l.startswith("%%{", j):
                j += 3
            elif l.startswith("${", j):
                m = INTERP.match(l, j)
                if not m:
                    bad.append(f"{i + 1}: {l[j:j + 40]}")
                j = m.end() if m else j + 2
            elif l.startswith("%{", j):
                m = DIRECTIVE.match(l, j)
                if not m or j != 0 or m.end() != len(l):
                    bad.append(f"{i + 1}: {l[j:j + 40]}")
                    j = m.end() if m else j + 2
                    continue
                kw = m.group(1).split()[0]
                if kw not in DEPTH:
                    bad.append(f"{i + 1}: no depth rule for {kw}")
                    break
                if kw == "else" and depth == 0:
                    unbalanced.append(f"{i + 1}: else")
                depth += DEPTH[kw]
                if depth < 0:
                    unbalanced.append(f"{i + 1}: endif")
                    depth = 0
                j = m.end()
            else:
                j += 1
    need(f"cloud-init: template token outside the closed subset (allowed: bare ${{name}}, "
         f"`%{{ if name ~}}` / `%{{ else ~}}` / `%{{ endif ~}}` alone on a line, `$${{` / `%%{{` "
         f"escapes; see DIRECTIVE/DEPTH/render in T7): {bad}", not bad)
    if not bad:
        need(f"cloud-init: directives balance: {unbalanced} (open at EOF: {depth})",
             not unbalanced and depth == 0)
    need(f"cloud-init: extraction block is not inside a template directive (depth at BEGIN {depth_at_b})",
         len(b) != 1 or depth_at_b == 0)
    # Read the result the way cloud-init does: render (every `if` true, then every `if` false),
    # parse as YAML, and require the boot check as adjacent lines of one top-level `runcmd` item.
    # A YAML key inserted before BEGIN moves the item out of runcmd with every line pin intact.
    if not bad:
        want = ["STAGE=verify", GOT_LINE, CMP]
        for value in (True, False):
            try:
                doc = yaml.safe_load(render(raw, value))
            except yaml.YAMLError as err:
                need(f"cloud-init: renders to YAML (ifs {value}): {str(err)[:120]}", False)
                continue
            run = doc.get("runcmd") if isinstance(doc, dict) else None
            items = [[x.strip() for x in it.split("\n")] for it in (run or []) if isinstance(it, str)]
            hits = [it for it in items if any(it[k:k + 3] == want for k in range(len(it)))]
            need(f"cloud-init: exactly one runcmd item runs STAGE=verify, recompute, compare "
                 f"(ifs {value}; found {len(hits)})", len(hits) == 1)
    def where(rx):
        return [f"{i + 1}: {l}" for i, l in enumerate(ci) if not is_comment(l) and re.search(rx, l)]
    seed_at, got_at = where(r"\bSEED="), where(r"\bGOT=")
    need(f"cloud-init: `SEED=` on exactly 1 code line (found {seed_at})", len(seed_at) == 1)
    need(f"cloud-init: `GOT=` on exactly 1 code line (found {got_at})", len(got_at) == 1)
    ci_code = [l for l in ci if not is_comment(l)]
    need("cloud-init: HOST_SCRIPTS_HASH on exactly 2 code lines (assignment + compare)",
         len([l for l in ci_code if "HOST_SCRIPTS_HASH" in l]) == 2)
    need("cloud-init: host_scripts_content_hash on exactly 1 code line",
         len([l for l in ci_code if "host_scripts_content_hash" in l]) == 1)
    return fails


ci_text = (root / "apps/web-platform/infra/cloud-init.yml").open(encoding="utf-8", newline="").read()
failures.extend(cloud_init_failures(ci_text))
# Instrument self-test for the cloud-init checks: each known-bad edit of the real file must fail,
# or a broken tokenizer, depth count or render would leave T7 green on the real file.
def around_block(text, before, after):
    lines = text.split("\n")
    b = [i for i, l in enumerate(lines) if l.strip().startswith(BEGIN_PREFIX)]
    e = [i for i, l in enumerate(lines) if l.strip() == END_LINE]
    if len(b) != 1 or len(e) != 1:
        return None
    return "\n".join(lines[:b[0]] + before + lines[b[0]:e[0] + 1] + after + lines[e[0] + 1:])
MUTANTS = {
    "if-false wrap": (["%{ if never ~}"], ["%{ endif ~}"]),
    "else wrap": (["%{ if always ~}", "%{ else ~}"], ["%{ endif ~}"]),
    "split directive": (["%{", "if never ~}"], ["%{", "endif ~}"]),
    "interpolation comment": (['${"" /*'], ["*/}"]),
    "yaml key before BEGIN": (["x_disabled:"], []),
    "line separator in a comment": (["# x "], []),
}
RENDER_PROBE = ["a:", "%{ if x ~}", "  b: $${c} ${d} %%{", "%{ else ~}", "  e: 1", "%{ endif ~}"]
if (render(RENDER_PROBE, True) != "a:\n  b: ${c} " + PLACEHOLDER + " %{"
        or render(RENDER_PROBE, False) != "a:\n  e: 1"):
    print("instrument self-test: render() does not take the if/else branches or the escapes as Terraform does")
    sys.exit(2)
if not failures:
    for label, (before, after) in MUTANTS.items():
        mutant = around_block(ci_text, before, after)
        if mutant is None or not cloud_init_failures(mutant):
            print(f"instrument self-test: the cloud-init checks passed the known-bad edit '{label}'")
            sys.exit(2)
    if not cloud_init_failures("## template: jinja\n" + ci_text):
        print("instrument self-test: the cloud-init checks passed a Jinja template header")
        sys.exit(2)

if failures:
    print("; ".join(failures))
    sys.exit(1)
print("ok")
PY
) || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    _report "T7 boot hash is the image-independent tree hash (server.tf + cloud-init, line-exact)" ok
  else
    _report "T7 boot hash is the image-independent tree hash (server.tf + cloud-init, line-exact)" fail "$detail"
  fi
}

# T8: the standalone preflight, with no injected WANT, asks Terraform for the tree hash
# from INFRA_DIR and passes no image_name. The stub terraform (built above) exits 64 on
# any other argv or stdin, so a re-added `-var image_name=...` or a different local is RED.
t_preflight_asks_for_tree_hash() {
  local rc=0 out got_pwd
  out=$(env -u HOST_SCRIPTS_WANT_HASH -u TF_VAR_image_name PATH="$STUB_DIR:$PATH" \
    PINNED="$VALID_PINNED" HOST_SCRIPTS_SEED_DIR="$SEED" INFRA_DIR="$EMPTY_INFRA" \
    bash "$PREFLIGHT" 2>&1) || rc=$?
  got_pwd="$(cat "$STUB_DIR/pwd.log" 2>/dev/null || true)"
  if [[ "$rc" -eq 0 && -s "$STUB_DIR/argv.log" && -s "$STUB_DIR/stdin.log" && "$got_pwd" == "$EMPTY_INFRA" ]]; then
    _report "T8 preflight evaluates local.host_scripts_content_hash in INFRA_DIR with no image_name" ok
  else
    _report "T8 preflight evaluates local.host_scripts_content_hash in INFRA_DIR with no image_name" fail \
      "rc=$rc argv='$(cat "$STUB_DIR/argv.log" 2>/dev/null)' stdin='$(cat "$STUB_DIR/stdin.log" 2>/dev/null)' pwd='$got_pwd' out='$out'"
  fi
}

# T9: each dispatch job (web_host_create, web_host_replace) boots the digest the preflight
# verified, and the preflight cannot be skipped. Read from the PARSED workflow (python3 -I +
# yaml.safe_load, as GitHub reads it), so a key's quoting or spacing cannot hide it:
#  - the preflight step's keys are exactly {name, working-directory, env, run}, its env exactly
#    {DOPPLER_TOKEN}, and its run block, line for line, the pinned PREFLIGHT_RUN;
#  - the steps from the pin step to the apply step are a closed list (pin, preflight, plan,
#    boot-trail stamp, apply), none with continue-on-error and none with an `if:` other than
#    plan_only; the apply runs the saved `tfplan`;
#  - every run line naming PINNED is on an allowlist (set once in the pin step, handed to the
#    preflight, passed to the plan as -var image_name); the only GITHUB_ENV write after the pin
#    is the boot-trail stamp; HOST_SCRIPTS_SEED_DIR (the script's test seam) appears only unset and no
#    step sets BASH_ENV or names PINNED/HOST_SCRIPTS_*/TF_VAR_image_name in its env (the workflow and job env are closed
#    sets in the census and parity suites); the job's only terraform plan/apply lines are the plan's and the apply's.
# The preflight script's own console call is T8's, by execution.
# Contract limits (not guarded here): a third job that creates web hosts (the census suite owns
# job discovery, and requires this preflight in every job it finds), edits outside these two jobs,
# and deliberate obfuscation (a split string literal, a PATH shim). Tracked in #13829.
t_dispatch_jobs_wire_preflight() {
  local detail rc=0
  detail=$(python3 -I - "$REPO_ROOT" 2>&1 <<'PY'
import re
import sys
from pathlib import Path

import yaml

root = Path(sys.argv[1])
path = root / ".github/workflows/apply-web-platform-infra.yml"
raw = path.read_text()
wf = yaml.safe_load(raw)
failures = []

def check(name, condition):
    if not condition:
        failures.append(name)

# Instrument self-test: check() must record a failure, or every verdict below is vacuous.
check("self-test", False)
if failures != ["self-test"]:
    print("instrument self-test: check() did not record a failure")
    sys.exit(2)
failures.clear()

PREFLIGHT_RUN = [
    "set -euo pipefail",
    "WANT=$(doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \\",
    "terraform console -input=false <<<'local.host_scripts_content_hash' | tr -d '\"')",
    'if [[ -z "$WANT" ]]; then',
    'echo "::error::terraform console returned an empty local.host_scripts_content_hash — the preflight cannot compare against nothing. Fail-closed: an unknown WANT hash is not a match."',
    "exit 1",
    "fi",
    'env -u HOST_SCRIPTS_SEED_DIR HOST_SCRIPTS_WANT_HASH="$WANT" PINNED="$PINNED" INFRA_DIR="$PWD" \\',
    'bash "${GITHUB_WORKSPACE}/apps/web-platform/infra/scripts/host-image-coherence-preflight.sh"',
]
PIN_LINES = [
    'PINNED="${IMAGE_REPO}@${DIGEST}"',
    'echo "resolved ${IMAGE_REPO}:${TAG} -> ${PINNED}"',
    "printf 'PINNED=%s\\n' \"$PINNED\" >> \"$GITHUB_ENV\"",
    'echo "pinned=${PINNED}" >> "$GITHUB_OUTPUT"',
]
PLAN_VAR = '-var="image_name=${PINNED}" 2>&1 | tf_redact_random_ids'
PLAN_LINE = "terraform plan -no-color -input=false -out=tfplan \\"
APPLY_LINE = "terraform apply -no-color -input=false tfplan 2>&1 | tf_redact_random_ids; then"
STAMP_LINE = "printf 'BOOT_TRAIL_SINCE=%s\\n' \"$(date -u +%s)\" >> \"$GITHUB_ENV\""
PLAN_ONLY = ("inputs.plan_only != true", "${{ inputs.plan_only != true }}")

# The seam is named only to UNSET it: once on the break-glass echo line (T15, #13737 item 3) and once
# on each job's pinned preflight call (PREFLIGHT_RUN), so step, job or $GITHUB_ENV env cannot reach
# it. Strip those three tokens, counted, and the seam must then appear nowhere.
UNSET_SEAM = "-u HOST_SCRIPTS_SEED_DIR"
check(f"the workflow names {UNSET_SEAM!r} exactly 3 times (break-glass line + two preflight calls), got {raw.count(UNSET_SEAM)}",
      raw.count(UNSET_SEAM) == 3)
check("HOST_SCRIPTS_SEED_DIR (the preflight's test seam) appears nowhere else in the workflow",
      "HOST_SCRIPTS_SEED_DIR" not in raw.replace(UNSET_SEAM, ""))

def lines(step):
    return [l.strip() for l in str(step.get("run") or "").splitlines()
            if l.strip() and not l.strip().startswith("#")]

def joined(step):
    out, buf = [], ""
    for l in lines(step):
        if l.endswith("\\"):
            buf += l[:-1] + " "
            continue
        out.append(buf + l)
        buf = ""
    return out + ([buf] if buf else [])

jobs = wf.get("jobs") or {}
# The workflow- and job-level env of these two jobs are CLOSED sets elsewhere, not a deny-list here: the census suite
# (web-host-escrow-preflight-census.test.ts, COHERENCE_JOB: job keys, env keys exactly IMAGE_REPO, runs-on) and the
# parity suite (terraform-target-parity.test.ts: workflow keys, WORKFLOW_ENV_KEYS, the INFRA_DIR value).

for job in ("web_host_create", "web_host_replace"):
    steps = (jobs.get(job) or {}).get("steps") or []
    if not steps:
        failures.append(f"{job}: job or steps not found")
        continue
    def idx(pred):
        return [n for n, st in enumerate(steps) if pred(st)]
    pin = idx(lambda st: PIN_LINES[0] in lines(st))
    pre = idx(lambda st: "host-image-coherence-preflight.sh" in str(st.get("run") or ""))
    plan = idx(lambda st: st.get("id") == "plan")
    apply_ = idx(lambda st: "terraform apply" in str(st.get("run") or ""))
    if [len(pin), len(pre), len(plan), len(apply_)] != [1, 1, 1, 1]:
        failures.append(f"{job}: pin/preflight/plan/apply steps found {len(pin)}/{len(pre)}/{len(plan)}/{len(apply_)} (want 1 each)")
        continue
    p, q, r, a = pin[0], pre[0], plan[0], apply_[0]
    names = [str(st.get("name", "")) for st in steps[p:a + 1]]
    kinds = ["pin", "preflight", "plan", "stamp", "apply"]
    want = [steps[p].get("name"), steps[q].get("name"), steps[r].get("name"),
            "Stamp boot-trail run anchor (" + ("create" if job == "web_host_create" else "replace") + ")",
            steps[a].get("name")]
    check(f"{job}: steps from pin to apply are {names} (want {kinds} in that order, the stamp named {want[3]!r})",
          (p, q, r, a) == (p, p + 1, p + 2, p + 4) and names == want)

    pre_step = steps[q]
    check(f"{job}: preflight step keys are {sorted(map(str, pre_step))} (want env, name, run, working-directory)",
          sorted(map(str, pre_step)) == ["env", "name", "run", "working-directory"])
    check(f"{job}: preflight step env keys are {sorted(map(str, pre_step.get('env') or {}))} (want DOPPLER_TOKEN)",
          list(map(str, pre_step.get("env") or {})) == ["DOPPLER_TOKEN"])
    got = lines(pre_step)
    if got != PREFLIGHT_RUN:
        n = next((i for i in range(max(len(got), len(PREFLIGHT_RUN)))
                  if (got[i:i + 1] or [None]) != (PREFLIGHT_RUN[i:i + 1] or [None])), 0)
        failures.append(f"{job}: preflight run line {n + 1} is {(got[n:n + 1] or ['<missing>'])[0]!r}, "
                        f"want {(PREFLIGHT_RUN[n:n + 1] or ['<nothing>'])[0]!r} (update PREFLIGHT_RUN if intended)")

    bad_env = [(st.get("name"), k) for st in steps for k in (st.get("env") or {})
               if re.fullmatch(r"PINNED|HOST_SCRIPTS_.*|TF_VAR_image_name|BASH_ENV", str(k))]
    check(f"{job}: step env sets {bad_env}", not bad_env)
    for st in steps[p:a + 1]:
        if "continue-on-error" in st:
            failures.append(f"{job}: step {st.get('name')!r} carries continue-on-error")
        if "if" in st and str(st["if"]).strip() not in PLAN_ONLY:
            failures.append(f"{job}: step {st.get('name')!r} carries if: {st['if']!r} (only plan_only is allowed)")
        if "shell" in st:
            failures.append(f"{job}: step {st.get('name')!r} overrides shell:")

    seen = [(n, l) for n, st in enumerate(steps) for l in lines(st) if re.search(r"\bPINNED\b", l)]
    allowed = ([(p, l) for l in PIN_LINES] + [(q, PREFLIGHT_RUN[7])] + [(r, PLAN_VAR)])
    extra = [l for n, l in seen if (n, l) not in allowed]
    check(f"{job}: run lines naming PINNED off the allowlist: {extra}", not extra)
    check(f"{job}: PINNED allowlist lines missing: {[l for n, l in allowed if (n, l) not in seen]}",
          all(x in seen for x in allowed))
    check(f"{job}: plan passes image_name once, as ${{PINNED}}",
          str(steps[r].get("run") or "").count("image_name") == 1)
    env_writes = [l for st in steps[p + 1:a + 1] for l in lines(st) if "GITHUB_ENV" in l]
    check(f"{job}: GITHUB_ENV writes after the pin step: {env_writes} (want the boot-trail stamp only)",
          env_writes == [STAMP_LINE])
    tf = [(n, l[re.search(r"\bterraform\b", l).start():]) for n, st in enumerate(steps) for l in joined(st)
          if re.search(r"\bterraform\b.*\b(plan|apply)\b", l) and not l.startswith("echo")]
    tf_ok = (len(tf) == 2 and tf[0][0] == r and tf[0][1].startswith(PLAN_LINE[:-1])
             and tf[1] == (a, APPLY_LINE))
    check(f"{job}: terraform plan/apply invocations are {[l[:90] for _, l in tf]} (want the plan step's "
          f"{PLAN_LINE[:-2]!r} and the apply step's saved-tfplan {APPLY_LINE!r})", tf_ok)
    benv = [l for st in steps for l in lines(st) if "BASH_ENV" in l] + \
           [k for st in steps for k in (st.get("env") or {}) if "BASH_ENV" in str(k)]
    check(f"{job}: BASH_ENV set or written: {benv}", not benv)

if failures:
    print("; ".join(failures))
    sys.exit(1)
print("ok")
PY
) || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    _report "T9 both dispatch jobs boot the digest the preflight verified (parsed workflow)" ok
  else
    _report "T9 both dispatch jobs boot the digest the preflight verified (parsed workflow)" fail "$detail"
  fi
}

# --- #13737 item 3: provenance and the empty-content hash ---------------------------------------
# sha256("") is what the boot pipeline prints over an EMPTY host-scripts tree, and what a hash over
# an empty file list evaluates to. Both sides agreeing on it proves nothing: the preflight refuses it
# on either side. The constant is derived here and pinned to the literal, so a typo in either is RED.
EMPTY="$(printf '' | sha256sum | cut -d' ' -f1)"
EMPTY_LIT=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855

t_empty_constant() {
  if [[ "$EMPTY" == "$EMPTY_LIT" && "$(seed_hash "$EMPTY_SEED")" == "$EMPTY_LIT" ]]; then
    _report "T10a the empty-content constant is sha256(\"\") and is what an empty seed recomputes to" ok
  else
    _report "T10a the empty-content constant is sha256(\"\") and is what an empty seed recomputes to" fail \
      "EMPTY=$EMPTY empty-seed=$(seed_hash "$EMPTY_SEED")"
  fi
}

# T10: WANT == GOT == sha256("") (an empty seed against an empty-list hash) used to read COHERENT.
t_empty_both_refused() {
  local rc=0 out
  out=$(PINNED="$VALID_PINNED" HOST_SCRIPTS_SEED_DIR="$EMPTY_SEED" HOST_SCRIPTS_WANT_HASH="$EMPTY" \
    bash "$PREFLIGHT" 2>&1) || rc=$?
  if [[ "$rc" -ne 0 ]] && grep -qF "applied hash WANT is the sha256 of empty content" <<<"$out" \
     && ! grep -qF "COHERENT" <<<"$out"; then
    _report "T10 WANT == GOT == sha256(\"\") is refused on the WANT side, never COHERENT" ok
  else
    _report "T10 WANT == GOT == sha256(\"\") is refused on the WANT side, never COHERENT" fail "rc=$rc out='$out'"
  fi
}

# T11: an empty-content WANT against a real seed. It already failed as a generic mismatch, so the
# row asserts the TEXT: the operator must learn WANT was computed over nothing.
t_empty_want_refused() {
  local rc=0 out
  out=$(PINNED="$VALID_PINNED" HOST_SCRIPTS_SEED_DIR="$SEED" HOST_SCRIPTS_WANT_HASH="$EMPTY" \
    bash "$PREFLIGHT" 2>&1) || rc=$?
  if [[ "$rc" -ne 0 ]] && grep -qF "applied hash WANT is the sha256 of empty content" <<<"$out" \
     && grep -qF "(WANT from environment (HOST_SCRIPTS_WANT_HASH))" <<<"$out" \
     && ! grep -qF "COHERENCE MISMATCH" <<<"$out"; then
    _report "T11 an empty-content WANT is named as such, not as a generic mismatch" ok
  else
    _report "T11 an empty-content WANT is named as such, not as a generic mismatch" fail "rc=$rc out='$out'"
  fi
}

# T12: a real WANT against an empty seed (an image with no baked host-scripts).
t_empty_got_refused() {
  local rc=0 out
  out=$(PINNED="$VALID_PINNED" HOST_SCRIPTS_SEED_DIR="$EMPTY_SEED" HOST_SCRIPTS_WANT_HASH="$MATCH_HASH" \
    bash "$PREFLIGHT" 2>&1) || rc=$?
  # Under the seed seam the refusal must not blame the pinned image, which was never read (review PR-7):
  # one message serves both sources, and only GOT_FROM says which was read. The digest appears nowhere.
  if [[ "$rc" -ne 0 ]] && grep -qF "recomputed hash GOT is the sha256 of empty content" <<<"$out" \
     && grep -qF "holds no files (GOT from TEST SEAM HOST_SCRIPTS_SEED_DIR)" <<<"$out" \
     && ! grep -qF "${VALID_DIGEST#sha256:}" <<<"$out" \
     && ! grep -qF "COHERENCE MISMATCH" <<<"$out"; then
    _report "T12 an empty-content GOT is named as such, not as a generic mismatch" ok
  else
    _report "T12 an empty-content GOT is named as such, not as a generic mismatch" fail "rc=$rc out='$out'"
  fi
}

# T13: WHERE WANT came from is printed. A hash left in the operator's shell from an earlier session
# is indistinguishable from a fresh one unless the run says which source it read. Both arms, and
# both INFRA_DIR sources (it decides which tree terraform console evaluates).
t_want_provenance() {
  local rc1=0 rc2=0 rc3=0 o1 o2 o3 infra_default
  infra_default="$(cd "$(dirname "$PREFLIGHT")/.." && pwd)"
  o1=$(env -u INFRA_DIR PINNED="$VALID_PINNED" HOST_SCRIPTS_SEED_DIR="$SEED" HOST_SCRIPTS_WANT_HASH="$MATCH_HASH" \
    bash "$PREFLIGHT" 2>&1) || rc1=$?
  o2=$(env -u HOST_SCRIPTS_WANT_HASH PATH="$STUB_DIR:$PATH" PINNED="$VALID_PINNED" \
    HOST_SCRIPTS_SEED_DIR="$SEED" INFRA_DIR="$EMPTY_INFRA" bash "$PREFLIGHT" 2>&1) || rc2=$?
  o3=$(PINNED="$VALID_PINNED" HOST_SCRIPTS_SEED_DIR="$SEED" HOST_SCRIPTS_WANT_HASH="$MATCH_HASH" \
    INFRA_DIR="$EMPTY_INFRA" bash "$PREFLIGHT" 2>&1) || rc3=$?
  if [[ "$rc1$rc2$rc3" == "000" ]] \
     && grep -qxF "WANT source: environment (HOST_SCRIPTS_WANT_HASH=$MATCH_HASH)" <<<"$o1" \
     && grep -qxF "INFRA_DIR source: default ($infra_default)" <<<"$o1" \
     && grep -qxF "WANT source: terraform console local.host_scripts_content_hash in $EMPTY_INFRA" <<<"$o2" \
     && grep -qxF "INFRA_DIR source: environment ($EMPTY_INFRA)" <<<"$o2" \
     && grep -qxF "INFRA_DIR source: environment ($EMPTY_INFRA)" <<<"$o3" \
     && ! grep -qF "terraform console" <<<"$o1"; then
    _report "T13 the WANT and INFRA_DIR sources are printed for both arms" ok
  else
    _report "T13 the WANT and INFRA_DIR sources are printed for both arms" fail \
      "rc=$rc1/$rc2/$rc3 o1='$o1' o2='$o2' o3='$o3'"
  fi
}

# T14: WHERE GOT came from is printed, and the verdict line carries both sources. Under the SEED
# seam it says it is a test seam and must not license an apply.
t_got_provenance() {
  local rc=0 out last
  out=$(PINNED="$VALID_PINNED" HOST_SCRIPTS_SEED_DIR="$SEED" HOST_SCRIPTS_WANT_HASH="$MATCH_HASH" \
    bash "$PREFLIGHT" 2>&1) || rc=$?
  last="$(tail -1 <<<"$out")"
  if [[ "$rc" -eq 0 ]] && grep -qxF "GOT source: TEST SEAM HOST_SCRIPTS_SEED_DIR ($SEED)" <<<"$out" \
     && [[ "$last" == *"COHERENT"* && "$last" == *"WANT from environment (HOST_SCRIPTS_WANT_HASH)"* \
        && "$last" == *"GOT from TEST SEAM HOST_SCRIPTS_SEED_DIR"* && "$last" == *"do NOT apply"* ]]; then
    _report "T14 the GOT source is printed and the verdict line names both sources (seam: do NOT apply)" ok
  else
    _report "T14 the GOT source is printed and the verdict line names both sources (seam: do NOT apply)" fail \
      "rc=$rc out='$out'"
  fi
}

# T15: the break-glass chain the per-PR apply HALT prints runs the preflight with the three inputs
# UNSET, inside the canonical Doppler tf-var environment, from the repo root. A value left in the
# operator's shell can then not stand in for the one this tree computes. Read from the PARSED
# workflow, the `apply` job's own run lines. The runbook's mandatory coherence check (web-host-birth.md
# § "2. Verify image/apply coherence") must carry the SAME command, byte for byte once the echo's
# escapes are undone, as the only command line of its fenced block (escalated review E3/E-7).
t_breakglass_line_unsets_inputs() {
  local detail rc=0
  detail=$(python3 -I - "$REPO_ROOT" 2>&1 <<'PY'
import sys
from pathlib import Path
import yaml
wf = yaml.safe_load((Path(sys.argv[1]) / ".github/workflows/apply-web-platform-infra.yml").read_text())
want = ('doppler run -p soleur -c prd_terraform --name-transformer tf-var -- '
        'env -u HOST_SCRIPTS_WANT_HASH -u INFRA_DIR -u HOST_SCRIPTS_SEED_DIR PINNED=\\"\\$PINNED\\" '
        'bash apps/web-platform/infra/scripts/host-image-coherence-preflight.sh')
hits = [l.strip() for st in wf["jobs"]["apply"]["steps"] for l in str(st.get("run") or "").splitlines()
        if "host-image-coherence-preflight.sh" in l and l.strip().startswith('echo "::error::')]
if len(hits) != 1:
    print(f"want exactly one break-glass echo naming the preflight in the apply job, got {len(hits)}")
    sys.exit(1)
if want not in hits[0]:
    print(f"break-glass line does not carry {want!r}: {hits[0][:300]!r}")
    sys.exit(1)
cmd = want.replace('\\"', '"').replace('\\$', '$')
rb = (Path(sys.argv[1]) / "knowledge-base/engineering/operations/runbooks/web-host-birth.md").read_text()
sec = rb.split("### 2. Verify image/apply coherence", 1)
if len(sec) != 2:
    print("web-host-birth.md: no '### 2. Verify image/apply coherence' section")
    sys.exit(1)
body = sec[1].split("\n### ", 1)[0]
blocks = body.split("```bash\n")
code = [l for l in (blocks[1].split("```", 1)[0].splitlines() if len(blocks) > 1 else []) if l.strip() and not l.lstrip().startswith("#")]
if code != [cmd]:
    print(f"web-host-birth.md § 2 coherence block is {code!r}, want exactly [{cmd!r}] (the workflow's break-glass line)")
    sys.exit(1)
if "WANT source:" not in body or "GOT source:" not in body or "TEST SEAM" not in body:
    print("web-host-birth.md § 2 must tell the operator to read the WANT source: / GOT source: lines and that a TEST SEAM verdict is not safe")
    sys.exit(1)
print("ok")
PY
) || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    _report "T15 the break-glass preflight line (workflow HALT and runbook) unsets WANT, INFRA_DIR and the seed seam inside doppler tf-var" ok
  else
    _report "T15 the break-glass preflight line (workflow HALT and runbook) unsets WANT, INFRA_DIR and the seed seam inside doppler tf-var" fail "$detail"
  fi
}

# T16: the docker path, against an image that holds no host-scripts, refuses on the empty GOT AND
# removes its scratch dir. A stub `docker` logs argv and refuses anything but create/cp/rm; `cp`
# copies nothing (the empty image). TMPDIR is a fresh dir, so "empty afterwards" is the cleanup
# proof, and the cp argv naming a dir under it is the positive control that one was really made.
t_docker_path_empty_image_cleans_up() {
  local rc=0 out argv
  {
    printf '#!/usr/bin/env bash\nLOG=%q\n' "$DOCKER_STUB_DIR/argv.log"
    cat <<'STUB'
printf '%s\n' "$*" >> "$LOG"
case "${1:-}" in create|cp|rm) exit 0 ;; *) exit 64 ;; esac
STUB
  } > "$DOCKER_STUB_DIR/docker"
  chmod +x "$DOCKER_STUB_DIR/docker"
  out=$(env -u HOST_SCRIPTS_SEED_DIR PATH="$DOCKER_STUB_DIR:$PATH" TMPDIR="$DOCKER_TMP" \
    PINNED="$VALID_PINNED" HOST_SCRIPTS_WANT_HASH="$MATCH_HASH" bash "$PREFLIGHT" 2>&1) || rc=$?
  argv="$(cat "$DOCKER_STUB_DIR/argv.log" 2>/dev/null || true)"
  if [[ "$rc" -ne 0 ]] && grep -qF "recomputed hash GOT is the sha256 of empty content" <<<"$out" \
     && grep -qF "holds no files (GOT from docker image)" <<<"$out" \
     && grep -q '^create ' <<<"$argv" && grep -qF "cp host-image-coherence-preflight-seed-" <<<"$argv" \
     && grep -qF " $DOCKER_TMP/" <<<"$argv" && grep -q '^rm ' <<<"$argv" \
     && grep -qxF "GOT source: docker image $VALID_PINNED" <<<"$out" \
     && [[ -z "$(ls -A "$DOCKER_TMP")" ]]; then
    _report "T16 an image with no host-scripts is refused on the empty GOT and leaves no scratch dir" ok
  else
    _report "T16 an image with no host-scripts is refused on the empty GOT and leaves no scratch dir" fail \
      "rc=$rc argv='$argv' tmp='$(ls -A "$DOCKER_TMP")' out='$out'"
  fi
}

# T16b (review TD-F9): a COHERENT result through the docker path. Every other COHERENT row runs under
# the seed seam, so nothing pinned the non-seam verdict tail: a tail reading "do NOT apply" on every
# production run survived. This stub's `cp` copies the synthesized seed into the destination dir.
t_docker_path_coherent_licenses_apply() {
  local rc=0 out last
  {
    printf '#!/usr/bin/env bash\nSRC=%q\n' "$SEED"
    cat <<'STUB'
case "${1:-}" in
  create|rm) exit 0 ;;
  cp) [[ "$#" -eq 3 && "$2" == *":/opt/soleur/host-scripts/." ]] || exit 64; cp -R "$SRC/." "$3" ;;
  *) exit 64 ;;
esac
STUB
  } > "$COH_STUB_DIR/docker"
  chmod +x "$COH_STUB_DIR/docker"
  out=$(env -u HOST_SCRIPTS_SEED_DIR PATH="$COH_STUB_DIR:$PATH" TMPDIR="$COH_TMP" \
    PINNED="$VALID_PINNED" HOST_SCRIPTS_WANT_HASH="$MATCH_HASH" bash "$PREFLIGHT" 2>&1) || rc=$?
  last="$(tail -1 <<<"$out")"
  if [[ "$rc" -eq 0 && "$last" == *"COHERENT"* && "$last" == *"GOT from docker image)"* \
        && "$last" == *". Safe to -replace." && "$last" != *"do NOT apply"* ]] \
     && [[ -z "$(ls -A "$COH_TMP")" ]]; then
    _report "T16b a COHERENT docker-path result ends 'Safe to -replace.' and leaves no scratch dir" ok
  else
    _report "T16b a COHERENT docker-path result ends 'Safe to -replace.' and leaves no scratch dir" fail \
      "rc=$rc tmp='$(ls -A "$COH_TMP")' out='$out'"
  fi
}

# T17 (#13737 item 6, from T7's contract limits): T7 pins the render site in server.tf only. Across
# EVERY .tf under the infra root (recursive, .terraform excluded) there must be exactly one
# templatefile path ending in `/cloud-init.yml"`, exactly one `host_scripts_content_hash =`
# definition, and exactly one `= local.host_scripts_content_hash` argument. A second .tf that renders
# cloud-init.yml with its own hash argument is RED. Self-tested against a synthesized second render.
# Contract limit: a path built from a variable (`"${local.p}"`) is not resolved.
t_single_render_site_tree_wide() {
  local detail rc=0
  detail=$(python3 -I - "$REPO_ROOT/apps/web-platform/infra" 2>&1 <<'PY2'
import re
import sys
from pathlib import Path

infra = Path(sys.argv[1])
RENDER = re.compile(r'["/]cloud-init\.yml"')
ARG = re.compile(r'^\s*host_scripts_content_hash\s*=\s*local\.host_scripts_content_hash\s*$')
DEF = re.compile(r'^\s*host_scripts_content_hash\s*=')

def violations(texts):
    out = []
    renders = [n for n, t in texts.items() for l in t.splitlines() if RENDER.search(l)]
    args = [n for n, t in texts.items() for l in t.splitlines() if ARG.match(l)]
    defs = [n for n, t in texts.items() for l in t.splitlines() if DEF.match(l) and not ARG.match(l)]
    for what, got in (("cloud-init.yml render sites", renders), ("hash arguments", args),
                      ("hash definitions", defs)):
        if len(got) != 1:
            out.append(f"{what}: {len(got)} in {sorted(set(got))} (want exactly 1)")
    return out

texts = {str(p.relative_to(infra)): p.read_text() for p in sorted(infra.rglob("*.tf"))
         if ".terraform" not in p.parts}
probe = dict(texts)
probe["second-render.tf"] = ('locals {\n  x = templatefile("${path.module}/cloud-init.yml", {\n'
                             '    host_scripts_content_hash = local.host_scripts_content_hash\n  })\n'
                             '  host_scripts_content_hash = "0"\n}\n')
if len(violations(probe)) != 3:
    print(f"self-test: a synthesized second render gave {violations(probe)} (want 3 violations)")
    sys.exit(2)
v = violations(texts)
if v:
    print("; ".join(v))
    sys.exit(1)
print(f"ok ({len(texts)} .tf files)")
PY2
) || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    _report "T17 one cloud-init.yml render site and one hash definition across every infra .tf" ok
  else
    _report "T17 one cloud-init.yml render site and one hash definition across every infra .tf" fail "$detail"
  fi
}

# Instrument self-test (ADR-193): _report must move both counters, or "0 failed" means nothing.
_report "instrument self-test (ok arm)" ok >/dev/null
_report "instrument self-test (fail arm)" fail >/dev/null 2>&1
if [[ "$pass" -ne 1 || "$fail" -ne 1 ]]; then
  printf 'instrument self-test: _report did not count (pass=%s fail=%s)\n' "$pass" "$fail" >&2
  exit 2
fi
pass=0; fail=0

t_coherent_passes
t_mismatch_aborts
t_bare_tag_aborts
t_bad_digest_hex_aborts
t_bad_want_aborts
t_newline_want_no_injection
t_newline_pinned_no_injection
t_missing_pinned_aborts
t_boot_hash_is_tree_hash
t_preflight_asks_for_tree_hash
t_dispatch_jobs_wire_preflight
t_empty_constant
t_empty_both_refused
t_empty_want_refused
t_empty_got_refused
t_want_provenance
t_got_provenance
t_breakglass_line_unsets_inputs
t_docker_path_empty_image_cleans_up
t_docker_path_coherent_licenses_apply
t_single_render_site_tree_wide

echo "=== $pass passed, $fail failed ==="
# Case-count floor: reported through printf + exit, never through _report, so a
# deleted case call cannot pass as "0 failed" (a gutted _report is the self-test's).
expected=21
if [[ $((pass + fail)) -ne "$expected" ]]; then
  printf 'case-count floor: ran %s of %s\n' "$((pass + fail))" "$expected" >&2
  exit 1
fi
[[ "$fail" -eq 0 ]]
