#!/usr/bin/env bash
#
# (#13786, epic #12867 step 3, plan Guards 1 and 3) Drift-guards for the ci-ssh privileged root and its apply workflow.
#
# WHAT THIS PROTECTS (plan 2026-12-13-feat-ci-key-custody-move-plan.md, Guard Contract):
#   - apps/web-platform/infra/ci-ssh-key-root/ declares exactly the eight addresses of M1 (compared by identity, derived
#     from every file Terraform loads there, *.tf.json and auto-loaded inputs included), keeps a partial backend with its
#     own state key and no bucket literal, drops prevent_destroy on the 7 guarded resources in PR A (2026-12-15, Track B
#     decommission) so teardown can destroy them while keeping prevent_destroy = true on tunnel.tf's ssh application,
#     mints only into the narrow Doppler project soleur-ci-ssh (config prd), wires the Access client id (not the token
#     UUID) into the Doppler copy, and includes its OWN token in its Access policy by reference; and none of: output,
#     nonsensitive(, local_file, local-exec, provisioner, terraform_remote_state, doppler_service_token, github_*, hcloud,
#     ignore_changes, import/moved/removed/module/check, and any data block but the ONE
#     data "cloudflare_zero_trust_access_application" "ssh" whose .id the policy's precondition compares to the committed
#     application-id literal (CTO V1). The main root's ssh application (tunnel.tf) carries prevent_destroy.
#   - .github/workflows/apply-ci-ssh-key-root.yml stays dispatch-only, SHA-pinned, reviewer-gated
#     (web-platform-infra-apply), serialized on ci-ssh-key-state, refuses a redirected backend (apply-refusals.sh and a
#     bucket check before and after init), mode-switches via confirm (APPLY-CI-SSH-KEY-ROOT -> apply,
#     TEARDOWN-CI-SSH-KEY-ROOT -> teardown), checks teardown preconditions (0 Doppler service tokens via bc_curl +
#     DOPPLER_TOKEN_TF, 0 repo callers on HEAD), reads Terraform's three inputs by name from prd_terraform in the tfvars
#     step (never `doppler run`; the gate step reads a fourth name, CF_TUNNEL_ID, for the jump-holder read), applies only
#     a plan the unconditional mode-aware allowlist accepts (creates/no-ops in apply mode; deletes/no-ops with >=1 delete
#     in teardown mode), runs every terraform step in its own working-directory, publishes two marker lines (apply) or
#     verifies empty state (teardown), shreds the plan and temp files and mails ops on any non-success.
#   Properties pinned elsewhere are not repeated here: the gate/bound adjacency, the connector-guard line and BLOCK_A
#   shape (tests/scripts/test-jump-holder-gate.sh, Guard 2) and the Tier-B backend pair precedence (census G1i-ck). The
#   endpoint host is chained, not written in this suite: ROOT.endpoint pins main.tf's endpoint equal to
#   git-data-root-key's, plugins/soleur/test/r2-state-move.test.sh pins that one to the Soleur account host, and
#   WF.endpoint-pin pins the bucket-post step's want_endpoint literal equal to main.tf's. The static rows are a
#   pre-filter; the bucket-post step judges, refusing at run time any endpoint init really used but that literal.
#
# THE STEP BODIES ARE EXECUTED, NOT RE-DECLARED. The validate, extract, bucket-pre, bucket-post, teardown-preconditions,
# tfvars, plan, allowlist, publish and verify-teardown step bodies are extracted by step id (the extract and plan steps
# by name, PyYAML) and run with PATH-stubbed terraform/doppler/curl that serve synthesized fixtures
# (cq-test-fixtures-synthesized-only: every value is a fabricated placeholder or an ED25519 key generated into the
# scratch dir at test time). A stub exits 64 on any invocation it was not written for.
#
# MUTATION BATTERY (harness of git-data-root-key.test.sh). Every code row copies the file under test, applies one sed
# edit, asserts it landed on exactly the expected deleted/added line counts, points an override (CSK_ROOT_DIR,
# CSK_WORKFLOW, CSK_APPLY_WF, CSK_TUNNEL_TF) at the copy and re-runs this suite as a child, requiring the NAMED case to print FAIL.
# Fixture rows (Guard 3) run in place. Every row is DECLARED when it starts and COUNTED only on a RED verdict.
#
#   row  guard  kind     edit / fixture                                                     must go RED
#   G3.1 G3     fixture  one create, then ["update"] on doppler_secret.deploy_ssh_private_key G3.fixture-update
#   G3.2 G3     fixture  ["delete","create"] on tls_private_key.ci_ssh                       G3.fixture-replace
#   G3.3 G3     fixture  a forget                                                           G3.fixture-forget
#   G3.4 G3     fixture  a create of an undeclared address                                  G3.fixture-undeclared
#   G3.5 G3     fixture  empty / unparseable plan JSON (two cases)                          G3.fixture-empty, -garbage
#   G3.6 G3     fixture  ["no-op"] with change.importing                                    G3.fixture-importing
#   G3.7 G3     fixture  ["no-op"] with a previous_address outside the set (moved)          G3.fixture-moved
#   G3.8 G3     fixture  ["no-op"] with a previous_address INSIDE the set (moved)           G3.fixture-moved-within
#   G3.9 G3     fixture  teardown all-no-op plan (0 deletes)                                G3.fixture-teardown-all-noop
#   G3.10 G3    fixture  teardown create of doppler_secret.deploy_ssh_private_key           G3.fixture-teardown-create
#   M1   G1     code     output in a NEW file extra.tf                                       ROOT.census
#   M2   G1     code     prevent_destroy = true added to doppler_secret.ci_ssh_access_token_secret ROOT.prevent-destroy.<it>
#   M3   G1     code     bucket literal in the backend                                       ROOT.backend
#   M4   G1     code     project = "soleur" on one doppler_secret                            ROOT.narrow-project
#   M5   G1     code     tls_private_key.ci_ssh renamed ci_ssh_v2                            ROOT.address-set
#   M6   G1     code     push trigger                                                        WF.dispatch-only
#   M7   G1     code     environment: infra-privileged                                       WF.apply-gate
#   M8   G1     code     if: always() on the allowlist step                                  WF.allowlist-gates-apply
#   M9   G1     code     the publish jq prints .values whole                                 WF.publish-exact
#   M10  G1     code     ROOT_DIR pointed at an empty directory                              [FATAL] census over nothing
#   M11  G1     code     the token-id secret wired to .id instead of .client_id              ROOT.token-secrets
#   M12  G1     code     the three explicit reads replaced by doppler run --name-transformer WF.inputs-explicit
#   M13  G1     code     output in a NEW file extra.tf.json                                  ROOT.closed-world
#   M14  G1     code     a ci.auto.tfvars file                                               ROOT.closed-world
#   M15  G1     code     apply step's working-directory moved to defaults.run                WF.per-step-wd
#   M16  G1     code     the policy includes a literal token UUID                            ROOT.policy-own-token
#   M17  G1     code     the apply-refusals.sh source dropped from the init step             WF.env-refusal
#   M18  G1     code     the post-init bucket check dropped                                  WF.bucket-refusal
#   M19  G1     code     a re-plan step between the allowlist and the gate                   WF.allowlist-gates-apply
#   M20  G1     code     continue-on-error: true on the bucket-post step                     WF.fail-loud
#   M21  G1     code     a `terraform state rm tls_private_key.ci_ssh` step                  WF.bans
#   M22  G1     code     the policy precondition compares something else (V1)                ROOT.policy-app
#   M23  G1     code     a second data block in a NEW file extra.tf                          ROOT.census
#   M24  G1     code     prevent_destroy dropped from tunnel.tf's ssh application            ROOT.main-app-prevent-destroy
#   M25  G1     code     a second terraform plan -out= inside the gate step                  WF.plan-once
#   M26  G1     code     a re-plan to p2, then mv onto $RUNNER_TEMP/tfplan, inside the gate   WF.tfplan-writes
#   M27  G1     code     a `"terraform" state rm` step (quoted spelling)                     WF.bans
#   M28  G1     code     an extra (harmless) step in the apply job                           WF.step-set
#   M29  G1     code     the gate call's `|| exit 1` turned into `|| true`                   WF.gate-body
#   M30  G1     code     the backend endpoint's 32-hex account label changed                 ROOT.endpoint
#   M31  G1     code     commented-out backend decoy above an all-zero real backend          ROOT.endpoint
#   M32  G1     code     a second endpoints token inside a locals block (extra.tf)           ROOT.endpoint
#   M33  G1     code     an extra -backend-config flag appended to terraform init            WF.env-refusal
#   M34  G1     code     bucket-post's want_endpoint 32-hex label changed to all-zeros       WF.endpoint-pin
#   M35  G1     code     TEARDOWN_PRECONDITIONS_OK check weakened in Terraform plan          WF.plan-teardown-no-precond
#   M36  G1     code     MODE env wiring dropped from Terraform plan                         WF.plan-env
#   M37  G1     code     TEARDOWN_PRECONDITIONS_OK env wiring dropped from allowlist         WF.allowlist-env
#   M38  G1     code     if: gate dropped from teardown-preconditions                        WF.teardown-preconditions
#   M39  G1     code     if: gate dropped from verify-teardown                               WF.verify-teardown-gate
#   M40  G1     code     csk-tokens.* dropped from Shred sweep                               WF.shred
#   M41  G1     code     -destroy flag added outside Terraform plan (inside publish)         WF.bans
#   M42  G1     code     planned_values check dropped from verify-teardown                   WF.verify-teardown-plan-json
#   H1   harn   code     fail() redefined as a no-op                                         [FATAL] instrument
#   H2   harn   self     expect_red: pristine must NOT count, M8's mutant MUST, a wrong row id must NOT [FATAL] expect_red
#   P1   must-PASS       the root's resources in one file, reversed, extra comments/whitespace (child green)
#   P2   must-PASS       if: always() on the shred step (it is there today; WF.shred passes)
#
# Registered by presence (apps/web-platform/infra/run-registered-suites.sh, suite-shard-legs.tsv).
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${DIR}/../../.." && pwd)"
SELF="${DIR}/$(basename "${BASH_SOURCE[0]}")"
# Guard 5 (#7849): arm the git-location tripwire and import git_fixture_env before creating fixtures.
# shellcheck source=plugins/soleur/test/lib/git-fixture-env.sh
source "${ROOT}/plugins/soleur/test/lib/git-fixture-env.sh"

CSK_DIR="${CSK_ROOT_DIR:-${DIR}/ci-ssh-key-root}"
PARENT_LOCK="${DIR}/.terraform.lock.hcl"
WF="${CSK_WORKFLOW:-${ROOT}/.github/workflows/apply-ci-ssh-key-root.yml}"
APPLY_WF="${CSK_APPLY_WF:-${ROOT}/.github/workflows/apply-web-platform-infra.yml}"
TUNNEL_TF="${CSK_TUNNEL_TF:-${DIR}/tunnel.tf}"
INFRA_VALIDATION_WF="${ROOT}/.github/workflows/infra-validation.yml"
CHILD="${CSK_CHILD:-0}"

MUTANT_FLOOR=54

passes=0
fails=0
skips=0
cases=0
mutants=0   # rows that produced a RED verdict
declared=0  # rows started; the floor requires mutants == declared
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; return 0; }

printf '\n=== ci-ssh-key-root ===\n\n'

# ── 0. INSTRUMENT SELF-TEST ────────────────────────────────────────────────────────
# Each verdict helper must move its own counter by exactly one; reported directly, never through the helpers.
_st_p=$passes; _st_f=$fails
pass "SELFTEST pass helper" >/dev/null
fail "SELFTEST fail helper" >/dev/null
if [[ "$passes" -ne $((_st_p + 1)) || "$fails" -ne $((_st_f + 1)) ]]; then
  printf '\n[FATAL] instrument self-test: pass()/fail() did not each move their counter by one (passes %d->%d, fails %d->%d).\n' \
    "$_st_p" "$passes" "$_st_f" "$fails" >&2
  exit 1
fi
passes=$_st_p; fails=$_st_f

# Canonical copy of plugins/soleur/test/test-helpers.sh's guard (the fixture-dir-operand-assert
# suite pins every tracked copy byte-identical, so do not reformat it). Executed as a statement
# before a copy out of an override-supplied tree ($RK_DIR / $PARENT_DIR come from the environment
# in child runs) so the P1b relative-operand ratchet can see the operand is absolute.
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

WORK="$(mktemp -d -t csk.XXXXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 2; }
trap 'rm -rf "$WORK"' EXIT
assert_fixture_dir "$WORK"
git_fixture_env "$WORK" || { printf '[FATAL] git_fixture_env refused %s\n' "$WORK" >&2; exit 2; }

for f in "$WF" "$APPLY_WF" "$INFRA_VALIDATION_WF" "$PARENT_LOCK" "$TUNNEL_TF"; do
  cases=$((cases + 1))
  if [[ -f "$f" ]]; then pass "PRE.file-present: ${f#"$ROOT"/}"; else fail "PRE.file-present: missing $f"; fi
done
cases=$((cases + 1))
if [[ -d "$CSK_DIR" && -f "$CSK_DIR/.terraform.lock.hcl" ]]; then
  pass "PRE.root-present: root directory and its lock file exist"
else
  fail "PRE.root-present: $CSK_DIR or its .terraform.lock.hcl is missing"
fi
cases=$((cases + 1))
if command -v python3 >/dev/null 2>&1 && python3 -I -c 'import yaml' 2>/dev/null && command -v jq >/dev/null 2>&1 \
     && command -v ssh-keygen >/dev/null 2>&1; then
  pass "PRE.tools: python3 + PyYAML + jq + ssh-keygen available"
else
  fail "PRE.tools: python3 with PyYAML, jq and ssh-keygen are required — the arms below cannot run and must not read as green"
fi

fact() {  # <facts> <key> -> value of the first KEY=... line
  awk -v k="$2=" 'index($0, k) == 1 { print substr($0, length(k) + 1); exit }' <<<"$1"
}

# THE DECLARED SET (the anchor: a literal here, compared by identity to the files and to the allowlist).
WANT_ADDRS="cloudflare_zero_trust_access_policy.ci_ssh_service_token,cloudflare_zero_trust_access_service_token.ci_ssh,doppler_environment.ci_ssh_prd,doppler_project.ci_ssh,doppler_secret.ci_ssh_access_token_id,doppler_secret.ci_ssh_access_token_secret,doppler_secret.deploy_ssh_private_key,tls_private_key.ci_ssh"
WANT_ENV="web-platform-infra-apply"

# ── 1. THE ROOT (every file Terraform loads; comments stripped) ────────────────────
# ONE comment stripper, exec'd by every reader of the root's HCL (ROOT_FACTS and _backend_endpoint): two copies would
# drift on the next comment shape. It is a pre-filter, not a lexer: a `/*` or `#` inside a string literal is not
# modelled. The endpoint read that judges is the bucket-post refusal over the state init wrote (WF.bucket-post).
CSK_HCL_STRIP="$(cat <<'STRIP'
import re
def strip(text):
    # Full-line and trailing comments (#, //) outside strings; block comments /* */.
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    out = []
    for line in text.splitlines():
        res, q, i = "", False, 0
        while i < len(line):
            c = line[i]
            if c == '"' and (i == 0 or line[i - 1] != "\\"):
                q = not q
            if not q and (c == "#" or line.startswith("//", i)):
                break
            res += c; i += 1
        out.append(res)
    return "\n".join(out)
STRIP
)"
export CSK_HCL_STRIP
ROOT_FACTS="$(python3 -I - "$CSK_DIR" "$PARENT_LOCK" "$TUNNEL_TF" <<'PY' 2>&1
import glob, json, os, re, sys

d, parent_lock, tunnel_tf = sys.argv[1], sys.argv[2], sys.argv[3]

exec(os.environ["CSK_HCL_STRIP"])

tf = sorted(glob.glob(os.path.join(d, "*.tf")))
loaded_other = sorted(set(
    glob.glob(os.path.join(d, "*.tf.json")) + glob.glob(os.path.join(d, "terraform.tfvars"))
    + glob.glob(os.path.join(d, "terraform.tfvars.json")) + glob.glob(os.path.join(d, "*.auto.tfvars"))
    + glob.glob(os.path.join(d, "*.auto.tfvars.json"))
    + [p for p in tf if re.search(r"(^|_)override\.tf$", os.path.basename(p))]))
print("FILES=%d" % len(tf))
print("LOADED_OTHER=%s" % ",".join(os.path.basename(p) for p in loaded_other))
t = "\n".join(strip(open(p).read()) for p in tf)
raw_other = "\n".join(open(p, errors="replace").read() for p in loaded_other)

addrs = set("%s.%s" % m for m in re.findall(r'^\s*resource\s+"([a-z0-9_]+)"\s+"([a-z0-9_]+)"', t, re.M))
for p in loaded_other:
    if p.endswith(".tf.json"):
        try:
            doc = json.load(open(p))
        except ValueError:
            addrs.add("<unparseable:%s>" % os.path.basename(p)); continue
        rs = doc.get("resource") if isinstance(doc, dict) else None
        for r in (rs if isinstance(rs, list) else [rs]):
            if isinstance(r, dict):
                for ty, v in r.items():
                    for b in (v if isinstance(v, list) else [v]):
                        if isinstance(b, dict):
                            addrs.update("%s.%s" % (ty, nm) for nm in b)
print("ADDRS=%s" % ",".join(sorted(addrs)))

def bodies(text, header_re):
    out = []
    for m in re.finditer(header_re, text, re.M):
        i = text.index("{", m.start())
        depth = 0
        for j in range(i, len(text)):
            if text[j] == "{":
                depth += 1
            elif text[j] == "}":
                depth -= 1
                if depth == 0:
                    out.append(text[i + 1:j]); break
    return out

def block(text, header_re):
    b = bodies(text, header_re)
    return b[0] if b else None

def top_attrs(body):
    out, depth = {}, 0
    for line in (body or "").splitlines():
        s = line.strip()
        if depth == 0:
            m = re.match(r'^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.+)$', s)
            if m and not m.group(2).endswith("{"):
                out[m.group(1)] = m.group(2).strip()
        depth += line.count("{") - line.count("}")
    return out

def res(ty, nm):
    return block(t, r'^\s*resource\s+"%s"\s+"%s"\s*\{' % (ty, nm)) or ""

both = t + "\n" + raw_other
census = {
    "output": len(re.findall(r'^\s*output\s+"', t, re.M)) + len(re.findall(r'"output"\s*:', raw_other)),
    "nonsensitive": both.count("nonsensitive("),
    "local_file": both.count("local_file"),
    "local-exec": both.count("local-exec"),
    "provisioner": len(re.findall(r'\bprovisioner\b', both)),
    "terraform_remote_state": both.count("terraform_remote_state"),
    "doppler_service_token": both.count("doppler_service_token"),
    "github": len(re.findall(r'\bgithub_[a-z_]+|provider\s+"github"', both)),
    "hcloud": len(re.findall(r'\bhcloud', both)),
    "ignore_changes": both.count("ignore_changes"),
    # The one admitted data block (CTO V1) is subtracted by its exact header; any other adoption block still counts.
    "adopt": len(re.findall(r'^\s*(data|import|moved|removed|module|check)\b', t, re.M))
             - min(1, len(re.findall(r'^data "cloudflare_zero_trust_access_application" "ssh" \{$', t, re.M))),
    "prd_terraform": both.count("prd_terraform"),
}
print("CENSUS=%s" % ",".join("%s:%d" % kv for kv in sorted(census.items())))

backend = block(t, r'^\s*backend\s+"s3"\s*\{') or ""
ba = top_attrs(backend)
print("BACKEND=%s|%s|%d|%s|%d" % (ba.get("key", ""), ba.get("bucket", ""), len(re.findall(r'^\s*key\s*=', backend, re.M)),
                                  ba.get("use_lockfile", ""), len(re.findall(r'^\s*endpoints\s*=', backend, re.M))))

for addr in ["tls_private_key.ci_ssh", "doppler_project.ci_ssh", "doppler_environment.ci_ssh_prd",
             "doppler_secret.deploy_ssh_private_key", "doppler_secret.ci_ssh_access_token_id",
             "doppler_secret.ci_ssh_access_token_secret", "cloudflare_zero_trust_access_service_token.ci_ssh"]:
    ty, nm = addr.split(".")
    lc = block(res(ty, nm), r'^\s*lifecycle\s*\{') or ""
    print("PD_%s=%d" % (addr, 1 if top_attrs(lc).get("prevent_destroy") == "true" else 0))

print("ATTR_TLS=%s" % top_attrs(res("tls_private_key", "ci_ssh")).get("algorithm", ""))
print("ATTR_DPROJ=%s" % top_attrs(res("doppler_project", "ci_ssh")).get("name", ""))
a = top_attrs(res("doppler_environment", "ci_ssh_prd"))
print("ATTR_DENV=%s|%s" % (a.get("slug", ""), a.get("project", "")))
secrets = re.findall(r'^\s*resource\s+"doppler_secret"\s+"([a-z0-9_]+)"', t, re.M)
narrow = [nm for nm in secrets
          if top_attrs(res("doppler_secret", nm)).get("project") == "doppler_project.ci_ssh.name"
          and top_attrs(res("doppler_secret", nm)).get("config") == "doppler_environment.ci_ssh_prd.slug"
          and top_attrs(res("doppler_secret", nm)).get("visibility") == '"masked"']
print("DSEC_NARROW=%d|%d" % (len(secrets), len(narrow)))
def sec(nm):
    a = top_attrs(res("doppler_secret", nm))
    return "%s=%s" % (a.get("name", ""), a.get("value", ""))
print("DSEC=%s" % ",".join(sec(nm) for nm in ["deploy_ssh_private_key", "ci_ssh_access_token_id", "ci_ssh_access_token_secret"]))

tok = res("cloudflare_zero_trust_access_service_token", "ci_ssh")
a = top_attrs(tok)
lc = top_attrs(block(tok, r'^\s*lifecycle\s*\{') or "")
print("TOKEN=%s|%s|%s|%s|%s" % (a.get("account_id", ""), a.get("duration", ""), 1 if "min_days_for_renewal" in a else 0,
                                lc.get("create_before_destroy", ""), a.get("name", "")))

pol = res("cloudflare_zero_trust_access_policy", "ci_ssh_service_token")
a = top_attrs(pol)
inc = top_attrs(block(pol, r'^\s*include\s*\{') or "")
pres = bodies(block(pol, r'^\s*lifecycle\s*\{') or "", r'^\s*precondition\s*\{')
pre_cond = re.sub(r"\s+", " ", top_attrs(pres[0]).get("condition", "")) if len(pres) == 1 else ""
locs = {}
for lb in bodies(t, r'^\s*locals\s*\{'):
    locs.update(top_attrs(lb))
app = a.get("application_id", "")
m = re.fullmatch(r"local\.([a-z0-9_]+)", app)
app_val = locs.get(m.group(1), "") if m else ""
uuid = r'"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"'
print("POLICY=%s|%s|%s|%s|%s" % (a.get("zone_id", ""), a.get("decision", ""), a.get("precedence", ""),
                                 re.sub(r"\s+", "", inc.get("service_token", "")), 1 if a.get("account_id") else 0))
print("POLICY_APP=%d|%d|%d" % (1 if m else 0, 1 if re.fullmatch(uuid, app_val) else 0,
                               1 if m and pre_cond == "data.cloudflare_zero_trust_access_application.ssh.id == local.%s" % m.group(1) else 0))
ds = bodies(t, r'^\s*data\s+"cloudflare_zero_trust_access_application"\s+"ssh"\s*\{')
da = top_attrs(ds[0]) if ds else {}
print("DATA_SSH=%d|%s|%s|%d" % (len(ds), da.get("zone_id", ""), da.get("domain", ""), len(da)))
print("POLICY_APP_ID=%s" % app_val.strip('"'))
try:
    tt = strip(open(tunnel_tf).read())
except OSError:
    tt = ""
mapp = bodies(tt, r'^\s*resource\s+"cloudflare_zero_trust_access_application"\s+"ssh"\s*\{')
mlc = (block(mapp[0], r'^\s*lifecycle\s*\{') or "") if len(mapp) == 1 else ""
print("MAIN_APP_PD=%d|%d" % (len(mapp), 1 if top_attrs(mlc).get("prevent_destroy") == "true" else 0))

vars_ = re.findall(r'^\s*variable\s+"([a-z0-9_]+)"', t, re.M)
print("VARS=%s" % ",".join(sorted(vars_)))
ndef, sens = 0, []
for v in vars_:
    vb = top_attrs(block(t, r'^\s*variable\s+"%s"\s*\{' % v) or "")
    ndef += 1 if "default" in vb else 0
    if vb.get("sensitive") == "true": sens.append(v)
print("VAR_DEFAULTS=%d" % ndef)
print("VAR_SENSITIVE=%s" % ",".join(sorted(sens)))

def norm(s):
    return re.sub(r"\s+", " ", s or "").strip()
print("PROVIDERS=%s|%s|%d" % (norm(block(t, r'^\s*provider\s+"doppler"\s*\{')), norm(block(t, r'^\s*provider\s+"cloudflare"\s*\{')),
                              len(re.findall(r'^\s*provider\s+"', t, re.M))))

def lockv(path):
    try:
        s = open(path).read()
    except OSError:
        return {}
    return dict(re.findall(r'provider "registry\.terraform\.io/([^"]+)" \{\s*\n\s*version\s*=\s*"([^"]+)"', s))
ml = lockv(os.path.join(d, ".terraform.lock.hcl"))
pl = lockv(parent_lock)
rp = block(t, r'^\s*required_providers\s*\{') or ""
print("REQUIRED_SOURCES=%s" % ",".join(sorted(set(s.lower() for s in re.findall(r'source\s*=\s*"([^"]+)"', rp)))))
print("LOCK_NAMES=%s" % ",".join(sorted(ml)))
print("LOCK_PARENT_MISMATCH=%s" % ",".join(sorted(k for k in ml if pl.get(k) != ml[k])))
PY
)" || ROOT_FACTS="PROBE_FAILED=1"

cases=$((cases + 1))
if [[ "$(fact "$ROOT_FACTS" PROBE_FAILED)" == "1" || -z "$(fact "$ROOT_FACTS" FILES)" ]]; then
  fail "ROOT.probe: the HCL probe did not run" "$(printf '%s' "$ROOT_FACTS" | tail -3)"
else
  pass "ROOT.probe: the HCL probe ran"
fi

# CENSUS LOWER BOUND, reported directly (never via fail()): a census over zero files bans nothing (row M10). A probe that
# crashed stops here with its own FATAL, so the census FATAL never blames zero files for a probe error.
_files="$(fact "$ROOT_FACTS" FILES)"
if [[ "$(fact "$ROOT_FACTS" PROBE_FAILED)" == "1" ]]; then
  printf '\n[FATAL] root probe failed (python3 exited non-zero over %s): the census did not run (this is not a census over zero files).\n' "$CSK_DIR" >&2
  printf '%s\n' "$ROOT_FACTS" | tail -3 >&2
  exit 1
fi
if [[ "${_files:-0}" -lt 1 ]]; then
  printf '\n[FATAL] root census scanned %s .tf file(s) under %s — a census over nothing is vacuous.\n' "${_files:-0}" "$CSK_DIR" >&2
  exit 1
fi

cases=$((cases + 1))
if [[ -z "$(fact "$ROOT_FACTS" LOADED_OTHER)" ]]; then
  pass "ROOT.closed-world: Terraform loads only plain *.tf here (no *.tf.json, tfvars, auto.tfvars or override file)"
else
  fail "ROOT.closed-world: files Terraform auto-loads beyond plain *.tf exist" "$(fact "$ROOT_FACTS" LOADED_OTHER)"
fi

cases=$((cases + 1))
if [[ "$(fact "$ROOT_FACTS" ADDRS)" == "$WANT_ADDRS" ]]; then
  pass "ROOT.address-set: exactly the eight declared addresses, by identity (*.tf and *.tf.json)"
else
  fail "ROOT.address-set: declared addresses differ from the eight" "got: $(fact "$ROOT_FACTS" ADDRS)"
fi

cases=$((cases + 1))
_want_census="adopt:0,doppler_service_token:0,github:0,hcloud:0,ignore_changes:0,local-exec:0,local_file:0,nonsensitive:0,output:0,prd_terraform:0,provisioner:0,terraform_remote_state:0"
if [[ "$(fact "$ROOT_FACTS" CENSUS)" == "$_want_census" ]]; then
  pass "ROOT.census: no output/nonsensitive(/local_file/local-exec/provisioner/remote state/service token/github/hcloud/ignore_changes/prd_terraform, and no adoption block beyond the one ssh-application data source, across every loaded file"
else
  fail "ROOT.census: a banned construct appears" "got: $(fact "$ROOT_FACTS" CENSUS)"
fi

cases=$((cases + 1))
if [[ "$(fact "$ROOT_FACTS" BACKEND)" == '"web-platform/ci-ssh-key-root/terraform.tfstate"||1|false|1' ]]; then
  pass "ROOT.backend: one key web-platform/ci-ssh-key-root/terraform.tfstate, no bucket literal (partial), use_lockfile = false, one endpoints line"
else
  fail "ROOT.backend: backend drifted (key|bucket|key-count|use_lockfile|endpoints)" "$(fact "$ROOT_FACTS" BACKEND)"
fi

# (CTO ruling 2026-12-14, S1 amended) The endpoint host picks the Cloudflare account, and this root shares
# git-data-root-key's privileged bucket and GIT_DATA_ROOT_STATE_AWS_* pair, so its host must be the same one. Both
# values are read from the files at run time, comment-stripped by the shared CSK_HCL_STRIP. The root may carry exactly
# ONE `endpoints` token and ONE backend block, and the token must sit in it: a decoy in a locals block, a stray brace
# in a comment or a commented-out backend all go red (M31, M32). A pre-filter: the bucket-post step refuses at run time
# any endpoint init really used but the committed literal (WF.bucket-post), which WF.endpoint-pin ties to main.tf.
_backend_endpoint() {  # <.tf file>... -> the one literal https endpoints.s3 value of their backend "s3" block, or nothing
  python3 -I - "$@" <<'PY' 2>/dev/null
import os, re, sys
exec(os.environ["CSK_HCL_STRIP"])
t = "\n".join(strip(open(f, encoding="utf-8").read()) for f in sys.argv[1:])
if len(re.findall(r"\bendpoints\b", t)) != 1 or len(re.findall(r"\bbackend\s", t)) != 1:
    sys.exit(1)
m = re.search(r'^\s*backend\s+"s3"\s*\{', t, re.M)
if not m:
    sys.exit(1)
depth, i, j = 0, m.end() - 1, None
for k in range(i, len(t)):
    depth += {"{": 1, "}": -1}.get(t[k], 0)
    if depth == 0:
        j = k
        break
if j is None:
    sys.exit(1)
vals = re.findall(r'^\s*endpoints\s*=\s*\{\s*s3\s*=\s*"(https://[^"\s]+)"\s*\}\s*$', t[i:j], re.M)
if len(vals) != 1:
    sys.exit(1)
print(vals[0])
PY
}
cases=$((cases + 1))
_ep_csk="$(_backend_endpoint "$CSK_DIR"/*.tf)"
_ep_gd="$(_backend_endpoint "$DIR"/git-data-root-key/*.tf)"
if [[ -n "$_ep_csk" && -n "$_ep_gd" && "$_ep_csk" == "$_ep_gd" ]]; then
  pass "ROOT.endpoint: the backend's one literal https endpoint equals git-data-root-key's (same account, bucket and key pair)"
else
  fail "ROOT.endpoint: the backend endpoint is missing, not a literal https value, or differs from git-data-root-key's" \
    "ci-ssh-key-root=${_ep_csk:-<none>} git-data-root-key=${_ep_gd:-<none>}"
fi

for _a in tls_private_key.ci_ssh doppler_project.ci_ssh doppler_environment.ci_ssh_prd doppler_secret.deploy_ssh_private_key \
          doppler_secret.ci_ssh_access_token_id doppler_secret.ci_ssh_access_token_secret \
          cloudflare_zero_trust_access_service_token.ci_ssh; do
  cases=$((cases + 1))
  if [[ "$(fact "$ROOT_FACTS" "PD_${_a}")" == "0" ]]; then
    pass "ROOT.prevent-destroy.${_a}: prevent_destroy removed for Track B decommission PR A"
  else
    fail "ROOT.prevent-destroy.${_a}: prevent_destroy = true still present (blocks Track B teardown)"
  fi
done

cases=$((cases + 1))
if [[ "$(fact "$ROOT_FACTS" ATTR_TLS)" == '"ED25519"' && "$(fact "$ROOT_FACTS" ATTR_DPROJ)" == '"soleur-ci-ssh"' \
      && "$(fact "$ROOT_FACTS" ATTR_DENV)" == '"prd"|doppler_project.ci_ssh.name' \
      && "$(fact "$ROOT_FACTS" DSEC_NARROW)" == "3|3" ]]; then
  pass "ROOT.narrow-project: ED25519 key; project soleur-ci-ssh, environment prd in it; all three doppler_secret write project doppler_project.ci_ssh.name, config doppler_environment.ci_ssh_prd.slug, masked"
else
  fail "ROOT.narrow-project: a secret or the environment escapes the narrow project (tls|project|env|secrets/narrow)" \
    "$(fact "$ROOT_FACTS" ATTR_TLS)|$(fact "$ROOT_FACTS" ATTR_DPROJ)|$(fact "$ROOT_FACTS" ATTR_DENV)|$(fact "$ROOT_FACTS" DSEC_NARROW)"
fi

cases=$((cases + 1))
_want_dsec='"DEPLOY_SSH_PRIVATE_KEY"=tls_private_key.ci_ssh.private_key_openssh,"CI_SSH_ACCESS_TOKEN_ID"=cloudflare_zero_trust_access_service_token.ci_ssh.client_id,"CI_SSH_ACCESS_TOKEN_SECRET"=cloudflare_zero_trust_access_service_token.ci_ssh.client_secret'
if [[ "$(fact "$ROOT_FACTS" DSEC)" == "$_want_dsec" ]]; then
  pass "ROOT.token-secrets: the Doppler copies hold the private key, the Access client_id (not the token UUID .id) and client_secret"
else
  fail "ROOT.token-secrets: a Doppler copy is wired to the wrong value (the bridge sends client_id as the Access client id)" "$(fact "$ROOT_FACTS" DSEC)"
fi

cases=$((cases + 1))
_tok="$(fact "$ROOT_FACTS" TOKEN)"
IFS='|' read -r _t_acct _t_dur _t_min _t_cbd _t_name <<<"$_tok"
if [[ "$_t_acct" == "var.cf_account_id" && "$_t_dur" == '"8760h"' && "$_t_min" == "0" && "$_t_cbd" == "true" \
      && "$_t_name" =~ ^\"[a-z0-9-]+\"$ && "$_t_name" != '"github-actions-ci-ssh"' ]]; then
  pass "ROOT.token: account var.cf_account_id, duration 8760h, no min_days_for_renewal, create_before_destroy, a name distinct from the main root's github-actions-ci-ssh"
else
  fail "ROOT.token: the Access service token drifted (account|duration|min_days|cbd|name)" "$_tok"
fi

cases=$((cases + 1))
if [[ "$(fact "$ROOT_FACTS" POLICY)" == 'var.cf_zone_id|"non_identity"|2|[cloudflare_zero_trust_access_service_token.ci_ssh.id]|0' ]]; then
  pass "ROOT.policy-own-token: zone-scoped (var.cf_zone_id) non_identity policy, precedence 2, including this root's own token by reference"
else
  fail "ROOT.policy-own-token: the policy does not include this root's own token by reference, or drifted (zone|decision|precedence|include|account)" \
    "$(fact "$ROOT_FACTS" POLICY)"
fi

cases=$((cases + 1))
if [[ "$(fact "$ROOT_FACTS" POLICY_APP)" == "1|1|1" && "$(fact "$ROOT_FACTS" DATA_SSH)" == '1|var.cf_zone_id|"ssh.soleur.ai"|2' ]]; then
  pass "ROOT.policy-app: application_id is a local holding a UUID literal ($(fact "$ROOT_FACTS" POLICY_APP_ID)); the one precondition is exactly data.cloudflare_zero_trust_access_application.ssh.id == that local; the data source reads zone var.cf_zone_id, domain ssh.soleur.ai"
else
  fail "ROOT.policy-app: the ssh application id must be a committed UUID literal that the precondition compares to the live application's .id (local|uuid|precondition / data count|zone|domain|attrs)" \
    "$(fact "$ROOT_FACTS" POLICY_APP) / $(fact "$ROOT_FACTS" DATA_SSH)"
fi

cases=$((cases + 1))
if [[ "$(fact "$ROOT_FACTS" MAIN_APP_PD)" == "1|1" ]]; then
  pass "ROOT.main-app-prevent-destroy: tunnel.tf's cloudflare_zero_trust_access_application.ssh (the application this root's policy targets) carries prevent_destroy = true"
else
  fail "ROOT.main-app-prevent-destroy: the main root's ssh application lost prevent_destroy (a replace would delete this root's policy with it) (apps|pd)" "$(fact "$ROOT_FACTS" MAIN_APP_PD)"
fi

cases=$((cases + 1))
if [[ "$(fact "$ROOT_FACTS" VARS)" == "cf_account_id,cf_api_token,cf_zone_id,doppler_token_tf" \
      && "$(fact "$ROOT_FACTS" VAR_DEFAULTS)" == "0" && "$(fact "$ROOT_FACTS" VAR_SENSITIVE)" == "cf_api_token,doppler_token_tf" ]]; then
  pass "ROOT.variables: exactly cf_account_id, cf_api_token, cf_zone_id, doppler_token_tf; no defaults; the two tokens sensitive"
else
  fail "ROOT.variables: variable set drifted (vars|defaults|sensitive)" \
    "$(fact "$ROOT_FACTS" VARS)|$(fact "$ROOT_FACTS" VAR_DEFAULTS)|$(fact "$ROOT_FACTS" VAR_SENSITIVE)"
fi

cases=$((cases + 1))
if [[ "$(fact "$ROOT_FACTS" PROVIDERS)" == "doppler_token = var.doppler_token_tf|api_token = var.cf_api_token|2" ]]; then
  pass "ROOT.providers: exactly two provider blocks, doppler on var.doppler_token_tf and cloudflare on var.cf_api_token"
else
  fail "ROOT.providers: provider blocks drifted" "$(fact "$ROOT_FACTS" PROVIDERS)"
fi

cases=$((cases + 1))
_lock_names="$(fact "$ROOT_FACTS" LOCK_NAMES)"
if [[ "$_lock_names" == "cloudflare/cloudflare,dopplerhq/doppler,hashicorp/tls" && "$_lock_names" == "$(fact "$ROOT_FACTS" REQUIRED_SOURCES)" \
      && -z "$(fact "$ROOT_FACTS" LOCK_PARENT_MISMATCH)" ]]; then
  pass "ROOT.lock: the lock pins exactly cloudflare, doppler and tls, each at the main root lock's version"
else
  fail "ROOT.lock: locked providers drifted from required_providers or from the main root's lock" \
    "lock=${_lock_names} required=$(fact "$ROOT_FACTS" REQUIRED_SOURCES) parent-mismatch=$(fact "$ROOT_FACTS" LOCK_PARENT_MISMATCH)"
fi

# ── 2. THE WORKFLOW (PyYAML; `on:` read as wf.get(True) or wf.get("on")) ───────────
WF_FACTS="$(python3 -I - "$WF" "$APPLY_WF" "$INFRA_VALIDATION_WF" "$WORK" <<'PY' 2>&1
import fnmatch, json, os, re, sys, yaml

wf_path, apply_path, iv_path, work = sys.argv[1:5]
raw = open(wf_path).read()
wf = yaml.safe_load(raw)
on = wf.get(True) or wf.get("on") or {}
if isinstance(on, str):
    on = {on: None}
print("ON=%s" % ",".join(sorted(on.keys())))
print("INPUTS=%s" % ",".join(sorted((((on.get("workflow_dispatch") or {}).get("inputs")) or {}).keys())))
print("PERMS=%s" % json.dumps(wf.get("permissions"), sort_keys=True))
jobs = wf.get("jobs") or {}
print("JOBS=%s" % ",".join(sorted(jobs.keys())))
wenv = wf.get("env") or {}
apply = jobs.get("apply") or {}
conc = apply.get("concurrency") or {}
print("APPLY_GATE=%s|%s|%s|%d" % (apply.get("environment", ""), apply.get("timeout-minutes", ""),
      conc.get("group", "") if isinstance(conc, dict) else "",
      1 if isinstance(conc, dict) and conc.get("cancel-in-progress", None) is False else 0))
print("JOB_PERMS_OK=%d" % (1 if all((j.get("permissions") in (None, {"contents": "read"})) for j in jobs.values()) else 0))
print("WF_ENV_DIR=%s" % wenv.get("CI_SSH_KEY_DIR", ""))

steps = apply.get("steps") or []
def resolve(v):
    v = str(v)
    m = re.fullmatch(r"\$\{\{\s*env\.([A-Z_]+)\s*\}\}", v)
    return str(wenv.get(m.group(1), "")) if m else v
st = [s for s in steps if str(s.get("uses", "")).startswith("hashicorp/setup-terraform@")]
w = (st[0].get("with") or {}) if len(st) == 1 else {}
print("SETUP_TF=%d|%s|%d" % (len(st), resolve(w.get("terraform_version", "")), 1 if w.get("terraform_wrapper", None) is False else 0))

code_lines = [l for l in raw.splitlines() if not re.match(r"^\s*#", l)]
code = "\n".join(code_lines)
uses = [l for l in code_lines if re.match(r"^\s*(-\s+)?uses:\s*", l)]
remote = [l for l in uses if not re.search(r"uses:\s*\./", l)]
pinned = [l for l in remote if re.search(r"uses:\s*[^@\s]+@[0-9a-f]{40} # v", l)]
print("PINS=%d|%d" % (len(remote), len(pinned)))

runs = [str(s.get("run", "")) for j in jobs.values() for s in (j.get("steps") or [])]
def code_of(run):
    return "\n".join(l for l in str(run).splitlines() if not re.match(r"^\s*#", l))
destroy_re = re.compile(r"(?<![\w-])-destroy\b")
destroy_in_plan = sum(len(destroy_re.findall(code_of(s.get("run", "")))) for s in steps if s.get("name") == "Terraform plan")
destroy_outside_plan = sum(len(destroy_re.findall(code_of(s.get("run", ""))))
                           for j in jobs.values() for s in (j.get("steps") or [])
                           if s.get("name") != "Terraform plan")
bans = {
    "upload-artifact": code.count("upload-artifact"),
    "terraform_output": len(re.findall(r"\bterraform output\b", code)),
    "TF_LOG": code.count("TF_LOG"),
    "run_inputs_interp": sum(r.count("${{ inputs.") for r in runs),
    "replace_flag": len(re.findall(r"(?<![\w-])-replace\b", code)),
    "chdir": code.count("-chdir"),
    "JUMP_GATE_CHDIR": code.count("JUMP_GATE_CHDIR"),
    "defaults": (1 if "defaults" in wf else 0) + sum(1 for j in jobs.values() if "defaults" in j),
    # No state surgery, adoption or bare destroy from this workflow: any of these is a reviewed operator action, never a step.
    # Any spelling of the command word: bare, quoted ("terraform", 'terraform') or escaped (\terraform), global flags
    # (-chdir=, -no-color) before the subcommand included.
    "tf_state_cmds": len(re.findall(r"(?<![\w./-])[\"'\\]?terraform[\"']?\s+(?:-\S+\s+)*(state|import|destroy|taint|untaint|force-unlock)\b", code)),
    # -destroy is admitted ONLY on the mode-gated plan_flags=(-destroy) inside "Terraform plan" (never elsewhere).
    "destroy_flag": destroy_outside_plan,
}
print("BANS=%s" % ",".join("%s:%d" % kv for kv in sorted(bans.items())))
print("DESTROY_IN_PLAN=%d" % destroy_in_plan)

val = next((s for s in steps if s.get("id") == "validate"), None)
print("VALIDATE_FIRST=%d" % (1 if steps and steps[0] is val else 0))
print("CONFIRM_ENV=%d" % (1 if ((val or {}).get("env") or {}) == {"CONFIRM_RAW": "${{ inputs.confirm }}"}
                            and '"APPLY-CI-SSH-KEY-ROOT"' in str((val or {}).get("run", ""))
                            and '"TEARDOWN-CI-SSH-KEY-ROOT"' in str((val or {}).get("run", "")) else 0))
cr = next((s for s in steps if s.get("id") == "creds"), None)
print("LOADER=%d" % (1 if cr and cr.get("uses") == "./.github/actions/infra-credentials" and (cr.get("with") or {}) == {
    "doppler-token-infra-privileged": "${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}",
    "doppler-token-legacy": "${{ secrets.DOPPLER_TOKEN }}",
    "git-data-root-state-migrated": "${{ vars.GIT_DATA_ROOT_STATE_MIGRATED }}",
    "doppler-token-tf": True} else 0))

def idx(pred):
    return [i for i, s in enumerate(steps) if pred(s)]
def sid(x):
    return idx(lambda s: s.get("id") == x)
# A step runs Terraform when terraform is a command word in it, or it sources a library that runs it
# (apply-refusals.sh: workspace show; jump-holder-gate.sh and bastion-host-replace-gate.sh: show).
TFCMD = re.compile(r"(?<![\w./-])terraform\s+[a-z]|/tests/scripts/lib/(apply-refusals|jump-holder-gate|bastion-host-replace-gate)\.sh")
tfsteps = idx(lambda s: TFCMD.search(str(s.get("run", ""))))
wd_ok = [i for i in tfsteps if steps[i].get("working-directory") == "${{ env.CI_SSH_KEY_DIR }}"]
print("PER_STEP_WD=%d|%d|%s" % (len(tfsteps), len(wd_ok), resolve("${{ env.CI_SSH_KEY_DIR }}")))

init = idx(lambda s: re.search(r"\bterraform init\b", str(s.get("run", ""))))
initrun = str(steps[init[0]].get("run", "")) if len(init) == 1 else ""
il = [l.strip() for l in initrun.splitlines() if not l.strip().startswith("#")]
src = [i for i, l in enumerate(il) if l == 'source "${GITHUB_WORKSPACE}/tests/scripts/lib/apply-refusals.sh"']
ti = [i for i, l in enumerate(il) if re.match(r"terraform init\b", l)]
print("INIT=%d|%d|%d|%d" % (len(init), 1 if src and ti and src[0] < ti[0] else 0,
      # Whole-line equality on the ONE init line: an extra -backend-config (a file or an inline endpoint) or a `\`
      # continuation onto a second line no longer matches (M33).
      1 if len(ti) == 1 and il[ti[0]] == 'terraform init -input=false -lockfile=readonly -backend-config="bucket=${STATE_BUCKET}"' else 0,
      1 if len(init) == 1 and (steps[init[0]].get("env") or {}).get("STATE_BUCKET") == "${{ steps.creds.outputs.git-data-root-state-bucket }}" else 0))
ap = idx(lambda s: re.search(r"\bterraform apply\b", str(s.get("run", ""))))
aprun = str(steps[ap[0]].get("run", "")) if len(ap) == 1 else ""
print("APPLY_REFUSAL=%d" % (1 if 'source "${GITHUB_WORKSPACE}/tests/scripts/lib/apply-refusals.sh"' in aprun else 0))

pre, post = sid("bucket-pre"), sid("bucket-post")
# The run-time endpoint refusal's literal: exactly one `want_endpoint="<https literal>"` line in bucket-post, read from
# the comment-free lines; compared in bash to main.tf's endpoint (WF.endpoint-pin).
pr = str(steps[post[0]].get("run", "")) if len(post) == 1 else ""
we = [m.group(1) for l in pr.splitlines() for m in [re.fullmatch(r'\s*want_endpoint="(https://[^"\s]+)"\s*', l)] if m]
wa = [l for l in pr.splitlines() if re.search(r"\bwant_endpoint=", l) and not l.strip().startswith("#")]
print("ENDPOINT_PIN=%d|%d|%s" % (len(we), len(wa), we[0] if len(we) == 1 else ""))
print("BUCKET_ORDER=%d" % (1 if len(pre) == 1 and len(post) == 1 and len(init) == 1 and pre[0] < init[0] < post[0]
                           and (steps[pre[0]].get("env") or {}).get("STATE_BUCKET") == "${{ steps.creds.outputs.git-data-root-state-bucket }}"
                           and steps[post[0]].get("working-directory") == "${{ env.CI_SSH_KEY_DIR }}" else 0))

plan_out = [r for r in runs if re.search(r"terraform plan\b[^\n]*-out \"\$RUNNER_TEMP/tfplan\"", r)]
applyr = [r for r in runs if re.search(r"terraform apply -input=false \"\$RUNNER_TEMP/tfplan\"", r)]
print("PLAN_APPLY_SAVED=%d|%d" % (len(plan_out), len(applyr)))

reads = sorted(re.findall(r"doppler secrets get ([A-Z_]+) -p soleur -c prd_terraform --plain", code))
print("DOPPLER_READS=%s" % ",".join(reads))
print("DOPPLER_BULK=%d" % (len(re.findall(r"doppler run\b", code)) + code.count("--name-transformer")))
tv = sid("tfvars")
tvrun = str(steps[tv[0]].get("run", "")) if len(tv) == 1 else ""
print("TFVARS_READS=%s" % ",".join(sorted(re.findall(r"doppler secrets get ([A-Z_]+)", tvrun))))

al, gt = sid("allowlist"), sid("gate")
if len(al) == 1:
    body = str(steps[al[0]].get("run", ""))
    open(os.path.join(work, "allowlist.sh"), "w").write(body)
    m = re.search(r"def create_addrs:\s*\[(.*?)\];", body, re.S)
    print("CREATE_SET=%s" % (",".join(sorted(re.findall(r'"([^"]+)"', m.group(1)))) if m else ""))
    body_code = "\n".join("" if re.match(r"^\s*#", l) else l for l in body.splitlines())
    print("ALLOW_VERDICTS=%s" % ",".join(sorted(set(re.findall(r"verdict=([a-z_]+)", body_code)))))
    # One definition each: a second (shadowing) def create_addrs / declared / allowed would escape the parity check.
    print("ALLOW_DEFS=%d|%d|%d" % (len(re.findall(r"\bdef create_addrs\b", body_code)), len(re.findall(r"\bdef declared\(", body_code)),
                                   len(re.findall(r"\bdef allowed\b", body_code))))
    a0 = al[0]
    # Exactly the gate between the allowlist and the apply: any other step (a re-plan into $RUNNER_TEMP/tfplan) would
    # replace the graded bytes after the allowlist read them.
    gate = (len(ap) == 1 and len(gt) == 1 and a0 < gt[0] < ap[0]
            and [s.get("id") for s in steps[a0 + 1:ap[0]]] == ["gate"]
            and all("if" not in steps[i] and "continue-on-error" not in steps[i] for i in range(a0, ap[0] + 1))
            and "continue-on-error" not in apply)
    print("ALLOWLIST_GATE=%d" % (1 if gate else 0))
if len(gt) == 1:
    g = str(steps[gt[0]].get("run", ""))
    # The account id was refused-if-empty, refused-if-multi-line and masked by the tfvars step: the gate masks only the
    # tunnel id, after refusing it empty or multi-line.
    print("GATE_TUNNEL=%d" % (1 if re.search(r"doppler secrets get CF_TUNNEL_ID -p soleur -c prd_terraform --plain 2>/dev/null\)", g)
                              and "export TUNNEL_ID TUNNEL_ACCOUNT_ID" in g
                              and "TUNNEL_ACCOUNT_ID=\"${TF_VAR_cf_account_id:-}\"" in g
                              and """if [[ -z "$TUNNEL_ID" || "$TUNNEL_ID" == *$'\\n'* ]]; then""" in g
                              and g.count("::add-mask::") == 1 and "printf '::add-mask::%s\\n' \"$TUNNEL_ID\"" in g
                              and re.search(r"""if \[\[ -z "\$TUNNEL_ID" \|\| "\$TUNNEL_ID" == \*\$'\\n'\* \]\]; then\n(?:[ \t]*(?!fi\b)[^\n]*\n)*?[ \t]*exit 1\n[ \t]*fi\n""", g)
                              else 0))
for x in ("validate", "bucket-pre", "bucket-post", "teardown-preconditions", "tfvars", "publish", "verify-teardown"):
    s = sid(x)
    if len(s) == 1:
        open(os.path.join(work, x + ".sh"), "w").write(str(steps[s[0]].get("run", "")))
ex = idx(lambda s: s.get("name") == "Extract R2 backend credentials")
if len(ex) == 1:
    open(os.path.join(work, "extract.sh"), "w").write(str(steps[ex[0]].get("run", "")))
pl = idx(lambda s: s.get("name") == "Terraform plan")
if len(pl) == 1:
    open(os.path.join(work, "plan.sh"), "w").write(str(steps[pl[0]].get("run", "")))
# FAIL-LOUD: every refusal step (and the init + plan) runs unconditionally, cannot be
# continued past, and runs under the default bash shell (-e). Each must exist exactly once.
loud = {x: sid(x) for x in ("validate", "bucket-pre", "bucket-post", "tfvars", "allowlist", "gate")}
loud["extract"] = ex
loud["init"] = init
loud["plan"] = pl
loud_bad = sorted(k for k, v in loud.items()
                  if len(v) != 1 or "if" in steps[v[0]] or "continue-on-error" in steps[v[0]]
                  or steps[v[0]].get("shell", "bash") != "bash")
print("FAIL_LOUD=%d|%s" % (len(loud), ",".join(loud_bad)))
want_mode_env = {"MODE": "${{ steps.validate.outputs.mode }}", "TEARDOWN_PRECONDITIONS_OK": "${{ steps.teardown-preconditions.outputs.ok }}"}
print("PLAN_ENV=%d" % (1 if len(pl) == 1 and (steps[pl[0]].get("env") or {}) == want_mode_env
                       and steps[pl[0]].get("working-directory") == "${{ env.CI_SSH_KEY_DIR }}" else 0))
print("ALLOW_ENV=%d" % (1 if len(al) == 1 and (steps[al[0]].get("env") or {}) == want_mode_env else 0))
tp = sid("teardown-preconditions")
print("TP_STEP=%d" % (1 if len(tp) == 1 and len(post) == 1 and len(pl) == 1 and post[0] < tp[0] < pl[0]
                      and str(steps[tp[0]].get("if", "")).strip() == "steps.validate.outputs.mode == 'teardown'"
                      and "continue-on-error" not in steps[tp[0]]
                      and steps[tp[0]].get("shell", "bash") == "bash" else 0))
vt = sid("verify-teardown")
print("VT_STEP=%d" % (1 if len(vt) == 1 and len(ap) == 1 and vt[0] > ap[0]
                      and str(steps[vt[0]].get("if", "")).strip() == "steps.validate.outputs.mode == 'teardown'"
                      and "continue-on-error" not in steps[vt[0]]
                      and steps[vt[0]].get("shell", "bash") == "bash"
                      and (steps[vt[0]].get("env") or {}) == {"CHANGES": "${{ steps.allowlist.outputs.changes }}"}
                      and steps[vt[0]].get("working-directory") == "${{ env.CI_SSH_KEY_DIR }}" else 0))
# CLOSED STEP SET: the apply job's steps (id|name|action, in order) are exactly this reviewed list. Any step added,
# removed, renamed or reordered reds here, whatever it runs and however it is spelled.
WANT_STEPS = [
    "validate|Validate dispatch inputs|",
    "|actions/checkout|",
    "|hashicorp/setup-terraform|",
    "creds|Load infra credentials (tiered)|./.github/actions/infra-credentials",
    "|Extract R2 backend credentials|",
    "bucket-pre|Refuse any bucket but the privileged one (before init)|",
    "|Terraform init (readonly lock, privileged bucket)|",
    "bucket-post|Refuse any bucket but the privileged one (after init)|",
    "teardown-preconditions|Check teardown preconditions (0 Doppler service tokens, 0 repo callers)|",
    "tfvars|Read Terraform inputs (three named values)|",
    "|Terraform plan|",
    "allowlist|Refuse any plan outside the mode allowlist (allowlist)|",
    "gate|CI key rotation gate (C2)|",
    "|Terraform apply (saved plan, gated)|",
    "publish|Publish the CI public key (two marker lines)|",
    "verify-teardown|Verify empty state after teardown|",
    "|Shred the saved plan and the gate's binding records|",
]
def stepkey(x):
    u = str(x.get("uses", "")).split("@")[0]
    if u and not u.startswith("./"):
        return "|%s|" % u
    return "%s|%s|%s" % (x.get("id", ""), x.get("name", ""), u)
got_steps = [stepkey(x) for x in steps]
import itertools
print("STEPSET=%d|%s" % (1 if got_steps == WANT_STEPS else 0,
                         ";".join("%d:%s" % (i, g) for i, (g, w) in
                                  enumerate(itertools.zip_longest(got_steps, WANT_STEPS, fillvalue="<none>")) if g != w)[:300]))
# THE GATE BODY, comment-stripped and line-trimmed, is exactly this reviewed list: nothing may run between reading the
# tunnel id and grading the saved plan (a re-plan here would replace the graded bytes).
WANT_GATE = [
    "set -euo pipefail",
    "TUNNEL_ID=\"$(doppler secrets get CF_TUNNEL_ID -p soleur -c prd_terraform --plain 2>/dev/null)\" || { echo \"::error::CF_TUNNEL_ID could not be read from prd_terraform; the gate cannot read the live jump holder. This apply has not run.\"; exit 1; }",
    "TUNNEL_ACCOUNT_ID=\"${TF_VAR_cf_account_id:-}\"",
    "if [[ -z \"$TUNNEL_ID\" || \"$TUNNEL_ID\" == *$'\\n'* ]]; then",
    "echo \"::error::the tunnel id is empty or multi-line; the gate cannot read the live jump holder. This apply has not run.\"",
    "exit 1",
    "fi",
    "printf '::add-mask::%s\\n' \"$TUNNEL_ID\"",
    "export TUNNEL_ID TUNNEL_ACCOUNT_ID",
    "source \"${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh\"",
    "ci_key_rotation_gate \"$RUNNER_TEMP/tfplan\" || exit 1",
]
gbody = [l.strip() for l in str(steps[gt[0]].get("run", "")).splitlines()] if len(gt) == 1 else []
gbody = [l for l in gbody if l and not l.startswith("#")]
print("GATE_BODY=%d|%s" % (1 if gbody == WANT_GATE else 0,
                           ";".join(l for l in gbody if l not in WANT_GATE)[:300]))
# ONE PLAN: across every run body of every job, exactly one terraform plan invocation in any spelling, and it is in
# the step named "Terraform plan".
TFPLAN = re.compile(r"(?<![\w./-])[\"'\\]?terraform[\"']?\s+(?:-\S+\s+)*plan\b")
plan_sites = [(str(x.get("name", "")), len(TFPLAN.findall(code_of(x.get("run", "")))))
              for j in jobs.values() for x in (j.get("steps") or [])]
plan_sites = [(n, c) for n, c in plan_sites if c]
print("PLAN_ONCE=%d|%s" % (1 if plan_sites == [("Terraform plan", 1)] else 0, plan_sites))
# NO OTHER WRITER of the saved plan: -out, mv/cp/install/ln/tee/dd, or a redirection onto $RUNNER_TEMP/tfplan (quotes and
# braces in any spelling) only in "Terraform plan" (shred/rm in the shred step are removals, and that step is exempt).
TP = r"\$\{?RUNNER_TEMP\}?/tfplan\b"
TPW = re.compile(r"-out[= ]+%s|\b(?:mv|cp|install|ln|tee|dd|rsync)\b[^\n]*%s|>>?\s*%s|of=%s" % (TP, TP, TP, TP))
tp_writers = sorted(set(str(x.get("name", "")) for j in jobs.values() for x in (j.get("steps") or [])
                        if TPW.search(code_of(x.get("run", "")).replace('"', "").replace("'", ""))))
print("TFPLAN_WRITERS=%s" % ",".join(tp_writers))
pb = sid("publish")
print("PUBLISH_ENV=%d" % (1 if len(pb) == 1 and len(ap) == 1 and pb[0] > ap[0]
                          and (steps[pb[0]].get("env") or {}) == {"CHANGES": "${{ steps.allowlist.outputs.changes }}"}
                          and steps[pb[0]].get("working-directory") == "${{ env.CI_SSH_KEY_DIR }}" else 0))
print("PUB_STEP=%d" % (1 if len(pb) == 1 and str(steps[pb[0]].get("if", "")).strip() == "steps.validate.outputs.mode == 'apply'"
                       and "continue-on-error" not in steps[pb[0]]
                       and steps[pb[0]].get("shell", "bash") == "bash" else 0))

shred = [s for s in steps if str(s.get("if", "")).strip() == "always()" and "shred" in code_of(s.get("run", ""))
         and "$RUNNER_TEMP/tfplan" in code_of(s.get("run", "")) and "$RUNNER_TEMP/jump-gate-bind" in code_of(s.get("run", ""))
         and '"$RUNNER_TEMP"/csk-tokens.*' in code_of(s.get("run", ""))
         and '"$RUNNER_TEMP"/csk-callers.*' in code_of(s.get("run", ""))]
always_steps = [s for s in steps if "always()" in str(s.get("if", ""))]
print("SHRED=%d|%d" % (len(shred), len(always_steps)))

notify = jobs.get("notify-ci-ssh-key-root-apply") or {}
needs = notify.get("needs") or []
needs = [needs] if isinstance(needs, str) else needs
nsteps = notify.get("steps") or []
mail = [s for s in nsteps if s.get("uses") == "./.github/actions/notify-ops-email"
        and (s.get("with") or {}).get("resend-api-key") == "${{ secrets.RESEND_API_KEY }}"]
mail_ok = len(mail) == 1 and all(("if" not in m or str(m.get("if")).strip() == "always()") and "continue-on-error" not in m for m in mail)
body = str(((mail[0].get("with") or {}).get("body")) if mail else "")
body_norm = re.sub(r"\s+", " ", body)
print("NOTIFY=%d|%d|%d|%d|%d|%d" % (1 if notify else 0, 1 if "apply" in needs else 0,
      1 if str(notify.get("if", "")).strip() == "always() && needs.apply.result != 'success'" else 0,
      1 if "environment" not in notify else 0, 1 if mail_ok else 0,
      1 if ("not successful (failed, cancelled or rejected); a partial apply is possible; read the refusal verdict, then re-dispatch" in body_norm
            and "soleur-ssh-bridge/prd" in body_norm
            and "infra-credential-tiers-8209.md" in body_norm
            and "until M3" not in body_norm) else 0))

aw = yaml.safe_load(open(apply_path))
aon = aw.get(True) or aw.get("on") or {}
paths = [str(p) for p in (((aon.get("push") or {}).get("paths")) or [])]
def routes(path):
    hit = False
    for p in paths:
        neg = p.startswith("!")
        if fnmatch.fnmatch(path, p[1:] if neg else p):
            hit = not neg
    return hit
print("EXCL=%d|%d|%d" % (1 if "!apps/web-platform/infra/ci-ssh-key-root/**" in paths else 0,
                         0 if routes("apps/web-platform/infra/ci-ssh-key-root/key.tf") else 1,
                         1 if routes("apps/web-platform/infra/ci-ssh-key.tf") else 0))

iv = yaml.safe_load(open(iv_path))
ivon = iv.get(True) or iv.get("on") or {}
ivpaths = [str(p) for p in (((ivon.get("pull_request") or {}).get("paths")) or [])]
ivsteps = [s for j in (iv.get("jobs") or {}).values() for s in (j.get("steps") or [])]
vs = [s for s in ivsteps if s.get("working-directory") == "apps/web-platform/infra/ci-ssh-key-root"
      and "terraform init -backend=false -lockfile=readonly" in str(s.get("run", "")) and "terraform validate" in str(s.get("run", ""))
      and str((s.get("env") or {}).get("TF_DATA_DIR", "")).startswith("${{ runner.temp }}")]
print("IV=%d|%d" % (1 if any(fnmatch.fnmatch("apps/web-platform/infra/ci-ssh-key-root/key.tf", p) for p in ivpaths) else 0, len(vs)))
PY
)" || WF_FACTS="PROBE_FAILED=1"

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" PROBE_FAILED)" == "1" || -z "$(fact "$WF_FACTS" JOBS)" ]]; then
  fail "WF.probe: the workflow probe did not run" "$(printf '%s' "$WF_FACTS" | tail -3)"
else
  pass "WF.probe: the workflow probe ran"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" ON)" == "workflow_dispatch" && "$(fact "$WF_FACTS" INPUTS)" == "confirm" ]]; then
  pass "WF.dispatch-only: the only trigger is workflow_dispatch, with exactly the input confirm"
else
  fail "WF.dispatch-only: triggers/inputs are '$(fact "$WF_FACTS" ON)'/'$(fact "$WF_FACTS" INPUTS)'"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" PERMS)" == '{"contents": "read"}' && "$(fact "$WF_FACTS" JOB_PERMS_OK)" == "1" \
      && "$(fact "$WF_FACTS" JOBS)" == "apply,notify-ci-ssh-key-root-apply" ]]; then
  pass "WF.jobs: exactly {apply, notify-ci-ssh-key-root-apply}, contents: read everywhere"
else
  fail "WF.jobs: job set or permissions drifted" "jobs=$(fact "$WF_FACTS" JOBS) perms=$(fact "$WF_FACTS" PERMS) job_perms=$(fact "$WF_FACTS" JOB_PERMS_OK)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" APPLY_GATE)" == "${WANT_ENV}|20|ci-ssh-key-state|1" ]]; then
  pass "WF.apply-gate: environment ${WANT_ENV}, timeout 20, concurrency ci-ssh-key-state with cancel-in-progress false"
else
  fail "WF.apply-gate: environment/timeout/concurrency drifted (env|timeout|group|cip-false)" "$(fact "$WF_FACTS" APPLY_GATE)"
fi

cases=$((cases + 1))
_pins="$(fact "$WF_FACTS" PINS)"
if [[ "$(fact "$WF_FACTS" SETUP_TF)" == "1|1.10.5|1" && "${_pins%%|*}" =~ ^[1-9][0-9]*$ && "${_pins%%|*}" == "${_pins##*|}" ]]; then
  pass "WF.sha-pins: every remote action SHA-pinned; setup-terraform once at 1.10.5, wrapper off"
else
  fail "WF.sha-pins: pins or setup-terraform drifted" "setup=$(fact "$WF_FACTS" SETUP_TF) pins=$(fact "$WF_FACTS" PINS)"
fi

cases=$((cases + 1))
_want_bans="JUMP_GATE_CHDIR:0,TF_LOG:0,chdir:0,defaults:0,destroy_flag:0,replace_flag:0,run_inputs_interp:0,terraform_output:0,tf_state_cmds:0,upload-artifact:0"
if [[ "$(fact "$WF_FACTS" BANS)" == "$_want_bans" ]]; then
  pass "WF.bans: no upload-artifact, terraform output, TF_LOG, \${{ inputs. }} in a run, -replace, -destroy (outside Terraform plan), -chdir, JUMP_GATE_CHDIR, defaults, or terraform state/import/destroy/taint/untaint/force-unlock"
else
  fail "WF.bans: a banned construct appears" "$(fact "$WF_FACTS" BANS)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" VALIDATE_FIRST)" == "1" && "$(fact "$WF_FACTS" CONFIRM_ENV)" == "1" && "$(fact "$WF_FACTS" LOADER)" == "1" ]]; then
  pass "WF.validate-and-loader: the confirm check is the first step (input via env), and the loader is called with exactly the four inputs, doppler-token-tf: true"
else
  fail "WF.validate-and-loader: (validate-first|confirm-env|loader)" "$(fact "$WF_FACTS" VALIDATE_FIRST)|$(fact "$WF_FACTS" CONFIRM_ENV)|$(fact "$WF_FACTS" LOADER)"
fi

cases=$((cases + 1))
_psw="$(fact "$WF_FACTS" PER_STEP_WD)"
IFS='|' read -r _psw_n _psw_ok _psw_dir <<<"$_psw"
if [[ "$_psw_n" =~ ^[1-9][0-9]*$ && "$_psw_n" == "$_psw_ok" && "$_psw_dir" == apps/web-platform/infra/ci-ssh-key-root && "$(fact "$WF_FACTS" WF_ENV_DIR)" == "apps/web-platform/infra/ci-ssh-key-root" ]]; then
  pass "WF.per-step-wd: every step naming terraform carries its own working-directory \${{ env.CI_SSH_KEY_DIR }} (= the root)"
else
  fail "WF.per-step-wd: a terraform step lacks its own working-directory (tf-steps|with-wd|dir)" "$_psw"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" INIT)" == "1|1|1|1" && "$(fact "$WF_FACTS" APPLY_REFUSAL)" == "1" ]]; then
  pass "WF.env-refusal: the init step sources apply-refusals.sh before terraform init -input=false -lockfile=readonly -backend-config=\"bucket=\${STATE_BUCKET}\", and the apply step sources it again"
else
  fail "WF.env-refusal: the TF_* refusal or the readonly init drifted (init-steps|refusal-before-init|init-line|bucket-env / apply-refusal)" \
    "$(fact "$WF_FACTS" INIT) / $(fact "$WF_FACTS" APPLY_REFUSAL)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" BUCKET_ORDER)" == "1" ]]; then
  pass "WF.bucket-refusal: a bucket check before init (the loader's output) and one after it (.terraform/terraform.tfstate)"
else
  fail "WF.bucket-refusal: the bucket-pre / bucket-post steps are missing or out of order"
fi

# The run-time refusal's literal is main.tf's endpoint (and so git-data-root-key's, ROOT.endpoint): exactly one
# assignment, no second write of the name.
cases=$((cases + 1))
_pin="$(fact "$WF_FACTS" ENDPOINT_PIN)"
if [[ -n "$_ep_csk" && "$_pin" == "1|1|${_ep_csk}" ]]; then
  pass "WF.endpoint-pin: bucket-post's one want_endpoint literal equals main.tf's backend endpoint"
else
  fail "WF.endpoint-pin: bucket-post's want_endpoint is missing, written twice, or differs from main.tf's endpoint" \
    "pin=${_pin} main.tf=${_ep_csk:-<none>}"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" PLAN_APPLY_SAVED)" == "1|1" ]]; then
  pass "WF.saved-plan: one plan -out \"\$RUNNER_TEMP/tfplan\" and one apply of exactly that file"
else
  fail "WF.saved-plan: (plan -out|apply saved)" "$(fact "$WF_FACTS" PLAN_APPLY_SAVED)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" DOPPLER_READS)" == "CF_ACCOUNT_ID,CF_API_TOKEN,CF_TUNNEL_ID,CF_ZONE_ID" && "$(fact "$WF_FACTS" DOPPLER_BULK)" == "0" \
      && "$(fact "$WF_FACTS" TFVARS_READS)" == "CF_ACCOUNT_ID,CF_API_TOKEN,CF_ZONE_ID" ]]; then
  pass "WF.inputs-explicit: prd_terraform is read only by name (CF_API_TOKEN, CF_ACCOUNT_ID, CF_ZONE_ID for Terraform; CF_TUNNEL_ID for the gate); no doppler run, no name transformer"
else
  fail "WF.inputs-explicit: a bulk or extra prd_terraform read (reads|bulk|tfvars)" \
    "$(fact "$WF_FACTS" DOPPLER_READS)|$(fact "$WF_FACTS" DOPPLER_BULK)|$(fact "$WF_FACTS" TFVARS_READS)"
fi

cases=$((cases + 1))
if [[ -n "$(fact "$WF_FACTS" CREATE_SET)" && "$(fact "$WF_FACTS" CREATE_SET)" == "$(fact "$ROOT_FACTS" ADDRS)" \
      && "$(fact "$WF_FACTS" CREATE_SET)" == "$WANT_ADDRS" && "$(fact "$WF_FACTS" ALLOW_DEFS)" == "1|1|1" ]]; then
  pass "G3.create-set-parity: the allowlist's create_addrs equals the root's declared set and the suite's literal; create_addrs, declared( and allowed each defined once"
else
  fail "G3.create-set-parity: create_addrs differs from the root's addresses, or a jq def is repeated" \
    "create=$(fact "$WF_FACTS" CREATE_SET) root=$(fact "$ROOT_FACTS" ADDRS) defs(create_addrs|declared|allowed)=$(fact "$WF_FACTS" ALLOW_DEFS)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" ALLOWLIST_GATE)" == "1" ]]; then
  pass "WF.allowlist-gates-apply: allowlist, then exactly the gate, then the one apply, with no if:/continue-on-error on any of them (nor on the job)"
else
  fail "WF.allowlist-gates-apply: the allowlist no longer gates the apply (an if: or continue-on-error, a step other than the gate between, or the order)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" STEPSET)" == "1|" ]]; then
  pass "WF.step-set: the apply job's steps are exactly the reviewed seventeen (id|name|action), in order"
else
  fail "WF.step-set: a step was added, removed, renamed or reordered (position:got-key where it differs)" "$(fact "$WF_FACTS" STEPSET)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" GATE_BODY)" == "1|" ]]; then
  pass "WF.gate-body: the gate step's run body (comments stripped) is exactly the reviewed eleven lines"
else
  fail "WF.gate-body: the gate step's body drifted from the reviewed lines (lines not in the list)" "$(fact "$WF_FACTS" GATE_BODY)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" PLAN_ONCE)" == "1|[('Terraform plan', 1)]" ]]; then
  pass "WF.plan-once: exactly one terraform plan invocation in any spelling across every run body, in the step named Terraform plan"
else
  fail "WF.plan-once: a second plan (or the plan moved) (ok|sites)" "$(fact "$WF_FACTS" PLAN_ONCE)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" TFPLAN_WRITERS)" == "Terraform plan" ]]; then
  pass "WF.tfplan-writes: only the Terraform plan step writes \$RUNNER_TEMP/tfplan (-out, mv, cp, tee, a redirection; any quoting)"
else
  fail "WF.tfplan-writes: another step writes the saved plan, or the plan step no longer does" "writers=$(fact "$WF_FACTS" TFPLAN_WRITERS)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" FAIL_LOUD)" == "9|" ]]; then
  pass "WF.fail-loud: validate, extract, bucket-pre, init, bucket-post, tfvars, plan, allowlist and gate each exist once, with no if:, no continue-on-error, and the default bash shell"
else
  fail "WF.fail-loud: a refusal step is missing, conditional, continuable or on another shell (steps|offenders)" "$(fact "$WF_FACTS" FAIL_LOUD)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" PLAN_ENV)" == "1" && "$(fact "$WF_FACTS" DESTROY_IN_PLAN)" == "1" ]]; then
  pass "WF.plan-env: Terraform plan pins MODE and TEARDOWN_PRECONDITIONS_OK env, per-step wd, and exactly one mode-gated -destroy flag"
else
  fail "WF.plan-env: Terraform plan env or -destroy pin drifted (plan-env|destroy-in-plan)" "$(fact "$WF_FACTS" PLAN_ENV)|$(fact "$WF_FACTS" DESTROY_IN_PLAN)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" ALLOW_ENV)" == "1" ]]; then
  pass "WF.allowlist-env: allowlist pins MODE and TEARDOWN_PRECONDITIONS_OK env"
else
  fail "WF.allowlist-env: allowlist env wiring drifted" "$(fact "$WF_FACTS" ALLOW_ENV)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" TP_STEP)" == "1" ]]; then
  pass "WF.teardown-preconditions: teardown-preconditions sits between bucket-post and plan, gated on mode == 'teardown', fail-loud under bash"
else
  fail "WF.teardown-preconditions: teardown-preconditions step wiring drifted" "$(fact "$WF_FACTS" TP_STEP)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" PUB_STEP)" == "1" ]]; then
  pass "WF.publish-gate: publish is gated on mode == 'apply', fail-loud under bash"
else
  fail "WF.publish-gate: publish step gating drifted" "$(fact "$WF_FACTS" PUB_STEP)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" VT_STEP)" == "1" ]]; then
  pass "WF.verify-teardown-gate: verify-teardown runs after apply, gated on mode == 'teardown', fail-loud under bash with CHANGES env and root wd"
else
  fail "WF.verify-teardown-gate: verify-teardown step wiring drifted" "$(fact "$WF_FACTS" VT_STEP)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" GATE_TUNNEL)" == "1" ]]; then
  pass "WF.gate-tunnel: the gate step reads CF_TUNNEL_ID by name (stderr dropped), refuses it empty or multi-line, masks it (the one mask: the account id was masked by tfvars), takes the account from TF_VAR_cf_account_id and exports TUNNEL_ID and TUNNEL_ACCOUNT_ID"
else
  fail "WF.gate-tunnel: the gate step's tunnel-id export drifted"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" SHRED)" == "1|1" ]]; then
  pass "WF.shred: one if: always() step (the only one) shreds \$RUNNER_TEMP/tfplan, csk-tokens.*, csk-callers.*, and removes \$RUNNER_TEMP/jump-gate-bind"
else
  fail "WF.shred: (shred-steps|always-steps)" "$(fact "$WF_FACTS" SHRED)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" NOTIFY)" == "1|1|1|1|1|1" ]]; then
  pass "WF.notify-job: needs apply, if: always() && result != success, no environment, one ungated mail step, the partial-apply body"
else
  fail "WF.notify-job: (present|needs|if|no-env|mail|body)" "$(fact "$WF_FACTS" NOTIFY)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" EXCL)" == "1|1|1" ]]; then
  pass "APPLY.path-exclusion: the main push apply excludes apps/web-platform/infra/ci-ssh-key-root/** (and still routes ci-ssh-key.tf)"
else
  fail "APPLY.path-exclusion: (literal|excluded|control)" "$(fact "$WF_FACTS" EXCL)"
fi

cases=$((cases + 1))
if [[ "$(fact "$WF_FACTS" IV)" == "1|1" ]]; then
  pass "IV.validated: infra-validation.yml's PR paths route the root, and one step validates it (-backend=false -lockfile=readonly, TF_DATA_DIR under runner.temp)"
else
  fail "IV.validated: (paths|validate-steps)" "$(fact "$WF_FACTS" IV)"
fi

# ── 3. EXECUTED STEP BODIES ────────────────────────────────────────────────────────
STUB="$WORK/bin"
mkdir -p "$STUB"
cat > "$STUB/terraform" <<'SH'
#!/usr/bin/env bash
# Synthesized-fixture stub. `terraform show -json <saved plan>` serves $FIXTURE; `terraform show -json` with no operand
# (state) serves $STATE_FIXTURE; `terraform plan ...` logs args to $STUB_PLAN_LOG when set. STUB_SHOW_RC exits before
# printing; STUB_POST_RC prints the fixture, THEN exits with it (only the pipeline's own status can catch that).
# Anything else is an unexpected invocation.
if [[ "${1:-}" == "show" && "${2:-}" == "-json" ]]; then
  if [[ $# -eq 3 && "$3" == "${RUNNER_TEMP:-}/tfplan" ]]; then
    [[ "${STUB_SHOW_RC:-0}" -eq 0 ]] || exit "$STUB_SHOW_RC"
    cat "$FIXTURE"; exit "${STUB_POST_RC:-0}"
  fi
  if [[ $# -eq 2 && -n "${STATE_FIXTURE:-}" ]]; then
    cat "$STATE_FIXTURE"; exit "${STUB_POST_RC:-0}"
  fi
fi
if [[ "${1:-}" == "plan" && -n "${STUB_PLAN_LOG:-}" ]]; then
  printf '%s\n' "$*" >> "$STUB_PLAN_LOG"
  exit "${STUB_PLAN_RC:-0}"
fi
echo "terraform stub: unexpected invocation: $*" >&2
exit 64
SH
cat > "$STUB/doppler" <<'SH'
#!/usr/bin/env bash
# Synthesized-fixture stub: `doppler secrets get <NAME> -p soleur -c prd_terraform --plain` prints a fixed placeholder
# per allowed name; any other invocation is refused.
case "$*" in
  "secrets get CF_API_TOKEN -p soleur -c prd_terraform --plain") printf 'SYNTH-CF-API-TOKEN' ;;
  "secrets get CF_ACCOUNT_ID -p soleur -c prd_terraform --plain") printf '0123456789abcdef0123456789abcdef' ;;
  "secrets get CF_ZONE_ID -p soleur -c prd_terraform --plain")
    if [[ -n "${STUB_ZONE_MULTILINE:-}" ]]; then printf 'fedcba9876543210fedcba9876543210\nSYNTH-SECOND-LINE'
    elif [[ -z "${STUB_ZONE_EMPTY:-}" ]]; then printf 'fedcba9876543210fedcba9876543210'; fi ;;
  *) echo "doppler stub: unexpected invocation" >&2; exit 64 ;;
esac
SH
cat > "$STUB/curl" <<'SH'
#!/usr/bin/env bash
# Strict synthesized-fixture curl stub for bc_curl: drains stdin, records argv/stdin/count, refuses any token in argv
# or missing --config - / GET / HTTPS / -o / -w flags with exit 64.
set -euo pipefail
n=0
if [[ -f "${STUB_CURL_COUNT:-}" ]]; then
  n="$(cat "$STUB_CURL_COUNT")"
fi
printf '%d\n' "$((n + 1))" > "${STUB_CURL_COUNT:?}"
stdin_data="$(cat)"
printf '%s\n' "$stdin_data" > "${STUB_CURL_STDIN:?}"
printf '%s\0' "$@" > "${STUB_CURL_ARGV:?}"
has_cfg=0; has_get=0; has_proto=0; has_redir=0; out_file=""; has_w=0; url=""
i=1
while [[ $i -le $# ]]; do
  a="${!i}"
  if [[ "$a" == *SYNTH_DTF* || "$a" == *SYNTH_CANARY* ]]; then
    echo "curl stub: token leaked into argv" >&2
    exit 64
  fi
  case "$a" in
    --config)
      j=$((i + 1))
      [[ $j -le $# && "${!j}" == "-" ]] && has_cfg=1
      i=$((i + 2)); continue ;;
    -X)
      j=$((i + 1))
      [[ $j -le $# && "${!j}" == "GET" ]] && has_get=1
      i=$((i + 2)); continue ;;
    --proto)
      j=$((i + 1))
      [[ $j -le $# && "${!j}" == "=https" ]] && has_proto=1
      i=$((i + 2)); continue ;;
    --proto-redir)
      j=$((i + 1))
      [[ $j -le $# && "${!j}" == "=https" ]] && has_redir=1
      i=$((i + 2)); continue ;;
    -o)
      j=$((i + 1))
      [[ $j -le $# ]] && out_file="${!j}"
      i=$((i + 2)); continue ;;
    -w)
      j=$((i + 1))
      [[ $j -le $# && "${!j}" == '%{http_code}' ]] && has_w=1
      i=$((i + 2)); continue ;;
    https://*)
      url="$a" ;;
  esac
  i=$((i + 1))
done
if [[ "$has_cfg" -ne 1 || "$has_get" -ne 1 || "$has_proto" -ne 1 || "$has_redir" -ne 1 || -z "$out_file" || "$has_w" -ne 1 || -z "$url" ]]; then
  echo "curl stub: unexpected invocation shape: $*" >&2
  exit 64
fi
if [[ "$url" != "https://api.doppler.com/v3/configs/config/tokens?project=soleur-ci-ssh&config=prd" ]]; then
  echo "curl stub: unexpected url: $url" >&2
  exit 64
fi
printf '%s' "${STUB_CURL_BODY:-}" > "$out_file"
printf '%s' "${STUB_CURL_HTTP:-200}"
exit "${STUB_CURL_RC:-0}"
SH
chmod +x "$STUB/terraform" "$STUB/doppler" "$STUB/curl"

for _x in validate extract bucket-pre bucket-post teardown-preconditions tfvars plan allowlist publish verify-teardown; do
  cases=$((cases + 1))
  if [[ -s "$WORK/$_x.sh" ]]; then pass "EXTRACT.$_x: the $_x step body extracted (by step id; extract/plan by name)"; else fail "EXTRACT.$_x: no such step"; fi
done

# validate (TS2)
# <confirm>|<GITHUB_REF, or UNSET>|<want 0|1>|<want mode or ''>. Only exact confirm tokens dispatched from main are accepted.
for _c in "APPLY-CI-SSH-KEY-ROOT|refs/heads/main|0|apply" "TEARDOWN-CI-SSH-KEY-ROOT|refs/heads/main|0|teardown" \
          "apply-ci-ssh-key-root|refs/heads/main|1|" "teardown-ci-ssh-key-root|refs/heads/main|1|" \
          "APPLY-CI-SSH-KEY-ROOT |refs/heads/main|1|" "|refs/heads/main|1|" "APPLY-GIT-DATA-ROOT-KEY|refs/heads/main|1|" \
          "APPLY-CI-SSH-KEY-ROOT|refs/heads/feat-x|1|" "TEARDOWN-CI-SSH-KEY-ROOT|refs/heads/feat-x|1|" \
          "APPLY-CI-SSH-KEY-ROOT|refs/heads/main-x|1|" \
          "APPLY-CI-SSH-KEY-ROOT|refs/tags/main|1|" "APPLY-CI-SSH-KEY-ROOT|UNSET|1|"; do
  IFS='|' read -r _in _ref _want _want_mode <<<"$_c"
  _vgho="$WORK/vgho-$RANDOM"; : > "$_vgho"
  if [[ "$_ref" == UNSET ]]; then
    _out="$(cd "$WORK" && env -u GITHUB_REF GITHUB_OUTPUT="$_vgho" CONFIRM_RAW="$_in" bash -e "$WORK/validate.sh" 2>&1)"; _rc=$?
  else
    _out="$(cd "$WORK" && env GITHUB_REF="$_ref" GITHUB_OUTPUT="$_vgho" CONFIRM_RAW="$_in" bash -e "$WORK/validate.sh" 2>&1)"; _rc=$?
  fi
  _vg="$(cat "$_vgho")"
  cases=$((cases + 1))
  if [[ ( "$_want" == 0 && "$_rc" -eq 0 && "$_vg" == "mode=${_want_mode}" ) \
        || ( "$_want" == 1 && "$_rc" -ne 0 && -z "$_vg" ) ]]; then
    pass "WF.validate: confirm '${_in}' ref '${_ref}' -> $([[ "$_want" == 0 ]] && echo "accepted mode=${_want_mode}" || echo refused)"
  else
    fail "WF.validate: confirm '${_in}' ref '${_ref}' rc=$_rc gho='${_vg}' (want rc=$([[ "$_want" == 0 ]] && echo 0 || echo non-zero) mode='${_want_mode}')" "$_out"
  fi
done

# extract: the GIT_DATA_ROOT_STATE_* pair, both or refuse; heredoc form, each value masked.
_SYN_KID="SYNTH-KEY-ID-0123456789"; _SYN_SEC="SYNTH-SECRET-abcdef0123456789"
# Every run exports DECOY values on the loader's other pairs (TF_STATE_AWS_*, the legacy bucket's; AWS_*, its alias):
# a fallback onto either, in any spelling ($NAME, ${!k}, printenv), would surface a DECOY- value.
_ex() {  # <label> <key-id or ''> <secret or ''> -> X_RC X_OUT X_ENV
  local ge="$WORK/ex-env-$1"; : > "$ge"
  X_OUT="$(cd "$WORK" && env -u GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID -u GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY GITHUB_ENV="$ge" \
             TF_STATE_AWS_ACCESS_KEY_ID=DECOY-TFS-KID TF_STATE_AWS_SECRET_ACCESS_KEY=DECOY-TFS-SEC \
             AWS_ACCESS_KEY_ID=DECOY-AWS-KID AWS_SECRET_ACCESS_KEY=DECOY-AWS-SEC \
             ${2:+GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID="$2"} ${3:+GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY="$3"} \
             bash -e "$WORK/extract.sh" 2>&1)"
  X_RC=$?
  X_ENV="$(cat "$ge")"
}
for _c in "unset::" "half-key-only:${_SYN_KID}:" "half-secret-only::${_SYN_SEC}"; do
  IFS=: read -r _lbl _k _s <<<"$_c"
  _ex "$_lbl" "$_k" "$_s"
  cases=$((cases + 1))
  if [[ "$X_RC" -ne 0 && "$X_OUT" == *"verdict=ci_ssh_key_root_state_pair_missing"* && -z "$X_ENV" && "$X_OUT" != *DECOY-* ]]; then
    pass "WF.extract-refuses: pair ${_lbl} (decoy TF_STATE_AWS_* and AWS_* exported) -> refused (verdict=ci_ssh_key_root_state_pair_missing), nothing written to \$GITHUB_ENV, no decoy echoed"
  else
    fail "WF.extract-refuses: pair ${_lbl} rc=$X_RC env-bytes=${#X_ENV}" "$(head -3 <<<"$X_OUT")"
  fi
done
# Run twice: a delimiter that does not change between runs (a constant) is guessable, so a value could close it.
_ex full2 "$_SYN_KID" "$_SYN_SEC"
_xd2="$(sed -nE 's/^AWS_ACCESS_KEY_ID<<(SOLEUR_EOF_[0-9a-f]{24})$/\1/p' <<<"$X_ENV")"
_ex full "$_SYN_KID" "$_SYN_SEC"
_xd="$(sed -nE 's/^AWS_ACCESS_KEY_ID<<(SOLEUR_EOF_[0-9a-f]{24})$/\1/p' <<<"$X_ENV")"
cases=$((cases + 1))
if [[ "$X_RC" -eq 0 && -n "$_xd" && -n "$_xd2" && "$_xd" != "$_xd2" && "$X_ENV" != *DECOY-* && "$X_OUT" != *DECOY-* \
      && "$X_ENV" == "AWS_ACCESS_KEY_ID<<${_xd}"$'\n'"${_SYN_KID}"$'\n'"${_xd}"$'\n'"AWS_SECRET_ACCESS_KEY<<${_xd}"$'\n'"${_SYN_SEC}"$'\n'"${_xd}" \
      && "$(grep -cxF "::add-mask::${_SYN_KID}" <<<"$X_OUT")" -eq 1 && "$(grep -cxF "::add-mask::${_SYN_SEC}" <<<"$X_OUT")" -eq 1 \
      && "$(grep -c '' <<<"$X_OUT")" -eq 2 ]]; then
  pass "WF.extract-writes: a full pair writes exactly AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY (heredoc form, a fresh delimiter per run), each masked, nothing else printed, no decoy"
else
  fail "WF.extract-writes: rc=$X_RC delim=${_xd:-<none>} second-run delim=${_xd2:-<none>}" "$(head -3 <<<"$X_OUT")"
fi

# bucket-pre: the loader's output must be the privileged bucket.
for _c in "soleur-terraform-state-privileged:0" "soleur-terraform-state:1" ":1" "soleur-terraform-state-privileged-x:1"; do
  _in="${_c%:*}"; _want="${_c##*:}"
  _out="$(cd "$WORK" && env STATE_BUCKET="$_in" bash -e "$WORK/bucket-pre.sh" 2>&1)"; _rc=$?
  cases=$((cases + 1))
  if [[ ( "$_want" == 0 && "$_rc" -eq 0 ) || ( "$_want" == 1 && "$_rc" -ne 0 && "$_out" == *"verdict=ci_ssh_key_root_bucket_refused"* ) ]]; then
    pass "WF.bucket-pre: loader bucket '${_in}' -> $([[ "$_want" == 0 ]] && echo accepted || echo refused)"
  else
    fail "WF.bucket-pre: loader bucket '${_in}' rc=$_rc" "$_out"
  fi
done

# bucket-post: the initialized backend's bucket, read from .terraform/terraform.tfstate.
# Then the endpoint init really used: anything but the committed literal refuses (ci_ssh_key_root_endpoint_refused).
_bp() {  # <label> <tfstate-json or ''> <want 0|1> <verdict on refusal: bucket|endpoint> [expected text]
  local d="$WORK/bp-$1"
  mkdir -p "$d/.terraform"
  [[ -n "$2" ]] && printf '%s\n' "$2" > "$d/.terraform/terraform.tfstate"
  local out rc
  out="$(cd "$d" && bash -e "$WORK/bucket-post.sh" 2>&1)"; rc=$?
  cases=$((cases + 1))
  if [[ ( "$3" == 0 && "$rc" -eq 0 && "$out" == *"${5:-}"* && "$out" != *"_refused"* ) \
        || ( "$3" == 1 && "$rc" -ne 0 && "$out" == *"verdict=ci_ssh_key_root_${4}_refused"* && "$out" == *"${5:-}"* ) ]]; then
    pass "WF.bucket-post: $1 -> $([[ "$3" == 0 ]] && echo accepted || echo refused)"
  else
    fail "WF.bucket-post: $1 rc=$rc" "$out"
  fi
}
_bp_ok_ep="${_ep_csk:-https://no-endpoint.invalid}"
_bp_zero_ep="https://00000000000000000000000000000000.r2.cloudflarestorage.com"
_bp privileged "{\"backend\":{\"type\":\"s3\",\"config\":{\"bucket\":\"soleur-terraform-state-privileged\",\"endpoints\":{\"s3\":\"${_bp_ok_ep}\",\"iam\":null}}}}" \
  0 - "::notice::ci_ssh_key_root_state_endpoint=${_bp_ok_ep#https://}"
_bp legacy '{"backend":{"type":"s3","config":{"bucket":"soleur-terraform-state"}}}' 1 bucket "bucket is 'soleur-terraform-state', not"
_bp no-bucket '{"backend":{"type":"s3","config":{}}}' 1 bucket "bucket is '', not"
# A failed read is its own refusal, never an empty bucket.
_bp missing '' 1 bucket "could not be read"
_bp unparseable 'not json' 1 bucket "could not be read"
# The endpoint: another host (an init flag or a backend file, M33), none at all, and a path or user-info suffix on the
# right host all refuse; the refusal names only a host-shaped value.
_bp endpoint-other "{\"backend\":{\"type\":\"s3\",\"config\":{\"bucket\":\"soleur-terraform-state-privileged\",\"endpoints\":{\"s3\":\"${_bp_zero_ep}\"}}}}" \
  1 endpoint "endpoint host is '00000000000000000000000000000000.r2.cloudflarestorage.com', not"
_bp endpoint-absent '{"backend":{"type":"s3","config":{"bucket":"soleur-terraform-state-privileged"}}}' \
  1 endpoint "endpoint host is '<none or unprintable>', not"
_bp endpoint-suffix "{\"backend\":{\"type\":\"s3\",\"config\":{\"bucket\":\"soleur-terraform-state-privileged\",\"endpoints\":{\"s3\":\"${_bp_ok_ep}/x\"}}}}" \
  1 endpoint "not the committed"
_bp endpoint-userinfo "{\"backend\":{\"type\":\"s3\",\"config\":{\"bucket\":\"soleur-terraform-state-privileged\",\"endpoints\":{\"s3\":\"https://user:pass@${_bp_ok_ep#https://}\"}}}}" \
  1 endpoint "endpoint host is '<none or unprintable>', not"

# tfvars: exactly three TF_VAR entries, masked, heredoc form; an empty read refuses.
_tv_env="$WORK/tv-env"; : > "$_tv_env"
_out="$(cd "$WORK" && env PATH="$STUB:$PATH" GITHUB_ENV="$_tv_env" bash -e "$WORK/tfvars.sh" 2>&1)"; _rc=$?
_names="$(sed -nE 's/^(TF_VAR_[a-z_]+)<<.*/\1/p' "$_tv_env" | sort | paste -sd, -)"
cases=$((cases + 1))
if [[ "$_rc" -eq 0 && "$_names" == "TF_VAR_cf_account_id,TF_VAR_cf_api_token,TF_VAR_cf_zone_id" \
      && "$(grep -c '^::add-mask::' <<<"$_out")" -eq 3 && "$(grep -cxF 'SYNTH-CF-API-TOKEN' <<<"$_out")" -eq 0 \
      && "$(grep -cxF 'SYNTH-CF-API-TOKEN' "$_tv_env")" -eq 1 ]]; then
  pass "WF.tfvars: writes exactly TF_VAR_cf_api_token, TF_VAR_cf_account_id and TF_VAR_cf_zone_id (heredoc form), each masked first"
else
  fail "WF.tfvars: rc=$_rc names=${_names}" "$(head -5 <<<"$_out")"
fi
: > "$_tv_env"
_out="$(cd "$WORK" && env PATH="$STUB:$PATH" GITHUB_ENV="$_tv_env" STUB_ZONE_EMPTY=1 bash -e "$WORK/tfvars.sh" 2>&1)"; _rc=$?
cases=$((cases + 1))
if [[ "$_rc" -ne 0 && "$_out" == *"verdict=ci_ssh_key_root_input_empty"* ]]; then
  pass "WF.tfvars-empty: an empty CF_ZONE_ID read refuses (verdict=ci_ssh_key_root_input_empty)"
else
  fail "WF.tfvars-empty: an empty read was accepted (rc=$_rc)" "$(head -3 <<<"$_out")"
fi
: > "$_tv_env"
_out="$(cd "$WORK" && env PATH="$STUB:$PATH" GITHUB_ENV="$_tv_env" STUB_ZONE_MULTILINE=1 bash -e "$WORK/tfvars.sh" 2>&1)"; _rc=$?
cases=$((cases + 1))
if [[ "$_rc" -ne 0 && "$_out" == *"verdict=ci_ssh_key_root_input_multiline name=cf_zone_id"* && "$_out" != *"SYNTH-SECOND-LINE"* && "$_out" != *"fedcba9876543210fedcba9876543210"* \
      && ! -s "$_tv_env" ]]; then
  pass "WF.tfvars-multiline: a CF_ZONE_ID read holding a newline refuses (verdict=ci_ssh_key_root_input_multiline), prints neither line, writes nothing"
else
  fail "WF.tfvars-multiline: a multi-line read was accepted or leaked (rc=$_rc)" "$(head -3 <<<"$_out")"
fi

# teardown-preconditions (TS3 Check 1 Doppler API & TS4 Check 2 repo caller scan)
_make_tp_repo() {  # <dir> [extra-relpath extra-content]
  local repo="$1" extra_path="${2:-}" extra_content="${3:-}"
  assert_fixture_dir "$repo"
  if [[ -n "$extra_path" && -d "${TP_REPO_CLEAN:-}" ]]; then
    cp -a "$TP_REPO_CLEAN" "$repo"
    mkdir -p "$repo/$(dirname "$extra_path")"
    printf '%s\n' "$extra_content" > "$repo/$extra_path"
    git -C "$repo" add -A
    git -C "$repo" commit -q --no-verify -m "caller"
    return 0
  fi
  mkdir -p "$repo/scripts/lib" \
           "$repo/apps/web-platform/infra/ci-ssh-key-root" \
           "$repo/apps/web-platform/infra/scripts" \
           "$repo/.github/workflows" \
           "$repo/tests/scripts" \
           "$repo/knowledge-base/docs"
  cp "$ROOT/scripts/lib/bearer-curl.sh" "$repo/scripts/lib/bearer-curl.sh"
  printf 'name = "soleur-ci-ssh"\n' > "$repo/apps/web-platform/infra/ci-ssh-key-root/access.tf"
  printf '# soleur-ci-ssh test\n' > "$repo/apps/web-platform/infra/ci-ssh-key-root.test.sh"
  printf '# soleur-ci-ssh workflow\n' > "$repo/.github/workflows/apply-ci-ssh-key-root.yml"
  printf '# soleur-ci-ssh census\n' > "$repo/tests/scripts/test-infra-privileged-tier-census.sh"
  printf 'soleur-ci-ssh doc\n' > "$repo/knowledge-base/docs/note.md"
  # Non-caller control using synthesized path (never literal g1b-ssh-trio-bootstrap.sh -> avoids PJ_TRIPLES churn).
  printf 'exec -C "soleur-ci-ssh-10582"\n' > "$repo/apps/web-platform/infra/scripts/synth-ssh-trio-bootstrap.sh"
  git -C "$repo" init -q -b main
  git -C "$repo" add -A
  git -C "$repo" commit -q --no-verify -m "fixture"
}
TP_REPO_CLEAN="$WORK/tp-repo-clean"
_make_tp_repo "$TP_REPO_CLEAN"
TP_REPO_WF="$WORK/tp-repo-wf"
_make_tp_repo "$TP_REPO_WF" ".github/workflows/caller.yml" 'doppler secrets get X -p soleur-ci-ssh -c prd'
TP_REPO_SCRIPT="$WORK/tp-repo-script"
_make_tp_repo "$TP_REPO_SCRIPT" "apps/web-platform/infra/scripts/synth-ssh-trio-bootstrap.sh" 'PROJECT="soleur-ci-ssh"'
TP_REPO_NOGIT="$WORK/tp-repo-nogit"
assert_fixture_dir "$TP_REPO_NOGIT"
mkdir -p "$TP_REPO_NOGIT/scripts/lib"
cp "$ROOT/scripts/lib/bearer-curl.sh" "$TP_REPO_NOGIT/scripts/lib/bearer-curl.sh"

_run_tp() {  # <label> <repo> <token> <http> <body> <curl-rc> [bash-flag] -> TP_RC TP_OUT TP_GHO TP_CALLS TP_ARGV TP_STDIN TP_LEFTOVER
  local lbl="$1" repo="$2" tok="$3" http="$4" body="$5" crc="$6" bflag="${7:--e}"
  local rt="$WORK/tprt-$lbl" gho="$WORK/tpgho-$lbl" cnt="$WORK/tpcnt-$lbl" argv="$WORK/tpargv-$lbl" stin="$WORK/tpstin-$lbl"
  mkdir -p "$rt"; : > "$gho"; printf '0\n' > "$cnt"; : > "$argv"; : > "$stin"
  TP_OUT="$(env PATH="$STUB:$PATH" GITHUB_WORKSPACE="$repo" RUNNER_TEMP="$rt" GITHUB_OUTPUT="$gho" \
              DOPPLER_TOKEN_TF="$tok" TF_VAR_doppler_token_tf="$tok" \
              STUB_CURL_HTTP="$http" STUB_CURL_BODY="$body" STUB_CURL_RC="$crc" \
              STUB_CURL_COUNT="$cnt" STUB_CURL_ARGV="$argv" STUB_CURL_STDIN="$stin" \
              bash "$bflag" "$WORK/teardown-preconditions.sh" 2>&1)"
  TP_RC=$?
  TP_GHO="$(cat "$gho")"
  TP_CALLS="$(cat "$cnt")"
  TP_ARGV="$(tr '\0' ' ' < "$argv")"
  TP_STDIN="$(cat "$stin")"
  TP_LEFTOVER="$(find "$rt" -maxdepth 1 -name 'csk-*' | wc -l | tr -d ' ')"
}

_DTF_OK="SYNTH_DTF_VALID_0123456789abcdef"
_DTF_STANDIN='dp.pt.tierAplaceholderNotARealToken0000000000'
_run_tp pass "$TP_REPO_CLEAN" "$_DTF_OK" 200 '{"tokens":[]}' 0
cases=$((cases + 1))
if [[ "$TP_RC" -eq 0 && "$TP_GHO" == "ok=true" && "$TP_CALLS" -eq 1 && "$TP_ARGV" != *"$_DTF_OK"* && "$TP_STDIN" == "header = \"Authorization: Bearer ${_DTF_OK}\"" && "$TP_OUT" != *"$_DTF_OK"* && "$TP_LEFTOVER" -eq 0 ]]; then
  pass "WF.teardown-preconditions.pass: HTTP 200 empty tokens + 0 callers (with 5 exclusions & soleur-ci-ssh-10582 control) -> ok=true, token on stdin only, temps shredded"
else
  fail "WF.teardown-preconditions.pass: rc=$TP_RC gho='$TP_GHO' calls=$TP_CALLS leftover=$TP_LEFTOVER" "$(head -3 <<<"$TP_OUT")"
fi

_run_tp xtrace "$TP_REPO_CLEAN" "$_DTF_OK" 200 '{"tokens":[]}' 0 -ex
cases=$((cases + 1))
if [[ "$TP_RC" -ne 0 && "$TP_OUT" == *"verdict=ci_ssh_key_root_teardown_xtrace_refused"* && "$TP_CALLS" -eq 0 && -z "$TP_GHO" ]]; then
  pass "WF.teardown-preconditions.xtrace: xtrace on refuses with 0 curl calls"
else
  fail "WF.teardown-preconditions.xtrace: rc=$TP_RC calls=$TP_CALLS" "$(head -3 <<<"$TP_OUT")"
fi

_run_tp empty-tok "$TP_REPO_CLEAN" "" 200 '{"tokens":[]}' 0
cases=$((cases + 1))
if [[ "$TP_RC" -ne 0 && "$TP_OUT" == *"verdict=ci_ssh_key_root_teardown_token_unavailable"* && "$TP_CALLS" -eq 0 && -z "$TP_GHO" ]]; then
  pass "WF.teardown-preconditions.empty-token: empty DOPPLER_TOKEN_TF refuses with 0 curl calls"
else
  fail "WF.teardown-preconditions.empty-token: rc=$TP_RC calls=$TP_CALLS" "$(head -3 <<<"$TP_OUT")"
fi

_run_tp standin "$TP_REPO_CLEAN" "$_DTF_STANDIN" 200 '{"tokens":[]}' 0
cases=$((cases + 1))
if [[ "$TP_RC" -ne 0 && "$TP_OUT" == *"verdict=ci_ssh_key_root_teardown_token_unavailable"* && "$TP_CALLS" -eq 0 && -z "$TP_GHO" ]]; then
  pass "WF.teardown-preconditions.standin: DTF_STANDIN refuses with 0 curl calls"
else
  fail "WF.teardown-preconditions.standin: rc=$TP_RC calls=$TP_CALLS" "$(head -3 <<<"$TP_OUT")"
fi

_run_tp standin-nl "$TP_REPO_CLEAN" "${_DTF_STANDIN}"$'\n' 200 '{"tokens":[]}' 0
cases=$((cases + 1))
if [[ "$TP_RC" -ne 0 && "$TP_OUT" == *"verdict=ci_ssh_key_root_teardown_token_unavailable"* && "$TP_CALLS" -eq 0 && -z "$TP_GHO" ]]; then
  pass "WF.teardown-preconditions.standin-nl: DTF_STANDIN with trailing newline refuses with 0 curl calls"
else
  fail "WF.teardown-preconditions.standin-nl: rc=$TP_RC calls=$TP_CALLS" "$(head -3 <<<"$TP_OUT")"
fi

_HOSTILE='SYNTH_CANARY"x'
_run_tp hostile "$TP_REPO_CLEAN" "$_HOSTILE" 200 '{"tokens":[]}' 0
cases=$((cases + 1))
if [[ "$TP_RC" -ne 0 && "$TP_OUT" == *"SOLEUR_CREDENTIAL_REFUSED script=apply-ci-ssh-key-root"* && "$TP_OUT" != *"$_HOSTILE"* && "$TP_OUT" != *"SYNTH_CANARY"* && "$TP_GHO" != *"$_HOSTILE"* && "$TP_GHO" != *"SYNTH_CANARY"* && -z "$TP_GHO" && "$TP_CALLS" -eq 0 ]]; then
  pass "WF.teardown-preconditions.hostile-canary: hostile token triggers SOLEUR_CREDENTIAL_REFUSED, 0 curl calls, canary absent from output"
else
  fail "WF.teardown-preconditions.hostile-canary: rc=$TP_RC calls=$TP_CALLS" "$(head -3 <<<"$TP_OUT")"
fi

_run_tp curl-rc "$TP_REPO_CLEAN" "$_DTF_OK" 000 '' 28
cases=$((cases + 1))
if [[ "$TP_RC" -ne 0 && "$TP_OUT" == *"verdict=ci_ssh_key_root_teardown_tokens_transport_failed"* && -z "$TP_GHO" ]]; then
  pass "WF.teardown-preconditions.transport-fail: bc_curl non-zero rc refuses (transport_failed)"
else
  fail "WF.teardown-preconditions.transport-fail: rc=$TP_RC" "$(head -3 <<<"$TP_OUT")"
fi

for _hc in 401 403 500; do
  _run_tp "http-${_hc}" "$TP_REPO_CLEAN" "$_DTF_OK" "$_hc" '{"message":"SYNTH_BODY_SECRET"}' 0
  cases=$((cases + 1))
  if [[ "$TP_RC" -ne 0 && "$TP_OUT" == *"verdict=ci_ssh_key_root_teardown_tokens_http_error"* && "$TP_OUT" != *"SYNTH_BODY_SECRET"* && -z "$TP_GHO" && "$TP_LEFTOVER" -eq 0 ]]; then
    pass "WF.teardown-preconditions.http-${_hc}: HTTP ${_hc} refuses, raw body not echoed, temps shredded"
  else
    fail "WF.teardown-preconditions.http-${_hc}: rc=$TP_RC" "$(head -3 <<<"$TP_OUT")"
  fi
done

_run_tp http-404 "$TP_REPO_CLEAN" "$_DTF_OK" 404 '{"message":"SYNTH_BODY_SECRET"}' 0
cases=$((cases + 1))
if [[ "$TP_RC" -ne 0 && "$TP_OUT" == *"verdict=ci_ssh_key_root_teardown_tokens_http_404"* && "$TP_OUT" != *"SYNTH_BODY_SECRET"* && -z "$TP_GHO" && "$TP_LEFTOVER" -eq 0 ]]; then
  pass "WF.teardown-preconditions.http-404: HTTP 404 fails closed (CTO T3b), raw body not echoed"
else
  fail "WF.teardown-preconditions.http-404: rc=$TP_RC" "$(head -3 <<<"$TP_OUT")"
fi

for _jc in \
  'truncated|{"tokens":[SYNTH_BODY_SECRET|ci_ssh_key_root_teardown_tokens_invalid' \
  'dupkey|{"tokens":[],"tokens":["SYNTH_BODY_SECRET"]}|ci_ssh_key_root_teardown_tokens_invalid' \
  'nan|{"tokens":[],"n":NaN}|ci_ssh_key_root_teardown_tokens_invalid' \
  'page|{"tokens":[],"page":1}|ci_ssh_key_root_teardown_tokens_invalid' \
  'next-page|{"tokens":[],"next_page":2}|ci_ssh_key_root_teardown_tokens_invalid' \
  'cursor|{"tokens":[],"cursor":"SYNTH_BODY_SECRET"}|ci_ssh_key_root_teardown_tokens_invalid' \
  'null|{"tokens":null}|ci_ssh_key_root_teardown_tokens_invalid' \
  'false|{"tokens":false}|ci_ssh_key_root_teardown_tokens_invalid' \
  'obj|{"tokens":{}}|ci_ssh_key_root_teardown_tokens_invalid' \
  'absent|{"success":true}|ci_ssh_key_root_teardown_tokens_invalid' \
  'nonzero|{"tokens":[{"slug":"SYNTH_BODY_SECRET"}]}|ci_ssh_key_root_teardown_tokens_nonzero'; do
  IFS='|' read -r _jlbl _jbody _jverd <<<"$_jc"
  _run_tp "json-${_jlbl}" "$TP_REPO_CLEAN" "$_DTF_OK" 200 "$_jbody" 0
  cases=$((cases + 1))
  if [[ "$TP_RC" -ne 0 && "$TP_OUT" == *"verdict=${_jverd}"* && "$TP_OUT" != *"SYNTH_BODY_SECRET"* && -z "$TP_GHO" && "$TP_LEFTOVER" -eq 0 ]]; then
    pass "WF.teardown-preconditions.json-${_jlbl}: refuses (${_jverd}), raw body not echoed, temps shredded"
  else
    fail "WF.teardown-preconditions.json-${_jlbl}: rc=$TP_RC want=${_jverd}" "$(head -3 <<<"$TP_OUT")"
  fi
done

_run_tp caller-wf "$TP_REPO_WF" "$_DTF_OK" 200 '{"tokens":[]}' 0
cases=$((cases + 1))
if [[ "$TP_RC" -ne 0 && "$TP_OUT" == *"verdict=ci_ssh_key_root_teardown_callers_present"* && "$TP_OUT" == *".github/workflows/caller.yml"* && "$TP_OUT" != *"HEAD?"* && -z "$TP_GHO" ]]; then
  pass "WF.teardown-preconditions.caller-wf: workflow caller refuses naming .github/workflows/caller.yml (HEAD: stripped)"
else
  fail "WF.teardown-preconditions.caller-wf: rc=$TP_RC" "$(head -3 <<<"$TP_OUT")"
fi

_run_tp caller-script "$TP_REPO_SCRIPT" "$_DTF_OK" 200 '{"tokens":[]}' 0
cases=$((cases + 1))
if [[ "$TP_RC" -ne 0 && "$TP_OUT" == *"verdict=ci_ssh_key_root_teardown_callers_present"* && "$TP_OUT" == *"apps/web-platform/infra/scripts/synth-ssh-trio-bootstrap.sh"* && "$TP_OUT" != *"HEAD?"* && -z "$TP_GHO" ]]; then
  pass "WF.teardown-preconditions.caller-script: script caller refuses naming synth-ssh-trio-bootstrap.sh (HEAD: stripped)"
else
  fail "WF.teardown-preconditions.caller-script: rc=$TP_RC" "$(head -3 <<<"$TP_OUT")"
fi

_run_tp caller-nogit "$TP_REPO_NOGIT" "$_DTF_OK" 200 '{"tokens":[]}' 0
cases=$((cases + 1))
if [[ "$TP_RC" -ne 0 && "$TP_OUT" == *"verdict=ci_ssh_key_root_teardown_callers_scan_failed"* && -z "$TP_GHO" ]]; then
  pass "WF.teardown-preconditions.caller-nogit: non-git workspace fails closed (callers_scan_failed)"
else
  fail "WF.teardown-preconditions.caller-nogit: rc=$TP_RC" "$(head -3 <<<"$TP_OUT")"
fi

# Terraform plan step (TS4b)
_run_plan() {  # <label> <mode> <tp-ok> -> PL_RC PL_OUT PL_LOG
  local lbl="$1" mode="$2" tpok="$3"
  local plog="$WORK/plog-$lbl"; : > "$plog"
  PL_OUT="$(cd "$WORK" && env PATH="$STUB:$PATH" RUNNER_TEMP="$WORK" STUB_PLAN_LOG="$plog" \
              MODE="$mode" TEARDOWN_PRECONDITIONS_OK="$tpok" bash -e "$WORK/plan.sh" 2>&1)"
  PL_RC=$?
  PL_LOG="$(cat "$plog")"
}
_run_plan apply apply ""
cases=$((cases + 1))
if [[ "$PL_RC" -eq 0 && "$PL_LOG" == "plan -input=false -no-color -out ${WORK}/tfplan" && "$PL_LOG" != *"-destroy"* ]]; then
  pass "WF.plan-apply: MODE=apply invokes terraform plan without -destroy"
else
  fail "WF.plan-apply: rc=$PL_RC log='$PL_LOG'" "$(head -3 <<<"$PL_OUT")"
fi

_run_plan teardown-ok teardown true
cases=$((cases + 1))
if [[ "$PL_RC" -eq 0 && "$PL_LOG" == "plan -destroy -input=false -no-color -out ${WORK}/tfplan" ]]; then
  pass "WF.plan-teardown: MODE=teardown + ok=true invokes terraform plan -destroy"
else
  fail "WF.plan-teardown: rc=$PL_RC log='$PL_LOG'" "$(head -3 <<<"$PL_OUT")"
fi

_run_plan teardown-unset teardown ""
cases=$((cases + 1))
if [[ "$PL_RC" -ne 0 && "$PL_OUT" == *"verdict=ci_ssh_key_root_teardown_preconditions_skipped"* && -z "$PL_LOG" ]]; then
  pass "WF.plan-teardown-no-precond: MODE=teardown without ok=true refuses with 0 terraform calls"
else
  fail "WF.plan-teardown-no-precond: rc=$PL_RC log='$PL_LOG'" "$(head -3 <<<"$PL_OUT")"
fi

_run_plan teardown-false teardown false
cases=$((cases + 1))
if [[ "$PL_RC" -ne 0 && "$PL_OUT" == *"verdict=ci_ssh_key_root_teardown_preconditions_skipped"* && -z "$PL_LOG" ]]; then
  pass "WF.plan-teardown-false-precond: MODE=teardown with ok=false refuses with 0 terraform calls"
else
  fail "WF.plan-teardown-false-precond: rc=$PL_RC log='$PL_LOG'" "$(head -3 <<<"$PL_OUT")"
fi

for _bm in "" "bogus"; do
  _run_plan "bad-${_bm:-empty}" "$_bm" true
  cases=$((cases + 1))
  if [[ "$PL_RC" -ne 0 && "$PL_OUT" == *"verdict=ci_ssh_key_root_mode_invalid"* && -z "$PL_LOG" ]]; then
    pass "WF.plan-bad-mode.${_bm:-empty}: MODE='${_bm}' refuses (mode_invalid) with 0 terraform calls"
  else
    fail "WF.plan-bad-mode.${_bm:-empty}: rc=$PL_RC log='$PL_LOG'" "$(head -3 <<<"$PL_OUT")"
  fi
done

# allowlist (Guard 3)
run_allowlist() {  # <fixture-file> [show-rc] [post-rc] -> sets A_RC A_OUT A_GHO; $ALLOW_BODY overrides the body (self-test)
  local gho="$WORK/gho-$RANDOM"
  assert_fixture_dir "$gho"
  : > "$gho"
  A_OUT="$(cd "$WORK" && env PATH="$STUB:$PATH" FIXTURE="$1" STUB_SHOW_RC="${2:-0}" STUB_POST_RC="${3:-0}" RUNNER_TEMP="$WORK" \
             MODE="${ALLOW_MODE:-apply}" TEARDOWN_PRECONDITIONS_OK="${ALLOW_TP_OK:-}" \
             GITHUB_OUTPUT="$gho" bash -e "${ALLOW_BODY:-$WORK/allowlist.sh}" 2>&1)"
  A_RC=$?
  A_GHO="$(cat "$gho")"
}
ALLOW_VERDICTS_SEEN=""
SENT="SYNTHETIC-SENTINEL-not-a-key-0000"
fixture() {  # <name> <json-resource_changes-array> -> path
  local p="$WORK/fx-$1.json"
  printf '{"format_version":"1.2","variables":{"doppler_token_tf":{"value":"%s"}},"resource_changes":%s,"prior_state":{"values":{"root_module":{"resources":[{"values":{"private_key_openssh":"%s"}}]}}}}\n' \
    "$SENT" "$2" "$SENT" > "$p"
  printf '%s' "$p"
}
rc_entry() {  # <address> <actions-json> [extra top-level json members] [extra change json members]
  printf '{"address":"%s","mode":"managed"%s,"change":{"actions":%s,"after":{"value":"%s"}%s}}' \
    "$1" "${3:+,$3}" "$2" "$SENT" "${4:+,$4}"
}
ADDR_LIST="${WANT_ADDRS//,/ }"
all8() {  # <actions-json> [override-address override-actions]... [-- order: reverse]
  local acts="$1"; shift
  local out="" a act order="${ORDER:-}" list
  list="$ADDR_LIST"
  [[ "$order" == reverse ]] && list="$(tr ' ' '\n' <<<"$ADDR_LIST" | tac | paste -sd' ' -)"
  for a in $list; do
    act="$acts"
    local i=1
    while [[ $i -le $# ]]; do
      local k="${!i}"; local j=$((i + 1)); local v="${!j}"
      [[ "$k" == "$a" ]] && act="$v"
      i=$((i + 2))
    done
    out="${out:+$out,}$(rc_entry "$a" "$act")"
  done
  printf '[%s]' "$out"
}
_ok() {  # <case-id> <desc> <fixture> <want-changes>
  ALLOW_VERDICTS_SEEN="${ALLOW_VERDICTS_SEEN}ok
"
  run_allowlist "$3"
  cases=$((cases + 1))
  if [[ "$A_RC" -eq 0 && "${A_OUT%%$'\n'*}" == "verdict=ok" && "$A_GHO" == "changes=$4" && "$A_OUT" != *"$SENT"* ]]; then
    pass "$1: $2 -> verdict=ok changes=$4"
  else
    fail "$1: $2 -> expected verdict=ok changes=$4 (rc=$A_RC, output: $A_GHO)" "$(printf '%s' "$A_OUT" | head -3)"
  fi
}
_refused() {  # <case-id> <desc> <fixture> <verdict> [expected-line] [matrix-row] [show-rc] [post-rc]
  ALLOW_VERDICTS_SEEN="${ALLOW_VERDICTS_SEEN}$4
"
  [[ "${6:-}" == "row" ]] && declared=$((declared + 1))
  run_allowlist "$3" "${7:-0}" "${8:-0}"
  cases=$((cases + 1))
  if [[ "$A_RC" -ne 0 && "$A_OUT" == *"verdict=$4"* && ( -z "${5:-}" || "$A_OUT" == *"$5"* ) && "$A_OUT" != *"$SENT"* && -z "$A_GHO" ]]; then
    pass "$1: $2 -> refused verdict=$4"
    [[ "${6:-}" == "row" ]] && mutants=$((mutants + 1))
  else
    fail "$1: $2 -> expected refusal verdict=$4 (rc=$A_RC)" "$(printf '%s' "$A_OUT" | head -3)"
  fi
}

FX_CREATE="$(fixture create "$(all8 '["create"]')")"
: > "$WORK/fx-empty.json"

# VERDICT-HELPER SELF-TEST, both directions; reported via printf + exit, then every counter rolled back. It drives two
# STUB allowlist bodies (one accepting, one refusing), never the workflow's: a workflow regression is a normal FAIL row
# below, not an instrument FATAL here.
printf 'echo verdict=ok\necho changes=8 >>"$GITHUB_OUTPUT"\n' > "$WORK/st-allow-ok.sh"
printf 'echo "::error::verdict=ci_ssh_key_root_plan_unreadable"\nexit 1\n' > "$WORK/st-allow-refuse.sh"
printf 'echo "::error::verdict=ci_ssh_key_root_non_additive"\nexit 1\n' > "$WORK/st-allow-nonadd.sh"
_st_p=$passes; _st_f=$fails; _st_c=$cases; _st_m=$mutants; _st_d=$declared
_st_bad=""
ALLOW_BODY="$WORK/st-allow-ok.sh" _ok "SELFTEST.ok-green" "accepting stub" "$FX_CREATE" 8 >/dev/null
[[ "$passes" -eq $((_st_p + 1)) && "$fails" -eq "$_st_f" ]] || _st_bad="${_st_bad} ok-green"
ALLOW_BODY="$WORK/st-allow-refuse.sh" _ok "SELFTEST.ok-red" "refusing stub" "$FX_CREATE" 8 >/dev/null
[[ "$passes" -eq $((_st_p + 1)) && "$fails" -eq $((_st_f + 1)) ]] || _st_bad="${_st_bad} ok-red"
ALLOW_BODY="$WORK/st-allow-refuse.sh" _refused "SELFTEST.refused-green" "refusing stub" "$FX_CREATE" ci_ssh_key_root_plan_unreadable "" row >/dev/null
[[ "$passes" -eq $((_st_p + 2)) && "$fails" -eq $((_st_f + 1)) && "$mutants" -eq $((_st_m + 1)) && "$declared" -eq $((_st_d + 1)) ]] \
  || _st_bad="${_st_bad} refused-green"
ALLOW_BODY="$WORK/st-allow-ok.sh" _refused "SELFTEST.refused-red" "accepting stub" "$FX_CREATE" ci_ssh_key_root_plan_unreadable "" row >/dev/null
[[ "$passes" -eq $((_st_p + 2)) && "$fails" -eq $((_st_f + 2)) && "$mutants" -eq $((_st_m + 1)) && "$declared" -eq $((_st_d + 2)) ]] \
  || _st_bad="${_st_bad} refused-red"
# A refusal with the wrong verdict is not the expected refusal: _refused must read the verdict text, not the rc alone.
ALLOW_BODY="$WORK/st-allow-nonadd.sh" _refused "SELFTEST.refused-wrong-verdict" "non_additive stub" "$FX_CREATE" ci_ssh_key_root_plan_unreadable >/dev/null
[[ "$passes" -eq $((_st_p + 2)) && "$fails" -eq $((_st_f + 3)) && "$mutants" -eq $((_st_m + 1)) && "$declared" -eq $((_st_d + 2)) ]] \
  || _st_bad="${_st_bad} refused-wrong-verdict"
[[ "$cases" -eq $((_st_c + 5)) ]] || _st_bad="${_st_bad} cases"
if [[ -n "$_st_bad" ]]; then
  printf '\n[FATAL] verdict-helper self-test: _ok/_refused mis-recorded:%s (passes %d->%d, fails %d->%d, mutants %d->%d, declared %d->%d).\n' \
    "$_st_bad" "$_st_p" "$passes" "$_st_f" "$fails" "$_st_m" "$mutants" "$_st_d" "$declared" >&2
  exit 1
fi
passes=$_st_p; fails=$_st_f; cases=$_st_c; mutants=$_st_m; declared=$_st_d
ALLOW_VERDICTS_SEEN=""

# must-PASS
_ok "G3.pass-create-shuffled" "the full create set of eight, in reverse order" "$(ORDER=reverse; fixture createrev "$(ORDER=reverse all8 '["create"]')")" 8
_ok "G3.pass-noop" "an all-no-op plan" "$(fixture noop "$(all8 '["no-op"]')")" 0
_ok "G3.pass-partial-rerun" "a re-run after a partial apply (no-op x5, create x3)" \
  "$(fixture partial "$(all8 '["no-op"]' doppler_secret.ci_ssh_access_token_id '["create"]' doppler_secret.ci_ssh_access_token_secret '["create"]' cloudflare_zero_trust_access_policy.ci_ssh_service_token '["create"]')")" 3
# must-ABORT (Guard 3 rows 1-7)
_refused "G3.fixture-update" "one create, then an update of doppler_secret.deploy_ssh_private_key (second member)" \
  "$(fixture update "[$(rc_entry tls_private_key.ci_ssh '["create"]'),$(rc_entry doppler_secret.deploy_ssh_private_key '["update"]')]")" \
  ci_ssh_key_root_non_additive "refused doppler_secret.deploy_ssh_private_key update" row
_refused "G3.fixture-replace" "a delete-create of tls_private_key.ci_ssh" \
  "$(fixture replace "$(all8 '["no-op"]' tls_private_key.ci_ssh '["delete","create"]')")" \
  ci_ssh_key_root_non_additive "refused tls_private_key.ci_ssh delete,create" row
_refused "G3.fixture-forget" "a forget of doppler_project.ci_ssh" \
  "$(fixture forget "$(all8 '["no-op"]' doppler_project.ci_ssh '["forget"]')")" \
  ci_ssh_key_root_non_additive "refused doppler_project.ci_ssh forget" row
_refused "G3.fixture-undeclared" "a create of an undeclared address" \
  "$(fixture undeclared "[$(rc_entry tls_private_key.ci_ssh '["create"]'),$(rc_entry doppler_secret.extra '["create"]')]")" \
  ci_ssh_key_root_non_additive "refused doppler_secret.extra create" row
_refused "G3.fixture-data-read" "a data source read (undeclared address)" \
  "$(fixture dataread "[$(rc_entry data.cloudflare_accounts.x '["read"]')]")" \
  ci_ssh_key_root_non_additive "refused data.cloudflare_accounts.x read"
_refused "G3.fixture-empty" "an empty plan JSON (an unreadable plan is not an empty plan)" "$WORK/fx-empty.json" \
  ci_ssh_key_root_plan_unreadable "" row
printf 'not json {' > "$WORK/fx-garbage.json"
_refused "G3.fixture-garbage" "an unparseable plan JSON" "$WORK/fx-garbage.json" ci_ssh_key_root_plan_unreadable "" row
_refused "G3.fixture-showfail" "terraform show exits non-zero" "$FX_CREATE" ci_ssh_key_root_plan_unreadable "" "" 3
_refused "G3.fixture-show-prints-then-fails" "terraform show prints a full create plan, then exits non-zero" "$FX_CREATE" \
  ci_ssh_key_root_plan_unreadable "(rc=3,0: terraform show, then jq)" "" 0 3
printf '{"format_version":"1.2","resource_changes":[]}\n' > "$WORK/fx-norc.json"
_refused "G3.fixture-no-changes" "a plan document whose resource_changes list is empty" "$WORK/fx-norc.json" \
  ci_ssh_key_root_plan_unreadable "is not one plan document"
printf '{"resource_changes":[%s]}\n' "$(rc_entry tls_private_key.ci_ssh '["create"]')" > "$WORK/fx-nofv.json"
_refused "G3.fixture-no-format-version" "an object with no format_version (not a plan document)" "$WORK/fx-nofv.json" \
  ci_ssh_key_root_plan_unreadable "is not one plan document"
_refused "G3.fixture-importing" "a no-op carrying change.importing (an import adopting a live object)" \
  "$(fixture importing "$(all8 '["no-op"]' | sed 's|"address":"doppler_project.ci_ssh","mode":"managed","change":{"actions":\["no-op"\]|&,"importing":{"id":"SYNTH-ID"}|')")" \
  ci_ssh_key_root_non_additive "refused doppler_project.ci_ssh no-op importing" row
_refused "G3.fixture-moved" "a no-op whose previous_address is outside the declared set" \
  "$(fixture moved "[$(rc_entry tls_private_key.ci_ssh '["no-op"]' '"previous_address":"tls_private_key.old"')]")" \
  ci_ssh_key_root_non_additive "refused tls_private_key.ci_ssh no-op moved" row
_refused "G3.fixture-moved-within" "a no-op whose previous_address is another declared address (any move is refused)" \
  "$(fixture movedin "[$(rc_entry doppler_secret.deploy_ssh_private_key '["no-op"]' '"previous_address":"doppler_secret.ci_ssh_access_token_id"')]")" \
  ci_ssh_key_root_non_additive "refused doppler_secret.deploy_ssh_private_key no-op moved" row
_refused "G3.fixture-apply-delete" "apply mode refuses a delete of tls_private_key.ci_ssh" \
  "$(fixture applydel "$(all8 '["no-op"]' tls_private_key.ci_ssh '["delete"]')")" \
  ci_ssh_key_root_non_additive "refused tls_private_key.ci_ssh delete"
ALLOW_MODE="bogus" _refused "G3.fixture-mode-invalid" "invalid MODE refuses before grading plan" \
  "$FX_CREATE" ci_ssh_key_root_mode_invalid ""
ALLOW_MODE="teardown" ALLOW_TP_OK="" _refused "G3.fixture-teardown-no-precond" "teardown mode without TEARDOWN_PRECONDITIONS_OK=true refuses" \
  "$(fixture tddelall "$(all8 '["delete"]')")" ci_ssh_key_root_teardown_preconditions_skipped ""

# Teardown mode allowlist cases (TS5)
ALLOW_MODE="teardown" ALLOW_TP_OK="true" _ok "G3.pass-teardown-all8" "teardown full 8-delete set" \
  "$(fixture tdall8 "$(all8 '["delete"]')")" 8
ALLOW_MODE="teardown" ALLOW_TP_OK="true" _ok "G3.pass-teardown-partial" "teardown partial (3 delete + 5 no-op, reversed)" \
  "$(ORDER=reverse; fixture tdpart "$(ORDER=reverse all8 '["no-op"]' doppler_project.ci_ssh '["delete"]' tls_private_key.ci_ssh '["delete"]' cloudflare_zero_trust_access_policy.ci_ssh_service_token '["delete"]')")" 3
ALLOW_MODE="teardown" ALLOW_TP_OK="true" _refused "G3.fixture-teardown-all-noop" "teardown all-no-op plan refused with 2nd detail line" \
  "$(fixture tdnoop "$(all8 '["no-op"]')")" \
  ci_ssh_key_root_non_additive "refused all-no-op teardown plan (0 deletes)" row
ALLOW_MODE="teardown" ALLOW_TP_OK="true" _refused "G3.fixture-teardown-create" "teardown refuses a create" \
  "$(fixture tdcreate "[$(rc_entry tls_private_key.ci_ssh '["delete"]'),$(rc_entry doppler_secret.deploy_ssh_private_key '["create"]')]")" \
  ci_ssh_key_root_non_additive "refused doppler_secret.deploy_ssh_private_key create" row
ALLOW_MODE="teardown" ALLOW_TP_OK="true" _refused "G3.fixture-teardown-update" "teardown refuses an update" \
  "$(fixture tdupdate "[$(rc_entry tls_private_key.ci_ssh '["delete"]'),$(rc_entry doppler_secret.deploy_ssh_private_key '["update"]')]")" \
  ci_ssh_key_root_non_additive "refused doppler_secret.deploy_ssh_private_key update"
ALLOW_MODE="teardown" ALLOW_TP_OK="true" _refused "G3.fixture-teardown-delete-create" "teardown refuses delete,create replace" \
  "$(fixture tddelcr "$(all8 '["delete"]' tls_private_key.ci_ssh '["delete","create"]')")" \
  ci_ssh_key_root_non_additive "refused tls_private_key.ci_ssh delete,create"
ALLOW_MODE="teardown" ALLOW_TP_OK="true" _refused "G3.fixture-teardown-create-delete" "teardown refuses create,delete replace" \
  "$(fixture tdcrdel "$(all8 '["delete"]' cloudflare_zero_trust_access_service_token.ci_ssh '["create","delete"]')")" \
  ci_ssh_key_root_non_additive "refused cloudflare_zero_trust_access_service_token.ci_ssh create,delete"
ALLOW_MODE="teardown" ALLOW_TP_OK="true" _refused "G3.fixture-teardown-forget" "teardown refuses forget" \
  "$(fixture tdforget "$(all8 '["delete"]' doppler_project.ci_ssh '["forget"]')")" \
  ci_ssh_key_root_non_additive "refused doppler_project.ci_ssh forget"
ALLOW_MODE="teardown" ALLOW_TP_OK="true" _refused "G3.fixture-teardown-undeclared" "teardown refuses undeclared address" \
  "$(fixture tdundecl "[$(rc_entry tls_private_key.ci_ssh '["delete"]'),$(rc_entry doppler_secret.extra '["delete"]')]")" \
  ci_ssh_key_root_non_additive "refused doppler_secret.extra delete"
ALLOW_MODE="teardown" ALLOW_TP_OK="true" _refused "G3.fixture-teardown-importing" "teardown refuses importing" \
  "$(fixture tdimp "$(all8 '["delete"]' | sed 's|"address":"doppler_project.ci_ssh","mode":"managed","change":{"actions":\["delete"\]|&,"importing":{"id":"SYNTH-ID"}|')")" \
  ci_ssh_key_root_non_additive "refused doppler_project.ci_ssh delete importing"
ALLOW_MODE="teardown" ALLOW_TP_OK="true" _refused "G3.fixture-teardown-moved" "teardown refuses moved previous_address" \
  "$(fixture tdmov "[$(rc_entry tls_private_key.ci_ssh '["delete"]' '"previous_address":"tls_private_key.old"')]")" \
  ci_ssh_key_root_non_additive "refused tls_private_key.ci_ssh delete moved"
ALLOW_MODE="teardown" ALLOW_TP_OK="true" _refused "G3.fixture-teardown-empty-rc" "teardown refuses empty resource_changes" \
  "$WORK/fx-norc.json" ci_ssh_key_root_plan_unreadable "is not one plan document"
ALLOW_MODE="teardown" ALLOW_TP_OK="true" _refused "G3.fixture-teardown-show-post-fail" "teardown refuses non-zero terraform show PIPESTATUS" \
  "$(fixture tdpostfail "$(all8 '["delete"]')")" ci_ssh_key_root_plan_unreadable "(rc=3,0: terraform show, then jq)" "" 0 3

cases=$((cases + 1))
_av_seen="$(printf '%s' "$ALLOW_VERDICTS_SEEN" | sed '/^$/d' | sort -u | paste -sd, -)"
_av_emitted="$(fact "$WF_FACTS" ALLOW_VERDICTS)"
if [[ -n "$_av_emitted" && "$_av_seen" == "$_av_emitted" ]]; then
  pass "G3.allowlist-verdicts-reachable: every verdict the allowlist emits is driven here, and none driven that it cannot emit"
else
  fail "G3.allowlist-verdicts-reachable: emitted and driven verdict names differ" "emitted=${_av_emitted:-<none>} driven=${_av_seen:-<none>}"
fi

# publish: exactly two marker lines on stdout and in the step summary; nothing else from state.
KEYDIR="$WORK/key"; mkdir -p "$KEYDIR"
ssh-keygen -q -t ed25519 -N '' -C '' -f "$KEYDIR/k" >/dev/null 2>&1
_pub="$(cut -d' ' -f1-2 "$KEYDIR/k.pub")"
_fp="$(ssh-keygen -l -E sha256 -f "$KEYDIR/k.pub" | awk '{print $2}')"
jq -n --arg pub "$_pub" --arg fp "$_fp" --arg s "$SENT" '{format_version:"1.0",values:{root_module:{resources:[
  {address:"tls_private_key.ci_ssh",values:{public_key_openssh:($pub + "\n"),public_key_fingerprint_sha256:$fp,private_key_openssh:$s}},
  {address:"doppler_secret.deploy_ssh_private_key",values:{value:$s}}]}}}' > "$WORK/state.json"
_pubrun() {  # <changes> [state-post-rc] -> P_RC P_OUT P_SUM
  local sum="$WORK/sum-$RANDOM"; : > "$sum"
  P_OUT="$(cd "$WORK" && env PATH="$STUB:$PATH" STATE_FIXTURE="$WORK/state.json" STUB_POST_RC="${2:-0}" CHANGES="$1" GITHUB_STEP_SUMMARY="$sum" \
             bash -e "$WORK/publish.sh" 2>&1)"
  P_RC=$?
  P_SUM="$(cat "$sum")"
}
_want_pub="SOLEUR_CI_SSH_KEY_ROOT_PUBKEY=${_pub}"
_pubrun 8
cases=$((cases + 1))
if [[ "$P_RC" -eq 0 && "$P_OUT" == "${_want_pub}"$'\n'"SOLEUR_CI_SSH_KEY_ROOT_APPLY result=applied fingerprint=${_fp}" \
      && "$P_SUM" == "$P_OUT" && "$(fact "$WF_FACTS" PUBLISH_ENV)" == "1" ]]; then
  pass "WF.publish-exact: after an applied plan it prints exactly the PUBKEY and APPLY result=applied lines (log and summary), read from state"
else
  fail "WF.publish-exact: the publish output is not exactly the two marker lines (rc=$P_RC env=$(fact "$WF_FACTS" PUBLISH_ENV))" "$(head -c 400 <<<"$P_OUT")"
fi
_pubrun 0
cases=$((cases + 1))
if [[ "$P_RC" -eq 0 && "$P_OUT" == "${_want_pub}"$'\n'"SOLEUR_CI_SSH_KEY_ROOT_APPLY result=noop fingerprint=${_fp}" && "$P_OUT" != *"$SENT"* ]]; then
  pass "WF.publish-noop: after a no-op plan it prints result=noop"
else
  fail "WF.publish-noop: rc=$P_RC" "$(head -c 400 <<<"$P_OUT")"
fi
_pubrun ""
cases=$((cases + 1))
if [[ "$P_RC" -ne 0 && "$P_OUT" == *"verdict=ci_ssh_key_root_publish_refused"* && "$P_OUT" != *"$SENT"* ]]; then
  pass "WF.publish-refuses: a missing changes count refuses (verdict=ci_ssh_key_root_publish_refused)"
else
  fail "WF.publish-refuses: rc=$P_RC" "$(head -c 400 <<<"$P_OUT")"
fi
_pubrun 8 1
cases=$((cases + 1))
if [[ "$P_RC" -ne 0 && "$P_OUT" == *"verdict=ci_ssh_key_root_publish_refused reason=state_read_failed"* && "$P_OUT" != *"SOLEUR_CI_SSH_KEY_ROOT_"* \
      && -z "$P_SUM" && "$P_OUT" != *"$SENT"* ]]; then
  pass "WF.publish-state-fail: terraform show printing the state, then failing, refuses (reason=state_read_failed); no marker line"
else
  fail "WF.publish-state-fail: rc=$P_RC" "$(head -c 400 <<<"$P_OUT")"
fi

# verify-teardown (TS6): strict empty-state verification; emits SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN only on verified empty state.
_vtrun() {  # <label> <state-json> <changes> [post-rc] -> VT_RC VT_OUT VT_SUM
  local lbl="$1" json="$2" chg="$3" prc="${4:-0}"
  local sf="$WORK/vt-state-$lbl.json" sum="$WORK/vt-sum-$lbl"
  printf '%s\n' "$json" > "$sf"
  : > "$sum"
  VT_OUT="$(cd "$WORK" && env PATH="$STUB:$PATH" STATE_FIXTURE="$sf" STUB_POST_RC="$prc" CHANGES="$chg" GITHUB_STEP_SUMMARY="$sum" \
              bash -e "$WORK/verify-teardown.sh" 2>&1)"
  VT_RC=$?
  VT_SUM="$(cat "$sum")"
}
_vtrun omitted-values '{"format_version":"1.0"}' 8
cases=$((cases + 1))
if [[ "$VT_RC" -eq 0 && "$VT_OUT" == "SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN result=destroyed deleted=8 remaining=0" && "$VT_SUM" == "$VT_OUT" ]]; then
  pass "WF.verify-teardown-omitted-values: omitted .values passes and emits exact SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN marker"
else
  fail "WF.verify-teardown-omitted-values: rc=$VT_RC out='$VT_OUT' sum='$VT_SUM'"
fi

_vtrun empty-root '{"format_version":"1.0","values":{"outputs":{},"root_module":{"resources":[],"child_modules":[]}}}' 3
cases=$((cases + 1))
if [[ "$VT_RC" -eq 0 && "$VT_OUT" == "SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN result=destroyed deleted=3 remaining=0" && "$VT_SUM" == "$VT_OUT" ]]; then
  pass "WF.verify-teardown-empty-root: empty root_module & outputs passes and emits deleted=3 remaining=0"
else
  fail "WF.verify-teardown-empty-root: rc=$VT_RC out='$VT_OUT' sum='$VT_SUM'"
fi

_vtrun rem-res '{"format_version":"1.0","values":{"root_module":{"resources":[{"address":"tls_private_key.ci_ssh"}]}}}' 7
cases=$((cases + 1))
if [[ "$VT_RC" -ne 0 && "$VT_OUT" == *"verdict=ci_ssh_key_root_teardown_incomplete"* && -z "$VT_SUM" ]]; then
  pass "WF.verify-teardown-remaining-resource: remaining resource refuses (teardown_incomplete)"
else
  fail "WF.verify-teardown-remaining-resource: rc=$VT_RC" "$(head -3 <<<"$VT_OUT")"
fi

_vtrun rem-child '{"format_version":"1.0","values":{"root_module":{"resources":[],"child_modules":[{"address":"module.x"}]}}}' 8
cases=$((cases + 1))
if [[ "$VT_RC" -ne 0 && "$VT_OUT" == *"verdict=ci_ssh_key_root_teardown_incomplete"* && -z "$VT_SUM" ]]; then
  pass "WF.verify-teardown-remaining-child: non-empty child_modules refuses (teardown_incomplete)"
else
  fail "WF.verify-teardown-remaining-child: rc=$VT_RC" "$(head -3 <<<"$VT_OUT")"
fi

_vtrun rem-out '{"format_version":"1.0","values":{"outputs":{"k":{"value":"v"}},"root_module":{"resources":[]}}}' 8
cases=$((cases + 1))
if [[ "$VT_RC" -ne 0 && "$VT_OUT" == *"verdict=ci_ssh_key_root_teardown_incomplete"* && -z "$VT_SUM" ]]; then
  pass "WF.verify-teardown-remaining-outputs: non-empty .values.outputs refuses (teardown_incomplete)"
else
  fail "WF.verify-teardown-remaining-outputs: rc=$VT_RC" "$(head -3 <<<"$VT_OUT")"
fi

_vtrun plan-json '{"format_version":"1.2","planned_values":{}}' 8
cases=$((cases + 1))
if [[ "$VT_RC" -ne 0 && "$VT_OUT" == *"verdict=ci_ssh_key_root_teardown_verify_failed"* && -z "$VT_SUM" ]]; then
  pass "WF.verify-teardown-plan-json: plan JSON (planned_values) masquerade refuses"
else
  fail "WF.verify-teardown-plan-json: rc=$VT_RC" "$(head -3 <<<"$VT_OUT")"
fi

for _vbad in \
  'configuration|{"format_version":"1.0","configuration":{}}' \
  'prior-state|{"format_version":"1.0","prior_state":{}}' \
  'errored|{"format_version":"1.0","errored":true}' \
  'values-null|{"format_version":"1.0","values":null}' \
  'garbage|not json {'; do
  IFS='|' read -r _vlbl _vjson <<<"$_vbad"
  _vtrun "bad-${_vlbl}" "$_vjson" 8
  cases=$((cases + 1))
  if [[ "$VT_RC" -ne 0 && "$VT_OUT" == *"verdict=ci_ssh_key_root_teardown_verify_failed"* && -z "$VT_SUM" ]]; then
    pass "WF.verify-teardown-bad.${_vlbl}: refuses (teardown_verify_failed)"
  else
    fail "WF.verify-teardown-bad.${_vlbl}: rc=$VT_RC" "$(head -3 <<<"$VT_OUT")"
  fi
done

_vtrun show-fail '{"format_version":"1.0"}' 8 3
cases=$((cases + 1))
if [[ "$VT_RC" -ne 0 && "$VT_OUT" == *"verdict=ci_ssh_key_root_teardown_verify_failed reason=state_read_failed"* && -z "$VT_SUM" ]]; then
  pass "WF.verify-teardown-show-fail: non-zero terraform show PIPESTATUS refuses (state_read_failed)"
else
  fail "WF.verify-teardown-show-fail: rc=$VT_RC" "$(head -3 <<<"$VT_OUT")"
fi

for _vc in "0" ""; do
  _vtrun "chg-${_vc:-empty}" '{"format_version":"1.0"}' "$_vc"
  cases=$((cases + 1))
  if [[ "$VT_RC" -ne 0 && "$VT_OUT" == *"verdict=ci_ssh_key_root_teardown_verify_failed reason=changes_invalid"* && -z "$VT_SUM" ]]; then
    pass "WF.verify-teardown-changes.${_vc:-empty}: CHANGES='${_vc}' refuses (changes_invalid)"
  else
    fail "WF.verify-teardown-changes.${_vc:-empty}: rc=$VT_RC" "$(head -3 <<<"$VT_OUT")"
  fi
done

# ── 4. MUTATION BATTERY (parent run only) ──────────────────────────────────────────
MUTANT=""
mutate() {  # <name> <src-file> <want del/add> <sed-expr | new content> [root|rootnew] -> sets MUTANT (file, or dir)
  local name="$1" src="$2" want="$3" expr="$4" kind="${5:-}"
  local dst target del add
  declared=$((declared + 1))
  if [[ -z "$kind" ]]; then
    dst="$WORK/mut-$name-$(basename "$src")"
    cp "$src" "$dst" || { printf '[FATAL] mutation copy failed for %s\n' "$name" >&2; exit 2; }
    target="$dst"; MUTANT="$dst"
  else
    dst="$WORK/mut-$name"
    mkdir -p "$dst"
    assert_fixture_dir "$CSK_DIR"
    cp "$CSK_DIR"/*.tf "$CSK_DIR"/.terraform.lock.hcl "$dst"/ || { printf '[FATAL] root copy failed\n' >&2; exit 2; }
    target="$dst/$(basename "$src")"; MUTANT="$dst"
  fi
  if [[ "$kind" == rootnew ]]; then
    # A NEW file the root does not have: its content is the row's text, and the landing check diffs it against nothing.
    [[ ! -e "$src" ]] || { printf '[FATAL] %s: %s already exists\n' "$name" "$src" >&2; exit 2; }
    printf '%s\n' "$expr" > "$target"; src=/dev/null
  else
    sed -i "$expr" "$target" || { printf '[FATAL] sed failed for %s\n' "$name" >&2; exit 2; }
  fi
  del=$(diff "$src" "$target" | grep -c '^<' || true)
  add=$(diff "$src" "$target" | grep -c '^>' || true)
  cases=$((cases + 1))
  if [[ "$del/$add" == "$want" ]]; then
    pass "MUT.$name: edit landed on exactly $want (deleted/added) line(s) of a pristine copy"
    return 0
  fi
  fail "MUT.$name: edit landed on $del/$add line(s), want $want" "sed [$expr] — the row would not test what its title says"
  return 1
}

expect_red() {  # <name> <case-id or FATAL:<text>> <VAR=path>...
  local name="$1" id="$2"; shift 2
  local out rc hit=0
  out="$(env CSK_CHILD=1 "$@" bash "$SELF" 2>&1)"
  rc=$?
  if [[ "$id" == FATAL:* ]]; then
    grep -qF "[FATAL] ${id#FATAL:}" <<<"$out" && hit=1
  else
    grep -qE "^  FAIL ${id//./\\.}:" <<<"$out" && hit=1
  fi
  cases=$((cases + 1))
  if [[ "$rc" -ne 0 && "$hit" -eq 1 ]]; then
    pass "MUT.$name: ${id} went RED"
    mutants=$((mutants + 1))
  else
    fail "MUT.$name: ${id} did NOT go RED (rc=$rc)" "$(grep -E '^  FAIL|FATAL' <<<"$out" | head -3)"
  fi
}

if [[ "$CHILD" != "1" ]]; then
  # CONTROL: pristine copies through every override must stay fully green.
  mkdir -p "$WORK/ctl-root"
  assert_fixture_dir "$CSK_DIR"
  cp "$CSK_DIR"/*.tf "$CSK_DIR"/.terraform.lock.hcl "$WORK/ctl-root/"
  cp "$WF" "$WORK/ctl-wf.yml"; cp "$APPLY_WF" "$WORK/ctl-apply.yml"; cp "$TUNNEL_TF" "$WORK/ctl-tunnel.tf"
  _ctl_out="$(env CSK_CHILD=1 CSK_ROOT_DIR="$WORK/ctl-root" CSK_WORKFLOW="$WORK/ctl-wf.yml" CSK_APPLY_WF="$WORK/ctl-apply.yml" \
                CSK_TUNNEL_TF="$WORK/ctl-tunnel.tf" bash "$SELF" 2>&1)"
  _ctl_rc=$?
  cases=$((cases + 1))
  if [[ "$_ctl_rc" -eq 0 ]] && grep -qE '^=== ci-ssh-key-root: [0-9]+ passed, 0 failed, 0 skipped ===$' <<<"$_ctl_out"; then
    pass "MUT.control: unmutated copies through every override run fully green"
  else
    fail "MUT.control: the unmutated child run is not green (rc=$_ctl_rc)" "$(grep -E '^  FAIL|FATAL' <<<"$_ctl_out" | head -3)"
  fi

  # EXPECT_RED SELF-TEST (H2), three directions; reported via printf + exit, then every counter rolled back. On the
  # pristine workflow copy it must NOT count as RED; on M8's mutant (if: always() on the allowlist) it MUST; and on that
  # mutant with a row id the mutant does not red, it must NOT.
  sed 's/^        id: allowlist$/&\n        if: always()/' "$WORK/ctl-wf.yml" > "$WORK/st-red-wf.yml"
  _st_p=$passes; _st_f=$fails; _st_c=$cases; _st_m=$mutants
  _st_bad=""
  expect_red st-pristine WF.allowlist-gates-apply CSK_WORKFLOW="$WORK/ctl-wf.yml" >/dev/null
  [[ "$passes" -eq "$_st_p" && "$fails" -eq $((_st_f + 1)) && "$mutants" -eq "$_st_m" ]] || _st_bad="${_st_bad} pristine-counted-red"
  expect_red st-mutant WF.allowlist-gates-apply CSK_WORKFLOW="$WORK/st-red-wf.yml" >/dev/null
  [[ "$passes" -eq $((_st_p + 1)) && "$fails" -eq $((_st_f + 1)) && "$mutants" -eq $((_st_m + 1)) ]] || _st_bad="${_st_bad} mutant-not-red"
  # A WRONG row id against the same mutant (it reds WF.allowlist-gates-apply and WF.fail-loud, never WF.bans) must NOT count.
  expect_red st-wrong-id WF.bans CSK_WORKFLOW="$WORK/st-red-wf.yml" >/dev/null
  [[ "$passes" -eq $((_st_p + 1)) && "$fails" -eq $((_st_f + 2)) && "$mutants" -eq $((_st_m + 1)) ]] || _st_bad="${_st_bad} wrong-id-counted-red"
  [[ "$cases" -eq $((_st_c + 3)) && "$(diff "$WORK/ctl-wf.yml" "$WORK/st-red-wf.yml" | grep -c '^>')" -eq 1 ]] || _st_bad="${_st_bad} cases-or-landing"
  if [[ -n "$_st_bad" ]]; then
    printf '\n[FATAL] expect_red self-test:%s (passes %d->%d, fails %d->%d, mutants %d->%d).\n' \
      "$_st_bad" "$_st_p" "$passes" "$_st_f" "$fails" "$_st_m" "$mutants" >&2
    exit 1
  fi
  passes=$_st_p; fails=$_st_f; cases=$_st_c; mutants=$_st_m

  # P1 must-PASS: every resource in ONE file, in reverse block order, with an extra comment block and doubled blank lines.
  mkdir -p "$WORK/p1-root"
  assert_fixture_dir "$CSK_DIR"
  cp "$CSK_DIR"/.terraform.lock.hcl "$WORK/p1-root/"
  python3 -I - "$CSK_DIR" "$WORK/p1-root/all.tf" <<'PY'
import glob, os, re, sys
src, dst = sys.argv[1], sys.argv[2]
blocks = []
for p in sorted(glob.glob(os.path.join(src, "*.tf"))):
    text = open(p).read()
    cur, depth = [], 0
    for line in text.splitlines():
        if depth == 0 and not cur and (not line.strip() or line.lstrip().startswith("#")):
            continue
        cur.append(line)
        depth += line.count("{") - line.count("}")
        if depth == 0 and cur:
            blocks.append("\n".join(cur)); cur = []
out = "/* P1 must-PASS fixture: reordered */\n# extra comment block\n# second line\n\n\n"
out += "\n\n\n".join(reversed(blocks)) + "\n"
open(dst, "w").write(out)
PY
  _p1_out="$(env CSK_CHILD=1 CSK_ROOT_DIR="$WORK/p1-root" bash "$SELF" 2>&1)"; _p1_rc=$?
  cases=$((cases + 1))
  if [[ "$_p1_rc" -eq 0 ]] && grep -qE '^=== ci-ssh-key-root: [0-9]+ passed, 0 failed, 0 skipped ===$' <<<"$_p1_out"; then
    pass "MUT.P1-reorder (must-PASS): the root as one reordered file with extra comments and whitespace stays green"
  else
    fail "MUT.P1-reorder (must-PASS): the reordered root is not green (rc=$_p1_rc)" "$(grep -E '^  FAIL|FATAL' <<<"$_p1_out" | head -3)"
  fi

  # M1 output in a NEW file extra.tf
  if mutate extra-tf-output "$CSK_DIR/extra.tf" "0/1" 'output "x" { value = tls_private_key.ci_ssh.public_key_openssh }' rootnew; then
    expect_red extra-tf-output ROOT.census CSK_ROOT_DIR="$MUTANT"
  fi
  # M2 (inverse for PR A) prevent_destroy re-added to doppler_secret.ci_ssh_access_token_secret
  if mutate pd-token-secret "$CSK_DIR/access.tf" "0/3" '/^resource "doppler_secret" "ci_ssh_access_token_secret"/,/^}/{s/^  visibility = "masked"$/&\n  lifecycle {\n    prevent_destroy = true\n  }/}' root; then
    expect_red pd-token-secret ROOT.prevent-destroy.doppler_secret.ci_ssh_access_token_secret CSK_ROOT_DIR="$MUTANT"
  fi
  # M3 bucket literal
  if mutate backend-bucket "$CSK_DIR/main.tf" "0/1" 's|^    key  *= "web-platform/ci-ssh-key-root/terraform.tfstate"$|    bucket                      = "soleur-terraform-state"\n&|' root; then
    expect_red backend-bucket ROOT.backend CSK_ROOT_DIR="$MUTANT"
  fi
  # M4 project = "soleur" on one doppler_secret
  if mutate secret-project "$CSK_DIR/key.tf" "1/1" '/^resource "doppler_secret" "deploy_ssh_private_key"/,/^}/ s/^  project    = doppler_project\.ci_ssh\.name$/  project    = "soleur"/' root; then
    expect_red secret-project ROOT.narrow-project CSK_ROOT_DIR="$MUTANT"
  fi
  # M5 rename the key
  if mutate key-rename "$CSK_DIR/key.tf" "1/1" 's/^resource "tls_private_key" "ci_ssh" {$/resource "tls_private_key" "ci_ssh_v2" {/' root; then
    expect_red key-rename ROOT.address-set CSK_ROOT_DIR="$MUTANT"
  fi
  # M6 push trigger
  if mutate push-trigger "$WF" "0/2" 's/^  workflow_dispatch:$/  push:\n    branches: [main]\n  workflow_dispatch:/'; then
    expect_red push-trigger WF.dispatch-only CSK_WORKFLOW="$MUTANT"
  fi
  # M7 environment
  if mutate env-renamed "$WF" "1/1" "s/^    environment: ${WANT_ENV}\$/    environment: infra-privileged/"; then
    expect_red env-renamed WF.apply-gate CSK_WORKFLOW="$MUTANT"
  fi
  # M8 if: always() on the allowlist step
  if mutate allowlist-always "$WF" "0/1" 's/^        id: allowlist$/&\n        if: always()/'; then
    expect_red allowlist-always WF.allowlist-gates-apply CSK_WORKFLOW="$MUTANT"
  fi
  # M9 the publish jq prints .values whole (scoped strictly to id: publish)
  if mutate publish-values "$WF" "1/1" '/^        id: publish$/,/^      - name:/ s/^          state="\$(terraform show -json | jq -c .*$/          state="$(terraform show -json | jq -c ".values")"/' ; then
    expect_red publish-values WF.publish-exact CSK_WORKFLOW="$MUTANT"
  fi
  # M10 ROOT_DIR at an empty directory (own dispatch: zero files is a FATAL, not a pass)
  declared=$((declared + 1)); mkdir -p "$WORK/empty-root"
  expect_red empty-root "FATAL:root census scanned 0" CSK_ROOT_DIR="$WORK/empty-root"
  # M11 the token-id secret wired to .id
  if mutate token-id-uuid "$CSK_DIR/access.tf" "1/1" 's/^  value      = cloudflare_zero_trust_access_service_token\.ci_ssh\.client_id$/  value      = cloudflare_zero_trust_access_service_token.ci_ssh.id/' root; then
    expect_red token-id-uuid ROOT.token-secrets CSK_ROOT_DIR="$MUTANT"
  fi
  # M12 the three explicit reads replaced by a bulk doppler run
  if mutate bulk-read "$WF" "1/1" 's/^          cf_api_token="\$(doppler secrets get CF_API_TOKEN -p soleur -c prd_terraform --plain 2>\/dev\/null)" || unreadable CF_API_TOKEN "\$?"$/          cf_api_token="$(doppler run -p soleur -c prd_terraform --name-transformer tf-var -- printenv TF_VAR_cf_api_token)" || unreadable CF_API_TOKEN "$?"/'; then
    expect_red bulk-read WF.inputs-explicit CSK_WORKFLOW="$MUTANT"
  fi
  # M13 output in a NEW extra.tf.json
  if mutate extra-tfjson-output "$CSK_DIR/extra.tf.json" "0/1" '{"output": {"x": {"value": "${tls_private_key.ci_ssh.public_key_openssh}"}}}' rootnew; then
    expect_red extra-tfjson-output ROOT.closed-world CSK_ROOT_DIR="$MUTANT"
  fi
  # M14 an auto-loaded tfvars file
  if mutate auto-tfvars "$CSK_DIR/ci.auto.tfvars" "0/1" 'cf_zone_id = "fedcba9876543210fedcba9876543210"' rootnew; then
    expect_red auto-tfvars ROOT.closed-world CSK_ROOT_DIR="$MUTANT"
  fi
  # M15 apply step's working-directory removed, defaults.run.working-directory set instead
  if mutate defaults-wd "$WF" "1/3" '/^      - name: Terraform apply (saved plan, gated)$/,/run: |/{/^        working-directory: \${{ env.CI_SSH_KEY_DIR }}$/d}; s/^    timeout-minutes: 20$/&\n    defaults:\n      run:\n        working-directory: apps\/web-platform\/infra\/ci-ssh-key-root/'; then
    expect_red defaults-wd WF.per-step-wd CSK_WORKFLOW="$MUTANT"
  fi
  # M16 the policy includes a literal token UUID
  if mutate policy-literal "$CSK_DIR/access.tf" "1/1" 's/^    service_token = \[cloudflare_zero_trust_access_service_token\.ci_ssh\.id\]$/    service_token = ["00000000-1111-2222-3333-444444444444"]/' root; then
    expect_red policy-literal ROOT.policy-own-token CSK_ROOT_DIR="$MUTANT"
  fi
  # M17 the apply-refusals.sh source dropped from the init step
  if mutate no-env-refusal "$WF" "1/0" '/^      - name: Terraform init (readonly lock, privileged bucket)$/,/terraform init/{/^          source "\${GITHUB_WORKSPACE}\/tests\/scripts\/lib\/apply-refusals.sh"$/d}'; then
    expect_red no-env-refusal WF.env-refusal CSK_WORKFLOW="$MUTANT"
  fi
  # M18 the post-init bucket check dropped (its id renamed away: the step no longer exists as the check)
  if mutate no-bucket-post "$WF" "1/1" 's/^        id: bucket-post$/        id: bucket-post-disabled/'; then
    expect_red no-bucket-post WF.bucket-refusal CSK_WORKFLOW="$MUTANT"
  fi
  # M19 a re-plan step between the allowlist and the gate (it would replace the graded bytes)
  if mutate replan-after-allowlist "$WF" "0/3" 's|^      - name: CI key rotation gate (C2)$|      - name: Re-plan after the allowlist\n        working-directory: ${{ env.CI_SSH_KEY_DIR }}\n        run: terraform plan -input=false -out "$RUNNER_TEMP/p2" \&\& mv "$RUNNER_TEMP/p2" "$RUNNER_TEMP/tfplan"\n&|'; then
    expect_red replan-after-allowlist WF.allowlist-gates-apply CSK_WORKFLOW="$MUTANT"
  fi
  # M20 continue-on-error on the post-init bucket check
  if mutate bucket-post-continue "$WF" "0/1" 's/^        id: bucket-post$/&\n        continue-on-error: true/'; then
    expect_red bucket-post-continue WF.fail-loud CSK_WORKFLOW="$MUTANT"
  fi
  # M21 a state-surgery step
  if mutate state-rm-step "$WF" "0/3" 's|^      - name: Publish the CI public key (two marker lines)$|      - name: Drop the key from state\n        working-directory: ${{ env.CI_SSH_KEY_DIR }}\n        run: terraform state rm tls_private_key.ci_ssh\n&|'; then
    expect_red state-rm-step WF.bans CSK_WORKFLOW="$MUTANT"
  fi
  # M22 the policy precondition compares the literal to its own shape instead of the live application's id (CTO V1)
  if mutate precondition-shape-only "$CSK_DIR/access.tf" "1/1" 's/^      condition     = data\.cloudflare_zero_trust_access_application\.ssh\.id == local\.ssh_access_application_id$/      condition     = can(regex("^[0-9a-f-]{36}$", local.ssh_access_application_id))/' root; then
    expect_red precondition-shape-only ROOT.policy-app CSK_ROOT_DIR="$MUTANT"
  fi
  # M23 a second data block (only the one ssh-application data source is admitted)
  if mutate extra-data-block "$CSK_DIR/extra.tf" "0/1" 'data "cloudflare_zero_trust_access_application" "deploy" { zone_id = var.cf_zone_id }' rootnew; then
    expect_red extra-data-block ROOT.census CSK_ROOT_DIR="$MUTANT"
  fi
  # M24 prevent_destroy dropped from the main root's ssh application
  if mutate main-app-no-pd "$TUNNEL_TF" "1/0" '/^resource "cloudflare_zero_trust_access_application" "ssh" {$/,/^}/{/^    prevent_destroy = true$/d}'; then
    expect_red main-app-no-pd ROOT.main-app-prevent-destroy CSK_TUNNEL_TF="$MUTANT"
  fi
  # M25 a second plan inside the gate step, -out= spelling
  if mutate gate-replan-out-eq "$WF" "0/1" 's|^          export TUNNEL_ID TUNNEL_ACCOUNT_ID$|&\n          terraform plan -input=false -out="$RUNNER_TEMP/tfplan"|'; then
    expect_red gate-replan-out-eq WF.plan-once CSK_WORKFLOW="$MUTANT"
  fi
  # M26 a re-plan to p2 inside the gate step, then mv onto the graded file
  if mutate gate-replan-mv "$WF" "0/1" 's|^          export TUNNEL_ID TUNNEL_ACCOUNT_ID$|&\n          terraform plan -input=false -out "$RUNNER_TEMP/p2" \&\& mv "$RUNNER_TEMP/p2" "$RUNNER_TEMP/tfplan"|'; then
    expect_red gate-replan-mv WF.tfplan-writes CSK_WORKFLOW="$MUTANT"
  fi
  # M27 a state-surgery step with the command word quoted
  if mutate quoted-state-rm "$WF" "0/4" 's|^      - name: Publish the CI public key (two marker lines)$|      - name: Drop the key from state\n        working-directory: ${{ env.CI_SSH_KEY_DIR }}\n        run: \|\n          "terraform" state rm tls_private_key.ci_ssh\n&|'; then
    expect_red quoted-state-rm WF.bans CSK_WORKFLOW="$MUTANT"
  fi
  # M28 an extra, harmless step: the closed step set reds on it whatever it runs
  if mutate extra-step "$WF" "0/3" 's|^      # The plan embeds TF_VAR_doppler_token_tf\..*$|      - name: Print the date\n        run: date\n\n&|'; then
    expect_red extra-step WF.step-set CSK_WORKFLOW="$MUTANT"
  fi
  # M29 the gate's verdict ignored
  if mutate gate-or-true "$WF" "1/1" 's/^          ci_key_rotation_gate "\$RUNNER_TEMP\/tfplan" || exit 1$/          ci_key_rotation_gate "$RUNNER_TEMP\/tfplan" || true/'; then
    expect_red gate-or-true WF.gate-body CSK_WORKFLOW="$MUTANT"
  fi
  # M30 the endpoint's account label changed (an all-zero label, not any real account's)
  if mutate endpoint-label "$CSK_DIR/main.tf" "1/1" 's|^\(    endpoints  *= { s3 = "https://\)[0-9a-f]\{32\}\.|\100000000000000000000000000000000.|' root; then
    expect_red endpoint-label ROOT.endpoint CSK_ROOT_DIR="$MUTANT"
  fi
  # M31 a multi-line commented-out backend carrying the real endpoint above a real backend pointing at all-zeros (comment-strip pin: fools an unstripped ^backend/^endpoints scan)
  if mutate endpoint-comment-decoy "$CSK_DIR/main.tf" "1/6" "s|^  backend \"s3\" {|  /*\n  backend \"s3\" {\n    endpoints = { s3 = \"${_ep_csk}\" }\n  }\n  */\n&|; s|^\\(    endpoints  *= { s3 = \"https://\\)[0-9a-f]\\{32\\}\\.|\\100000000000000000000000000000000.|" root; then
    expect_red endpoint-comment-decoy ROOT.endpoint CSK_ROOT_DIR="$MUTANT"
  fi
  # M32 a decoy endpoints token in a locals block (root must carry exactly one endpoints token)
  if mutate endpoint-locals-decoy "$CSK_DIR/extra.tf" "0/1" "locals { endpoints = { s3 = \"${_ep_csk}\" } }" rootnew; then
    expect_red endpoint-locals-decoy ROOT.endpoint CSK_ROOT_DIR="$MUTANT"
  fi
  # M33 an extra -backend-config flag appended to terraform init (whole-line init pin)
  if mutate init-extra-backend-config "$WF" "1/1" 's|^          terraform init -input=false -lockfile=readonly -backend-config="bucket=\${STATE_BUCKET}"$|& -backend-config="endpoints={s3=https://00000000000000000000000000000000.r2.cloudflarestorage.com}"|'; then
    expect_red init-extra-backend-config WF.env-refusal CSK_WORKFLOW="$MUTANT"
  fi
  # M34 bucket-post's want_endpoint changed to an all-zero label (WF.endpoint-pin ties it to main.tf)
  if mutate bucket-post-wrong-endpoint "$WF" "1/1" 's|^\(          want_endpoint="https://\)[0-9a-f]\{32\}\.|\100000000000000000000000000000000.|'; then
    expect_red bucket-post-wrong-endpoint WF.endpoint-pin CSK_WORKFLOW="$MUTANT"
  fi
  # M35 drop TEARDOWN_PRECONDITIONS_OK check in Terraform plan
  if mutate plan-no-precond-check "$WF" "1/1" '/^      - name: Terraform plan$/,/^      - name:/ s|^              if \[\[ "\${TEARDOWN_PRECONDITIONS_OK:-}" != "true" \]\]; then$|              if false; then|'; then
    expect_red plan-no-precond-check WF.plan-teardown-no-precond CSK_WORKFLOW="$MUTANT"
  fi
  # M36 drop MODE env wiring from Terraform plan
  if mutate plan-no-mode-env "$WF" "1/0" '/^      - name: Terraform plan$/,/^        run: |$/{/^          MODE: \${{ steps\.validate\.outputs\.mode }}$/d}'; then
    expect_red plan-no-mode-env WF.plan-env CSK_WORKFLOW="$MUTANT"
  fi
  # M37 drop TEARDOWN_PRECONDITIONS_OK env wiring from allowlist
  if mutate allowlist-no-precond-env "$WF" "1/0" '/^        id: allowlist$/,/^        run: |$/{/^          TEARDOWN_PRECONDITIONS_OK: \${{ steps\.teardown-preconditions\.outputs\.ok }}$/d}'; then
    expect_red allowlist-no-precond-env WF.allowlist-env CSK_WORKFLOW="$MUTANT"
  fi
  # M38 drop if: gate from teardown-preconditions
  if mutate tp-no-if "$WF" "1/0" '/^        id: teardown-preconditions$/,/^        run: |$/{/^        if: steps\.validate\.outputs\.mode == '\''teardown'\''$/d}'; then
    expect_red tp-no-if WF.teardown-preconditions CSK_WORKFLOW="$MUTANT"
  fi
  # M39 drop if: gate from verify-teardown
  if mutate vt-no-if "$WF" "1/0" '/^        id: verify-teardown$/,/^        run: |$/{/^        if: steps\.validate\.outputs\.mode == '\''teardown'\''$/d}'; then
    expect_red vt-no-if WF.verify-teardown-gate CSK_WORKFLOW="$MUTANT"
  fi
  # M40 drop csk-tokens.* from Shred sweep
  if mutate shred-no-csk-tokens "$WF" "1/1" 's| "\$RUNNER_TEMP"/csk-tokens\.\*||'; then
    expect_red shred-no-csk-tokens WF.shred CSK_WORKFLOW="$MUTANT"
  fi
  # M41 add -destroy flag outside Terraform plan (inside publish run body)
  if mutate destroy-outside-plan "$WF" "0/1" '/^        id: publish$/,/^      - name:/ s|^          set -euo pipefail$|&\n          true -destroy|'; then
    expect_red destroy-outside-plan WF.bans CSK_WORKFLOW="$MUTANT"
  fi
  # M42 weaken verify-teardown to stop rejecting planned_values
  if mutate vt-allow-plan-json "$WF" "1/0" '/^        id: verify-teardown$/,/^      # The plan embeds/{/^             or (\.\[0\] | has("planned_values"))$/d}'; then
    expect_red vt-allow-plan-json WF.verify-teardown-plan-json CSK_WORKFLOW="$MUTANT"
  fi
  # H1 fail() redefined as a no-op: the instrument self-test must stop the suite.
  declared=$((declared + 1))
  _h1="$WORK/h1-self.sh"
  sed 's/^fail() { fails=\$((fails + 1)); printf .*$/fail() { return 0; }/' "$SELF" > "$_h1"
  cases=$((cases + 1))
  if [[ "$(diff "$SELF" "$_h1" | grep -c '^>')" -eq 1 ]]; then
    pass "MUT.fail-noop: edit landed on exactly 1 line"
    _h1_out="$(env CSK_CHILD=1 bash "$_h1" 2>&1)"; _h1_rc=$?
    cases=$((cases + 1))
    if [[ "$_h1_rc" -ne 0 ]] && grep -qF '[FATAL] instrument self-test' <<<"$_h1_out"; then
      pass "MUT.fail-noop: a no-op fail() stops the suite at the instrument self-test"; mutants=$((mutants + 1))
    else
      fail "MUT.fail-noop: a no-op fail() did not stop the suite (rc=$_h1_rc)"
    fi
  else
    fail "MUT.fail-noop: the fail() redefinition did not land on exactly one line"
  fi

  if [[ "$mutants" -ne "$declared" || "$mutants" -lt "$MUTANT_FLOOR" ]]; then
    printf '\n[FATAL] mutant floor: %d of %d declared matrix rows went RED (floor %d).\n' "$mutants" "$declared" "$MUTANT_FLOOR" >&2
    printf '\n=== ci-ssh-key-root: %d passed, %d failed, %d skipped ===\n\n' "$passes" "$fails" "$skips"
    exit 1
  fi
  printf '  ok   mutant floor: %d of %d declared matrix rows went RED (floor %d)\n' "$mutants" "$declared" "$MUTANT_FLOOR"
fi

# ── 5. ACCOUNTING ──────────────────────────────────────────────────────────────────
# Conservation, then the floor; both reported with printf + exit 1, never through pass()/fail().
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf '\n[FATAL] accounting: passes+fails (%d) != cases (%d) — a verdict was discarded or a call site lacks its increment.\n' \
    "$((passes + fails))" "$cases" >&2
  printf '\n=== ci-ssh-key-root: %d passed, %d failed, %d skipped ===\n\n' "$passes" "$fails" "$skips"
  exit 1
fi
# ZERO SLACK (measured 2026-12-15, Track B decommission PR A): BASE is the case count of a child run (184);
# MUTANTS the parent-only cases (control, P1, 41 code rows x (landing + expect_red), M10's expect_red, H1's two;
# H2's three are rolled back). Raised in the same edit that adds a row.
ASSERT_FLOOR_BASE=184
ASSERT_FLOOR_MUTANTS=87
_floor=$((ASSERT_FLOOR_BASE + ASSERT_FLOOR_MUTANTS * (${CHILD:-0} != 1)))
if [[ "$cases" -lt "$_floor" ]]; then
  printf '\n[FATAL] assertion floor: only %d assertion(s) ran, floor is %d. Arms were deleted, skipped, or the suite exited early.\n' \
    "$cases" "$_floor" >&2
  printf '\n=== ci-ssh-key-root: %d passed, %d failed, %d skipped ===\n\n' "$passes" "$fails" "$skips"
  exit 1
fi
printf '  ok   assertion floor: %d assertions ran (floor %d)\n' "$cases" "$_floor"

printf '\n=== ci-ssh-key-root: %d passed, %d failed, %d skipped ===\n\n' "$passes" "$fails" "$skips"
exit $(( fails > 0 ))
