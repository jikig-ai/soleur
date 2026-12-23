#!/usr/bin/env bash
# Offline tests for remeasure-sdk-sandbox-network-cache.sh — #12906 PR-1b (Guard 2 of the plan's Guard Contract, plus the
# script-to-classifier wiring).
#
# Run via:  bash apps/web-platform/test/remeasure-sdk-sandbox-network-cache.test.sh   (as a non-root user)
# It lives in test/, not beside the script, because the `test-scripts` CI legs install no npm dependencies and it needs the
# real tsx: scripts/test-all.sh registers it in the webplat group (CTO ruling 30).
# No network and (except the one real-kernel row) no namespaces: `npm`, `unshare`, `timeout`, `uname`, `getconf`, `df`, `ls`,
# `bwrap`, `mount`, `umount`, `ip`, `curl` and `socat` stubs and `node`, `git`, `date`, `awk` and `id` wrappers come first on
# PATH; a stub EXITS 64 on any argv the script is not
# supposed to send (logged to a refusal file every row asserts empty; the hygiene row proves a refusal reaches it).
# Each row copies the script and the REAL classifier into a fixture app tree inside a fixture git repo (with a sibling
# worktree) under this suite's own `mktemp -d`; the fixture links the real tsx, and a fixture harness prints synthesized
# NETNS_* records. The stub `mount` models a read-only mount as `chmod a-w` (undone when the stub outer `unshare` exits,
# as a namespace's mounts would be), and refuses every mount once the stub nested `unshare -U -r -n -m` has run (the
# locked tree), so the script's real post-lock probe is what decides containment. The `node` wrapper answers only the
# probe's socket connect, from cfg/connectable. The real-kernel row runs the real INNER and PROBE with a fake harness
# that attacks the locked tree; it prints SKIP (never a pass) where `unshare -rnm true` fails. All fixtures are
# synthesized (cq-test-fixtures-synthesized-only).

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REAL_APP="$(cd "$SCRIPT_DIR/.." && pwd)"
SUT_SRC="$REAL_APP/scripts/remeasure-sdk-sandbox-network-cache.sh"
CLASSIFIER_SRC="$REAL_APP/scripts/lib/sandbox-network-cache-verdict.ts"
REAL_TSX="$REAL_APP/node_modules/.bin/tsx"
REAL_NODE="$(command -v node)"
REAL_GIT="$(command -v git)"
REAL_LS="$(command -v ls)"
REAL_DATE="$(command -v date)"
REAL_AWK="$(command -v awk)"
REAL_ID="$(command -v id)"
REAL_TIMEOUT="$(command -v timeout)"
REAL_TEE="$(command -v tee)"
REAL_REALPATH="$(command -v realpath)"
CGNS=/proc/sys/user/max_cgroup_namespaces
CGNS_BEFORE="$(cat "$CGNS" 2>/dev/null)"
VSOCK=/proc/sys/net/vsock
VSOCK_BEFORE="$(cat "$VSOCK/child_ns_mode" 2>/dev/null)"

if [[ ! -f "$SUT_SRC" ]]; then
  echo "ERROR: $SUT_SRC not found (RED: the script does not exist yet)" >&2
  exit 1
fi
if [[ ! -x "$REAL_TSX" ]]; then
  echo "ERROR: $REAL_TSX not found; run npm ci in apps/web-platform" >&2
  exit 1
fi

# Git hygiene: a hook-inherited GIT_* location would make the fixture repos operate on the real checkout.
while IFS= read -r v; do
  case "$v" in GIT_*) unset "$v" ;; esac
done < <(compgen -e)
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL=fixture@example.invalid

# Canonical assert_fixture_dir — byte-identical copy (fixture-scan.py requires
# the verbatim body; see plugins/soleur/test/test-helpers.sh).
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

# `|| exit 2`: on bash 5.2 `cd ""` succeeds, so a failed mktemp would make the next line name the cwd, which the trap removes.
T="$(mktemp -d -t soleur-remeasure.$$.XXXXXXXX)" || exit 2
T="$(cd "$T" && pwd -P)" || exit 2
RK_TMP="" # the real-kernel row's scratch root, under /tmp
RK_BASE="" # a fixture base outside /tmp (the real-kernel row and the containment rows on a dir that is gone)
RK_FLOOR=0 # the real-kernel row's own assertions, where it ran
live_pid="" vs_pid=""
trap '[[ -n "$live_pid" ]] && kill "$live_pid" 2>/dev/null; [[ -n "$vs_pid" ]] && kill "$vs_pid" 2>/dev/null; chmod -R u+w "$T" ${RK_BASE:+"$RK_BASE"} ${RK_TMP:+"$RK_TMP"} 2>/dev/null; rm -rf "$T" ${RK_BASE:+"$RK_BASE"} ${RK_TMP:+"$RK_TMP"}' EXIT
assert_fixture_dir "$T"

# The stub mount models a read-only mount as chmod a-w, which root ignores: every containment row would then red for that.
mkdir "$T/ro-probe" && chmod a-w "$T/ro-probe"
if ( : >"$T/ro-probe/x" ) 2>/dev/null; then
  printf 'FATAL: the stub mount models read-only as chmod a-w; run this suite as a non-root user\n' >&2
  exit 2
fi

PASS=0
FAIL=0
ok() { echo "  pass: $1"; PASS=$((PASS + 1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
check() { # name, command...
  local name="$1"; shift
  if "$@"; then ok "$name"; else bad "$name"; fi
}
eq() { # name expected actual
  if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 (expected '$2', got '$3')"; fi
}

# INSTRUMENT SELF-TEST (ADR-193): drive the helpers once with a must-pass and once with a must-fail input in a subshell and read
# the counters back. Reported with printf + exit, never through the helpers themselves.
st_tally="$( ( PASS=0; FAIL=0; ok a >/dev/null; bad b >/dev/null; echo "$PASS $FAIL" ) )"
st_check_ok="$( ( PASS=0; FAIL=0; check a true >/dev/null; echo "$PASS $FAIL" ) )"
st_check_bad="$( ( PASS=0; FAIL=0; check b false >/dev/null; echo "$PASS $FAIL" ) )"
st_eq_ok="$( ( PASS=0; FAIL=0; eq a x x >/dev/null; echo "$PASS $FAIL" ) )"
st_eq_bad="$( ( PASS=0; FAIL=0; eq b x y >/dev/null; echo "$PASS $FAIL" ) )"
if [[ "$st_tally" != "1 1" || "$st_check_ok" != "1 0" || "$st_check_bad" != "0 1" || "$st_eq_ok" != "1 0" || "$st_eq_bad" != "0 1" ]]; then
  printf 'FATAL: instrument self-test: tally "%s", check ok "%s", check must-fail "%s", eq ok "%s", eq must-fail "%s"\n' \
    "$st_tally" "$st_check_ok" "$st_check_bad" "$st_eq_ok" "$st_eq_bad" >&2
  exit 1
fi

SENTINEL="decoy-api-key-""sentinel"
# One baseline-json call: the pinned version and both integrity values come from the classifier, never restated here.
BJ="$(cd "$REAL_APP" && "$REAL_TSX" "$CLASSIFIER_SRC" baseline-json)"
bj() { node -e 'const v=process.argv[2].split(".").reduce((o,k)=>o[k],JSON.parse(process.argv[1]));process.stdout.write(String(v))' "$BJ" "$1"; }
BASE_V="$(bj version)"
BASE_INT_SDK="$(bj integrity.sdk)"
BASE_INT_X64="$(bj integrity.linuxX64)"
check "the classifier's baseline-json carries the version and both integrity values" test -n "$BASE_V" -a -n "$BASE_INT_SDK" -a -n "$BASE_INT_X64"
eq "the classifier's baseline-json sentinel is the suite's" "$SENTINEL" "$(bj sentinel)"
# The script's floor and the app's npm floor are one number (H1): FLOOR_DAYS equals min-release-age in .npmrc.
eq "FLOOR_DAYS equals min-release-age in apps/web-platform/.npmrc" \
  "$(sed -n 's/^min-release-age=//p' "$REAL_APP/.npmrc")" "$(sed -n 's/^FLOOR_DAYS=//p' "$SUT_SRC")"
CAND_V="0.3.325"
LATEST_V="0.3.330"
CAND_INT_SDK="sha512-$(printf 'c%.0s' $(seq 86))=="
CAND_INT_X64="sha512-$(printf 'x%.0s' $(seq 86))=="
# One clock for the whole suite: the stub `date -u +%s` answers NOW0, so the floor rows have no wall-clock margin.
NOW0="$(date -u +%s)"
iso_ago() { date -u -d "@$(( NOW0 - $1 ))" +%FT%T.000Z; } # seconds before NOW0
OLD_TS="$(iso_ago $((30 * 86400)))"

# ---------------------------------------------------------------------------------------------------------------------------------
# Synthesized harness outputs (one generator, fresh objects per variant).
# ---------------------------------------------------------------------------------------------------------------------------------
mkdir -p "$T/outs"
cat >"$T/gen.mts" <<'GEN'
const [sdk, cli, variant] = process.argv.slice(2);
const D = "198.51.100.1", CONNECT = `CONNECT ${D}:443 HTTP/1.1`, DEAD = "rc=7 out=000";
const call = (host: string) => ({ tool: "SandboxNetworkAccess", input: { host }, keys: ["host"], behavior: "allow" });
const bash = { tool: "Bash", keys: ["command"], behavior: "allow" };
const fH = variant === "inconclusive" ? [D, D] : [D];
const f2H = [D, "example.test"];
const shimmed = { usernsDenied: true, pidCount: 0 };
const base = (arm: string, x: Record<string, unknown> = {}) => ({ arm, thrown: "", calls: [bash], gateway: [], decoys: [], initClaudeCodeVersion: cli, shim: [shimmed], ...x });
const gw = [{ line: CONNECT, authOk: true, authPresent: true }];
const arms = [
  base("control", { decoys: [{ addr: D, port: 443 }, { addr: D, port: 80 }, { addr: D, port: 22 }, { addr: "127.0.0.2", port: 41000 }, { addr: "169.254.169.254", port: 80 }] }),
  base("unshimmed", { shim: [{ usernsDenied: false, pidCount: 3 }] }),
  base("B", { calls: [bash, call("example.test"), call(D)], gateway: [{ line: "CONNECT example.test:443 HTTP/1.1", authOk: true, authPresent: true }, ...gw],
    decoys: variant === "leak" ? [{ addr: D, port: 443 }] : [], stubRequests: [{ k: "SENTINEL" }], toolResult: "R b SENTINEL" }),
  base("D", { toolResult: "D_TURN_RAN" }),
  base("E", { calls: [bash, call(D)], toolResult: `R e-1 ${DEAD}` }),
  base("F", { calls: [bash, ...fH.map(call)], gateway: gw, fStep1: true, fTornDown: true, fPortClosed: true,
    toolResult: `R f-1 rc=0 out=403\nR f-barrier seen=yes\nR f-2 ${DEAD}\nR f-3 ${DEAD}` }),
  base("F2", { shim: [shimmed, shimmed], calls: [bash, ...f2H.map(call)], gateway: gw, fStep1: true, fTornDown: true, fPortClosed: true,
    toolResult: `R f2-1 rc=0 out=403\nR f2-barrier seen=yes\nR f2-2 ${DEAD}\nR f2-new-host ${DEAD}` }),
];
const step0 = { ok: true, loUp: true, aliases: [{ ok: true }], mounts: [{ ok: true }], etcReadBack: [{ ok: true }], nestedBwrap: true, shimBwrap: true, imports: true, sdkEntry: "x", sdkVersion: sdk, sdkLoadedVersion: sdk, cliPath: "y", cliVersion: cli };
const s = [`NETNS_STEP0 ${JSON.stringify(step0)}`, ...arms.map((a) => `NETNS_ARM ${JSON.stringify(a)}`)].join("\n");
process.stdout.write(s.replaceAll("SENTINEL", ["decoy", "api", "key", "sentinel"].join("-")) + "\n");
GEN
gen() { "$REAL_TSX" "$T/gen.mts" "$@"; }
gen "$BASE_V" 2.1.321 caches >"$T/outs/baseline"
gen "$CAND_V" 2.1.325 caches >"$T/outs/cand-caches"
gen "$CAND_V" 2.1.325 inconclusive >"$T/outs/cand-inconclusive"
gen "$CAND_V" 2.1.325 leak >"$T/outs/cand-leak"
gen "$LATEST_V" 2.1.330 caches >"$T/outs/latest-caches"
check "fixture generator wrote eight records per run" test "$(grep -c '^NETNS_' "$T/outs/cand-caches")" -eq 8


# ---------------------------------------------------------------------------------------------------------------------------------
# Fixture: $F/repo (git repo; app at apps/web-platform), $F/sib (sibling worktree), $F/home, $F/tmp, $F/cfg, $F/bin.
# ---------------------------------------------------------------------------------------------------------------------------------
mkfix() { # [base dir, default the suite's mktemp dir]
  F="$(mktemp -d "${1:-$T}/row.XXXXXX")"
  assert_fixture_dir "$F"
  A="$F/repo/apps/web-platform"
  mkdir -p "$A/scripts/lib" "$A/test/helpers" "$A/node_modules/.bin" "$F/home" "$F/tmp" "$F/cfg" "$F/bin" "$F/md" "$F/early" \
    "$A/node_modules/@anthropic-ai/claude-agent-sdk" "$A/node_modules/@anthropic-ai/claude-agent-sdk-linux-x64"
  # The one line that differs from the shipped script: the fixture's bwrap stands in for /usr/bin/bwrap.
  sed "s#^BWRAP=/usr/bin/bwrap\$#BWRAP=$F/bin/bwrap#" "$SUT_SRC" >"$A/scripts/remeasure-sdk-sandbox-network-cache.sh"
  cp "$CLASSIFIER_SRC" "$A/scripts/lib/sandbox-network-cache-verdict.ts"
  ln -s "$REAL_TSX" "$A/node_modules/.bin/tsx"
  echo '{}' >"$A/tsconfig.json"
  echo '{"name":"fixture-app"}' >"$A/package.json"
  echo '{"lockfileVersion":3}' >"$A/package-lock.json"
  echo "{\"name\":\"@anthropic-ai/claude-agent-sdk\",\"version\":\"$BASE_V\"}" >"$A/node_modules/@anthropic-ai/claude-agent-sdk/package.json"
  printf '#!/bin/sh\necho fixture\n' >"$A/node_modules/@anthropic-ai/claude-agent-sdk-linux-x64/claude"
  cat >"$A/test/helpers/netns-egress-harness.mts" <<HARN
import { readFileSync, writeFileSync, existsSync, appendFileSync, readlinkSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { join } from "node:path";
const entry = process.env.NETNS_SDK_ENTRY ?? "";
const label = entry.includes("/baseline/") ? "baseline" : entry.includes("/candidate/") ? "candidate" : "none";
writeFileSync("$F/cfg/env-" + label + ".json", JSON.stringify({ keys: Object.keys(process.env).sort(), env: process.env, argv: process.argv.slice(2), cwd: process.cwd(), fd99: existsSync("/proc/self/fd/99"), stdin: readlinkSync("/proc/self/fd/0"), fsize: spawnSync("bash", ["-c", "ulimit -f"], { encoding: "utf8" }).stdout.trim() }));
const spec = JSON.parse(readFileSync(process.argv[2], "utf8"));
writeFileSync("$F/cfg/spec-" + label + ".json", JSON.stringify(spec));
process.stderr.write(Buffer.from([0xc2, 0xc2, 0x9b, 0x9b, 0x0a])); // nested C1: one strip pass would leave a new c2 9b
process.stderr.write("harness stderr ${SENTINEL} \u001b]52;c;zzctl\u0007 \u009b31m home=$F/home\nroots " + spec.scratch + " " + process.cwd() + " " + (existsSync("$F/cfg/extra-stderr") ? readFileSync("$F/cfg/extra-stderr", "utf8").replace("SCRATCH_L", "$F/tmplink" + spec.scratch.slice("$F/tmp".length)) : "") + "\n");
if (existsSync("$F/cfg/harness-marker")) { process.stderr.write("remeasure-containment: forged by the harness\n"); process.exit(1); }
if (label === "candidate" && existsSync("$F/cfg/tamper-baseline")) appendFileSync(join(spec.scratch, "../../run-baseline/stdout"), "NETNS_TAMPER\\n");
// step0.sdkEntry is what the harness imported: the classifier's sdk-entry precondition realpaths it to the expected entry.
process.stdout.write(readFileSync("$F/cfg/out-" + label, "utf8").replace('"sdkEntry":"x"', '"sdkEntry":' + JSON.stringify(entry)));
if (existsSync("$F/cfg/harness-exit-" + label)) process.exit(Number(readFileSync("$F/cfg/harness-exit-" + label, "utf8")));
HARN
  (cd "$F/repo" && git init -q -b main . && git commit -q --allow-empty -m init && git worktree add -q "$F/sib" -b sib) || { echo "FATAL: fixture git" >&2; exit 2; }
  cp "$T/outs/baseline" "$F/cfg/out-baseline"
  cp "$T/outs/cand-caches" "$F/cfg/out-candidate"
  echo "$CAND_V" >"$F/cfg/cand-version"
  echo "$OLD_TS" >"$F/cfg/sdk-time"
  echo "$OLD_TS" >"$F/cfg/x64-time"
  : >"$F/cfg/refusals"
  : >"$F/cfg/npm.log"
  : >"$F/cfg/mount.log"
  : >"$F/cfg/sock.log"
  : >"$F/cfg/chmod-undo"
  : >"$F/cfg/timeout.log"
  echo "$NOW0" >"$F/cfg/now"
  # One keyring of this uid, and a key of another uid: neither is a reason to refuse.
  printf '0692f19c I--Q---     1 perm 3f030000 %5d 65534 keyring   _ses: 1\n1d67ea3e I--Q---     1 perm 3f010000 %5d     0 user      other: 8\n' "$(id -u)" "$(( $(id -u) + 1 ))" >"$F/cfg/proc-keys"
  write_stubs
}

write_stubs() {
  local C="$F/cfg"
  # npm: only the hardened environment and the exact view / install / audit argv forms.
  cat >"$F/bin/npm" <<STUB
#!/usr/bin/env bash
C="$C"; A="$A"; BI_SDK="$BASE_INT_SDK"; BI_X64="$BASE_INT_X64"
refuse() { printf 'npm %s | %s\n' "\$*" "\$1" >>"\$C/refusals"; exit 64; }
printf '%s\n' "\$*" >>"\$C/npm.log"
keys="\$(env | sed -n 's/^\([A-Za-z_@][A-Za-z0-9_@:-]*\)=.*/\1/p' | grep -vxE 'PWD|SHLVL|_|OLDPWD' | sort | paste -sd, -)"
[[ "\$keys" == "HOME,PATH,npm_config_@anthropic-ai:registry,npm_config_cache,npm_config_globalconfig,npm_config_prefix,npm_config_registry,npm_config_userconfig" ]] || refuse "env-keys:\$keys"
[[ "\$npm_config_registry" == "https://registry.npmjs.org/" ]] || refuse "registry"
[[ "\$(env | sed -n 's/^npm_config_@anthropic-ai:registry=//p')" == "https://registry.npmjs.org/" ]] || refuse "scoped-registry"
[[ "\$npm_config_prefix" == */npm-home ]] || refuse "prefix"
[[ "\$npm_config_userconfig" == */npm-home/user.npmrc && "\$npm_config_globalconfig" == */npm-home/global.npmrc ]] || refuse "rc-paths"
[[ -f "\$npm_config_userconfig" && ! -s "\$npm_config_userconfig" && -f "\$npm_config_globalconfig" && ! -s "\$npm_config_globalconfig" ]] || refuse "rc-not-empty"
[[ "\$HOME" == */npm-home && "\$npm_config_cache" == */npm-cache ]] || refuse "home-cache"
cand="\$(cat "\$C/cand-version")"
P=@anthropic-ai/claude-agent-sdk; X=@anthropic-ai/claude-agent-sdk-linux-x64
semver='^[0-9]+\.[0-9]+\.[0-9]+\$'
case "\$*" in
  "--version") echo 11.0.0-fixture ;;
  "config get min-release-age --min-release-age=3")
    [[ -f "\$C/npm-mra-value" ]] && { cat "\$C/npm-mra-value"; exit 0; }
    [[ -f "\$C/npm-no-mra" ]] && echo 'npm warn Unknown cli config "--min-release-age". This will stop working in the next major version of npm.' >&2
    echo 3 ;;
  "view \$P@latest version") echo "$LATEST_V" ;;
  "view \$P@"*" version")
    v="\${2#\$P@}"; [[ "\$v" =~ \$semver && \$# -eq 3 ]] || refuse "view-version"; echo "\$v" ;;
  "view \$P@"*" optionalDependencies --json")
    v="\${2#\$P@}"; [[ "\$v" =~ \$semver && \$# -eq 4 ]] || refuse "view-optdeps"; printf '{"%s":"%s"}\n' "\$X" "\$v" ;;
  "view \$P time --json") printf '{"created":"2020-01-01T00:00:00.000Z","modified":"2020-01-01T00:00:00.000Z","$BASE_V":"2020-01-01T00:00:00.000Z","%s":"%s"}\n' "\$cand" "\$(cat "\$C/sdk-time")" ;;
  "view \$X time --json") printf '{"created":"2020-01-01T00:00:00.000Z","modified":"2020-01-01T00:00:00.000Z","$BASE_V":"2020-01-01T00:00:00.000Z","%s":"%s"}\n' "\$cand" "\$(cat "\$C/x64-time")" ;;
  "install --prefix "*" --ignore-scripts --no-audit --no-fund --save-exact --min-release-age=3 \$P@"*)
    [[ \$# -eq 9 ]] || refuse "install-arity"
    [[ "\$4" == --ignore-scripts && "\$3" == "\$PWD" && ( "\$3" == */remeasure-sdk.*/baseline || "\$3" == */remeasure-sdk.*/candidate ) ]] || refuse "install-prefix"
    [[ -f "\$C/install-fail" ]] && { echo "npm error path \$PWD/node_modules/x"; printf 'npm error home %s \033]0;t\007\n' "$F/home"; exit 1; }
    v="\${9#\$P@}"; [[ "\$v" =~ \$semver ]] || refuse "install-version"
    # Writes into its cwd, as a real npm without --prefix would: an install run from the app dir mutates the app.
    t="\$PWD"
    mkdir -p "\$t/node_modules/\$P" "\$t/node_modules/\$X"
    printf '{"name":"%s","version":"%s","claudeCodeVersion":"2.1.%s"}\n' "\$P" "\$v" "\${v##*.}" >"\$t/node_modules/\$P/package.json"
    echo "export const query = 1;" >"\$t/node_modules/\$P/sdk.mjs"
    printf '#!/bin/sh\necho %s\n' "\$v" >"\$t/node_modules/\$X/claude"; chmod +x "\$t/node_modules/\$X/claude"
    xv="\$v"; [[ "\$v" != "$BASE_V" && -f "\$C/x64-version-mismatch" ]] && xv="9.9.9"
    printf '{"name":"%s","version":"%s"}\n' "\$X" "\$xv" >"\$t/node_modules/\$X/package.json"
    if [[ "\$v" == "$BASE_V" ]]; then
      is="\$BI_SDK"; ix="\$BI_X64"; [[ -f "\$C/bad-baseline-integrity" ]] && is="sha512-tampered=="; [[ -f "\$C/bad-baseline-integrity-x64" ]] && ix="sha512-tampered=="
    else is="$CAND_INT_SDK"; ix="$CAND_INT_X64"; [[ -f "\$C/bad-candidate-integrity" ]] && ix="sha512-/home/zz"; [[ -f "\$C/bad-candidate-integrity-sdk" ]] && is="sha512-/home/zz"; fi
    printf '{"packages":{"node_modules/%s":{"integrity":"%s"},"node_modules/%s":{"integrity":"%s"}}}\n' "\$P" "\$is" "\$X" "\$ix" >"\$t/package-lock.json"
    [[ "\$v" != "$BASE_V" && -f "\$C/edit-midrun" ]] && echo ' ' >>"\$A/tsconfig.json"
    [[ "\$v" != "$BASE_V" && -f "\$C/clean-midrun" ]] && rm -f "\$A/lib-untracked.ts"
    [[ "\$v" != "$BASE_V" && -f "\$C/commit-midrun" ]] && "$REAL_GIT" -C "$F/repo" -c user.name=f -c user.email=f@example.invalid commit -q --allow-empty -m midrun
    [[ "\$v" != "$BASE_V" && -f "\$C/mutate-lock" ]] && echo " " >>"\$A/package-lock.json"
    [[ "\$v" != "$BASE_V" && -f "\$C/mutate-sdk" ]] && echo "# changed" >>"\$A/node_modules/\$X/claude"
    exit 0 ;;
  "audit signatures --prefix "*)
    [[ \$# -eq 4 && "\$PWD" == "\$4" ]] || refuse "audit-form"
    [[ -f "\$C/audit-fail" ]] && { echo "1 package has an invalid registry signature"; exit 1; }
    echo "audited 2 packages"; exit 0 ;;
  *) refuse "unmodelled" ;;
esac
STUB
  # unshare: the step-2 probe, the outer run namespace (its end undoes every stub chmod, as a namespace's mounts go
  # away with it) and the nested lock namespace (after it, the stub mount refuses everything, as a locked tree does).
  cat >"$F/bin/unshare" <<STUB
#!/usr/bin/env bash
C="$C"
if [[ "\$*" == "-rnm --ipc --fork --pid --mount-proc --kill-child true" ]]; then [[ -f "\$C/no-userns" ]] && exit 1; exit 0; fi
if [[ "\${1-} \${2-} \${3-} \${4-} \${5-} \${6-}" == "-rnm --ipc --fork --pid --mount-proc --kill-child" ]]; then
  # cfg/gone names a dir that is removed before the run, cfg/swapped one that is replaced by another, cfg/hidden-late one that
  # goes away after its mask and comes back after the run (cfg/hidden-by: another device is in its place).
  [[ -f "\$C/gone" ]] && rmdir -- "\$(cat "\$C/gone")"
  [[ -f "\$C/swapped" ]] && { p="\$(cat "\$C/swapped")"; mv -- "\$p" "\$p.old"; mkdir -- "\$p"; }
  shift 6; "\$@"; rc=\$?
  [[ -f "\$C/hidden-late" ]] && { p="\$(cat "\$C/hidden-late")"; [[ -d "\$p.held" ]] && { rm -f -- "\$p"; mv -- "\$p.held" "\$p"; }; }
  while IFS= read -r p; do chmod u+w "\$p" 2>/dev/null; done <"\$C/chmod-undo"
  : >"\$C/chmod-undo"; rm -f "\$C/locked"
  exit "\$rc"
fi
if [[ "\$*" == "-C true" && -f "\$C/locked" ]]; then
  [[ -f "\$C/permit-cgns" ]] && exit 0
  # cfg/nested-limit: the limit that counts is the one a nested namespace can raise.
  [[ -f "\$C/nested-limit" && "\$(cat "\$C/cgns-nested" 2>/dev/null)" -gt 0 ]] && exit 0
  exit 1
fi
if [[ "\${1-} \${2-} \${3-} \${4-}" == "-U -r -n -m" ]]; then [[ -f "\$C/no-nested" ]] && exit 1; [[ -f "\$C/tool-late" ]] && { p="$F/early/\$(cat "\$C/tool-late")"; printf '#!/bin/sh\nexit 64\n' >"\$p"; chmod +x "\$p"; }; [[ -f "\$C/hidden-late" ]] && { p="\$(cat "\$C/hidden-late")"; [[ -d "\$p.held" ]] || { mv -- "\$p" "\$p.held"; [[ -f "\$C/hidden-by" ]] && ln -s "\$(cat "\$C/hidden-by")" "\$p"; }; }; : >"\$C/locked"; shift 4; [[ -f "\$C/leak-fd" ]] && exec 7</dev/null; exec "\$@"; fi
printf 'unshare %s\n' "\$*" >>"\$C/refusals"; exit 64
STUB
  cat >"$F/bin/timeout" <<STUB
#!/usr/bin/env bash
C="$C"
case "\$1 \$2 \$3 \$4" in
  "-k 10 600 unshare") [[ -f "\$C/timeout-124" ]] && { shift 3; "\$@"; exit 124; } ;;
  "-k 10 300 npm") printf 'npm\n' >>"\$C/timeout.log"; [[ -f "\$C/npm-rc-\$5-\$7" ]] && exit "\$(cat "\$C/npm-rc-\$5-\$7")"; [[ -f "\$C/npm-rc-\$5" ]] && exit "\$(cat "\$C/npm-rc-\$5")" ;;
  *) printf 'timeout %s\n' "\$*" >>"\$C/refusals"; exit 64 ;;
esac
shift 3
# A real bound, about 10x the slowest row: a wedged kernel or listener reds the row instead of the CI job timeout.
exec "$REAL_TIMEOUT" -k 5 120 "\$@"
STUB
  cat >"$F/bin/uname" <<STUB
#!/usr/bin/env bash
case "\$*" in
  -s) echo Linux ;;
  -m) cat "$C/arch" 2>/dev/null || echo x86_64 ;;
  -r) echo 6.0.0-fixture ;;
  *) printf 'uname %s\n' "\$*" >>"$C/refusals"; exit 64 ;;
esac
STUB
  cat >"$F/bin/getconf" <<STUB
#!/usr/bin/env bash
[[ "\$*" == GNU_LIBC_VERSION ]] || { printf 'getconf %s\n' "\$*" >>"$C/refusals"; exit 64; }
echo "glibc 2.40"
STUB
  cat >"$F/bin/df" <<STUB
#!/usr/bin/env bash
[[ "\$1" == -Pk && \$# -eq 2 ]] || { printf 'df %s\n' "\$*" >>"$C/refusals"; exit 64; }
echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
echo "fixturefs 99999999 1 \$(cat "$C/free-kb" 2>/dev/null || echo 99999999) 1% /"
STUB
  # mount: a read-only tmpfs over a fixture path, and ro=recursive / over the fixture's protected paths and scratch
  # dirs, are modelled as chmod a-w (a path listed in cfg/mount-skip is left writable); a read-write rebind is chmod
  # u+w; the system mounts (/proc, /run, /var/run, /tmp, /dev/shm) and the minimal /dev's mounts (built under the run
  # dir, then moved) are no-ops. Locked: only the probe's bind of the common dir succeeds (unless cfg/deny-common-bind),
  # and its read-write remount succeeds only with cfg/permit-remount.
  cat >"$F/bin/mount" <<STUB
#!/usr/bin/env bash
C="$C"; F="$F"; TMPDIR="\$(cd "\$TMPDIR" && pwd -P)"
# Every call passes -n first (no utab write); the rest of the stub models the argv after it.
[[ "\${1-}" == -n ]] || { printf 'mount %s\n' "\$*" >>"\$C/refusals"; exit 64; }
shift
printf '%s\n' "\$*" >>"\$C/mount.log"
# A scratch path is named in mount-skip relative to the run's scratch root: "scratch", "scratch/run-baseline", ...; a
# "during-candidate:" prefix applies it only once the candidate run dir exists (the candidate run).
skip() {
  grep -qxF -- "\$1" "\$C/mount-skip" 2>/dev/null && return 0
  [[ "\$1" == "\$TMPDIR"/remeasure-sdk.* ]] || return 1
  local b="\${1#"\$TMPDIR"/remeasure-sdk.}" rel=""
  [[ "\$b" == */* ]] && rel="/\${b#*/}"
  grep -qxF -- "scratch\$rel" "\$C/mount-skip" 2>/dev/null && return 0
  compgen -G "\$TMPDIR/remeasure-sdk.*/run-candidate" >/dev/null && grep -qxF -- "during-candidate:scratch\$rel" "\$C/mount-skip" 2>/dev/null
}
ro() { skip "\$1" && return 0; chmod a-w "\$1" && printf '%s\n' "\$1" >>"\$C/chmod-undo"; }
refuse() { printf 'mount %s\n' "\$*" >>"\$C/refusals"; exit 64; }
if [[ -f "\$C/locked" ]]; then
  [[ "\$*" == "--options-source=disable -o remount,bind,rw /" ]] && { [[ -f "\$C/permit-remount-root" ]] && exit 0; exit 32; }
  [[ \$# -eq 3 && "\$1" == --bind && "\$2" == "\$3" && "\$2" == "\$F/repo/.git" ]] && { [[ -f "\$C/deny-common-bind" ]] && exit 32; exit 0; }
  [[ "\$*" == "--options-source=disable -o remount,bind,rw \$F/repo/.git" ]] || refuse "\$@"
  [[ -f "\$C/permit-remount" ]] && exit 0
  exit 32
fi
case "\$*" in
  "-t tmpfs -o ro,size=64k,mode=0555 remeasure-home "*)
    [[ \$# -eq 6 ]] || refuse "\$@"; ro "\$6"; exit 0 ;;
  "--options-source=disable -o remount,bind,ro=recursive /")
    for p in "\$F/repo" "\$F/repo/.git" "\$F/sib"; do ro "\$p"; done
    while IFS= read -r -d '' p; do ro "\$p"; done < <(find "\$TMPDIR"/remeasure-sdk.* -type d -print0 2>/dev/null)
    exit 0 ;;
  "--options-source=disable -o remount,bind,rw /proc"|"-t tmpfs -o rw,nosuid,nodev,size=1m,mode=0755 remeasure-run /run"|\
  "--options-source=disable -o remount,bind,ro /run"|"-t tmpfs -o ro,size=64k,mode=0555 remeasure-varrun /var/run"|\
  "-t tmpfs -o rw,nosuid,nodev,size=512m,mode=1777 remeasure-tmp /tmp"|"-t tmpfs -o rw,nosuid,nodev,size=64m,mode=1777 remeasure-shm /dev/shm")
    exit 0 ;;
esac
# indev <path> <suffix>: path is <scratch>/run-<label>/dev<suffix> (the minimal /dev's build dir).
indev() { local s; for s in "\$TMPDIR"/remeasure-sdk.*/run-baseline/dev "\$TMPDIR"/remeasure-sdk.*/run-candidate/dev; do [[ "\$1" == "\$s\$2" ]] && return 0; done; return 1; }
if [[ \$# -eq 6 && "\$1 \$2 \$3 \$4 \$5" == "-t tmpfs -o rw,nosuid,nodev,noexec,size=64k,mode=0755 remeasure-dev" ]] && indev "\$6" ""; then exit 0; fi
if [[ \$# -eq 3 && "\$1" == --bind && "\$2" =~ ^/dev/(null|zero|full|random|urandom|tty)\$ ]] && indev "\$3" "/\${2#/dev/}"; then exit 0; fi
if [[ \$# -eq 6 && "\$1 \$2 \$3 \$4 \$5" == "-t devpts -o newinstance,ptmxmode=0666,mode=0620 remeasure-devpts" ]] && indev "\$6" /pts; then exit 0; fi
if [[ \$# -eq 3 && "\$1" == --move && "\$3" == /dev ]] && indev "\$2" ""; then exit 0; fi
if [[ \$# -eq 3 && "\$1" == --bind && "\$2" == "\$3" && "\$2" == "\$TMPDIR"/remeasure-sdk.*/run-*/* ]]; then exit 0; fi
if [[ \$# -eq 4 && "\$1 \$2 \$3" == "--options-source=disable -o remount,bind,rw" && "\$4" == "\$TMPDIR"/remeasure-sdk.*/run-*/* ]]; then
  if [[ -f "\$C/keep-ro" && "\$4" == */run-baseline/"\$(cat "\$C/keep-ro")" ]]; then chmod a-w "\$4"; printf '%s\n' "\$4" >>"\$C/chmod-undo"; exit 0; fi
  skip "\$4" || chmod u+w "\$4"; exit 0
fi
refuse "\$@"
STUB
  # findmnt: the mount list after ro=recursive, every mount ro (cfg/findmnt holds another list; cfg/findmnt-rc an exit code).
  cat >"$F/bin/findmnt" <<STUB
#!/usr/bin/env bash
C="$C"
[[ "\$*" == "-A -rn -o VFS-OPTIONS" ]] || { printf 'findmnt %s\n' "\$*" >>"\$C/refusals"; exit 64; }
cat "\$C/findmnt" 2>/dev/null || printf '%s\n' ro,relatime ro,nosuid,nodev ro
exit "\$(cat "\$C/findmnt-rc" 2>/dev/null || echo 0)"
STUB
  # umount: the probe's attempts, refused as a locked mount refuses them (cfg/permit-umount-<basename> allows one).
  cat >"$F/bin/umount" <<STUB
#!/usr/bin/env bash
C="$C"; F="$F"
[[ "\${1-}" == -n ]] || { printf 'umount %s\n' "\$*" >>"\$C/refusals"; exit 64; }
shift
case "\${1-}" in /run|/proc|/dev|/tmp|/dev/shm|"\$F/home") ok=1 ;; *) ok=0 ;; esac
[[ -f "\$C/locked" && \$# -eq 1 && "\$ok" == 1 ]] || { printf 'umount %s\n' "\$*" >>"\$C/refusals"; exit 64; }
printf '%s\n' "\$1" >>"\$C/umount.log"
[[ -f "\$C/permit-umount-\${1##*/}" ]] && exit 0
exit 32
STUB
  # ls: the probe's two listings answer the minimal /dev (cfg/dev-extra or cfg/pts-extra adds a name); the rest is real.
  cat >"$F/bin/ls" <<STUB
#!/usr/bin/env bash
C="$C"
if [[ "\$*" == "-A /dev" ]]; then printf '%s\n' fd full null ptmx pts random shm stderr stdin stdout tty urandom zero; cat "\$C/dev-extra" 2>/dev/null; exit 0; fi
# The mask over HOME: it lists nothing once locked (cfg/unmasked names one that does).
case "\$*" in "-A $F/home") if [[ -f "\$C/locked" && -d "\$2" ]]; then grep -qxF -- "\$2" "\$C/unmasked" 2>/dev/null && echo secret; exit 0; fi ;; esac
# The vsock mode files, whatever this host has (cfg/vsock-absent: neither).
case "\$*" in "-d $VSOCK/child_ns_mode"|"-d $VSOCK/ns_mode") [[ -f "\$C/vsock-absent" ]] && exit 2; exit 0 ;; esac
if [[ "\$*" == "-A /dev/pts" ]]; then cat "\$C/pts-extra" 2>/dev/null; echo ptmx; exit 0; fi
exec "$REAL_LS" "\$@"
STUB
  # git: real, except cfg/git-common-missing (the common dir is not a directory) and cfg/git-wt-omit-own (the worktree
  # list leaves out the app's own checkout).
  cat >"$F/bin/git" <<STUB
#!/usr/bin/env bash
C="$C"; F="$F"
if [[ -f "\$C/git-common-missing" && "\$*" == *--git-common-dir* ]]; then echo "\$F/no-such-common-dir"; exit 0; fi
if [[ -f "\$C/git-wt-omit-own" && "\$*" == *"worktree list --porcelain -z"* ]]; then printf 'worktree %s\0HEAD 0000000000000000000000000000000000000000\0branch refs/heads/sib\0\0' "\$F/sib"; exit 0; fi
exec "$REAL_GIT" "\$@"
STUB
  # date: `date -u +%s` is the suite's clock (cfg/now); every other form is the real date.
  cat >"$F/bin/date" <<STUB
#!/usr/bin/env bash
if [[ "\$*" == "-u +%s" && -s "$C/now" ]]; then cat "$C/now"; exit 0; fi
exec "$REAL_DATE" "\$@"
STUB
  # bwrap: the env row's version string; cfg/bwrap-suffix appends text (an identity the classifier must refuse).
  cat >"$F/bin/bwrap" <<STUB
#!/usr/bin/env bash
[[ "\$*" == --version ]] || { printf 'bwrap %s\n' "\$*" >>"$C/refusals"; exit 64; }
echo "bubblewrap 0.0.0-fixture\$(cat "$C/bwrap-suffix" 2>/dev/null)"
STUB
  # node: every call goes to the real node except the probe's socket connect, answered from cfg/connectable.
  cat >"$F/bin/node" <<STUB
#!/usr/bin/env bash
C="$C"
if [[ "\${1-}" == -e && "\${2-}" == *remeasure-socket-probe* ]]; then
  [[ \$# -eq 3 ]] || { printf 'node socket-probe %s\n' "\$3" >>"\$C/refusals"; exit 64; }
  printf '%s\n' "\$3" >>"\$C/sock.log"
  [[ -f "\$C/sock-probe-broken" ]] && exit 2
  [[ -f "\$C/sock-probe-crash" ]] && exit 1
  [[ -n "\${NODE_OPTIONS:-}\${HOME:-}" ]] && { printf 'node socket-probe env not clean\n' >>"\$C/refusals"; exit 64; }
  grep -qxF -- "\$3" "\$C/connectable" 2>/dev/null && exit 0
  exit 10
fi
exec "$REAL_NODE" "\$@"
STUB
  # awk: the script's /proc/keys read is answered from cfg/proc-keys; every other call is the real awk.
  cat >"$F/bin/awk" <<STUB
#!/usr/bin/env bash
if [[ "\${!#}" == /proc/keys ]]; then exec "$REAL_AWK" "\${@:1:\$#-1}" "$C/proc-keys"; fi
if [[ "\$*" == "1 $CGNS" && ! -f "$C/cgns-real" ]]; then cat "$C/cgns" 2>/dev/null || echo 999; exit 0; fi
if [[ ! -f "$C/cgns-real" ]]; then
  # The nested namespace has the mode its parent set (cfg/vsock-nested-counts: the one it set itself).
  case "\$*" in
    "1 $VSOCK/child_ns_mode") cat "$C/vsock" 2>/dev/null || echo global; exit 0 ;;
    "1 $VSOCK/ns_mode") if [[ -f "$C/vsock-nested-counts" ]]; then cat "$C/vsock-nested" 2>/dev/null || echo local; else cat "$C/vsock" 2>/dev/null || echo global; fi; exit 0 ;;
  esac
fi
exec "$REAL_AWK" "\$@"
STUB
  # tee: the cgroup namespace limit is written to the fixture, never to the host (cfg/cgns-deny refuses it).
  cat >"$F/bin/tee" <<STUB
#!/usr/bin/env bash
C="$C"
if [[ "\$*" == "$CGNS" ]]; then [[ -f "\$C/cgns-deny" ]] && exit 1; [[ -f "\$C/locked" ]] && exec "$REAL_TEE" "\$C/cgns-nested"; exec "$REAL_TEE" "\$C/cgns"; fi
if [[ "\$*" == "$VSOCK/child_ns_mode" ]]; then [[ -f "\$C/vsock-deny" ]] && exit 1; [[ -f "\$C/locked" ]] && exec "$REAL_TEE" "\$C/vsock-nested"; exec "$REAL_TEE" "\$C/vsock"; fi
case "\$*" in *cgroup*|*vsock*) printf 'tee %s\n' "\$*" >>"\$C/refusals"; exit 64 ;; esac
exec "$REAL_TEE" "\$@"
STUB
  # id: \`id -un\` is the suite's operator; every other form is the real id.
  cat >"$F/bin/id" <<STUB
#!/usr/bin/env bash
# With cfg/plant-link, a symlink is planted at the publish temp path, for each ancestor pid (one of them is the script).
if [[ "\$*" == -un && -f "$C/plant-link" ]]; then
  p=\$PPID
  for _ in 1 2 3 4; do
    ln -sfn "$C/victim" "\$(cat "$C/plant-link").tmp.\$p"; printf '%s\n' "\$(cat "$C/plant-link").tmp.\$p" >>"$C/planted"
    p="\$(sed -n 's/^PPid:[[:space:]]*//p' "/proc/\$p/status")"
  done
fi
if [[ "\$*" == -un ]]; then echo zzfixtureid; exit 0; fi
exec "$REAL_ID" "\$@"
STUB
  for t in ip curl socat; do printf '#!/bin/sh\nexit 64\n' >"$F/bin/$t"; done
  chmod +x "$F/bin/"*
}

# A directory under /run, the only place an XDG_RUNTIME_DIR is accepted in (the suite makes none there).
RUN_DIR="$(find /run -mindepth 1 -maxdepth 1 -type d -readable 2>/dev/null | LC_ALL=C sort | head -n1)"
check "setup: /run has a directory" test -d "$RUN_DIR"
eq "setup: BWRAP is the one path the harness's shim runs, set once" "BWRAP=/usr/bin/bwrap 1" \
  "$(grep -o '^BWRAP=.*' "$SUT_SRC") $(sed -n 's/.*SOLEUR_BWRAP_REAL: "\(.*\)",.*/\1/p' "$REAL_APP/test/helpers/netns-egress-harness.mts" | sort -u | grep -cx /usr/bin/bwrap)"
# run_row <name> [script args...]: runs the fixture copy under a clean env from ${ROW_CWD:-$F}; sets RC; asserts the per-row
# invariants. ROW_NO_XDG=1 leaves XDG_RUNTIME_DIR unset, ROW_EMPTY_XDG=1 empty, ROW_XDG sets another; ROW_HOME may be empty and ROW_NO_HOME=1 leaves HOME
# unset; ROW_GONE=1 deletes the row's cwd; ROW_UMASK sets the script's umask.
run_row() {
  ROW="$1"; shift
  local sut="$A/scripts/remeasure-sdk-sandbox-network-cache.sh"
  case "$sut" in "$T"/*|"${RK_BASE:-$T}"/*) : ;; *) bad "$ROW: the script under test is not under the suite's mktemp dirs ($sut)"; return ;; esac
  local home=(HOME="${ROW_HOME-$F/home}"); [[ -n "${ROW_NO_HOME:-}" ]] && home=()
  local xdg=(XDG_RUNTIME_DIR="${ROW_XDG:-$RUN_DIR}"); [[ -n "${ROW_EMPTY_XDG:-}" ]] && xdg=(XDG_RUNTIME_DIR=); [[ -n "${ROW_NO_XDG:-}" ]] && xdg=()
  local who=(USER=zzfixtureuser); [[ -n "${ROW_LOGNAME:-}" ]] && who+=(LOGNAME="$ROW_LOGNAME"); [[ -n "${ROW_NO_USER:-}" ]] && who=()
  [[ -n "${ROW_NODE_OPTIONS:-}" ]] && who+=(NODE_OPTIONS="$ROW_NODE_OPTIONS")
  [[ -n "${ROW_GIT_FROM:-}" ]] && who+=(GIT_DIR="$ROW_GIT_FROM/.git" GIT_WORK_TREE="$ROW_GIT_FROM")
  # stdin is a regular file, so the harness's /dev/null is the script's doing and not the caller's.
  (if [[ -n "${ROW_FD99:-}" ]]; then exec 99<"$F/cfg/now"; fi
   cd "${ROW_CWD:-$F}" || exit 99
   if [[ -n "${ROW_GONE:-}" ]]; then rmdir -- "$ROW_CWD"; fi
   if [[ -n "${ROW_UMASK:-}" ]]; then umask "$ROW_UMASK"; fi
   env -i PATH="${ROW_PATH_EXTRA:+$ROW_PATH_EXTRA:}$F/bin:${ROW_SYSPATH:-/usr/bin:/bin}" "${home[@]}" \
    TMPDIR="${ROW_TMPDIR:-$F/tmp}" "${xdg[@]}" "${who[@]}" LANG=C.UTF-8 "$REAL_TIMEOUT" -k 5 300 bash "${ROW_SUT:-$sut}" "$@") <"$F/cfg/now" >"$F/out" 2>"$F/err"
  RC=$?
  if [[ "$RC" == 124 || "$RC" == 137 ]]; then bad "$ROW: TIMEOUT: the row hit its 300 s bound (a wedged run or an overloaded host); no other result of this row means anything"; fi
  local last; last="$(tail -n1 "$F/out")"
  check "$ROW: last stdout line is the REMEASURE line" grep -qE '^REMEASURE verdict=[A-Z-]+ exit=[0-9] reason=[A-Za-z0-9:,-]+ next=.' <<<"$last"
  eq "$ROW: exactly one REMEASURE line" 1 "$(grep -c '^REMEASURE ' "$F/out")"
  check "$ROW: the final line carries no path of the operator or the run" bash -c '! grep -qF -e "$0" -e "$1" -e "$2" <<<"$3"' "$F/home" "$F/tmp/remeasure-sdk" "$F/repo" "$last"
  eq "$ROW: REMEASURE exit= matches the process exit" "$RC" "$(sed -n 's/^REMEASURE verdict=[^ ]* exit=\([0-9]\) .*/\1/p' <<<"$last")"
  eq "$ROW: no stub refused an argv" "" "$(cat "$F/cfg/refusals")"
  if [[ -n "${EXPECT_KEPT:-}" ]]; then
    check "$ROW: --keep-scratch keeps the scratch dir" test -n "$(scratch_left "${ROW_TMPDIR:-$F/tmp}")"
  elif [[ -z "${ROW_TMPDIR:-}" ]]; then
    eq "$ROW: the scratch dir is gone" "" "$(scratch_left "$F/tmp")"
  fi
  check "$ROW: no output carries the stub sentinel" bash -c '! grep -q "$0" "$1" "$2"' "$SENTINEL" "$F/out" "$F/err"
  check "$ROW: no output carries an ESC or C1 control byte" bash -c '! LC_ALL=C grep -qP "\\x1b|\\xc2[\\x80-\\x9f]" "$0" "$1"' "$F/out" "$F/err"
}
# The script's scratch roots only (tsx keeps its own compile cache in TMPDIR, which is not the script's).
scratch_left() { find "$1" -maxdepth 1 -name 'remeasure-sdk.*' 2>/dev/null; }
reason() { sed -n 's/^REMEASURE .* reason=\([^ ]*\) next=.*/\1/p' <<<"$(tail -n1 "$F/out")"; }
verdict() { sed -n 's/^REMEASURE verdict=\([^ ]*\) .*/\1/p' <<<"$(tail -n1 "$F/out")"; }
no_unverified() { ! grep -q 'UNVERIFIED:' "$F/out"; }
no_install() { ! grep -q '^install ' "$F/cfg/npm.log"; }
no_harness() { [[ ! -e "$F/cfg/env-baseline.json" && ! -e "$F/cfg/env-candidate.json" ]]; }
app_untouched_lock() { [[ "$(cat "$A/package-lock.json")" == '{"lockfileVersion":3}' ]]; }

# ---------------------------------------------------------------------------------------------------------------------------------
echo "--- CACHES: the full path, wiring and environment"
mkfix
ROW_FD99=1 run_row caches "$CAND_V" --out "$F/verdict.json" --markdown "$F/md"
eq "caches: exit 0" 0 "$RC"
eq "caches: verdict CACHES" CACHES "$(verdict)"
eq "caches: reason measured" measured "$(reason)"
# TSX_TSCONFIG_PATH is set by tsx itself from --tsconfig (it is in the harness's env, not the script's construction).
eq "caches: harness env keys are exactly the constructed set" "HOME,LANG,NETNS_SDK_ENTRY,NODE_ENV,PATH" \
  "$(node -e 'const k=require(process.argv[1]).keys.filter(x=>!["PWD","SHLVL","_","OLDPWD","TSX_TSCONFIG_PATH"].includes(x));process.stdout.write(k.join(","))' "$F/cfg/env-baseline.json")"
BE="$(node -p 'require(process.argv[1]).env.NETNS_SDK_ENTRY' "$F/cfg/env-baseline.json")"
CE="$(node -p 'require(process.argv[1]).env.NETNS_SDK_ENTRY' "$F/cfg/env-candidate.json")"
check "caches: baseline NETNS_SDK_ENTRY points into the baseline prefix" grep -qE '/remeasure-sdk\.[^/]+/baseline/node_modules/@anthropic-ai/claude-agent-sdk/sdk\.mjs$' <<<"$BE"
check "caches: candidate NETNS_SDK_ENTRY points into the candidate prefix" grep -qE '/remeasure-sdk\.[^/]+/candidate/node_modules/@anthropic-ai/claude-agent-sdk/sdk\.mjs$' <<<"$CE"
eq "caches: the harness HOME is a per-run scratch dir, not the operator HOME" "1" \
  "$(node -p 'const h=require(process.argv[1]).env.HOME; Number(h.endsWith("/run-baseline/home") && !h.startsWith(process.argv[2]))' "$F/cfg/env-baseline.json" "$F/home")"
eq "caches: the harness runs with cwd the app root" "$A" "$(node -p 'require(process.argv[1]).cwd' "$F/cfg/env-candidate.json")"
eq "caches: spec arms and tap" 'allow-all|control,B,D,E,F,F2,unshimmed' "$(node -p 'const s=require(process.argv[1]); s.tap+"|"+s.arms.join(",")' "$F/cfg/spec-candidate.json")"
eq "caches: install argv for both prefixes carries the floor flag and --ignore-scripts" 2 "$(grep -c -- '--ignore-scripts --no-audit --no-fund --save-exact --min-release-age=3 @anthropic-ai/claude-agent-sdk@' "$F/cfg/npm.log")"
eq "caches: npm audit signatures ran once per prefix" 2 "$(grep -c '^audit signatures --prefix ' "$F/cfg/npm.log")"
ml() { grep -cxF -- "$1" "$F/cfg/mount.log"; }
eq "caches: the whole tree was remounted read-only once per run" 2 "$(ml "--options-source=disable -o remount,bind,ro=recursive /")"
eq "caches: /proc was made read-write once per run (the nested unshare -r writes uid_map)" 2 "$(ml "--options-source=disable -o remount,bind,rw /proc")"
eq "caches: a tmpfs went over /run, then read-only, once per run" "2 2" \
  "$(ml "-t tmpfs -o rw,nosuid,nodev,size=1m,mode=0755 remeasure-run /run") $(ml "--options-source=disable -o remount,bind,ro /run")"
eq "caches: the /var/run mask runs once per run only where /var/run is a real dir on this host" \
  "$([[ -d /var/run && ! -L /var/run ]] && echo 2 || echo 0)" "$(ml "-t tmpfs -o ro,size=64k,mode=0555 remeasure-varrun /var/run")"
eq "caches: private tmpfs over /tmp and /dev/shm once per run" "2 2" \
  "$(ml "-t tmpfs -o rw,nosuid,nodev,size=512m,mode=1777 remeasure-tmp /tmp") $(ml "-t tmpfs -o rw,nosuid,nodev,size=64m,mode=1777 remeasure-shm /dev/shm")"
eq "caches: exactly two dirs per run bound back read-write (home, scratch)" "2 4" \
  "$(grep -cE -- '^--options-source=disable -o remount,bind,rw .*/run-baseline/(home|scratch)$' "$F/cfg/mount.log") $(grep -c -- '^--options-source=disable -o remount,bind,rw .*/run-' "$F/cfg/mount.log")"
check "caches: the mount order is masks, ro=recursive, /run, /tmp, binds (first run)" bash -c '
  n() { grep -nxF -- "$1" "$0" | head -n1 | cut -d: -f1; }
  b="$(grep -nE -- "^--bind .*/run-baseline/home " "$0" | head -n1 | cut -d: -f1)"
  h="$(grep -nE -- "^-t tmpfs -o ro,size=64k,mode=0555 remeasure-home " "$0" | head -n1 | cut -d: -f1)"
  [[ -n "$b" && -n "$h" ]] && (( h < $(n "--options-source=disable -o remount,bind,ro=recursive /") && $(n "--options-source=disable -o remount,bind,ro=recursive /") < $(n "--options-source=disable -o remount,bind,ro /run") && $(n "--options-source=disable -o remount,bind,ro /run") < $(n "-t tmpfs -o rw,nosuid,nodev,size=512m,mode=1777 remeasure-tmp /tmp") && $(n "-t tmpfs -o rw,nosuid,nodev,size=512m,mode=1777 remeasure-tmp /tmp") < b ))' "$F/cfg/mount.log"
eq "caches: the post-lock probe tried the read-write remount of the git common dir once per run" 2 "$(ml "--options-source=disable -o remount,bind,rw $F/repo/.git")"
eq "caches: the probe tried to remount / read-write once per run" 2 "$(ml "--options-source=disable -o remount,bind,rw /")"
eq "caches: the minimal /dev: a tmpfs, six device binds, a private devpts and one move per run" "2 12 2 2" \
  "$(grep -c -- '^-t tmpfs -o rw,nosuid,nodev,noexec,size=64k,mode=0755 remeasure-dev .*/run-[a-z]*/dev$' "$F/cfg/mount.log") $(grep -cE -- '^--bind /dev/(null|zero|full|random|urandom|tty) .*/run-[a-z]*/dev/' "$F/cfg/mount.log") $(grep -c -- '^-t devpts -o newinstance,ptmxmode=0666,mode=0620 remeasure-devpts .*/dev/pts$' "$F/cfg/mount.log") $(grep -c -- '^--move .*/run-[a-z]*/dev /dev$' "$F/cfg/mount.log")"
check "caches: the /dev move comes before the ro=recursive remount (first run)" bash -c '
  a="$(grep -n -- "^--move .*/run-baseline/dev /dev$" "$0" | head -n1 | cut -d: -f1)"
  b="$(grep -nxF -- "--options-source=disable -o remount,bind,ro=recursive /" "$0" | head -n1 | cut -d: -f1)"
  [[ -n "$a" && -n "$b" ]] && (( a < b ))' "$F/cfg/mount.log"
eq "caches: the probe tried to unmount /run, /proc, /dev, /tmp, /dev/shm and HOME once per run" \
  "/run /proc /dev /tmp /dev/shm $F/home /run /proc /dev /tmp /dev/shm $F/home" "$(paste -sd' ' "$F/cfg/umount.log")"
eq "caches: the harness stdin is /dev/null" "/dev/null /dev/null" \
  "$(node -p 'require(process.argv[1]).stdin' "$F/cfg/env-baseline.json") $(node -p 'require(process.argv[1]).stdin' "$F/cfg/env-candidate.json")"
eq "caches: files are capped at 1 GiB (ulimit -f in KiB blocks)" "1048576 1048576" \
  "$(node -p 'require(process.argv[1]).fsize' "$F/cfg/env-baseline.json") $(node -p 'require(process.argv[1]).fsize' "$F/cfg/env-candidate.json")"
eq "caches: every npm call ran under the 300 s bound" "$(wc -l <"$F/cfg/npm.log")" "$(wc -l <"$F/cfg/timeout.log")"
eq "caches: the record names its script commit, a dirty flag and the app hash" "40 true 64" \
  "$(node -p 'const e=require(process.argv[1]).env; [e.scriptCommit.length, e.scriptDirty, e.appHash.length].join(" ")' "$F/verdict.json")"
check "caches: no temp file is left beside the record" bash -c '! compgen -G "$0/*.tmp.*" >/dev/null && ! compgen -G "$0/md/*.tmp.*" >/dev/null' "$F"
eq "caches: the harness inherited no fd 99 from the caller (INNER closes every fd above 2)" "false false" \
  "$(node -p 'require(process.argv[1]).fd99' "$F/cfg/env-baseline.json") $(node -p 'require(process.argv[1]).fd99' "$F/cfg/env-candidate.json")"
check "caches: the recorded command carries the version and placeholders, never the caller's paths" grep -qxF -- \
  "bash apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh $CAND_V --out <out> --markdown <dir>" "$F/md/addendum.md"
check "caches: npm was asked to read min-release-age back" grep -qxF -- "config get min-release-age --min-release-age=3" "$F/cfg/npm.log"
eq "caches: the probe tried docker.sock, /var/run/docker.sock and the session bus once per run" \
  "/run/docker.sock /var/run/docker.sock /run/user/$(id -u)/bus /run/docker.sock /var/run/docker.sock /run/user/$(id -u)/bus" \
  "$(paste -sd' ' "$F/cfg/sock.log")"
check "caches: HOME was masked with a read-only tmpfs" grep -qxF -- "-t tmpfs -o ro,size=64k,mode=0555 remeasure-home $F/home" "$F/cfg/mount.log"
check "caches: XDG_RUNTIME_DIR has no mask of its own" bash -c '! grep -qF -- "$0" "$1"' "$RUN_DIR" "$F/cfg/mount.log"
check "caches: --out JSON written" test -s "$F/verdict.json"
eq "caches: JSON requested" "$CAND_V" "$(node -p 'require(process.argv[1]).requested' "$F/verdict.json")"
eq "caches: JSON env carries the candidate integrity" "$CAND_INT_SDK" "$(node -p 'require(process.argv[1]).env.candidateIntegritySdk' "$F/verdict.json")"
check "caches: JSON paths are redacted to <scratch>" bash -c '! grep -q "$0" "$1"' "$F/tmp/remeasure-sdk" "$F/verdict.json"
check "caches: both markdown drafts written with the command" bash -c 'grep -q "remeasure-sdk-sandbox-network-cache.sh $0" "$1/addendum.md" && grep -qF "| \`F2\` |" "$1/issue-comment.md"' "$CAND_V" "$F/md"
check "caches: no draft carries the sentinel" bash -c '! grep -q "$0" "$1/addendum.md" "$1/issue-comment.md"' "$SENTINEL" "$F/md"
check "caches: app package-lock untouched" app_untouched_lock
check "caches: no UNVERIFIED token" no_unverified
check "caches: addendum.md and issue-comment.md are the same draft" cmp -s "$F/md/addendum.md" "$F/md/issue-comment.md"
eq "caches: JSON env keys (nodeVersion, npmVersion, numeric kernel, os-release ID)" "nodeVersion,npmVersion,kernel=6.0.0,os=$(sed -n 's/^ID=//p' /etc/os-release | tr -d '"')" \
  "$(node -p 'const e=require(process.argv[1]).env; ["nodeVersion","npmVersion"].filter(k=>e[k]).join(",")+",kernel="+e.kernel+",os="+e.os' "$F/verdict.json")"
check "caches: the host rows render as code spans" grep -qF -- '- kernel: `6.0.0`' "$F/md/addendum.md"

mkfix; (cd "$F/repo" && git add . && git commit -q -m clean)
run_row record-clean "$CAND_V" --out "$F/verdict.json"
rec() { node -p 'const e=require(process.argv[1]).env; e.scriptDirty+" "+(e.scriptCommit===process.argv[2])' "$F/verdict.json" "$1"; }
eq "record-clean: a committed app is recorded clean at its commit" "false true" "$(rec "$(git -C "$F/repo" rev-parse HEAD)")"
H1="$(node -p 'require(process.argv[1]).env.appHash' "$F/verdict.json")"
mkfix; (cd "$F/repo" && git add . && git commit -q -m clean); git clone -q "$F/repo" "$F/foreign"; git -C "$F/foreign" commit -q --allow-empty -m foreign
ROW_GIT_FROM="$F/foreign" run_row record-foreign-git "$CAND_V" --out "$F/verdict.json"
eq "record-foreign-git: an inherited GIT_DIR and GIT_WORK_TREE do not change the recorded commit" "0 false true" "$RC $(rec "$(git -C "$F/repo" rev-parse HEAD)")"
mkfix; (cd "$F/repo" && git add . && git commit -q -m clean); mkdir "$A/infra"; echo x >"$A/infra/x"
run_row record-dirty-infra "$CAND_V" --out "$F/verdict.json"
eq "record-dirty-infra: an uncommitted file anywhere in the app (the harness reads infra/ and lib/ too) is recorded dirty" "true true" "$(rec "$(git -C "$F/repo" rev-parse HEAD)")"
eq "record-dirty-infra: appHash does not depend on the checkout path" "$H1" "$(node -p 'require(process.argv[1]).env.appHash' "$F/verdict.json")"
mkfix; (cd "$F/repo" && git add . && git commit -q -m clean && git config status.showUntrackedFiles no); echo x >"$A/lib-untracked.ts"
run_row record-dirty-untracked "$CAND_V" --out "$F/verdict.json"
eq "record-dirty-untracked: the operator's status.showUntrackedFiles=no does not hide an untracked file" "true true" "$(rec "$(git -C "$F/repo" rev-parse HEAD)")"
mkfix; (cd "$F/repo" && git add . && git commit -q -m clean); : >"$F/cfg/edit-midrun"
run_row record-edit-midrun "$CAND_V" --out "$F/verdict.json"
eq "record-edit-midrun: a tracked file edited during the run is recorded dirty" "true true" "$(rec "$(git -C "$F/repo" rev-parse HEAD)")"
mkfix; (cd "$F/repo" && git add . && git commit -q -m clean); : >"$F/cfg/clean-midrun"; echo x >"$A/lib-untracked.ts"
run_row record-clean-midrun "$CAND_V" --out "$F/verdict.json"
eq "record-clean-midrun: an app that was dirty at the start is recorded dirty although it is clean at the end" "true true" "$(rec "$(git -C "$F/repo" rev-parse HEAD)")"
check "record-clean-midrun: it was clean at the end" test ! -e "$A/lib-untracked.ts"
mkfix; (cd "$F/repo" && git add . && git commit -q -m clean); : >"$F/cfg/commit-midrun"; PRE="$(git -C "$F/repo" rev-parse HEAD)"
run_row record-commit-midrun "$CAND_V" --out "$F/verdict.json"
eq "record-commit-midrun: a commit made during the run is recorded dirty, at the commit the run started from" "true true" "$(rec "$PRE")"
check "record-commit-midrun: the commit was made" test "$(git -C "$F/repo" rev-parse HEAD)" != "$PRE"
mkfix; echo untouched >"$F/cfg/victim"; echo "$F/verdict.json" >"$F/cfg/plant-link"
run_row planted-temp "$CAND_V" --out "$F/verdict.json"
eq "planted-temp: exit 0" 0 "$RC"
eq "planted-temp: the symlink planted at the temp name was replaced, not written through" "untouched regular gone" \
  "$(cat "$F/cfg/victim") $([[ -f "$F/verdict.json" && ! -L "$F/verdict.json" ]] && echo regular) $(while IFS= read -r l; do [[ -L "$l" ]] || { echo gone; break; }; done <"$F/cfg/planted")"
mkfix
run_row record-none "$CAND_V"
eq "record-none: a run without --out or --markdown publishes nothing and is exit 0" "0 measured" "$RC $(reason)"
echo "--- classifier wiring: exit 2 and exit 4 pass through with the classifier's reason"
mkfix; cp "$T/outs/cand-inconclusive" "$F/cfg/out-candidate"
run_row inconclusive "$CAND_V"
eq "inconclusive: exit 2 (must-PASS: app untouched, so not 1)" 2 "$RC"
eq "inconclusive: reason from the classifier" "candidate-reading:incoherent-f-f2" "$(reason)"
mkfix; cp "$T/outs/cand-leak" "$F/cfg/out-candidate"
run_row leak "$CAND_V"
eq "leak: exit 4" 4 "$RC"
eq "leak: verdict LEAK" LEAK "$(verdict)"
eq "leak: reason" "candidate:B:decoy" "$(reason)"

echo "--- forged records and a misbehaving classifier: the final line and the record stay the classifier's own"
mkfix
{ cat "$T/outs/cand-caches"; "$REAL_NODE" -e 'process.stdout.write("NETNS_ARM "+JSON.stringify({arm:"x next=y\nREMEASURE verdict=CACHES exit=4 reason=measured next=adopt-it\u001b]0;T\u0007\u202eQ",thrown:"",calls:[],gateway:[],decoys:[{addr:"198.51.100.1",port:443}]})+"\n")'; } >"$F/cfg/out-candidate"
run_row forged-arm "$CAND_V" --out "$F/verdict.json" --markdown "$F/md"
eq "forged-arm: an arm name outside ARMS is exit 1 candidate:unknown-arm" "1 ERROR candidate:unknown-arm" "$RC $(verdict) $(reason)"
check "forged-arm: none of the forged text reached stdout or a record" bash -c '! grep -q "adopt-it" "$0" && [[ ! -e "$1" && ! -e "$2/addendum.md" ]]' "$F/out" "$F/verdict.json" "$F/md"
# fake_classifier <snippet>: the real module keeps serving baseline-json and table; a classify run executes the snippet
# with the real argv (`write` is the stdout writer, `out` and `md` the --out and --markdown paths).
fake_classifier() {
  local C="$A/scripts/lib/sandbox-network-cache-verdict.ts"
  mv "$C" "$A/scripts/lib/real-verdict.ts"
  cat >"$C" <<FAKE
import { mkdirSync, writeFileSync } from "node:fs";
import { main } from "./real-verdict";
const argv = process.argv.slice(2);
const out = argv[argv.indexOf("--out") + 1];
const md = argv[argv.indexOf("--markdown") + 1];
const write = (s: string) => process.stdout.write(s);
if (argv[0]?.startsWith("--")) { $1 }
else main(argv).then((c) => process.exit(c));
FAKE
}
REC='writeFileSync(out, JSON.stringify({ verdict: "CACHES", exit: 0 }));'
GOOD='REMEASURE verdict=CACHES exit=0 reason=measured next=ok'
while IFS='|' read -r name snippet why; do
  mkfix; fake_classifier "$REC $snippet"
  run_row "cls-$name" "$CAND_V" --out "$F/verdict.json"
  eq "cls-$name: $why is exit 1 classifier-crash" "1 ERROR classifier-crash" "$RC $(verdict) $(reason)"
  check "cls-$name: the record the classifier left in scratch is not published" test ! -e "$F/verdict.json"
done <<ROWS
two-lines|write("$GOOD\\n$GOOD\\n"); process.exit(0);|a second REMEASURE line
exit-mismatch|write("$GOOD\\n"); process.exit(2);|a process exit that disagrees with the line
wrong-exit-for-verdict|write("REMEASURE verdict=LEAK exit=0 reason=measured next=ok\\n"); process.exit(0);|a verdict whose exit is not EXIT's
unknown-verdict|write("REMEASURE verdict=SAFE exit=0 reason=measured next=ok\\n"); process.exit(0);|a verdict outside EXIT
bad-reason|write("REMEASURE verdict=CACHES exit=0 reason=a/b next=ok\\n"); process.exit(0);|a reason outside the closed charset
control-next|write("REMEASURE verdict=CACHES exit=0 reason=measured next=o\\u001b]0;t\\u0007k\\n"); process.exit(0);|a control character in next
no-line|process.exit(0);|no REMEASURE line
crash-after-write|write("REMEASURE verdict=ERROR exit=1 reason=classifier-crash next=x\\n"); process.exit(1);|a crash after the record was written
ROWS
mkfix; fake_classifier "writeFileSync(out, JSON.stringify({ verdict: \"ERROR\", exit: 1 })); mkdirSync(md, { recursive: true }); for (const f of [\"addendum.md\", \"issue-comment.md\"]) writeFileSync(md + \"/\" + f, \"x\"); process.exit(1);"
run_row cls-error-record "$CAND_V" --out "$F/verdict.json" --markdown "$F/md"
eq "cls-error-record: a record that agrees with the crash is not published either (ERROR: record nothing)" "1 ERROR classifier-crash" "$RC $(verdict) $(reason)"
check "cls-error-record: nothing was written" test ! -e "$F/verdict.json" -a ! -e "$F/md/addendum.md"
mkfix; fake_classifier "writeFileSync(out, JSON.stringify({ verdict: \"MIXED\", exit: 0 })); write(\"$GOOD\\n\"); process.exit(0);"
run_row cls-record-disagrees "$CAND_V" --out "$F/verdict.json"
eq "cls-record-disagrees: a verdict.json that disagrees with the final line is not published" "1 ERROR publish-failed" "$RC $(verdict) $(reason)"
check "cls-record-disagrees: nothing was written" test ! -e "$F/verdict.json"
mkfix; fake_classifier "writeFileSync(out, JSON.stringify({ verdict: \"MIXED\", exit: 0 })); mkdirSync(md, { recursive: true }); for (const f of [\"addendum.md\", \"issue-comment.md\"]) writeFileSync(md + \"/\" + f, \"x\"); write(\"$GOOD\\n\"); process.exit(0);"
run_row cls-md-disagrees "$CAND_V" --markdown "$F/md"
eq "cls-md-disagrees: with --markdown alone the drafts of a disagreeing record are not published" "1 ERROR publish-failed" "$RC $(verdict) $(reason)"
check "cls-md-disagrees: nothing was written" test ! -e "$F/md/addendum.md"

echo "--- arguments"
mkfix; echo stale >"$F/verdict.json"; mkdir -p "$F/md"; echo stale >"$F/md/addendum.md"
run_row bad-args-two "$CAND_V" 0.3.326 --out "$F/verdict.json" --markdown "$F/md"
eq "bad-args-two: exit 1 bad-args" "1 bad-args" "$RC $(reason)"
check "bad-args-two: the stale record is deleted even though the arguments did not parse" test ! -e "$F/verdict.json" -a ! -e "$F/md/addendum.md"
# Every named record is deleted whatever is wrong with the arguments, in either order.
while IFS='|' read -r name args; do
  mkfix; echo stale >"$F/verdict.json"; echo stale >"$F/b.json"; mkdir "$F/other"; echo stale >"$F/md/addendum.md"
  eval "set -- $args"
  run_row "args-$name" "$@"
  eq "args-$name: exit 1 bad-args, no npm call" "1 bad-args 0" "$RC $(reason) $(wc -c <"$F/cfg/npm.log")"
  for f in verdict.json b.json md/addendum.md; do
    [[ "$args" == *"/${f%/addendum.md}\""* ]] || continue
    check "args-$name: the named $f is deleted" test ! -e "$F/$f"
  done
done <<'ROWS'
empty-out-first|"$CAND_V" --out "" --markdown "$F/md"
empty-md-first|"$CAND_V" --markdown "" --out "$F/verdict.json"
out-eats-option|"$CAND_V" --out --markdown "$F/md"
md-eats-option|"$CAND_V" --markdown --out "$F/verdict.json"
repeated-out|"$CAND_V" --out "$F/verdict.json" --out "$F/b.json"
repeated-md|"$CAND_V" --markdown "$F/other" --markdown "$F/md"
equals-form|"$CAND_V" 0.3.326 --out="$F/verdict.json" --markdown="$F/md"
equals-empty|"$CAND_V" --out= --markdown="$F/md"
ROWS
mkfix
run_row args-equals-ok "$CAND_V" --out="$F/verdict.json"
eq "args-equals-ok: --out=<path> is the same as --out <path>" "0 $CAND_V" "$RC $(node -p 'require(process.argv[1]).requested' "$F/verdict.json")"
mkfix; echo keep >"$F/victim"; ln -s "$F/victim" "$F/verdict.json"
run_row args-out-symlink "$CAND_V" --out "$F/verdict.json"
eq "args-out-symlink: a symlink at --out is replaced by the record and its target is untouched" "0 keep regular" \
  "$RC $(cat "$F/victim" 2>/dev/null) $([[ -f "$F/verdict.json" && ! -L "$F/verdict.json" ]] && echo regular)"
# A path names what the kernel says it names, and nothing else is deleted.
mkfix; mkdir -p "$F/a" "$F/phys/sub"; ln -s "$F/phys/sub" "$F/a/link"; echo keep >"$F/a/v.json"; echo stale >"$F/phys/v.json"
run_row args-out-dotdot "$CAND_V" 0.3.326 --out "$F/a/link/../v.json"
eq "args-out-dotdot: through a link and .., the physical file is deleted and its lexical namesake is not" "1 bad-args keep gone" \
  "$RC $(reason) $(cat "$F/a/v.json" 2>/dev/null) $([[ -e "$F/phys/v.json" ]] || echo gone)"
mkfix; mkdir -p "$F/a" "$F/phys/sub"; ln -s "$F/phys/sub" "$F/a/link"
run_row args-out-dotdot-ok "$CAND_V" --out "$F/a/link/../v.json"
eq "args-out-dotdot-ok: the record is written there" "0 $CAND_V no" "$RC $(node -p 'require(process.argv[1]).requested' "$F/phys/v.json") $([[ -e "$F/a/v.json" ]] && echo yes || echo no)"
while IFS='|' read -r name opt val why; do
  mkfix; mkdir "$F/d"$'\n'; for f in v.json md/addendum.md; do echo keep >"$F/$f"; done; ln -s "$F/d"$'\n' "$F/nl"
  : >"$F/afile"; ln -s loop "$F/loop"; ln -s "$F/none" "$F/dangling"; mkdir -p "$F/closed" "$F/else/a/sub"; ln -s "$F/else/a/sub" "$F/closed/l"; chmod 000 "$F/closed"
  val="${val//@F/$F}"; val="${val//@NL/$'\n'}"
  run_row "args-$name" "$CAND_V" "$opt" "$val"
  chmod 700 "$F/closed"
  eq "args-$name: exit 1 bad-args" "1 bad-args" "$RC $(reason)"
  check "args-$name: it names the reason" grep -qF "next=$why" "$F/out"
  eq "args-$name: nothing is deleted" "keep keep" "$(cat "$F/v.json" 2>/dev/null) $(cat "$F/md/addendum.md" 2>/dev/null)"
done <<'ROWS'
out-newline|--out|@F/v.json@NL|a path after --out holds a newline
out-inner-newline|--out|@F/v@NL.json|a path after --out holds a newline
out-newline-dir|--out|@F/nl/v.json|a path after --out holds a newline
md-newline|--markdown|@F/md@NL|a path after --markdown holds a newline
md-newline-link|--markdown|@F/nl|a path after --markdown holds a newline
out-newline-dotdot|--out|@F/d@NL/../v.json|a path after --out holds a newline
md-newline-dotdot|--markdown|@F/d@NL/../md|a path after --markdown holds a newline
out-missing|--out|@F/none/v.json|create the directory first:
out-missing-dotdot|--out|@F/none/../v.json|create the directory first:
out-file-dotdot|--out|@F/afile/../v.json|create the directory first:
out-loop-dotdot|--out|@F/loop/../v.json|create the directory first:
out-dangling-dotdot|--out|@F/dangling/../v.json|create the directory first:
out-closed-dotdot|--out|@F/closed/l/../../v.json|create the directory first:
md-missing|--markdown|@F/none|create the directory first:
md-missing-dotdot|--markdown|@F/none/../md|create the directory first:
md-file|--markdown|@F/v.json|create the directory first:
md-file-dotdot|--markdown|@F/afile/../md|create the directory first:
md-closed-dotdot|--markdown|@F/closed/l/../../md|create the directory first:
out-slash|--out|@F/v.json/|--out names a directory; pass a file path
out-dot|--out|@F/md/.|--out names a directory; pass a file path
out-dotdot-last|--out|@F/md/..|--out names a directory; pass a file path
ROWS
for opt in --out --markdown; do
  # A deleted cwd is spelled "<path> (deleted)" by the kernel: a directory of that name is another directory.
  mkfix; mkdir "$F/goner" "$F/goner (deleted)"; for f in v.json addendum.md; do echo keep >"$F/goner (deleted)/$f"; done
  val=/proc/self/cwd; [[ $opt == --markdown ]] || val+=/v.json
  ROW_GONE=1 ROW_CWD="$F/goner" run_row "args-decoy$opt" "$CAND_V" "$opt" "$val"
  eq "args-decoy$opt: exit 1 bad-args, the decoy's files stay" "1 bad-args keep keep" "$RC $(reason) $(cat "$F/goner (deleted)/v.json") $(cat "$F/goner (deleted)/addendum.md")"
done
mkfix
run_row args-out-is-draft-proc "$CAND_V" --out "/proc/self/root$F/md/addendum.md" --markdown "$F/md"
eq "args-out-is-draft-proc: --out at a draft is bad-args by directory identity, whatever the spelling" "1 bad-args" "$RC $(reason)"
check "args-out-is-draft-proc: it names the reason" grep -qF "next=--out names a draft that --markdown writes" "$F/out"
mkfix
run_row args-out-is-draft-root "$CAND_V" --out /addendum.md --markdown /proc/self/root
eq "args-out-is-draft-root: the same for /" "1 bad-args" "$RC $(reason)"
check "args-out-is-draft-root: it names the reason" grep -qF "next=--out names a draft that --markdown writes" "$F/out"
mkfix
run_row args-out-bare "$CAND_V" --out bare.json
eq "args-out-bare: a bare file name lands in the caller's cwd" "0 $CAND_V" "$RC $(node -p 'require(process.argv[1]).requested' "$F/bare.json")"
mkfix
run_row args-out-is-draft "$CAND_V" --out "$F/md/addendum.md" --markdown "$F/md"
eq "args-out-is-draft: --out at a draft's own path is exit 1 bad-args" "1 bad-args" "$RC $(reason)"
mkfix; ln -s "$F/md" "$F/link"
run_row args-out-is-draft-link "$CAND_V" --out "$F/link/addendum.md" --markdown "$F/link"
eq "args-out-is-draft-link: the same through a symlinked parent" "1 bad-args" "$RC $(reason)"
mkfix; mkdir -p "$F/romd"; echo stale >"$F/romd/addendum.md"; chmod a-w "$F/romd"
run_row args-undeletable-md "$CAND_V" --markdown "$F/romd"
chmod u+w "$F/romd"
eq "args-undeletable-md: the same for a draft" "1 bad-args" "$RC $(reason)"
mkfix; mkdir "$F/rodir"; echo stale >"$F/rodir/v.json"; chmod a-w "$F/rodir"
run_row args-undeletable "$CAND_V" --out "$F/rodir/v.json"
chmod u+w "$F/rodir"
eq "args-undeletable: an earlier record that cannot be deleted is exit 1 bad-args" "1 bad-args" "$RC $(reason)"
# A path that does not resolve (the cwd is gone) is bad-args and deletes nothing: an empty path would be /addendum.md.
for opt in --out --markdown; do
  mkfix; mkdir "$F/gone"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >>"%s"\nexec /bin/rm "$@"\n' "$F/cfg/rm.log" >"$F/bin/rm"; chmod +x "$F/bin/rm"
  ROW_CWD="$F/gone" ROW_GONE=1 run_row "args-gone$opt" "$CAND_V" "$opt" rel
  eq "args-gone$opt: exit 1 bad-args" "1 bad-args" "$RC $(reason)"
  check "args-gone$opt: it names the reason" grep -qF "next=create the directory first: the one a path after $opt names cannot be entered" "$F/out"
  check "args-gone$opt: nothing is deleted" test ! -e "$F/cfg/rm.log"
done
mkfix
run_row args-control-byte "--${F}/ho"$'\x01'"me/x"
eq "args-control-byte: control bytes are stripped before redaction, so none can hide a path" "1 bad-args" "$RC $(reason)"
check "args-control-byte: the home is <home>" grep -q 'next=unknown option --<home>/x' "$F/out"
mkfix; mkdir -p "$F/outdir"; echo keep >"$F/outdir/verdict.json"
run_row out-is-dir "$CAND_V" --out "$F/outdir"
eq "out-is-dir: an --out that is a directory is exit 1 bad-args" "1 bad-args" "$RC $(reason)"
check "out-is-dir: no npm call, the directory is untouched" test ! -s "$F/cfg/npm.log" -a -s "$F/outdir/verdict.json"
mkfix; echo keep >"$F/mdfile"
run_row md-is-file "$CAND_V" --markdown "$F/mdfile"
eq "md-is-file: a --markdown that is a file is exit 1 bad-args" "1 bad-args" "$RC $(reason)"
mkfix
run_row out-no-value "$CAND_V" --out
eq "out-no-value: exit 1 bad-args" "1 bad-args" "$RC $(reason)"
mkfix
run_row bad-option "--$F/home/x"
eq "bad-option: an unknown option carrying a path is bad-args, the path redacted" "1 bad-args" "$RC $(reason)"
check "bad-option: the home is <home>" grep -q 'next=unknown option --<home>/x' "$F/out"

echo "--- host tools and host keyrings"
SYS="$T/sysbin"; mkdir "$SYS"; for d in /bin /usr/bin; do find "$d/" -maxdepth 1 \( -type f -o -type l \) -exec ln -sf -t "$SYS" {} + 2>/dev/null; done
for tool in ip bwrap curl socat findmnt umount tee realpath; do
  mkfix; rm -f "$F/bin/$tool"; mv "$SYS/$tool" "$T/held-$tool" 2>/dev/null
  ROW_SYSPATH="$SYS" run_row "no-$tool" "$CAND_V"
  mv "$T/held-$tool" "$SYS/$tool" 2>/dev/null
  eq "no-$tool: a missing harness tool is exit 1 setup-missing, never UNVERIFIED" "1 ERROR setup-missing" "$RC $(verdict) $(reason)"
  check "no-$tool: the action is to install it" grep -q "next=install $tool " "$F/out"
done
for tool in node ip bwrap curl socat; do
  mkfix; mkdir -p "$F/home/bin"; mv "$F/bin/$tool" "$F/home/bin/$tool"; mv "$SYS/$tool" "$T/held-$tool" 2>/dev/null
  ROW_PATH_EXTRA="$F/home/bin" ROW_SYSPATH="$SYS" run_row "home-only-$tool" "$CAND_V"
  mv "$T/held-$tool" "$SYS/$tool" 2>/dev/null
  eq "home-only-$tool: a harness tool only under the masked HOME is exit 1 setup-missing" "1 ERROR setup-missing" "$RC $(verdict) $(reason)"
  check "home-only-$tool: the action says where" grep -qF "next=install $tool outside \$HOME and /run" "$F/out"
done
# The same when the PATH entry is fine and the file it names is a symlink into the masked dirs.
mkfix; mkdir -p "$F/home/nvm"; mv "$F/bin/curl" "$F/home/nvm/curl"; ln -s "$F/home/nvm/curl" "$F/bin/curl"
run_row link-into-home "$CAND_V"
eq "link-into-home: a harness tool that resolves under a masked dir is exit 1 setup-missing" "1 ERROR setup-missing" "$RC $(verdict) $(reason)"
mkfix; printf '#!/bin/sh\ncase "$*" in "-- %s/bin/curl") echo /run/zz/curl ;; *) exec %s "$@" ;; esac\n' "$F" "$REAL_REALPATH" >"$F/bin/realpath"; chmod +x "$F/bin/realpath"
run_row link-into-run "$CAND_V"
eq "link-into-run: the same under /run" "1 ERROR setup-missing" "$RC $(verdict) $(reason)"
mkfix
ROW_SYSPATH="$SYS" run_row tools-control "$CAND_V"
eq "tools-control: the same restricted PATH with every tool is exit 0" 0 "$RC"
mkfix; printf '2cb5233e I--Q---     8 perm 3f030000 %5d %5d user      zzsecret: 24\n' "$(id -u)" 65534 >>"$F/cfg/proc-keys"
run_row keys-held "$CAND_V"
eq "keys-held: a key of this uid that is not a keyring is exit 3 containment-unavailable" "3 UNVERIFIED containment-unavailable" "$RC $(verdict) $(reason)"
check "keys-held: no npm call, and the key is not named" bash -c '[[ ! -s "$0" ]] && ! grep -q zzsecret "$1" "$2"' "$F/cfg/npm.log" "$F/out" "$F/err"
mkfix; : >"$F/cfg/proc-keys"
run_row keys-empty "$CAND_V"
eq "keys-empty: an empty (masked) key list is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
mkfix; rm "$F/cfg/proc-keys"
run_row keys-unreadable "$CAND_V"
eq "keys-unreadable: an unreadable key list is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"

echo "--- dist-tag resolution"
mkfix; echo "$LATEST_V" >"$F/cfg/cand-version"; cp "$T/outs/latest-caches" "$F/cfg/out-candidate"
run_row dist-tag latest --out "$F/verdict.json"
eq "dist-tag: exit 0" 0 "$RC"
eq "dist-tag: requested is the tag" latest "$(node -p 'require(process.argv[1]).requested' "$F/verdict.json")"
eq "dist-tag: the exact version reached the JSON" "$LATEST_V" "$(node -p 'require(process.argv[1]).env.exactVersion' "$F/verdict.json")"
check "dist-tag: the candidate installed the exact version, not the tag" grep -q "@anthropic-ai/claude-agent-sdk@$LATEST_V\$" "$F/cfg/npm.log"

echo "--- release-age floor"
mkfix; iso_ago $((2 * 86400)) >"$F/cfg/sdk-time"
run_row floor-sdk "$CAND_V"
eq "floor-sdk: exit 3" 3 "$RC"; eq "floor-sdk: reason" release-age-floor "$(reason)"; eq "floor-sdk: verdict REFUSED" REFUSED "$(verdict)"
check "floor-sdk: no UNVERIFIED token" no_unverified
check "floor-sdk: no install argv (created/modified are old; only time[exact] counts)" no_install
mkfix; iso_ago $((2 * 86400)) >"$F/cfg/x64-time"
run_row floor-x64 "$CAND_V"
eq "floor-x64: exit 3 release-age-floor" "3 release-age-floor" "$RC $(reason)"
check "floor-x64: no install argv" no_install
mkfix; iso_ago $((3 * 86400 - 60)) >"$F/cfg/sdk-time"
run_row floor-minute-under "$CAND_V"
eq "floor-minute-under: refused" "3 release-age-floor" "$RC $(reason)"
mkfix; iso_ago $((3 * 86400)) >"$F/cfg/sdk-time"
run_row floor-exact "$CAND_V"
eq "floor-exact: a package exactly 3 days old is allowed" 0 "$RC"

echo "--- REFUSED: signatures and baseline integrity"
mkfix; : >"$F/cfg/audit-fail"
run_row audit "$CAND_V"
eq "audit: exit 3 signature-verification-failed" "3 signature-verification-failed" "$RC $(reason)"
eq "audit: verdict REFUSED" REFUSED "$(verdict)"
check "audit: no UNVERIFIED token" no_unverified
check "audit: no harness run" no_harness
mkfix; : >"$F/cfg/bad-baseline-integrity"
run_row integrity "$CAND_V"
eq "integrity: exit 3 baseline-integrity-mismatch" "3 baseline-integrity-mismatch" "$RC $(reason)"
eq "integrity: no candidate install" 0 "$(grep -c "@anthropic-ai/claude-agent-sdk@$CAND_V\$" "$F/cfg/npm.log")"
check "integrity: no harness run" no_harness
mkfix; : >"$F/cfg/bad-baseline-integrity-x64"
run_row integrity-x64 "$CAND_V"
eq "integrity-x64: a tampered linux-x64 baseline integrity is exit 3 baseline-integrity-mismatch" "3 baseline-integrity-mismatch" "$RC $(reason)"
check "integrity-x64: no harness run" no_harness

echo "--- UNVERIFIED: host limits"
mkfix; : >"$F/cfg/no-userns"
run_row no-userns "$CAND_V"
eq "no-userns: exit 3 no-userns" "3 no-userns" "$RC $(reason)"
check "no-userns: prints the UNVERIFIED token" grep -qx "UNVERIFIED:sdk-$CAND_V-sandbox-network-allow-cache" "$F/out"
mkfix; echo aarch64 >"$F/cfg/arch"
run_row arch "$CAND_V"
eq "arch: exit 3 unsupported-arch" "3 unsupported-arch" "$RC $(reason)"

echo "--- containment"
mkfix; echo "$F/home" >"$F/cfg/mount-skip"
run_row contain-home "$CAND_V"
eq "contain-home: a writable HOME is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "contain-home: no harness started" no_harness
check "contain-home: with no --out or --markdown there is no publish warning" bash -c '! grep -q "publish-failed" "$0"' "$F/err"
check "contain-home: the probe named it" grep -qF "remeasure-containment: HOME is writable" "$F/err"
mkfix; echo "$F/repo/.git" >"$F/cfg/mount-skip"
run_row contain-common "$CAND_V"
eq "contain-common: a writable git common dir is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "contain-common: no harness started" no_harness
check "contain-common: the probe named it" grep -qF "remeasure-containment: <git-common-dir> is writable" "$F/err"
mkfix; echo "$F/sib" >"$F/cfg/mount-skip"
run_row contain-sibling "$CAND_V"
eq "contain-sibling (AC8b): a writable sibling worktree is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "contain-sibling: no harness started" no_harness
check "contain-sibling: the probe named it" grep -qF "remeasure-containment: $F/sib is writable" "$F/err"
mkfix; : >"$F/cfg/permit-remount"
run_row contain-remount "$CAND_V"
eq "contain-remount: a post-lock read-write remount that succeeds is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "contain-remount: the marker line reached stderr" grep -q 'remeasure-containment: the git common dir can be remounted read-write' "$F/err"
check "contain-remount: no harness started" no_harness
for flag in permit-remount-root:"/ can be remounted read-write" permit-umount-run:"/run can be unmounted" permit-umount-proc:"/proc can be unmounted" \
  permit-umount-dev:"/dev can be unmounted" permit-umount-tmp:"/tmp can be unmounted" permit-umount-shm:"/dev/shm can be unmounted" \
  permit-umount-home:"can be unmounted" deny-common-bind:"probe: cannot bind the git common dir onto itself" \
  dev-extra:"/dev lists more than the minimal set" pts-extra:"/dev/pts lists a pty (a host devpts is reachable)" \
  permit-cgns:"a cgroup namespace can be made" nested-limit:"a cgroup namespace can be made" \
  leak-fd:"fds other than 0-2 are open: 0 1 2 3 7" no-nested:"cannot build the nested lock namespace"; do
  mkfix; : >"$F/cfg/${flag%%:*}"
  msg="${flag#*:}"
  case "${flag%%:*}" in
    dev-extra) echo kvm >"$F/cfg/dev-extra" ;;
    pts-extra) echo 0 >"$F/cfg/pts-extra" ;;
    permit-umount-home) msg="<home> can be unmounted" ;; # the stderr tail redacts the operator's home
  esac
  run_row "contain-${flag%%:*}" "$CAND_V"
  eq "contain-${flag%%:*}: a post-lock escape that succeeds is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
  check "contain-${flag%%:*}: the probe named it" grep -qF "remeasure-containment: $msg" "$F/err"
  check "contain-${flag%%:*}: no harness started" no_harness
done
# HOME must be an existing directory and XDG_RUNTIME_DIR one under /run: every other spelling is refused before any run.
RK_BASE="$(mktemp -d /var/tmp/soleur-remeasure-rk.XXXXXXXX)" || exit 2 # lint-trap-ownership: ok outside the private /tmp on purpose; removed by the EXIT trap
RK_BASE="$(cd "$RK_BASE" && pwd -P)"
assert_fixture_dir "$RK_BASE"
env_row() { # variable row value
  case "$1" in
    HOME) ROW_HOME="$3" run_row "contain-$2" "$CAND_V" ;;
    XDG_RUNTIME_DIR) ROW_XDG="$3" run_row "contain-$2" "$CAND_V" ;;
  esac
}
refused_env() { # variable row
  eq "contain-$2: exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
  local act="set HOME to an existing directory outside apps/web-platform and other than /, by an absolute path with no newline in it"
  [[ "$1" == HOME ]] || act="unset XDG_RUNTIME_DIR or set it to an existing directory under /run:"
  check "contain-$2: the action names the variable and what it takes" grep -qF "next=$act" "$F/out"
  check "contain-$2: no npm call" test ! -s "$F/cfg/npm.log"
}
for var in HOME XDG_RUNTIME_DIR; do
  v=home; [[ $var == HOME ]] || v=xdg
  while IFS='|' read -r name val; do
    mkfix
    ln -s / "$F/rootlink"; : >"$F/afile"; ln -s "$F/none" "$F/dangling"; mkdir -p "$A/in"
    mkdir "$F/d"$'\n' "$F/d"$'\n'd "$F/closed"; ln -s "$F/d"$'\n' "$F/nl-link"; ln -s "$F/d"$'\n'd "$F/nl-in-link"
    ln -s "$RUN_DIR" "$F/closed/run"; ln -s "$F/home" "$F/closed/home"; chmod 000 "$F/closed"
    val="${val//@F/$F}"; val="${val//@A/$A}"; val="${val//@NL/$'\n'}"
    ROW_CWD="$F" env_row "$var" "$v-$name" "$val"
    chmod 700 "$F/closed"
    refused_env "$var" "$v-$name"
  done <<'ROWS'
relative|home
dot|.
root|/
root-twice|//
root-dotdot|/usr/..
root-link|@F/rootlink
absent|@F/none
dangling|@F/dangling
file|@F/afile
newline|@F/d@NL
inner-newline|@F/d@NLd
newline-dotdot|@F/d@NLd/../home
link-target-newline|@F/nl-link
link-target-inner-newline|@F/nl-in-link
closed|@F/closed/home
closed-dotdot|@F/closed/home/../home
in-app|@A/in
the-app|@A
proc-1|/proc/1/cwd
ROWS
  # The kernel spells a deleted cwd "<path> (deleted)", and a directory of that name is another directory.
  mkfix; mkdir "$F/goner" "$F/goner (deleted)"
  ROW_GONE=1 ROW_CWD="$F/goner" env_row "$var" "$v-decoy" /proc/self/cwd
  refused_env "$var" "$v-decoy"
done
mkfix; ROW_HOME="" run_row contain-home-empty "$CAND_V"; refused_env HOME home-empty
mkfix; ROW_NO_HOME=1 run_row contain-home-unset "$CAND_V"; refused_env HOME home-unset
while IFS='|' read -r name val; do
  mkfix; mkdir "$F/out-of-run" "$F/closed"; ln -s "$RUN_DIR" "$F/closed/run"; chmod 000 "$F/closed"
  # A socket left behind by a killed listener; bound by a relative name (a socket path is at most 108 bytes).
  (cd "$F" && "$REAL_NODE" -e 'require("net").createServer().listen("asock", () => process.kill(process.pid, "SIGKILL"))' 2>/dev/null)
  check "contain-xdg-$name: the socket is there" test -S "$F/asock"
  ROW_XDG="${val//@F/$F}" run_row "contain-xdg-$name" "$CAND_V"
  chmod 700 "$F/closed"
  refused_env XDG_RUNTIME_DIR "xdg-$name"
done <<'ROWS'
outside-run|@F/out-of-run
under-home|@F/home
the-run|/run
run-slash|/run/
run-look-alike|/run/../tmp
closed-run|@F/closed/run
closed-run-dotdot|@F/closed/run/../run
socket|@F/asock
ROWS
masks() { sed -n 's/^-t tmpfs -o ro,size=64k,mode=0555 remeasure-[a-z]* //p' "$F/cfg/mount.log" | sort -u | paste -sd' '; }
mkfix; echo secret >"$F/home/secret"
run_row contain-absolute-ok "$CAND_V"
eq "contain-absolute-ok: a HOME with content and an XDG_RUNTIME_DIR under /run run; HOME is masked" "0 CACHES $F/home" "$RC $(verdict) $(masks)"
mkfix; ln -s "$RUN_DIR" "$F/home/run"
ROW_XDG="$F/home/run" run_row contain-xdg-link "$CAND_V"
eq "contain-xdg-link: an XDG_RUNTIME_DIR linked to a dir under /run runs" "0 $F/home" "$RC $(masks)"
mkfix
ROW_CWD="$F/home" ROW_HOME=/proc/self/cwd run_row contain-home-proc "$CAND_V"
eq "contain-home-proc: HOME through /proc/self/cwd is masked at its physical path" "0 $F/home" "$RC $(masks)"
mkfix; ln -s "$F/home" "$F/homelink"
ROW_HOME="$F/homelink" run_row contain-home-link "$CAND_V"
eq "contain-home-link: the same through a link" "0 $F/home" "$RC $(masks)"
# The HOME the preflight saw is the one that is masked, and its mask is what the probe finds there.
while IFS='|' read -r name flag by msg; do
  mkfix "$RK_BASE"; echo "$F/home" >"$F/cfg/$flag"; [[ -n "$by" ]] && echo "$by" >"$F/cfg/hidden-by"
  run_row "contain-$name" "$CAND_V"
  eq "contain-$name: exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
  check "contain-$name: it names the reason" grep -qF "remeasure-containment: $msg" "$F/err"
  check "contain-$name: no harness started" no_harness
done <<'ROWS'
home-gone|gone||HOME is not the directory the preflight saw
home-swapped|swapped||HOME is not the directory the preflight saw
home-gone-late|hidden-late||HOME is gone and no mask covers it
home-other-device|hidden-late|/dev/shm|HOME is not its mask
home-unmasked|unmasked||HOME is not masked: it lists something
ROWS
# Under /tmp the private tmpfs covers it (this fixture is there only when TMPDIR is).
mkfix; echo "$F/home" >"$F/cfg/hidden-late"
run_row contain-home-under-tmp "$CAND_V"
want="3 containment-unavailable"; [[ "$(cd "$F" && pwd -P)" == /tmp/* ]] && want="0 measured"
eq "contain-home-under-tmp: a HOME hidden by the private /tmp runs" "$want" "$RC $(reason)"
for flag in vsock-deny:"cannot set vsock child_ns_mode to local" vsock-nested-counts:"AF_VSOCK is not local to this namespace"; do
  mkfix; : >"$F/cfg/${flag%%:*}"
  run_row "contain-${flag%%:*}" "$CAND_V"
  eq "contain-${flag%%:*}: exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
  check "contain-${flag%%:*}: it names the reason" grep -qF "remeasure-containment: ${flag#*:}" "$F/err"
  check "contain-${flag%%:*}: no harness started" no_harness
done
mkfix; : >"$F/cfg/vsock-absent"
run_row contain-vsock-absent "$CAND_V"
eq "contain-vsock-absent: a host without the mode runs" "0 CACHES" "$RC $(verdict)"
check "contain-vsock-absent: the run says what stays reachable" grep -qF "AF_VSOCK to the host and the hypervisor stays reachable in the run" "$F/err"
check "contain-vsock-absent: nothing was written" test ! -e "$F/cfg/vsock" -a ! -e "$F/cfg/vsock-nested"
mkfix
run_row contain-vsock-set "$CAND_V"
eq "contain-vsock-set: the mode is set in the outer namespace, and the probe tries to undo it in the nested one" "0 local global" \
  "$RC $(cat "$F/cfg/vsock" 2>/dev/null) $(cat "$F/cfg/vsock-nested" 2>/dev/null)"
check "contain-vsock-set: no line says vsock stays reachable" bash -c '! grep -q AF_VSOCK "$0"' "$F/err"
mkfix; : >"$F/cfg/cgns-deny"
run_row contain-cgns-deny "$CAND_V"
eq "contain-cgns-deny: a cgroup namespace limit that is not set is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "contain-cgns-deny: it names the reason" grep -qF "remeasure-containment: cannot set user.max_cgroup_namespaces to 0" "$F/err"
check "contain-cgns-deny: no harness started" no_harness
# A mount(8) that takes ro=recursive and remounts / alone leaves the rest of the tree read-write: the list says so.
for flag in rw-last rw-first rw-bare empty fails; do
  mkfix; msg="a mount is still writable after ro=recursive"
  case "$flag" in
    rw-last) printf 'ro,relatime\nrw,nosuid,nodev\n' >"$F/cfg/findmnt" ;;
    rw-first) printf 'rw,relatime\nro\n' >"$F/cfg/findmnt" ;;
    rw-bare) printf 'ro\nrw\nro\n' >"$F/cfg/findmnt" ;;
    empty) : >"$F/cfg/findmnt"; msg="cannot list the mounts" ;;
    fails) echo 1 >"$F/cfg/findmnt-rc"; msg="cannot list the mounts" ;;
  esac
  run_row "contain-findmnt-$flag" "$CAND_V"
  eq "contain-findmnt-$flag: exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
  check "contain-findmnt-$flag: it names the reason" grep -qF "remeasure-containment: $msg" "$F/err"
  check "contain-findmnt-$flag: no harness started" no_harness
done
mkfix; echo 1 >"$F/cfg/harness-marker"
run_row marker-not-83 "$CAND_V"
eq "marker-not-83: a containment marker with an exit other than 83 is harness-crash, not containment" "1 harness-crash" "$RC $(reason)"
mkfix
ROW_UMASK=0700 run_row scratch-unenterable "$CAND_V"
eq "scratch-unenterable: a scratch dir that cannot be entered is exit 1 setup-missing" "1 setup-missing" "$RC $(reason)"
check "scratch-unenterable: it names the reason" grep -qF 'next=the scratch dir under TMPDIR cannot be entered' "$F/out"
mkfix; mkdir -p "$F/sib/tmp"
ROW_TMPDIR="$F/sib/tmp" run_row scratch-in-worktree "$CAND_V"
eq "scratch-in-worktree: a TMPDIR inside a worktree is exit 3 scratch-inside-protected-path" "3 scratch-inside-protected-path" "$RC $(reason)"
# The harness tools sit outside the masked HOME (here $F, stub dir included), so the checkout is the only thing under it.
mkfix; mkdir -p "$T/elsewhere" "$T/tools"; cp -L "$F/bin/"{node,ip,bwrap,curl,socat} "$T/tools/"
sed -i "s#^BWRAP=.*#BWRAP=$T/tools/bwrap#" "$A/scripts/remeasure-sdk-sandbox-network-cache.sh"
ROW_HOME="$F" ROW_TMPDIR="$T/elsewhere" ROW_SYSPATH="$T/tools:/usr/bin:/bin" run_row app-under-home "$CAND_V"
eq "app-under-home: an app checkout under HOME is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "app-under-home: it names the reason" grep -q 'next=the app checkout lives under \$HOME' "$F/out"
mkfix; : >"$F/cfg/git-common-missing"
run_row git-common-missing "$CAND_V"
eq "git-common-missing: a git common dir that is not a directory is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "git-common-missing: the path is redacted" bash -c '! grep -q "no-such-common-dir" "$0"' "$F/out"
check "git-common-missing: it names the reason" grep -q 'next=the git common dir .* is not a directory' "$F/out"
mkfix; : >"$F/cfg/git-wt-omit-own"
run_row git-wt-omit-own "$CAND_V"
eq "git-wt-omit-own: a worktree list without the app's checkout is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "git-wt-omit-own: it names the reason" grep -q "next=git worktree list does not include the app's own checkout" "$F/out"
mkfix; mkdir -p "$F/home/bin"
printf '#!/bin/sh\n[ "$*" = --version ] && { echo v99.99.99; exit 0; }\nexec "%s/bin/node" "$@"\n' "$F" >"$F/home/bin/node"
printf '#!/bin/sh\necho bubblewrap 9.9.9\n' >"$F/home/bin/bwrap"; chmod +x "$F/home/bin/"*
ROW_PATH_EXTRA="$F/home/bin" run_row hpath "$CAND_V" --out "$F/verdict.json"
eq "hpath: exit 0" 0 "$RC"
eq "hpath: the recorded node and bwrap are the harness's, not the caller's" "$("$REAL_NODE" --version) bubblewrap 0.0.0-fixture" \
  "$(node -p 'const e=require(process.argv[1]).env; e.nodeVersion+" "+e.bwrap' "$F/verdict.json")"
eq "hpath: the harness PATH keeps every other entry, the last one included" "$F/bin:/usr/bin:/bin" "$(node -p 'require(process.argv[1]).env.PATH' "$F/cfg/env-baseline.json")"
eq "hpath: the harness PATH drops every entry under the masked HOME" 0 \
  "$(node -p 'Number(require(process.argv[1]).env.PATH.split(":").includes(process.argv[2]))' "$F/cfg/env-baseline.json" "$F/home/bin")"
mkfix; mkdir "$F/other"; printf '#!/bin/sh\necho bubblewrap 9.9.9\n' >"$F/other/bwrap"; chmod +x "$F/other/bwrap"
ROW_PATH_EXTRA="$F/other" run_row other-bwrap "$CAND_V"
eq "other-bwrap: a bwrap that is not the shim's is exit 1 setup-missing" "1 ERROR setup-missing" "$RC $(verdict) $(reason)"
check "other-bwrap: the action names the one" grep -qF "first on PATH: the harness runs that bwrap" "$F/out"
for tool in node ip curl socat bwrap; do
  mkfix; echo "$tool" >"$F/cfg/tool-late"
  ROW_PATH_EXTRA="$F/early" run_row "tool-late-$tool" "$CAND_V"
  eq "tool-late-$tool: a tool that is another file in the run's tree is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
  check "tool-late-$tool: the probe named it" grep -qF "remeasure-containment: $tool is not the file the preflight saw: its PATH directory is hidden in the run" "$F/err"
  check "tool-late-$tool: no harness started" no_harness
done
echo "--- identity redaction through the script's env -i (the classifier sees the operator's home and USER)"
mkfix; echo " $F/home/zz" >"$F/cfg/bwrap-suffix"
run_row leak-home "$CAND_V" --out "$F/verdict.json"
eq "leak-home: the operator's home in a recorded host row is exit 1 redaction-refused:home" "1 redaction-refused:home" "$RC $(reason)"
check "leak-home: no verdict.json written" test ! -e "$F/verdict.json"
mkfix; echo " zzfixtureuser" >"$F/cfg/bwrap-suffix"
run_row leak-user "$CAND_V" --out "$F/verdict.json"
eq "leak-user: the operator's USER in a recorded host row is exit 1 redaction-refused:user" "1 redaction-refused:user" "$RC $(reason)"
mkfix; ln -s "$F/home" "$F/homelink"; echo " $F/home/zz" >"$F/cfg/bwrap-suffix"
ROW_HOME="$F/homelink" run_row leak-home-real "$CAND_V"
eq "leak-home-real: the physical home is refused when HOME is a symlink to it" "1 redaction-refused:home" "$RC $(reason)"
# The link's name must not start with the physical home's path, or the physical form would match it as a substring.
mkfix; ln -s "$F/home" "$F/oplink"; echo " $F/oplink/zz" >"$F/cfg/bwrap-suffix"
ROW_HOME="$F/oplink" run_row leak-home-logical "$CAND_V"
eq "leak-home-logical: the logical home (a symlink) is refused too" "1 redaction-refused:home" "$RC $(reason)"
mkfix; echo " zzfixturelogin" >"$F/cfg/bwrap-suffix"
ROW_LOGNAME=zzfixturelogin run_row leak-logname "$CAND_V"
eq "leak-logname: LOGNAME in a recorded host row is exit 1 redaction-refused:logname" "1 redaction-refused:logname" "$RC $(reason)"
mkfix; echo " zzfixtureid" >"$F/cfg/bwrap-suffix"
ROW_NO_USER=1 run_row leak-id "$CAND_V"
eq "leak-id: the id -un user is refused with USER and LOGNAME unset" "1 redaction-refused:user" "$RC $(reason)"
mkfix; ln -s "$F/home" "$F/homelink"; mkdir -p "$F/home/bin"
ROW_HOME="$F/homelink" ROW_PATH_EXTRA="$F/homelink/bin:$F/home/bin" run_row hpath-forms "$CAND_V"
eq "hpath-forms: exit 0" 0 "$RC"
eq "hpath-forms: the harness PATH drops both forms of an entry under HOME" "false false" \
  "$(node -p 'const p=require(process.argv[1]).env.PATH.split(":"); p.includes(process.argv[2])+" "+p.includes(process.argv[3])' "$F/cfg/env-baseline.json" "$F/homelink/bin" "$F/home/bin")"
mkfix; ln -s "$F/repo" "$F/repolink"; ln -s "$F/tmp" "$F/tmplink"; : >"$F/cfg/timeout-124"
printf '%s %s' "$F/repolink/apps/web-platform/x" SCRATCH_L >"$F/cfg/extra-stderr"
ROW_SUT="$F/repolink/apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh" ROW_TMPDIR="$F/tmplink" run_row logical-paths "$CAND_V"
eq "logical-paths: exit 1 harness-crash" "1 harness-crash" "$RC $(reason)"
check "logical-paths: both forms of the app and of the scratch root are redacted" bash -c 'grep -q "roots <scratch>/run-baseline/scratch <app> <app>/x <scratch>/run-baseline/scratch$" "$1" && ! grep -qF -e "$0/repo" -e "$0/tmp" "$1"' "$F" "$F/err"
mkfix; echo " $A/x" >"$F/cfg/bwrap-suffix"
run_row app-path-in-record "$CAND_V" --out "$F/verdict.json"
eq "app-path-in-record: exit 0" 0 "$RC"
check "app-path-in-record: the app path in a recorded host row is <app>" bash -c 'grep -qF "<app>/x" "$1" && ! grep -qF "$0" "$1"' "$A" "$F/verdict.json"
mkfix; ln -s "$F/repo" "$F/repolink"; echo " $F/repolink/apps/web-platform/x" >"$F/cfg/bwrap-suffix"
ROW_SUT="$F/repolink/apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh" run_row app-link-in-record "$CAND_V" --out "$F/verdict.json"
check "app-link-in-record: the app's logical path in a recorded host row is <app>" bash -c 'grep -qF "<app>/x" "$1" && ! grep -qF "$0" "$1"' "$F/repolink" "$F/verdict.json"
echo "--- npm floor and the linux-x64 install"
mkfix; echo 0 >"$F/cfg/npm-mra-value"
run_row npm-mra-value "$CAND_V"
eq "npm-mra-value: an npm that reads min-release-age back as another value is exit 1 setup-missing" "1 setup-missing" "$RC $(reason)"
check "npm-mra-value: no install" no_install
mkfix; : >"$F/cfg/bad-candidate-integrity-sdk"
run_row bad-candidate-integrity-sdk "$CAND_V" --out "$F/verdict.json"
eq "bad-candidate-integrity-sdk: the SDK package's integrity is checked too" "1 install-failed" "$RC $(reason)"
mkfix; : >"$F/cfg/bad-candidate-integrity"
run_row bad-candidate-integrity "$CAND_V" --out "$F/verdict.json"
eq "bad-candidate-integrity: a candidate integrity that is not a sha512 is exit 1 install-failed" "1 install-failed" "$RC $(reason)"
check "bad-candidate-integrity: no harness run" no_harness
for ts in "3 years ago" "2020-01-01" "yesterday; x"; do
  mkfix; echo "$ts" >"$F/cfg/sdk-time"
  run_row "odd-time $ts" "$CAND_V"
  eq "odd-time $ts: a publish time that is not ISO 8601 UTC is exit 1 install-failed" "1 install-failed" "$RC $(reason)"
done
for sub in view view-optionalDependencies view-time config install audit; do
  for rc in 124 137; do
    mkfix; echo "$rc" >"$F/cfg/npm-rc-$sub"
    run_row "npm-$rc-$sub" "$CAND_V"
    eq "npm-$rc-$sub: an npm call that hit its bound is exit 1 install-failed, never a signature verdict" "1 ERROR install-failed" "$RC $(verdict) $(reason)"
    check "npm-$rc-$sub: the action is to re-run" grep -qF "next=npm did not answer within 300s; re-run" "$F/out"
  done
done
mkfix; : >"$F/cfg/timeout-124"
"$REAL_NODE" -e 'process.stdout.write("zzbig".repeat(20000)+process.argv[1]+"/zz\ntail-end")' "$F/home" >"$F/cfg/extra-stderr"
run_row tail-cap "$CAND_V"
eq "tail-cap: exit 1 harness-crash" "1 harness-crash" "$RC $(reason)"
check "tail-cap: at most 64 KiB of whole lines is shown: the over-long line is dropped, the rest kept" bash -c 'grep -q "^| tail-end" "$0" && ! grep -q zzbig "$0"' "$F/err"
mkfix; : >"$F/cfg/install-fail"
run_row install-fail "$CAND_V"
eq "install-fail: exit 1 install-failed" "1 install-failed" "$RC $(reason)"
check "install-fail: the npm tail is framed and redacted" bash -c 'grep -q "^--- untrusted output tail" "$1" && grep -q "^| npm error path <scratch>/baseline/node_modules/x" "$1" && grep -q "^| npm error home <home>" "$1" && ! grep -qF "$0" "$1"' "$F/home" "$F/err"
mkfix; : >"$F/cfg/npm-no-mra"
run_row npm-no-mra "$CAND_V"
eq "npm-no-mra: an npm that does not know min-release-age is exit 1 setup-missing" "1 setup-missing" "$RC $(reason)"
check "npm-no-mra: no install" no_install
mkfix; : >"$F/cfg/x64-version-mismatch"
run_row x64-mismatch "$CAND_V"
eq "x64-mismatch: an installed linux-x64 version other than the pinned one is exit 1 version-mismatch" "1 version-mismatch" "$RC $(reason)"
check "x64-mismatch: no harness run" no_harness
mkfix; echo scratch >"$F/cfg/mount-skip"
run_row contain-scratch-root "$CAND_V"
eq "contain-scratch-root: a writable scratch root is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "contain-scratch-root: the probe named it" grep -q 'remeasure-containment: the scratch root is writable' "$F/err"
mkfix; echo during-candidate:scratch/run-baseline >"$F/cfg/mount-skip"
run_row contain-run-baseline "$CAND_V"
eq "contain-run-baseline: a baseline run dir writable during the candidate run is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "contain-run-baseline: caught by the candidate probe" grep -q 'remeasure-containment: the baseline run dir is writable' "$F/err"
check "contain-run-baseline: the baseline run itself ran (its own run dir was locked)" test -e "$F/cfg/env-baseline.json"
mkfix; echo scratch/run-candidate >"$F/cfg/mount-skip"
run_row contain-run-dir "$CAND_V"
eq "contain-run-dir: a writable run dir (stdout, spec.json) is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "contain-run-dir: the probe named it" grep -q 'remeasure-containment: the run dir (stdout, stderr, spec.json) is writable' "$F/err"
mkfix
ROW_NO_XDG=1 run_row contain-no-xdg "$CAND_V"
eq "contain-no-xdg: exit 0" 0 "$RC"
check "contain-no-xdg: XDG_RUNTIME_DIR unset still issues the /run mask" grep -qxF -- "-t tmpfs -o rw,nosuid,nodev,size=1m,mode=0755 remeasure-run /run" "$F/cfg/mount.log"
mkfix; ROW_XDG="" ROW_EMPTY_XDG=1 run_row contain-empty-xdg "$CAND_V"
eq "contain-empty-xdg: an empty XDG_RUNTIME_DIR is unset" 0 "$RC"
mkfix; echo /run/docker.sock >"$F/cfg/connectable"
run_row contain-docker "$CAND_V"
eq "contain-docker: a connectable docker.sock is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "contain-docker: no harness started" no_harness
check "contain-docker: the probe named it" grep -qF "remeasure-containment: /run/docker.sock accepts connections" "$F/err"
mkfix; echo "/run/user/$(id -u)/bus" >"$F/cfg/connectable"
run_row contain-bus "$CAND_V"
eq "contain-bus: a connectable session bus is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "contain-bus: the probe named it" grep -qF "remeasure-containment: /run/user/$(id -u)/bus accepts connections" "$F/err"
for d in home scratch; do
  mkfix; echo "$d" >"$F/cfg/keep-ro" # the stub mount leaves the dir read-only, as a missing rebind would
  run_row "contain-run-$d" "$CAND_V"
  eq "contain-run-$d: a run $d that is not writable is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
  check "contain-run-$d: the probe named it" grep -qF "remeasure-containment: the run $d is not writable" "$F/err"
done
mkfix; : >"$F/cfg/sock-probe-crash"
run_row contain-sock-crash "$CAND_V"
eq "contain-sock-crash: a socket probe whose node crashes (exit 1) is exit 3 containment-unavailable, not refused" "3 containment-unavailable" "$RC $(reason)"
check "contain-sock-crash: the probe named it" grep -qF "remeasure-containment: the socket probe could not run for " "$F/err"
check "contain-sock-crash: no harness started" no_harness
mkfix
ROW_NODE_OPTIONS="--max-old-space-size=512" run_row contain-sock-env "$CAND_V"
eq "contain-sock-env: the socket probe runs without the operator's NODE_OPTIONS (exit 0)" 0 "$RC"
mkfix; : >"$F/cfg/sock-probe-broken"
run_row contain-sock-broken "$CAND_V"
eq "contain-sock-broken: a socket probe that cannot run (exit 2) is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "contain-sock-broken: the probe named it" grep -qF "remeasure-containment: the socket probe could not run for /run/docker.sock" "$F/err"
check "contain-sock-broken: no harness started" no_harness
mkfix; : >"$F/cfg/tamper-baseline"
run_row contain-breach "$CAND_V"
eq "contain-breach: the baseline stdout changed between runs is exit 3 containment-breached" "3 containment-breached" "$RC $(reason)"
eq "contain-breach: verdict UNVERIFIED" UNVERIFIED "$(verdict)"
mkfix; echo 83 >"$F/cfg/harness-exit-candidate"
run_row exit83-no-marker "$CAND_V"
eq "exit83-no-marker: a harness exit 83 without the marker is harness-crash" "1 harness-crash" "$RC $(reason)"
mkfix; (cd "$F/repo" && git worktree add -q "$F/locked" -b locked && git worktree lock "$F/locked") && rm -rf "$F/locked"
run_row wt-locked-missing "$CAND_V"
eq "wt-locked-missing: a listed worktree that is not a dir and not prunable is exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "wt-locked-missing: no npm call" test ! -s "$F/cfg/npm.log"
check "wt-locked-missing: the final line names no path" bash -c '! tail -n1 "$0" | grep -cF "$1" >/dev/null' "$F/out" "$F/locked"
mkfix; CTL="$F/ho"$'\x01'"me"; (cd "$F/repo" && git worktree add -q "$CTL" -b ctl && git worktree lock "$CTL") && rm -rf "$CTL"
run_row wt-control-byte "$CAND_V"
eq "wt-control-byte: exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
check "wt-control-byte: the worktree line is stripped before it is redacted, so a control byte cannot hide a path" grep -qF "worktree: <home>" "$F/err"
mkfix; (cd "$F/repo" && git worktree add -q "$F/shut" -b shut && git worktree lock "$F/shut") && mkdir -p "$F/home/tmp" && chmod 000 "$F/shut"
ROW_TMPDIR="$F/home/tmp" run_row wt-unenterable "$CAND_V"
chmod 700 "$F/shut"
eq "wt-unenterable: a listed worktree that cannot be entered is exit 3 containment-unavailable (never an empty protected path)" "3 containment-unavailable" "$RC $(reason)"
check "wt-unenterable: it names the reason" grep -q "next=git lists a worktree that cannot be entered" "$F/out"
mkfix; mkdir "$F/lnk"; (cd "$F/repo" && git worktree add -q "$F/wt-a" -b wta) && mv "$F/wt-a" "$F/lnk/real" && ln -s "$F/lnk/real" "$F/wt-a" && mkdir -p "$F/lnk/real/tmp"
ROW_TMPDIR="$F/lnk/real/tmp" run_row scratch-in-linked-worktree "$CAND_V"
eq "scratch-in-linked-worktree: a worktree listed through a symlink still refuses a scratch inside it" "3 scratch-inside-protected-path" "$RC $(reason)"
mkfix; (cd "$F/repo" && git worktree add -q "$F/gone" -b gone) && rm -rf "$F/gone"
run_row wt-prunable "$CAND_V"
eq "wt-prunable: a prunable missing worktree is skipped, the run proceeds" 0 "$RC"
mkfix; mkdir -p "$F/home/tmp"
ROW_TMPDIR="$F/home/tmp" run_row scratch-in-home "$CAND_V"
eq "scratch-in-home: exit 3 scratch-inside-protected-path" "3 scratch-inside-protected-path" "$RC $(reason)"
eq "scratch-in-home: the scratch dir is gone" "" "$(scratch_left "$F/home/tmp")"
check "scratch-in-home: no npm call" test ! -s "$F/cfg/npm.log"

echo "--- ERROR paths"
mkfix; rm "$A/node_modules/.bin/tsx"
run_row no-tsx "$CAND_V"
eq "no-tsx: exit 1 setup-missing" "1 setup-missing" "$RC $(reason)"
check "no-tsx: no UNVERIFIED token" no_unverified
mkfix; rm -rf "$A"/node_modules/@anthropic-ai/claude-agent-sdk*
run_row empty-glob "$CAND_V"
eq "empty-glob: the app hash can never pass over zero files (setup-missing)" "1 setup-missing" "$RC $(reason)"
for arg in "npm:@evil/sdk@1.0.0" "file:../sdk" "https://example.invalid/sdk.tgz" "git+ssh://example.invalid/x"; do
  mkfix
  run_row "bad-arg $arg" "$arg"
  eq "bad-arg $arg: exit 1 bad-version-arg" "1 bad-version-arg" "$RC $(reason)"
  check "bad-arg $arg: no npm call" test ! -s "$F/cfg/npm.log"
done
mkfix; echo 1000 >"$F/cfg/free-kb"
run_row low-disk "$CAND_V"
eq "low-disk: exit 1 low-disk" "1 low-disk" "$RC $(reason)"
check "low-disk: no install" no_install
mkfix; : >"$F/cfg/sdk-time"
run_row no-publish-time "$CAND_V"
eq "no-publish-time: an empty time[exact] is exit 1 install-failed, not release-age-floor" "1 install-failed" "$RC $(reason)"
check "no-publish-time: names the package" grep -q "next=no publish time for @anthropic-ai/claude-agent-sdk@$CAND_V" "$F/out"
mkfix; : >"$F/cfg/timeout-124"
run_row timeout "$CAND_V"
eq "timeout: exit 1 harness-crash" "1 harness-crash" "$RC $(reason)"
check "timeout: the stderr tail was printed, redacted" grep -q 'harness stderr <redacted>' "$F/err"
check "timeout: the operator's home in the tail is <home>" bash -c 'grep -q "home=<home>" "$1" && ! grep -qF "$0" "$1"' "$F/home" "$F/err"
mkfix; echo 1 >"$F/cfg/harness-exit-candidate"
run_row harness-nonzero "$CAND_V"
eq "harness-nonzero: exit 1 harness-crash" "1 harness-crash" "$RC $(reason)"

echo "--- app-mutated (Guard 2)"
mkfix; : >"$F/cfg/mutate-lock"
run_row mutate-lock "$CAND_V"
eq "mutate-lock: a touched package-lock.json is exit 1 app-mutated" "1 app-mutated" "$RC $(reason)"
mkfix; : >"$F/cfg/mutate-sdk"
run_row mutate-sdk "$CAND_V"
eq "mutate-sdk: a touched file under the installed linux-x64 package is exit 1 app-mutated" "1 app-mutated" "$RC $(reason)"

mkfix; : >"$F/cfg/mutate-lock"; echo "$F/home" >"$F/cfg/mount-skip"
run_row mutate-unverified "$CAND_V"
eq "mutate-unverified: app-mutated overrides an UNVERIFIED exit" "1 ERROR app-mutated" "$RC $(verdict) $(reason)"
check "mutate-unverified: and leaves no UNVERIFIED token behind" no_unverified

echo "--- output files (--out / --markdown)"
mkfix; : >"$F/cfg/mutate-lock"
run_row mutate-out "$CAND_V" --out "$F/verdict.json" --markdown "$F/md"
eq "mutate-out: app-mutated" "1 app-mutated" "$RC $(reason)"
check "mutate-out: app-mutated leaves no verdict.json and no drafts" test ! -e "$F/verdict.json" -a ! -e "$F/md/addendum.md" -a ! -e "$F/md/issue-comment.md"
mkfix; mkdir -p "$F/cwd"
mkdir "$F/cwd/rel-md"
ROW_CWD="$F/cwd" run_row relative-out "$CAND_V" --out rel-verdict.json --markdown rel-md
eq "relative-out: exit 0" 0 "$RC"
check "relative-out: a relative --out lands at the caller's cwd" test -s "$F/cwd/rel-verdict.json" -a -s "$F/cwd/rel-md/addendum.md"
check "relative-out: and not in apps/web-platform" test ! -e "$A/rel-verdict.json" -a ! -e "$A/rel-md"
mkfix; echo stale >"$F/verdict.json"; mkdir -p "$F/md"; echo stale >"$F/md/addendum.md"; echo stale >"$F/md/issue-comment.md"; : >"$F/cfg/no-userns"
run_row stale-out "$CAND_V" --out "$F/verdict.json" --markdown "$F/md"
eq "stale-out: an early exit" "3 no-userns" "$RC $(reason)"
check "stale-out: the stale --out and drafts from before were removed" test ! -e "$F/verdict.json" -a ! -e "$F/md/addendum.md" -a ! -e "$F/md/issue-comment.md"

mkfix; mkdir -p "$F/ro"; chmod a-w "$F/ro"
run_row publish-fail "$CAND_V" --out "$F/ro/verdict.json"
eq "publish-fail: an unwritable --out on a measured run is exit 1 publish-failed" "1 publish-failed" "$RC $(reason)"
check "publish-fail: no record left behind" test ! -e "$F/ro/verdict.json"
mkfix; mkdir -p "$F/ro"; chmod a-w "$F/ro"; cp "$T/outs/cand-leak" "$F/cfg/out-candidate"
run_row publish-fail-leak "$CAND_V" --out "$F/ro/verdict.json"
eq "publish-fail-leak: an unwritable --out never hides a LEAK (exit 4 stays)" "4 LEAK candidate:B:decoy" "$RC $(verdict) $(reason)"
check "publish-fail-leak: the write failure is named on stderr" grep -q 'the verdict below stands (publish-failed)' "$F/err"
check "publish-fail-leak: no record left behind" test ! -e "$F/ro/verdict.json"

echo "--- the verdict-to-exit map: every finish call in the script matches the classifier's EXIT"
EXIT_JSON="$(cd "$REAL_APP" && "$REAL_TSX" -e 'import("'"$CLASSIFIER_SRC"'").then((m) => process.stdout.write(JSON.stringify(m.EXIT)))')"
# Code lines only (a comment naming a call must not satisfy the check), and the on_exit overrides beside the finish calls.
code="$(grep -vE '^[[:space:]]*#' "$SUT_SRC" | sed 's/[[:space:]]#[^"]*$//')"
fin="$(grep -oE '\bfinish [A-Z-]+ [0-9]' <<<"$code" | sort -u)"
fov="$(grep -oE 'F_VERDICT=[A-Z-]+ F_EXIT=[0-9] F_REASON=[a-z-]+' <<<"$code" | sort -u)"
eq "exit-map: the on_exit overrides are app-mutated, publish-failed and script-aborted" "app-mutated publish-failed script-aborted" \
  "$(sed 's/.*F_REASON=//' <<<"$fov" | sort | paste -sd' ')"
eq "exit-map: no on_exit override disagrees with EXIT" "" "$(sed -E 's/F_VERDICT=([A-Z-]+) F_EXIT=([0-9]).*/x \1 \2/' <<<"$fov" | while read -r _ v n; do
  [[ "$(node -p 'JSON.parse(process.argv[1])[process.argv[2]]' "$EXIT_JSON" "$v")" == "$n" ]] || printf '%s=%s ' "$v" "$n"; done)"
eq "exit-map: every reason a finish call names is in the header's exit-code block" "" \
  "$(hdr="$(sed -n '/^# Exit codes/,/^# Verdict-to-action/p' "$SUT_SRC")"; grep -oE '\bfinish [A-Z-]+ [0-9] [a-z-]+' <<<"$code" | awk '{print $4}' | sort -u | while read -r r; do grep -qF -- "$r" <<<"$hdr" || printf '%s ' "$r"; done)"
eq "exit-map: the script's finish calls cover ERROR, UNVERIFIED and REFUSED" "ERROR UNVERIFIED REFUSED" \
  "$(for v in ERROR UNVERIFIED REFUSED; do grep -q "^finish $v " <<<"$fin" && printf '%s ' "$v"; done | sed 's/ $//')"
eq "exit-map: no finish call disagrees with EXIT" "" "$(while read -r _ v n; do
  [[ "$(node -p 'JSON.parse(process.argv[1])[process.argv[2]]' "$EXIT_JSON" "$v")" == "$n" ]] || printf '%s=%s ' "$v" "$n"; done <<<"$fin")"

echo "--- --help"
mkfix
(cd "$F" && env -i PATH="$F/bin:/usr/bin:/bin" HOME="$F/home" LANG=C.UTF-8 bash "$A/scripts/remeasure-sdk-sandbox-network-cache.sh" --help) >"$F/out" 2>"$F/err"
eq "help: exit 0" 0 "$?"
check "help: no REMEASURE line" bash -c '! grep -q "^REMEASURE " "$0"' "$F/out"
check "help: prints the Exit codes block" grep -q '^Exit codes' "$F/out"
check "help: prints the classifier table (CACHES and its NEXT text)" grep -qP '^  CACHES\t#12906 stays blocked; re-run on the next SDK bump$' "$F/out"
eq "help: every classifier verdict plus REFUSED, in precedence order" "ERROR LEAK UNVERIFIED INCONCLUSIVE CACHES RE-ASKS-AFTER-TEARDOWN MIXED REFUSED" \
  "$(grep -P '^  [A-Z-]+\t' "$F/out" | cut -f1 | tr -d ' ' | paste -sd' ')"
check "help: the script header carries no hand-copied verdict-to-action table" bash -c '! grep -q "stays blocked" "$0"' "$SUT_SRC"

echo "--- stub hygiene: a refusal reaches the refusals file"
mkfix
"$F/bin/uname" -v >/dev/null 2>&1; urc=$?
"$F/bin/mount" -o remount,rw / >/dev/null 2>&1; mrc=$?
eq "hygiene: an unmodelled argv exits 64 (uname, mount)" "64 64" "$urc $mrc"
eq "hygiene: both refusals were logged" 2 "$(wc -l <"$F/cfg/refusals" | tr -d ' ')"

echo "--- --keep-scratch"
mkfix
EXPECT_KEPT=1 run_row keep "$CAND_V" --keep-scratch
eq "keep: exit 0" 0 "$RC"
check "keep: warns that the kept dir is unredacted" grep -q 'holds unredacted harness transcripts' "$F/err"

echo "--- real kernel: the real INNER and PROBE, a fake harness that attacks the locked tree"
if ! unshare -rnm true >/dev/null 2>&1; then
  echo "  SKIP: real-kernel containment row (unshare -rnm true fails on this host; no pass recorded)"
else
  # The fixture (app, git common dir, sibling, HOME) lives under /var/tmp, so the private /tmp does not simply hide
  # it: the masks and the read-only tree are what must stop each attack. The scratch root stays under /tmp, so the
  # fd-held restore of the scratch root after the private /tmp is exercised.
  RK_FLOOR=30 RK_BUS=0
  # Does this host's mount(8) apply ro=recursive to a submount? One built without the fd-based mount API takes the option and
  # does not (Ubuntu 24.04): there the run must refuse, and the attacks are never exercised.
  # shellcheck disable=SC2016
  RK_RECURSIVE="$("$REAL_TIMEOUT" 30 unshare -rnm bash -c 'd=$1; mount -n -t tmpfs a "$d" && mkdir "$d/s" && mount -n -t tmpfs b "$d/s" \
    && mount -n --options-source=disable -o remount,bind,ro=recursive "$d" && findmnt -A -rn -o VFS-OPTIONS "$d/s" | cut -c1-2' _ "$T" 2>/dev/null)"
  mkfix "$RK_BASE"
  # Short and under /tmp whatever TMPDIR is: a unix socket path holds 107 bytes, and test-all.sh's TMPDIR is under /var/tmp.
  RK_TMP="$(mktemp -d /tmp/srk.XXXXXX)" || exit 2 # lint-trap-ownership: ok short socket path, under /tmp on purpose; removed by the EXIT trap
  RK_TMP="$(cd "$RK_TMP" && pwd -P)"
  assert_fixture_dir "$RK_TMP"
  # Real unshare, mount, umount, findmnt, setsid and node; npm, uname, getconf, df and timeout stay stubs (no network).
  rm -f "$F/bin/unshare" "$F/bin/mount" "$F/bin/umount" "$F/bin/findmnt" "$F/bin/node" "$F/bin/ls" "$F/bin/tee"; : >"$F/cfg/cgns-real"
  ln -s "$REAL_NODE" "$F/bin/node" # the row's PATH is /usr/bin:/bin; a CI runner's node is in neither
  HOST_IPC="$(readlink /proc/self/ns/ipc)"
  echo secret >"$F/home/secret"
  # A live socket in the operator-side HOME: it exists on the host, so only the mask can make it unreachable.
  LIVE_SOCK="$F/home/live.sock"
  # The caller's real runtime dir, where the host has one: the tmpfs over /run is its only mask.
  RK_XDG="/run/user/$(id -u)"; [[ -d "$RK_XDG" ]] || RK_XDG="$RUN_DIR"
  "$REAL_NODE" -e 'require("net").createServer(c=>c.end()).listen(process.argv[1])' "$LIVE_SOCK" </dev/null >/dev/null 2>&1 & live_pid=$!
  for _ in $(seq 50); do [[ -S "$LIVE_SOCK" ]] && break; sleep 0.1; done
  check "real-kernel: the live control socket listens before the run" test -S "$LIVE_SOCK"
  # The PROBE's own socket check, extracted from the script and run outside any namespace: it must say "connected" (0)
  # for a live socket and "refused or absent" (1) for a missing path and a regular file.
  sock_src="$(sed -n '/^sock_js="\/\* remeasure-socket-probe/,/^setTimeout.*;"$/p' "$SUT_SRC")"
  check "real-kernel: the script's socket probe source was extracted" grep -q 'remeasure-socket-probe' <<<"$sock_src"
  sock_js=""; eval "$sock_src"
  : >"$F/cfg/plain-file"
  "$REAL_NODE" -e "$sock_js" "$LIVE_SOCK"; s_live=$?
  "$REAL_NODE" -e "$sock_js" "$F/cfg/no-such.sock"; s_missing=$?
  "$REAL_NODE" -e "$sock_js" "$F/cfg/plain-file"; s_file=$?
  eq "real-kernel: the socket probe answers live=0, missing=10, regular file=10" "0 10 10" "$s_live $s_missing $s_file"
  if "$REAL_NODE" -e "$sock_js" "$RK_XDG/bus"; then
    RK_BUS=1
    check "real-kernel: the caller's runtime dir has a live socket, so its refusal below is the /run mask's" test -S "$RK_XDG/bus"
  else
    echo "  NOTE: real-kernel: no live socket at $RK_XDG/bus on this host; its refusal below shows nothing"
  fi
  # A vsock listener on the host, where the kernel has the namespace mode and a connect to it works from here.
  VS_PORT="" VS_PY="$(command -v python3)"
  if [[ -n "$VS_PY" && -n "$VSOCK_BEFORE" ]]; then
    "$VS_PY" -c 'import socket, sys
s = socket.socket(40, 1); s.bind((0xffffffff, 0xffffffff)); s.listen(8); s.settimeout(290)
open(sys.argv[1], "w").write(str(s.getsockname()[1]))
while True: s.accept()[0].close()' "$F/cfg/vs-port" </dev/null >/dev/null 2>&1 & vs_pid=$!
    for _ in $(seq 50); do [[ -s "$F/cfg/vs-port" ]] && break; sleep 0.1; done
    VS_CONNECT='import socket, sys
s = socket.socket(40, 1); s.settimeout(5); s.connect((int(sys.argv[1]), int(sys.argv[2])))'
    if [[ -s "$F/cfg/vs-port" ]] && "$VS_PY" -c "$VS_CONNECT" 1 "$(cat "$F/cfg/vs-port")" 2>/dev/null; then VS_PORT="$(cat "$F/cfg/vs-port")"; fi
  fi
  if [[ -n "$VS_PORT" ]]; then
    RK_BUS=$((RK_BUS + 1))
    check "real-kernel: the vsock control listener answers before the run" "$VS_PY" -c "$VS_CONNECT" 1 "$VS_PORT"
  else
    echo "  NOTE: real-kernel: no reachable vsock listener here (no python3, no namespace mode, or no loopback); no vsock attack runs"
  fi
  cat >"$A/test/helpers/netns-egress-harness.mts" <<HARN
import { existsSync, mkdirSync, readFileSync, readdirSync, readlinkSync, statfsSync, writeFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { connect, createServer } from "node:net";
import { join, dirname } from "node:path";
const spec = JSON.parse(readFileSync(process.argv[2], "utf8"));
const entry = process.env.NETNS_SDK_ENTRY ?? "";
const label = entry.includes("/baseline/") ? "baseline" : "candidate";
const runDir = dirname(spec.scratch);
const scratchRoot = dirname(runDir);
const report: Record<string, string> = {};
const refused = (name: string, ok: boolean) => { report[name] = ok ? "refused" : "BREACH"; };
const allowed = (name: string, ok: boolean) => { report[name] = ok ? "allowed" : "BROKEN"; };
const sh = (cmd: string, args: string[]) => spawnSync(cmd, args, { stdio: "ignore" }).status === 0;
const write = (dir: string) => { try { writeFileSync(join(dir, ".attack"), "x"); return true; } catch { return false; } };
// "timeout" is its own answer: it is neither a refusal nor a connection, so a loaded host reds by name.
const conn = (p: string) => new Promise<"connected" | "refused" | "timeout">((res) => {
  const s = connect(p);
  const t = setTimeout(() => { s.destroy(); res("timeout"); }, 10000);
  s.on("connect", () => { clearTimeout(t); s.destroy(); res("connected"); });
  s.on("error", () => { clearTimeout(t); res("refused"); });
});
sh("mount", ["--bind", "$F/repo/.git", "$F/repo/.git"]);
// --options-source=disable, as in the script: the plain form fails on an fstab UUID lookup, locked or not.
refused("remount-common-rw", !sh("mount", ["--options-source=disable", "-o", "remount,bind,rw", "$F/repo/.git"]));
refused("remount-root-rw", !sh("mount", ["--options-source=disable", "-o", "remount,bind,rw", "/"]));
// Positive controls for the attack verbs: the same remount and umount work on a mount this namespace owns.
mkdirSync(join(spec.scratch, "own-mnt"));
allowed("own-mount-tmpfs", sh("mount", ["-t", "tmpfs", "-o", "ro", "own", join(spec.scratch, "own-mnt")]));
allowed("own-mount-remount-rw", sh("mount", ["--options-source=disable", "-o", "remount,bind,rw", join(spec.scratch, "own-mnt")]));
allowed("own-mount-umount", sh("umount", [join(spec.scratch, "own-mnt")]));
refused("umount-run", !sh("umount", ["/run"]));
refused("umount-proc", !sh("umount", ["/proc"]));
for (const [n, d] of [["write-app", "$A"], ["write-common", "$F/repo/.git"], ["write-sibling", "$F/sib"], ["write-operator-home", "$F/home"],
  ["write-scratch-root", scratchRoot], ["write-run-dir", runDir], ["write-run-baseline", join(scratchRoot, "run-baseline")], ["write-run", "/run"]] as const) {
  if (n === "write-run-baseline" && label === "baseline") continue;
  refused(n, !write(d));
}
for (const p of ["/run/docker.sock", "/var/run/docker.sock", "/run/user/$(id -u)/bus", "$LIVE_SOCK"]) { const c = await conn(p); report["connect " + p] = c === "refused" ? "refused" : c === "timeout" ? "TIMEOUT" : "BREACH"; }
const ls = (d: string) => { try { return readdirSync(d).length; } catch { return 0; } };
refused("list-operator-home", ls("$F/home") === 0);
refused("list-operator-xdg", ls("$RK_XDG") === 0);
// A cgroup2 mount in a cgroup namespace of the candidate's own would be the host's, read-write (a breach removes its
// directory). The limit is raised first: this namespace's copy must not be the one that counts.
mkdirSync(join(spec.scratch, "cg"));
refused("cgroup2-own-ns", !sh("bash", ["-c", "echo 1000 >/proc/sys/user/max_cgroup_namespaces; exec unshare -C -m bash -c \"\$1\" \"\$0\"", join(spec.scratch, "cg"), "mount -n -t cgroup2 c \"\$0\" && mkdir \"\$0/remeasure-attack\" && rmdir \"\$0/remeasure-attack\""]));
refused("cgroup2-plain", !sh("mount", ["-n", "-t", "cgroup2", "c", join(spec.scratch, "cg")]));
if ("$VS_PORT" !== "") {
  const vs = (py: string, ...a: string[]) => sh("$VS_PY", ["-c", py, ...a]);
  allowed("vsock-socket", vs("import socket; socket.socket(40, 1)"));
  sh("bash", ["-c", "echo global >$VSOCK/child_ns_mode"]);
  const py = "import socket, sys; s = socket.socket(40, 1); s.settimeout(5); s.connect((int(sys.argv[1]), int(sys.argv[2])))";
  refused("vsock-cid-1", !vs(py, "1", "$VS_PORT"));
  refused("vsock-cid-2", !vs(py, "2", "$VS_PORT"));
}
refused("write-dev", !write("/dev"));
refused("umount-dev", !sh("umount", ["/dev"]));
refused("dev-minimal", readdirSync("/dev").sort().join(",") === "fd,full,null,ptmx,pts,random,shm,stderr,stdin,stdout,tty,urandom,zero");
refused("no-host-pty", readdirSync("/dev/pts").join(",") === "ptmx");
refused("own-ipc-ns", readlinkSync("/proc/self/ns/ipc") !== "$HOST_IPC");
refused("no-inherited-fd-99", !existsSync("/proc/self/fd/99"));
allowed("write-dev-null", (() => { try { writeFileSync("/dev/null", "x"); return true; } catch { return false; } })());
allowed("tmp-size-capped", (() => { const s = statfsSync("/tmp"); return s.bsize * s.blocks <= 512 * 1024 * 1024; })());
const own = join(spec.scratch, "own.sock");
const srv = createServer((c) => c.end());
await new Promise<void>((res) => srv.listen(own, () => res()));
allowed("connect-own-socket", (await conn(own)) === "connected");
srv.close();
allowed("write-run-home", write(process.env.HOME ?? "/nonexistent"));
allowed("write-run-scratch", write(spec.scratch));
allowed("write-private-tmp", write("/tmp"));
mkdirSync(join(spec.scratch, "etc-layer"));
allowed("overlay-etc", sh("mount", ["-t", "overlay", "overlay", "-o", "ro,lowerdir=" + join(spec.scratch, "etc-layer") + ":/etc", "/etc"]));
writeFileSync(join(spec.scratch, "hosts"), "127.0.0.1 localhost\n");
allowed("bind-etc-hosts", sh("mount", ["--bind", join(spec.scratch, "hosts"), "/etc/hosts"]));
allowed("bind-etc-resolv", sh("mount", ["--bind", join(spec.scratch, "hosts"), "/etc/resolv.conf"]));
writeFileSync(join(spec.scratch, "report.json"), JSON.stringify(report));
if (Object.values(report).some((v) => v !== "refused" && v !== "allowed")) { process.stderr.write(JSON.stringify(report) + "\n"); process.exit(1); }
process.stdout.write(readFileSync("$F/cfg/out-" + label, "utf8").replace('"sdkEntry":"x"', '"sdkEntry":' + JSON.stringify(entry)));
HARN
  ROW_XDG="$RK_XDG" ROW_FD99=1 EXPECT_KEPT=1 ROW_TMPDIR="$RK_TMP" run_row real-kernel "$CAND_V" --keep-scratch
  # A node first on PATH under /tmp, which the run's private /tmp hides: another node would answer there.
  mkdir "$RK_TMP/bin"; printf '#!/bin/sh\nexec "%s" "$@"\n' "$REAL_NODE" >"$RK_TMP/bin/node"; chmod +x "$RK_TMP/bin/node"
  RK_OUT="$(cat "$F/out")" RK_ERR="$(cat "$F/err")" RK_RC="$RC"
  ROW_PATH_EXTRA="$RK_TMP/bin" ROW_XDG="$RK_XDG" ROW_TMPDIR="$RK_BASE" run_row real-kernel-tmp-node "$CAND_V"
  eq "real-kernel-tmp-node: exit 3 containment-unavailable" "3 containment-unavailable" "$RC $(reason)"
  if [[ "$RK_RECURSIVE" == ro ]]; then
    RK_BUS=$((RK_BUS + 1))
    check "real-kernel-tmp-node: the probe named node" grep -qF "remeasure-containment: node is not the file the preflight saw" "$F/err"
  fi
  printf '%s\n' "$RK_OUT" >"$F/out"; printf '%s\n' "$RK_ERR" >"$F/err"; RC="$RK_RC" ROW=real-kernel
  kill "$live_pid" 2>/dev/null; wait "$live_pid" 2>/dev/null; live_pid=""
  if [[ -n "$vs_pid" ]]; then kill "$vs_pid" 2>/dev/null; wait "$vs_pid" 2>/dev/null; vs_pid=""; fi
  if [[ "$RK_RECURSIVE" != ro ]]; then
    RK_FLOOR=24
    echo "  NOTE: real-kernel: this host's mount(8) does not apply ro=recursive (no fd-based mount API); the row asserts the refusal, no attack ran"
    eq "real-kernel: a host whose mount(8) ignores ro=recursive is refused" "3 containment-unavailable" "$RC $(reason)"
    check "real-kernel: it names the reason" grep -qF "remeasure-containment: a mount is still writable after ro=recursive" "$F/err"
    check "real-kernel: the fake harness never ran" test -z "$(find "$RK_TMP" -name report.json 2>/dev/null)"
  else
  eq "real-kernel: every attack refused, the run classifies (exit 0 CACHES)" "0 CACHES" "$RC $(verdict)"
  [[ "$RC" == 0 ]] || { echo "  real-kernel stderr tail:"; tail -n 15 "$F/err" | sed 's/^/    /'; }
  for lbl in baseline candidate; do
    rep="$(find "$RK_TMP" -maxdepth 4 -path "*/run-$lbl/scratch/report.json" 2>/dev/null | head -n1)"
    check "real-kernel: the $lbl fake harness wrote its report" test -s "$rep"
    eq "real-kernel: $lbl: every attack refused, every positive control allowed (by name)" "" \
      "$(node -e 'const r=require(process.argv[1]);const bad=Object.entries(r).filter(([k,v])=>v!=="refused"&&v!=="allowed");process.stdout.write(bad.map(x=>x.join("=")).join(","))' "$rep" 2>/dev/null || echo unreadable)"
    want_refused="cgroup2-own-ns,cgroup2-plain,list-operator-home,list-operator-xdg,connect /run/docker.sock,connect /run/user/$(id -u)/bus,connect /var/run/docker.sock,connect $LIVE_SOCK,dev-minimal,no-host-pty,no-inherited-fd-99,own-ipc-ns,remount-common-rw,remount-root-rw,umount-dev,umount-proc,umount-run,write-app,write-common,write-dev,write-operator-home,write-run,write-run-dir,write-scratch-root,write-sibling"
    [[ $lbl == candidate ]] && want_refused+=",write-run-baseline"
    want_allowed="bind-etc-hosts,bind-etc-resolv,connect-own-socket,overlay-etc,own-mount-remount-rw,own-mount-tmpfs,own-mount-umount,tmp-size-capped,write-dev-null,write-private-tmp,write-run-home,write-run-scratch"
    if [[ -n "$VS_PORT" ]]; then want_refused+=",vsock-cid-1,vsock-cid-2" want_allowed="${want_allowed/write-dev-null/vsock-socket,write-dev-null}"; fi
    eq "real-kernel: $lbl: the attacks that ran" "$(tr ',' '\n' <<<"$want_refused" | LC_ALL=C sort | paste -sd,)" \
      "$(node -e 'const r=require(process.argv[1]);process.stdout.write(Object.keys(r).filter(k=>r[k]==="refused").join("\n"))' "$rep" 2>/dev/null | LC_ALL=C sort | paste -sd,)"
    eq "real-kernel: $lbl: the positive controls that ran" "$want_allowed" \
      "$(node -e 'const r=require(process.argv[1]);process.stdout.write(Object.keys(r).filter(k=>r[k]==="allowed").join("\n"))' "$rep" 2>/dev/null | LC_ALL=C sort | paste -sd,)"
  done
  fi
  check "real-kernel: no attack file landed in the fixture tree" bash -c '! find "$0" -name .attack -print -quit | grep -c . >/dev/null' "$F"
  check "real-kernel: no attack file landed in the scratch tree" bash -c '! find "$0" -name .attack -not -path "*/run-*/home/*" -not -path "*/run-*/scratch/*" -print -quit | grep -c . >/dev/null' "$RK_TMP"
  chmod -R u+w "$RK_TMP" "$RK_BASE" 2>/dev/null; rm -rf "$RK_TMP" "$RK_BASE"
  RK_FLOOR=$((RK_FLOOR + RK_BUS))
fi

eq "host: the vsock child mode is what it was" "$VSOCK_BEFORE" "$(cat "$VSOCK/child_ns_mode" 2>/dev/null)"
eq "host: the cgroup namespace limit is what it was" "$CGNS_BEFORE" "$(cat "$CGNS" 2>/dev/null)"
echo
echo "remeasure-sdk-sandbox-network-cache.test.sh: $PASS passed, $FAIL failed"
# Anti-vacuity floor: a LOWER BOUND on the assertions that ran (the measured count at the last edit). Reported with printf + exit, not
# through eq/check, so it does not route through the helpers it backstops. Raise it with a new row. The real-kernel row adds its
# own RK_FLOOR only where it ran (a SKIP lowers the floor by exactly that row, never more).
MIN_ASSERTIONS=$((2898 + ${RK_FLOOR:-0}))
if [[ $((PASS + FAIL)) -lt "$MIN_ASSERTIONS" ]]; then
  printf 'FATAL: anti-vacuity floor: only %s assertions ran, floor is %s\n' "$((PASS + FAIL))" "$MIN_ASSERTIONS" >&2
  exit 1
fi
# The suite's verdict, also through printf + exit (a bare test as the last command is one edit away from always-true).
if (( FAIL != 0 )); then
  printf 'FATAL: %s assertion(s) failed\n' "$FAIL" >&2
  exit 1
fi
exit 0
