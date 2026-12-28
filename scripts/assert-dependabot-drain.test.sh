#!/usr/bin/env bash
# Guard for scripts/assert-dependabot-drain.py (#1327).
#
# That script had NO test file at all, and its two anti-vacuity floors -- MIN_ROWS and
# MIN_RESOLVED -- both count ROWS. Nothing floored the fourth tuple element, which is the
# only thing the reconciliation table exists to enforce: setting all 19 CVE thresholds to
# "0.0.0" printed a confident clean summary and exited 0.
#
# ACCOUNTING follows scripts/lint-dual-lockfile.test.sh:23-39 exactly, and the FIRST
# version of this file did not -- three defects from one cause. It incremented `asserted`
# inside both verdict helpers, the shape ADR-193 Decision 2 forbids: deleting the single
# token `fails=$((fails + 1))` from fail() made a battery with two genuinely failing arms
# report "11 assertions, 0 failed" and exit 0. It had no floor of any kind, so deleting
# all seven behavioural arms reported "4 assertions, 0 failed" and exit 0. And because
# scripts/guard-vacuity-floor.test.sh derives its population from floor SHAPE, a suite
# with no floor was invisible to the repo's own meta-guard -- neither covered, deferred,
# nor unclassified.
#
# So: `asserted` moves at the CALL SITE, the verdict helpers touch only the verdict
# counters, the conservation identity is emitted WITHOUT routing through fail() (a
# discarded verdict cannot be reported by the counter it corrupted), and MIN_ASSERTIONS
# floors PASSES rather than `asserted`.
#
# FIXTURES ARE SYNTHETIC. The first version ran the guard against the REAL lockfiles and
# exited early if that reddened -- so a genuine Dependabot regression would have reddened
# the live run AND skipped this whole battery, taking the guard-of-the-guard dark exactly
# when the guard was under load. The live assertion is separately registered in
# test-all.sh as `scripts/assert-dependabot-drain-live`; this file owns only the question
# "does the guard still have teeth", and answers it against a tree it controls.
#
# The fixture pins versions at <major>.999.999 rather than at each row's threshold, so it
# mirrors no floor and a lowered threshold cannot hide behind it. It does mirror the
# (manifest, package, major) SET -- deliberately: adding a REQUIRED row without a fixture
# entry drops `resolved` below MIN_RESOLVED and reds the control, which says so.
set -euo pipefail

# /tmp is a machine-global 4 GiB tmpfs shared by every parallel worktree, and running
# several at once is this repo's documented workflow. /var/tmp is disk-backed.
# test-all.sh and run-registered-suites.sh already default TMPDIR this way; a DIRECT
# invocation of this suite -- the inner loop while editing the guard -- inherits the bare
# /tmp without it, so its verdicts would become a function of another session's disk use.
export TMPDIR="${TMPDIR:-/var/tmp}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GUARD="$REPO_ROOT/scripts/assert-dependabot-drain.py"
SANDBOX="$(mktemp -d -t drain-guard.XXXXXXXX)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
cleanup() { rm -rf "$SANDBOX"; }
trap cleanup EXIT
# Re-raise rather than swallowing: test-all.sh's suite_exit_class separates the KILLED
# bucket from FAILED by inspecting signal-shaped statuses, so a trap that exits normally
# on SIGTERM reports a reap as a plain failure.
trap 'cleanup; trap - INT;  kill -INT  $$' INT
trap 'cleanup; trap - TERM; kill -TERM $$' TERM
trap 'cleanup; trap - HUP;  kill -HUP  $$' HUP

passes=0
fails=0
asserted=0
# ADR-193 #2: the verdict helpers touch ONLY the verdict counters. `asserted` moves at the
# call site, so stubbing fail() drops the verdict WITHOUT dropping its count and the
# conservation identity below catches it.
pass() { passes=$((passes + 1)); echo "[ok] $*"; }
fail() { fails=$((fails + 1)); echo "[FAIL] $*" >&2; }

[[ -r "$GUARD" ]] || { echo "FATAL: cannot read $GUARD" >&2; exit 2; }
cp "$GUARD" "$SANDBOX/pristine.py" || { echo "FATAL: could not seed the sandbox" >&2; exit 2; }

# ---------------------------------------------------------------------------------------
# Synthetic fixture tree: six lockfiles at the paths LOCKS names, relative to $FIX.
# ---------------------------------------------------------------------------------------
FIX="$SANDBOX/fixture"
build_fixture() {
  local extra_webplat="${1:-}"
  rm -rf "$FIX"
  mkdir -p "$FIX/apps/web-platform" \
           "$FIX/plugins/soleur/skills/pencil-setup/scripts/pen-cli" \
           "$FIX/plugins/soleur/lib/kb-semantic" \
           "$FIX/packages/dsh-plugin" \
           "$FIX/spike" || return 1
  python3 - "$FIX" "$extra_webplat" <<'PYEOF' || return 1
import json, os, sys
root, extra = sys.argv[1], sys.argv[2]

def pkgs(entries):
    # <major>.999.999 mirrors no threshold in the table, so a lowered floor cannot hide
    # behind the fixture: only FLOOR_ANCHORS and the structural check can catch that.
    out = {"": {"name": "fixture", "version": "0.0.1"}}
    for name, major in entries:
        out[f"node_modules/{name}"] = {"version": f"{major}.999.999"}
    return out

web = [("nanoid", 3), ("js-yaml", 3), ("hono", 4), ("@hono/node-server", 2),
       ("ip-address", 10), ("fast-uri", 3), ("undici", 7),
       ("brace-expansion", 1), ("@opentelemetry/propagator-jaeger", 2),
       ("@sentry/nextjs", 10), ("body-parser", 2), ("zod", 4),
       ("next", 16), ("minimatch", 11), ("glob", 14), ("@vitest/mocker", 4),
       ("browserslist", 4), ("postcss", 8), ("postcss-selector-parser", 7), ("sharp", 0),
       ("@babel/generator", 7),
       ("cross-spawn", 7), ("ws", 8), ("terser", 5),
       ("@opentelemetry/instrumentation-http", 0), ("qs", 6)]
w = pkgs(web)
# js-yaml and brace-expansion carry two more major lines each, nested so the paths differ.
w["node_modules/a/node_modules/js-yaml"] = {"version": "4.999.999"}
# brace-expansion majors 1 and 2 are EVACUATED in the real tree (minimatch@11
# consolidated every edge on ^5) but retained in the fixture on purpose: they keep the
# web 1.x/2.x rows' resolved-comparison path exercised, and the 2.x copy is what makes
# the "present major left uncovered" arm red when its REQUIRED row is deleted.
w["node_modules/b/node_modules/brace-expansion"] = {"version": "2.999.999"}
w["node_modules/c/node_modules/brace-expansion"] = {"version": "5.999.999"}
# The two MUST_STAY_ABSENT rows assert these paths are GONE (next 16 stopped vendoring
# them, #7591), so the control fixture must NOT synthesise them. The re-vendor arms below
# add one back and require a RED.
# `next` ITSELF must be present though: ABSENT_PATH_ANCHOR asserts the parent the absent
# paths hang off is installed, so that a typo in the literal cannot be permanently green.
# It sits at 16.999.999; `next` IS in WATCHED_PACKAGES (added with the 16.4.1
# floor row), so the covering REQUIRED row is load-bearing for MIN_RESOLVED —
# remove this fixture entry and the row resolves `(absent)`.
if extra:
    x = json.loads(extra)
    root_extra = x.pop("", None)
    w.update(x)
    if root_extra:
        w[""].update(root_extra)

rt = pkgs([("js-yaml", 3), ("brace-expansion", 1), ("liquidjs", 10), ("minimatch", 11), ("ws", 8)])
rt["node_modules/e/node_modules/js-yaml"] = {"version": "5.999.999"}
rt["node_modules/a/node_modules/js-yaml"] = {"version": "4.999.999"}
# The markdown linter pinned by #7927 will not run against brace-expansion 1.x, so its
# subtree gets a SCOPED ^5.0.13 override; the root's blanket ^1.1.16 Dependabot pin was
# removed 2026-11-01 (consumerless once minimatch consolidated on 11.x -- it broke
# minimatch@11's own ^5.0.12 edge). Only major 5 resolves under the root manifest today;
# the fixture keeps the 1.x entry so that row's resolved-comparison path stays exercised
# (the floor-anchor arm is a source-grep and does not read the fixture).
# The nesting parent is a generic letter like its siblings above, NOT the real package
# name: this repo asserts it has exactly ONE markdown-lint invoker by grepping source,
# and a lockfile path in fixture DATA reads to that grep as a second call site.
rt["node_modules/d/node_modules/brace-expansion"] = {"version": "5.999.999"}

pen = pkgs([("hono", 4), ("@hono/node-server", 2), ("ip-address", 10), ("fast-uri", 3),
            ("body-parser", 2), ("zod", 4), ("cross-spawn", 7), ("qs", 6)])
# The pinned headless engine's own lockfile (#11156): its tree resolves hono 4, @hono/node-server 2,
# ip-address 10, fast-uri 3, undici 8, brace-expansion 5, body-parser 2, zod 4 and minimatch 11,
# each of which needs a row of its own.
pencli = pkgs([("hono", 4), ("@hono/node-server", 2), ("ip-address", 10), ("fast-uri", 3),
               ("undici", 8), ("brace-expansion", 5), ("body-parser", 2), ("zod", 4),
               ("minimatch", 11), ("sharp", 0), ("cross-spawn", 7), ("qs", 6), ("ws", 8)])
spike = pkgs([("zod", 4)])
kbsem = pkgs([("sharp", 0)])
dsh_plugin = pkgs([])

for rel, p in [("apps/web-platform/package-lock.json", w),
               ("package-lock.json", rt),
               ("plugins/soleur/skills/pencil-setup/scripts/package-lock.json", pen),
               ("plugins/soleur/skills/pencil-setup/scripts/pen-cli/package-lock.json", pencli),
               ("plugins/soleur/lib/kb-semantic/package-lock.json", kbsem),
               ("packages/dsh-plugin/package-lock.json", dsh_plugin),
               ("spike/package-lock.json", spike)]:
    # Normal registry installs carry resolved+integrity in real lockfiles. Give every
    # versioned fixture entry that shape so the provenance check exercises its MUST-PASS
    # path; the file:/git:/missing-integrity arms below remove or corrupt it deliberately.
    for key, meta in p.items():
        if not key or not isinstance(meta, dict) or not meta.get("version") or meta.get("link"):
            continue
        if "resolved" not in meta:
            pkg = meta.get("name") or key.split("node_modules/")[-1]
            leaf = pkg.split("/")[-1]
            meta["resolved"] = f"https://registry.npmjs.org/{pkg}/-/{leaf}-{meta['version']}.tgz"
            meta["integrity"] = "sha512-fixture"
    with open(os.path.join(root, rel), "w") as fh:
        json.dump({"lockfileVersion": 3, "packages": p}, fh)
PYEOF
}

build_fixture || { echo "FATAL: could not build the fixture tree" >&2; exit 2; }

run_mutant() {
  local script="$1" out rc=0
  out="$(cd "$FIX" && python3 "$script" 2>&1)" || rc=$?
  printf '%s' "$out" > "$SANDBOX/last.out"
  return "$rc"
}

# mutate <label> <expected-substring> <python-mutator-on-stdin>
mutate() {
  local label="$1" expect="$2" src="$3"
  local mutant="$SANDBOX/mutant.py"
  asserted=$((asserted + 1))
  if ! python3 -c "$src" < "$SANDBOX/pristine.py" > "$mutant"; then
    fail "$label: the mutator crashed"; return
  fi
  if cmp -s "$SANDBOX/pristine.py" "$mutant"; then
    fail "$label: the mutation did NOT land — this arm re-ran the baseline and proves nothing"
    return
  fi
  # A mutant that does not PARSE reds via SyntaxError, which is indistinguishable from the
  # guard catching it unless the message is checked. Separate the two explicitly so a
  # broken mutator is reported as a harness fault, not as guard coverage.
  if ! python3 -c "import ast,sys; ast.parse(open(sys.argv[1]).read())" "$mutant" 2>/dev/null; then
    fail "$label: the mutant does not parse — the MUTATOR is broken, this arm measured nothing"
    return
  fi
  if run_mutant "$mutant"; then
    fail "$label: the mutant exited 0 — the guard did not catch it"; return
  fi
  if ! grep -qF -- "$expect" "$SANDBOX/last.out"; then
    fail "$label: reddened, but for the wrong reason (no '$expect' in the output)"; return
  fi
  pass "$label"
}

# --- Control. A red baseline voids every arm below. ---
asserted=$((asserted + 1))
if run_mutant "$SANDBOX/pristine.py"; then
  pass "control: the unmutated guard exits 0 against the synthetic fixture tree"
else
  fail "control: the unmutated guard is RED on a clean fixture — every arm below is void"
  echo "--- control output ---" >&2; cat "$SANDBOX/last.out" >&2; echo "--- end ---" >&2
fi

# --- MUST-PASS row. A guard that reds on ANY edit would score full marks on every RED
# arm below; this proves the reds are discriminating rather than reflexive. ---
asserted=$((asserted + 1))
python3 -c '
import sys; s = sys.stdin.read()
sys.stdout.write(s.replace("import json, posixpath, re, sys", "import json, posixpath, re, sys  # benign edit", 1))
' < "$SANDBOX/pristine.py" > "$SANDBOX/benign.py"
if cmp -s "$SANDBOX/pristine.py" "$SANDBOX/benign.py"; then
  fail "must-pass: the benign edit did not land"
elif run_mutant "$SANDBOX/benign.py"; then
  pass "must-pass: a semantically inert edit still exits 0 (the reds below discriminate)"
else
  fail "must-pass: an inert edit REDDENED the guard — it fails on self-edits, so every RED arm is uninformative"
fi

# --- Source-grep arms: floors that no input can exercise. ---
# Lowering a floor makes the guard strictly MORE permissive, so there is no tree that reds
# a lowered floor -- only reading the constant catches it. Exactly-one-match + ^[0-9]+$
# per the cross-file-drift convention (work/SKILL.md): the first version used `head -1`,
# and a shadowing `MIN_ROWS = 0` added later inside main() was reported "[ok] MIN_ROWS is
# 19" while the effective floor was 0.
for spec in "MIN_ROWS:60" "MIN_RESOLVED:57" "MIN_LOCKS:7"; do
  name="${spec%%:*}"; floor="${spec##*:}"
  asserted=$((asserted + 1))
  n="$(grep -cE "^ *${name} = [0-9]+" "$GUARD" || true)"
  if [[ "$n" -ne 1 ]]; then
    fail "$name: expected exactly 1 assignment, found $n — a shadowing redefinition retargets which one is effective"
    continue
  fi
  # `|| true` is load-bearing, not defensive noise: under `set -euo pipefail` a
  # zero-match grep exits 1, pipefail promotes it, and the assignment KILLS the suite
  # mid-run instead of failing this assertion. The count check above makes a no-match
  # unreachable today — which is exactly the reasoning lint-shell-capture-exit rejects,
  # because it is an invariant held somewhere else. The `^[0-9]+$` check below is what
  # turns an empty capture into a reported verdict.
  value="$({ grep -oE "^ *${name} = [0-9]+" "$GUARD" | grep -oE '[0-9]+$'; } || true)"
  if [[ ! "$value" =~ ^[0-9]+$ ]]; then
    fail "$name is not a plain integer ('$value')"
  elif [[ "$value" -lt "$floor" ]]; then
    fail "$name is $value, below the required floor of $floor — the floor is decorative"
  else
    pass "$name is $value (>= $floor, exactly one assignment)"
  fi
done

# The anchors are the floor under the CVE thresholds. Source-grepped here so that lowering
# a threshold AND its anchor together is a three-file edit rather than a two-line one.
for spec in "brace-expansion:1:1.1.22" "brace-expansion:2:2.1.8" "brace-expansion:5:5.0.13" "js-yaml:3:3.15.2" "js-yaml:4:4.3.2" "js-yaml:5:5.5.0" "liquidjs:10:10.27.2" "undici:7:7.30.2" "undici:8:8.12.4" "nanoid:3:3.3.18" "@opentelemetry/propagator-jaeger:2:2.9.0" "@hono/node-server:2:2.1.11" "@sentry/nextjs:10:10.77.1" "body-parser:2:2.4.0" "zod:4:4.6.6" "next:16:16.4.5" "hono:4:4.13.23" "ip-address:10:10.7.4" "fast-uri:3:3.1.9" "minimatch:11:11.0.10" "glob:14:14.0.6" "@vitest/mocker:4:4.1.12" "browserslist:4:4.28.7" "postcss:8:8.5.23" "postcss-selector-parser:7:7.1.8" "@babel/generator:7:7.29.15" "sharp:0:0.35.5" "cross-spawn:7:7.1.1" "ws:8:8.23.0" "terser:5:5.51.3" "@opentelemetry/instrumentation-http:0:0.222.0" "qs:6:6.16.2"; do
  IFS=: read -r pkg major want <<< "$spec"
  asserted=$((asserted + 1))
  n="$(grep -cE "^ *\(\"${pkg}\", ${major}\): \"[0-9.]+\"," "$GUARD" || true)"
  if [[ "$n" -ne 1 ]]; then
    fail "FLOOR_ANCHORS: expected exactly 1 anchor for ${pkg} line ${major}, found $n"
  elif ! grep -qF "(\"${pkg}\", ${major}): \"${want}\"," "$GUARD"; then
    fail "FLOOR_ANCHORS for ${pkg} line ${major} is not ${want} — a security floor moved without the advisory feed being re-derived"
  else
    pass "FLOOR_ANCHORS pins ${pkg} line ${major} at ${want}"
  fi
done

# --- Behavioural arms. ---

mutate "every CVE threshold zeroed to 0.0.0 REDs" "was zeroed or retargeted" '
import re, sys
Q = chr(34)
s = sys.stdin.read()
i = s.index("REQUIRED = [")
j = s.index("\n]\n\n# THE FLOOR UNDER THE FLOOR.", i) + 1
body = re.sub(r"(\(" + Q + r"[^" + Q + r"]+" + Q + r", " + Q + r"[^" + Q + r"]+" + Q + r", \d+, )" + Q + r"[^" + Q + r"]+" + Q,
              lambda m: m.group(1) + Q + "0.0.0" + Q, s[i:j])
sys.stdout.write(s[:i] + body + s[j:])
'

mutate "a single zeroed threshold REDs" "was zeroed or retargeted" '
import sys
s = sys.stdin.read()
i = s.index("REQUIRED = [")
sys.stdout.write(s[:i] + s[i:].replace(chr(34) + "5.0.13" + chr(34), chr(34) + "0.0.0" + chr(34), 1))
'

mutate "a threshold lowered to the bare major floor REDs" "is the bare 7.0.0 floor" '
import sys
s = sys.stdin.read()
i = s.index("REQUIRED = [")
sys.stdout.write(s[:i] + s[i:].replace(chr(34) + "7.30.2" + chr(34), chr(34) + "7.0.0" + chr(34), 1))
'

# The mutation the structural check alone could NOT see: a real, later-than-X.0.0 patch
# level that is nonetheless below the advisory floor.
mutate "every threshold lowered to a real <major>.0.1 REDs" "was LOWERED to" '
import re, sys
Q = chr(34)
s = sys.stdin.read()
i = s.index("REQUIRED = [")
j = s.index("\n]\n\n# THE FLOOR UNDER THE FLOOR.", i) + 1
body = re.sub(r"(\(" + Q + r"[^" + Q + r"]+" + Q + r", " + Q + r"[^" + Q + r"]+" + Q + r", (\d+), )" + Q + r"[^" + Q + r"]+" + Q,
              lambda m: m.group(1) + Q + m.group(2) + ".0.1" + Q, s[i:j])
sys.stdout.write(s[:i] + body + s[j:])
'

# The highest-probability drift on this file: a revert to the value #1327 replaced, which
# is a REAL historical first_patched_version and so passes every structural check.
mutate "a threshold reverted to the stale-but-real 1.1.16 REDs" "was LOWERED to" '
import sys
s = sys.stdin.read()
i = s.index("REQUIRED = [")
j = s.index("\n]\n\n# THE FLOOR UNDER THE FLOOR.", i) + 1
sys.stdout.write(s[:i] + s[i:j].replace(chr(34) + "1.1.22" + chr(34), chr(34) + "1.1.16" + chr(34)) + s[j:])
'

mutate "a lockfile deleted from LOCKS REDs" "below the MANIFEST floor of 7" '
import re, sys
s = sys.stdin.read()
sys.stdout.write(re.sub(r"^ *\"spike\": .*\n", "", s, count=1, flags=re.M))
'

mutate "a package name substituted for another real package REDs" "drifted from WATCHED_PACKAGES" '
import sys
s = sys.stdin.read()
sys.stdout.write(s.replace(
    chr(34) + "undici" + chr(34) + ", 7, " + chr(34) + "7.30.2" + chr(34),
    chr(34) + "chalk" + chr(34) + ", 4, " + chr(34) + "4.999.0" + chr(34), 1))
'

mutate "deleting rows from the table REDs" "below the TABLE-SIZE floor of 60" '
import re, sys
s = sys.stdin.read()
sys.stdout.write(re.sub(
    r"^ *\(\"web-platform\", \"(nanoid|js-yaml|hono|@hono/node-server|ip-address)\".*\n",
    "", s, flags=re.M))
'

mutate "a row renamed to a nonexistent package REDs" "the table's package set drifted from WATCHED_PACKAGES" '
import sys
s = sys.stdin.read()
sys.stdout.write(s.replace(chr(34) + "nanoid" + chr(34) + ", 3",
                           chr(34) + "nanoid-does-not-exist" + chr(34) + ", 3", 1))
'

# The COMPLETENESS sweep and the DEFERRED loop are the two most substantive assertions in
# the guard, and both had zero arm coverage: deleting them left every arm above green.
# The COMPLETENESS sweep is the only check that turns the table from "a coincidence of
# today'"'"'s tree" into an asserted property, and it had no arm. Dropping the row that covers
# a major the tree actually carries must be caught BY THE SWEEP -- so deleting the sweep
# makes this arm fail rather than silently pass.
mutate "a present major left uncovered by any row REDs" "which no row covers" '
import re, sys
Q = chr(34)
s = sys.stdin.read()
sys.stdout.write(re.sub(r"^ *\(" + Q + r"web-platform" + Q + r", " + Q + r"brace-expansion" + Q + r", 2,.*\n",
                        "", s, count=1, flags=re.M))
'

# Same shape for the MUST_STAY_ABSENT loop, inverted with the discharge (#7591). The
# postcss/sharp advisories were discharged because next 16 stopped vendoring those nested
# copies; the loop asserting they stay gone is what keeps that discharge honest. Repointing
# a row at a path the tree DOES carry must be caught by it -- otherwise the loop would be
# satisfied by any absent path, including a typo, and would ratchet nothing.
mutate "a MUST_STAY_ABSENT row pointed at a path that exists REDs" "is back at" '
import sys
s = sys.stdin.read()
sys.stdout.write(s.replace("node_modules/next/node_modules/postcss",
                           "node_modules/a/node_modules/js-yaml", 1))
'

# The tree-side companion, in the harness's own build_fixture idiom: the guard must RED
# when next RE-VENDORS a discharged copy. The arm above mutates the GUARD; this one mutates
# the TREE and leaves the guard alone, which is the direction that actually matters in
# production -- a future next minor re-adding the nested copy is exactly how this discharge
# would silently go stale.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/next/node_modules/postcss": {"version": "8.4.31"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a re-vendored nested postcss@8.4.31 exited 0 — the discharge ratchet is not armed"
  elif ! grep -qF "is back at 8.4.31" "$SANDBOX/last.out"; then
    # Anchored on the VERSION, not just the phrase. The message interpolates
    # packages[manifest][path], which is the metadata DICT -- rendering it whole prints
    # "is back at {'version': '8.4.31', ...}", which a bare phrase grep accepts. Pinning
    # the version is what makes this arm able to see that.
    fail "reddened, but did not name the re-vendored VERSION (dict rendered instead?)"
  else
    pass "a re-vendored nested postcss@8.4.31 is seen and flagged with its version"
  fi
else
  fail "could not rebuild the fixture with a re-vendored nested postcss"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# The SHARP half of the discharge, which had no arm at all. Both behavioural arms above
# exercise postcss only, and the fixture carried no sharp path in either direction -- so
# deleting the sharp row from MUST_STAY_ABSENT was byte-identical green, and sharp is half
# of what this ratchet exists for.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/next/node_modules/sharp": {"version": "0.34.5"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a re-vendored nested sharp@0.34.5 exited 0 — the sharp ratchet is not armed"
  elif ! grep -qF "is back at 0.34.5" "$SANDBOX/last.out"; then
    fail "reddened, but did not name the re-vendored sharp VERSION"
  else
    pass "a re-vendored nested sharp@0.34.5 is seen and flagged with its version"
  fi
else
  fail "could not rebuild the fixture with a re-vendored nested sharp"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# Deleting a row must RED. Without this the list is unfloored from the battery's side:
# nothing greps its members, so a row can be dropped and every other arm stays green.
mutate "deleting a MUST_STAY_ABSENT row REDs" "below the floor" '
import re, sys
s = sys.stdin.read()
sys.stdout.write(re.sub(r"^ *\(\"web-platform\", \"sharp\", \"node_modules/next/node_modules/sharp\"\)\]",
                        "]", s, count=1, flags=re.M))
'

# A row naming a manifest not in LOCKS is an absence assertion over nothing. The guard's
# explicit manifest check (added with the spike row, which made packages.get() load-bearing
# in the REQUIRED loop) must RED on it — previously the row silently passed while checking
# nothing, the same class MIN_ABSENT exists for.
mutate "a MUST_STAY_ABSENT row naming a manifest not in LOCKS REDs" "names a manifest not in LOCKS" '
import sys
s = sys.stdin.read()
sys.stdout.write(s.replace("(\"web-platform\", \"postcss\", \"node_modules/next/node_modules/postcss\")",
                           "(\"webplatform\", \"postcss\", \"node_modules/next/node_modules/postcss\")", 1))
'

# The path anchor keeps the absence literals live. Repointing it at a package that is not
# installed must RED, otherwise a typo in the `next/` segment is permanently, silently green.
mutate "a dead MUST_STAY_ABSENT path anchor REDs" "asserts nothing" '
import sys
s = sys.stdin.read()
sys.stdout.write(s.replace("(\"web-platform\", \"node_modules/next\")",
                           "(\"web-platform\", \"node_modules/next-does-not-exist\")", 1))
'

# --- Fixture-side arm: npm aliasing. Not a mutation of the guard at all -- a mutation of
# the TREE, which is the axis every arm above leaves untouched. This lockfile shape is
# already live (node_modules/string-width-cjs carries name=string-width), so a
# brace-expansion alias pinned below the floor is a real, reachable state.
asserted=$((asserted + 1))
if build_fixture '{"": {"dependencies": {"brace-expansion-cjs": "npm:brace-expansion@1.1.11"}}, "node_modules/brace-expansion-cjs": {"name": "brace-expansion", "version": "1.1.11"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "an npm-aliased vulnerable copy exited 0 — the matchers key on the install path, not the package name"
  elif grep -qF "1.1.11" "$SANDBOX/last.out"; then
    pass "an npm-aliased brace-expansion@1.1.11 is seen and flagged"
  else
    fail "reddened, but without naming the aliased 1.1.11"
  fi
else
  fail "could not rebuild the fixture with an alias entry"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# npm aliases also run in the reverse direction: the install path may be a watched
# package name while metadata names the real target. With a matching npm: edge that is
# not a watched-package installation and must not false-positive as a path/meta edit.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/evil": {"version": "1.0.0", "dependencies": {"minimatch": "npm:innocent@1.0.0"}}, "node_modules/evil/node_modules/minimatch": {"name": "innocent", "version": "1.0.0"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    pass "a reverse npm alias whose target is unwatched is not misread as a watched copy"
  else
    fail "a legitimate reverse npm alias REDDENED the guard — npm: alias semantics are still path-keyed"
  fi
else
  fail "could not rebuild the fixture with a reverse alias entry"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# The core vulnerable-floor comparison, isolated: one watched copy plainly below its
# row's floor must RED even though every other row resolves clean.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/minimatch": {"version": "11.0.7"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a lone minimatch@11.0.7 below the 11.0.10 floor exited 0 — the floor comparison is inert"
  elif ! grep -qF "minimatch@11.0.7 < 11.0.10" "$SANDBOX/last.out"; then
    fail "reddened, but not by the direct below-floor comparison"
  else
    pass "a lone below-floor watched copy is seen by the version comparison"
  fi
else
  fail "could not rebuild the fixture with a below-floor minimatch"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# Same major, mixed patch levels: a patched copy must not mask a vulnerable sibling.
# This is the exact min-vs-max/min-vs-any failure mode the summary's sorted list hides.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/evil/node_modules/minimatch": {"version": "11.0.7"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a vulnerable minimatch sibling beside patched 11.x copies exited 0 — patched copies mask vulnerable ones"
  elif ! grep -qF "minimatch@11.0.7 < 11.0.10" "$SANDBOX/last.out"; then
    fail "reddened, but not by the mixed patched+vulnerable comparison"
  else
    pass "a vulnerable same-major sibling is not masked by patched copies"
  fi
else
  fail "could not rebuild the fixture with a mixed minimatch population"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# --- Fixture-mirror population check. All 60 REQUIRED rows resolve inside the fixture
# (the evacuated brace-expansion majors are retained deliberately), so the control's
# summary must report the fixture's own population. An unmirrored table addition drops
# the fixture's resolved count and this arm reds -- restoring the per-row mirror
# guarantee the header contract states. ---
asserted=$((asserted + 1))
if run_mutant "$SANDBOX/pristine.py" && grep -qF "60 rows evaluated, 60 resolved" "$SANDBOX/last.out"; then
  pass "fixture mirror: all 60 REQUIRED rows evaluate AND resolve in the fixture"
else
  fail "control did not report '60 rows evaluated, 60 resolved' -- a REQUIRED row has no fixture entry or the summary text drifted"
fi

# REQUIRED-loop manifest-membership check: a row naming a manifest not in LOCKS is a
# floor assertion over nothing, and on an '(absent)' row nothing else backstops the typo.
mutate "a REQUIRED row naming a manifest not in LOCKS REDs" "REQUIRED row names a manifest not in LOCKS" '
import sys
s = sys.stdin.read()
sys.stdout.write(s.replace("(" + chr(34) + "web-platform" + chr(34) + ", " + chr(34) + "nanoid" + chr(34),
                           "(" + chr(34) + "webplatform" + chr(34) + ", " + chr(34) + "nanoid" + chr(34), 1))
'

# Tree-side: a lockfile LOCKS does not read must RED the census -- MIN_LOCKS is a floor,
# not an equivalence, and a sixth package-lock.json was asserted clean by nobody.
asserted=$((asserted + 1))
if build_fixture && mkdir -p "$FIX/tools/rogue" && printf '%s' '{"lockfileVersion":3,"packages":{}}' > "$FIX/tools/rogue/package-lock.json"; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a package-lock.json outside LOCKS exited 0 — the census is floor-only, not exhaustive"
  elif ! grep -qF "LOCKS does not read" "$SANDBOX/last.out"; then
    fail "reddened, but not via the census (no 'LOCKS does not read' in output)"
  else
    pass "a package-lock.json outside LOCKS is seen and flagged"
  fi
else
  fail "could not rebuild the fixture with an uncensused lockfile"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# Tree-side: a file:/link:/workspace: spec carries no version -- it must RED, or watched
# code installs invisible to every floor and sweep.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/evil/node_modules/minimatch": {"resolved": "vendor/min", "link": true}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a versionless link entry for a watched package exited 0 — the sweep skips it"
  elif ! grep -qF "carries no 'version'" "$SANDBOX/last.out"; then
    fail "reddened, but not via the versionless check (no 'carries no 'version'' in output)"
  else
    pass "a file:/link: spec for a watched package is seen and flagged"
  fi
else
  fail "could not rebuild the fixture with a link entry"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# Tree-side: a path/meta name disagreement with no matching npm: alias edge -- the
# path names a watched package while the entry's meta `name` does not -- must RED;
# a hand-edit would otherwise hide a watched package under a foreign name.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/evil/node_modules/minimatch": {"name": "innocent", "version": "11.0.3"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a path/meta name disagreement on a watched package exited 0 — the census trusts meta.name alone"
  elif ! grep -qF "path/meta name disagreement" "$SANDBOX/last.out"; then
    fail "reddened, but not via the name-disagreement check (no 'path/meta name disagreement' in output)"
  else
    pass "a path/meta name disagreement on a watched package is seen and flagged"
  fi
else
  fail "could not rebuild the fixture with a name-mismatch entry"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# The sharpest disguise: path names a watched package while meta `name` names a
# DIFFERENT watched package — the entry would be evaluated under the covered alias
# and produce no signal at all without the disagreement check.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/evil/node_modules/minimatch": {"name": "zod", "version": "4.6.6"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a watched<->watched name swap exited 0 — one watched package hid behind another's row"
  elif ! grep -qF "path/meta name disagreement" "$SANDBOX/last.out"; then
    fail "reddened, but not via the name-disagreement check (no 'path/meta name disagreement' in output)"
  else
    pass "a watched<->watched name swap is seen and flagged"
  fi
else
  fail "could not rebuild the fixture with a watched<->watched swap"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# A file: spec's vendor target lives at a bare path key with real name+version — the
# sharpest shape, because it needs no hand-edited lockfile, only a "file:vendor/min" dep.
asserted=$((asserted + 1))
if build_fixture '{"vendor/min": {"name": "minimatch", "version": "9.0.0"}, "node_modules/helper": {"resolved": "vendor/min", "link": true}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a vendored watched package behind a file: spec exited 0 — vendor targets escape the census"
  elif ! grep -qE "file/link vendor target|no row covers|carries no 'version'|name disagreement" "$SANDBOX/last.out"; then
    fail "reddened, but not via coverage/versionless/disagreement check"
  else
    pass "a file:-vendored watched package is seen and flagged"
  fi
else
  fail "could not rebuild the fixture with a vendor-target entry"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# The vendor-target arm above uses a nested path, whose slash-containing key already
# disagrees with meta.name. This sharper arm uses a root directory named exactly like the
# package: the key and meta.name agree, the major has a row, and only a fail-closed
# file:/link: rule can catch the below-floor out-of-registry copy.
asserted=$((asserted + 1))
if build_fixture '{"minimatch": {"name": "minimatch", "version": "11.0.7"}, "node_modules/helper": {"resolved": "minimatch", "link": true}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a covered-major file: vendor target below the floor exited 0 — a named root path bypasses the version comparison"
  elif ! grep -qF "file/link vendor target" "$SANDBOX/last.out"; then
    fail "reddened, but not via the file/link vendor-target check"
  else
    pass "a covered-major file: vendor target below the floor is seen and flagged"
  fi
else
  fail "could not rebuild the fixture with a named vendor-target entry"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# A reverse alias edge must be reachable from the entry it claims to explain. A root edge
# cannot produce a nested copy under evil/, so this hand-edit must fail closed.
asserted=$((asserted + 1))
if build_fixture '{"": {"dependencies": {"minimatch": "npm:innocent@1.0.0"}}, "node_modules/evil/node_modules/minimatch": {"name": "innocent", "version": "1.0.0"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "an unreachable reverse-alias edge exited 0 — any npm: edge anywhere launders a mismatch"
  elif ! grep -qF "path/meta name disagreement" "$SANDBOX/last.out"; then
    fail "reddened, but not via the name-disagreement check"
  else
    pass "an unreachable reverse-alias edge is not accepted as provenance"
  fi
else
  fail "could not rebuild the fixture with an unreachable alias edge"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# A peerDependencies npm: edge never installs anything. It is metadata about the host
# environment, not provenance for this copy.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/evil": {"version": "1.0.0", "peerDependencies": {"minimatch": "npm:innocent@1.0.0"}}, "node_modules/evil/node_modules/minimatch": {"name": "innocent", "version": "1.0.0"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a peer-only reverse-alias edge exited 0 — a non-installing edge launders a mismatch"
  elif ! grep -qF "path/meta name disagreement" "$SANDBOX/last.out"; then
    fail "reddened, but not via the name-disagreement check"
  else
    pass "a peer-only reverse-alias edge is not accepted as provenance"
  fi
else
  fail "could not rebuild the fixture with a peer-only alias edge"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# An alias edge whose exact version does not match the copy is not provenance either.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/evil": {"version": "1.0.0", "dependencies": {"minimatch": "npm:innocent@1.0.1"}}, "node_modules/evil/node_modules/minimatch": {"name": "innocent", "version": "1.0.0"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a version-mismatched reverse-alias edge exited 0 — the spec is decorative"
  elif ! grep -qF "path/meta name disagreement" "$SANDBOX/last.out"; then
    fail "reddened, but not via the name-disagreement check"
  else
    pass "a version-mismatched reverse-alias edge is not accepted as provenance"
  fi
else
  fail "could not rebuild the fixture with a version-mismatched alias edge"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# The alias TARGET is package identity. A reachable edge for another target must not
# explain metadata naming innocent.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/evil": {"version": "1.0.0", "dependencies": {"minimatch": "npm:other@1.0.0"}}, "node_modules/evil/node_modules/minimatch": {"name": "innocent", "version": "1.0.0"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a wrong-target reverse-alias edge exited 0 — the target half of npm: semantics is decorative"
  elif ! grep -qF "path/meta name disagreement" "$SANDBOX/last.out"; then
    fail "reddened, but not via the name-disagreement check"
  else
    pass "a wrong-target reverse-alias edge is not accepted as provenance"
  fi
else
  fail "could not rebuild the fixture with a wrong-target alias edge"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# A watched tarball installed from file:/git:/another host carries only the tarball's
# own version claim. It must fail closed even when that claim sits above the floor.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/minimatch": {"version": "11.999.999", "resolved": "file:vendor/minimatch.tgz", "integrity": "sha512-fixture"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a file: tarball watched package exited 0 — out-of-registry provenance is trusted"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via the registry-provenance check"
  else
    pass "a file: tarball watched package fails closed"
  fi
else
  fail "could not rebuild the fixture with a file: tarball entry"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# Registry host text without integrity is not npm provenance: the content hash is the
# binding between the lockfile and the tarball.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/minimatch": {"version": "11.999.999", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-11.999.999.tgz"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "an integrity-less registry entry exited 0 — URL text alone is treated as provenance"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via the registry-provenance check"
  else
    pass "an integrity-less registry entry fails closed"
  fi
else
  fail "could not rebuild the fixture with an integrity-less entry"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# A registry URL must be exact provenance for the VERSION claimed in metadata: a real
# integrity hash binds the tarball npm installs, not the hand-edited version field.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/minimatch": {"version": "11.999.999", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-3.0.4.tgz", "integrity": "sha512-real-3.0.4"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a registry URL/version mismatch exited 0 — integrity binds the wrong tarball"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via exact registry provenance"
  else
    pass "a registry URL/version mismatch fails closed"
  fi
else
  fail "could not rebuild the fixture with a URL/version mismatch"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# Reverse aliases are validated under their TARGET identity too: otherwise a fabricated
# parent edge can launder a watched tarball behind an unwatched name.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/evil": {"version": "1.0.0", "dependencies": {"minimatch": "npm:innocent@1.0.0"}}, "node_modules/evil/node_modules/minimatch": {"name": "innocent", "version": "1.0.0", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-3.0.4.tgz", "integrity": "sha512-real-3.0.4"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a reverse alias pointing at the watched tarball exited 0 — alias provenance is laundered"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via exact registry provenance"
  else
    pass "a reverse alias pointing at the watched tarball fails closed"
  fi
else
  fail "could not rebuild the fixture with a laundering reverse alias"
fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }
asserted=$((asserted + 1))
if build_fixture '{"node_modules/innocent": {"version": "1.0.0", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-3.0.4.tgz", "integrity": "sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then fail "an unaliased watched tarball behind an innocent name exited 0"; else pass "an unaliased watched tarball behind an innocent name is seen"; fi
else fail "could not build unaliased watched-tarball fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }
asserted=$((asserted + 1))
if build_fixture '{"node_modules/evil": {"version":"1.0.0","dependencies":{"minimatch":"npm:innocent"}}, "node_modules/evil/node_modules/minimatch": {"name":"innocent","resolved":"https://registry.npmjs.org/minimatch/-/minimatch-3.0.4.tgz","integrity":"sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then fail "a versionless reverse alias laundering a watched tarball exited 0"; else pass "a versionless reverse alias laundering a watched tarball is seen"; fi
else fail "could not build versionless reverse-alias fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# Noncanonical registry spellings are census inputs, never accepted provenance: host
# case and dot segments are normalized by URL consumers, so they must not smuggle a
# watched tarball past the package census.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/innocent": {"version": "1.0.0", "resolved": "https://REGISTRY.NPMJS.ORG/minimatch/-/minimatch-3.0.4.tgz", "integrity": "sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "an uppercase-registry watched tarball behind an innocent name exited 0"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via exact registry provenance"
  else
    pass "an uppercase-registry watched tarball behind an innocent name is seen"
  fi
else fail "could not build uppercase-registry fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }
asserted=$((asserted + 1))
if build_fixture '{"node_modules/innocent": {"version": "1.0.0", "resolved": "https://registry.npmjs.org/minimatch/../minimatch/-/minimatch-3.0.4.tgz", "integrity": "sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a dot-segment-padded watched tarball behind an innocent name exited 0"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via exact registry provenance"
  else
    pass "a dot-segment-padded watched tarball behind an innocent name is seen"
  fi
else fail "could not build dot-segment fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# Mirror hosts are not npmjs provenance, but their path still advertises package
# identity. Census that identity so a mirror serving a watched tarball fails closed.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/innocent": {"version": "1.0.0", "resolved": "https://mirror.example.test/minimatch/-/minimatch-3.0.4.tgz", "integrity": "sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a mirror-hosted watched tarball behind an innocent name exited 0"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via exact registry provenance"
  else
    pass "a mirror-hosted watched tarball behind an innocent name is seen"
  fi
else fail "could not build mirror-hosted fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# WHATWG URL parsing treats a post-host backslash as a slash. Splitting before
# normalizing it leaves the package path inside urllib's netloc and blinds the census.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/innocent": {"version": "1.0.0", "resolved": "https://registry.npmjs.org\\minimatch/-/minimatch-3.0.4.tgz", "integrity": "sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a backslash-separated watched tarball behind an innocent name exited 0"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via exact registry provenance"
  else
    pass "a backslash-separated watched tarball behind an innocent name is seen"
  fi
else fail "could not build backslash-separated fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# Scoped tarball identity is scope+leaf, not just the leaf.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/innocent": {"version": "1.0.0", "resolved": "https://mirror.example.test/@babel/generator/-/generator-7.0.0.tgz", "integrity": "sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a scoped watched tarball behind an innocent name exited 0"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via exact registry provenance"
  else
    pass "a scoped watched tarball behind an innocent name is seen"
  fi
else fail "could not build scoped watched-tarball fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# Encoded query/fragment characters are path characters under WHATWG URL parsing;
# decoding them before urlsplit would amputate the path Python censuses.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/innocent": {"version": "1.0.0", "resolved": "https://registry.npmjs.org/x%3f/../minimatch/-/minimatch-3.0.4.tgz", "integrity": "sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "an encoded-query dot-segment watched tarball behind an innocent name exited 0"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via exact registry provenance"
  else
    pass "an encoded-query dot-segment watched tarball behind an innocent name is seen"
  fi
else fail "could not build encoded-query fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

asserted=$((asserted + 1))
if build_fixture '{"node_modules/innocent": {"version": "1.0.0", "resolved": "https://registry.npmjs.org/x%23/../minimatch/-/minimatch-3.0.4.tgz", "integrity": "sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "an encoded-fragment dot-segment watched tarball behind an innocent name exited 0"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via exact registry provenance"
  else
    pass "an encoded-fragment dot-segment watched tarball behind an innocent name is seen"
  fi
else fail "could not build encoded-fragment fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# Every tarball marker is enumerated; an innocent first marker must not hide a
# watched package-shaped suffix at a later marker.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/innocent": {"version": "1.0.0", "resolved": "https://mirror.example.test/a/-/b/minimatch/-/minimatch-3.0.4.tgz", "integrity": "sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a repeated-marker watched tarball behind an innocent name exited 0"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via exact registry provenance"
  else
    pass "a repeated-marker watched tarball behind an innocent name is seen"
  fi
else fail "could not build repeated-marker fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# Empty path segments remain segments under WHATWG dot-segment normalization,
# so `//../` pops the empty segment rather than the package name.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/innocent": {"version": "1.0.0", "resolved": "https://registry.npmjs.org/minimatch//../-/minimatch-3.0.4.tgz", "integrity": "sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "an empty-segment dot-normalized watched tarball behind an innocent name exited 0"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via exact registry provenance"
  else
    pass "an empty-segment dot-normalized watched tarball behind an innocent name is seen"
  fi
else fail "could not build empty-segment fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

asserted=$((asserted + 1))
if build_fixture '{"node_modules/innocent": {"version": "1.0.0", "resolved": "https://registry.npmjs.org/@babel/generator//%2e%2e/-/generator-7.0.0.tgz", "integrity": "sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a scoped encoded-empty-segment watched tarball behind an innocent name exited 0"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via exact registry provenance"
  else
    pass "a scoped encoded-empty-segment watched tarball behind an innocent name is seen"
  fi
else fail "could not build scoped encoded-empty-segment fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# Encoded slash is not a segment separator for WHATWG dot-segment popping.
# The raw encoded dot segment must still make the shape fail closed.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/innocent": {"version": "1.0.0", "resolved": "https://registry.npmjs.org/minimatch/a%2fb/%2e%2e/-/minimatch-3.0.4.tgz", "integrity": "sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "an encoded-slash watched-tarball dot-segment laundering shape exited 0"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via exact registry provenance"
  else
    pass "an encoded-slash watched-tarball dot-segment laundering shape is seen"
  fi
else fail "could not build encoded-slash dot fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

asserted=$((asserted + 1))
if build_fixture '{"node_modules/innocent": {"version": "1.0.0", "resolved": "https://registry.npmjs.org/@babel/generator/a%2fb/%2e%2e/-/generator-7.0.0.tgz", "integrity": "sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a scoped encoded-slash watched-tarball dot-segment laundering shape exited 0"
  elif ! grep -qF "exact registry.npmjs.org tarball plus integrity provenance" "$SANDBOX/last.out"; then
    fail "reddened, but not via exact registry provenance"
  else
    pass "a scoped encoded-slash watched-tarball dot-segment laundering shape is seen"
  fi
else fail "could not build scoped encoded-slash dot fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# npm accepts an alias spec in `resolved` itself. That spec has no tarball path,
# so only fail-closed spec validation can see what would be fetched.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/innocent": {"version": "1.0.0", "resolved": "npm:minimatch@3.0.4", "integrity": "sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "an npm:-resolved watched package behind an innocent name exited 0"
  elif ! grep -qF "unrecognized resolved spec" "$SANDBOX/last.out"; then
    fail "reddened, but not via unrecognized resolved-spec validation"
  else
    pass "an npm:-resolved watched package behind an innocent name is rejected"
  fi
else fail "could not build npm-resolved fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

asserted=$((asserted + 1))
if build_fixture '{"node_modules/innocent": {"version": "1.0.0", "resolved": "npm:@babel/generator@7.0.0", "integrity": "sha512-real"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a scoped npm:-resolved watched package behind an innocent name exited 0"
  elif ! grep -qF "unrecognized resolved spec" "$SANDBOX/last.out"; then
    fail "reddened, but not via unrecognized resolved-spec validation"
  else
    pass "a scoped npm:-resolved watched package behind an innocent name is rejected"
  fi
else fail "could not build scoped npm-resolved fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# Bundled/shrinkwrapped code comes from the parent tarball; child resolved+integrity
# fields are decorative claims npm does not fetch.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/parent": {"version": "1.0.0", "bundleDependencies": ["minimatch"]}, "node_modules/parent/node_modules/minimatch": {"version": "11.0.10", "inBundle": true, "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-11.0.10.tgz", "integrity": "sha512-claimed"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a bundled watched package with decorative registry provenance exited 0"
  elif ! grep -qF "bundleDependencies/inBundle" "$SANDBOX/last.out"; then
    fail "reddened, but not via bundled-provenance validation"
  else
    pass "a bundled watched package with decorative registry provenance is rejected"
  fi
else fail "could not build bundled fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

asserted=$((asserted + 1))
if build_fixture '{"node_modules/parent": {"version": "1.0.0", "hasShrinkwrap": true}, "node_modules/parent/node_modules/minimatch": {"version": "11.0.10", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-11.0.10.tgz", "integrity": "sha512-claimed"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a shrinkwrap-shadowed watched package with decorative registry provenance exited 0"
  elif ! grep -qF "hasShrinkwrap" "$SANDBOX/last.out"; then
    fail "reddened, but not via shrinkwrap provenance validation"
  else
    pass "a shrinkwrap-shadowed watched package with decorative registry provenance is rejected"
  fi
else fail "could not build shrinkwrap fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# npm bundling is transitive through parent/dependency edges and aliases, while
# shrinkwrap flags are JavaScript-truthy and have a legacy spelling. Container-shaped
# ancestors must fail closed without reimplementing arborist's graph.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/zzp": {"version": "1.0.0", "bundleDependencies": ["foo"]}, "node_modules/zzp/node_modules/foo": {"version": "1.0.0", "inBundle": true, "dependencies": {"minimatch": "11.0.10"}}, "node_modules/zzp/node_modules/minimatch": {"version": "11.0.10", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-11.0.10.tgz", "integrity": "sha512-claimed"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a transitively bundled watched package exited 0"
  elif ! grep -qF "bundleDependencies/inBundle" "$SANDBOX/last.out"; then
    fail "reddened, but not via container-provenance validation"
  else
    pass "a transitively bundled watched package is rejected"
  fi
else fail "could not build transitive-bundle-edge fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

asserted=$((asserted + 1))
if build_fixture '{"node_modules/zzp": {"version": "1.0.0", "bundleDependencies": ["foo"]}, "node_modules/zzp/node_modules/foo": {"version": "1.0.0", "inBundle": true}, "node_modules/zzp/node_modules/foo/node_modules/minimatch": {"version": "11.0.10", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-11.0.10.tgz", "integrity": "sha512-claimed"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a nested transitively bundled watched package exited 0"
  elif ! grep -qF "bundleDependencies/inBundle" "$SANDBOX/last.out"; then
    fail "reddened, but not via container-provenance validation"
  else
    pass "a nested transitively bundled watched package is rejected"
  fi
else fail "could not build nested-transitive-bundle fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

asserted=$((asserted + 1))
if build_fixture '{"node_modules/parent": {"version": "1.0.0", "dependencies": {"mm": "npm:minimatch@11.0.10"}, "bundleDependencies": ["mm"]}, "node_modules/parent/node_modules/mm": {"version": "11.0.10", "name": "minimatch", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-11.0.10.tgz", "integrity": "sha512-claimed"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "an aliased bundled watched package exited 0"
  elif ! grep -qF "bundleDependencies/inBundle" "$SANDBOX/last.out"; then
    fail "reddened, but not via container-provenance validation"
  else
    pass "an aliased bundled watched package is rejected"
  fi
else fail "could not build alias-bundle fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

asserted=$((asserted + 1))
if build_fixture '{"node_modules/parent": {"version": "1.0.0", "hasShrinkwrap": 1}, "node_modules/parent/node_modules/minimatch": {"version": "11.0.10", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-11.0.10.tgz", "integrity": "sha512-claimed"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a truthy-shrinkwrap-shadowed watched package exited 0"
  elif ! grep -qF "hasShrinkwrap" "$SANDBOX/last.out"; then
    fail "reddened, but not via container-provenance validation"
  else
    pass "a truthy-shrinkwrap-shadowed watched package is rejected"
  fi
else fail "could not build numeric-shrinkwrap fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

asserted=$((asserted + 1))
if build_fixture '{"node_modules/parent": {"version": "1.0.0", "_hasShrinkwrap": true}, "node_modules/parent/node_modules/minimatch": {"version": "11.0.10", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-11.0.10.tgz", "integrity": "sha512-claimed"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a legacy-shrinkwrap-shadowed watched package exited 0"
  elif ! grep -qF "hasShrinkwrap" "$SANDBOX/last.out"; then
    fail "reddened, but not via container-provenance validation"
  else
    pass "a legacy-shrinkwrap-shadowed watched package is rejected"
  fi
else fail "could not build legacy-shrinkwrap fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# JavaScript truthiness makes empty arrays/objects true, and arborist resolves
# lock keys as paths rather than raw strings.
asserted=$((asserted + 1))
if build_fixture '{"node_modules/parent": {"version": "1.0.0", "hasShrinkwrap": []}, "node_modules/parent/node_modules/minimatch": {"version": "11.0.10", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-11.0.10.tgz", "integrity": "sha512-claimed"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "an empty-list-shrinkwrap-shadowed watched package exited 0"
  elif ! grep -qF "hasShrinkwrap" "$SANDBOX/last.out"; then
    fail "reddened, but not via the empty-list-shrinkwrap check"
  else
    pass "an empty-list-shrinkwrap-shadowed watched package is rejected"
  fi
else fail "could not build empty-list-shrinkwrap fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

asserted=$((asserted + 1))
if build_fixture '{"node_modules/parent": {"version": "1.0.0", "_hasShrinkwrap": {}}, "node_modules/parent/node_modules/minimatch": {"version": "11.0.10", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-11.0.10.tgz", "integrity": "sha512-claimed"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "an empty-object-shrinkwrap-shadowed watched package exited 0"
  elif ! grep -qF "hasShrinkwrap" "$SANDBOX/last.out"; then
    fail "reddened, but not via the empty-object-shrinkwrap check"
  else
    pass "an empty-object-shrinkwrap-shadowed watched package is rejected"
  fi
else fail "could not build empty-object-shrinkwrap fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

asserted=$((asserted + 1))
if build_fixture '{"node_modules/parent/": {"version": "1.0.0", "hasShrinkwrap": true}, "node_modules/parent/node_modules/minimatch": {"version": "11.0.10", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-11.0.10.tgz", "integrity": "sha512-claimed"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a trailing-slash parent-key laundering shape exited 0"
  elif ! grep -qF "noncanonical or colliding lockfile key" "$SANDBOX/last.out"; then
    fail "reddened, but not via the trailing-slash-key check"
  else
    pass "a trailing-slash parent-key laundering shape is rejected"
  fi
else fail "could not build trailing-slash-key fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

asserted=$((asserted + 1))
if build_fixture '{"node_modules/parent": {"version": "1.0.0", "hasShrinkwrap": true}, "node_modules/q/../parent/node_modules/minimatch": {"version": "11.0.10", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-11.0.10.tgz", "integrity": "sha512-claimed"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a dot-segment child-key laundering shape exited 0"
  elif ! grep -qF "noncanonical or colliding lockfile key" "$SANDBOX/last.out"; then
    fail "reddened, but not via the dot-segment-key check"
  else
    pass "a dot-segment child-key laundering shape is rejected"
  fi
else fail "could not build dot-segment-key fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

asserted=$((asserted + 1))
if build_fixture '{"node_modules/parent": {"version": "1.0.0"}, "node_modules/parent/": {"version": "1.0.0", "hasShrinkwrap": true}, "node_modules/parent/node_modules/minimatch": {"version": "11.0.10", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-11.0.10.tgz", "integrity": "sha512-claimed"}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a colliding parent-key laundering shape exited 0"
  elif ! grep -qF "noncanonical or colliding lockfile key" "$SANDBOX/last.out"; then
    fail "reddened, but not via the colliding-key check"
  else
    pass "a colliding parent-key laundering shape is rejected"
  fi
else fail "could not build colliding-key fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

asserted=$((asserted + 1))
if build_fixture '{"node_modules/parent": {"version": "1.0.0", "dependencies": {"minimatch": "^11.0.0"}}, "node_modules/parent/node_modules/minimatch": {"version": "11.0.10", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-11.0.10.tgz", "integrity": "sha512-claimed", "inBundle": []}}'; then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "an empty-list-own-bundle watched package exited 0"
  elif ! grep -qF "bundleDependencies/inBundle" "$SANDBOX/last.out"; then
    fail "reddened, but not via the empty-list-own-bundle check"
  else
    pass "an empty-list-own-bundle watched package is rejected"
  fi
else fail "could not build empty-list-own-bundle fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# npm v1/missing lockfileVersion semantics infer bundling through sibling inBundle
# edges, so the guard refuses those manifests rather than reimplementing that graph.
asserted=$((asserted + 1))
if build_fixture && python3 - "$FIX/apps/web-platform/package-lock.json" <<'PYEOF'
import json, sys
p=sys.argv[1]
d=json.load(open(p))
del d["lockfileVersion"]
json.dump(d, open(p,"w"))
PYEOF
then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a missing-lockfileVersion manifest exited 0"
  elif ! grep -qF "lockfileVersion" "$SANDBOX/last.out"; then
    fail "reddened, but not via lockfileVersion validation"
  else
    pass "a missing-lockfileVersion manifest is rejected"
  fi
else fail "could not build missing-lockfileVersion fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

asserted=$((asserted + 1))
if build_fixture '{"node_modules/parent": {"version": "1.0.0", "dependencies": {"y": "1.0.0"}}, "node_modules/parent/node_modules/y": {"version": "1.0.0", "inBundle": true, "dependencies": {"minimatch": "11.0.10"}}, "node_modules/parent/node_modules/minimatch": {"version": "11.0.10", "resolved": "https://registry.npmjs.org/minimatch/-/minimatch-11.0.10.tgz", "integrity": "sha512-claimed"}}' && python3 - "$FIX/apps/web-platform/package-lock.json" <<'PYEOF'
import json, sys
p=sys.argv[1]
d=json.load(open(p))
d["lockfileVersion"] = 1
json.dump(d, open(p,"w"))
PYEOF
then
  if run_mutant "$SANDBOX/pristine.py"; then
    fail "a v1 sibling-inBundle laundering shape exited 0"
  elif ! grep -qF "lockfileVersion" "$SANDBOX/last.out"; then
    fail "reddened, but not via lockfileVersion validation"
  else
    pass "a v1 sibling-inBundle laundering shape is rejected"
  fi
else fail "could not build v1 sibling-inBundle fixture"; fi
build_fixture || { echo "FATAL: could not restore the fixture tree" >&2; exit 2; }

# --- Accounting. Emitted DIRECTLY, never through fail(): a conservation check routed
# through the verdict helper it exists to police cannot report the fault that corrupted it.
if [[ $((passes + fails)) -ne $asserted ]]; then
  printf '\n[FATAL] accounting: passes+fails (%d) != asserted (%d).\n' \
    "$((passes + fails))" "$asserted" >&2
  if [[ $((passes + fails)) -lt "$asserted" ]]; then
    printf '  An assertion was counted but its verdict was not recorded — that is what a neutered pass()/fail() looks like.\n' >&2
  else
    printf '  A verdict was recorded without a counted case — a call site is missing its increment (a harness bug, not a product failure).\n' >&2
  fi
  exit 1
fi

# Set to the CURRENT arm count, not below it, and ratcheted in the same commit that adds
# an arm. At 20 against a population of 21 the floor carried one arm of slack, so deleting
# any single arm -- including this PR's own newly-added re-vendor arm -- exited 0. Slack in
# an anti-vacuity floor is attack budget, not padding.
MIN_ASSERTIONS=104
if [[ $passes -lt $MIN_ASSERTIONS ]]; then
  echo "[FAIL] only ${passes} assertion(s) PASSED, below the floor of ${MIN_ASSERTIONS} — arms were deleted or neutered" >&2
  exit 1
fi

echo
echo "assert-dependabot-drain.test.sh: ${passes} passed, ${fails} failed, ${asserted} assertion(s) executed (floor ${MIN_ASSERTIONS})"
[[ $fails -eq 0 ]] || exit 1
