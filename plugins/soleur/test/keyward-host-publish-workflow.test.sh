#!/usr/bin/env bash
# keyward-host-publish-workflow.test.sh: the shape and the decisions of B-2's two publishers
# (keyward slice B-2, #13890; CTO rulings T1, T2, T3, C5, C6, D2) and the pin-file format (Guard 1).
#
#   .github/workflows/keyward-host.yml           filled-slot pin step, chain-probe, publish
#   .github/workflows/publish-git-data-assets.yml the liveness-asset publisher
#   apps/keyward/host/keyward-host.sha256        the pin (CI output after operator act O1)
#
# Static rows read the YAML with PyYAML (no regex over the file text). Decision rows extract a step's
# `run:` body and execute it in a sandbox with synthesized fixtures (cq-test-fixtures-synthesized-only):
# the filled-slot pin step, the publish job's pin check and tag derivation, and the git-data
# publisher's per-file tag derivation (the shared lib is stubbed there; it has its own suite,
# tests/scripts/test-publish-pinned-release.sh).
#
# The real pin file cannot exist before O1. Its row prints a SKIP line only while
# apps/keyward/host/recipient.txt is empty; once the slot is filled, a missing or malformed pin fails.
# This suite never reads the recipient's content: it tests only whether the file is empty.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../../.." && pwd)"
KW="$ROOT/.github/workflows/keyward-host.yml"
GD="$ROOT/.github/workflows/publish-git-data-assets.yml"

PASS=0; FAIL=0; FAILURES=()
pass() { echo "  pass: $1"; PASS=$((PASS+1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); FAILURES+=("$1"); }

TMP="$(mktemp -d)" || exit 2
trap 'rm -rf "$TMP"' EXIT

if ! { command -v python3 >/dev/null && python3 -c 'import yaml' 2>/dev/null; }; then echo "  FATAL: python3 with PyYAML is required"; exit 2; fi
for f in "$KW" "$GD"; do [[ -f "$f" ]] || { echo "  FATAL: $f is missing"; echo "=== Results: 0/1 passed, 1 failed ==="; exit 1; }; done

# extract <workflow> <job> <step-name-prefix> <out>: the one matching step's run body.
extract() {
  python3 - "$@" <<'PY'
import sys, yaml
wf, job, prefix, out = sys.argv[1:]
steps = yaml.safe_load(open(wf))["jobs"][job]["steps"]
body = [s["run"] for s in steps if s.get("name", "").startswith(prefix) and "run" in s]
assert len(body) == 1, (job, prefix, len(body))
open(out, "w").write(body[0])
PY
}

# --- static: keyward-host.yml ----------------------------------------------------------------------
if python3 - "$KW" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
on = d.get("on", d.get(True))
assert "workflow_dispatch" in on, "no workflow_dispatch trigger"
assert on["push"]["branches"] == ["main"], on["push"]
assert d.get("permissions") == {"contents": "read"}, d.get("permissions")
jobs = d["jobs"]
for name, job in jobs.items():
    w = (job.get("permissions") or {}).get("contents") == "write"
    assert w == (name == "publish"), f"contents: write on {name}"
p = jobs["publish"]
assert set(p["needs"]) == {"vuln", "repro", "repro-compare", "luks", "chain-probe"}, p["needs"]
assert p.get("environment") == "release-publish", p.get("environment")
assert p.get("permissions") == {"contents": "write"}, p.get("permissions")
cond = p.get("if", "")
assert "github.ref == 'refs/heads/main'" in cond and "pull_request" not in cond, cond
assert "github.event_name == 'push'" in cond and "github.event_name == 'workflow_dispatch'" in cond, cond
runs = [s.get("run", "") for s in p["steps"]]
uses = [s.get("uses", "") for s in p["steps"]]
assert not any("setup-go" in u for u in uses) and not any("build.sh" in r for r in runs), "publish builds"
dl = [s for s in p["steps"] if s.get("uses", "").startswith("actions/download-artifact@")]
assert len(dl) == 1 and dl[0]["with"]["name"] == "keyward-host-ubuntu-24.04", dl
check = [i for i, r in enumerate(runs) if "sha256sum -c" in r and "apps/keyward/host/keyward-host.sha256" in r]
pub = [i for i, r in enumerate(runs) if "scripts/lib/publish-pinned-release.sh" in r]
assert len(check) == 1 and len(pub) == 1 and check[0] < pub[0], (check, pub)
assert "cat apps/keyward/host/release-generation" in runs[check[0]]
assert "--clobber" not in "".join(runs) and "gh release" not in "".join(runs), "publish calls gh directly"
PY
then pass "K1 publish: needs every verify job + chain-probe, release-publish env, sole contents: write, main push/dispatch only, sha256sum -c before the lib, builds nothing"
else fail "K1 publish job shape"; fi

# The probe body is apps/keyward/host/live-probe.sh, shared with the daily watch; its behaviour
# (PASS-line refusal, go mod verify first) is pinned by scheduled-keyward-host-watch.test.sh L rows.
if python3 - "$KW" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
j = d["jobs"]["chain-probe"]
runs = [[l.strip() for l in s["run"].splitlines() if l.strip() and not l.strip().startswith("#")] for s in j["steps"] if "run" in s]
assert runs == [["set -euo pipefail", "bash apps/keyward/host/live-probe.sh"]], runs
assert "permissions" not in j or (j["permissions"] or {}).get("contents") != "write"
PY
then pass "K2 chain-probe runs apps/keyward/host/live-probe.sh (the shared probe that requires the --- PASS: TestLiveChain line)"
else fail "K2 chain-probe job shape"; fi

if python3 - "$KW" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
build = [s for s in d["jobs"]["repro"]["steps"] if "build.sh" in s.get("run", "")]
assert len(build) == 1, len(build)
r = build[0]["run"]
assert "[[ -s apps/keyward/host/recipient.txt ]]" in r, "no filled-slot branch"
assert "build.sh --check" in r and "build.sh --verified-toolchain" in r, r
up = [s for s in d["jobs"]["repro"]["steps"] if s.get("uses", "").startswith("actions/upload-artifact@")]
assert len(up) == 1 and "keyward-host.sha256.built" in up[0]["with"]["path"] and "build-mode" in up[0]["with"]["path"]
rc = [s for s in d["jobs"]["repro-compare"]["steps"] if s.get("name", "").startswith("Filled slot")]
assert len(rc) == 1 and "GITHUB_STEP_SUMMARY" in rc[0]["run"] and "keyward-host.sha256" in rc[0]["run"]
PY
then pass "K3 repro builds in release mode once recipient.txt is non-empty; repro-compare's pin step reports to the step summary"
else fail "K3 filled-slot wiring"; fi

# Every run body in the new jobs/steps starts with set -euo pipefail; no ${{ inputs.* }} in any run body.
if python3 - "$KW" "$GD" <<'PY'
import sys, yaml
bad = []
for wf in sys.argv[1:]:
    d = yaml.safe_load(open(wf))
    for jn, j in d["jobs"].items():
        for s in j["steps"]:
            r = s.get("run")
            if r is None:
                continue
            if "${{ inputs." in r or "${{inputs." in r:
                bad.append(f"{wf}:{jn}:{s.get('name')}: inputs in run")
            new = wf.endswith("publish-git-data-assets.yml") or jn in ("publish", "chain-probe") \
                or s.get("name", "").startswith(("Filled slot", "Build (release mode"))
            if new and not r.lstrip().startswith("set -euo pipefail"):
                bad.append(f"{wf}:{jn}:{s.get('name')}: no set -euo pipefail")
assert not bad, bad
PY
then pass "K4 every new run body starts with set -euo pipefail; no \${{ inputs.* }} inside any run body"
else fail "K4 run-body hygiene"; fi

# --- static: publish-git-data-assets.yml -----------------------------------------------------------
if python3 - "$GD" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
on = d.get("on", d.get(True))
assert set(on) == {"push", "workflow_dispatch"}, set(on)
assert on["push"]["branches"] == ["main"]
paths = set(on["push"]["paths"])
for p in ("apps/web-platform/infra/git-data-liveness.sh", "apps/web-platform/infra/git-data-liveness.service",
          "apps/web-platform/infra/git-data-liveness.timer", "apps/web-platform/infra/modules/git-data-userdata/main.tf",
          "apps/web-platform/infra/modules/git-data-userdata/asset-generation", ".github/workflows/publish-git-data-assets.yml"):
    assert p in paths, p
assert d.get("permissions") == {"contents": "read"}, d.get("permissions")
assert list(d["jobs"]) == ["publish"], list(d["jobs"])
j = d["jobs"]["publish"]
assert j.get("environment") == "release-publish"
assert j.get("permissions") == {"contents": "write"}
assert j.get("if") == "github.ref == 'refs/heads/main'", j.get("if")
runs = [s.get("run", "") for s in j["steps"]]
body = "\n".join(runs)
assert "scripts/lib/publish-pinned-release.sh" in body and "gh release" not in body and "--clobber" not in body
assert "${{" not in body, "an expression inside a run body"
for s in j["steps"]:
    for k, v in (s.get("env") or {}).items():
        assert "inputs." not in str(v) or k, k
PY
then pass "G1 git-data publisher: push(main) on the trio/module/generation/self + dispatch, release-publish env, job-only contents: write, main-only, lib-only, no expressions in run"
else fail "G1 git-data publisher shape"; fi

# --- decision: the filled-slot pin step (repro-compare) --------------------------------------------
extract "$KW" repro-compare "Filled slot" "$TMP/pinstep.sh" || { echo "  FATAL: could not extract the pin step"; exit 2; }
mk_artifacts() { # mk_artifacts <mode> ; synthesized binaries + build stdout for both runners
  local mode=$1 r
  rm -rf "$TMP/rt" "$TMP/ws"; mkdir -p "$TMP/rt/a" "$TMP/ws/apps/keyward/host"
  for r in ubuntu-24.04 ubuntu-22.04; do
    mkdir -p "$TMP/rt/a/keyward-host-$r"
    printf 'AMD64' > "$TMP/rt/a/keyward-host-$r/keyward-host-linux-amd64"
    printf 'ARM64' > "$TMP/rt/a/keyward-host-$r/keyward-host-linux-arm64"
    (cd "$TMP/rt/a/keyward-host-$r" && sha256sum keyward-host-linux-amd64 keyward-host-linux-arm64 > keyward-host.sha256.built \
      && echo "recipient_sha256 $(printf 'r%.0s' {1..64} | sha256sum | cut -d' ' -f1)" >> keyward-host.sha256.built)
    echo "$mode" > "$TMP/rt/a/keyward-host-$r/build-mode"
  done
  : > "$TMP/ws/apps/keyward/host/recipient.txt"
  [[ "$mode" == release ]] && printf 'fixture-slot-not-a-recipient\n' > "$TMP/ws/apps/keyward/host/recipient.txt"
  : > "$TMP/summary"
}
run_pinstep() {
  (cd "$TMP/ws" && env RUNNER_TEMP="$TMP/rt" GITHUB_WORKSPACE="$TMP/ws" GITHUB_STEP_SUMMARY="$TMP/summary" \
    bash --noprofile --norc -eo pipefail "$TMP/pinstep.sh" > "$TMP/out.txt" 2>&1)
  rc=$?
}
GOODPIN="$TMP/goodpin"
r5=""
mk_artifacts release; cp "$TMP/rt/a/keyward-host-ubuntu-24.04/keyward-host.sha256.built" "$GOODPIN"
cp "$GOODPIN" "$TMP/ws/apps/keyward/host/keyward-host.sha256"; run_pinstep
{ ((rc == 0)) && grep -qF "$(head -1 "$GOODPIN")" "$TMP/summary"; } || r5="$r5 match-failed($(tr '\n' ' ' < "$TMP/out.txt"))"
# arm64 line edited only (amd64 still matches)
mk_artifacts release; sed '2s/^./0/;2s/^0/f/' "$GOODPIN" > "$TMP/ws/apps/keyward/host/keyward-host.sha256"
cmp -s "$GOODPIN" "$TMP/ws/apps/keyward/host/keyward-host.sha256" && r5="$r5 arm64-edit-noop"
run_pinstep; ((rc != 0)) || r5="$r5 arm64-edit-accepted"
# only the recipient_sha256 line differs (binaries still match): the whole pin text must match
mk_artifacts release; { head -2 "$GOODPIN"; echo "recipient_sha256 $(printf 'q%.0s' {1..64} | sha256sum | cut -d' ' -f1)"; } > "$TMP/ws/apps/keyward/host/keyward-host.sha256"
run_pinstep; ((rc != 0)) || r5="$r5 recipient-line-edit-accepted"
# a source change: the binaries differ from the committed pin
mk_artifacts release; cp "$GOODPIN" "$TMP/ws/apps/keyward/host/keyward-host.sha256"
for r in ubuntu-24.04 ubuntu-22.04; do printf 'AMD64-NEW' > "$TMP/rt/a/keyward-host-$r/keyward-host-linux-amd64"
  (cd "$TMP/rt/a/keyward-host-$r" && sha256sum keyward-host-linux-amd64 keyward-host-linux-arm64 > keyward-host.sha256.built \
    && tail -1 "$GOODPIN" >> keyward-host.sha256.built); done
run_pinstep; ((rc != 0)) || r5="$r5 source-change-accepted"
# pin missing: fails, but the expected pin is still printed to the summary
mk_artifacts release; run_pinstep
{ ((rc != 0)) && grep -q 'recipient_sha256' "$TMP/summary"; } || r5="$r5 missing-pin(rc=$rc)"
# empty pin (zero lines parsed)
mk_artifacts release; : > "$TMP/ws/apps/keyward/host/keyward-host.sha256"; run_pinstep; ((rc != 0)) || r5="$r5 empty-pin-accepted"
# runner images disagree
mk_artifacts release; cp "$GOODPIN" "$TMP/ws/apps/keyward/host/keyward-host.sha256"
printf 'X' >> "$TMP/rt/a/keyward-host-ubuntu-22.04/keyward-host.sha256.built"; run_pinstep; ((rc != 0)) || r5="$r5 runner-disagree-accepted"
# empty slot: SKIP, exit 0; a release-mode artifact under an empty slot fails
mk_artifacts check; run_pinstep
{ ((rc == 0)) && grep -q '^SKIP: recipient.txt is empty' "$TMP/out.txt"; } || r5="$r5 empty-slot-not-skipped"
mk_artifacts check; echo release > "$TMP/rt/a/keyward-host-ubuntu-22.04/build-mode"; run_pinstep; ((rc != 0)) || r5="$r5 mode-mismatch-accepted"
if [[ -z "$r5" ]]; then pass "K5 pin step: match passes and prints the pin; arm64-only edit, recipient-line edit, source change, missing/empty pin, runner disagreement fail; empty slot SKIPs"; else fail "K5:$r5"; fi

# --- decision: the publish job's pin check and tag derivation --------------------------------------
extract "$KW" publish "Check the repro artifacts" "$TMP/pubcheck.sh" || { echo "  FATAL: could not extract the publish check"; exit 2; }
mk_pub() {
  rm -rf "$TMP/rt" "$TMP/ws"; mkdir -p "$TMP/rt/a" "$TMP/ws/apps/keyward/host"
  printf 'AMD64' > "$TMP/rt/a/keyward-host-linux-amd64"; printf 'ARM64' > "$TMP/rt/a/keyward-host-linux-arm64"
  echo release > "$TMP/rt/a/build-mode"
  cp "$GOODPIN" "$TMP/ws/apps/keyward/host/keyward-host.sha256"
  printf 'fixture-slot-not-a-recipient\n' > "$TMP/ws/apps/keyward/host/recipient.txt"
  printf '1\n' > "$TMP/ws/apps/keyward/host/release-generation"
  : > "$TMP/gho"
}
run_pub() {
  (cd "$TMP/ws" && env RUNNER_TEMP="$TMP/rt" GITHUB_OUTPUT="$TMP/gho" bash --noprofile --norc -eo pipefail "$TMP/pubcheck.sh" > "$TMP/out.txt" 2>&1)
  rc=$?
}
r6=""
mk_pub; run_pub
want_tag="keyward-host-$(sha256sum "$GOODPIN" | cut -c1-16)-g1"
{ ((rc == 0)) && grep -qx "tag=$want_tag" "$TMP/gho"; } || r6="$r6 match(rc=$rc,$(cat "$TMP/gho"))"
mk_pub; printf 'ARM64-SQUAT' > "$TMP/rt/a/keyward-host-linux-arm64"; run_pub; { ((rc != 0)) && [[ ! -s "$TMP/gho" ]]; } || r6="$r6 tampered-accepted"
mk_pub; : > "$TMP/ws/apps/keyward/host/recipient.txt"; run_pub; ((rc != 0)) || r6="$r6 empty-slot-accepted"
mk_pub; echo check > "$TMP/rt/a/build-mode"; run_pub; ((rc != 0)) || r6="$r6 check-build-accepted"
mk_pub; printf '0\n' > "$TMP/ws/apps/keyward/host/release-generation"; run_pub; ((rc != 0)) || r6="$r6 gen0-accepted"
mk_pub; printf '%s\n' "$(head -2 "$GOODPIN")" > "$TMP/ws/apps/keyward/host/keyward-host.sha256"; run_pub; ((rc != 0)) || r6="$r6 two-line-pin-accepted"
mk_pub; { cat "$GOODPIN"; echo "$(printf 'a%.0s' {1..64})  keyward-host-linux-riscv64"; } > "$TMP/ws/apps/keyward/host/keyward-host.sha256"; run_pub; ((rc != 0)) || r6="$r6 four-line-pin-accepted"
mk_pub; printf '2\n' > "$TMP/ws/apps/keyward/host/release-generation"; run_pub; grep -qx "tag=${want_tag%-g1}-g2" "$TMP/gho" || r6="$r6 gen-not-in-tag"
if [[ -z "$r6" ]]; then pass "K6 publish check: artifacts must match the committed pin (both arches, three lines, release build, filled slot); tag = keyward-host-<sha256(pin)[:16]>-g<N>"; else fail "K6:$r6"; fi

# --- decision: the git-data publisher's per-file tag derivation ------------------------------------
extract "$GD" publish "Publish or verify each liveness asset" "$TMP/gdstep.sh" || { echo "  FATAL: could not extract the git-data step"; exit 2; }
mk_gd() {
  rm -rf "$TMP/rt" "$TMP/ws"; mkdir -p "$TMP/rt" "$TMP/ws/apps/web-platform/infra/modules/git-data-userdata" "$TMP/ws/scripts/lib"
  printf '#!/bin/sh\necho live\n' > "$TMP/ws/apps/web-platform/infra/git-data-liveness.sh"
  printf '[Service]\nType=oneshot\n' > "$TMP/ws/apps/web-platform/infra/git-data-liveness.service"
  printf '[Timer]\nOnCalendar=*:0/5\n' > "$TMP/ws/apps/web-platform/infra/git-data-liveness.timer"
  printf '1\n' > "$TMP/ws/apps/web-platform/infra/modules/git-data-userdata/asset-generation"
  cat > "$TMP/ws/scripts/lib/publish-pinned-release.sh" <<'STUB'
printf '%s|%s|%s|%s\n' "$1" "$(cat "$2")" "$3" "${RELEASE_TITLE:-}" >> "$LIB_LOG"
STUB
  : > "$TMP/lib.log"; : > "$TMP/summary"
}
run_gd() {
  (cd "$TMP/ws" && env RUNNER_TEMP="$TMP/rt" GITHUB_STEP_SUMMARY="$TMP/summary" LIB_LOG="$TMP/lib.log" \
    bash --noprofile --norc -eo pipefail "$TMP/gdstep.sh" > "$TMP/out.txt" 2>&1)
  rc=$?
}
r7=""
mk_gd; run_gd
((rc == 0)) || r7="$r7 rc=$rc($(tr '\n' ' ' < "$TMP/out.txt"))"
[[ "$(wc -l < "$TMP/lib.log")" == 3 ]] || r7="$r7 calls=$(wc -l < "$TMP/lib.log")"
for b in git-data-liveness.sh git-data-liveness.service git-data-liveness.timer; do
  s=$(sha256sum "$TMP/ws/apps/web-platform/infra/$b" | cut -d' ' -f1)
  grep -qxF "git-data-asset-${s:0:16}-g1|$s  $b|apps/web-platform/infra/$b|git-data asset $b (infrastructure artifact)" "$TMP/lib.log" || r7="$r7 $b-wrong"
done
mk_gd; rm "$TMP/ws/apps/web-platform/infra/modules/git-data-userdata/asset-generation"; run_gd
{ ((rc != 0)) && [[ ! -s "$TMP/lib.log" ]]; } || r7="$r7 no-generation-accepted"
mk_gd; printf 'one\n' > "$TMP/ws/apps/web-platform/infra/modules/git-data-userdata/asset-generation"; run_gd
{ ((rc != 0)) && [[ ! -s "$TMP/lib.log" ]]; } || r7="$r7 bad-generation-accepted"
mk_gd; printf '3\n' > "$TMP/ws/apps/web-platform/infra/modules/git-data-userdata/asset-generation"; run_gd
[[ "$(grep -c -- '-g3|' "$TMP/lib.log")" == 3 ]] || r7="$r7 gen3-not-in-tags"
if [[ -z "$r7" ]]; then pass "G2 git-data publisher: one lib call per file, tag git-data-asset-<sha256(file)[:16]>-g<N>, one-line pin per file; a missing or non-integer generation fails before any call"; else fail "G2:$r7"; fi

# --- the pin-file format (Guard 1) -----------------------------------------------------------------
# pin_ok <file>: exactly three lines, in order: amd64, arm64, recipient_sha256; 64 lowercase hex;
# two spaces between hash and name (sha256sum text mode); a final newline; nothing else.
pin_ok() {
  python3 - "$1" <<'PY'
import re, sys
raw = open(sys.argv[1], "rb").read()
assert raw.endswith(b"\n") and not raw.endswith(b"\n\n"), "final newline"
lines = raw.decode("ascii").split("\n")[:-1]
assert len(lines) == 3, len(lines)
assert re.fullmatch(r"[0-9a-f]{64}  keyward-host-linux-amd64", lines[0]), lines[0]
assert re.fullmatch(r"[0-9a-f]{64}  keyward-host-linux-arm64", lines[1]), lines[1]
assert re.fullmatch(r"recipient_sha256 [0-9a-f]{64}", lines[2]), lines[2]
PY
}
H=$(printf 'h%.0s' {1..64} | sha256sum | cut -d' ' -f1); H2=$(printf 'i%.0s' {1..64} | sha256sum | cut -d' ' -f1)
# shellcheck disable=SC2059 # the fixture's format string is the first argument by design
fx() { printf "$@" > "$TMP/fx"; pin_ok "$TMP/fx" 2>/dev/null; }
r8=""
fx '%s  keyward-host-linux-amd64\n%s  keyward-host-linux-arm64\nrecipient_sha256 %s\n' "$H" "$H2" "$H" || r8="$r8 good-rejected"
fx '%s  keyward-host-linux-amd64\n%s  keyward-host-linux-arm64\nrecipient_sha256 %s\n' "$H" "$H2" "$H2" || r8="$r8 other-recipient-rejected"
fx '%s  keyward-host-linux-arm64\n%s  keyward-host-linux-amd64\nrecipient_sha256 %s\n' "$H" "$H2" "$H" && r8="$r8 reordered"
fx '%s  keyward-host-linux-amd64\n%s  keyward-host-linux-arm64\n%s  keyward-host-linux-riscv64\nrecipient_sha256 %s\n' "$H" "$H2" "$H" "$H" && r8="$r8 third-asset"
fx '%s  keyward-host-linux-amd64\n%s  keyward-host-linux-arm64\nrecipient_sha256 %s\n' "${H^^}" "$H2" "$H" && r8="$r8 uppercase"
fx '%s keyward-host-linux-amd64\n%s  keyward-host-linux-arm64\nrecipient_sha256 %s\n' "$H" "$H2" "$H" && r8="$r8 one-space"
fx '%s  keyward-host-linux-amd64\n%s  keyward-host-linux-arm64\n' "$H" "$H2" && r8="$r8 no-recipient"
fx '%s  keyward-host-linux-amd64\r\n%s  keyward-host-linux-arm64\r\nrecipient_sha256 %s\r\n' "$H" "$H2" "$H" && r8="$r8 crlf"
fx '%s  keyward-host-linux-amd64\n%s  keyward-host-linux-arm64\nrecipient_sha256 %s\nout /tmp/x\n' "$H" "$H2" "$H" && r8="$r8 out-line"
fx '%s  keyward-host-linux-amd64\n%s  keyward-host-linux-arm64\nrecipient_sha256 %s' "$H" "$H2" "$H" && r8="$r8 no-final-newline"
fx '%s  keyward-host-linux-amd64\n%s  keyward-host-linux-arm64\nrecipient_sha256 %s\n' "$(printf '0%.0s' {1..63})" "$H2" "$H" && r8="$r8 63-hex"
if [[ -z "$r8" ]]; then pass "P1 pin format oracle: accepts the build.sh shape (any valid recipient hash); rejects reorder, third asset, case, spacing, CRLF, out line, missing parts"; else fail "P1 pin oracle:$r8"; fi

REAL_PIN="$ROOT/apps/keyward/host/keyward-host.sha256"
SLOT="$ROOT/apps/keyward/host/recipient.txt"
if [[ -f "$REAL_PIN" ]]; then
  if pin_ok "$REAL_PIN"; then pass "P2 apps/keyward/host/keyward-host.sha256 is well-formed"
  else fail "P2 apps/keyward/host/keyward-host.sha256 is malformed"; fi
elif [[ -s "$SLOT" ]]; then
  fail "P2 recipient.txt is filled but apps/keyward/host/keyward-host.sha256 is missing: commit the pin keyward-host.yml's filled-slot step printed"
else
  echo "  SKIP: P2 apps/keyward/host/keyward-host.sha256 absent and recipient.txt empty (pre-O1); the pin is CI output after the operator commits the recipient"
  pass "P2 pin row skipped while the slot is empty (SKIP printed above)"
fi

# --- anti-vacuity ---------------------------------------------------------------------------------
_cp=$PASS; _cf=$FAIL; _cl=${#FAILURES[@]}
pass "canary: pass() counts"; fail "canary: fail() counts (EXPECTED)"
if [[ "$PASS" -ne $((_cp+1)) || "$FAIL" -ne $((_cf+1)) || "${#FAILURES[@]}" -ne $((_cl+1)) ]]; then
  printf '  FATAL: the assertion helpers are not counting; every verdict above is void.\n' >&2; exit 2
fi
PASS=$((PASS-1)); FAIL=$((FAIL-1)); unset 'FAILURES[-1]'
if [[ "$((PASS + FAIL))" -ne 10 ]]; then
  printf '  FATAL: anti-vacuity: %s assertions ran; exactly 10 are expected.\n' "$((PASS + FAIL))" >&2
  exit 1
fi
echo "=== Results: $PASS/$((PASS+FAIL)) passed, $FAIL failed ==="
[[ "${#FAILURES[@]}" -eq 0 ]]
