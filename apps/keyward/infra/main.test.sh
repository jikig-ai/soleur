#!/usr/bin/env bash
# apps/keyward/infra gate: terraform fmt/validate plus Guard 3 (ADR-341).
#
# Guard 3 property: the KEK and passphrases exist only in label-DO storage and
# the release response. No Terraform variable, output, binding or random_*
# resource under apps/keyward/infra carries them; no Worker module other than
# label-do.js touches `kek`; every DO id is derived through .jurisdiction("eu").
#
# Runs in CI from .github/workflows/infra-validation.yml (working directory =
# this root, after `terraform init -backend=false && terraform validate`) and
# by the operator before `keyward-admin deploy`. Every mutation row in the
# plan's Guard 3 matrix is executed below against a sandbox copy, so a
# scanner that stops looking turns this suite red.
set -euo pipefail

INFRA_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="$(cd "$INFRA_DIR/../worker/src" && pwd)"
cd "$INFRA_DIR"

pass=0
fail=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$*"; }
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$*"; }

# Instrument self-test: both counters must move, reported outside ok/bad.
ok "self-test pass branch"
bad "self-test fail branch (expected)"
if [[ "$pass" -ne 1 || "$fail" -ne 1 ]]; then
  printf 'instrument broken: pass=%s fail=%s\n' "$pass" "$fail"
  exit 1
fi
pass=0
fail=0

# --- 1. terraform fmt + validate -------------------------------------------
if command -v terraform >/dev/null 2>&1; then
  if terraform fmt -check -recursive . >/dev/null; then ok "terraform fmt"; else bad "terraform fmt -check -recursive"; fi
  if [[ ! -d .terraform ]]; then terraform init -backend=false -input=false >/dev/null; fi
  if terraform validate -no-color >/dev/null; then ok "terraform validate"; else bad "terraform validate"; fi
else
  bad "terraform not installed: fmt/validate not run"
fi

# --- 2. Guard 3 scanner ------------------------------------------------------
# Usage: guard3 <infra_dir> <worker_src_dir>. Prints violations, exits 1 on any.
guard3() {
  python3 - "$1" "$2" <<'PY'
import pathlib
import re
import sys

infra, src = (pathlib.Path(a) for a in sys.argv[1:3])
tfs = sorted(p for p in infra.rglob("*.tf") if ".terraform" not in p.parts)
jss = sorted(src.glob("*.js"))
out = []
if not tfs:
    out.append(f"floor: scanned 0 .tf files under {infra}")
if not jss:
    out.append(f"floor: scanned 0 .js files under {src}")

KEY = re.compile(r"kek|passphrase|luks|recovery|age_r", re.I)


def strip_hcl(t):
    t = re.sub(r"/\*.*?\*/", "", t, flags=re.S)
    return re.sub(r"(?m)(^|\s)(#|//).*$", r"\1", t)


def strip_js(t):
    t = re.sub(r"/\*.*?\*/", "", t, flags=re.S)
    return re.sub(r"(?m)(^|[^:\"'`])//.*$", r"\1", t)


blocks = 0
for p in tfs:
    t = strip_hcl(p.read_text())
    for m in re.finditer(r'^\s*variable\s+"([^"]+)"', t, re.M):
        if KEY.search(m.group(1)):
            out.append(f'{p.name}: variable "{m.group(1)}" names key material')
    for m in re.finditer(r'^\s*output\s+"([^"]+)"\s*\{(.*?)^\}', t, re.M | re.S):
        if KEY.search(m.group(1)) or KEY.search(m.group(2)):
            out.append(f'{p.name}: output "{m.group(1)}" carries key material')
    for m in re.finditer(r'^\s*(?:resource|data|ephemeral)\s+"(random_[a-z_]+)"', t, re.M):
        out.append(f"{p.name}: {m.group(1)} - no random_* may exist in keyward state")
    for m in re.finditer(r'"(secret_text|plain_text|secrets_store_secret|secret_key|json)"', t):
        out.append(f"{p.name}: binding type {m.group(1)} - the only binding is the DO namespace")
    for m in re.finditer(r"^\s*bindings\s*=\s*\[(.*?)^\s*\]", t, re.M | re.S):
        blocks += 1
        types = re.findall(r'^\s*type\s*=\s*"([^"]+)"', m.group(1), re.M)
        if types != ["durable_object_namespace"]:
            out.append(f"{p.name}: bindings must be exactly [durable_object_namespace], got {types}")
        if KEY.search(m.group(1)):
            out.append(f"{p.name}: a binding names key material")
if tfs and blocks == 0:
    out.append("floor: no bindings block found (renamed attribute?)")

for p in jss:
    t = strip_js(p.read_text())
    if p.name != "label-do.js" and re.search(r"\bkek\b", t):
        out.append(f"{p.name}: touches kek outside label-do.js")
    for m in re.finditer(r"\b(idFromName|newUniqueId)\s*\(", t):
        pre = t[max(0, m.start() - 40) : m.start()]
        if not re.search(r'\.jurisdiction\(\s*"eu"\s*\)\.$', pre):
            out.append(f'{p.name}: {m.group(1)}( not derived through .jurisdiction("eu")')

for line in out:
    print(line)
print(f"scanned tf={len(tfs)} js={len(jss)} bindings_blocks={blocks}", file=sys.stderr)
sys.exit(1 if out else 0)
PY
}

rc=0
real_out="$(guard3 "$INFRA_DIR" "$SRC_DIR" 2>&1)" || rc=$?
if [[ "$rc" -eq 0 ]]; then ok "guard3 clean on the real tree (${real_out})"; else bad "guard3 on the real tree: ${real_out}"; fi

# --- 3. Guard 3 mutation matrix, executed ------------------------------------
SB_ROOT="$(mktemp -d -t soleur-run.keyward-g3.XXXXXXXX)"
trap 'rm -rf "$SB_ROOT"' EXIT

# Usage: mutate <row> <expect-substring> <python that edits files under $SB>
mutate() {
  local row="$1" expect="$2" edit="$3" sb="$SB_ROOT/r$1"
  mkdir -p "$sb/infra" "$sb/src" || exit 2
  cp "$INFRA_DIR"/*.tf "$sb/infra/" || exit 2
  cp "$SRC_DIR"/*.js "$sb/src/" || exit 2
  local before after
  before="$({ cat "$sb"/infra/* "$sb"/src/* 2>/dev/null || true; } | cksum)"
  SB="$sb" python3 -c "$edit" || { bad "row $row: mutation script failed"; return; }
  after="$({ cat "$sb"/infra/* "$sb"/src/* 2>/dev/null || true; } | cksum)"
  if [[ "$before" == "$after" ]]; then bad "row $row: mutation did not land"; return; fi
  local out mrc=0
  out="$(guard3 "$sb/infra" "$sb/src" 2>/dev/null)" || mrc=$?
  if [[ "$mrc" -ne 0 && "$out" == *"$expect"* ]]; then ok "row $row RED as expected ($expect)"; else bad "row $row survived (rc=$mrc): $out"; fi
}

mutate 1 "random_password" 'import os; open(os.environ["SB"]+"/infra/extra.tf","w").write("resource \"random_password\" \"kek\" {\n  length = 32\n}\n")'
mutate 2 "bindings must be exactly" '
import os
p = os.environ["SB"] + "/infra/worker.tf"
s = open(p).read()
old = "      class_name = \"KeywardDO\"\n    },\n"
assert s.count(old) == 1
open(p, "w").write(s.replace(old, old + "    {\n      type = \"secret_text\"\n      name = \"KEK\"\n      text = \"x\"\n    },\n"))'
mutate 3 "floor: scanned 0" '
import glob, os
for f in glob.glob(os.environ["SB"] + "/infra/*.tf") + glob.glob(os.environ["SB"] + "/src/*.js"):
    os.remove(f)
open(os.environ["SB"] + "/infra/README", "w").write("path typo")'
mutate 4 "touches kek outside label-do.js" 'import os; open(os.environ["SB"]+"/src/index.js","a").write("\nexport const leak = (s) => s.get(\"kek\").then((kek) => kek);\n")'
mutate 5 "not derived through" 'import os; open(os.environ["SB"]+"/src/control-do.js","a").write("\nexport const bare = (env, x) => env.KEYWARD_LABEL.get(env.KEYWARD_LABEL.idFromName(x));\n")'

# --- verdict -----------------------------------------------------------------
EXPECTED_OK=8 # fmt, validate, real tree, rows 1-5
if [[ "$fail" -ne 0 ]]; then
  printf '%s passed, %s failed\n' "$pass" "$fail"
  exit 1
fi
if [[ "$pass" -lt "$EXPECTED_OK" ]]; then
  printf 'anti-vacuity: %s assertions passed, expected %s\n' "$pass" "$EXPECTED_OK"
  exit 1
fi
printf '%s passed, 0 failed\n' "$pass"
