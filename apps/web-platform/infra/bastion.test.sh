#!/usr/bin/env bash
# soleur-bastion user_data and Terraform suite (#12866): Guards 2-5 and SHAPE.
#
#   EGRESS  (Guard 2) every accept row and resolver hostname cites a consumer the render installs;
#           every output accept names its destination (or is the NTP/DHCP row pinned to its daemon
#           user), none reaches a private, loopback or link-local address, no port range, negation,
#           th or IPv6 match; input and output drop by default; inet family; no IPv6; sshd masked;
#           the baseline is not the nftables conffile; apt sources are preserved; the egress script
#           never empties the set on a failed lookup and never loads a private answer.
#   EMITTER the comment-stripped rendered runcmd sends fresh_boot_ready once, after its last check.
#   EGRESS-WHY both egress_load failure sites call _egress_why exactly once, at the item's top level
#           (a dead copy in a function or if does not count), no journalctl runs outside it, and
#           each of its six reads begins `timeout 10 ` (FAULT-B, #12941, CTO Q29; without this a
#           reverted site is green here and in the rehearsal's static arm, and only a ~5-min boot
#           catches it).
#   HEARTBEAT (#13113, Guard 5 of its plan) bastion-heartbeat.sh beats only on a stamp at most 900 s old (#13157; was 2700),
#           sends /fail otherwise, names every other outcome with one exit code, and never puts the URL
#           in argv or output; driven through a fake curl that accepts exactly the two modelled argvs
#           and through the real curl against a local TLS server. The egress script writes the stamp
#           only after a successful load. The render installs the URL base64 in a 0600 file.
#   SCRIPT BYTES (#13414) the SCRIPTS ride in the render as raw `content: |` text: each repo file passes
#           bastion-lint.py script-bytes (strict UTF-8, no CR, no YAML-unsafe character, one final LF, no
#           trailing blank line, a non-blank unindented first line); the template carries no template
#           directive, no expression on a comment line, and exactly the pinned expressions over tpl_inputs'
#           keys (no terraform needed). hb_render_ok pins the render of this suite's own input map: each
#           installed script byte-identical to its repo file, every write_files entry's keys, the top-level
#           keys, and the runcmd/bootcmd lines that name nft, /etc/soleur or an installed script.
#
# THE RAW-SCRIPT CONTRACT (#13414), by layer:
#   (1) terraform-target-parity.test.ts: bastion.tf's map keys and the four script values, as text;
#       required at merge.
#   (2) bastion.tf's raw-script precondition on hcloud_server.bastion: the REAL render on prod inputs, at
#       every plan that reaches the bastion (deferred to the create when the render is unknown). Authoritative.
#   (3) this suite: the fixture render (hb_render_ok), and the precondition's own condition text, lifted
#       from bastion.tf and evaluated over that render (true on it, false on two broken renders).
#   (4) bastion-runcmd-rehearsal.test.sh B1: the sha256 of the bytes cloud-init actually wrote.
# Residuals: Terraform's yamldecode and PyYAML can disagree on a render (layers 3 and 4 read PyYAML); a
# runcmd edit behind indirection (a variable, eval, decode-and-run, a glob that spells neither pattern)
# passes layer 3 and is caught by layer 4 only when it runs unconditionally in the rehearsal; layer 2 runs
# only when a plan reaches the bastion.
#   SETTLE  (Guard 3) the ADR-326 apt and kernel-settle blocks are cloud-init.yml's bytes.
#   HOSTKEY (Guard 4) the only host key the render carries is the fixture Terraform key.
#   BUDGET  (Guard 5) the STORED user_data (bastion.tf's base64gzip of the render, #13157) is non-empty and
#           at most 32,768 bytes (Hetzner's cap), decodes to exactly the render the other rows check, and
#           bastion.tf ships that expression with the inputs this suite renders; raw and stored sizes print.
#   KERNEL MARKER (#13157) the emitter, its 0600 env file and both units are the pinned bytes; its boot
#           stage follows the beat's (fatal timer enable, non-fatal first post); the Logs ALLOW row is the
#           one optional row (lint) and its failed lookup SKIPs with the stamp still written.
#   SHAPE   zero-rule firewall, a unique in-subnet private IP, the cpx12 literal and x86 precondition,
#           and no other workflow's push trigger waking on a tracked bastion file (git ls-files).
#   CONNECTOR (#12867 C-a, plan Guards 1 and 3) the connector-off render equals the template with every
#           column-0 `if bastion_tunnel_connector` ... `endif` block stripped, rendered with the same inputs, and
#           names no connector artifact (a connector line in a raw script); blocks stripped == blocks present;
#           exactly one templatefile feeds hcloud_server.bastion.user_data. The connector-on render passes the
#           egress lint (its uid-cloudflared origin rows equal bastion-connector-origins.lock as a set, every 7844
#           row binds uid cloudflared and the two tunnel /24s), the sshd lint (CONNECTOR_STAGE_ORDER, the
#           second from= line) and the egress/sshd mutation rows; its stored size is printed against the cap.
#           (#13918) The real probe, run on that render's nftables baseline, dials exactly the origins lock; the
#           connector unit keeps its four sandboxing directives; and the tftest's holders-lock expression, lifted from
#           tests/bastion-jump-locals.tftest.hcl, reads a number only from a lock with one well-formed data line.
#
# INSTRUMENT. bastion-cloud-init.yml is a templatefile() source, so every EGRESS/HOSTKEY/BUDGET row
# renders it through `terraform console` (rows can arrive through template variables). Mutation rows
# edit a copy of the template or script and must report "did not land" when the edit is a no-op.
# Without terraform: SKIP-PARTIAL locally, FAIL under CI. The lints live in lib/bastion-lint.py.
#
# ANTI-VACUITY. `cases` moves at every assertion; each guard's H1 re-runs its RED rows against a lint
# replaced by `true` and requires every one to fail; floor and passes+fails==cases by printf + exit
# (ADR-193). Fixture keys are generated per run (ADR-322).
# Presence under apps/web-platform/infra/ IS registration — run-registered-suites.sh (#8736).
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../../.." && pwd)"
TPL="$DIR/bastion-cloud-init.yml"
EGRESS_SH="$DIR/bastion-egress.sh"
BEAT_SH="$DIR/bastion-heartbeat.sh"
BKM_SH="$DIR/bastion-kernel-marker.sh"
BJL_SH="$DIR/bastion-jump-log.sh"
TF="$DIR/bastion.tf"
WEB_TPL="$DIR/cloud-init.yml"
LINT="$DIR/lib/bastion-lint.py"
PROOF_SH="$DIR/bastion-hostkey-proof.sh"
JUMP_LOCK="$DIR/bastion-jump-inputs.lock"
ORIGINS_LOCK="$DIR/bastion-connector-origins.lock"
CONN_SH="$DIR/bastion-connector.sh"
HOLDERS_LOCK="$DIR/tunnel-connector-holders.lock"
JUMP_TFTEST="$DIR/tests/bastion-jump-locals.tftest.hcl"

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL %s\n' "$1"; [[ -z "${2:-}" ]] || printf '       %s\n' "$(head -c 700 <<<"$2")"; }

pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf 'FATAL: INSTRUMENT BROKEN (passes=%d fails=%d)\n' "$passes" "$fails" >&2; exit 2
fi
passes=0
fails=0

harness() { printf 'HARNESS: %s\n' "$1" >&2; exit 2; }
for f in "$TPL" "$EGRESS_SH" "$BEAT_SH" "$BKM_SH" "$TF" "$WEB_TPL" "$LINT" "$PROOF_SH" "$JUMP_LOCK" "$ORIGINS_LOCK" "$CONN_SH" "$HOLDERS_LOCK" "$JUMP_TFTEST"; do [[ -s "$f" ]] || harness "missing $f"; done
command -v python3 >/dev/null 2>&1 || harness "python3 is required"
python3 -c 'import yaml' 2>/dev/null || harness "PyYAML is required"
WORK="$(mktemp -d "${TMPDIR}/bastion.XXXXXXXX")" || harness "mktemp failed"
case "$WORK" in /*/bastion.*) : ;; *) harness "mktemp returned '$WORK'" ;; esac
trap 'rm -rf "${WORK:?}"' EXIT

# check <label> <want PASS|RED> <cmd...>: RED = the command exits 1 (a violation); 2 is a harness fault.
# A RED row with EXPECT set also requires that text in the lint's output, so it is red for the
# violation it names (the lint maps any crash to rc 2, so rc 1 is always a named violation).
check() {
  local label="$1" want="$2" out rc; shift 2
  cases=$((cases + 1))
  out="$("$@" 2>&1)"; rc=$?
  if [[ "$want" == PASS && "$rc" -eq 0 ]] || [[ "$want" == RED && "$rc" -eq 1 && "$out" == *"${EXPECT:-}"* ]]; then
    pass "$label"
  else
    fail "$label (want $want${EXPECT:+ naming '$EXPECT'}, rc=$rc)" "$out"
  fi
}
# mutate <src> <dst> <from> <to>: exact, single-occurrence edit; "did not land" is a FAIL row.
mutate() {
  python3 - "$@" <<'PY'
import sys
src, dst, a, b = sys.argv[1:]
t = open(src).read()
if t.count(a) != 1:
    print("mutation did not land (%d occurrences of the anchor)" % t.count(a)); sys.exit(1)
open(dst, "w").write(t.replace(a, b))
PY
}

# ── SHAPE (no render needed) ────────────────────────────────────────────────────────────────
echo "SHAPE"
check "shape: the real files pass" PASS python3 "$LINT" shape "$DIR" "$ROOT"
SHAPE_DIR="$WORK/shape"
shape_row() { # <label> <from> <to> [file]
  local label="$1" from="$2" to="$3" f="${4:-bastion.tf}"
  rm -rf "$SHAPE_DIR"; mkdir -p "$SHAPE_DIR"; cp "$DIR"/*.tf "$SHAPE_DIR"/
  if ! mutate "$DIR/$f" "$SHAPE_DIR/$f" "$from" "$to" >/dev/null; then cases=$((cases + 1)); fail "shape: $label (mutation did not land)"; return; fi
  check "shape: $label" RED python3 "$LINT" shape "$SHAPE_DIR" "$ROOT"
}
shape_row "a firewall rule block (AC5)" 'resource "hcloud_firewall" "bastion" {
  name = "soleur-bastion"' 'resource "hcloud_firewall" "bastion" {
  name = "soleur-bastion"
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "22"
    source_ips = ["0.0.0.0/0"]
  }'
shape_row "the private IP collides with git-data (10.0.1.20)" 'bastion_private_ip = "10.0.1.70"' 'bastion_private_ip = "10.0.1.20"'
shape_row "the private IP collides with a web host default" 'bastion_private_ip = "10.0.1.70"' 'bastion_private_ip = "10.0.1.11"'
shape_row "the private IP is outside the subnet" 'bastion_private_ip = "10.0.1.70"' 'bastion_private_ip = "10.0.2.70"'
shape_row "the server type is a variable" 'server_type = "cpx12"' 'server_type = var.git_data_server_type'
shape_row "the x86 precondition is removed" 'data.hcloud_server_type.bastion.architecture == "x86"' 'true'
shape_row "firewall_ids set inline" '  ssh_keys = [hcloud_ssh_key.default.id]' '  ssh_keys     = [hcloud_ssh_key.default.id]
  firewall_ids = [hcloud_firewall.bastion.id]'
# A push filter of an unexpected workflow matching a bastion file (fixture repo root: not a git
# checkout, so the lint falls back to its fixed file list).
FAKE="$WORK/fakeroot"; mkdir -p "$FAKE/.github/workflows" "$FAKE/apps/web-platform/infra"
cp "$TF" "$FAKE/apps/web-platform/infra/"
fake_wf() { printf '%b' "$1" > "$FAKE/.github/workflows/other.yml"; }
fake_wf 'on:\n  push:\n    paths:\n      - "apps/web-platform/infra/bastion*"\njobs: {}\n'
EXPECT="push path filter" check "shape: another workflow's push filter matches a bastion file" RED python3 "$LINT" shape "$DIR" "$FAKE"
fake_wf 'on:\n  push:\n    branches: [main]\njobs: {}\n'
EXPECT="no path filter" check "shape: an unreviewed push trigger with no path filter wakes on every bastion file" RED python3 "$LINT" shape "$DIR" "$FAKE"
fake_wf 'on:\n  push:\n    paths-ignore:\n      - "docs/**"\njobs: {}\n'
EXPECT="paths-ignore" check "shape: a paths-ignore filter that does not cover the bastion files" RED python3 "$LINT" shape "$DIR" "$FAKE"
fake_wf 'on:\n  push:\n    paths: [\n'
EXPECT="does not parse" check "shape: an unparseable workflow is a violation, not a skip" RED python3 "$LINT" shape "$DIR" "$FAKE"
fake_wf 'on:\n  push:\n    tags: ["v*"]\njobs: {}\n'
check "shape: a tag-only push trigger passes (a merge does not wake it)" PASS python3 "$LINT" shape "$DIR" "$FAKE"
fake_wf 'on:\n  push:\n    paths:\n      - "apps/web-platform/infra/zot-*"\njobs: {}\n'
check "shape: a non-matching push filter passes" PASS python3 "$LINT" shape "$DIR" "$FAKE"
# git_index <dir>: init and stage a fixture checkout under the shared fixture environment (a discovery
# ceiling and a scrubbed git environment), so a hook-exported GIT_DIR/GIT_INDEX_FILE cannot retarget
# the write at this worktree's own index (plugins/soleur/AGENTS.md, Test Fixture Conventions).
# shellcheck source=../../../plugins/soleur/test/lib/git-fixture-env.sh
source "$ROOT/plugins/soleur/test/lib/git-fixture-env.sh" || harness "the fixture-env helper did not load"
git_index() {
  : "${1:?git_index: empty fixture dir}"
  (
    git_fixture_env "$1" || exit 64
    git -C "$1" init -q 2>/dev/null && git -C "$1" add -A 2>/dev/null
  )
}
# In a checkout the file list is `git ls-files '*bastion*'`, so a bastion file no list names (2b's
# replace gate, say) is still covered: a filter matching ONLY that file must be RED.
GROOT="$WORK/gitroot"; mkdir -p "$GROOT/.github/workflows" "$GROOT/scripts/lib"
: > "$GROOT/scripts/lib/bastion-replace-gate.sh"
printf 'on:\n  push:\n    paths:\n      - "scripts/lib/bastion-replace-*"\njobs: {}\n' > "$GROOT/.github/workflows/other.yml"
if git_index "$GROOT"; then
  EXPECT="scripts/lib/bastion-replace-gate.sh" check "shape: a tracked bastion file outside the fixed list is covered (git ls-files)" RED python3 "$LINT" shape "$DIR" "$GROOT"
else harness "git init of the shape fixture failed"; fi
# Zero-item floors: each comparison that found nothing to compare must fail.
ZROOT="$WORK/zeroroot"; mkdir -p "$ZROOT/.github/workflows"
printf 'on:\n  workflow_dispatch: {}\njobs: {}\n' > "$ZROOT/.github/workflows/other.yml"
EXPECT="no workflow push trigger was read" check "shape floor: no workflow carries a push trigger (0 checked)" RED python3 "$LINT" shape "$DIR" "$ZROOT"
if git_index "$ZROOT"; then
  EXPECT="found no *bastion* file" check "shape floor: a checkout with no tracked bastion file (0 checked)" RED python3 "$LINT" shape "$DIR" "$ZROOT"
else harness "git init of the zero fixture failed"; fi
ZINFRA="$WORK/zeroinfra"; mkdir -p "$ZINFRA"; cp "$TF" "$ZINFRA/"
EXPECT="no other host private IP was found" check "shape floor: no other host's private IP to compare against (0 checked)" RED python3 "$LINT" shape "$ZINFRA" "$ROOT"

# ── SETTLE (Guard 3; source files, no render) ───────────────────────────────────────────────
echo "SETTLE"
SET_RED=()
settle_row() { # <label> <want> <file-to-edit: web|bastion> <from> <to>
  local label="$1" want="$2" which="$3" from="$4" to="$5" w="$WEB_TPL" b="$TPL"
  local miss="mutation did not land: the anchor line was reworded, or the fix this row guards was reverted"
  if [[ "$which" == web ]]; then w="$WORK/web.yml"; mutate "$WEB_TPL" "$w" "$from" "$to" >/dev/null || { cases=$((cases + 1)); fail "settle: $label ($miss)"; return; }
  else b="$WORK/bas.yml"; mutate "$TPL" "$b" "$from" "$to" >/dev/null || { cases=$((cases + 1)); fail "settle: $label ($miss)"; return; }; fi
  [[ "$want" == RED ]] && SET_RED+=("$w|$b")
  check "settle: $label" "$want" python3 "$LINT" settle "$w" "$b"
}
check "settle: the real files match" PASS python3 "$LINT" settle "$WEB_TPL" "$TPL"
settle_row "1: the apt timeout changes in the bastion file only" RED bastion 'until timeout 240 apt-get update' 'until timeout 241 apt-get update'
settle_row "2: the markers are missing from the bastion file" RED bastion '    STAGE=apt_update
' '    STAGE=apt_update_x
'
settle_row "3: the web block changes and the bastion block does not" RED web "printf 'why=second_mismatch'" "printf 'why=second_mismatchX'"
settle_row "4: a second kernel-settle block is appended to the bastion file" RED bastion '  # Post-settle pass:' "  # ADR-326: one reboot onto the new kernel; runcmd re-runs.
  - |
    fi
  # Post-settle pass:"
settle_row "5: linux-image-generic dropped from the bastion package list" RED bastion 'curl linux-image-generic nftables systemd-timesyncd;' 'curl nftables systemd-timesyncd;'
settle_row "H2: the files differ only outside the markers" PASS bastion '  # Post-settle pass:' '  # a comment outside every marker
  # Post-settle pass:'
h1="$(passes=0; fails=0; for r in "${SET_RED[@]}"; do check x RED true "${r%%|*}" "${r#*|}" >/dev/null; done; printf '%s %s' "$passes" "$fails")"
cases=$((cases + 1))
if [[ "${#SET_RED[@]}" -eq 5 && "$h1" == "0 5" ]]; then pass "settle H1: all 5 RED rows fail against a comparison replaced by true"; else fail "settle H1: rows=${#SET_RED[@]} neutered=$h1"; fi

# ── Fixture template inputs (no terraform yet) ──────────────────────────────────────────────
# (#13414) The repo scripts the render installs raw, one list for every site here: the SCRIPT BYTES loop,
# hb_render_ok (HB_SCRIPTS) and tfpin's precondition path map. bastion-cloud-init.yml names the other
# change-together sites.
SCRIPTS=(bastion-egress.sh bastion-heartbeat.sh bastion-kernel-marker.sh bastion-jump-log.sh bastion-hostkey-proof.sh)
DSN="https://pubkey123@o1.ingest.de.sentry.io/4242"
BEAT_URL="https://uptime.betterstack.com/api/v1/heartbeat/Fixture_Token-1"
# (#13157) The kernel marker's env file: a synthesized token and a fixture Logs ingest host in the Better Stack
# ingest shape the emitter requires (s<id>.<region>.betterstackdata.com; id 0000001 is no source, and the
# ingest-parity scan skips *.test.sh).
LOGS_HOST="s0000001.fixture-region.betterstackdata.com"
LOGS_TOKEN="FixtureLogsTok3n0000"
# (#12867 PR B) The jump inputs are the committed lock's values (JUMP below holds the lock equal to the values
# derived from variables.tf and git-data.tf), so the render is the production shape. The jump key is a per-run
# fixture key, as the host key is (ADR-322).
JUMP_TARGETS="$(sed -n 's/^jump_targets //p' "$JUMP_LOCK")"
SSH_SOURCE_IP="$(sed -n 's/^ssh_source_ip //p' "$JUMP_LOCK")"
[[ "$JUMP_TARGETS" =~ ^[0-9.\ ]+$ && "$SSH_SOURCE_IP" =~ ^[0-9.]+$ ]] || harness "bastion-jump-inputs.lock is unreadable"
JUMP_PUB="$WORK/k/jump.pub"
JUMP_PERMITOPEN="$(for t in $JUMP_TARGETS; do printf '%s:22 ' "$t"; done)"; JUMP_PERMITOPEN="${JUMP_PERMITOPEN% }"
JUMP_SET="$(printf '%s' "$JUMP_TARGETS" | sed 's/ /, /g')"
# (#12867 C-a) The connector inputs: the origin elements from the committed origins lock (bastion.tf's join of
# local.bastion_connector_origins), and a synthesized token of a real token's length and entropy (base64 of a
# JSON {a, t, s} built from fixed sha256 digests, never a live value) so the stored-size line is a real measure.
ORIGIN_ELEMS="$(grep -vE '^[[:space:]]*(#|$)' "$ORIGINS_LOCK" | sed 's/:/ . /' | paste -sd, - | sed 's/,/, /g')"
[[ "$ORIGIN_ELEMS" =~ ^[0-9.]+\ \.\ [0-9]+(,\ [0-9.]+\ \.\ [0-9]+)*$ ]] || harness "bastion-connector-origins.lock is unreadable"
# (#12868 PR 1) local.bastion_deploy_origin: the host tunnel.tf's deploy. origin names, at its var.web_hosts address on :9443.
DEPLOY_KEY="$(sed -nE 's/^  tunnel_origin_deploy +=.*\["(web-[0-9]+)"\]\.private_ip\}:9443"$/\1/p' "$DIR/tunnel.tf")"
DEPLOY_ORIGIN="$(K="${DEPLOY_KEY:-none}" awk 'index($0, "    \"" ENVIRON["K"] "\" = {") == 1 && match($0, /private_ip = "[0-9.]+"/) { print substr($0, RSTART + 14, RLENGTH - 15) ":9443" }' "$DIR/variables.tf")"
export DEPLOY_KEY
[[ "$DEPLOY_ORIGIN" =~ ^[0-9.]+:9443$ ]] || harness "the deploy. origin not read from tunnel.tf and variables.tf"
FIXTURE_TUNNEL_TOKEN="$(python3 -c 'import base64, hashlib, json; h = lambda s: hashlib.sha256(s.encode()).hexdigest(); print(base64.b64encode(json.dumps({"a": h("fixture-a")[:32], "t": "%s-%s-%s-%s-%s" % (lambda x: (x[:8], x[8:12], x[12:16], x[16:20], x[20:32]))(h("fixture-t")), "s": base64.b64encode(bytes.fromhex(h("fixture-s"))).decode()}, separators=(",", ":")).encode()).decode())')"
# (#13782 D4) A synthesized stand-in for the webhook TLS trust anchor (a P-256 leaf, IP SAN, as webhook-tls.tf mints):
# the connector-on render's CA input, and the size the BUDGET row measures.
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 -subj /CN=soleur-webhook-tls-fixture \
  -addext "subjectAltName=IP:10.0.1.12" -addext "basicConstraints=critical,CA:FALSE" \
  -keyout "$WORK/wtls-ca.key" -out "$WORK/wtls-ca.pem" >/dev/null 2>&1 || harness "could not synthesize the webhook TLS CA fixture"
# The template inputs, in bastion.tf's order. render() and render_stored() share them, so the BUDGET row
# measures the same render the other rows check. PROOF_SH may be overridden per row, as EGRESS_SH is; CONN=true
# renders the connector on (bastion.tf's token input is "" when it is off).
tpl_inputs() { # <egress-script> <private-key> <public-key>
  local tok='""' ca='""'
  [[ "${CONN:-false}" != true ]] || tok="base64encode(\"TUNNEL_TOKEN=$FIXTURE_TUNNEL_TOKEN\\n\")"
  [[ "${CONN:-false}" != true ]] || ca="filebase64(\"$WORK/wtls-ca.pem\")"
  printf '{ host_name="soleur-bastion", sentry_dsn="%s", sentry_ingest_host="o1.ingest.de.sentry.io", private_ip="10.0.1.70", host_ssh_ed25519_private_key=file("%s"), host_ssh_ed25519_public_key=trimspace(file("%s")), bastion_egress_sh=file("%s"), bastion_heartbeat_env_b64=base64encode("HEARTBEAT_URL=%s\\n"), bastion_heartbeat_sh=file("%s"), bastion_kernel_marker_sh=file("%s"), bastion_kernel_marker_env_b64=base64encode("LOGS_TOKEN=%s\\nLOGS_INGEST_URL=https://%s/\\n"), bastion_betterstack_ingest_host="%s", bastion_jump_log_sh=file("%s"), bastion_hostkey_proof_sh=file("%s"), bastion_permitopen="%s", bastion_jump_set="%s", ssh_source_ip="%s", jump_authorized_key=trimspace(file("%s")), bastion_tunnel_connector=%s, bastion_tunnel_token_env_b64=%s, bastion_connector_sh=file("%s"), bastion_connector_origin_elems="%s", bastion_deploy_origin="%s", bastion_webhook_tls_ca_b64=%s, bastion_identity_dsn="%s" }' \
    "$DSN" "$2" "$3" "$1" "$BEAT_URL" "$BEAT_SH" "$BKM_SH" "$LOGS_TOKEN" "$LOGS_HOST" "$LOGS_HOST" "$BJL_SH" "$PROOF_SH" "$JUMP_PERMITOPEN" "$JUMP_SET" "$SSH_SOURCE_IP" "$JUMP_PUB" \
    "${CONN:-false}" "$tok" "$CONN_SH" "$ORIGIN_ELEMS" "$DEPLOY_ORIGIN" "$ca" "$([[ "${CONN:-false}" != true ]] || printf 'https://fixtureidkey0@o1.ingest.de.sentry.io/222')"
}

# ── SCRIPT BYTES (#13414, no terraform) ─────────────────────────────────────────────────────
# Names the broken clip-chomp fact even where the render rows SKIP.
echo "SCRIPT BYTES"
# The one definition is bastion-lint.py script-bytes; hb_render_ok's chomp_fact calls the same mode.
script_bytes_ok() { python3 "$LINT" script-bytes "$1"; }
for s in "${SCRIPTS[@]}"; do check "script bytes: $s is clip-chomp safe" PASS script_bytes_ok "$DIR/$s"; done
sb_row() { # <label> <expected fact> <python transform of b>
  local d="$WORK/sb"; mkdir -p "$d"
  python3 -c 'import sys; b = open(sys.argv[1], "rb").read(); open(sys.argv[2], "wb").write(eval(sys.argv[3]))' "$EGRESS_SH" "$d/bastion-egress.sh" "$3" \
    || harness "could not build the $1 copy"
  EXPECT="bastion-egress.sh: $2" check "script bytes mutant: $1" RED script_bytes_ok "$d/bastion-egress.sh"
}
# One RED row per class (CTO ruling B, 2026-12-04).
sb_row "a CR line ending" "CR" 'b.replace(b"\n", b"\r\n", 1)'
sb_row "a C0 control (ESC)" "YAML-unsafe character U+001B" 'b.replace(b"\n", b"\n\x1b", 1)'
sb_row "a C1 control (NEL)" "YAML-unsafe character U+0085" 'b.replace(b"\n", b"\n\xc2\x85", 1)'
sb_row "a LINE SEPARATOR (U+2028)" "YAML-unsafe character U+2028" 'b.replace(b"\n", b"\n\xe2\x80\xa8", 1)'
sb_row "a BOM (U+FEFF) mid-file" "YAML-unsafe character U+FEFF" 'b.replace(b"\n", b"\n\xef\xbb\xbf", 1)'
sb_row "a noncharacter (U+FFFE)" "YAML-unsafe character U+FFFE" 'b.replace(b"\n", b"\n\xef\xbf\xbe", 1)'
sb_row "an invalid UTF-8 byte" "invalid UTF-8" 'b.replace(b"\n", b"\n\xff", 1)'
sb_row "no final LF" "no final LF" 'b[:-1]'
sb_row "a trailing blank line" "trailing blank line" 'b + b"\n"'
sb_row "a leading whitespace-only line" "blank first line" 'b"  \n" + b'
sb_row "a blank line, then an indented line" "blank first line" 'b"\n  " + b'
sb_row "an indented first line" "indented first line" 'b"  " + b'
# The template's only directives are the connector blocks (#12867 C-a, F1 render rule; plan Guard 1) and the
# prose blocks (CTO Q1, 2026-12-10): whole column-0 lines `%{ if bastion_tunnel_connector ~}` or
# `%{ if !bastion_tunnel_connector ~}`, each closed by `%{ endif ~}`, balanced and unnested, never on line 1
# (`#cloud-config` stays first and outside every block) and never on the line beside a raw-script slot
# (terraform scans comments too, and a directive beside a raw slot is invisible in the render). A prose block
# holds whole comment lines only (no shebang), so the connector-on render drops prose and nothing else.
# Anything else naming a directive is red.
no_directive() { python3 - "$1" <<'PY'
import re, sys
L = open(sys.argv[1]).read().split("\n")
IF, PIF, END = "%{ if bastion_tunnel_connector ~}", "%{ if !bastion_tunnel_connector ~}", "%{ endif ~}"
SLOT = re.compile(r"^\s*\$\{indent\(\d+, [a-z0-9_]+\)\}$")
COM = re.compile(r"^\s*#(?!!)")
bad, open_kind, body = [], None, 0
for i, l in enumerate(L):
    if open_kind == "prose" and l != END and not ("%{" not in l and COM.match(l)):
        bad.append("template directive: a prose block holds a line that is not a whole comment line at line %d: %r" % (i + 1, l))
    if "%{" not in l:
        body += 1
        continue
    if l in (IF, PIF):
        if open_kind:
            bad.append("template directive: a block nested in another at line %d" % (i + 1))
        open_kind, body = ("prose" if l == PIF else "connector"), 0
    elif l == END:
        if not open_kind:
            bad.append("template directive: an endif with no open block at line %d" % (i + 1))
        elif body == 0:
            bad.append("template directive: an empty block closes at line %d" % (i + 1))
        open_kind = None
    else:
        bad.append("template directive: line %d is not a whole column-0 connector or prose if/endif line: %r" % (i + 1, l))
        continue
    if i == 0:
        bad.append("template directive: line 1 is a directive (#cloud-config must stay line 1, outside every block)")
    if any(0 <= j < len(L) and SLOT.match(L[j]) for j in (i - 1, i + 1)):
        bad.append("template directive: line %d is beside a raw-script slot" % (i + 1))
if open_kind:
    bad.append("template directive: a %s block never closed" % open_kind)
if bad:
    sys.exit("\n".join(bad))
PY
}
check "script bytes: the template's only directives are balanced, unnested column-0 connector and prose blocks" PASS no_directive "$TPL"
if mutate "$TPL" "$WORK/sb/dir.yml" '      ${indent(6, bastion_egress_sh)}
' '      ${indent(6, bastion_egress_sh)}
      %{ if true }%{ endif }
' > "$WORK/sb/dir.out"; then EXPECT="template directive" check "script bytes mutant: a template directive after the egress slot" RED no_directive "$WORK/sb/dir.yml"
else cases=$((cases + 1)); fail "script bytes mutant: a template directive after the egress slot (did not land)" "$(cat "$WORK/sb/dir.out")"; fi
# Guard 1 rows 2-4 (no_directive): a connector block beside a raw slot, one block nested in another, a directive
# indented off column 0. Each edits a copy of the template and must land.
nd_mut() { # <label> <from> <to> <expected>
  if mutate "$TPL" "$WORK/sb/nd.yml" "$2" "$3" > "$WORK/sb/nd.out"; then EXPECT="$4" check "guard 1 mutant: $1" RED no_directive "$WORK/sb/nd.yml"
  else cases=$((cases + 1)); fail "guard 1 mutant: $1 (did not land)" "$(cat "$WORK/sb/nd.out")"; fi
}
nd_mut "2b: a connector block beside the egress raw slot" '      ${indent(6, bastion_egress_sh)}
' '      ${indent(6, bastion_egress_sh)}
%{ if bastion_tunnel_connector ~}
      # connector
%{ endif ~}
' "beside a raw-script slot"
nd_mut "3: one connector block nested in another" '%{ if bastion_tunnel_connector ~}
  - {name: cloudflared,' '%{ if bastion_tunnel_connector ~}
%{ if bastion_tunnel_connector ~}
%{ endif ~}
  - {name: cloudflared,' "nested in another"
nd_mut "4: a connector directive off column 0" '%{ if bastion_tunnel_connector ~}
  - {name: cloudflared,' '  %{ if bastion_tunnel_connector ~}
  - {name: cloudflared,' "not a whole column-0 connector or prose if/endif line"
# CTO Q1 prose-block mutants: a non-comment line inside one, line 1 inside one, one nested in a connector block,
# and one beside a raw slot. Each must land on the real template.
nd_mut "P1: a non-comment line inside a prose block" '#cloud-config
%{ if !bastion_tunnel_connector ~}
' '#cloud-config
%{ if !bastion_tunnel_connector ~}
runcmd: []
' "not a whole comment line"
nd_mut "P2: line 1 (#cloud-config) inside a prose block" '#cloud-config
' '%{ if !bastion_tunnel_connector ~}
#cloud-config
%{ endif ~}
' "line 1 is a directive"
nd_mut "P3: a prose block nested in a connector block" '%{ if bastion_tunnel_connector ~}
  - {name: cloudflared,' '%{ if bastion_tunnel_connector ~}
%{ if !bastion_tunnel_connector ~}
# nested prose
%{ endif ~}
  - {name: cloudflared,' "nested in another"
nd_mut "P4: a prose block beside the egress raw slot" '      ${indent(6, bastion_egress_sh)}
' '      ${indent(6, bastion_egress_sh)}
%{ if !bastion_tunnel_connector ~}
      # prose
%{ endif ~}
' "beside a raw-script slot"
# No expression on a comment line (a comment is template text too), and exactly these expressions, each
# once, over exactly tpl_inputs' keys: a new slot or a re-wrapped one (base64encode in an indent) is red here.
tpl_exprs_ok() { python3 - "$1" "$(tpl_inputs x y z)" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
c = [l.strip() for l in t.splitlines() if l.lstrip().startswith("#") and "${" in l]
if c: sys.exit("template expression on a comment line: %r" % c)
WANT = sorted(["indent(4, host_ssh_ed25519_private_key)", "host_ssh_ed25519_public_key", "sentry_ingest_host",
               "bastion_betterstack_ingest_host", "indent(6, bastion_egress_sh)", "bastion_heartbeat_env_b64",
               "indent(6, bastion_heartbeat_sh)", "bastion_kernel_marker_env_b64", "indent(6, bastion_kernel_marker_sh)",
               "sentry_dsn", "host_name", "private_ip",
               # (#12867 PR B) the proof script raw, the pin and the gate env's two addresses, the jump inputs.
               "indent(6, bastion_hostkey_proof_sh)", "host_ssh_ed25519_public_key", "private_ip", "private_ip",
               "bastion_permitopen", "bastion_jump_set", "ssh_source_ip", "ssh_source_ip", "ssh_source_ip",
               "jump_authorized_key",
               # (#12867 J-log) the jump login log raw, and the log row's copy of the jump set.
               "indent(6, bastion_jump_log_sh)", "bastion_jump_set",
               # (#12867 C-a) inside the connector blocks only: the token env (base64), the id sender's DSN, the
               # helper raw, the origin elements, and the loopback key line's source and key (F16).
               "bastion_tunnel_token_env_b64", "sentry_dsn", "indent(6, bastion_connector_sh)",
               "bastion_connector_origin_elems", "private_ip", "jump_authorized_key",
               # (#13782 D4) the deploy. origin's trust anchor (base64), inside the connector block only.
               "bastion_webhook_tls_ca_b64",
               # (#13894 ruling A) the id sender's identity-project DSN, inside the connector block only.
               "bastion_identity_dsn",
               # (#12868 PR 1) the deploy. target of the probe's start rule, inside the connector block only.
               "bastion_deploy_origin"])
got = sorted(re.findall(r"(?<!\$)\$\{([^}]*)\}", t))
if got != WANT: sys.exit("template expressions: extra %r, missing %r" % ([e for e in got if e not in WANT or got.count(e) > WANT.count(e)], [e for e in WANT if e not in got]))
keys = sorted(k for k in re.findall(r"([a-z0-9_]+)=", sys.argv[2].split("{", 1)[1]) if not k.startswith(("HEARTBEAT_URL", "LOGS_")))
used = sorted((set(re.findall(r"[a-z][a-z0-9_]*", " ".join(WANT))) - {"indent"}) | set(re.findall(r"^%\{ if ([a-z0-9_]+) ~\}$", t, re.M)))
if used != keys: sys.exit("template expressions name %r, tpl_inputs has %r" % (used, keys))
PY
}
check "script bytes: the template's expressions are exactly the pinned ones over tpl_inputs" PASS tpl_exprs_ok "$TPL"
if mutate "$TPL" "$WORK/sb/cexpr.yml" '# (#12867 PR B) Every boot, before the network' '# (#12867 PR B, ${host_name}) Every boot, before the network' > "$WORK/sb/cexpr.out"; then
  EXPECT="template expression on a comment line" check "script bytes mutant: an expression on a comment line" RED tpl_exprs_ok "$WORK/sb/cexpr.yml"
else cases=$((cases + 1)); fail "script bytes mutant: an expression on a comment line (did not land)" "$(cat "$WORK/sb/cexpr.out")"; fi
if mutate "$TPL" "$WORK/sb/wexpr.yml" '${indent(6, bastion_egress_sh)}' '${indent(6, base64encode(bastion_egress_sh))}' > "$WORK/sb/wexpr.out"; then
  EXPECT="template expressions: extra" check "script bytes mutant: the egress slot re-wrapped in base64encode" RED tpl_exprs_ok "$WORK/sb/wexpr.yml"
else cases=$((cases + 1)); fail "script bytes mutant: the egress slot re-wrapped in base64encode (did not land)" "$(cat "$WORK/sb/wexpr.out")"; fi

# (#13782 review F5) bastion-runcmd-rehearsal.test.sh's render() map must name exactly tpl_inputs's keys: that suite
# is docker-only and not required, and it went red when a template key was added here and not there.
brh_keys_ok() { python3 - "$1" "$(tpl_inputs x y z)" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
m = re.search(r"inputs=\"\$\(printf '\{ (.*?) \}'", s)
if not m: sys.exit("rehearsal render() inputs map not found")
k = lambda t: sorted(x for x in re.findall(r"([a-z0-9_]+)=", t) if not x.startswith(("HEARTBEAT_URL", "LOGS_")))
want, got = k(sys.argv[2].split("{", 1)[1]), k(m.group(1))
if not want: sys.exit("tpl_inputs has no keys (precondition)")
if got != want: sys.exit("rehearsal map keys differ: missing %r, extra %r" % (sorted(set(want) - set(got)), sorted(set(got) - set(want))))
PY
}
check "rehearsal parity: bastion-runcmd-rehearsal.test.sh render() names exactly tpl_inputs's keys" PASS brh_keys_ok "$DIR/bastion-runcmd-rehearsal.test.sh"
if mutate "$DIR/bastion-runcmd-rehearsal.test.sh" "$WORK/sb/brh.sh" ' bastion_webhook_tls_ca_b64=%s,' '' > "$WORK/sb/brh.out"; then
  EXPECT="missing ['bastion_webhook_tls_ca_b64']" check "rehearsal parity mutant: the CA key dropped from the rehearsal map" RED brh_keys_ok "$WORK/sb/brh.sh"
else cases=$((cases + 1)); fail "rehearsal parity mutant: the CA key dropped from the rehearsal map (did not land)" "$(cat "$WORK/sb/brh.out")"; fi

# ── Render (terraform templatefile) ─────────────────────────────────────────────────────────
if ! command -v terraform >/dev/null 2>&1; then
  if [[ -n "${CI:-}" ]]; then printf 'bastion: FAIL (terraform is absent under CI; the render-based half cannot run)\n' >&2; exit 1; fi
  echo "[skip] terraform not installed locally; EGRESS/HOSTKEY/BUDGET rows not executed"
  printf 'bastion: SKIP-PARTIAL (%d assertions, %d failed)\n' "$cases" "$fails"
  [[ "$fails" -eq 0 ]]; exit $?
fi
command -v ssh-keygen >/dev/null 2>&1 || harness "ssh-keygen is required for the fixture host key"
mkdir -p "$WORK/tf" "$WORK/k"
ssh-keygen -q -t ed25519 -N '' -C 'fixture' -f "$WORK/k/key" || harness "ssh-keygen failed"
ssh-keygen -q -t ed25519 -N '' -C 'other' -f "$WORK/k/other" || harness "ssh-keygen failed"
ssh-keygen -q -t ed25519 -N '' -C 'jump' -f "$WORK/k/jump" || harness "ssh-keygen failed"
# render <template> <egress-script> <out> [private-key] [public-key]
render() {
  local priv="${4:-$WORK/k/key}" pub="${5:-$WORK/k/key.pub}"
  printf 'templatefile("%s", %s)\n' "$1" "$(tpl_inputs "$2" "$priv" "$pub")" | terraform -chdir="$WORK/tf" console > "$3" 2> "$3.err" \
    || harness "terraform render failed: $(head -c 400 "$3.err")"
}
# render_stored <template> <egress-script> <out>: the STORED form, bastion.tf's base64gzip() of the render.
render_stored() {
  printf 'base64gzip(templatefile("%s", %s))\n' "$1" "$(tpl_inputs "$2" "$WORK/k/key" "$WORK/k/key.pub")" | terraform -chdir="$WORK/tf" console > "$3" 2> "$3.err" \
    || harness "terraform base64gzip render failed: $(head -c 400 "$3.err")"
}
render "$TPL" "$EGRESS_SH" "$WORK/real.raw"
body() { python3 - "$1" <<'PY'
import sys
L = open(sys.argv[1]).read().splitlines()
if L and L[0].lstrip().startswith("<<"): L = L[1:-1]
sys.stdout.write("\n".join(L) + "\n")
PY
}
body "$WORK/real.raw" > "$WORK/real.yml"

# ── EGRESS (Guard 2) ────────────────────────────────────────────────────────────────────────
echo "EGRESS"
EG_RED=()
check "egress: the real render passes" PASS python3 "$LINT" egress "$WORK/real.raw" "$TF"
egress_row() { # <label> <want> <tpl|sh|tf> <from> <to> [expected-message]
  local label="$1" want="$2" which="$3" from="$4" to="$5" msg="${6:-}" t="$TPL" s="$EGRESS_SH" tf="$TF" n=$((cases + 1))
  case "$which" in
    tpl) t="$WORK/eg$n.yml"; mutate "$TPL" "$t" "$from" "$to" >/dev/null ;;
    sh)  s="$WORK/eg$n.sh";  mutate "$EGRESS_SH" "$s" "$from" "$to" >/dev/null ;;
    tf)  tf="$WORK/eg$n.tf"; mutate "$TF" "$tf" "$from" "$to" >/dev/null ;;
  esac || { cases=$((cases + 1)); fail "egress: $label (mutation did not land: the anchor line was reworded, or the fix this row guards was reverted)"; return; }
  render "$t" "$s" "$WORK/eg$n.raw"
  [[ "$want" == RED ]] && EG_RED+=("$WORK/eg$n.raw|$tf")
  EXPECT="$msg" check "egress: $label" "$want" python3 "$LINT" egress "$WORK/eg$n.raw" "$tf"
}
NTP_ROW='add rule inet soleur_bastion output meta skuid systemd-timesync udp dport 123 accept comment "soleur-egress: systemd-timesyncd"'
MD_DROP='      add rule inet soleur_bastion output ip daddr 169.254.169.254 drop
'
# add_row <cited nft row>: appends a row after the NTP row (the last baseline row).
add_row() { printf '%s\n      %s' "$NTP_ROW" "$1"; }
egress_row "1: an accept row with no comment" RED tpl "$NTP_ROW" 'add rule inet soleur_bastion output meta skuid systemd-timesync udp dport 123 accept' "no soleur-egress citation"
egress_row "2: the nftables baseline removed from the render (0 rows)" RED tpl '  - path: /etc/soleur/bastion-nftables.conf' '  - path: /etc/soleur/bastion-nftables.conf.disabled' "is absent from the render"
egress_row "3: a second uncited row after a cited first" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output tcp dport 22 accept')" "no soleur-egress citation"
egress_row "4: the output chain policy is accept" RED tpl 'add chain inet soleur_bastion output { type filter hook output priority 0; policy drop; }' 'add chain inet soleur_bastion output { type filter hook output priority 0; policy accept; }' "policy is not drop"
egress_row "5: a row cites cloudflared, which the render does not install" RED tpl '"soleur-egress: systemd-timesyncd"' '"soleur-egress: cloudflared"' "does not install"
egress_row "6: an accept-all row with a valid-looking citation" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output oifname "eth0" accept comment "soleur-egress: cloud-init"')" "accept-all shape"
egress_row "8: the refresh timer removed while hostname rows remain" RED tpl '  - path: /etc/systemd/system/bastion-egress.timer' '  - path: /etc/systemd/system/bastion-egress.timer.off' "refresh timer is not installed"
egress_row "9: a resolver hostname without a citation" RED sh 'security.ubuntu.com   soleur-egress: /etc/apt/sources.list.d/ubuntu.sources' 'security.ubuntu.com' "without a soleur-egress citation"
egress_row "9: a resolver hostname citing an uninstalled consumer" RED sh 'security.ubuntu.com   soleur-egress: /etc/apt/sources.list.d/ubuntu.sources' 'security.ubuntu.com   soleur-egress: /etc/apt/sources.list.d/extra.sources' "does not install"
egress_row "9: the heartbeat row without a citation" RED sh 'uptime.betterstack.com  soleur-egress: bastion-heartbeat.service' 'uptime.betterstack.com' "without a soleur-egress citation"
egress_row "9: the heartbeat unit removed while its row remains" RED tpl '  - path: /etc/systemd/system/bastion-heartbeat.service' '  - path: /etc/systemd/system/bastion-heartbeat.service.off' "does not install"
egress_row "10: the input chain policy is accept" RED tpl 'add chain inet soleur_bastion input { type filter hook input priority 0; policy drop; }' 'add chain inet soleur_bastion input { type filter hook input priority 0; policy accept; }' "policy is not drop"
egress_row "10: the input chain is absent" RED tpl '      add chain inet soleur_bastion input { type filter hook input priority 0; policy drop; }
' '' "declared 0 times"
egress_row "11: the table family is ip, not inet" RED tpl '      add table inet soleur_bastion' '      add table ip soleur_bastion' "not inet"
egress_row "11: hcloud_server.bastion has ipv6_enabled = true" RED tf 'ipv6_enabled = false' 'ipv6_enabled = true' "ipv6_enabled = false"
# Closed shape (#12866 review): every output accept names its destination, or is one of the two
# user-pinned daemon rows; nothing reaches the private network, the metadata endpoint or IPv6.
egress_row "14: a cited row to git-data:22" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output ip daddr 10.0.1.20 tcp dport 22 accept comment "soleur-egress: cloud-init"')" "private, loopback or link-local destination 10.0.1.20"
egress_row "14: a cited row to the whole private subnet on :22" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output ip daddr 10.0.1.0/24 tcp dport 22 accept comment "soleur-egress: cloud-init"')" "destination 10.0.1.0/24"
egress_row "14: a cited row to the registry (10.0.1.30:5000)" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output ip daddr { 192.0.2.9, 10.0.1.30 } tcp dport 5000 accept comment "soleur-egress: cloud-init"')" "destination 10.0.1.30"
egress_row "15: tcp/443 to any destination with a valid citation" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output tcp dport 443 accept comment "soleur-egress: cloud-init"')" "names no destination"
egress_row "15: tcp/22 to any destination with a valid citation" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output tcp dport 22 accept comment "soleur-egress: nftables.service"')" "names no destination"
egress_row "15: a root-only row with no destination (root reaches git-data:22)" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output meta skuid 0 tcp dport 22 accept comment "soleur-egress: cloud-init"')" "names no destination"
egress_row "15: the NTP row without its user pin" RED tpl "$NTP_ROW" 'add rule inet soleur_bastion output udp dport 123 accept comment "soleur-egress: systemd-timesyncd"' "names no destination"
egress_row "16: a full port range" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output ip daddr 192.0.2.9 tcp dport 1-65535 accept comment "soleur-egress: cloud-init"')" "a port range"
egress_row "16: a port set" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output ip daddr 192.0.2.9 tcp dport { 22, 443 } accept comment "soleur-egress: cloud-init"')" "a port set"
egress_row "16: a port set with no space" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output ip daddr 192.0.2.9 tcp dport{ 22, 443 } accept comment "soleur-egress: cloud-init"')" "a port set"
egress_row "16: a transport-header match" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output ip daddr 192.0.2.9 th sport 0-65535 accept comment "soleur-egress: cloud-init"')" "transport-header"
egress_row "16: a negated port" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output ip daddr 192.0.2.9 udp dport != 0 accept comment "soleur-egress: cloud-init"')" "a negation"
egress_row "16: an IPv6 match" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output meta nfproto ipv6 tcp dport 443 accept comment "soleur-egress: cloud-init"')" "an IPv6 match"
DHCP_OUT='      add rule inet soleur_bastion output meta skuid systemd-network udp sport 68 udp dport 67 accept comment "soleur-egress: systemd-networkd"
'
egress_row "17: the metadata drop removed" RED tpl "$MD_DROP" '' "no ip daddr 169.254.169.254 drop row"
egress_row "17: an accept row moved above the metadata drop" RED tpl "$MD_DROP$DHCP_OUT" "$DHCP_OUT$MD_DROP" "wrong side of the metadata drop"
egress_row "18: an input accept outside the DHCP reply" RED tpl 'add rule inet soleur_bastion input udp sport 67 udp dport 68 accept comment "soleur-egress: systemd-networkd"' 'add rule inet soleur_bastion input tcp dport 22 accept comment "soleur-egress: systemd-networkd"' "outside the closed set"
egress_row "19: the render writes the nftables package conffile" RED tpl '  - path: /etc/soleur/bastion-nftables.conf' '  - path: /etc/nftables.conf' "nftables package's conffile"
egress_row "20: ubuntu.sources written without preserve_sources_list" RED tpl 'apt:
  preserve_sources_list: true
' '' "preserve_sources_list"
egress_row "22: bastion-egress.service removed while hostname rows remain" RED tpl '  - path: /etc/systemd/system/bastion-egress.service' '  - path: /etc/systemd/system/bastion-egress.service.off' "bastion-egress.service is not installed"
egress_row "22: bastion-egress.sh carries no ALLOW list" RED sh "ALLOW='" "ALLOWED='" "carries no ALLOW list"
# 23 (#12941 FAULT-A): every skuid user is IMAGE_ASSUMED or owned by an apt_install package. Red on
# substance (the NTP row names systemd-timesync and nothing installs it), not on an anchor miss.
egress_row "23: systemd-timesyncd dropped from apt_install (the NTP row's user is then the image's to ship)" RED tpl 'curl linux-image-generic nftables systemd-timesyncd;' 'curl linux-image-generic nftables;' "names user systemd-timesync, whose package systemd-timesyncd is not in the apt_install list"
egress_row "23: a skuid row names a user no package or image contract provides" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output meta skuid chrony ip daddr 192.0.2.9 udp dport 123 accept comment "soleur-egress: cloud-init"')" "names user chrony, which is not in IMAGE_ASSUMED_USERS"
# 23c-e: nft takes `skuid` without `meta`, and `skgid` resolves a group the same way; each spelling
# refuses the whole ruleset on a host without the name, so each is traced (FAULT-A's class).
egress_row "23c: a bare skuid (no meta) names a user no package or image contract provides" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output skuid chrony ip daddr 192.0.2.9 udp dport 123 accept comment "soleur-egress: cloud-init"')" "names user chrony, which is not in IMAGE_ASSUMED_USERS"
egress_row "23d: a meta skgid row names a group no package or image contract provides" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output meta skgid chrony ip daddr 192.0.2.9 udp dport 123 accept comment "soleur-egress: cloud-init"')" "names group chrony, which is not in IMAGE_ASSUMED_GROUPS"
egress_row "23e: a bare skgid row names a group no package or image contract provides" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output skgid chrony ip daddr 192.0.2.9 udp dport 123 accept comment "soleur-egress: cloud-init"')" "names group chrony, which is not in IMAGE_ASSUMED_GROUPS"
# 23f: an apt_install package is a consumer only when it owns one (curl sends nothing by itself).
egress_row "23f: a row cites the curl package as its consumer" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output ip daddr 192.0.2.9 tcp dport 443 accept comment "soleur-egress: curl"')" "cites 'curl', which the render does not install"
# 23g: an apt-get install line in a shell comment installs nothing, so it cannot vouch for a user.
egress_row "23g: the only apt_install line is commented out" RED tpl '    n=0; until timeout 300 apt-get install' '    # n=0; until timeout 300 apt-get install' "no single bounded apt_install line"
# (#13157, rulings K7/R5) Exactly one optional ALLOW row, and it is the kernel marker's Logs row.
egress_row "25: a second optional ALLOW row (the Sentry row)" RED sh '@SENTRY_INGEST_HOST@  soleur-egress: cloud-init' '@SENTRY_INGEST_HOST@  soleur-egress: cloud-init  optional' "carries 2 optional rows"
egress_row "25: the Logs row made mandatory (no optional row left)" RED sh 'soleur-egress: bastion-kernel-marker.service  optional' 'soleur-egress: bastion-kernel-marker.service' "carries 0 optional rows"
egress_row "25: the optional flag moved to the heartbeat row" RED sh 'uptime.betterstack.com  soleur-egress: bastion-heartbeat.service
@BASTION_LOGS_INGEST_HOST@  soleur-egress: bastion-kernel-marker.service  optional' 'uptime.betterstack.com  soleur-egress: bastion-heartbeat.service  optional
@BASTION_LOGS_INGEST_HOST@  soleur-egress: bastion-kernel-marker.service' "only bastion-kernel-marker.service's Logs row may be optional"
egress_row "25: an unknown fourth field" RED sh 'soleur-egress: bastion-kernel-marker.service  optional' 'soleur-egress: bastion-kernel-marker.service  maybe' "the only fourth field is 'optional'"
egress_row "25: the kernel-marker unit removed while the Logs row remains" RED tpl '  - path: /etc/systemd/system/bastion-kernel-marker.service' '  - path: /etc/systemd/system/bastion-kernel-marker.service.off' "does not install"
# (#12867 J-log, Guard 2) The one jump log row: verdict-free, exact, directly above the jump accept row.
JLOG_ROW='      add rule inet soleur_bastion output meta skuid soleur-jump ip daddr { ${bastion_jump_set} } tcp dport 22 ct state new limit rate 30/minute burst 10 packets log prefix "soleur-jump-open " level info
'
JACC_ROW='      add rule inet soleur_bastion output meta skuid soleur-jump ip daddr { ${bastion_jump_set} } tcp dport 22 accept comment "soleur-egress: ssh.service"
'
egress_row "J2-1: the jump log row deleted" RED tpl "$JLOG_ROW" '' "0 jump log rows"
egress_row "J2-2: the jump log row also accepts" RED tpl "$JLOG_ROW" "${JLOG_ROW/level info/level info accept}" "0 jump log rows"
egress_row "J2-3: the jump log row drops" RED tpl "$JLOG_ROW" "${JLOG_ROW/level info/level info drop}" "carries a verdict"
egress_row "J2-4: the jump log row loses its user qualifier" RED tpl "$JLOG_ROW" "${JLOG_ROW/meta skuid soleur-jump /}" "the jump log row is not exactly"
egress_row "J2-5: the jump log row loses its rate limit" RED tpl "$JLOG_ROW" "${JLOG_ROW/limit rate 30\/minute burst 10 packets /}" "the jump log row is not exactly"
egress_row "J2-6: the jump log row moved below the jump accept row" RED tpl "$JLOG_ROW$JACC_ROW" "$JACC_ROW$JLOG_ROW" "not directly above the jump accept row"
egress_row "J2-7: a second verdict-free row (a counter)" RED tpl "$JACC_ROW" "$JACC_ROW      add rule inet soleur_bastion output tcp dport 22 counter
" "neither the metadata drop nor the jump log row"
# (#12867 PR B, Guards 3-4) The jump row and the connector row: exactly the derived set and source, one of each.
# "Another address" is the web-3 fixture literal 10.0.1.12 (web-hosts-generic.test.sh's #12910 convention).
JUMP_TPL='add rule inet soleur_bastion output meta skuid soleur-jump ip daddr { ${bastion_jump_set} } tcp dport 22 accept comment "soleur-egress: ssh.service"'
CONN_TPL='add rule inet soleur_bastion input ip saddr ${ssh_source_ip} ip daddr ${private_ip} tcp dport 22 accept comment "soleur-egress: ssh.service"'
egress_row "G4-1: the jump row loses its skuid" RED tpl 'meta skuid soleur-jump ip daddr { ${bastion_jump_set} } tcp dport 22 accept' 'ip daddr { ${bastion_jump_set} } tcp dport 22 accept' "private, loopback or link-local destination"
egress_row "G4-2: the jump set gains the registry address" RED tpl '{ ${bastion_jump_set} } tcp dport 22 accept' '{ ${bastion_jump_set}, 10.0.1.30 } tcp dport 22 accept' "is not exactly"
egress_row "G4-4: a second private-destination row after the compliant jump row" RED tpl "$JUMP_TPL" "$JUMP_TPL
      add rule inet soleur_bastion output meta skuid soleur-jump ip daddr 10.0.1.30 tcp dport 5000 accept comment \"soleur-egress: ssh.service\"" "a second private-destination row"
egress_row "G4-5: a private row for another user" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output meta skuid _apt ip daddr 10.0.1.20 tcp dport 22 accept comment "soleur-egress: cloud-init"')" "private, loopback or link-local destination 10.0.1.20"
egress_row "G4-6: the input row takes a source set" RED tpl 'ip saddr ${ssh_source_ip} ip daddr' 'ip saddr { ${ssh_source_ip}, 10.0.1.12 } ip daddr' "outside the closed set"
egress_row "G3-5: the connector row's source is another web host" RED tpl 'ip saddr ${ssh_source_ip} ip daddr' 'ip saddr 10.0.1.12 ip daddr' "outside the closed set"
egress_row "G3-7: a second, wider tcp/22 input row after the exact connector row" RED tpl "$CONN_TPL" "$CONN_TPL
      add rule inet soleur_bastion input tcp dport 22 accept comment \"soleur-egress: ssh.service\"" "2 tcp/22 input rows"
egress_row "G4: the jump row removed" RED tpl "
      $JUMP_TPL" '' "no jump row"
egress_row "G3: the connector row removed" RED tpl "
      $CONN_TPL" '' "no connector row"
egress_row "G4: the jump account is not created by the render (system: false)" RED tpl '    system: true
' '    system: false
' "names user soleur-jump, which is not in IMAGE_ASSUMED_USERS"
egress_row "G4-H: the jump set in another order" PASS tpl '{ ${bastion_jump_set} } tcp dport 22 accept' "{ $(printf '%s\n' $JUMP_TARGETS | sort -r | paste -sd, - | sed 's/,/, /g') } tcp dport 22 accept"
egress_row "J2-H: the log row's jump set in another order" PASS tpl '{ ${bastion_jump_set} } tcp dport 22 ct state new' "{ $(printf '%s\n' $JUMP_TARGETS | sort -r | paste -sd, - | sed 's/,/, /g') } tcp dport 22 ct state new"
egress_row "CF-1: static add element in bastion-nftables.conf" RED tpl "$NTP_ROW" "$(add_row 'add element inet soleur_bastion soleur_egress_allow { 104.18.0.109 }')" "forbidden statement"
egress_row "CF-2: inline elements = in bastion-nftables.conf" RED tpl "$NTP_ROW" "$(add_row 'add set inet soleur_bastion soleur_egress_bad { type ipv4_addr; elements = { 104.18.0.109 }; }')" "elements ="
egress_row "CF-3: insert rule in bastion-nftables.conf" RED tpl "$NTP_ROW" "$(add_row 'insert rule inet soleur_bastion output tcp dport 80 accept comment "soleur-egress: cloud-init"')" "forbidden statement"
egress_row "CF-4: unpinned add rule outside top-level BATCH in bastion-egress.sh" RED sh '[[ -z "$logs_ips" ]] || BATCH+="add element inet soleur_bastion soleur_egress_logs { ${logs_ips} }' '[[ -z "$logs_ips" ]] || BATCH+="add element inet soleur_bastion soleur_egress_logs { ${logs_ips} }
"
echo "add rule inet soleur_bastion output tcp dport 80 accept" >/dev/null # decoy' "unpinned add rule/chain/table/set"
egress_row "CF-5: forbidden nft verb insert rule in bastion-egress.sh" RED sh '[[ -z "$logs_ips" ]] || BATCH+="add element inet soleur_bastion soleur_egress_logs { ${logs_ips} }' '[[ -z "$logs_ips" ]] || BATCH+="add element inet soleur_bastion soleur_egress_logs { ${logs_ips} }
"
_x="insert rule inet soleur_bastion output tcp dport 80 accept"' "forbidden nft verb"
egress_row "CF-6: BATCH+= unpinned add element to soleur_egress_allow in bastion-egress.sh" RED sh '[[ -z "$logs_ips" ]] || BATCH+="add element inet soleur_bastion soleur_egress_logs { ${logs_ips} }' '[[ -z "$logs_ips" ]] || BATCH+="add element inet soleur_bastion soleur_egress_logs { ${logs_ips} }
"
BATCH+="add element inet soleur_bastion soleur_egress_allow { 10.0.1.20 }
"' "unpinned BATCH+="
egress_row "CF-7: CF_BOOTSTRAP_HOST present in connector-off bastion-egress.env" RED tpl '      BASTION_LOGS_INGEST_HOST=${bastion_betterstack_ingest_host}' '      BASTION_LOGS_INGEST_HOST=${bastion_betterstack_ingest_host}
      CF_BOOTSTRAP_HOST=api.cftunnel.com' "CF_BOOTSTRAP_HOST"
egress_row "CF-8: semicolon-chained statement in bastion-nftables.conf" RED tpl '      add table inet soleur_bastion' '      add table inet soleur_bastion; add rule inet soleur_bastion output tcp dport 80 accept' "semicolon-chained"
egress_row "CF-9: extra chain in bastion-nftables.conf" RED tpl "$NTP_ROW" "$(add_row 'add chain inet soleur_bastion out2 { type filter hook output priority -1; policy accept; }')" "forbidden statement"
egress_row "CF-10: static public IP output rule outside DNS/connector in bastion-nftables.conf" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output ip daddr 104.16.0.0/13 tcp dport 443 accept comment "soleur-egress: cloud-init"')" "static literal destination"
egress_row "CF-11: non-cloudflared @set output rule in bastion-nftables.conf" RED tpl "$NTP_ROW" "$(add_row 'add rule inet soleur_bastion output meta skuid root ip daddr @soleur_egress_allow tcp dport 80 accept comment "soleur-egress: cloud-init"')" "unpinned @set"
egress_row "CF-12: BATCH reassignment smuggling in bastion-egress.sh" RED sh '[[ -z "$logs_ips" ]] || BATCH+="add element inet soleur_bastion soleur_egress_logs { ${logs_ips} }' '[[ -z "$logs_ips" ]] || BATCH+="add element inet soleur_bastion soleur_egress_logs { ${logs_ips} }
"
BATCH="${BATCH}add element inet soleur_bastion soleur_egress_allow { 10.0.1.20 }"' "unexpected BATCH= assignments"
egress_row "CF-13: inline elements = in bastion-egress.sh" RED sh 'add set inet soleur_bastion soleur_egress_logs { type ipv4_addr; }' 'add set inet soleur_bastion soleur_egress_logs { type ipv4_addr; elements = { 10.0.1.20 }; }' "inline elements ="
egress_row "CF-14: direct /usr/sbin/nft invocation in bastion-egress.sh" RED sh 'printf '\''%s'\'' "$BATCH" | nft -f - || die "nft -f failed"' 'printf '\''%s'\'' "$BATCH" | nft -f - || die "nft -f failed"
/usr/sbin/nft add element inet soleur_bastion soleur_egress_allow { 10.0.1.20 }' "invokes nft outside the canonical BATCH pipe"
egress_row "CF-15: soleur_egress_cf_bootstrap set declared in connector-off render" RED tpl "$NTP_ROW" "$(add_row 'add set inet soleur_bastion soleur_egress_cf_bootstrap { type ipv4_addr; }')" "does not install /etc/systemd/system/soleur-cloudflared.service"
egress_row "CF-16: tab-after-keyword add rule smuggling in bastion-egress.sh" RED sh 'add rule inet soleur_bastion output ip daddr @soleur_egress_logs tcp dport 443 meta skuid root accept comment \"soleur-egress: bastion-kernel-marker.service\"' 'add rule inet soleur_bastion output ip daddr @soleur_egress_logs tcp dport 443 meta skuid root accept comment \"soleur-egress: bastion-kernel-marker.service\"
add rule	inet soleur_bastion output tcp dport 80 accept' "no soleur-egress citation"
egress_row "CF-17: direct nft invocation in runcmd" RED tpl '    nft list set inet soleur_bastion soleur_egress_allow >/dev/null' '    nft list set inet soleur_bastion soleur_egress_allow >/dev/null
    nft add rule inet soleur_bastion output tcp dport 80 accept' "invokes nft or touches /etc/soleur/bastion-nftables.conf outside the pinned lines"
egress_row "CF-18: inline rule inside add chain block in bastion-nftables.conf" RED tpl 'add chain inet soleur_bastion output { type filter hook output priority 0; policy drop; }' 'add chain inet soleur_bastion output { type filter hook output priority 0; policy drop; tcp dport 80 accept; }' "forbidden statement"
egress_row "CF-19: ALLOW+= smuggling in bastion-egress.sh" RED sh 'ips=""
beat_ips=""' 'ALLOW+="evil.example.com soleur-egress: cloud-init"
ips=""
beat_ips=""' "unexpected ALLOW assignments"
egress_row "CF-20: inline table block inside BATCH literal in bastion-egress.sh" RED sh 'add rule inet soleur_bastion output ip daddr @soleur_egress_logs tcp dport 443 meta skuid root accept comment \"soleur-egress: bastion-kernel-marker.service\"' 'add rule inet soleur_bastion output ip daddr @soleur_egress_logs tcp dport 443 meta skuid root accept comment \"soleur-egress: bastion-kernel-marker.service\"
add table inet soleur_bastion { chain output { tcp dport 80 accept; }; }' "BATCH literal drifts"
egress_row "CF-21: nft=%s comment decoy beside direct nft call in runcmd" RED tpl '    nft list set inet soleur_bastion soleur_egress_allow >/dev/null' '    nft list set inet soleur_bastion soleur_egress_allow >/dev/null
    nft add rule inet soleur_bastion output tcp dport 80 accept # nft=%s' "invokes nft or touches /etc/soleur/bastion-nftables.conf outside the pinned lines"
egress_row "CF-H: a comment mentioning add rule in bastion-egress.sh is allowed" PASS sh 'ENV_FILE=' '# note: add rule inet soleur_bastion output accept is never emitted here
ENV_FILE='
EG_RED_N=85
egress_row "H2: a cited row with reordered match fields and extra spaces" PASS tpl "$NTP_ROW" 'add rule inet soleur_bastion output   meta skuid systemd-timesync   udp   dport 123    accept   comment "soleur-egress: systemd-timesyncd"'
h1="$(passes=0; fails=0; for r in "${EG_RED[@]}"; do check x RED true "${r%%|*}" "${r#*|}" >/dev/null; done; printf '%s %s' "$passes" "$fails")"
cases=$((cases + 1))
if [[ "${#EG_RED[@]}" -eq "$EG_RED_N" && "$h1" == "0 $EG_RED_N" ]]; then pass "egress H1: all $EG_RED_N RED rows fail against a lint replaced by true"; else fail "egress H1: rows=${#EG_RED[@]} neutered=$h1"; fi
# Zero-item floors: a check that examined nothing must fail, never pass vacuously.
python3 - "$WORK/real.yml" "$WORK/zero.yml" <<'PY' || harness "could not build the zero-rule render"
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
for w in doc["write_files"]:
    if w["path"] == "/etc/soleur/bastion-nftables.conf":
        w["content"] = "\n".join(l for l in w["content"].splitlines() if not l.strip().startswith("add rule")) + "\n"
    if w["path"] == "/usr/local/sbin/bastion-egress.sh":
        w["content"] = "\n".join(l for l in w["content"].splitlines() if not l.startswith("add rule")) + "\n"
open(sys.argv[2], "w").write(yaml.safe_dump(doc))
PY
EXPECT="0 rule rows checked" check "egress floor: a render with zero rule rows" RED python3 "$LINT" egress "$WORK/zero.yml" "$TF"

# Row 7: the rendered ruleset parses (nft -c). The checker must first prove it discriminates.
python3 - "$WORK/real.yml" "$WORK" <<'PY' || harness "could not extract the ruleset from the render"
import re, sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
f = {w["path"]: w for w in doc["write_files"]}
base = f["/etc/soleur/bastion-nftables.conf"]["content"]
sh = f["/usr/local/sbin/bastion-egress.sh"]["content"]
rows = [l.replace('\\"', '"') for l in sh.splitlines() if re.match(r"^add (set|element|rule) ", l)]
# (#13157, #14823) Extract conditional BATCH+= rows for connector-OFF nft -c: exclude soleur_egress_cf_bootstrap
# (declared only in the connector-ON baseline; connector-ON full-batch nft -c is validated in the connector section).
cond_rows = [m.group(1).replace('\\"', '"') for m in (re.search(r'BATCH\+="(add element [^"]*)$', l) for l in sh.splitlines()) if m]
off_cond = [r for r in cond_rows if "soleur_egress_cf_bootstrap" not in r]
assert len(off_cond) == 1 and "soleur_egress_logs { ${logs_ips} }" in off_cond[0], "expected exactly 1 OFF conditional element line (soleur_egress_logs), got %r" % off_cond
rows += off_cond
rows = [r.replace("${ips}", "192.0.2.10, 192.0.2.11").replace("${beat_ips}", "192.0.2.12").replace("${logs_ips}", "192.0.2.13") for r in rows]
# nft resolves `meta skuid <name>` against THIS host's passwd at parse time; a user the bastion has
# (Ubuntu's _apt) may be absent here (a non-Debian dev box), so only absent names become root.
import pwd
def known(u):
    try:
        pwd.getpwnam(u); return u
    except KeyError:
        return "root"
fix = lambda t: re.sub(r"(?<![\w-])(_apt|systemd-timesync|systemd-network|soleur-jump)(?![\w-])", lambda m: known(m.group(1)), t)
base, rows = fix(base), [fix(r) for r in rows]
open(sys.argv[2] + "/base.nft", "w").write(base)
open(sys.argv[2] + "/full.nft", "w").write('include "%s/base.nft"\n' % sys.argv[2] + "\n".join(rows) + "\n")
PY
NFT_CHECK=""
if command -v nft >/dev/null 2>&1; then
  if unshare -rn true 2>/dev/null; then NFT_CHECK="unshare -rn nft"
  elif [[ "$(id -u)" -eq 0 ]]; then NFT_CHECK="nft"
  elif sudo -n true >/dev/null 2>&1; then NFT_CHECK="sudo -n nft"; fi
fi
nftc() { $NFT_CHECK -c -f "$1" >/dev/null 2>&1; }
printf 'add table inet probe_ok\nadd chain inet probe_ok o { type filter hook output priority 0; policy drop; }\nadd rule inet probe_ok o udp dport 123 accept\n' > "$WORK/good.nft"
printf 'add table inet probe_bad\nadd chain inet probe_bad o { type filter hook output priority 0; policy drop; }\nadd rule inet probe_bad o ip daddr NOT.AN.IP accept\n' > "$WORK/bad.nft"
NFT_RAN=0
if [[ -n "$NFT_CHECK" ]] && nftc "$WORK/good.nft" && ! nftc "$WORK/bad.nft"; then
  NFT_RAN=1
  cases=$((cases + 1)); if nftc "$WORK/full.nft"; then pass "egress 7: the rendered ruleset parses under nft -c"; else fail "egress 7: the rendered ruleset does not parse" "$($NFT_CHECK -c -f "$WORK/full.nft" 2>&1 | head -3)"; fi
  sed 's/udp dport 123 accept/udp dport 123 acept/' "$WORK/base.nft" > "$WORK/base-bad.nft"
  sed "s#$WORK/base.nft#$WORK/base-bad.nft#" "$WORK/full.nft" > "$WORK/full-bad.nft"
  cases=$((cases + 1)); if cmp -s "$WORK/base.nft" "$WORK/base-bad.nft"; then fail "egress 7: syntax mutation did not land"; elif nftc "$WORK/full-bad.nft"; then fail "egress 7: a syntax error in the render is NOT caught"; else pass "egress 7: a syntax error in the render is caught"; fi
elif [[ -n "${CI:-}" ]] && command -v nft >/dev/null 2>&1; then
  cases=$((cases + 1)); fail "egress 7: nft is installed under CI but cannot discriminate (no userns, root or sudo)"
else
  echo "  skip egress 7: nft -c needs nft plus a user namespace, root or passwordless sudo (a present-but-undiscriminating nft FAILs under CI)"
fi

# Row 13: bastion-egress.sh never empties the set when one lookup fails (fixture resolver).
mkdir -p "$WORK/egbin"
cat > "$WORK/egbin/getent" <<'STUB'
#!/bin/sh
[ "$1" = ahostsv4 ] || exit 2
case "$2" in
  "$EG_FAIL_HOST") exit 2 ;;
  "$EG_TIMEOUT_HOST") exit 124 ;;
  "$EG_PRIV_HOST") echo "10.0.1.20 STREAM $2" ;;
  "$EG_ODD_HOST") for a in $EG_ODD_ANSWER; do printf '%s STREAM %s\n%s DGRAM\n%s RAW\n' "$a" "$2" "$a" "$a"; done ;;
  api.cftunnel.com)
    if [ "${EG_CF_FORBID:-0}" = 1 ]; then echo "$2" >> "$EG_CF_HIT"; exit 99; fi
    for a in ${EG_CF_ANSWERS:-104.18.1.109 104.18.0.109}; do printf '%s STREAM %s\n%s DGRAM\n%s RAW\n' "$a" "$2" "$a" "$a"; done ;;
  archive.ubuntu.com) echo "192.0.2.1 STREAM archive.ubuntu.com" ;;
  security.ubuntu.com) echo "192.0.2.2 STREAM security.ubuntu.com" ;;
  o1.ingest.de.sentry.io) echo "192.0.2.3 STREAM o1.ingest.de.sentry.io" ;;
  o2.ingest.us.sentry.io) echo "192.0.2.9 STREAM o2.ingest.us.sentry.io" ;;
  uptime.betterstack.com) for a in 192.0.2.4 192.0.2.5; do printf '%s STREAM %s\n%s DGRAM\n%s RAW\n' "$a" "$2" "$a" "$a"; done ;;  # getent's real shape
  s0000001.fixture-region.betterstackdata.com) for a in 192.0.2.6 192.0.2.7; do printf '%s STREAM %s\n%s DGRAM\n%s RAW\n' "$a" "$2" "$a" "$a"; done ;;  # two addresses, getent's real shape
  *) exit 2 ;;
esac
STUB
# The stamp's state when nft runs, so a stamp written before the load is visible in the log.
cat > "$WORK/egbin/nft" <<'STUB'
#!/bin/sh
{ echo "ARGV $* STAMP=$(cat "$BASTION_EGRESS_STAMP" 2>/dev/null)"; cat; echo; } >> "$EG_NFT_LOG"
[ "$1 $EG_FAIL_LOAD" != "-f 1" ] || exit 1
STUB
chmod +x "$WORK/egbin/getent" "$WORK/egbin/nft"
printf 'SENTRY_INGEST_HOST=o1.ingest.de.sentry.io\nBASTION_LOGS_INGEST_HOST=%s\n' "$LOGS_HOST" > "$WORK/eg.env"
cp "$WORK/base.nft" "$WORK/eg-base.nft"
printf 'SENTRY_INGEST_HOST=o2.ingest.us.sentry.io\nBASTION_LOGS_INGEST_HOST=%s\n' "$LOGS_HOST" > "$WORK/eg2.env"
EG_STAMP="$WORK/egress.ok"
EG_FAIL_LOAD=""
EG_ENV="$WORK/eg.env"
EG_PATH=""
run_egress() { # <script> <fail-host> [private-answer-host] -> sets EG_RC and EG_LOG
  : > "$WORK/nft.log"
  EG_RC=0
  # The script's stamp path is a constant (no env seam on a write); the run uses a copy pointed at $EG_STAMP.
  sed "s|^STAMP=/run/bastion-egress.ok\$|STAMP=$EG_STAMP|" "$1" > "$WORK/eg-run.sh"
  grep -qxF "STAMP=$EG_STAMP" "$WORK/eg-run.sh" || { EG_RC=99; EG_LOG="the stamp path did not land"; return; }
  env -i PATH="${EG_PATH:+$EG_PATH:}$WORK/egbin:/usr/bin:/bin" EG_FAIL_HOST="$2" EG_TIMEOUT_HOST="${EG_TIMEOUT_HOST:-none}" EG_PRIV_HOST="${3:-none}" EG_NFT_LOG="$WORK/nft.log" \
    EG_ODD_HOST="${EG_ODD_HOST:-none}" EG_ODD_ANSWER="${EG_ODD_ANSWER:-}" \
    EG_CF_FORBID="${EG_CF_FORBID:-0}" EG_CF_HIT="$WORK/cf.hit" EG_CF_ANSWERS="${EG_CF_ANSWERS:-104.18.1.109 104.18.0.109}" \
    EG_FAIL_LOAD="$EG_FAIL_LOAD" BASTION_EGRESS_STAMP="$EG_STAMP" BASTION_EGRESS_ENV="$EG_ENV" BASTION_EGRESS_BASELINE="$WORK/eg-base.nft" \
    bash "$WORK/eg-run.sh" > "$WORK/eg.out" 2>&1 || EG_RC=$?
  EG_LOG="$(cat "$WORK/nft.log")"
}
# The whole batch, exactly: the baseline, three sets, their element lines, three rules, nothing else. Checked,
# then loaded, once each. So an extra rule, element, port or user is red here whatever its spelling. The
# logs element line is absent when the optional Logs row was skipped (eg_want's second argument "skip").
# Optional third argument supplies the comma-separated cf-bootstrap element list (connector-ON).
eg_want() { # <allow addresses> [skip|keep] [cf-bootstrap addresses]
  local logs_el="
add element inet soleur_bastion soleur_egress_logs { 192.0.2.6, 192.0.2.7 }"
  [[ "${2:-}" != skip ]] || logs_el=""
  local cf_el=""
  [[ -z "${3:-}" ]] || cf_el="
add element inet soleur_bastion soleur_egress_cf_bootstrap { $3 }"
  local b="include \"$WORK/eg-base.nft\"
add set inet soleur_bastion soleur_egress_allow { type ipv4_addr; }
add element inet soleur_bastion soleur_egress_allow { $1 }
add set inet soleur_bastion soleur_egress_beat { type ipv4_addr; }
add element inet soleur_bastion soleur_egress_beat { 192.0.2.4, 192.0.2.5 }
add rule inet soleur_bastion output ip daddr @soleur_egress_allow tcp dport 443 meta skuid { root, _apt } accept comment \"soleur-egress: bastion-egress.service\"
add rule inet soleur_bastion output ip daddr @soleur_egress_beat tcp dport 443 meta skuid root accept comment \"soleur-egress: bastion-heartbeat.service\"
add set inet soleur_bastion soleur_egress_logs { type ipv4_addr; }
add rule inet soleur_bastion output ip daddr @soleur_egress_logs tcp dport 443 meta skuid root accept comment \"soleur-egress: bastion-kernel-marker.service\"$logs_el$cf_el"
  printf 'ARGV -c -f - STAMP=\n%s\n\nARGV -f - STAMP=\n%s' "$b" "$b"
}
EG_ALLOWED="192.0.2.1, 192.0.2.2, 192.0.2.3"
rm -f "$EG_STAMP"; run_egress "$EGRESS_SH" none
cases=$((cases + 1))
if [[ "$EG_RC" -eq 0 && "$EG_LOG" == "$(eg_want "$EG_ALLOWED")" ]]; then
  pass "egress 13: all lookups succeed -> exactly one checked and loaded batch, the heartbeat address in the root-only set"
else fail "egress 13: the happy run (rc=$EG_RC)" "$(cat "$WORK/eg.out") $EG_LOG"; fi
rm -f "$EG_STAMP"; EG_ENV="$WORK/eg2.env"; run_egress "$EGRESS_SH" none; EG_ENV="$WORK/eg.env"
cases=$((cases + 1))
if [[ "$EG_RC" -eq 0 && "$EG_LOG" == "$(eg_want "192.0.2.1, 192.0.2.2, 192.0.2.9")" ]]; then
  pass "egress 13: the Sentry address follows the env file, not a literal in the script"
else fail "egress 13: the second ingest host (rc=$EG_RC)" "$(cat "$WORK/eg.out") $EG_LOG"; fi
eg13_mut() { # <label> <from> <to>: the mutant still loads, and its batch is not the expected one
  rm -f "$WORK/eg-b.sh" "$EG_STAMP"; cases=$((cases + 1))
  mutate "$EGRESS_SH" "$WORK/eg-b.sh" "$2" "$3" > "$WORK/m.out"
  [[ -s "$WORK/eg-b.sh" ]] || { fail "egress 13 mutant: $1 (did not land)" "$(cat "$WORK/m.out")"; return; }
  run_egress "$WORK/eg-b.sh" none
  if [[ "$EG_RC" -eq 0 && -n "$EG_LOG" && "$EG_LOG" != "$(eg_want "$EG_ALLOWED")" ]]; then pass "egress 13 mutant: $1 is caught"
  else fail "egress 13 mutant: $1 is NOT caught (rc=$EG_RC)" "$EG_LOG"; fi
}
eg13_mut "a port set on the batch rule" '@soleur_egress_allow tcp dport 443 ' '@soleur_egress_allow tcp dport { 22, 443 } '
eg13_mut "an extra user on the batch rule" 'meta skuid { root, _apt }' 'meta skuid { root, _apt, systemd-network }'
eg13_mut "_apt admitted to the heartbeat set" '@soleur_egress_beat tcp dport 443 meta skuid root ' '@soleur_egress_beat tcp dport 443 meta skuid { root, _apt } '
eg13_mut "only the first answer of a host" "| sort -u || true" "| sort -u | sed -n 1p || true"
eg13_mut "only the last heartbeat answer" 'beat_ips="${beat_ips:+$beat_ips, }$ip"' 'beat_ips="$ip"'
eg13_mut "answers loaded once per socket type" "| sort -u || true" "|| true"
eg13_mut "a second heartbeat answer also in the shared set" 'beat_ips="${beat_ips:+$beat_ips, }$ip"' '{ [[ -z "$beat_ips" ]] || ips="$ips, $ip"; beat_ips="${beat_ips:+$beat_ips, }$ip"; }'
eg13_mut "the heartbeat address also in the shared set" 'beat_ips="${beat_ips:+$beat_ips, }$ip"' '{ beat_ips="${beat_ips:+$beat_ips, }$ip"; ips="${ips:+$ips, }$ip"; }'
eg13_mut "only the last Logs answer" 'logs_ips="${logs_ips:+$logs_ips, }$ip"' 'logs_ips="$ip"'
egress13() { # <label> <script> -> RED when nft ran after a failed lookup
  run_egress "$2" security.ubuntu.com
  [[ "$EG_RC" -ne 0 && -z "$EG_LOG" ]]
}
cases=$((cases + 1))
if egress13 real "$EGRESS_SH"; then pass "egress 13: a failed lookup exits non-zero and never runs nft"; else fail "egress 13: a failed lookup (rc=$EG_RC)" "$EG_LOG"; fi
# (#13157, T5b/R5b) The Sentry row is mandatory: its failed lookup still dies before nft.
run_egress "$EGRESS_SH" o1.ingest.de.sentry.io
cases=$((cases + 1))
if [[ "$EG_RC" -ne 0 && -z "$EG_LOG" ]]; then pass "egress 26: a failed Sentry lookup exits non-zero and never runs nft (mandatory row)"
else fail "egress 26: a failed Sentry lookup (rc=$EG_RC)" "$(cat "$WORK/eg.out") $EG_LOG"; fi
# The Logs row is the one optional row: its failed lookup logs SKIP, loads the other two sets with the logs
# set declared and EMPTY (no element line: an empty `{ }` is an nft syntax error), writes the stamp, exits 0.
rm -f "$EG_STAMP"; run_egress "$EGRESS_SH" "$LOGS_HOST"
cases=$((cases + 1))
if [[ "$EG_RC" -eq 0 && "$EG_LOG" == "$(eg_want "$EG_ALLOWED" skip)" && "$(cat "$WORK/eg.out")" == *"[bastion-egress] SKIP: $LOGS_HOST (bastion-kernel-marker.service)"* \
   && "$(cat "$WORK/eg.out")" == *"logs skipped on tcp/443"* && -s "$EG_STAMP" ]]; then
  pass "egress 26: an unresolvable Logs host logs SKIP, loads the other sets with the logs set empty, writes the stamp and exits 0"
else fail "egress 26: the skipped Logs row (rc=$EG_RC)" "$(cat "$WORK/eg.out") $EG_LOG"; fi
mutate "$EGRESS_SH" "$WORK/eg-skip.sh" '[[ -z "$logs_ips" ]] || BATCH+=' 'BATCH+=' > "$WORK/m.out"
rm -f "$EG_STAMP"; run_egress "$WORK/eg-skip.sh" "$LOGS_HOST"
cases=$((cases + 1))
if [[ ! -s "$WORK/eg-skip.sh" ]]; then fail "egress 26 mutant: the empty element line (did not land)" "$(cat "$WORK/m.out")"
elif [[ "$EG_LOG" == *"soleur_egress_logs {  }"* && "$EG_LOG" != "$(eg_want "$EG_ALLOWED" skip)" ]]; then pass "egress 26 mutant: an empty logs element line is caught by the exact batch"
else fail "egress 26 mutant: an empty logs element line is NOT caught" "$EG_LOG"; fi
mutate "$EGRESS_SH" "$WORK/eg-opt.sh" 'if [[ -z "$got" && "${opt:-}" == optional ]]; then' 'if [[ -z "$got" ]]; then' > "$WORK/m.out"
run_egress "$WORK/eg-opt.sh" security.ubuntu.com
cases=$((cases + 1))
if [[ ! -s "$WORK/eg-opt.sh" ]]; then fail "egress 26 mutant: every row optional (did not land)" "$(cat "$WORK/m.out")"
elif [[ "$EG_RC" -eq 0 && -n "$EG_LOG" ]]; then pass "egress 26 mutant: a script that skips ANY failed row is caught (nft ran without the apt address)"
else fail "egress 26 mutant: the every-row-optional mutant did not load (rc=$EG_RC), so the row proves nothing" "$EG_LOG"; fi
mutate "$EGRESS_SH" "$WORK/eg-mut.sh" '[[ -n "$got" ]] || die "lookup failed for ${host} (${consumer})"' '[[ -n "$got" ]] || continue' > "$WORK/m.out"
cases=$((cases + 1))
if [[ ! -s "$WORK/eg-mut.sh" ]]; then fail "egress 13: mutation did not land" "$(cat "$WORK/m.out")"
elif egress13 mutant "$WORK/eg-mut.sh"; then fail "egress 13: a script that drops a failed host is NOT caught"
else pass "egress 13: a script that drops a failed host is caught (nft ran with a short set)"; fi
# Row 21: a public name answering with a private address never reaches the set (git-data is 10.0.1.20).
run_egress "$EGRESS_SH" none security.ubuntu.com
cases=$((cases + 1))
if [[ "$EG_RC" -ne 0 && -z "$EG_LOG" && "$(cat "$WORK/eg.out")" == *"10.0.1.20, a private"* ]]; then
  pass "egress 21: a lookup answering 10.0.1.20 exits non-zero and never runs nft"
else fail "egress 21: a private answer (rc=$EG_RC)" "$(cat "$WORK/eg.out") $EG_LOG"; fi
mutate "$EGRESS_SH" "$WORK/eg-priv.sh" '      10.*|127.*|169.254.*' '      127.*|169.254.*' > "$WORK/m.out"
run_egress "$WORK/eg-priv.sh" none security.ubuntu.com
cases=$((cases + 1))
if [[ ! -s "$WORK/eg-priv.sh" ]]; then fail "egress 21: mutation did not land" "$(cat "$WORK/m.out")"
elif [[ "$EG_RC" -eq 0 && "$EG_LOG" == *"10.0.1.20"* ]]; then pass "egress 21: a script without the 10/8 refusal is caught (10.0.1.20 reached the set)"
else fail "egress 21: the mutant did not load 10.0.1.20 (rc=$EG_RC), so the row proves nothing" "$EG_LOG"; fi
# (B10) The optional Logs row with a bad answer (private, loopback, link-local or not IPv4) never dies and never
# admits: it SKIPs, admits none of its addresses, loads the other sets, writes the stamp and exits 0.
eg_odd() { # <label> <answer>
  rm -f "$EG_STAMP"; EG_ODD_HOST="$LOGS_HOST" EG_ODD_ANSWER="$2" run_egress "${EG_SUT:-$EGRESS_SH}" none
  cases=$((cases + 1))
  if [[ "$EG_RC" -eq 0 && "$EG_LOG" == "$(eg_want "$EG_ALLOWED" skip)" && "$EG_LOG" != *"$2"* && -s "$EG_STAMP" \
     && "$(cat "$WORK/eg.out")" == *"[bastion-egress] SKIP: $LOGS_HOST (bastion-kernel-marker.service)"* ]]; then
    pass "egress 27${EG_SUT:+ (mutant)}: a Logs answer $1 SKIPs the row: not admitted, the other sets loaded, the stamp written, exit 0"
  else fail "egress 27${EG_SUT:+ (mutant)}: a Logs answer $1 (rc=$EG_RC)" "$(cat "$WORK/eg.out") $EG_LOG"; fi
}
eg_odd "10.0.0.5 (private)" 10.0.0.5
eg_odd "169.254.169.254 (the metadata endpoint)" 169.254.169.254
eg_odd "127.0.0.1 (loopback)" 127.0.0.1
eg_odd "not-an-address (not IPv4)" not-an-address
# The same bad answer on a MANDATORY row still dies before nft (the Sentry row).
rm -f "$EG_STAMP"; EG_ODD_HOST=o1.ingest.de.sentry.io EG_ODD_ANSWER=169.254.169.254 run_egress "$EGRESS_SH" none
cases=$((cases + 1))
if [[ "$EG_RC" -ne 0 && -z "$EG_LOG" ]]; then pass "egress 27: a link-local answer on the mandatory Sentry row exits non-zero and never runs nft"
else fail "egress 27: a link-local Sentry answer (rc=$EG_RC)" "$(cat "$WORK/eg.out") $EG_LOG"; fi
# Mutant: the optional row's answer check dropped, so the bad answer reaches the private-range die (or the set).
mutate "$EGRESS_SH" "$WORK/eg-odd.sh" 'if [[ "${opt:-}" == optional ]] && ! public_answers "$got"; then' 'if false; then' > "$WORK/m.out"
cases=$((cases + 1))
if [[ ! -s "$WORK/eg-odd.sh" ]]; then fail "egress 27 mutant: the optional answer check (did not land)" "$(cat "$WORK/m.out")"
else
  rm -f "$EG_STAMP"; EG_ODD_HOST="$LOGS_HOST" EG_ODD_ANSWER=10.0.0.5 run_egress "$WORK/eg-odd.sh" none
  if [[ "$EG_RC" -ne 0 || "$EG_LOG" == *10.0.0.5* ]]; then pass "egress 27 mutant: without the optional answer check a private Logs answer dies or is admitted (caught)"
  else fail "egress 27 mutant: the optional answer check is NOT load-bearing" "$EG_LOG"; fi
fi

# (#14823, CTO T1/T2) Optional conditional CF_BOOTSTRAP_HOST (api.cftunnel.com -> soleur_egress_cf_bootstrap).
rm -f "$EG_STAMP" "$WORK/cf.hit"
EG_CF_FORBID=1 run_egress "$EGRESS_SH" none
cases=$((cases + 1))
if [[ "$EG_RC" -eq 0 && ! -s "$WORK/cf.hit" && "$EG_LOG" == "$(eg_want "$EG_ALLOWED")" && "$(cat "$WORK/eg.out")" != *"cf-bootstrap"* ]]; then
  pass "egress 28 (cf-bootstrap OFF): absent CF_BOOTSTRAP_HOST never queries api.cftunnel.com and leaves batch + OK line unchanged"
else fail "egress 28 (cf-bootstrap OFF): rc=$EG_RC hit=$(cat "$WORK/cf.hit" 2>/dev/null)" "$(cat "$WORK/eg.out") $EG_LOG"; fi

printf 'SENTRY_INGEST_HOST=o1.ingest.de.sentry.io\nBASTION_LOGS_INGEST_HOST=%s\nCF_BOOTSTRAP_HOST=api.cftunnel.com\n' "$LOGS_HOST" > "$WORK/eg-cf.env"
rm -f "$EG_STAMP"
EG_ENV="$WORK/eg-cf.env" EG_CF_ANSWERS="104.18.1.109 104.18.0.109 104.18.0.109" run_egress "$EGRESS_SH" none
EG_ENV="$WORK/eg.env"
cases=$((cases + 1))
if [[ "$EG_RC" -eq 0 && "$EG_LOG" == "$(eg_want "$EG_ALLOWED" keep "104.18.0.109, 104.18.1.109")" && "$(cat "$WORK/eg.out")" == *"logs 192.0.2.6, 192.0.2.7 on tcp/443; cf-bootstrap 104.18.0.109, 104.18.1.109"* && -s "$EG_STAMP" ]]; then
  pass "egress 28 (cf-bootstrap ON): shuffled multi-IPv4 answers dedupe/sort into soleur_egress_cf_bootstrap with real newline and zero cross-contamination"
else fail "egress 28 (cf-bootstrap ON): rc=$EG_RC" "$(cat "$WORK/eg.out") $EG_LOG"; fi

# Must-PASS non-canonical: boundary public IPv4 controls + commented/blank lines in bastion-egress.env.
printf '# CF_BOOTSTRAP_HOST=evil.example.com\n\nSENTRY_INGEST_HOST=o1.ingest.de.sentry.io\nBASTION_LOGS_INGEST_HOST=%s\nCF_BOOTSTRAP_HOST=api.cftunnel.com\n' "$LOGS_HOST" > "$WORK/eg-cf-comment.env"
rm -f "$EG_STAMP"
EG_ENV="$WORK/eg-cf-comment.env" EG_CF_ANSWERS="223.255.255.255 100.63.255.255 104.18.0.109 100.128.0.1" run_egress "$EGRESS_SH" none
EG_ENV="$WORK/eg.env"
cases=$((cases + 1))
if [[ "$EG_RC" -eq 0 && "$EG_LOG" == "$(eg_want "$EG_ALLOWED" keep "100.128.0.1, 100.63.255.255, 104.18.0.109, 223.255.255.255")" ]]; then
  pass "egress 28 (cf-bootstrap boundary must-PASS): 104.18.0.109, 100.63.255.255, 100.128.0.1, 223.255.255.255 and commented/blank env lines pass"
else fail "egress 28 (cf-bootstrap boundary must-PASS): rc=$EG_RC" "$(cat "$WORK/eg.out") $EG_LOG"; fi

# Config syntax, injection & multiplicity rejection: must die before nft.
cf_bad_env() { # <label> <extra env text> <expected stderr substring>
  printf 'SENTRY_INGEST_HOST=o1.ingest.de.sentry.io\nBASTION_LOGS_INGEST_HOST=%s\n%s\n' "$LOGS_HOST" "$2" > "$WORK/eg-cf-bad.env"
  rm -f "$EG_STAMP"
  EG_ENV="$WORK/eg-cf-bad.env" run_egress "$EGRESS_SH" none
  EG_ENV="$WORK/eg.env"
  local out; out="$(cat "$WORK/eg.out")"
  cases=$((cases + 1))
  if [[ "$EG_RC" -eq 1 && -z "$EG_LOG" && "$out" == *"$3"* ]]; then pass "egress 28 (bad env): $1 dies before nft ($3)"
  else fail "egress 28 (bad env): $1 (rc=$EG_RC, want '$3')" "$out $EG_LOG"; fi
}
cf_bad_env "wrong host evil.example.com" "CF_BOOTSTRAP_HOST=evil.example.com" "invalid CF_BOOTSTRAP_HOST"
cf_bad_env "suffix-spoofed api.cftunnel.com.evil.com" "CF_BOOTSTRAP_HOST=api.cftunnel.com.evil.com" "invalid CF_BOOTSTRAP_HOST"
cf_bad_env "empty CF_BOOTSTRAP_HOST=" "CF_BOOTSTRAP_HOST=" "invalid CF_BOOTSTRAP_HOST"
cf_bad_env "duplicate CF_BOOTSTRAP_HOST lines" $'CF_BOOTSTRAP_HOST=api.cftunnel.com\nCF_BOOTSTRAP_HOST=api.cftunnel.com' "duplicate CF_BOOTSTRAP_HOST"
cf_bad_env "leading whitespace before CF_BOOTSTRAP_HOST" " CF_BOOTSTRAP_HOST=api.cftunnel.com" "invalid CF_BOOTSTRAP_HOST"
cf_bad_env "trailing whitespace after api.cftunnel.com" "CF_BOOTSTRAP_HOST=api.cftunnel.com " "invalid CF_BOOTSTRAP_HOST"
cf_bad_env "quoted value" 'CF_BOOTSTRAP_HOST="api.cftunnel.com"' "invalid CF_BOOTSTRAP_HOST"
cf_bad_env "export prefix" "export CF_BOOTSTRAP_HOST=api.cftunnel.com" "invalid CF_BOOTSTRAP_HOST"
cf_bad_env "trailing inline comment" "CF_BOOTSTRAP_HOST=api.cftunnel.com # comment" "invalid CF_BOOTSTRAP_HOST"
# NUL byte in $ENV_FILE must fail closed rather than silently disabling CF_BOOTSTRAP_HOST.
printf 'SENTRY_INGEST_HOST=o1.ingest.de.sentry.io\nBASTION_LOGS_INGEST_HOST=%s\n\0\nCF_BOOTSTRAP_HOST=evil.example.com\n' "$LOGS_HOST" > "$WORK/eg-cf-nul.env"
rm -f "$EG_STAMP"
EG_ENV="$WORK/eg-cf-nul.env" run_egress "$EGRESS_SH" none
EG_ENV="$WORK/eg.env"
cases=$((cases + 1))
if [[ "$EG_RC" -eq 1 && -z "$EG_LOG" && "$(cat "$WORK/eg.out")" == *"NUL byte"* ]]; then
  pass "egress 28 (bad env): NUL byte in bastion-egress.env dies before nft"
else fail "egress 28 (bad env): NUL byte (rc=$EG_RC)" "$(cat "$WORK/eg.out") $EG_LOG"; fi

# Optional SKIP-CF: DNS failure, timeout, and every bad_answer class (including mixed valid-first-then-poisoned).
cf_skip_case() { # <label> <fail-host> <timeout-host> <odd-answer>
  rm -f "$EG_STAMP"
  EG_ENV="$WORK/eg-cf.env" EG_TIMEOUT_HOST="$3" EG_ODD_HOST="${4:+api.cftunnel.com}" EG_ODD_ANSWER="$4" run_egress "$EGRESS_SH" "$2"
  EG_ENV="$WORK/eg.env"
  local out; out="$(cat "$WORK/eg.out")"
  cases=$((cases + 1))
  if [[ "$EG_RC" -eq 0 && "$EG_LOG" == "$(eg_want "$EG_ALLOWED")" && "$EG_LOG" != *"soleur_egress_cf_bootstrap"* && -s "$EG_STAMP" \
     && "$out" == *"[bastion-egress] SKIP-CF: api.cftunnel.com"* \
     && ( -z "$4" || "$out" == *"the lookup returned "* ) \
     && ! "$out" =~ \[bastion-egress\]\ SKIP:\  \
     && "$out" == *"logs 192.0.2.6, 192.0.2.7 on tcp/443; cf-bootstrap skipped"* ]]; then
    pass "egress 28 (SKIP-CF): $1 skips all-or-nothing without SKIP: collision, loads mandatory sets, writes stamp, exits 0"
  else fail "egress 28 (SKIP-CF): $1 (rc=$EG_RC)" "$out $EG_LOG"; fi
}
cf_skip_case "NXDOMAIN" "api.cftunnel.com" "none" ""
cf_skip_case "instant exit-124 timeout" "none" "api.cftunnel.com" ""
for bad_ip in 10.0.1.20 169.254.169.254 127.0.0.1 0.0.0.0 100.64.0.5 100.127.255.255 192.0.0.1 192.88.99.1 224.0.0.1 240.0.0.1 255.255.255.255 010.0.1.20 198.51.010.1 198.51.100.256 not-an-ip; do
  cf_skip_case "bad_answer $bad_ip" "none" "none" "$bad_ip"
done
cf_skip_case "mixed valid-first-then-poisoned (198.51.100.8 10.0.1.20)" "none" "none" "198.51.100.8 10.0.1.20"

# Mutant: dropping public_answers on CF_BOOTSTRAP_HOST admits the poisoned private IP into soleur_egress_cf_bootstrap.
mutate "$EGRESS_SH" "$WORK/eg-cf-nopub.sh" 'elif ! public_answers "$got"; then' 'elif false; then' > "$WORK/m.out"
cases=$((cases + 1))
if [[ ! -s "$WORK/eg-cf-nopub.sh" ]]; then fail "egress 28 mutant: CF public_answers check (did not land)" "$(cat "$WORK/m.out")"
else
  rm -f "$EG_STAMP"
  EG_ENV="$WORK/eg-cf.env" EG_ODD_HOST="api.cftunnel.com" EG_ODD_ANSWER="198.51.100.8 10.0.1.20" run_egress "$WORK/eg-cf-nopub.sh" none
  EG_ENV="$WORK/eg.env"
  if [[ "$EG_LOG" == *"10.0.1.20"* ]]; then pass "egress 28 mutant: without public_answers on CF_BOOTSTRAP_HOST a poisoned IP enters the set (caught)"
  else fail "egress 28 mutant: without public_answers on CF_BOOTSTRAP_HOST (rc=$EG_RC)" "$EG_LOG"; fi
fi

# Row 24: the stamp (#13113). Written after a successful load, in /proc/uptime seconds; a failed lookup
# or load leaves it as it was; a stamp that cannot be written never fails the refresh.
stamp_case() { # <label> <condition already evaluated: 0|1> [detail]
  cases=$((cases + 1))
  if [[ "$2" -eq 0 ]]; then pass "egress 24: $1"; else fail "egress 24: $1" "${3:-}"; fi
}
up_s() { local u; read -r u _ < /proc/uptime; printf '%s' "${u%%.*}"; }
stamp_fresh() { # <before> <after>: the stamp is one integer line inside the window
  local v; v="$(cat "$EG_STAMP" 2>/dev/null)"
  [[ "$v" =~ ^[0-9]+$ && "$v" -ge "$1" && "$v" -le "$2" ]]
}
rm -f "$EG_STAMP"; b="$(up_s)"; run_egress "$EGRESS_SH" none; a="$(up_s)"
stamp_fresh "$b" "$a" && [[ "$EG_RC" -eq 0 ]]; stamp_case "a successful load writes the uptime seconds" $? "rc=$EG_RC stamp=$(cat "$EG_STAMP" 2>/dev/null)"
[[ "$EG_LOG" == *"ARGV -f - STAMP="$'\n'* ]]; stamp_case "the stamp did not exist while nft -f ran" $? "$EG_LOG"
rm -f "$EG_STAMP"; run_egress "$EGRESS_SH" uptime.betterstack.com
[[ "$EG_RC" -ne 0 && ! -e "$EG_STAMP" && -z "$EG_LOG" && "$(cat "$WORK/eg.out")" == *"lookup failed for uptime.betterstack.com"* ]]
stamp_case "a failed heartbeat-host lookup writes no stamp and never runs nft (the row is mandatory)" $? "rc=$EG_RC"
printf '7\n' > "$EG_STAMP"; EG_FAIL_LOAD=1; run_egress "$EGRESS_SH" none; EG_FAIL_LOAD=""
[[ "$EG_RC" -ne 0 && "$(cat "$EG_STAMP")" == 7 && "$EG_LOG" == *"ARGV -f -"* ]]
stamp_case "a failed nft -f leaves the old stamp" $? "rc=$EG_RC stamp=$(cat "$EG_STAMP")"
EG_STAMP="$WORK/no-such-dir/egress.ok"; run_egress "$EGRESS_SH" none
[[ "$EG_RC" -eq 0 && "$(cat "$WORK/eg.out")" == *"was not written"* && "$(cat "$WORK/eg.out")" == *"OK: baseline"* ]]
stamp_case "an unwritable stamp is logged and the refresh still succeeds" $? "rc=$EG_RC $(cat "$WORK/eg.out")"
mutate "$EGRESS_SH" "$WORK/eg-stamp1.sh" "write_stamp || log \"the egress stamp \${STAMP} was not written; the heartbeat keeps the previous stamp, if any\"" 'write_stamp' > "$WORK/m.out"
[[ -s "$WORK/eg-stamp1.sh" ]] && run_egress "$WORK/eg-stamp1.sh" none && [[ "$EG_RC" -ne 0 ]]
stamp_case "mutant: without its failure guard the stamp write kills the refresh" $? "$(cat "$WORK/m.out") rc=$EG_RC"
EG_STAMP="$WORK/egress.ok"; printf '7\n' > "$EG_STAMP"
mutate "$EGRESS_SH" "$WORK/eg-stamp2a.sh" "printf '%s' \"\$BATCH\" | nft -f - || die \"nft -f failed\"
" '' > "$WORK/m.out"
mutate "$WORK/eg-stamp2a.sh" "$WORK/eg-stamp2.sh" 'log "OK: baseline' "printf '%s' \"\$BATCH\" | nft -f - || die \"nft -f failed\"
log \"OK: baseline" >> "$WORK/m.out"
EG_FAIL_LOAD=1
[[ -s "$WORK/eg-stamp2.sh" ]] && run_egress "$WORK/eg-stamp2.sh" none && [[ "$EG_RC" -ne 0 && "$(cat "$EG_STAMP")" != 7 ]]
stamp_case "mutant: a stamp written before nft -f survives a failed load (the failed-load row sees it)" $? "$(cat "$WORK/m.out") rc=$EG_RC stamp=$(cat "$EG_STAMP")"
EG_FAIL_LOAD=""
mutate "$EGRESS_SH" "$WORK/eg-stamp3.sh" 'uptime.betterstack.com  soleur-egress: bastion-heartbeat.service
' '' > "$WORK/m.out"
rm -f "$EG_STAMP"; [[ -s "$WORK/eg-stamp3.sh" ]] && run_egress "$WORK/eg-stamp3.sh" none && [[ "$EG_RC" -ne 0 && -z "$EG_LOG" ]]
stamp_case "mutant: without its ALLOW row the refresh dies before nft (row 13 sees it)" $? "$(cat "$WORK/m.out") rc=$EG_RC"
# The stamp is published by a rename only: with mv refused, the old one stays and the refresh succeeds.
mkdir -p "$WORK/egmv"; printf '#!/bin/sh\nexit 1\n' > "$WORK/egmv/mv"; chmod +x "$WORK/egmv/mv"
printf '7\n' > "$EG_STAMP"; EG_PATH="$WORK/egmv"; run_egress "$EGRESS_SH" none
[[ "$EG_RC" -eq 0 && "$(cat "$EG_STAMP")" == 7 && "$(cat "$WORK/eg.out")" == *"was not written"* && -z "$(compgen -G "$EG_STAMP.*")" ]]
stamp_case "a refused rename leaves the old stamp and no temporary file (the final path is only ever a rename target)" $? "rc=$EG_RC stamp=$(cat "$EG_STAMP")"
# The needles are source text, not commands: held in quoted heredocs so fixture-scan.py does not read them as a redirect or mv.
STAMP_RENAME_NEEDLE=$(cat <<'NEEDLE'
> "${STAMP}.$$" && mv -f "${STAMP}.$$" "$STAMP"; then
NEEDLE
)
STAMP_INPLACE_NEEDLE=$(cat <<'NEEDLE'
> "$STAMP"; then
NEEDLE
)
mutate "$EGRESS_SH" "$WORK/eg-stamp4.sh" "$STAMP_RENAME_NEEDLE" "$STAMP_INPLACE_NEEDLE" > "$WORK/m.out"
printf '7\n' > "$EG_STAMP"; [[ -s "$WORK/eg-stamp4.sh" ]] && run_egress "$WORK/eg-stamp4.sh" none && [[ "$EG_RC" -eq 0 && "$(cat "$EG_STAMP")" != 7 ]]
stamp_case "mutant: a stamp written in place is caught by that row" $? "$(cat "$WORK/m.out") rc=$EG_RC"
mutate "$EGRESS_SH" "$WORK/eg-stamp5.sh" '  rm -f "${STAMP}.$$"
' '' > "$WORK/m.out"
[[ -s "$WORK/eg-stamp5.sh" ]] && run_egress "$WORK/eg-stamp5.sh" none && [[ -n "$(compgen -G "$EG_STAMP.*")" ]]
stamp_case "mutant: a kept temporary file is caught by that row" $? "$(cat "$WORK/m.out") rc=$EG_RC"
rm -f "$EG_STAMP".*
EG_PATH=""
d_w="$(sed -n 's/^STAMP=//p' "$EGRESS_SH")"
d_r="$(sed -n 's/^STAMP="\${BASTION_EGRESS_STAMP:-\(.*\)}"$/\1/p' "$BEAT_SH")"
[[ "$d_w" == /run/bastion-egress.ok && "$d_w" == "$d_r" ]]; stamp_case "the writer's and the reader's default stamp paths are equal" $? "w=$d_w r=$d_r"

# ── HEARTBEAT: bastion-heartbeat.sh (#13113) ────────────────────────────────────────────────
echo "HEARTBEAT"
# The fake accepts exactly the two argvs the script may send and exits 64 on anything else, so a dropped
# option or a swapped target is a refusal, never a silent pass. The URL must arrive on stdin only.
mkdir -p "$WORK/hb" "$WORK/hbbin"
cat > "$WORK/hbbin/curl" <<'STUB'
#!/bin/bash
refuse() { printf 'REFUSED %s: %s\n' "$1" "$*" >> "$HB_REFUSED"; exit 64; }
[[ -z "${HB_ENV_LOG:-}" ]] || env > "$HB_ENV_LOG"
cfg="$(cat)"
head=(--disable --noproxy '*' --proto =https --tlsv1.2 -g -sS --connect-timeout 5 -m 10)
tail=(-o /dev/null -w '%{http_code}' --config -)
kind=beat; body=()
if [[ "$#" -eq $(( ${#head[@]} + ${#tail[@]} + 2 )) ]]; then
  kind=fail; body=(-d "${@:$(( ${#head[@]} + 2 )):1}")
  [[ "${body[1]}" =~ ^reason=(egress_refresh_stale\ age_s=([0-9]+|unknown)|ssh_gate_[a-z_]{1,32}|ssh_down_[a-z_-]{1,32})$ ]] || refuse "body" "$@"
fi
want=("${head[@]}" "${body[@]}" "${tail[@]}")
[[ "$#" -eq "${#want[@]}" ]] || refuse "argc" "$@"
i=0; for a in "$@"; do [[ "$a" == "${want[$i]}" ]] || refuse "argv $i" "$@"; i=$((i + 1)); done
target="$HB_URL"; [[ "$kind" == beat ]] || target="$HB_URL/fail"
[[ "$cfg" == "url = \"$target\"" ]] || refuse "target" "$kind"
printf '%s %s\n' "$kind" "${body[1]:-}" >> "$HB_LOG"
printf '%s' "${HB_CODE:-200}"
exit "${HB_CURL_RC:-0}"
STUB
chmod +x "$WORK/hbbin/curl"
HB_FAKE="$WORK/hbbin/curl"
# (#12867 PR B) The ssh arms read ssh.service through exactly these three systemctl calls; anything else is refused.
# HB_SSH_STATE is <ActiveState>[:<SubState>]; the SubState defaults to start.
cat > "$WORK/hbbin/systemctl" <<'STUB'
#!/bin/bash
st="${HB_SSH_STATE:-active}"; sub=start; [[ "$st" == *:* ]] && { sub="${st#*:}"; st="${st%%:*}"; }
case "$*" in
  "is-active ssh.service") printf '%s\n' "$st"; [[ "$st" == active ]] ;;
  "show -p SubState --value ssh.service") printf '%s\n' "$sub" ;;
  "show -p Result --value ssh.service") printf '%s\n' "${HB_SSH_RESULT:-success}" ;;
  *) printf 'REFUSED systemctl: %s\n' "$*" >> "$HB_REFUSED"; exit 64 ;;
esac
STUB
chmod +x "$WORK/hbbin/systemctl"
# The caller's PATH holds decoys of the tools the script runs: a script that searches the caller's PATH logs here.
mkdir -p "$WORK/hbdecoy"
for d in sed head cat curl; do printf '#!/bin/sh\necho %s >> "$HB_DECOY_LOG"\nexec /usr/bin/%s "$@"\n' "$d" "$d" > "$WORK/hbdecoy/$d"; chmod +x "$WORK/hbdecoy/$d"; done
printf 'HEARTBEAT_URL=%s\n' "$BEAT_URL" > "$WORK/hb/env"
printf 'HEARTBEAT_URL=%s?x=1\n' "$BEAT_URL" > "$WORK/hb/q.env"
: > "$WORK/hb/refused"
# beat <script> <env-file> <stamp|-> <uptime> [code] [curl-rc] -> HB_RC, HB_OUT, HB_SENT. Runs under env -i.
beat() {
  local stamp="$WORK/hb/stamp"
  rm -f "$stamp"
  case "$3" in -) ;; ZERO) : > "$stamp" ;; *) printf '%s\n' "$3" > "$stamp" ;; esac
  printf '%s 99.00\n' "$4" > "$WORK/hb/uptime"
  : > "$WORK/hb/log"
  HB_RC=0
  env -i PATH="$WORK/hbdecoy:/usr/bin:/bin" BASTION_HEARTBEAT_TEST=1 BASTION_HEARTBEAT_BIN_DIR="${HB_PATH_EXTRA:+$HB_PATH_EXTRA:}$WORK/hbbin" \
    HB_URL="$BEAT_URL" HB_LOG="$WORK/hb/log" HB_REFUSED="$WORK/hb/refused" HB_DECOY_LOG="$WORK/hb/decoy" HB_ENV_LOG="$WORK/hb/curlenv" \
    HB_CODE="${5:-200}" HB_CURL_RC="${6:-0}" BASTION_HEARTBEAT_ENV="$2" BASTION_EGRESS_STAMP="$stamp" \
    BASTION_HEARTBEAT_UPTIME="$WORK/hb/uptime" BASTION_SSH_ARMED="$WORK/hb/armed" BASTION_SSH_VERDICT="$WORK/hb/vd/ssh-gate.verdict" \
    HB_SSH_STATE="${HB_SSH_STATE:-active}" HB_SSH_RESULT="${HB_SSH_RESULT:-success}" ${HB_EXTRA_ENV:-} bash "$1" > "$WORK/hb/out" 2>&1 || HB_RC=$?
  HB_OUT="$(cat "$WORK/hb/out")"; HB_SENT="$(cat "$WORK/hb/log")"
}
# hb_ok <want-rc> <want-sent>: the last beat matches, nothing was refused and the URL is in no output.
hb_ok() { [[ "$HB_RC" -eq "$1" && "$HB_SENT" == "$2" && ! -s "$WORK/hb/refused" && "$HB_OUT" != *Fixture_Token* ]]; }
hb_row() { # <label> <want-rc> <want-sent> <env|-> <stamp|-> <uptime> [code] [curl-rc]
  local env="$4"; [[ "$env" != "-" ]] || env="$WORK/hb/env"
  beat "$BEAT_SH" "$env" "$5" "$6" "${7:-200}" "${8:-0}"
  cases=$((cases + 1))
  if hb_ok "$2" "$3"; then pass "heartbeat: $1"
  else fail "heartbeat: $1 (want rc=$2 sent='$3', got rc=$HB_RC sent='$HB_SENT')" "$HB_OUT $(cat "$WORK/hb/refused")"; fi
  : > "$WORK/hb/refused"
}
STALE='fail reason=egress_refresh_stale age_s='
hb_row "a stamp equal to now beats" 0 "beat " - 5000 5000.42
hb_row "a stamp 900 s old beats" 0 "beat " - 1000 1900.01
hb_row "a stamp 901 s old sends /fail with its age" 0 "${STALE}901" - 1000 1901.01
hb_row "no stamp at uptime 900 sends nothing and exits 106" 106 "" - - 900.99
hb_row "no stamp at uptime 901 sends /fail unknown" 0 "${STALE}unknown" - - 901.00
hb_row "a malformed stamp sends /fail unknown at once" 0 "${STALE}unknown" - "12x" 100.00
hb_row "an empty stamp sends /fail unknown at once" 0 "${STALE}unknown" - "" 100.00
hb_row "a zero-byte stamp sends /fail unknown at once" 0 "${STALE}unknown" - ZERO 100.00
hb_row "a zero-padded stamp is malformed" 0 "${STALE}unknown" - "0100" 200.00
hb_row "a stamp from the future sends /fail unknown at once" 0 "${STALE}unknown" - 101 100.00
hb_row "an unreadable uptime never beats" 0 "${STALE}unknown" - 5 "not-a-number"
hb_row "an unreadable uptime with no stamp never goes silent" 0 "${STALE}unknown" - - "not-a-number"
# A refresh that publishes between the two reads (the shim rewrites the stamp when the uptime is read).
mkdir -p "$WORK/hbrace"
printf '#!/bin/sh\nprintf "1001\\n" > "$BASTION_EGRESS_STAMP"\nexec /usr/bin/head "$@"\n' > "$WORK/hbrace/head"; chmod +x "$WORK/hbrace/head"
HB_PATH_EXTRA="$WORK/hbrace"
hb_row "a refresh landing between the two reads is no false /fail" 0 "beat " - 100 1000.99
cases=$((cases + 1))
if [[ "$(cat "$WORK/hb/stamp")" == 1001 ]]; then pass "heartbeat: the interleave shim fired during that row"
else fail "heartbeat: the interleave shim never fired, so the row above proved nothing" "stamp=$(cat "$WORK/hb/stamp")"; fi
HB_PATH_EXTRA=""
hb_row "a 3xx answer exits 103" 103 "beat " - 10 20.00 302
hb_row "a 4xx answer exits 104" 104 "beat " - 10 20.00 404
hb_row "a 5xx answer exits 105" 105 "beat " - 10 20.00 503
hb_row "an answer outside 2xx-5xx with curl rc 0 exits 107" 107 "beat " - 10 20.00 600
hb_row "a failed request exits with curl's rc" 28 "beat " - 10 20.00 000 28
hb_row "a 2xx with a failed curl is a failed beat" 18 "beat " - 10 20.00 200 18
hb_row "a refused /fail is a failure too" 104 "${STALE}901" - 1000 1901.00 404
hb_row "an unreadable env file exits 101 and sends nothing" 101 "" "$WORK/hb/absent" 10 20.00
hb_n=0
for bad in "${BEAT_URL}?x=1" "${BEAT_URL}#x" "${BEAT_URL}/" "${BEAT_URL}\"" \
  "https://u@uptime.betterstack.com/api/v1/heartbeat/T" "https://uptime.betterstack.com.evil.test/api/v1/heartbeat/T" \
  "https://uptime.betterstack.com/api/v1/heartbeat/" "http://uptime.betterstack.com/api/v1/heartbeat/T" "" "x${BEAT_URL}" \
  "${BEAT_URL}"$'\n'"HEARTBEAT_URL=${BEAT_URL}" "${BEAT_URL}"$'\n'"HEARTBEAT_URL="; do
  hb_n=$((hb_n + 1)); printf 'HEARTBEAT_URL=%s\n' "$bad" > "$WORK/hb/bad.env"
  hb_row "bad URL $hb_n is refused with 102 and no request" 102 "" "$WORK/hb/bad.env" 10 20.00
done
printf '#HEARTBEAT_URL=%s\n' "$BEAT_URL" > "$WORK/hb/commented.env"
hb_row "a commented HEARTBEAT_URL line is no URL" 102 "" "$WORK/hb/commented.env" 10 20.00
# (B9) PATH pinned and the URL never exported: the caller's PATH decoys never run, and an inherited exported URL
# or target keeps no export attribute through the reassignment, so the credential URL is not in curl's environment.
rm -f "$WORK/hb/decoy"; hb_row "the PATH pin: a beat with decoys on the caller's PATH" 0 "beat " - 10 20.00
cases=$((cases + 1))
if [[ ! -s "$WORK/hb/decoy" ]]; then pass "heartbeat: the caller's PATH is never searched (no decoy ran)"
else fail "heartbeat: the caller's PATH was searched" "$(sort -u "$WORK/hb/decoy" | tr '\n' ' ')"; fi
HB_EXTRA_ENV="URL=https://inherited.invalid/x target=https://inherited.invalid/y"
rm -f "$WORK/hb/curlenv"; hb_row "an inherited URL and target still beat the env file's URL" 0 "beat " - 10 20.00
HB_EXTRA_ENV=""
cases=$((cases + 1))
if [[ -s "$WORK/hb/curlenv" ]] && ! grep -qE '^(URL|target)=' "$WORK/hb/curlenv" && [[ -z "$(grep -v '^HB_URL=' "$WORK/hb/curlenv" | grep Fixture_Token)" ]]; then
  pass "heartbeat: an inherited exported URL/target never carries the heartbeat URL into curl's environment"
else fail "heartbeat: the heartbeat URL reached curl's environment" "$(grep -E '^(URL|target)=' "$WORK/hb/curlenv" 2>/dev/null)"; fi
d_e="$(sed -n 's/^ENV_FILE="\${BASTION_HEARTBEAT_ENV:-\(.*\)}"$/\1/p' "$BEAT_SH")"
d_u="$(sed -n 's/^UPTIME_FILE="\${BASTION_HEARTBEAT_UPTIME:-\(.*\)}"$/\1/p' "$BEAT_SH")"
cases=$((cases + 1))
if [[ "$d_e" == /etc/soleur/bastion-heartbeat.env && "$d_u" == /proc/uptime ]]; then pass "heartbeat: the default env and uptime paths are the installed ones"
else fail "heartbeat: default paths" "env=$d_e uptime=$d_u"; fi
printf 'HEARTBEAT_URL=%s\nOTHER=x\n' "$BEAT_URL" > "$WORK/hb/extra.env"
hb_row "a line that is not HEARTBEAT_URL= is ignored" 0 "beat " "$WORK/hb/extra.env" 10 20.00
cases=$((cases + 1))
HB_X=0; env -i PATH="$WORK/hbbin:/usr/bin:/bin" HB_URL="$BEAT_URL" HB_LOG="$WORK/hb/xlog" HB_REFUSED="$WORK/hb/refused" \
  BASTION_HEARTBEAT_ENV="$WORK/hb/env" bash -x "$BEAT_SH" > "$WORK/hb/out" 2>&1 || HB_X=$?
if [[ "$HB_X" -eq 78 && ! -e "$WORK/hb/xlog" ]] && ! grep -q Fixture_Token "$WORK/hb/out"; then pass "heartbeat: xtrace is refused with 78 before the URL is read"
else fail "heartbeat: xtrace (rc=$HB_X)" "$(cat "$WORK/hb/out")"; fi

# (#12867 PR B, F1) The ssh arms: only after the egress verdict is a beat, and only once sshd was armed.
# ssh_row <label> <want-rc> <want-sent> <armed 0|1> <verdict: -|text|SYMLINK:<text>|DIR> <state> [result] [stamp] [uptime]
ssh_set() { # <armed> <verdict>
  rm -rf "$WORK/hb/armed" "$WORK/hb/vd" "$WORK/hb/vtarget"; mkdir -p "$WORK/hb/vd"
  [[ "$1" == 1 ]] && : > "$WORK/hb/armed"
  case "$2" in
    -) ;;
    DIR) mkdir "$WORK/hb/vd/ssh-gate.verdict" ;;
    SYMLINK:*) printf '%b' "${2#SYMLINK:}" > "$WORK/hb/vtarget"; ln -s "$WORK/hb/vtarget" "$WORK/hb/vd/ssh-gate.verdict" ;;
    *) printf '%b' "$2" > "$WORK/hb/vd/ssh-gate.verdict" ;;
  esac
}
ssh_row() {
  ssh_set "$4" "$5"
  HB_SSH_STATE="$6" HB_SSH_RESULT="${7:-success}" hb_row "ssh: $1" "$2" "$3" - "${8:-10}" "${9:-20.00}"
}
ssh_row "not armed, no verdict: a failed unit reports nothing (first boot, not-ready boot)" 0 "beat " 0 - failed exit-code
ssh_row "not armed, a gate verdict still pages (F1: whether or not the marker exists)" 0 "fail reason=ssh_gate_hostkey_mismatch" 0 'hostkey_mismatch\n' failed exit-code
ssh_row "not armed, the gate's own not_armed refusal pages" 0 "fail reason=ssh_gate_not_armed" 0 'not_armed\n' failed exit-code
ssh_row "armed, no verdict, active: beat" 0 "beat " 1 - active
ssh_row "armed, a gate verdict word: /fail ssh_gate_<word>" 0 "fail reason=ssh_gate_hostkey_mismatch" 1 'hostkey_mismatch\n' active
ssh_row "armed, the verdict outranks the unit (failed after a refusal)" 0 "fail reason=ssh_gate_chain_not_closed" 1 'chain_not_closed\n' failed exit-code
ssh_row "armed, only the verdict's first line is read" 0 "fail reason=ssh_gate_chain_absent" 1 'chain_absent\nRM -RF\n' active
ssh_row "armed, a 33-byte word is invalid" 0 "fail reason=ssh_gate_invalid" 1 'abcdefghijklmnopqrstuvwxyzabcdefg\n' active
ssh_row "armed, a 32-byte word is valid" 0 "fail reason=ssh_gate_abcdefghijklmnopqrstuvwxyzabcdef" 1 'abcdefghijklmnopqrstuvwxyzabcdef\n' active
ssh_row "armed, an upper-case word is invalid" 0 "fail reason=ssh_gate_invalid" 1 'Hostkey_mismatch\n' active
ssh_row "armed, an empty verdict file is invalid" 0 "fail reason=ssh_gate_invalid" 1 '' active
ssh_row "armed, a symlinked verdict is invalid whatever it points at" 0 "fail reason=ssh_gate_invalid" 1 'SYMLINK:not_armed\n' active
ssh_row "armed, a directory at the verdict path is invalid" 0 "fail reason=ssh_gate_invalid" 1 DIR active
ssh_row "armed, activating: no request, 108" 108 "" 1 - activating
ssh_row "armed, reloading: no request, 108" 108 "" 1 - reloading
ssh_row "armed, deactivating (a restart): no request, 108" 108 "" 1 - deactivating
ssh_row "armed, activating in auto-restart with no verdict (sshd -t failing, retried forever): ssh_down_<Result>" 0 "fail reason=ssh_down_exit-code" 1 - activating:auto-restart exit-code
ssh_row "armed, a verdict outranks auto-restart (the gate's refusal retried)" 0 "fail reason=ssh_gate_hostkey_mismatch" 1 'hostkey_mismatch\n' activating:auto-restart exit-code
ssh_row "armed, failed at its start limit: /fail ssh_down_<Result>" 0 "fail reason=ssh_down_start-limit-hit" 1 - failed start-limit-hit
ssh_row "armed, inactive after a crash: ssh_down_signal" 0 "fail reason=ssh_down_signal" 1 - inactive signal
ssh_row "armed, an unexpected Result is ssh_down_unknown" 0 "fail reason=ssh_down_unknown" 1 - failed 'Bad Result!'
ssh_row "armed, a stale stamp keeps precedence over the verdict" 0 "${STALE}901" 1 'hostkey_mismatch\n' failed exit-code 1000 1901.00
ssh_row "armed, no stamp on a fresh boot: no request, 106" 106 "" 1 'hostkey_mismatch\n' failed exit-code - 100.00
ssh_set 0 -
d_a="$(sed -n 's/^SSH_ARMED="\${BASTION_SSH_ARMED:-\(.*\)}"$/\1/p' "$BEAT_SH")"
d_v="$(sed -n 's/^SSH_VERDICT="\${BASTION_SSH_VERDICT:-\(.*\)}"$/\1/p' "$BEAT_SH")"
cases=$((cases + 1))
if [[ "$d_a" == /var/lib/soleur/ssh-armed && "$d_v" == /run/soleur/ssh-gate.verdict ]] \
   && grep -qF "/var/lib/soleur/ssh-armed /etc/soleur/bastion-ssh-pin" "$PROOF_SH" && grep -qF "/etc/soleur/bastion-ssh-gate.env /run/soleur/ssh-gate.verdict" "$PROOF_SH"; then
  pass "heartbeat: the default marker and verdict paths are the gate's own (bastion-hostkey-proof.sh gate)"
else fail "heartbeat: marker/verdict default paths" "armed=$d_a verdict=$d_v"; fi

# Mutants (plan Guard 5): each must break the row that names its property.
hb_mut() { # <label> <want-rc> <want-sent> <stamp> <uptime> <from> <to> [env]
  local m="$WORK/hb/mut.sh"
  rm -f "$m"; cases=$((cases + 1))
  if ! mutate "$BEAT_SH" "$m" "$6" "$7" > "$WORK/m.out"; then fail "heartbeat mutant: $1 (did not land)" "$(cat "$WORK/m.out")"; return; fi
  if ! bash -n "$m" 2> "$WORK/m.out"; then fail "heartbeat mutant: $1 (a syntax error is not a kill)" "$(cat "$WORK/m.out")"; return; fi
  beat "$m" "${8:-$WORK/hb/env}" "$4" "$5"
  if hb_ok "$2" "$3"; then fail "heartbeat mutant: $1 is NOT caught"; else pass "heartbeat mutant: $1 is caught"; fi
  : > "$WORK/hb/refused"
}
hb_mut "900 becomes 901" 0 "${STALE}901" 1000 1901.00 'MAX_AGE_S=900' 'MAX_AGE_S=901'
hb_mut "900 becomes 899" 0 "beat " 1000 1900.00 'MAX_AGE_S=900' 'MAX_AGE_S=899'
hb_mut "/fail goes to the beat URL" 0 "${STALE}901" 1000 1901.00 'target="$URL/fail"' 'target="$URL"'
hb_mut "the beat goes to /fail" 0 "beat " 10 20.00 'target="$URL"
what=beat' 'target="$URL/fail"
what=beat'
hb_mut "the URL regex loses its end anchor" 102 "" 10 20.00 "[A-Za-z0-9_-]+\$'" "[A-Za-z0-9_-]+'" "$WORK/hb/q.env"
hb_mut "a second HEARTBEAT_URL line is accepted" 102 "" 10 20.00 '[[ "${#urls[@]}" -ne 1 ]] || ! url_ok' '! url_ok' "$WORK/hb/bad.env"
hb_mut "the integer regex loses its end anchor" 0 "${STALE}unknown" 0100 200.00 '[0-9]{0,9})$ ]]' '[0-9]{0,9}) ]]'
hb_mut "the future check is dropped" 0 "${STALE}unknown" 101 100.00 ' && "$at" -le "$now" ]]' ' ]]'
hb_mut "the missing-stamp silence is dropped" 106 "" - 100.00 'no beat sent"
  exit 106' 'no beat sent"'
hb_mut "a zero-byte stamp counts as missing" 0 "${STALE}unknown" ZERO 100.00 'if [[ -e "$STAMP" ]]' 'if [[ -s "$STAMP" ]]'
hb_mut "an unreadable uptime counts as a fresh boot" 0 "${STALE}unknown" - "not-a-number" 'elif [[ -n "$now" && ' 'elif [[ '
hb_mut "the URL line loses its start anchor" 102 "" 10 20.00 's/^HEARTBEAT_URL=//p' 's/.*HEARTBEAT_URL=//p' "$WORK/hb/commented.env"
# (#12867 PR B) The ssh arms' mutants, each against the row naming its property.
ssh_mut() { # <label> <want-rc> <want-sent> <armed> <verdict> <state> <result> <from> <to> [stamp] [uptime]
  ssh_set "$4" "$5"; HB_SSH_STATE="$6" HB_SSH_RESULT="$7" hb_mut "ssh: $1" "$2" "$3" "${10:-10}" "${11:-20.00}" "$8" "$9"; ssh_set 0 -
}
ssh_mut "the marker gate dropped" 0 "beat " 0 - failed exit-code 'elif [[ -e "$SSH_ARMED" ]]; then' 'elif true; then'
ssh_mut "the verdict read dropped" 0 "fail reason=ssh_gate_hostkey_mismatch" 1 'hostkey_mismatch\n' active success 'elif [[ -e "$SSH_VERDICT" || -L "$SSH_VERDICT" ]]; then' 'elif false; then'
ssh_mut "the verdict read gated on the marker again (F1)" 0 "fail reason=ssh_gate_not_armed" 0 'not_armed\n' failed exit-code 'elif [[ -e "$SSH_VERDICT" || -L "$SSH_VERDICT" ]]; then' 'elif [[ -e "$SSH_ARMED" ]] && [[ -e "$SSH_VERDICT" || -L "$SSH_VERDICT" ]]; then'
ssh_mut "the symlink refusal dropped" 0 "fail reason=ssh_gate_invalid" 1 'SYMLINK:not_armed\n' active success '&& ! -L "$SSH_VERDICT" ]]; then word=' ' ]]; then word='
ssh_mut "the word pattern widened" 0 "fail reason=ssh_gate_invalid" 1 'Hostkey_mismatch\n' active success '"$word" =~ ^[a-z_]{1,32}$' '"$word" =~ ^[A-Za-z_]{1,32}$'
ssh_mut "the activating silence dropped" 108 "" 1 - activating success 'then log "ssh.service ${state}; no beat sent"; exit 108; fi' 'then :; fi'
ssh_mut "auto-restart read as starting (silent forever)" 0 "fail reason=ssh_down_exit-code" 1 - activating:auto-restart exit-code '[[ "$state" != activating || "$sub" != auto-restart ]]' 'true'
ssh_mut "the down arm beats instead" 0 "fail reason=ssh_down_start-limit-hit" 1 - failed start-limit-hit '      reason="ssh_down_${result}"
      ;;
  esac' '      :
      ;;
  esac'
ssh_mut "the ssh arms outrank a stale stamp" 0 "${STALE}901" 1 'hostkey_mismatch\n' failed exit-code 'elif [[ -e "$SSH_VERDICT" || -L "$SSH_VERDICT" ]]; then' 'fi
if [[ -e "$SSH_VERDICT" || -L "$SSH_VERDICT" ]]; then' 1000 1901.00
HB_PATH_EXTRA="$WORK/hbrace"
hb_mut "the uptime is read before the stamp" 0 "beat " 100 1000.99 'have_stamp=1; at=' 'have_stamp=1; now="$(head -n 1 "$UPTIME_FILE")"; at='
HB_PATH_EXTRA=""
for opt in "--disable " "--noproxy '*' " "--proto =https " "--tlsv1.2 " "-g " "-m 10 "; do
  hb_mut "curl loses ${opt% }" 0 "beat " 10 20.00 "$opt" ""
done
hb_mut "the script exits 0 before its request" 0 "beat " 10 20.00 'rc=0
code=' 'exit 0
code='
hb_mut "the URL rides argv" 0 "beat " 10 20.00 '--config - 2>/dev/null' '--config - "$target" 2>/dev/null'
# The instrument: with the fake's argv model emptied a mutant above must survive (so the model is what
# catches it), and with the script replaced by `exit 0` no beat row may pass.
cp "$HB_FAKE" "$WORK/hb/curl.keep"
sed 's/ || refuse "argc" "\$@"/ || :/; s/ || refuse "argv \$i" "\$@"/ || :/' "$WORK/hb/curl.keep" > "$HB_FAKE"
mutate "$BEAT_SH" "$WORK/hb/mut.sh" "--proto =https " "" > "$WORK/m.out"
cases=$((cases + 1))
if cmp -s "$HB_FAKE" "$WORK/hb/curl.keep"; then fail "heartbeat H1: the blinding edit did not land"
else
  beat "$WORK/hb/mut.sh" "$WORK/hb/env" 10 20.00
  if hb_ok 0 "beat "; then pass "heartbeat H1: with the argv model emptied the --proto mutant survives, so the model is the check"
  else fail "heartbeat H1: the --proto mutant failed for another reason (rc=$HB_RC)" "$HB_OUT $(cat "$WORK/hb/refused")"; fi
fi
cp "$WORK/hb/curl.keep" "$HB_FAKE"
: > "$WORK/hb/refused"
printf 'exit 0\n' > "$WORK/hb/true.sh"; beat "$WORK/hb/true.sh" "$WORK/hb/env" 10 20.00
cases=$((cases + 1))
if hb_ok 0 "beat "; then fail "heartbeat H2: a script replaced by exit 0 passes a beat row"; else pass "heartbeat H2: a script replaced by exit 0 fails a beat row"; fi

# The render of this suite's own input map (tpl_inputs), as the host would receive it: the URL base64 in one
# 0600 file and nowhere else, the four scripts as raw text byte-identical to their repo files (#13414; bastion.tf's
# values for those keys are held by terraform-target-parity.test.ts), both heartbeat units and the refresh
# timer whole, the two boot commands, the order of the intervals. Every assert message is one line:
# hbr_mut reads only the last line of the output.
# hb_scripts: SCRIPTS as name=source lines, honouring the per-row EGRESS_SH / BEAT_SH / BKM_SH overrides.
hb_scripts() {
  local s
  for s in "${SCRIPTS[@]}"; do
    case "$s" in
      bastion-egress.sh) printf '%s=%s\n' "$s" "$EGRESS_SH" ;;
      bastion-heartbeat.sh) printf '%s=%s\n' "$s" "$BEAT_SH" ;;
      bastion-kernel-marker.sh) printf '%s=%s\n' "$s" "$BKM_SH" ;;
      bastion-jump-log.sh) printf '%s=%s\n' "$s" "$BJL_SH" ;;
      bastion-hostkey-proof.sh) printf '%s=%s\n' "$s" "$PROOF_SH" ;;
      *) printf '%s=%s\n' "$s" "$DIR/$s" ;;
    esac
  done
}
hb_render_ok() { HB_SCRIPTS="$(hb_scripts)" SSH_SOURCE_IP="$SSH_SOURCE_IP" JUMP_SET="$JUMP_SET" LINT="$LINT" LOGS_TOKEN="$LOGS_TOKEN" LOGS_HOST="$LOGS_HOST" python3 - "$1" "$BEAT_URL" "$BEAT_SH" "${HBR_TF:-$DIR/uptime-alerts.tf}" <<'PY'
import base64, os, re, subprocess, sys, yaml
raw = open(sys.argv[1]).read(); url = sys.argv[2]
try:
    doc = yaml.safe_load(raw)
except yaml.YAMLError:
    sys.exit("render unparseable")
# (#13414) The top-level keys exactly: a snap:, power_state: or second command list runs outside every pin below.
TOP = ["ssh_deletekeys", "ssh_keys", "bootcmd", "users", "apt", "write_files", "runcmd"]
assert sorted(doc) == sorted(TOP), "top-level keys: extra %s, missing %s" % (sorted(set(doc) - set(TOP)), sorted(set(TOP) - set(doc)))
f = {w["path"]: w for w in doc["write_files"]}
SCRIPTS = [tuple(l.split("=", 1)) for l in os.environ["HB_SCRIPTS"].splitlines() if l]
# (#13414) The installed scripts are exactly the four this suite compares; a fifth (or a renamed one) names itself.
want = {"/usr/local/sbin/" + p for p, _ in SCRIPTS}
got = {p for p in f if re.fullmatch(r"/usr/local/sbin/bastion-.*\.sh", p)}
assert got == want, "script paths: extra %s, missing %s: update every site in the #13414 change-together list in bastion-cloud-init.yml" % (sorted(got - want), sorted(want - got))
# The exact path list, so no unpinned file (a unit drop-in, a second copy of the URL) joins the render.
assert [w["path"] for w in doc["write_files"]] == """
/etc/ssh/sshd_config.d/01-hardening.conf
/etc/ssh/sshd_config.d/02-jump.conf
/etc/ssh/authorized_keys.d/soleur-jump
/etc/systemd/network/99-soleur-private-fallback.network
/etc/apt/sources.list.d/ubuntu.sources
/etc/soleur/bastion-nftables.conf
/etc/soleur/bastion-egress.env
/usr/local/sbin/bastion-egress.sh
/etc/systemd/system/bastion-egress.service
/etc/systemd/system/bastion-egress-refresh.service
/etc/systemd/system/bastion-egress.timer
/etc/soleur/bastion-heartbeat.env
/usr/local/sbin/bastion-heartbeat.sh
/etc/systemd/system/bastion-heartbeat.service
/etc/systemd/system/bastion-heartbeat.timer
/usr/local/sbin/bastion-hostkey-proof.sh
/etc/soleur/bastion-ssh-pin
/etc/soleur/bastion-ssh-gate.env
/etc/systemd/system/ssh.service.d/10-soleur-gate.conf
/etc/soleur/bastion-kernel-marker.env
/usr/local/sbin/bastion-kernel-marker.sh
/etc/systemd/system/bastion-kernel-marker.service
/etc/systemd/system/bastion-kernel-marker.timer
/usr/local/sbin/bastion-jump-log.sh
/etc/systemd/system/bastion-jump-log.service
/etc/systemd/system/bastion-jump-log.timer
""".split(), "the written paths"
e = f["/etc/soleur/bastion-heartbeat.env"]
assert (e["permissions"], e["owner"], e.get("encoding")) == ("0600", "root:root", "b64"), "heartbeat env mode %r" % [e["permissions"], e["owner"], e.get("encoding")]
assert base64.b64decode(e["content"]).decode() == "HEARTBEAT_URL=%s\n" % url, "env bytes"
assert url not in raw and raw.count(e["content"]) == 1, "the URL is in the render elsewhere"
# (#13157) The kernel marker's env file: the token base64 in one 0600 file and nowhere else; the egress env
# names the Logs ingest host for the allowlist's one optional row.
tok, lh = os.environ["LOGS_TOKEN"], os.environ["LOGS_HOST"]
k = f["/etc/soleur/bastion-kernel-marker.env"]
assert (k["permissions"], k["owner"], k.get("encoding")) == ("0600", "root:root", "b64"), "kernel-marker env mode %r" % [k["permissions"], k["owner"], k.get("encoding")]
assert base64.b64decode(k["content"]).decode() == "LOGS_TOKEN=%s\nLOGS_INGEST_URL=https://%s/\n" % (tok, lh), "kernel-marker env bytes"
assert tok not in raw and raw.count(k["content"]) == 1, "the Logs token is in the render elsewhere"
g = f["/etc/soleur/bastion-egress.env"]
assert g["content"] == "SENTRY_INGEST_HOST=o1.ingest.de.sentry.io\nBASTION_LOGS_INGEST_HOST=%s\n" % lh and (g["permissions"], g["owner"]) == ("0644", "root:root"), "the egress env"
# (#13414) Raw text, no encoding key, byte-identical to the repo file (read now, never a stored digest). A
# `content: |` block keeps exactly one final newline, so a mismatch names the source fact that broke it.
# The facts come from bastion-lint.py script-bytes, the one definition SCRIPT BYTES also runs.
def chomp_fact(src):
    r = subprocess.run([sys.executable, os.environ["LINT"], "script-bytes", src], capture_output=True, text=True)
    if r.returncode == 1: return r.stdout.splitlines()[0].split(": ", 1)[-1]
    return "differs from the repo file" if r.returncode == 0 else "script-bytes lint fault rc=%d" % r.returncode
for path, src in SCRIPTS:
    w = f["/usr/local/sbin/" + path]
    assert "encoding" not in w, path + " encoding %r (the scripts are raw text; only the env files are base64)" % w.get("encoding")
    want_b = open(src, "rb").read()
    assert str(w.get("content", "")).encode() == want_b, path + " bytes: " + chomp_fact(src)
    # (#12867 PR B) The proof script holds the gate and is root-only; the others are 0755.
    assert (w["permissions"], w["owner"]) == ("0700" if path == "bastion-hostkey-proof.sh" else "0755", "root:root"), path + " mode"
# (#13414) Every entry's keys are within {path, content, owner, permissions}: no source:, append: or defer:
# anywhere (a source: would replace the bytes compared above), and encoding only on the two credential env
# files (their mode asserts above pin it to b64). Each script and env entry then carries exactly its keys.
# bastion-egress.env is raw by design.
BASE_KEYS = {"path", "content", "owner", "permissions"}
ENC = {"/etc/soleur/bastion-heartbeat.env", "/etc/soleur/bastion-kernel-marker.env"}
for w in doc["write_files"]:
    allowed = BASE_KEYS | ({"encoding"} if w["path"] in ENC else set())
    assert set(w) <= allowed, "%s keys: extra %s" % (w["path"], sorted(set(w) - allowed))
for p, keys in [("/usr/local/sbin/" + s, BASE_KEYS) for s, _ in SCRIPTS] + [("/etc/soleur/bastion-heartbeat.env", BASE_KEYS | {"encoding"}), ("/etc/soleur/bastion-kernel-marker.env", BASE_KEYS | {"encoding"}), ("/etc/soleur/bastion-egress.env", BASE_KEYS)]:
    assert set(f[p]) == keys, "%s keys: extra %s, missing %s" % (p, sorted(set(f[p]) - keys), sorted(keys - set(f[p])))
UNITS = {
"bastion-egress.service": """[Unit]
Description=soleur-bastion egress allowlist (#12866)
Requires=nftables.service
PartOf=nftables.service
After=nftables.service network-online.target
Wants=network-online.target
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/bastion-egress.sh
[Install]
WantedBy=multi-user.target
""",
"bastion-egress-refresh.service": """[Unit]
Description=Refresh the soleur-bastion egress allowlist (#12866)
Requires=nftables.service
After=nftables.service bastion-egress.service
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/bastion-egress.sh
""",
"bastion-heartbeat.service": """[Unit]
Description=soleur-bastion Better Stack heartbeat (#13113)
After=bastion-egress.service network-online.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/bastion-heartbeat.sh
TimeoutStartSec=30
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictNamespaces=yes
RestrictSUIDSGID=yes
LockPersonality=yes
CapabilityBoundingSet=
SystemCallFilter=@system-service
RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK
IPAddressDeny=169.254.169.254/32
InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init
""",
"bastion-heartbeat.timer": """[Unit]
Description=soleur-bastion Better Stack heartbeat
[Timer]
OnBootSec=60
OnUnitActiveSec=60
AccuracySec=1s
[Install]
WantedBy=timers.target
""",
"bastion-egress.timer": """[Unit]
Description=Refresh the soleur-bastion egress allowlist
[Timer]
Unit=bastion-egress-refresh.service
OnBootSec=2min
OnUnitActiveSec=5min
[Install]
WantedBy=timers.target
""",
"bastion-kernel-marker.service": """[Unit]
Description=soleur-bastion SOLEUR_HOST_KERNEL marker (#13157)
After=bastion-egress.service network-online.target
Wants=network-online.target
[Service]
Type=oneshot
User=root
ExecStart=/usr/local/sbin/bastion-kernel-marker.sh
SyslogIdentifier=bastion-kernel-marker
TimeoutStartSec=60
Nice=10
IOSchedulingClass=idle
CPUSchedulingPolicy=idle
MemoryMax=256M
OOMPolicy=continue
NoNewPrivileges=yes
ProtectSystem=full
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictNamespaces=yes
RestrictSUIDSGID=yes
LockPersonality=yes
CapabilityBoundingSet=
SystemCallFilter=@system-service
RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK
IPAddressDeny=169.254.169.254/32
InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init
""",
"bastion-kernel-marker.timer": """[Unit]
Description=soleur-bastion SOLEUR_HOST_KERNEL marker
[Timer]
OnBootSec=2min
OnCalendar=*-*-* 00/6:00:00
RandomizedDelaySec=15min
Persistent=true
[Install]
WantedBy=timers.target
""",
# (#12867 J-log) The jump login log: the marker's hardening, ProtectSystem=strict and its own state dir.
"bastion-jump-log.service": """[Unit]
Description=soleur-bastion jump login log (#12867)
After=bastion-egress.service network-online.target systemd-journald.service
Wants=network-online.target
[Service]
Type=oneshot
User=root
ExecStart=/usr/local/sbin/bastion-jump-log.sh
SyslogIdentifier=bastion-jump-log
StateDirectory=bastion-jump-log
StateDirectoryMode=0700
TimeoutStartSec=55
Nice=10
IOSchedulingClass=idle
MemoryMax=128M
OOMPolicy=continue
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictNamespaces=yes
RestrictSUIDSGID=yes
LockPersonality=yes
CapabilityBoundingSet=
SystemCallFilter=@system-service
RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK
IPAddressDeny=169.254.169.254/32
InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init
""",
"bastion-jump-log.timer": """[Unit]
Description=soleur-bastion jump login log
[Timer]
OnBootSec=1min
OnUnitActiveSec=1min
AccuracySec=10s
[Install]
WantedBy=timers.target
""",
}
# The whole baseline ruleset: an extra user, rule, set or element is red whatever its spelling.
n = f["/etc/soleur/bastion-nftables.conf"]
assert (n["permissions"], n["owner"]) == ("0644", "root:root") and n["content"] == """#!/usr/sbin/nft -f
flush ruleset
add table inet soleur_bastion
add chain inet soleur_bastion input { type filter hook input priority 0; policy drop; }
add chain inet soleur_bastion output { type filter hook output priority 0; policy drop; }
add rule inet soleur_bastion input iif "lo" accept comment "soleur-egress: nftables.service"
add rule inet soleur_bastion input ct state established,related accept comment "soleur-egress: nftables.service"
add rule inet soleur_bastion input udp sport 67 udp dport 68 accept comment "soleur-egress: systemd-networkd"
add rule inet soleur_bastion output oif "lo" accept comment "soleur-egress: nftables.service"
add rule inet soleur_bastion output ct state established,related accept comment "soleur-egress: nftables.service"
add rule inet soleur_bastion output meta skuid 0 ip daddr 169.254.169.254 tcp dport 80 accept comment "soleur-egress: cloud-init"
add rule inet soleur_bastion output ip daddr 169.254.169.254 drop
add rule inet soleur_bastion output meta skuid systemd-network udp sport 68 udp dport 67 accept comment "soleur-egress: systemd-networkd"
add rule inet soleur_bastion output ip daddr { 185.12.64.1, 185.12.64.2 } udp dport 53 accept comment "soleur-egress: systemd-resolved"
add rule inet soleur_bastion output ip daddr { 185.12.64.1, 185.12.64.2 } tcp dport 53 accept comment "soleur-egress: systemd-resolved"
add rule inet soleur_bastion output meta skuid systemd-timesync udp dport 123 accept comment "soleur-egress: systemd-timesyncd"
add rule inet soleur_bastion input ip saddr %s ip daddr 10.0.1.70 tcp dport 22 accept comment "soleur-egress: ssh.service"
add rule inet soleur_bastion output meta skuid soleur-jump ip daddr { %s } tcp dport 22 ct state new limit rate 30/minute burst 10 packets log prefix "soleur-jump-open " level info
add rule inet soleur_bastion output meta skuid soleur-jump ip daddr { %s } tcp dport 22 accept comment "soleur-egress: ssh.service"
""" % (os.environ["SSH_SOURCE_IP"], os.environ["JUMP_SET"], os.environ["JUMP_SET"]), "the nftables baseline"
for name, want in UNITS.items():
    w = f["/etc/systemd/system/" + name]
    assert (w["permissions"], w["owner"]) == ("0644", "root:root"), name + " mode"
    assert w["content"] == want, name + " text"
BOOT = """STAGE=heartbeat_timer
systemctl enable --now bastion-heartbeat.timer || {
  timeout 10 systemctl show -p LoadState -p Result bastion-heartbeat.timer 2>&1 | tr '\\n' ' ' > $D || :; exit 1; }
timeout 45 systemctl start bastion-heartbeat.service || {
  timeout 10 systemctl show -p Result -p ExecMainStatus bastion-heartbeat.service 2>&1 | tr '\\n' ' ' > $D || :
  _emit "soleur-cloud-init boot stage" heartbeat_first_beat warning
  rm -f $D
}
"""
# (#13157) The marker's stage follows the beat's: a fatal timer enable, then one non-fatal first post.
KBOOT = """STAGE=kernel_marker_timer
systemctl enable --now bastion-kernel-marker.timer || {
  timeout 10 systemctl show -p LoadState -p Result bastion-kernel-marker.timer 2>&1 | tr '\\n' ' ' > $D || :; exit 1; }
timeout 90 systemctl start bastion-kernel-marker.service || {
  timeout 10 systemctl show -p Result -p ExecMainStatus bastion-kernel-marker.service 2>&1 | tr '\\n' ' ' > $D || :
  timeout 10 journalctl --sync 2>/dev/null || :
  _km_l=$(timeout 10 journalctl -b _SYSTEMD_UNIT=bastion-kernel-marker.service --no-pager -o cat 2>/dev/null | grep -E '^bastion-kernel-marker: ' | tail -1 | tr -d '\\n' | head -c 80) || _km_l=unread
  _km_s=$(timeout 10 journalctl -b _SYSTEMD_UNIT=bastion-egress.service --no-pager -o cat 2>/dev/null | grep -E '^\\[bastion-egress\\] SKIP: ' | tail -1 | tr -d '\\n' | head -c 60) || _km_s=unread
  printf ' last=%s skip=%s' "$_km_l" "$_km_s" >> $D || :
  _emit "soleur-cloud-init boot stage" kernel_marker_first_post warning
  rm -f $D
}
"""
# (#12867 J-log) The jump log's stage follows the marker's, before ssh_listen: fatal enable, one non-fatal run.
JBOOT = """STAGE=jump_log_timer
systemctl enable --now bastion-jump-log.timer || {
  timeout 10 systemctl show -p LoadState -p Result bastion-jump-log.timer 2>&1 | tr '\\n' ' ' > $D || :; exit 1; }
timeout 70 systemctl start bastion-jump-log.service || {
  timeout 10 systemctl show -p Result -p ExecMainStatus bastion-jump-log.service 2>&1 | tr '\\n' ' ' > $D || :
  timeout 10 journalctl --sync 2>/dev/null || :
  _jl_l=$(timeout 10 journalctl -b _SYSTEMD_UNIT=bastion-jump-log.service --no-pager -o cat 2>/dev/null | grep -E '^bastion-jump-log: ' | tail -1 | tr -d '\\n' | head -c 80) || _jl_l=unread
  printf ' last=%s' "$_jl_l" >> $D || :
  _emit "soleur-cloud-init boot stage" jump_log_first_post warning
  rm -f $D
}
STAGE=ssh_listen
"""
live = "\n".join(l for l in "\n".join(doc["runcmd"]).splitlines() if not l.lstrip().startswith("#")) + "\n"
assert live.count("\n" + BOOT) == 1, "the heartbeat boot stage"
assert live.count("bastion-heartbeat") == BOOT.count("bastion-heartbeat"), "another runcmd line names a heartbeat unit"
assert live.count("\n" + BOOT + KBOOT) == 1, "the kernel-marker boot stage"
assert live.count("bastion-kernel-marker") == KBOOT.count("bastion-kernel-marker"), "another runcmd line names a kernel-marker unit"
assert live.count("\n" + KBOOT + JBOOT) == 1, "the jump-log boot stage"
assert live.count("bastion-jump-log") == JBOOT.count("bastion-jump-log"), "another runcmd line names a jump-log unit"
# The only runcmd and bootcmd lines that name nft, the soleur files or the installed scripts (/usr/local/sbin,
# bastion-*.sh, #13414: none may edit them after write_files). Reads literal command text only: a line that
# spells none of `nft <lowercase word>`, `/etc/soleur`, `/usr/local/sbin` or `bastion-<x>.sh` is not seen.
items = lambda k: "\n".join(" ".join(map(str, i)) if isinstance(i, list) else str(i) for i in doc.get(k) or [])
cmds = [l for l in (items("bootcmd") + "\n" + live).splitlines() if not l.lstrip().startswith("#")]
CMDS = ['if [ "$STAGE" = egress_load ]; then nft flush ruleset 2>/dev/null || :; fi',
        "install -m 0644 /etc/soleur/bastion-nftables.conf /etc/nftables.conf",
        "nft list set inet soleur_bastion soleur_egress_allow >/dev/null",
        # (#12867 PR B) the ssh_hostkey stage's one call of the proof script.
        """_hk=$(/usr/local/sbin/bastion-hostkey-proof.sh proof) || { _hk_rc=$?; if [ "$_hk_rc" -eq 1 ]; then printf '%s' "$_hk" > $D; else printf 'why=%s' "$_hk" > $D; fi; exit 1; }"""]
seen = [l.strip() for l in cmds if re.search(r"\bnft\s+[a-z-]|/etc/soleur|/usr/local/sbin|bastion-[\w*?\[\]-]*\.sh\b", l)]
assert seen == CMDS, "a runcmd line touches nft or /etc/soleur, or a runcmd/bootcmd line names an installed script: unexpected %r, missing %r" % ([l for l in seen if l not in CMDS], [l for l in CMDS if l not in seen])
# One missed refresh never sends /fail (2 x refresh <= max age), one refresh that lands keeps the beat inside
# grace (refresh < grace), and a dead host pages; the request sits inside the unit's timeout, the timeout inside
# the beat period. The refresh carries systemd's default 60 s timer slack (no AccuracySec pin, #13157 ruling
# R3): 2 x (300 + 60) = 720 <= 900 and 360 < 480.
def one(rx, text):
    m = re.findall(rx, text, re.M)
    assert len(m) == 1, "not exactly one %s" % rx
    return int(m[0])
beat = open(sys.argv[3]).read()
max_age, curl_m = one(r"^MAX_AGE_S=(\d+)$", beat), one(r" -m (\d+) ", beat)
refresh = 60 * one(r"^OnUnitActiveSec=(\d+)min$", UNITS["bastion-egress.timer"])
tf = re.search(r'^resource "betteruptime_heartbeat" "bastion" \{\n(.*?)^\}', open(sys.argv[4]).read(), re.M | re.S).group(1)
grace, period = one(r"^\s*grace\s*=\s*(\d+)", tf), one(r"^\s*period\s*=\s*(\d+)", tf)
t_start = one(r"^TimeoutStartSec=(\d+)$", UNITS["bastion-heartbeat.service"])
SLACK = 60
assert 2 * (refresh + SLACK) <= max_age and refresh + SLACK < grace and curl_m < t_start < 60 == period, "interval order"
# The order above models the refresh timer as OnUnitActiveSec plus that default slack, and the beat as the
# Terraform period, so the timers may carry nothing else (#12867 review): no AccuracySec or RandomizedDelaySec
# on the refresh, a first refresh within one refresh of boot, and a beat timer that fires once per period.
def timer(unit):
    return re.search(r"^\[Timer\]\n(.*?)^\[Install\]", UNITS[unit], re.M | re.S).group(1).splitlines()
assert sorted(l.split("=", 1)[0] for l in timer("bastion-egress.timer")) == ["OnBootSec", "OnUnitActiveSec", "Unit"], "refresh timer keys"
assert 60 * one(r"^OnBootSec=(\d+)min$", UNITS["bastion-egress.timer"]) <= refresh, "refresh boot delay"
assert timer("bastion-heartbeat.timer") == ["OnBootSec=%d" % period, "OnUnitActiveSec=%d" % period, "AccuracySec=1s"], "beat timer"
PY
}
cases=$((cases + 1))
if hb_render_ok "$WORK/real.yml" > "$WORK/m.out" 2>&1; then pass "heartbeat render: files, units, boot stage and intervals are exactly the pinned ones"
else fail "heartbeat render" "$(tail -3 "$WORK/m.out")"; fi
hbr_mut() { # <label> <from> <to> <expected assertion>: a template edit the pins must name
  local n; cases=$((cases + 1)); n="$cases"
  if ! mutate "$TPL" "$WORK/hbr$n.yml" "$2" "$3" > "$WORK/m.out"; then fail "heartbeat render mutant: $1 (did not land)" "$(cat "$WORK/m.out")"; return; fi
  render "$WORK/hbr$n.yml" "$EGRESS_SH" "$WORK/hbr$n.raw"; body "$WORK/hbr$n.raw" > "$WORK/hbr$n.out"
  if hb_render_ok "$WORK/hbr$n.out" > "$WORK/m.out" 2>&1; then fail "heartbeat render mutant: $1 is NOT caught"
  elif [[ "$(tail -1 "$WORK/m.out")" == *"$4"* ]]; then pass "heartbeat render mutant: $1 is caught"
  else fail "heartbeat render mutant: $1 is red for another reason" "$(tail -2 "$WORK/m.out")"; fi
}
# The interval order, driven through its two other sources.
# grace_tf <value> <out>: the heartbeat block of uptime-alerts.tf with only its grace changed; one anchor for
# every grace row, so the next grace change edits one line here.
grace_tf() {
  mutate "$DIR/uptime-alerts.tf" "$2" "  name      = \"soleur-bastion-prd\"
  period    = 60
  grace     = 480" "  name      = \"soleur-bastion-prd\"
  period    = 60
  grace     = $1" > "$WORK/m.out" || harness "the grace $1 mutation did not land"
}
hbr_src() { # <label> <render> <beat script> <tf>
  cases=$((cases + 1))
  if BEAT_SH="$3" HBR_TF="$4" hb_render_ok "$2" > "$WORK/m.out" 2>&1; then fail "heartbeat render mutant: $1 is NOT caught"
  elif [[ "$(tail -1 "$WORK/m.out")" == *"interval order"* ]]; then pass "heartbeat render mutant: $1 is caught"
  else fail "heartbeat render mutant: $1 is red for another reason" "$(tail -2 "$WORK/m.out")"; fi
}
grace_tf 300 "$WORK/hbr.tf"
hbr_src "a grace below one refresh plus slack" "$WORK/real.yml" "$BEAT_SH" "$WORK/hbr.tf"
# The boundary: refresh + slack == grace. After a refresh loads the vendor's new address, the next beat can
# still be up to 60 s away, so equality leaves no margin. A `<` slipped to `<=` lets this mutant through, and
# the row reports "NOT caught".
grace_tf 360 "$WORK/hbr-eq.tf"
hbr_src "a grace equal to one refresh plus slack" "$WORK/real.yml" "$BEAT_SH" "$WORK/hbr-eq.tf"
# And one second above it stays green, so the threshold sits exactly there (a stricter check would red a valid
# grace such as 420).
grace_tf 361 "$WORK/hbr-gt.tf"
cases=$((cases + 1))
if BEAT_SH="$BEAT_SH" HBR_TF="$WORK/hbr-gt.tf" hb_render_ok "$WORK/real.yml" > "$WORK/m.out" 2>&1; then
  pass "heartbeat render: a grace one second above refresh plus slack stays green"
else fail "heartbeat render: a grace one second above refresh plus slack is red" "$(tail -2 "$WORK/m.out")"; fi
# A timer edit made in the template AND in this file's own unit pin moves the exact-text check with it, so only
# the timer assertions after the interval order can catch it. Each row edits both, then runs the edited copy of
# hb_render_ok (declare -f prints its heredoc verbatim). <want> is PASS or the assertion it must red on; <from>/<to> are unit lines, unindented.
hbr_pin() { # <label> <from> <to> <want>
  local n; cases=$((cases + 1)); n="$cases"
  if ! mutate "$TPL" "$WORK/hbp$n.yml" "      ${2//$'\n'/$'\n'      }" "      ${3//$'\n'/$'\n'      }" > "$WORK/m.out" \
     || ! declare -f hb_render_ok > "$WORK/hbp$n.fn" \
     || ! mutate "$WORK/hbp$n.fn" "$WORK/hbp$n.fn2" "$2" "$3" >> "$WORK/m.out"; then
    fail "heartbeat pin mutant: $1 (did not land)" "$(cat "$WORK/m.out")"; return; fi
  render "$WORK/hbp$n.yml" "$EGRESS_SH" "$WORK/hbp$n.raw"; body "$WORK/hbp$n.raw" > "$WORK/hbp$n.out"
  # shellcheck source=/dev/null # the edited copy of hb_render_ok, written above
  if ( source "$WORK/hbp$n.fn2" && hb_render_ok "$WORK/hbp$n.out" ) > "$WORK/m.out" 2>&1; then
    if [[ "$4" == PASS ]]; then pass "heartbeat pin control: $1 stays green"; else fail "heartbeat pin mutant: $1 is NOT caught"; fi
  elif [[ "$4" != PASS && "$(tail -1 "$WORK/m.out")" == *"AssertionError: $4"* ]]; then pass "heartbeat pin mutant: $1 is caught"
  else fail "heartbeat pin row: $1 (want $4)" "$(tail -2 "$WORK/m.out")"; fi
}
hbr_pin "a first refresh one refresh after boot" $'Unit=bastion-egress-refresh.service\nOnBootSec=2min' $'Unit=bastion-egress-refresh.service\nOnBootSec=5min' PASS
hbr_pin "a first refresh later than one refresh after boot" $'Unit=bastion-egress-refresh.service\nOnBootSec=2min' $'Unit=bastion-egress-refresh.service\nOnBootSec=6min' "refresh boot delay"
hbr_pin "a randomized delay on the refresh" 'OnUnitActiveSec=5min' $'OnUnitActiveSec=5min\nRandomizedDelaySec=10min' "refresh timer keys"
hbr_pin "a wider accuracy on the refresh" 'OnUnitActiveSec=5min' $'OnUnitActiveSec=5min\nAccuracySec=3min' "refresh timer keys"
hbr_pin "a beat every four minutes" 'OnUnitActiveSec=60' 'OnUnitActiveSec=240' "beat timer"
hbr_pin "the beat's accuracy pin removed" $'OnUnitActiveSec=60\nAccuracySec=1s' 'OnUnitActiveSec=60' "beat timer"
mutate "$BEAT_SH" "$WORK/hbr-beat.sh" 'MAX_AGE_S=900' 'MAX_AGE_S=700' > "$WORK/m.out" || harness "the max-age mutation did not land"
BEAT_SH="$WORK/hbr-beat.sh" render "$TPL" "$EGRESS_SH" "$WORK/hbr-beat.raw"; body "$WORK/hbr-beat.raw" > "$WORK/hbr-beat.yml"
hbr_src "a max age below two refreshes" "$WORK/hbr-beat.yml" "$WORK/hbr-beat.sh" "$DIR/uptime-alerts.tf"
hbr_mut "the refresh unit runs nothing" '      After=nftables.service bastion-egress.service
      [Service]
      Type=oneshot
      ExecStart=/usr/local/sbin/bastion-egress.sh' '      After=nftables.service bastion-egress.service
      [Service]
      Type=oneshot
      ExecStart=/bin/true' "bastion-egress-refresh.service text"
hbr_mut "the boot unit adds a rule" '      RemainAfterExit=yes
' '      RemainAfterExit=yes
      ExecStartPost=/usr/sbin/nft add rule inet soleur_bastion output meta skuid 0 accept
' "bastion-egress.service text"
hbr_mut "the egress slot carries another file" '${indent(6, bastion_egress_sh)}' '${indent(6, bastion_heartbeat_sh)}' "bastion-egress.sh bytes"
hbr_mut "a unit file world-writable" "      AccuracySec=10s
      [Install]
      WantedBy=timers.target
    owner: root:root
    permissions: '0644'
" "      AccuracySec=10s
      [Install]
      WantedBy=timers.target
    owner: root:root
    permissions: '0666'
" "bastion-jump-log.timer mode"
hbr_mut "the beat script not executable" "    permissions: '0755'
%{ if !bastion_tunnel_connector ~}
  # Root with no capability" "    permissions: '0644'
%{ if !bastion_tunnel_connector ~}
  # Root with no capability" "bastion-heartbeat.sh mode"
hbr_mut "a runcmd line adds a rule" '    STAGE=heartbeat_timer
' '    nft insert rule inet soleur_bastion output meta skuid 0 accept
    STAGE=heartbeat_timer
' "a runcmd line touches nft"
hbr_mut "a runcmd line opens the env file" '    STAGE=heartbeat_timer
' '    chmod 0644 /etc/soleur/*.env
    STAGE=heartbeat_timer
' "a runcmd line touches nft"
hbr_mut "the script slot carries another file" '${indent(6, bastion_heartbeat_sh)}' '${indent(6, bastion_egress_sh)}' "bastion-heartbeat.sh bytes"
hbr_mut "the env file group-readable" "    permissions: '0600'
  - path: /usr/local/sbin/bastion-heartbeat.sh" "    permissions: '0640'
  - path: /usr/local/sbin/bastion-heartbeat.sh" "heartbeat env mode"
hbr_mut "the metadata deny dropped" '      IPAddressDeny=169.254.169.254/32
      InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init
    owner: root:root
    permissions: '"'0644'"'
  - path: /etc/systemd/system/bastion-heartbeat.timer' '      InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init
    owner: root:root
    permissions: '"'0644'"'
  - path: /etc/systemd/system/bastion-heartbeat.timer' "bastion-heartbeat.service text"
hbr_mut "a drop-in that resets the denies" '  # The beat (#13113). The URL is a credential' '  - path: /etc/systemd/system/service.d/x.conf
    content: |
      [Service]
      IPAddressDeny=
    owner: root:root
    permissions: "0644"
  # The beat (#13113). The URL is a credential' "the written paths"
hbr_mut "the encoded URL in the runcmd" '    STAGE=heartbeat_timer
' '    : ${bastion_heartbeat_env_b64}
    STAGE=heartbeat_timer
' "the URL is in the render elsewhere"
hbr_mut "the capability drop removed" '      LockPersonality=yes
      CapabilityBoundingSet=
      SystemCallFilter=@system-service
      RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK
      IPAddressDeny=169.254.169.254/32
      InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init
    owner: root:root
    permissions: '"'0644'"'
  - path: /etc/systemd/system/bastion-heartbeat.timer' '      LockPersonality=yes
      SystemCallFilter=@system-service
      RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK
      IPAddressDeny=169.254.169.254/32
      InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init
    owner: root:root
    permissions: '"'0644'"'
  - path: /etc/systemd/system/bastion-heartbeat.timer' "bastion-heartbeat.service text"
hbr_mut "the marker unit's capability drop removed" '      CapabilityBoundingSet=
      SystemCallFilter=@system-service
      RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK
      IPAddressDeny=169.254.169.254/32
      InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init
    owner: root:root
    permissions: '"'0644'"'
  - path: /etc/systemd/system/bastion-kernel-marker.timer' '      SystemCallFilter=@system-service
      RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK
      IPAddressDeny=169.254.169.254/32
      InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init
    owner: root:root
    permissions: '"'0644'"'
  - path: /etc/systemd/system/bastion-kernel-marker.timer' "bastion-kernel-marker.service text"
hbr_mut "an added unit user" '      TimeoutStartSec=30
' '      TimeoutStartSec=30
      DynamicUser=yes
' "bastion-heartbeat.service text"
hbr_mut "the beat timer loses OnBootSec" '      OnBootSec=60
' '' "bastion-heartbeat.timer text"
hbr_mut "the refresh every 30 minutes" 'OnUnitActiveSec=5min' 'OnUnitActiveSec=30min' "bastion-egress.timer text"
# (#13157) The kernel marker's render pins.
hbr_mut "the kernel-marker env file group-readable" "    permissions: '0600'
  - path: /usr/local/sbin/bastion-kernel-marker.sh" "    permissions: '0640'
  - path: /usr/local/sbin/bastion-kernel-marker.sh" "kernel-marker env mode"
hbr_mut "the encoded Logs token in the runcmd" '    STAGE=heartbeat_timer
' '    : ${bastion_kernel_marker_env_b64}
    STAGE=heartbeat_timer
' "the Logs token is in the render elsewhere"
hbr_mut "the emitter slot carries another file" '${indent(6, bastion_kernel_marker_sh)}' '${indent(6, bastion_heartbeat_sh)}' "bastion-kernel-marker.sh bytes"
hbr_mut "the marker timer enable made non-fatal" '> $D || :; exit 1; }
%{ if !bastion_tunnel_connector ~}
    # One first marker post' '> $D || :; }
%{ if !bastion_tunnel_connector ~}
    # One first marker post' "the kernel-marker boot stage"
hbr_mut "the first marker post made fatal" '      _emit "soleur-cloud-init boot stage" kernel_marker_first_post warning
      rm -f $D
    }' '      _emit "soleur-cloud-init boot stage" kernel_marker_first_post warning
      rm -f $D; exit 1
    }' "the kernel-marker boot stage"
hbr_mut "the marker unit gains EnvironmentFile=" '      ExecStart=/usr/local/sbin/bastion-kernel-marker.sh
' '      ExecStart=/usr/local/sbin/bastion-kernel-marker.sh
      EnvironmentFile=/etc/soleur/bastion-kernel-marker.env
' "bastion-kernel-marker.service text"
# (#12867 J-log) The jump login log's render pins.
hbr_mut "the jump-log slot carries another file" '${indent(6, bastion_jump_log_sh)}' '${indent(6, bastion_kernel_marker_sh)}' "bastion-jump-log.sh bytes"
hbr_mut "the jump-log timer enable made non-fatal" '> $D || :; exit 1; }
    timeout 70 systemctl start bastion-jump-log.service' '> $D || :; }
    timeout 70 systemctl start bastion-jump-log.service' "the jump-log boot stage"
hbr_mut "the first jump-log run made fatal" '      _emit "soleur-cloud-init boot stage" jump_log_first_post warning
      rm -f $D
    }' '      _emit "soleur-cloud-init boot stage" jump_log_first_post warning
      rm -f $D; exit 1
    }' "the jump-log boot stage"
hbr_mut "the jump-log stage moved after ssh_listen" '    STAGE=jump_log_timer
' '    STAGE=jump_log_timer_late
' "the jump-log boot stage"
hbr_mut "the jump-log unit loses its state dir" '      StateDirectory=bastion-jump-log
' '' "bastion-jump-log.service text"
hbr_mut "the jump-log unit gains EnvironmentFile=" '      ExecStart=/usr/local/sbin/bastion-jump-log.sh
' '      ExecStart=/usr/local/sbin/bastion-jump-log.sh
      EnvironmentFile=/etc/soleur/bastion-kernel-marker.env
' "bastion-jump-log.service text"
hbr_mut "the jump timer every 10 minutes" 'OnUnitActiveSec=1min
' 'OnUnitActiveSec=10min
' "bastion-jump-log.timer text"
hbr_mut "the nft log row loses its rate limit" 'tcp dport 22 ct state new limit rate 30/minute burst 10 packets log prefix' 'tcp dport 22 ct state new log prefix' "the nftables baseline"
hbr_mut "the nft log row accepts" 'log prefix "soleur-jump-open " level info
' 'log prefix "soleur-jump-open " level info accept
' "the nftables baseline"
hbr_mut "the egress env loses the Logs host" '      BASTION_LOGS_INGEST_HOST=${bastion_betterstack_ingest_host}
' '' "the egress env"
hbr_mut "the timer enable made non-fatal" '> $D || :; exit 1; }
%{ if !bastion_tunnel_connector ~}
    # One first beat' '> $D || :; }
%{ if !bastion_tunnel_connector ~}
    # One first beat' "the heartbeat boot stage"
hbr_mut "the timer never enabled" 'systemctl enable --now bastion-heartbeat.timer' 'systemctl start bastion-heartbeat.timer' "the heartbeat boot stage"
hbr_mut "the first beat made fatal" '      _emit "soleur-cloud-init boot stage" heartbeat_first_beat warning
      rm -f $D
    }' '      _emit "soleur-cloud-init boot stage" heartbeat_first_beat warning
      rm -f $D; exit 1
    }' "the heartbeat boot stage"
hbr_mut "a baseline row gains a user" "meta skuid systemd-timesync udp" "meta skuid { systemd-timesync, nobody } udp" "the nftables baseline"
hbr_mut "a baseline element line" "$NTP_ROW" "$NTP_ROW
      add element inet soleur_bastion soleur_egress_allow { 192.0.2.99 }" "the nftables baseline"
hbr_mut "a later line stops the timer" '    _emit "soleur-cloud-init boot stage" cloud_init_complete info
' '    systemctl disable bastion-heartbeat.timer
    _emit "soleur-cloud-init boot stage" cloud_init_complete info
' "another runcmd line names a heartbeat unit"
# (#13414) The scripts are raw text; the credential env files (heartbeat, kernel-marker) stay base64; bastion-egress.env is raw by design.
hbr_mut "a script slot re-encoded (encoding: b64 above the raw heartbeat)" '  - path: /usr/local/sbin/bastion-heartbeat.sh
    content: |' '  - path: /usr/local/sbin/bastion-heartbeat.sh
    encoding: b64
    content: |' "bastion-heartbeat.sh encoding"
hbr_mut "a fourth bastion script not in the compared list" '  - path: /etc/systemd/system/bastion-egress.service
' "  - path: /usr/local/sbin/bastion-extra.sh
    content: |
      #!/bin/sh
    owner: root:root
    permissions: '0755'
  - path: /etc/systemd/system/bastion-egress.service
" "/usr/local/sbin/bastion-extra.sh"
hbr_mut "the heartbeat env file loses its base64 encoding" '  - path: /etc/soleur/bastion-heartbeat.env
    encoding: b64
' '  - path: /etc/soleur/bastion-heartbeat.env
' "heartbeat env mode"
hbr_mut "the egress script entry gains a source: key" "    permissions: '0755'
  - path: /etc/systemd/system/bastion-egress.service
" "    permissions: '0755'
    source: {uri: \"https://example.invalid/x\"}
  - path: /etc/systemd/system/bastion-egress.service
" "/usr/local/sbin/bastion-egress.sh keys"
hbr_mut "a runcmd item edits an installed script" '
    trap - EXIT
' "
    trap - EXIT
  - grep -qi hetzner /sys/class/dmi/id/sys_vendor && sed -i '\$a :' /usr/local/sbin/bastion-e*.sh
" "a runcmd line touches nft or /etc/soleur"
# (CTO ruling C, 2026-12-04) One row per command-filter alternative a row above does not already prove alone:
# `nft <verb>` is "a runcmd line adds a rule", /etc/soleur is "a runcmd line opens the env file".
hbr_mut "a bootcmd item names a soleur file" '  - systemctl unmask ssh.socket >/dev/null 2>&1; systemctl disable --now ssh.socket >/dev/null 2>&1; systemctl mask --now ssh.socket >/dev/null 2>&1 || true
' '  - systemctl unmask ssh.socket >/dev/null 2>&1; systemctl disable --now ssh.socket >/dev/null 2>&1; systemctl mask --now ssh.socket >/dev/null 2>&1 || true
  - rm -f /etc/soleur/bastion-nftables.conf
' "unexpected ['rm -f /etc/soleur/bastion-nftables.conf']"
hbr_mut "a runcmd item names /usr/local/sbin only" '
    trap - EXIT
' "
    trap - EXIT
  - chmod 0777 /usr/local/sbin/*
" "unexpected ['chmod 0777 /usr/local/sbin/*']"
hbr_mut "a runcmd item names a bastion script only" '
    trap - EXIT
' "
    trap - EXIT
  - sed -i 1d \"\$(command -v bastion-egress.sh)\"
" "unexpected ['sed -i 1d \"\$(command -v bastion-egress.sh)\"']"
hbr_mut "a snap: top-level key" '  preserve_sources_list: true
' '  preserve_sources_list: true
snap:
  commands:
    - rm -f /usr/local/sbin/bastion-egress.sh
' "top-level keys: extra ['snap']"
hbr_mut "an append: key on a non-script entry" '      PermitUserEnvironment no
' '      PermitUserEnvironment no
    append: true
' "/etc/ssh/sshd_config.d/01-hardening.conf keys: extra ['append']"
hbr_mut "an encoding key on the egress env file" '      BASTION_LOGS_INGEST_HOST=${bastion_betterstack_ingest_host}
' '      BASTION_LOGS_INGEST_HOST=${bastion_betterstack_ingest_host}
    encoding: text/plain
' "/etc/soleur/bastion-egress.env keys: extra ['encoding']"
# A changed egress SOURCE (hbr_mut always renders the real one): rendered through EGRESS_SH and compared with
# that same copy, so the comparison reads the file, never a frozen value.
hbr_copy() { # <label> <want PASS|RED> <python transform of b> [expected assertion]
  local n c; cases=$((cases + 1)); n="$cases"; c="$WORK/hbc$n/bastion-egress.sh"; mkdir -p "${c%/*}"
  python3 -c 'import sys; b = open(sys.argv[1], "rb").read(); open(sys.argv[2], "wb").write(eval(sys.argv[3]))' "$EGRESS_SH" "$c" "$3" \
    || harness "could not build the $1 copy"
  render "$TPL" "$c" "$WORK/hbc$n.raw"; body "$WORK/hbc$n.raw" > "$WORK/hbc$n.yml"
  if EGRESS_SH="$c" hb_render_ok "$WORK/hbc$n.yml" > "$WORK/m.out" 2>&1; then
    if [[ "$2" == PASS ]]; then pass "heartbeat render copy: $1 passes"; else fail "heartbeat render copy: $1 is NOT caught"; fi
  elif [[ "$2" == RED && "$(tail -1 "$WORK/m.out")" == *"$4"* ]]; then pass "heartbeat render copy: $1 is caught"
  else fail "heartbeat render copy: $1 (want $2${4:+ naming '$4'})" "$(tail -2 "$WORK/m.out")"; fi
}
hbr_copy "an egress script ending in a blank line" RED 'b + b"\n"' "bastion-egress.sh bytes: trailing blank line"
hbr_copy "an egress script with one appended comment line" PASS 'b + b"# an appended comment (#13414 must-PASS)\n"'

# The real curl, through a wrapper that only appends a connect-to and a CA, against a local TLS server.
command -v openssl >/dev/null 2>&1 || harness "openssl is required for the real-curl rows"
command -v curl >/dev/null 2>&1 || harness "curl is required for the real-curl rows"
T="$WORK/hb/tls"; mkdir -p "$T" "$WORK/hbreal"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 -subj /CN=uptime.betterstack.com \
  -addext 'subjectAltName=DNS:uptime.betterstack.com' -keyout "$T/key" -out "$T/crt" >/dev/null 2>&1 \
  || harness "openssl could not build the fixture certificate"
cat > "$T/srv.py" <<'PY'
import http.server, os, ssl, sys, time
d = sys.argv[1]
class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def _go(self):
        n = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(n).decode()
        mode = open(d + "/mode").read().strip()
        with open(d + "/seen", "a") as f:
            f.write("%s %s %s\n" % (self.command, self.path, body))
        if mode == "stall":
            time.sleep(30); return
        self.send_response(int(mode))
        if mode == "302": self.send_header("Location", "https://uptime.betterstack.com/elsewhere")
        self.send_header("Content-Length", "2"); self.end_headers(); self.wfile.write(b"OK")
    do_GET = do_POST = _go
    def log_message(self, *a): pass
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
s.daemon_threads = True
c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain(d + "/crt", d + "/key")
s.socket = c.wrap_socket(s.socket, server_side=True)
open(d + "/port.tmp", "w").write(str(s.server_address[1]))
os.rename(d + "/port.tmp", d + "/port")
s.serve_forever()
PY
echo 200 > "$T/mode"; : > "$T/seen"
python3 "$T/srv.py" "$T" > "$T/srv.log" 2>&1 &
HB_SRV=$!
trap 'kill "$HB_SRV" 2>/dev/null; rm -rf "${WORK:?}"' EXIT
for _ in $(seq 1 100); do [[ -s "$T/port" ]] && break; sleep 0.1; done
[[ -s "$T/port" ]] || harness "the fixture TLS server did not start: $(head -c 300 "$T/srv.log")"
printf '#!/bin/sh\nexec %s "$@" --connect-to uptime.betterstack.com:443:127.0.0.1:%s --cacert %s\n' "$(type -P curl)" "$(cat "$T/port")" "$T/crt" > "$WORK/hbreal/curl"
mkdir -p "$WORK/hbnoca"; sed 's| --cacert .*||' "$WORK/hbreal/curl" > "$WORK/hbnoca/curl"
chmod +x "$WORK/hbreal/curl" "$WORK/hbnoca/curl"
BEAT_PATH="${BEAT_URL#https://uptime.betterstack.com}"
real_row() { # <label> <mode> <want-rc> <stamp> <uptime> <want-seen> [curl dir]
  local rc=0
  echo "$2" > "$T/mode"; : > "$T/seen"; printf '%s\n' "$4" > "$WORK/hb/stamp"; printf '%s 1.0\n' "$5" > "$WORK/hb/uptime"
  env -i PATH=/usr/bin:/bin BASTION_HEARTBEAT_TEST=1 BASTION_HEARTBEAT_BIN_DIR="${7:-$WORK/hbreal}" BASTION_HEARTBEAT_ENV="$WORK/hb/env" BASTION_EGRESS_STAMP="$WORK/hb/stamp" \
    BASTION_HEARTBEAT_UPTIME="$WORK/hb/uptime" BASTION_SSH_ARMED="$WORK/hb/armed-never" bash "$BEAT_SH" > "$WORK/hb/out" 2>&1 || rc=$?
  cases=$((cases + 1))
  if [[ "$rc" -eq "$3" && "$(cat "$T/seen")" == "$6" ]] && ! grep -q Fixture_Token "$WORK/hb/out"; then pass "heartbeat (real curl): $1"
  else fail "heartbeat (real curl): $1 (want rc=$3, got $rc; seen='$(cat "$T/seen")')" "$(cat "$WORK/hb/out")"; fi
}
real_row "200 is one GET of the beat path" 200 0 10 20.00 "GET $BEAT_PATH "
real_row "a stale stamp is one POST of /fail with the reason body" 200 0 10 3000.00 "POST $BEAT_PATH/fail reason=egress_refresh_stale age_s=2990"
real_row "a 302 is not followed and exits 103" 302 103 10 20.00 "GET $BEAT_PATH "
real_row "404 exits 104" 404 104 10 20.00 "GET $BEAT_PATH "
real_row "429 exits 104" 429 104 10 20.00 "GET $BEAT_PATH "
real_row "a stalled server exits with curl's timeout (28)" stall 28 10 20.00 "GET $BEAT_PATH "
real_row "an untrusted certificate exits with curl's 60 and sends nothing" 200 60 10 20.00 "" "$WORK/hbnoca"
kill "$HB_SRV" 2>/dev/null

# ── EMITTER: the ready verdict is a live call after every check stage ──────────────────────
echo "EMITTER"
check "emitter: the real render sends fresh_boot_ready after its last check" PASS python3 "$LINT" emitter "$WORK/real.raw"
READY_EMIT='    _emit "soleur-cloud-init boot stage" fresh_boot_ready info
'
mutate "$TPL" "$WORK/em1.yml" "$READY_EMIT" '    # _emit "soleur-cloud-init boot stage" fresh_boot_ready info (word kept in a comment)
' > /dev/null && render "$WORK/em1.yml" "$EGRESS_SH" "$WORK/em1.raw"
EXPECT="0 live fresh_boot_ready" check "emitter: the ready call deleted, the word left in a comment" RED python3 "$LINT" emitter "$WORK/em1.raw"
mutate "$TPL" "$WORK/em2.yml" "    STAGE=ssh_listen
" "$READY_EMIT    STAGE=ssh_listen
" > /dev/null
SOCK_DETAIL='%{ if !bastion_tunnel_connector ~}
    # (#12867 PR B) The ready event records both units'\'' state as the first bootcmd saw it (first-boot window residual).
%{ endif ~}
    printf '\''ssh_at_first_bootcmd=%s'\'' "$(head -c 96 /var/lib/soleur/ssh-at-first-bootcmd 2>/dev/null | tr -cd '\''a-z/= -'\'')" > $D
'
mutate "$WORK/em2.yml" "$WORK/em2b.yml" "    _emit \"soleur-cloud-init boot stage\" cloud_init_complete info
$SOCK_DETAIL$READY_EMIT" '    _emit "soleur-cloud-init boot stage" cloud_init_complete info
' > /dev/null && render "$WORK/em2b.yml" "$EGRESS_SH" "$WORK/em2.raw"
EXPECT="before the last STAGE=" check "emitter: the ready call moved above the ssh_listen check" RED python3 "$LINT" emitter "$WORK/em2.raw"

# ── EGRESS-WHY: both egress_load failure sites capture the reason (FAULT-B, #12941) ─────────────
echo "EGRESS-WHY"
EW_RED=()
check "egress-why: the real render calls _egress_why at both sites and reads the journal nowhere else" PASS python3 "$LINT" egresswhy "$WORK/real.raw"
ew_row() { # <label> <from> <to> <expected-message>
  local n=$((cases + 1))
  if ! mutate "$TPL" "$WORK/ew$n.yml" "$2" "$3" >/dev/null; then cases=$((cases + 1)); fail "egress-why: $1 (mutation did not land)"; return; fi
  render "$WORK/ew$n.yml" "$EGRESS_SH" "$WORK/ew$n.raw"
  EW_RED+=("$WORK/ew$n.raw")
  EXPECT="$4" check "egress-why: $1" RED python3 "$LINT" egresswhy "$WORK/ew$n.raw"
}
EW_START='    systemctl start bastion-egress.service || { _egress_why; exit 1; }
'
ew_row "the bastion-egress start site reverted to the old journal tail" "$EW_START" "    systemctl start bastion-egress.service || { journalctl -u bastion-egress.service -n 5 --no-pager -o cat 2>/dev/null | tr '\\n' ' ' | tail -c 180 > \$D; exit 1; }
" "0 copies of 'systemctl start bastion-egress.service"
ew_row "the nftables.service enable site loses its capture" '    systemctl enable --now nftables.service || { _egress_why; exit 1; }
' '    systemctl enable --now nftables.service
' "0 copies of 'systemctl enable --now nftables.service"
ew_row "a journal read added outside _egress_why" "$EW_START" "$EW_START    journalctl -b -n 5 --no-pager >/dev/null 2>&1 || :
" "journalctl outside _egress_why"
# (#13157, B14) The first marker post's failure arm is the one other journal reader, and only bounded.
ew_row "the first-post arm's emitter read loses its timeout 10" '_km_l=$(timeout 10 journalctl' '_km_l=$(journalctl' "an unbounded journalctl in a first-post arm"
ew_row "the jump-log first-run arm's read loses its timeout 10" '_jl_l=$(timeout 10 journalctl' '_jl_l=$(journalctl' "an unbounded journalctl in a first-post arm"
# A dead copy of a site must not satisfy the pin: the live site loses its capture, an exact copy sits
# where it never runs on the failure path (CTO Q29 review, decoy shapes D03/D04).
ew_row "the start site loses its capture; an exact copy sits in an unused function" "$EW_START" "    systemctl start bastion-egress.service || exit 1
    _never() {
$EW_START    }
" "0 top-level copies of 'systemctl start bastion-egress.service"
ew_row "the start site loses its capture; an exact copy sits in an if false branch" "$EW_START" "    systemctl start bastion-egress.service || exit 1
    if false; then
$EW_START    fi
" "0 top-level copies of 'systemctl start bastion-egress.service"
# CTO Q29: each of _egress_why's six reads is bounded; dropping `timeout 10 ` from any one is RED.
# (the --sync anchor carries the function's opening line: the first-post arm also syncs, #13157)
ew_row "the journalctl --sync loses its timeout 10" '_egress_why() {
      timeout 10 journalctl --sync' '_egress_why() {
      journalctl --sync' "does not begin with \`timeout 10 \`"
for _ew in 'W=$(timeout 10 journalctl -b -u|W=$(journalctl -b -u|the reason read' \
           '_ew_n=$(timeout 10 systemctl|_ew_n=$(systemctl|the nftables Result read' \
           '_ew_e=$(timeout 10 systemctl|_ew_e=$(systemctl|the egress Result read' \
           '_ew_s=$(timeout 10 systemctl|_ew_s=$(systemctl|the ExecMainStatus read' \
           '_ew_l=$(timeout 10 journalctl|_ew_l=$(journalctl|the unit last-line read'; do
  IFS='|' read -r _ew_f _ew_t _ew_w <<<"$_ew"
  ew_row "$_ew_w loses its timeout 10" "$_ew_f" "$_ew_t" "does not begin with \`timeout 10 \`"
done
h1="$(passes=0; fails=0; for r in "${EW_RED[@]}"; do check x RED true "$r" >/dev/null; done; printf '%s %s' "$passes" "$fails")"
cases=$((cases + 1))
if [[ "${#EW_RED[@]}" -eq 13 && "$h1" == "0 13" ]]; then pass "egress-why H1: all 13 RED rows fail against a lint replaced by true"; else fail "egress-why H1: rows=${#EW_RED[@]} neutered=$h1"; fi

# ── HOSTKEY (Guard 4) ───────────────────────────────────────────────────────────────────────
echo "HOSTKEY"
HK_RED=()
check "hostkey: the render carries exactly the fixture key" PASS python3 "$LINT" hostkey "$WORK/real.raw" "$WORK/k/key.pub" "$WORK/k/key"
hostkey_row() { # <label> <want> <raw> [expected-pub] [expected-priv]
  [[ "$2" == RED ]] && HK_RED+=("$3")
  check "hostkey: $1" "$2" python3 "$LINT" hostkey "$3" "${4:-$WORK/k/key.pub}" "${5:-$WORK/k/key}"
}
render "$TPL" "$EGRESS_SH" "$WORK/hk1.raw" "$WORK/k/other" "$WORK/k/other.pub"
hostkey_row "1: the render carries a different ed25519 key" RED "$WORK/hk1.raw"
mutate "$TPL" "$WORK/hk2.yml" 'ssh_keys:
  ed25519_private: |
    ${indent(4, host_ssh_ed25519_private_key)}
  ed25519_public: ${host_ssh_ed25519_public_key}' '# keys: ${host_ssh_ed25519_public_key} ${md5(host_ssh_ed25519_private_key)}' > /dev/null
render "$WORK/hk2.yml" "$EGRESS_SH" "$WORK/hk2.raw"
hostkey_row "2: the ssh_keys block is absent" RED "$WORK/hk2.raw"
mutate "$TPL" "$WORK/hk3.yml" '  ed25519_public: ${host_ssh_ed25519_public_key}' '  ed25519_public: ${host_ssh_ed25519_public_key}
  rsa_private: |
    not-a-key' > /dev/null
render "$WORK/hk3.yml" "$EGRESS_SH" "$WORK/hk3.raw"
hostkey_row "3: an rsa_private entry after the compliant ed25519 entry" RED "$WORK/hk3.raw"
mutate "$TPL" "$WORK/hk4.yml" 'ssh_deletekeys: true' 'ssh_deletekeys: false' > /dev/null
render "$WORK/hk4.yml" "$EGRESS_SH" "$WORK/hk4.raw"
hostkey_row "4: ssh_deletekeys: false" RED "$WORK/hk4.raw"
mutate "$TPL" "$WORK/hk6.yml" 'ssh_deletekeys: true' 'ssh_deletekeys: true
ssh_genkeytypes: [ed25519]' > /dev/null
render "$WORK/hk6.yml" "$EGRESS_SH" "$WORK/hk6.raw"
EXPECT="ssh_genkeytypes is set" hostkey_row "5: ssh_genkeytypes is set (sshd could mint its own keys)" RED "$WORK/hk6.raw"
mutate "$TPL" "$WORK/hk5.yml" '  ed25519_public: ${host_ssh_ed25519_public_key}' '  ed25519_public: "${host_ssh_ed25519_public_key}"' > /dev/null
render "$WORK/hk5.yml" "$EGRESS_SH" "$WORK/hk5.raw"
hostkey_row "H2: the same key with different YAML quoting" PASS "$WORK/hk5.raw"
# H1: a comparison that reads its expected key from the render itself certifies row 1's wrong key.
python3 - "$WORK/hk1.raw" "$WORK" <<'PY' || harness "could not read the row-1 render"
import sys, yaml
L = open(sys.argv[1]).read().splitlines()[1:-1]
k = yaml.safe_load("\n".join(L))["ssh_keys"]
open(sys.argv[2] + "/self.pub", "w").write(k["ed25519_public"])
open(sys.argv[2] + "/self.priv", "w").write(k["ed25519_private"])
PY
cases=$((cases + 1))
if python3 "$LINT" hostkey "$WORK/hk1.raw" "$WORK/self.pub" "$WORK/self.priv" >/dev/null 2>&1 \
   && ! python3 "$LINT" hostkey "$WORK/hk1.raw" "$WORK/k/key.pub" "$WORK/k/key" >/dev/null 2>&1; then
  pass "hostkey H1: a self-anchored comparison passes row 1's wrong key; the resource anchor refuses it"
else fail "hostkey H1: the anchor does not discriminate"; fi
h1="$(passes=0; fails=0; for r in "${HK_RED[@]}"; do check x RED true "$r" >/dev/null; done; printf '%s %s' "$passes" "$fails")"
cases=$((cases + 1))
if [[ "${#HK_RED[@]}" -eq 5 && "$h1" == "0 5" ]]; then pass "hostkey H1: all 5 RED rows fail against a lint replaced by true"; else fail "hostkey H1: rows=${#HK_RED[@]} neutered=$h1"; fi

# (B14) The first-post failure arm's two journal reads, scoped to that arm of the comment-stripped template: a sync,
# then the emitter's last `bastion-kernel-marker: ` line (80 B) and the egress's last SKIP line (60 B), appended to
# $D before the warning, each fail-open (`|| ...`), so the warning names the cause and never becomes fatal.
km_reads() { python3 - "$1" > "$WORK/kmreads.out" 2>&1 <<'PY2'
import sys
src = "\n".join(l for l in open(sys.argv[1]).read().splitlines() if not l.lstrip().startswith("#"))
a = src.index("timeout 90 systemctl start bastion-kernel-marker.service || {")
b = src.index('_emit "soleur-cloud-init boot stage" kernel_marker_first_post warning', a)
arm = [l.strip() for l in src[a:b].splitlines()[1:]]
want = [
  "timeout 10 systemctl show -p Result -p ExecMainStatus bastion-kernel-marker.service 2>&1 | tr '\\n' ' ' > $D || :",
  "timeout 10 journalctl --sync 2>/dev/null || :",
  "_km_l=$(timeout 10 journalctl -b _SYSTEMD_UNIT=bastion-kernel-marker.service --no-pager -o cat 2>/dev/null | grep -E '^bastion-kernel-marker: ' | tail -1 | tr -d '\\n' | head -c 80) || _km_l=unread",
  "_km_s=$(timeout 10 journalctl -b _SYSTEMD_UNIT=bastion-egress.service --no-pager -o cat 2>/dev/null | grep -E '^\\[bastion-egress\\] SKIP: ' | tail -1 | tr -d '\\n' | head -c 60) || _km_s=unread",
  "printf ' last=%s skip=%s' \"$_km_l\" \"$_km_s\" >> $D || :",
  "",
]
assert arm == want, "the first-post arm reads %r" % arm
PY2
}
cases=$((cases + 1))
if km_reads "$TPL"; then pass "boot: the first-post warning carries the emitter's last error line and the egress SKIP line (fail-open)"
else fail "boot: the first-post journal reads" "$(cat "$WORK/kmreads.out")"; fi
km_reads_mut() { # <label> <from> <to>
  cases=$((cases + 1))
  if ! mutate "$TPL" "$WORK/kmreads.yml" "$2" "$3" > "$WORK/m.out"; then fail "boot mutant: $1 (did not land)" "$(cat "$WORK/m.out")"; return; fi
  if km_reads "$WORK/kmreads.yml"; then fail "boot mutant: $1 is NOT caught"; else pass "boot mutant: $1 is caught"; fi
}
km_reads_mut "the emitter read loses its fail-open" ' || _km_l=unread' ''
km_reads_mut "the SKIP read is uncapped" "| head -c 60) || _km_s=unread" ") || _km_s=unread"
km_reads_mut "the reads never reach \$D" "printf ' last=%s skip=%s' \"\$_km_l\" \"\$_km_s\" >> \$D || :" ": no detail"

# ── SSHD (#12867 PR B, Guards 1, 3, 4): sshd starts only through the gate; the jump account's reach ─────
echo "SSHD"
check "sshd: the real render passes" PASS python3 "$LINT" sshd "$WORK/real.raw" "$TF"
SS_RED=()
sshd_row() { # <label> <from> <to> <expected-message> [second-from second-to]
  local n t; n=$((cases + 1)); t="$WORK/ss$n.yml"
  if ! mutate "$TPL" "$t" "$2" "$3" > "$WORK/ss$n.out" || { [[ -n "${5:-}" ]] && ! mutate "$t" "$t" "$5" "$6" >> "$WORK/ss$n.out"; }; then
    cases=$((cases + 1)); fail "sshd: $1 (mutation did not land)" "$(cat "$WORK/ss$n.out")"; return; fi
  render "$t" "$EGRESS_SH" "$WORK/ss$n.raw"
  SS_RED+=("$WORK/ss$n.raw")
  EXPECT="$4" check "sshd: $1" RED python3 "$LINT" sshd "$WORK/ss$n.raw" "$TF"
}
BOOT_SVC='  - test -e /var/lib/soleur/ssh-armed || systemctl mask --now ssh.service >/dev/null 2>&1 || true
'
sshd_row "G3-1: the bootcmd ssh.service mask removed" "$BOOT_SVC" '' "not masked in bootcmd while the armed marker is absent"
sshd_row "G3-1b: ssh.service masked on every boot (a plain reboot never listens)" "$BOOT_SVC" '  - systemctl mask --now ssh.service >/dev/null 2>&1 || true
' "not masked in bootcmd while the armed marker is absent"
sshd_row "G1-8: ssh.socket no longer masked in bootcmd" '  - systemctl unmask ssh.socket >/dev/null 2>&1; systemctl disable --now ssh.socket >/dev/null 2>&1; systemctl mask --now ssh.socket >/dev/null 2>&1 || true
' '' "ssh.socket is not unmasked, disabled and masked"
# Measured 2026-12-05 in the rehearsal fixture (openssh-server 1:9.6p1-3ubuntu13.20): a mask alone leaves
# ssh.service.requires/ssh.socket, and every ssh.service start then fails 'Unit ssh.socket is masked'.
sshd_row "G1-8b: ssh.socket masked without being disabled first" '  - systemctl unmask ssh.socket >/dev/null 2>&1; systemctl disable --now ssh.socket >/dev/null 2>&1; systemctl mask --now ssh.socket >/dev/null 2>&1 || true
' '  - systemctl mask --now ssh.socket >/dev/null 2>&1 || true
' "ssh.socket is not unmasked, disabled and masked"
sshd_row "bootcmd: a start appended to the first-bootcmd record (no prefix exemption)" '/var/lib/soleur/ssh-at-first-bootcmd; } || true
' '/var/lib/soleur/ssh-at-first-bootcmd; } || true; systemctl unmask ssh.service; systemctl start ssh.service
' "bootcmd is not exactly"
sshd_row "bootcmd: the record rewritten every boot (the settle boot overwrites the first reading)" '  - test -e /var/lib/soleur/ssh-at-first-bootcmd || {' '  - false || {' "bootcmd is not exactly"
sshd_row "D3: the drop-in no longer pins ExecStart (SSHD_OPTS reaches the daemon)" '      ExecStart=/usr/sbin/sshd -D
' '' "is not exactly the gate drop-in"
sshd_row "D8: the drop-in loses RestartSec (a refusal exhausts the start limit in a second)" '      RestartSec=10s
' '' "is not exactly the gate drop-in"
sshd_row "G1-7: the drop-in loses ExecStartPre" '      ExecStartPre=/usr/local/sbin/bastion-hostkey-proof.sh gate
' '' "is not exactly the gate drop-in"
sshd_row "G1-7b: the drop-in loses the ExecReload= reset" '      ExecReload=
' '' "is not exactly the gate drop-in"
sshd_row "G3-4: Requires=nftables.service becomes Wants=" '      Requires=nftables.service
      After=nftables.service bastion-egress.service
      Wants=bastion-egress.service' '      Wants=nftables.service
      After=nftables.service bastion-egress.service
      Wants=bastion-egress.service' "is not exactly the gate drop-in"
sshd_row "G3-4c: the drop-in loses its ExecStopPost pkill" '      ExecStopPost=-/usr/bin/pkill -KILL -u soleur-jump
' '' "is not exactly the gate drop-in"
sshd_row "G3-4c: on_err loses its pkill" '      pkill -KILL -u soleur-jump >/dev/null 2>&1 || :
' '' "on_err does not open"
sshd_row "G3-3: on_err flushes before it masks" '      rm -f /var/lib/soleur/ssh-armed || :
      systemctl mask --now ssh.service ssh.socket >/dev/null 2>&1 || :
      pkill -KILL -u soleur-jump >/dev/null 2>&1 || :
' '' "on_err does not open" '      if [ "$STAGE" = egress_load ]; then nft flush ruleset 2>/dev/null || :; fi
' '      if [ "$STAGE" = egress_load ]; then nft flush ruleset 2>/dev/null || :; fi
      rm -f /var/lib/soleur/ssh-armed || :
      systemctl mask --now ssh.service ssh.socket >/dev/null 2>&1 || :
      pkill -KILL -u soleur-jump >/dev/null 2>&1 || :
'
sshd_row "G3-3b: a new on_err command without || :" '      pkill -KILL -u soleur-jump >/dev/null 2>&1 || :
' '      pkill -KILL -u soleur-jump >/dev/null 2>&1 || :
      logger soleur-on-err
' "does not end || :"
HK_STAGE="$(sed -n '/^    # (#12867 PR B) The host-key proof before anything listens/,/^    _hk=/p' "$TPL")
"
sshd_row "G1-9: the ssh_hostkey stage moved after ssh_listen" "$HK_STAGE" '' "stage order" '    _emit "soleur-cloud-init boot stage" cloud_init_complete info
' "$HK_STAGE"'    _emit "soleur-cloud-init boot stage" cloud_init_complete info
'
sshd_row "G3-6: the marker written before ssh_hostkey" '    STAGE=ssh_hostkey
' '    mkdir -p /var/lib/soleur; : > /var/lib/soleur/ssh-armed
    STAGE=ssh_hostkey
' "armed marker is not written exactly once"
sshd_row "G1: the proof call removed from ssh_hostkey" '    _hk=$(/usr/local/sbin/bastion-hostkey-proof.sh proof) ||' '    _hk=$(true) ||' "the proof is not called"
sshd_row "G1: a runcmd line starts ssh before ssh_listen" '    STAGE=heartbeat_timer
' '    systemctl start ssh.service
    STAGE=heartbeat_timer
' "starts, unmasks or enables ssh outside"
sshd_row "G4-3: PermitOpen gains a port other than 22" '        PermitOpen ${bastion_permitopen}' '        PermitOpen ${bastion_permitopen} 10.0.1.20:2222' "PermitOpen is not exactly"
sshd_row "G4-7: the key line without from=" 'from="${ssh_source_ip}",restrict' 'restrict' "is not one root:root 0644 line"
sshd_row "G4-7: the key line from another source" 'from="${ssh_source_ip}",restrict' 'from="10.0.1.12",restrict' "is not one root:root 0644 line"
sshd_row "the gate env names another source" 'SSH_SOURCE_IP=${ssh_source_ip}' 'SSH_SOURCE_IP=10.0.1.12' "the gate env file"
sshd_row "the jump account gets a shell" '    shell: /usr/sbin/nologin
' '    shell: /bin/bash
' "users:"
sshd_row "the proof script installed 0755" "      \${indent(6, bastion_hostkey_proof_sh)}
    owner: root:root
    permissions: '0700'" "      \${indent(6, bastion_hostkey_proof_sh)}
    owner: root:root
    permissions: '0755'" "is not one raw root:root 0700"
sshd_row "PermitRootLogin yes" '      PermitRootLogin no
' '      PermitRootLogin yes
' "01-hardening.conf is not the pinned text"
sshd_row "01-hardening.conf gains TrustedUserCAKeys (a second way to log in as soleur-jump)" '      PermitUserEnvironment no
' '      PermitUserEnvironment no
      TrustedUserCAKeys /etc/ssh/ssh_host_ed25519_key.pub
' "01-hardening.conf is not the pinned text"
sshd_row "runcmd runs sshd directly (no gate)" '    STAGE=ssh_listen
' '    STAGE=ssh_listen
    /usr/sbin/sshd -p 2222
' "runs sshd or writes an ssh unit outside write_files"
sshd_row "runcmd writes an ssh.service drop-in (resets the gate)" '    STAGE=ssh_listen
' '    STAGE=ssh_listen
    printf "[Service]\\nExecStartPre=\\n" > /etc/systemd/system/ssh.service.d/20-x.conf
' "runs sshd or writes an ssh unit outside write_files"
sshd_row "runcmd touches the armed marker in an early stage" '    STAGE=egress_load; D=/run/soleur-stage-detail
' '    STAGE=egress_load; D=/run/soleur-stage-detail
    touch /var/lib/soleur/ssh-armed
' "the armed marker is not written exactly once"
sshd_row "runcmd reverts ssh.service (drops the mask and the gate drop-in)" '    STAGE=egress_load; D=/run/soleur-stage-detail
' '    STAGE=egress_load; D=/run/soleur-stage-detail
    systemctl revert ssh.service
' "starts, unmasks or enables ssh outside the ssh_listen stage"
sshd_row "runcmd runs /sbin/sshd -D" '    STAGE=ssh_listen
' '    STAGE=ssh_listen
    /sbin/sshd -D &
' "runs sshd or writes an ssh unit outside write_files"
sshd_row "write_files: a drop-in under the sshd.service alias" '  - path: /etc/systemd/system/ssh.service.d/10-soleur-gate.conf
' '  - path: /etc/systemd/system/sshd.service.d/20-x.conf
    content: |
      [Service]
      ExecStartPre=
    owner: root:root
    permissions: '"'"'0644'"'"'
  - path: /etc/systemd/system/ssh.service.d/10-soleur-gate.conf
' "outside the pinned ssh paths"
sshd_row "write_files: a sibling sshd_config.d file (a second auth path)" '  - path: /etc/systemd/system/ssh.service.d/10-soleur-gate.conf
' '  - path: /etc/ssh/sshd_config.d/03-x.conf
    content: |
      AuthorizedKeysCommand /bin/true
    owner: root:root
    permissions: '"'"'0644'"'"'
  - path: /etc/systemd/system/ssh.service.d/10-soleur-gate.conf
' "outside the pinned ssh paths"
sshd_row "02-jump.conf loses ForceCommand" '        ForceCommand /usr/sbin/nologin
' '' "02-jump.conf is not the pinned text"
SS_RED_N=35
h1="$(passes=0; fails=0; for r in "${SS_RED[@]}"; do check x RED true "$r" "$TF" >/dev/null; done; printf '%s %s' "$passes" "$fails")"
cases=$((cases + 1))
if [[ "${#SS_RED[@]}" -eq "$SS_RED_N" && "$h1" == "0 $SS_RED_N" ]]; then pass "sshd H1: all $SS_RED_N RED rows fail against a lint replaced by true"; else fail "sshd H1: rows=${#SS_RED[@]} neutered=$h1"; fi
# Guard 1 anchor: the gate's pin is the Terraform key read from the render inputs.
python3 - "$WORK/real.yml" "$WORK/k/other.pub" "$WORK/pinother.yml" <<'PY2' || harness "could not build the wrong-pin render"
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
for w in doc["write_files"]:
    if w["path"] == "/etc/soleur/bastion-ssh-pin":
        w["content"] = open(sys.argv[2]).read()
open(sys.argv[3], "w").write(yaml.safe_dump(doc))
PY2
EXPECT="pin file" check "sshd: the pin file carries another key" RED python3 "$LINT" hostkey "$WORK/pinother.yml" "$WORK/k/key.pub" "$WORK/k/key"

# ── JUMP (#12867 PR B): the lock equals the values derived from variables.tf and git-data.tf ──────────
echo "JUMP"
check "jump: the committed lock equals the derived jump set and source" PASS python3 "$LINT" jump "$DIR" "$JUMP_LOCK"
JI="$WORK/jinfra"
jump_infra() { # <variables.tf from> <to>: a copy of the two derivation sources with one edit
  rm -rf "$JI"; mkdir -p "$JI"; cp "$DIR/git-data.tf" "$JI/"; cp "$DIR"/bastion-hostkey-proof.sh "$JI/"
  mutate "$DIR/variables.tf" "$JI/variables.tf" "$1" "$2"
}
WEB2_LINE="$(grep -E '^    "web-2" = \{' "$DIR/variables.tf")"
if jump_infra "$WEB2_LINE" "$WEB2_LINE
    \"web-3\" = { location = \"hel1\", private_ip = \"10.0.1.12\", lb_weight = 1 }" > "$WORK/ji.out"; then
  EXPECT="jump_targets" check "jump: a web host added without updating the lock" RED python3 "$LINT" jump "$JI" "$JUMP_LOCK"
  BASTION_LINT_INFRA="$JI" EXPECT="is not exactly" check "jump: the real render against a widened web_hosts (the egress lint derives the set)" RED python3 "$LINT" egress "$WORK/real.raw" "$TF"
  BASTION_LINT_INFRA="$JI" EXPECT="PermitOpen is not exactly" check "jump: the real render against a widened web_hosts (the sshd lint derives PermitOpen)" RED python3 "$LINT" sshd "$WORK/real.raw" "$TF"
else cases=$((cases + 1)); fail "jump: a web host added (did not land)" "$(cat "$WORK/ji.out")"; fi
# (#12867 C-a/C-b) The source is the one web-host member of var.tunnel_connector_holders: the bastion alone holds none.
if jump_infra '  default     = ["web-2", "bastion"]' '  default     = ["bastion"]' > "$WORK/ji.out"; then
  EXPECT="ssh_source_ip" check "jump: the web holder removed from tunnel_connector_holders without updating the lock" RED python3 "$LINT" jump "$JI" "$JUMP_LOCK"
  BASTION_LINT_INFRA="$JI" EXPECT="no single connector row" check "jump: zero web-host connector holders (egress)" RED python3 "$LINT" egress "$WORK/real.raw" "$TF"
else cases=$((cases + 1)); fail "jump: the web holder removed (did not land)" "$(cat "$WORK/ji.out")"; fi
if jump_infra '  default     = ["web-2", "bastion"]' '  default     = ["web-1", "bastion"]' > "$WORK/ji.out"; then
  EXPECT="ssh_source_ip" check "jump: the web holder moved to web-1 without updating the lock" RED python3 "$LINT" jump "$JI" "$JUMP_LOCK"
else cases=$((cases + 1)); fail "jump: the web holder moved (did not land)" "$(cat "$WORK/ji.out")"; fi
sed 's/^ssh_source_ip .*/ssh_source_ip 10.0.1.12/' "$JUMP_LOCK" > "$WORK/lock.bad"
EXPECT="ssh_source_ip" check "jump: a lock naming another source" RED python3 "$LINT" jump "$DIR" "$WORK/lock.bad"
# (#12867 J-b2, R11 / U7; #10582 G1b PR-C) Birth-input freeze while local.jump_holder == bastion: while the committed holder is
# bastion, bastion-jump-inputs.lock must match both the derived jump values AND the J-b2 pinned sha256 (so a PR cannot
# edit variables.tf + lock together without draining via J-c first), and the ci_ssh_public_keys/ci_ssh_pubkey locals slice in
# ci-ssh-key.tf (which feeds bastion.tf's jump_authorized_key; previously resource "tls_private_key" "ci_ssh") must match its
# pinned sha256. Inert while the committed holder is not bastion, so J-c does not touch this file.
# scripts/jump-flip-preflight.sh it_r11_lock_row pins this file's call to jump_holder_committed.
# shellcheck source=../../../scripts/lib/jump-holder.sh
source "$ROOT/scripts/lib/jump-holder.sh" || harness "jump-holder.sh did not load"
# shellcheck source=../../../tests/scripts/lib/hcl-effective-text.sh
source "$ROOT/tests/scripts/lib/hcl-effective-text.sh" || harness "hcl-effective-text.sh did not load"
R11_LOCK_SHA256="20506d46e55a7a55e8b8cfe8d6ab154f07f8845022f3ed4c526e32b938ae532a"
R11_CISSH_SHA256="3e84750ebda6bae12ba52612d00263654a4cbfc43feb0e043f956ef204af9527"
r11_lock_freeze() { # <repo-root> <infra-dir> <lock-file>
  local h lock_sha ci_block ci_sha n_keys n_pub f eff_f
  h="$(jump_holder_committed "$1")" || { echo "r11: jump_holder_committed refused"; return 1; }
  if [[ "$h" == bastion ]]; then
    python3 "$LINT" jump "$2" "$3" || { echo "r11: bastion holds jump and bastion-jump-inputs.lock drifted from derived values (merge J-c first)"; return 1; }
    lock_sha="$(sha256sum "$3" | awk '{print $1}')"
    if [[ "$lock_sha" != "$R11_LOCK_SHA256" ]]; then
      echo "r11: bastion holds jump and bastion-jump-inputs.lock hash drifted ($lock_sha != $R11_LOCK_SHA256; merge J-c first)"
      return 1
    fi
    [[ -f "$2/ci-ssh-key.tf" ]] || { echo "r11: missing $2/ci-ssh-key.tf"; return 1; }
    n_keys=0; n_pub=0
    for f in "$2"/*.tf; do
      [[ -f "$f" ]] || continue
      eff_f="$(strip_comments "$f")"
      n_keys=$((n_keys + $(grep -cE '^[[:space:]]*ci_ssh_public_keys[[:space:]]*=' <<<"$eff_f" || true)))
      n_pub=$((n_pub + $(grep -cE '^[[:space:]]*ci_ssh_pubkey[[:space:]]*=' <<<"$eff_f" || true)))
    done
    if [[ "$n_keys" -ne 1 || "$n_pub" -ne 1 ]]; then
      echo "r11: expected exactly 1 effective ci_ssh_public_keys and 1 ci_ssh_pubkey across $2/*.tf (got keys=$n_keys pub=$n_pub)"
      return 1
    fi
    ci_block="$(strip_comments "$2/ci-ssh-key.tf" | awk '/^[[:space:]]*ci_ssh_public_keys[[:space:]]*=/{f=1} f && NF{print} f && /^[[:space:]]*ci_ssh_pubkey[[:space:]]*=/{exit}')"
    [[ -n "$ci_block" ]] || { echo "r11: ci_ssh_public_keys/ci_ssh_pubkey slice missing from ci-ssh-key.tf"; return 1; }
    ci_sha="$(printf '%s\n' "$ci_block" | sha256sum | awk '{print $1}')"
    if [[ "$ci_sha" != "$R11_CISSH_SHA256" ]]; then
      echo "r11: bastion holds jump and ci_ssh_public_keys/ci_ssh_pubkey slice hash drifted ($ci_sha != $R11_CISSH_SHA256; merge J-c first)"
      return 1
    fi
  fi
}
check "jump R11: live tree satisfies birth-input freeze under committed holder" PASS r11_lock_freeze "$ROOT" "$DIR" "$JUMP_LOCK"
R11_BASTION_ROOT="$WORK/r11-bastion"
mkdir -p "$R11_BASTION_ROOT/apps/web-platform/infra"
printf 'locals {\n  jump_holder = "bastion"\n}\n' > "$R11_BASTION_ROOT/apps/web-platform/infra/tunnel.tf"
EXPECT="r11: bastion holds jump" check "jump R11: committed holder bastion + drifted lock fails RED" RED r11_lock_freeze "$R11_BASTION_ROOT" "$DIR" "$WORK/lock.bad"
# Co-updated variables.tf + lock (passes bastion-lint jump, but lock sha256 differs from pinned J-b2 hash) must still RED under bastion.
R11_COUP="$WORK/r11-coup"
mkdir -p "$R11_COUP"
cp "$DIR/git-data.tf" "$R11_COUP/git-data.tf"
cp "$DIR/bastion-hostkey-proof.sh" "$R11_COUP/bastion-hostkey-proof.sh"
cp "$DIR/ci-ssh-key.tf" "$R11_COUP/ci-ssh-key.tf"
mutate "$DIR/variables.tf" "$R11_COUP/variables.tf" "$WEB2_LINE" "$WEB2_LINE
    \"web-3\" = { location = \"hel1\", private_ip = \"10.0.1.12\", lb_weight = 1 }" > "$WORK/r11-coup.out" \
  && sed 's/^jump_targets \(.*\) 10\.0\.1\.20$/jump_targets \1 10.0.1.12 10.0.1.20/' "$JUMP_LOCK" > "$WORK/lock.coup"
EXPECT="bastion-jump-inputs.lock hash drifted" check "jump R11: co-updated variables+lock under bastion fails RED (pinned lock hash)" RED r11_lock_freeze "$R11_BASTION_ROOT" "$R11_COUP" "$WORK/lock.coup"
# Mutated ci_ssh_public_keys/ci_ssh_pubkey slice in ci-ssh-key.tf must RED under bastion.
R11_CIKEY="$WORK/r11-cikey"
mkdir -p "$R11_CIKEY"
cp "$DIR/variables.tf" "$R11_CIKEY/variables.tf"
cp "$DIR/git-data.tf" "$R11_CIKEY/git-data.tf"
cp "$DIR/bastion-hostkey-proof.sh" "$R11_CIKEY/bastion-hostkey-proof.sh"
sed 's/ssh-ed25519 /ssh-rsa /' "$DIR/ci-ssh-key.tf" > "$R11_CIKEY/ci-ssh-key.tf"
EXPECT="ci_ssh_public_keys/ci_ssh_pubkey slice hash drifted" check "jump R11: mutated ci_ssh_public_keys/ci_ssh_pubkey slice under bastion fails RED" RED r11_lock_freeze "$R11_BASTION_ROOT" "$R11_CIKEY" "$JUMP_LOCK"
# Mutated ci_ssh_pubkey index ([0] -> [1], bastion-drift flip) must RED under bastion.
R11_CIIDX="$WORK/r11-ciidx"
mkdir -p "$R11_CIIDX"
cp "$DIR/variables.tf" "$R11_CIIDX/variables.tf"
cp "$DIR/git-data.tf" "$R11_CIIDX/git-data.tf"
cp "$DIR/bastion-hostkey-proof.sh" "$R11_CIIDX/bastion-hostkey-proof.sh"
sed 's/local\.ci_ssh_public_keys\[0\]/local.ci_ssh_public_keys[1]/' "$DIR/ci-ssh-key.tf" > "$R11_CIIDX/ci-ssh-key.tf"
EXPECT="ci_ssh_public_keys/ci_ssh_pubkey slice hash drifted" check "jump R11: mutated ci_ssh_pubkey index [0]->[1] under bastion fails RED" RED r11_lock_freeze "$R11_BASTION_ROOT" "$R11_CIIDX" "$JUMP_LOCK"
# Comment-wrapped original slice + replacement declaration below must RED under bastion (kills /* ... */ decoy bypass).
R11_CICMT="$WORK/r11-cicmt"
mkdir -p "$R11_CICMT"
cp "$DIR/variables.tf" "$R11_CICMT/variables.tf"
cp "$DIR/git-data.tf" "$R11_CICMT/git-data.tf"
cp "$DIR/bastion-hostkey-proof.sh" "$R11_CICMT/bastion-hostkey-proof.sh"
python3 - "$DIR/ci-ssh-key.tf" "$R11_CICMT/ci-ssh-key.tf" <<'PY'
import sys
s = open(sys.argv[1]).read()
a = s.index("  ci_ssh_public_keys = [")
b = s.index("\n", s.index("  ci_ssh_pubkey = ")) + 1
orig = s[a:b]
repl = '  ci_ssh_public_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMutatedKey00000000000000000000000000000000"]\n  ci_ssh_pubkey = trimspace(local.ci_ssh_public_keys[0])\n'
open(sys.argv[2], "w").write(s[:a] + "/*\n" + orig + "*/\n" + repl + s[b:])
PY
EXPECT="ci_ssh_public_keys/ci_ssh_pubkey slice hash drifted" check "jump R11: /* ... */ wrapped original slice + redeclared keys under bastion fails RED" RED r11_lock_freeze "$R11_BASTION_ROOT" "$R11_CICMT" "$JUMP_LOCK"
R11_WEB_ROOT="$WORK/r11-web"
mkdir -p "$R11_WEB_ROOT/apps/web-platform/infra"
printf 'locals {\n  jump_holder = "web-3"\n}\n' > "$R11_WEB_ROOT/apps/web-platform/infra/tunnel.tf"
check "jump R11: non-bastion committed holder leaves lock freeze inert on drifted lock" PASS r11_lock_freeze "$R11_WEB_ROOT" "$DIR" "$WORK/lock.bad"
check "jump R11: non-bastion committed holder leaves ci_ssh freeze inert on mutated ci-ssh-key.tf" PASS r11_lock_freeze "$R11_WEB_ROOT" "$R11_CIKEY" "$JUMP_LOCK"
R11_BAD_ROOT="$WORK/r11-bad"
mkdir -p "$R11_BAD_ROOT/apps/web-platform/infra"
printf 'locals {\n}\n' > "$R11_BAD_ROOT/apps/web-platform/infra/tunnel.tf"
EXPECT="r11: jump_holder_committed refused" check "jump R11: unreadable committed holder refuses RED" RED r11_lock_freeze "$R11_BAD_ROOT" "$DIR" "$JUMP_LOCK"

# ── CONNECTOR (#12867 C-a, plan Guards 1 and 3) ─────────────────────────────────────────────
echo "CONNECTOR"
# strip_blocks <template> <out>: the template with every column-0 connector block removed and, of each prose
# block (CTO Q1), only its two directive lines deleted (its comment lines stay); prints "<blocks stripped>
# <blocks present>" for the connector blocks. STRIP_RX replaces the block pattern (Guard 1 row 5's mutant).
strip_blocks() {
  python3 - "$1" "$2" "${STRIP_RX:-}" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
rx = sys.argv[3] or r"^%\{ if bastion_tunnel_connector ~\}\n.*?^%\{ endif ~\}\n"
present = len(re.findall(r"^%\{ if bastion_tunnel_connector ~\}$", t, re.M))
out, n = re.subn(rx, "", t, flags=re.M | re.S)
out = re.sub(r"^%\{ if !bastion_tunnel_connector ~\}\n((?:[ \t]*#.*\n)+?)%\{ endif ~\}\n", r"\1", out, flags=re.M)
open(sys.argv[2], "w").write(out)
print(n, present)
PY
}
# The connector's artifacts: none may reach the off render (a connector line moved out of a block or put in a raw
# script renders while off, though the stripped template carries it too).
CONN_ART='cloudflared|bastion-connector|TUNNEL_TOKEN|TUNNEL_POST_QUANTUM|dport 7844|connector_id|bastion_tunnel|webhook-tls-ca'
# off_ok <template> <egress-script>: the off render equals the stripped template's render (same inputs) and names
# no connector artifact.
off_ok() {
  local n="$WORK/g1.$((cases + 1))"
  strip_blocks "$1" "$n.strip.yml" > /dev/null || { echo "strip failed"; return 2; }
  render "$1" "$2" "$n.off.raw"; render "$n.strip.yml" "$2" "$n.strip.raw"
  cmp -s "$n.off.raw" "$n.strip.raw" || { echo "off render differs from the stripped template's render: $(diff "$n.strip.raw" "$n.off.raw" | head -4 | tr '\n' ' ')"; return 1; }
  ! grep -nE "$CONN_ART" "$n.off.raw" > "$n.art" || { echo "off render names a connector artifact: $(head -2 "$n.art" | tr '\n' ' ')"; return 1; }
  CONN_ART="$CONN_ART" python3 - "$n.off.raw" <<'PY' || return 1
import base64, os, re, sys, yaml
L = open(sys.argv[1]).read().splitlines()
body = "\n".join(L[1:-1] if L and L[0].startswith("<<") else L)
doc = yaml.safe_load(body)
rx = re.compile(r"CF_BOOTSTRAP_HOST|soleur_egress_cf_bootstrap|api\.cftunnel\.com", re.I)
conn_rx = re.compile(os.environ["CONN_ART"])
# 1) Raw text scan (including YAML comments) outside the /usr/local/sbin/bastion-egress.sh content block.
raw_lines = body.splitlines()
in_egress = False
for i, ln in enumerate(raw_lines):
    if ln.strip() == "- path: /usr/local/sbin/bastion-egress.sh":
        in_egress = True
        continue
    if in_egress and re.match(r"^\s{4}(?:owner|permissions|encoding|defer):|^\s{2}- path: |^[a-zA-Z_]", ln):
        in_egress = False
    if not in_egress and rx.search(ln):
        sys.exit("off render leaks cf-bootstrap in raw text line %d: %s" % (i + 1, ln.strip()))
# 2) Decoded recursive YAML walk (catches encoding: b64 write_files for both cf-bootstrap and CONN_ART, plus non-write_files keys).
def walk(obj, loc):
    if isinstance(obj, dict):
        if obj.get("path") == "/usr/local/sbin/bastion-egress.sh":
            for k, v in obj.items():
                if k != "content":
                    walk(v, f"{loc}.{k}")
            return
        if obj.get("encoding") in ("b64", "base64") and isinstance(obj.get("content"), str):
            try:
                dec = base64.b64decode(obj["content"]).decode("utf-8", "replace")
            except Exception:
                dec = obj["content"]
            if rx.search(dec):
                sys.exit("off render leaks cf-bootstrap in b64 %s" % obj.get("path", loc))
            if conn_rx.search(dec):
                sys.exit("off render leaks connector artifact in b64 %s" % obj.get("path", loc))
        for k, v in obj.items():
            walk(v, f"{loc}.{k}")
    elif isinstance(obj, list):
        for idx, item in enumerate(obj):
            walk(item, f"{loc}[{idx}]")
    elif rx.search(str(obj)):
        sys.exit("off render leaks cf-bootstrap in %s" % loc)
walk(doc, "doc")
PY
}
# blocks_ok <template>: the strip removed as many blocks as the template carries, and it carries some.
blocks_ok() { local c; c="$(strip_blocks "$1" "$WORK/g1.floor.yml")" || return 2; read -r s p <<<"$c"; [[ "$s" -eq "$p" && "$p" -ge 1 ]] || { echo "blocks stripped $s != blocks present $p (or none present)"; return 1; }; }
check "guard 1: the connector-off render equals the template with its connector blocks stripped" PASS off_ok "$TPL" "$EGRESS_SH"
check "guard 1: blocks stripped == blocks present (>= 1)" PASS blocks_ok "$TPL"
G1_NFT='%{ if bastion_tunnel_connector ~}
      add rule inet soleur_bastion output meta skuid cloudflared ip daddr { 198.41.192.0/24, 198.41.200.0/24 } tcp dport 7844 accept comment "soleur-egress: soleur-cloudflared.service"
'
G1_NFT_OUT='      add rule inet soleur_bastion output meta skuid cloudflared ip daddr { 198.41.192.0/24, 198.41.200.0/24 } tcp dport 7844 accept comment "soleur-egress: soleur-cloudflared.service"
%{ if bastion_tunnel_connector ~}
'
if mutate "$TPL" "$WORK/g1m1.yml" "$G1_NFT" "$G1_NFT_OUT" > "$WORK/g1m.out"; then EXPECT="connector artifact" check "guard 1 mutant 1: a connector nft row moved outside its block" RED off_ok "$WORK/g1m1.yml" "$EGRESS_SH"
else cases=$((cases + 1)); fail "guard 1 mutant 1 (did not land)" "$(cat "$WORK/g1m.out")"; fi
if mutate "$EGRESS_SH" "$WORK/g1m2.sh" 'add rule inet soleur_bastion output ip daddr @soleur_egress_beat' 'add rule inet soleur_bastion output meta skuid cloudflared ip daddr { 198.41.192.0/24 } tcp dport 7844 accept
add rule inet soleur_bastion output ip daddr @soleur_egress_beat' > "$WORK/g1m.out"; then EXPECT="connector artifact" check "guard 1 mutant 2a: a connector line in an existing raw script (bastion-egress.sh)" RED off_ok "$TPL" "$WORK/g1m2.sh"
else cases=$((cases + 1)); fail "guard 1 mutant 2a (did not land)" "$(cat "$WORK/g1m.out")"; fi
if mutate "$TPL" "$WORK/g1m_cfenv.yml" '      BASTION_LOGS_INGEST_HOST=${bastion_betterstack_ingest_host}
%{ if bastion_tunnel_connector ~}
      CF_BOOTSTRAP_HOST=api.cftunnel.com
%{ endif ~}' '      BASTION_LOGS_INGEST_HOST=${bastion_betterstack_ingest_host}
      CF_BOOTSTRAP_HOST=api.cftunnel.com' > "$WORK/g1m.out"; then EXPECT="leaks cf-bootstrap" check "guard 1 mutant: CF_BOOTSTRAP_HOST moved outside connector block" RED off_ok "$WORK/g1m_cfenv.yml" "$EGRESS_SH"
else cases=$((cases + 1)); fail "guard 1 mutant: CF_BOOTSTRAP_HOST outside connector block (did not land)" "$(cat "$WORK/g1m.out")"; fi
if mutate "$TPL" "$WORK/g1m_cfset.yml" '      add set inet soleur_bastion soleur_egress_cf_bootstrap { type ipv4_addr; }
      add rule inet soleur_bastion output meta skuid cloudflared ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"
%{ endif ~}' '      add rule inet soleur_bastion output meta skuid cloudflared ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"
%{ endif ~}
      add set inet soleur_bastion soleur_egress_cf_bootstrap { type ipv4_addr; }' > "$WORK/g1m.out"; then EXPECT="leaks cf-bootstrap" check "guard 1 mutant: soleur_egress_cf_bootstrap set moved outside connector block" RED off_ok "$WORK/g1m_cfset.yml" "$EGRESS_SH"
else cases=$((cases + 1)); fail "guard 1 mutant: soleur_egress_cf_bootstrap set outside connector block (did not land)" "$(cat "$WORK/g1m.out")"; fi
if mutate "$TPL" "$WORK/g1m_cfrule.yml" '      add rule inet soleur_bastion output meta skuid cloudflared ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"
%{ endif ~}' '%{ endif ~}
      add rule inet soleur_bastion output meta skuid cloudflared ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"' > "$WORK/g1m.out"; then EXPECT="connector artifact" check "guard 1 mutant: cf-bootstrap rule moved outside connector block" RED off_ok "$WORK/g1m_cfrule.yml" "$EGRESS_SH"
else cases=$((cases + 1)); fail "guard 1 mutant: cf-bootstrap rule outside connector block (did not land)" "$(cat "$WORK/g1m.out")"; fi
if mutate "$TPL" "$WORK/g1m_cfcase.yml" '    STAGE=ssh_listen' '    getent ahostsv4 API.CFTUNNEL.COM >/dev/null 2>&1 || :
    STAGE=ssh_listen' > "$WORK/g1m.out"; then EXPECT="leaks cf-bootstrap" check "guard 1 mutant: case-folded API.CFTUNNEL.COM in connector-off runcmd" RED off_ok "$WORK/g1m_cfcase.yml" "$EGRESS_SH"
else cases=$((cases + 1)); fail "guard 1 mutant: case-folded API.CFTUNNEL.COM (did not land)" "$(cat "$WORK/g1m.out")"; fi
if mutate "$TPL" "$WORK/g1m_cfcmt.yml" '    # (#12867 PR B) Arm, then bring sshd up through its gate' '    # note: CF_BOOTSTRAP_HOST=api.cftunnel.com
    # (#12867 PR B) Arm, then bring sshd up through its gate' > "$WORK/g1m.out"; then EXPECT="leaks cf-bootstrap" check "guard 1 mutant: YAML comment leaking CF_BOOTSTRAP_HOST in connector-off" RED off_ok "$WORK/g1m_cfcmt.yml" "$EGRESS_SH"
else cases=$((cases + 1)); fail "guard 1 mutant: YAML comment leaking CF_BOOTSTRAP_HOST (did not land)" "$(cat "$WORK/g1m.out")"; fi
STRIP_RX='^%\{ if never ~\}\n.*?^%\{ endif ~\}\n' EXPECT="blocks stripped 0" check "guard 1 mutant 5: the strip removes zero blocks while the template carries some" RED blocks_ok "$TPL"
# Exactly one templatefile() in the module renders bastion-cloud-init.yml, and it is the local user_data reads.
tf_sweep() { python3 - "$DIR" <<'PY'
import glob, os, re, sys
hits = []
for f in sorted(glob.glob(os.path.join(sys.argv[1], "*.tf"))):
    src = "\n".join(l for l in open(f).read().splitlines() if not l.lstrip().startswith("#"))
    hits += [(os.path.basename(f), m) for m in re.findall(r"(\w+)\s*=\s*templatefile\(\"\$\{path\.module\}/bastion-cloud-init\.yml\"", src)]
    hits += [(os.path.basename(f), "?") for _ in re.findall(r"templatefile\([^)]*bastion-cloud-init", src) if not re.search(r"\w+\s*=\s*templatefile\(\"\$\{path\.module\}/bastion-cloud-init\.yml\"", src)]
if hits != [("bastion.tf", "bastion_user_data_plain")]:
    sys.exit("templatefile(bastion-cloud-init.yml) sites: %r (want exactly bastion.tf's bastion_user_data_plain)" % hits)
PY
}
check "guard 1: exactly one templatefile feeds hcloud_server.bastion.user_data" PASS tf_sweep
# (F15) Holder-free: the bastion_connector_origins assignment never names the jump holder.
holder_free() { python3 - "$1" <<'PY'
import re, sys
src = "\n".join(re.sub(r"\s+#.*$", "", l) for l in open(sys.argv[1]).read().splitlines() if not l.lstrip().startswith("#"))
m = re.findall(r"^\s*bastion_connector_origins\s*=\s*(sort\(concat\(.*?\n\s*\)\))", src, re.M | re.S)
if len(m) != 1: sys.exit("bastion_connector_origins: %d assignments" % len(m))
if "jump_holder" in m[0]: sys.exit("bastion_connector_origins names jump_holder: %s" % " ".join(m[0].split()))
PY
}
check "connector: bastion_connector_origins in bastion.tf names no jump_holder (F15)" PASS holder_free "$TF"
if mutate "$TF" "$WORK/hf.tf" '[for k, ip in local.jump_role_private_ips : "${ip}:22" if k == "web-1"]' '["${local.jump_holder_private_ip}:22"]' > "$WORK/hf.out"; then
  EXPECT="names jump_holder" check "connector mutant: the ssh. origin row derived from local.jump_holder_private_ip" RED holder_free "$WORK/hf.tf"
else cases=$((cases + 1)); fail "connector mutant: holder-derived ssh. origin (did not land)" "$(cat "$WORK/hf.out")"; fi

# The connector-on render: the egress and sshd lints pass on it, the token rides only its b64 env file.
CONN=true render "$TPL" "$EGRESS_SH" "$WORK/on.raw"
check "connector on: the egress lint passes (origin rows == the lock, 7844 rows exact)" PASS python3 "$LINT" egress "$WORK/on.raw" "$TF" "$ORIGINS_LOCK"
check "connector on: the sshd lint passes (CONNECTOR_STAGE_ORDER, the loopback from= line)" PASS python3 "$LINT" sshd "$WORK/on.raw" "$TF"
check "connector on: the emitter lint passes" PASS python3 "$LINT" emitter "$WORK/on.raw"
check "connector on: the egresswhy lint passes (including tunnel_connector_start bounded SKIP-CF read)" PASS python3 "$LINT" egresswhy "$WORK/on.raw"
# (#14823) Pin the tunnel_connector_start failure arm (mirroring km_reads): overwrites $D with compact unit status,
# queries both bastion-egress.service and bastion-egress-refresh.service with timeout 10 + fail-open dash syntax,
# filters strictly on SKIP-CF: (zero SKIP: crosstalk), caps at 100 B, and keeps egresswhy bounded/closed.
cf_reads() { python3 - "$1" > "$WORK/cfreads.out" 2>&1 <<'PY2'
import sys
src = "\n".join(l for l in open(sys.argv[1]).read().splitlines() if not l.lstrip().startswith("#"))
a = src.index("timeout 90 systemctl enable --now soleur-cloudflared.service bastion-connector-id.timer > $D 2>&1 || {")
b = src.index('_emit "soleur-cloud-init boot stage" tunnel_connector_start warning', a)
arm = [l.strip() for l in src[a:b].splitlines()[1:]]
want = [
  "timeout 10 systemctl show -p Result -p ExecMainStatus soleur-cloudflared.service 2>&1 | tr '\\n' ' ' > $D || :",
  "timeout 10 journalctl --sync 2>/dev/null || :",
  "_cf_j=$(timeout 10 journalctl -b -u bastion-egress.service -u bastion-egress-refresh.service --no-pager -o cat 2>/dev/null) && _cf_s=$(printf '%s\\n' \"$_cf_j\" | grep -E '^\\[bastion-egress\\] SKIP-CF: ' | tail -1 | sed 's/^\\[bastion-egress\\] SKIP-CF: //' | tr -d '\\n' | head -c 100) || _cf_s=unread",
  "[ -n \"$_cf_s\" ] || _cf_s=none",
  "printf ' skip_cf=%s' \"$_cf_s\" >> $D || :",
  "",
]
assert arm == want, "the connector-start arm reads %r" % arm
PY2
}
cases=$((cases + 1))
if cf_reads "$TPL"; then pass "connector on: tunnel_connector_start warning arm reads SKIP-CF fail-open, bounded, within \$D budget"
else fail "connector on: tunnel_connector_start SKIP-CF reads" "$(cat "$WORK/cfreads.out")"; fi
cf_reads_mut() { # <label> <from> <to>
  cases=$((cases + 1))
  if ! mutate "$TPL" "$WORK/cfreads.yml" "$2" "$3" > "$WORK/m.out"; then fail "connector on mutant: $1 (did not land)" "$(cat "$WORK/m.out")"; return; fi
  if cf_reads "$WORK/cfreads.yml"; then fail "connector on mutant: $1 is NOT caught"; else pass "connector on mutant: $1 is caught"; fi
}
cf_reads_mut "SKIP-CF read loses its fail-open" ' || _cf_s=unread' ''
cf_reads_mut "SKIP-CF read is uncapped" '| head -c 100) || _cf_s=unread' ') || _cf_s=unread'
cf_reads_mut "SKIP-CF grep regresses to SKIP: (crosstalk)" "grep -E '^\\[bastion-egress\\] SKIP-CF: '" "grep -E '^\\[bastion-egress\\] SKIP: '"
cf_reads_mut "systemctl show overwrite of \$D removed" "timeout 10 systemctl show -p Result -p ExecMainStatus soleur-cloudflared.service 2>&1 | tr '\\n' ' ' > \$D || :" ": skipped"
if mutate "$TPL" "$WORK/ew_cf1.yml" '_cf_j=$(timeout 10 journalctl' '_cf_j=$(journalctl' > "$WORK/m.out"; then
  CONN=true render "$WORK/ew_cf1.yml" "$EGRESS_SH" "$WORK/ew_cf1.raw"
  EXPECT="an unbounded journalctl in a first-post arm" check "connector on egresswhy mutant: CF_ARM journalctl loses timeout 10" RED python3 "$LINT" egresswhy "$WORK/ew_cf1.raw"
else cases=$((cases + 1)); fail "connector on egresswhy mutant: CF_ARM timeout 10 (did not land)" "$(cat "$WORK/m.out")"; fi
if mutate "$TPL" "$WORK/ew_cf2.yml" '_emit "soleur-cloud-init boot stage" tunnel_connector_start warning' '_emit "soleur-cloud-init boot stage" tunnel_connector_other warning' > "$WORK/m.out"; then
  CONN=true render "$WORK/ew_cf2.yml" "$EGRESS_SH" "$WORK/ew_cf2.raw"
  EXPECT="unclosed first-post / connector-start failure arm" check "connector on egresswhy mutant: unclosed CF_ARM fails closed" RED python3 "$LINT" egresswhy "$WORK/ew_cf2.raw"
else cases=$((cases + 1)); fail "connector on egresswhy mutant: unclosed CF_ARM (did not land)" "$(cat "$WORK/m.out")"; fi
tok_ok() { FIXTURE_TUNNEL_TOKEN="$FIXTURE_TUNNEL_TOKEN" python3 - "$1" <<'PY'
import base64, os, re, sys, yaml
raw = open(sys.argv[1]).read(); tok = os.environ["FIXTURE_TUNNEL_TOKEN"]
L = raw.splitlines(); body = "\n".join(L[1:-1] if L and L[0].startswith("<<") else L)
doc = yaml.safe_load(body)
env = [w for w in doc["write_files"] if w["path"] == "/etc/soleur/bastion-tunnel.env"]
assert len(env) == 1, "%d token files" % len(env)
w = env[0]
assert {k: w.get(k) for k in ("encoding", "owner", "permissions", "defer")} == {"encoding": "b64", "owner": "root:cloudflared", "permissions": "0640", "defer": True}, "token file is not b64, root:cloudflared 0640, defer: true: %r" % {k: w.get(k) for k in w if k != "content"}
assert base64.b64decode(w["content"]).decode() == "TUNNEL_TOKEN=%s\n" % tok, "token file content"
assert tok not in body, "the token appears in clear in the render"
assert body.count(w["content"]) == 1, "the token's base64 appears outside its file"
u = [x for x in doc["write_files"] if x["path"] == "/etc/systemd/system/soleur-cloudflared.service"]
assert len(u) == 1 and "--token" not in u[0]["content"], "the unit does not read the token from its EnvironmentFile"
for k in ("User=cloudflared", "--no-autoupdate", "--grace-period 30s", "TimeoutStopSec=45", "Restart=on-failure", "RestartSec=10", "StartLimitIntervalSec=0", "RestartSteps=5\n", "RestartMaxDelaySec=10min\n"):
    assert k in u[0]["content"], "the unit lacks %s" % k
sec = ""
svc_lines = []
unit_lines = []
install_lines = []
sections = set()
for raw_l in u[0]["content"].splitlines():
    s = raw_l.strip()
    if s.startswith("[") and s.endswith("]"):
        sec = s
        sections.add(s)
    elif sec == "[Service]":
        svc_lines.append(s)
    elif sec == "[Unit]":
        unit_lines.append(s)
    elif sec == "[Install]":
        install_lines.append(s)
assert sections == {"[Unit]", "[Service]", "[Install]"}, "soleur-cloudflared.service carries unexpected section(s): %s" % sorted(sections)
assert not any("TUNNEL_POST_QUANTUM=false" in l for l in u[0]["content"].splitlines()), "soleur-cloudflared.service overrides TUNNEL_POST_QUANTUM=false"
# (#13918 item 6a, #14931) The 21 hardened sandboxing directives + lifecycle/env pins: each key exactly once in
# [Service] with its exact value (systemd takes the last of two; original 4 stay first so Mutant 4 reports
# ProtectSystem first), and no drop-in, manager override, generator, tmpfiles or per-boot script written by the
# render. Accepted: ExecStartPost=-+ runs outside the sandbox by design.
# Sync: the 21-directive tuple below is mirrored in bastion-cloudflared-sandbox-rehearsal.test.sh Tier A5.
kv = [tuple(x.strip() for x in l.split("=", 1)) for l in svc_lines if "=" in l and l[0] not in "#;"]
unit_kv = [tuple(x.strip() for x in l.split("=", 1)) for l in unit_lines if "=" in l and l[0] not in "#;"]
install_kv = [tuple(x.strip() for x in l.split("=", 1)) for l in install_lines if "=" in l and l[0] not in "#;"]
for k, v in (
    ("NoNewPrivileges", "yes"),
    ("ProtectSystem", "strict"),
    ("ProtectHome", "yes"),
    ("PrivateTmp", "yes"),
    ("PrivateDevices", "yes"),
    ("ProtectKernelTunables", "yes"),
    ("ProtectKernelModules", "yes"),
    ("ProtectKernelLogs", "yes"),
    ("ProtectControlGroups", "yes"),
    ("ProtectClock", "yes"),
    ("RestrictNamespaces", "yes"),
    ("RestrictSUIDSGID", "yes"),
    ("RestrictRealtime", "yes"),
    ("LockPersonality", "yes"),
    ("MemoryDenyWriteExecute", "yes"),
    ("CapabilityBoundingSet", ""),
    ("SystemCallFilter", "@system-service"),
    ("SystemCallArchitectures", "native"),
    ("RestrictAddressFamilies", "AF_INET AF_UNIX AF_NETLINK"),
    ("IPAddressDeny", "169.254.169.254/32"),
    ("InaccessiblePaths", "-/etc/ssh -/var/lib/cloud -/run/cloud-init"),
    ("TimeoutStartSec", "60"),  # 60: the bound of the id sender (#12868)
    ("ExecStartPost", "-+/usr/local/sbin/bastion-connector.sh id"),
    ("EnvironmentFile", "/etc/soleur/bastion-tunnel.env"),
    ("Environment", "TUNNEL_POST_QUANTUM=true"),
):
    got = [b for a, b in kv if a == k]
    assert got == [v], "soleur-cloudflared.service [Service] %s is %s, want exactly one %s" % (k, got, v or "''")
drop = [x["path"] for x in doc["write_files"] if re.search(r"/(soleur-cloudflared\.service|soleur-\.service|service)\.d/|/systemd/system\.conf(?:\.d/|$)|/systemd/system-generators/|/tmpfiles\.d/|^/var/lib/cloud/scripts/", x["path"])]
assert not drop, "a drop-in overrides soleur-cloudflared.service: %s" % drop
# What would undo those directives while they stay in place (systemd.service(5), systemd.exec(5)): a + prefix runs
# the daemon outside the sandbox and a ! prefix as root, a second User= wins, filesystem reopeners or dynamic
# directories undo ProtectSystem=strict, legacy/companion directives bypass masks, credentials, netns, capabilities,
# devices, identity, seccomp or lifecycle hooks, a closed section/key allowlist catches any other unmodeled bypass
# (OpenFile=, StandardInput/Output/Error=file:, SetCredentialEncrypted=, Sockets=, PAMName=, PassEnvironment=,
# [Install] Alias=), a line continuation swallows the next directive, and another copy of the unit or a boot
# command edits what systemd loads.
es = [b for a, b in kv if a == "ExecStart"]
assert es == ["/usr/bin/cloudflared --no-autoupdate tunnel --metrics 127.0.0.1:20241 --grace-period 30s run"], "soleur-cloudflared.service ExecStart is %s, want exactly one /usr/bin/cloudflared line with no prefix" % es
us = [b for a, b in kv if a == "User"]
assert us == ["cloudflared"], "soleur-cloudflared.service User is %s, want exactly one cloudflared" % us
reopeners = (
    "ReadWritePaths", "ReadWriteDirectories", "BindPaths",
    "ReadOnlyPaths", "ReadOnlyDirectories", "BindReadOnlyPaths", "TemporaryFileSystem",
    "StateDirectory", "CacheDirectory", "LogsDirectory", "RuntimeDirectory", "ConfigurationDirectory",
    "RootDirectory", "RootImage", "MountImages", "ExtensionImages", "ExtensionDirectories",
)
opened = ["%s=%s" % p for p in kv if p[0] in reopeners]
assert not opened, "soleur-cloudflared.service reopens ProtectSystem=strict: %s" % opened
banned_svc = (
    "InaccessibleDirectories",
    "LoadCredential", "LoadCredentialEncrypted", "SetCredential", "SetCredentialEncrypted", "ImportCredential",
    "IPAddressAllow", "NetworkNamespacePath",
    "AmbientCapabilities", "DeviceAllow", "DevicePolicy",
    "SupplementaryGroups", "Group", "DynamicUser", "PermissionsStartOnly",
    "SystemCallErrorNumber", "UnsetEnvironment", "TimeoutSec",
    "ExecStartPre", "ExecCondition", "ExecReload", "ExecStop", "ExecStopPost",
)
bypass_svc = ["%s=%s" % p for p in kv if p[0] in banned_svc]
assert not bypass_svc, "soleur-cloudflared.service [Service] carries banned bypass directive: %s" % bypass_svc
bypass_unit = ["%s=%s" % p for p in unit_kv if p[0] == "JoinsNamespaceOf"]
assert not bypass_unit, "soleur-cloudflared.service [Unit] carries banned bypass directive: %s" % bypass_unit
assert not any(l.endswith("\\") for l in u[0]["content"].splitlines()), "soleur-cloudflared.service has a line continuation, which can swallow a directive"
allowed_unit = {"Description", "After", "Wants", "StartLimitIntervalSec"}
extra_unit = ["%s=%s" % p for p in unit_kv if p[0] not in allowed_unit]
assert not extra_unit, "soleur-cloudflared.service [Unit] carries unallowlisted directive: %s" % extra_unit
allowed_install = {"WantedBy"}
extra_install = ["%s=%s" % p for p in install_kv if p[0] not in allowed_install]
assert not extra_install, "soleur-cloudflared.service [Install] carries unallowlisted directive: %s" % extra_install
allowed_svc = {
    "Type", "User", "Environment", "EnvironmentFile", "ExecStart", "ExecStartPost",
    "TimeoutStartSec", "TimeoutStopSec", "Restart", "RestartSec", "RestartSteps", "RestartMaxDelaySec",
    "NoNewPrivileges", "ProtectSystem", "ProtectHome", "PrivateTmp", "PrivateDevices",
    "ProtectKernelTunables", "ProtectKernelModules", "ProtectKernelLogs", "ProtectControlGroups",
    "ProtectClock", "RestrictNamespaces", "RestrictSUIDSGID", "RestrictRealtime", "LockPersonality",
    "MemoryDenyWriteExecute", "CapabilityBoundingSet", "SystemCallFilter", "SystemCallArchitectures",
    "RestrictAddressFamilies", "IPAddressDeny", "InaccessiblePaths",
    "LimitNOFILE",  # benign fd-limit ceiling exercised by Guard 5 must-PASS row
}
extra_svc = ["%s=%s" % p for p in kv if p[0] not in allowed_svc]
assert not extra_svc, "soleur-cloudflared.service [Service] carries unallowlisted directive: %s" % extra_svc
units = [x["path"] for x in doc["write_files"] if x["path"].rsplit("/", 1)[-1] == "soleur-cloudflared.service"]
assert units == ["/etc/systemd/system/soleur-cloudflared.service"], "soleur-cloudflared.service is written at %s" % units
cmds = [l.strip() for c in (doc.get("bootcmd") or []) + (doc.get("runcmd") or []) for l in (c if isinstance(c, str) else " ".join(map(str, c))).splitlines()]
# A state read must end in `|| :`: without it a unit that is not running would end the boot script (set -e).
state = lambda l: re.fullmatch(r"(?:timeout [0-9]+ )?systemctl (?:show|status|is-active|is-enabled) [\w.@=, -]+(?: 2>&1 \| tr '\\n' ' ' > \$D)? \|\| :", l)
named = [l for l in cmds if not l.startswith("#") and re.search(r"soleur-cloudflared|/systemd/", l) and not state(l)]
assert len(named) == 1 and re.fullmatch(r'timeout [1-9][0-9]+ systemctl enable --now (?:[\w@][\w.@-]*\.(?:service|timer) )+> \$D 2>&1 \|\| (?:_emit "[^"$`]*" \w+ warning|\{)', named[0]) and "soleur-cloudflared.service" in named[0].split(), \
    "want exactly one boot command naming the connector unit or a systemd directory, the enable line with units only and nothing appended; got %s" % named
if named[0].endswith("|| {"):
    idx = cmds.index(named[0])
    arm = []
    closed = False
    for nxt in cmds[idx + 1:]:
        if nxt.startswith("#") or not nxt:
            continue
        if nxt == "}":
            closed = True
            break
        arm.append(nxt)
    assert closed and arm and re.fullmatch(r'_emit "[^"$`]*" \w+ warning', arm[-1]) and not any(re.search(r"\bexit\b", a) for a in arm), \
        "connector enable failure arm must be a closed warning-only block (no exit): %s" % arm
PY
}
G5_RED=()
check "connector on: the token rides only its b64 env file (root:cloudflared 0640, defer), never argv; the unit keeps its sandboxing" PASS tok_ok "$WORK/on.raw"
if mutate "$WORK/on.raw" "$WORK/on_fatal.raw" '_emit "soleur-cloud-init boot stage" tunnel_connector_start warning' 'exit 1
        _emit "soleur-cloud-init boot stage" tunnel_connector_start warning' > "$WORK/m.out"; then
  G5_RED+=("$WORK/on_fatal.raw")
  EXPECT="closed warning-only block" check "connector on mutant: fatal exit 1 inside tunnel_connector_start arm is caught by tok_ok" RED tok_ok "$WORK/on_fatal.raw"
else cases=$((cases + 1)); fail "connector on mutant: fatal exit 1 in CF_ARM (did not land)" "$(cat "$WORK/m.out")"; fi
# (#13918 Guard 5, #14931) Mutants of that unit in the rendered text. Other units carry the same directive lines, so the edit is
# confined to this unit's entry: its path line up to the next entry, where the anchor must occur exactly once.
unit_row() { # <label> <want> <expected> <from> <to>
  local n="$WORK/un$((cases + 1)).raw"
  if ! python3 - "$WORK/on.raw" "$n" "$4" "$5" > "$n.out" 2>&1 <<'PY'
import sys
src, dst, a, b = sys.argv[1:]
t = open(src).read()
head = "  - path: /etc/systemd/system/soleur-cloudflared.service\n"
if t.count(head) != 1: sys.exit("mutation did not land (%d unit entries)" % t.count(head))
i = t.index(head); j = t.index("\n  - path: ", i + len(head)) + 1
u = t[i:j]
if u.count(a) != 1: sys.exit("mutation did not land (%d occurrences of the anchor in the unit)" % u.count(a))
open(dst, "w").write(t[:i] + u.replace(a, b) + t[j:])
PY
  then cases=$((cases + 1)); fail "connector unit: $1 (did not land)" "$(cat "$n.out")"; return; fi
  if cmp -s "$WORK/on.raw" "$n"; then cases=$((cases + 1)); fail "connector unit: $1 (did not land: the copy is unchanged)"; return; fi
  [[ "$2" == RED ]] && G5_RED+=("$n")
  EXPECT="$3" check "connector unit: $1" "$2" tok_ok "$n"
}
for d in "NoNewPrivileges yes no" "ProtectSystem strict full" "ProtectHome yes read-only" "PrivateTmp yes no"; do
  read -r dk dv dw <<<"$d"
  unit_row "guard 5 mutant 1: $dk removed" RED "[Service] $dk is [], want exactly one $dv" "      $dk=$dv
" ''
  unit_row "guard 5 mutant 2: $dk weakened to $dw" RED "[Service] $dk is ['$dw'], want exactly one $dv" "      $dk=$dv
" "      $dk=$dw
"
  unit_row "guard 5 mutant 3: $dk overridden by a later $dk=$dw" RED "[Service] $dk is ['$dv', '$dw'], want exactly one $dv" "      [Install]
" "      $dk=$dw
      [Install]
"
done
unit_row "guard 5 mutant 4: ProtectSystem moved to [Unit]" RED "[Service] ProtectSystem is [], want exactly one strict" "      ProtectSystem=strict
      ProtectHome=yes
      PrivateTmp=yes
" "      ProtectHome=yes
      PrivateTmp=yes
      [Unit]
      ProtectSystem=strict
"
UNIT_HEAD='  - path: /etc/systemd/system/soleur-cloudflared.service
'
for d in soleur-cloudflared.service.d soleur-.service.d service.d; do
  unit_row "guard 5 mutant 5: a drop-in under $d/" RED "a drop-in overrides soleur-cloudflared.service: ['/etc/systemd/system/$d/10-x.conf']" "$UNIT_HEAD" "  - path: /etc/systemd/system/$d/10-x.conf
    content: |
      [Service]
      ProtectSystem=false
$UNIT_HEAD"
done
unit_row "guard 5 mutant 6: ExecStart with a + prefix" RED "want exactly one /usr/bin/cloudflared line with no prefix" "      ExecStart=/usr/bin/cloudflared" "      ExecStart=+/usr/bin/cloudflared"
unit_row "guard 5 mutant 7: a second User=root" RED "User is ['cloudflared', 'root'], want exactly one cloudflared" "      PrivateTmp=yes
" "      PrivateTmp=yes
      User=root
"
unit_row "guard 5 mutant 8: ReadWritePaths=/" RED "reopens ProtectSystem=strict: ['ReadWritePaths=/']" "      PrivateTmp=yes
" "      PrivateTmp=yes
      ReadWritePaths=/
"
unit_row "guard 5 mutant 9: a line continuation above NoNewPrivileges" RED "has a line continuation" "      NoNewPrivileges=yes
" "      SyslogIdentifier=soleur-cloudflared \\
      NoNewPrivileges=yes
"
unit_row "guard 5 mutant 10: a second copy of the unit in a directory systemd reads first" RED "is written at ['/etc/systemd/system.control/soleur-cloudflared.service'," "$UNIT_HEAD" "  - path: /etc/systemd/system.control/soleur-cloudflared.service
    content: |
      [Service]
      ProtectSystem=false
$UNIT_HEAD"
ENABLE_LINE="      timeout 90 systemctl enable --now soleur-cloudflared.service"
for c in "sed -i /NoNewPrivileges/d /etc/systemd/system/soleur-cloudflared.service" "printf '[Service]\nPrivateTmp=no\n' > /run/systemd/system/service.d/x.conf" "systemctl is-active soleur-cloudflared.service"; do
  bc_f="$WORK/bc$((cases + 1)).raw"
  if mutate "$WORK/on.raw" "$bc_f" "$ENABLE_LINE" "      $c
$ENABLE_LINE" > "$WORK/m.out"; then
    G5_RED+=("$bc_f")
    EXPECT="want exactly one boot command naming the connector unit" check "connector unit: guard 5 mutant 11: a boot command: ${c%% *}" RED tok_ok "$bc_f"
  else cases=$((cases + 1)); fail "connector unit: guard 5 mutant 11: ${c%% *} (did not land)" "$(cat "$WORK/m.out")"; fi
done
bc_f="$WORK/bc$((cases + 1)).raw"
if mutate "$WORK/on.raw" "$bc_f" "$ENABLE_LINE" "$ENABLE_LINE ; sed -i /NoNewPrivileges/d /etc/systemd/system/soleur-cloudflared.service ;" > "$WORK/m.out"; then
  G5_RED+=("$bc_f")
  EXPECT="want exactly one boot command naming the connector unit" check "connector unit: guard 5 mutant 12: an edit appended to the enable line" RED tok_ok "$bc_f"
else cases=$((cases + 1)); fail "connector unit: guard 5 mutant 12 (did not land)" "$(cat "$WORK/m.out")"; fi
bc_f="$WORK/bc$((cases + 1)).raw"
if mutate "$WORK/on.raw" "$bc_f" "$ENABLE_LINE" "$ENABLE_LINE --runtime" > "$WORK/m.out"; then
  G5_RED+=("$bc_f")
  EXPECT="want exactly one boot command naming the connector unit" check "connector unit: guard 5 mutant 13: --runtime on the enable line (lost at the next reboot)" RED tok_ok "$bc_f"
else cases=$((cases + 1)); fail "connector unit: guard 5 mutant 13 (did not land)" "$(cat "$WORK/m.out")"; fi
if mutate "$WORK/on.raw" "$WORK/bootcmd_pass.raw" "$ENABLE_LINE" "      timeout 10 systemctl show -p Result soleur-cloudflared.service 2>&1 | tr '\n' ' ' > \$D || :
$ENABLE_LINE" > "$WORK/m.out"; then
  check "connector unit: guard 5 must-PASS: a boot command that only reads the unit's state" PASS tok_ok "$WORK/bootcmd_pass.raw"
else cases=$((cases + 1)); fail "connector unit: guard 5 must-PASS state read (did not land)" "$(cat "$WORK/m.out")"; fi
unit_row "guard 5 must-PASS: a new unrelated directive in [Service]" PASS "" "      PrivateTmp=yes
" "      PrivateTmp=yes
      LimitNOFILE=65536
"
# (#14931) Guard 5 expanded 17-directive hardening, parser-evasion, and companion/alias bypass mutants.
for d in "PrivateDevices yes no" "ProtectKernelTunables yes no" "ProtectKernelModules yes no" \
         "ProtectKernelLogs yes no" "ProtectControlGroups yes no" "ProtectClock yes no" \
         "RestrictNamespaces yes no" "RestrictSUIDSGID yes no" "RestrictRealtime yes no" \
         "LockPersonality yes no" "MemoryDenyWriteExecute yes no" "SystemCallArchitectures native x86"; do
  read -r dk dv dw <<<"$d"
  unit_row "guard 5 (#14931): $dk removed" RED "[Service] $dk is [], want exactly one $dv" "      $dk=$dv
" ''
  unit_row "guard 5 (#14931): $dk weakened to $dw" RED "[Service] $dk is ['$dw'], want exactly one $dv" "      $dk=$dv
" "      $dk=$dw
"
done
unit_row "guard 5 (#14931): CapabilityBoundingSet removed" RED "[Service] CapabilityBoundingSet is [], want exactly one ''" "      CapabilityBoundingSet=
" ''
unit_row "guard 5 (#14931): CapabilityBoundingSet=CAP_NET_RAW" RED "[Service] CapabilityBoundingSet is ['CAP_NET_RAW'], want exactly one ''" "      CapabilityBoundingSet=
" "      CapabilityBoundingSet=CAP_NET_RAW
"
unit_row "guard 5 (#14931): CapabilityBoundingSet duplicated with CAP_NET_RAW" RED "[Service] CapabilityBoundingSet is ['', 'CAP_NET_RAW'], want exactly one ''" "      [Install]
" "      CapabilityBoundingSet=CAP_NET_RAW
      [Install]
"
unit_row "guard 5 (#14931): SystemCallFilter removed" RED "[Service] SystemCallFilter is [], want exactly one @system-service" "      SystemCallFilter=@system-service
" ''
unit_row "guard 5 (#14931): SystemCallFilter tilde negation ~@mount" RED "[Service] SystemCallFilter is ['~@mount'], want exactly one @system-service" "      SystemCallFilter=@system-service
" "      SystemCallFilter=~@mount
"
unit_row "guard 5 (#14931): SystemCallFilter empty-value reset" RED "[Service] SystemCallFilter is ['@system-service', ''], want exactly one @system-service" "      [Install]
" "      SystemCallFilter=
      [Install]
"
unit_row "guard 5 (#14931): RestrictAddressFamilies removed" RED "[Service] RestrictAddressFamilies is [], want exactly one AF_INET AF_UNIX AF_NETLINK" "      RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK
" ''
unit_row "guard 5 (#14931): RestrictAddressFamilies widened with AF_INET6" RED "[Service] RestrictAddressFamilies is ['AF_INET AF_INET6 AF_UNIX AF_NETLINK'], want exactly one AF_INET AF_UNIX AF_NETLINK" "      RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK
" "      RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX AF_NETLINK
"
unit_row "guard 5 (#14931): RestrictAddressFamilies tilde negation ~AF_PACKET" RED "[Service] RestrictAddressFamilies is ['~AF_PACKET'], want exactly one AF_INET AF_UNIX AF_NETLINK" "      RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK
" "      RestrictAddressFamilies=~AF_PACKET
"
unit_row "guard 5 (#14931): RestrictAddressFamilies empty-value reset" RED "[Service] RestrictAddressFamilies is ['AF_INET AF_UNIX AF_NETLINK', ''], want exactly one AF_INET AF_UNIX AF_NETLINK" "      [Install]
" "      RestrictAddressFamilies=
      [Install]
"
unit_row "guard 5 (#14931): IPAddressDeny removed" RED "[Service] IPAddressDeny is [], want exactly one 169.254.169.254/32" "      IPAddressDeny=169.254.169.254/32
" ''
unit_row "guard 5 (#14931): IPAddressDeny empty-value reset" RED "[Service] IPAddressDeny is ['169.254.169.254/32', ''], want exactly one 169.254.169.254/32" "      [Install]
" "      IPAddressDeny=
      [Install]
"
unit_row "guard 5 (#14931): InaccessiblePaths removed" RED "[Service] InaccessiblePaths is [], want exactly one -/etc/ssh -/var/lib/cloud -/run/cloud-init" "      InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init
" ''
unit_row "guard 5 (#14931): InaccessiblePaths empty-value reset" RED "[Service] InaccessiblePaths is ['-/etc/ssh -/var/lib/cloud -/run/cloud-init', ''], want exactly one -/etc/ssh -/var/lib/cloud -/run/cloud-init" "      [Install]
" "      InaccessiblePaths=
      [Install]
"
unit_row "guard 5 (#14931): MemoryDenyWriteExecute moved to [Unit]" RED "[Service] MemoryDenyWriteExecute is [], want exactly one yes" "      MemoryDenyWriteExecute=yes
" "      [Unit]
      MemoryDenyWriteExecute=yes
      [Service]
"
unit_row "guard 5 (#14931): duplicate [Service] section appended after [Install]" RED "[Service] MemoryDenyWriteExecute is ['yes', 'no'], want exactly one yes" "      WantedBy=multi-user.target
" "      WantedBy=multi-user.target
      [Service]
      MemoryDenyWriteExecute=no
"
unit_row "guard 5 (#14931): inline # comment smuggling on MemoryDenyWriteExecute" RED "[Service] MemoryDenyWriteExecute is ['yes # hardened'], want exactly one yes" "      MemoryDenyWriteExecute=yes
" "      MemoryDenyWriteExecute=yes # hardened
"
unit_row "guard 5 (#14931): indented whitespace-around-equals IPAddressAllow = any" RED "carries banned bypass directive: ['IPAddressAllow=any']" "      [Install]
" "        IPAddressAllow = any
      [Install]
"
for reopen_spec in "ReadOnlyPaths=/etc/ssh" "ReadOnlyDirectories=/etc/ssh" "BindReadOnlyPaths=/var/lib/cloud" \
                   "TemporaryFileSystem=/etc/ssh" "StateDirectory=cloud" "RootDirectory=/"; do
  unit_row "guard 5 (#14931): reopener bypass $reopen_spec" RED "reopens ProtectSystem=strict: ['$reopen_spec']" "      [Install]
" "      $reopen_spec
      [Install]
"
done
for bypass_spec in "IPAddressAllow=169.254.169.254/32" "IPAddressAllow=any" "NetworkNamespacePath=/run/netns/x" \
                   "AmbientCapabilities=CAP_NET_BIND_SERVICE" "InaccessibleDirectories=" \
                   "LoadCredential=k:/etc/soleur/bastion-connector.env" "DeviceAllow=/dev/null rw" \
                   "DevicePolicy=auto" "SupplementaryGroups=root" "Group=root" "DynamicUser=yes" \
                   "PermissionsStartOnly=yes" "SystemCallErrorNumber=EPERM" \
                   "UnsetEnvironment=TUNNEL_POST_QUANTUM" "TimeoutSec=5" \
                   "ExecStartPre=+/bin/true" "ExecCondition=+/bin/true" "ExecReload=+/bin/true" \
                   "ExecStop=+/bin/true" "ExecStopPost=+/bin/true"; do
  unit_row "guard 5 (#14931): companion bypass $bypass_spec" RED "carries banned bypass directive: ['$bypass_spec']" "      [Install]
" "      $bypass_spec
      [Install]
"
done
unit_row "guard 5 (#14931): [Unit] JoinsNamespaceOf=ssh.service" RED "[Unit] carries banned bypass directive: ['JoinsNamespaceOf=ssh.service']" "      [Service]
" "      JoinsNamespaceOf=ssh.service
      [Service]
"
unit_row "guard 5 (#14931): second EnvironmentFile=/etc/soleur/bastion-connector.env" RED "[Service] EnvironmentFile is ['/etc/soleur/bastion-tunnel.env', '/etc/soleur/bastion-connector.env']" "      [Install]
" "      EnvironmentFile=/etc/soleur/bastion-connector.env
      [Install]
"
unit_row "guard 5 (#14931): second Environment=TUNNEL_POST_QUANTUM=0" RED "[Service] Environment is ['TUNNEL_POST_QUANTUM=true', 'TUNNEL_POST_QUANTUM=0']" "      [Install]
" "      Environment=TUNNEL_POST_QUANTUM=0
      [Install]
"
unit_row "guard 5 (#14931): ExecStartPost removed" RED "[Service] ExecStartPost is [], want exactly one -+/usr/local/sbin/bastion-connector.sh id" "      ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id
" ''
unit_row "guard 5 (#14931): ExecStartPost altered" RED "[Service] ExecStartPost is ['+/bin/true'], want exactly one -+/usr/local/sbin/bastion-connector.sh id" "      ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id
" "      ExecStartPost=+/bin/true
"
unit_row "guard 5 (#14931): ExecStartPost moved to [Unit]" RED "[Service] ExecStartPost is [], want exactly one -+/usr/local/sbin/bastion-connector.sh id" "      ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id
" "      [Unit]
      ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id
      [Service]
"
unit_row "guard 5 (#14931): second ExecStartPost=+/bin/true" RED "[Service] ExecStartPost is ['-+/usr/local/sbin/bastion-connector.sh id', '+/bin/true']" "      [Install]
" "      ExecStartPost=+/bin/true
      [Install]
"
unit_row "guard 5 (#14931): OpenFile pre-sandbox FD opener blocked by allowlist" RED "[Service] carries unallowlisted directive: ['OpenFile=/etc/ssh/ssh_host_ed25519_key']" "      [Install]
" "      OpenFile=/etc/ssh/ssh_host_ed25519_key
      [Install]
"
unit_row "guard 5 (#14931): StandardInput=file: pre-sandbox opener blocked by allowlist" RED "[Service] carries unallowlisted directive: ['StandardInput=file:/etc/ssh/ssh_host_ed25519_key']" "      [Install]
" "      StandardInput=file:/etc/ssh/ssh_host_ed25519_key
      [Install]
"
unit_row "guard 5 (#14931): SetCredentialEncrypted companion bypass" RED "carries banned bypass directive: ['SetCredentialEncrypted=k:x']" "      [Install]
" "      SetCredentialEncrypted=k:x
      [Install]
"
unit_row "guard 5 (#14931): [Install] Alias= drop-in redirection blocked by allowlist" RED "[Install] carries unallowlisted directive: ['Alias=evil.service']" "      WantedBy=multi-user.target
" "      WantedBy=multi-user.target
      Alias=evil.service
"
unit_row "guard 5 (#14931): unknown unit section [X-Custom]" RED "carries unexpected section(s)" "      WantedBy=multi-user.target
" "      WantedBy=multi-user.target
      [X-Custom]
      Foo=bar
"
unit_row "guard 5 (#14931): ExecStart trailing --post-quantum=false flag" RED "want exactly one /usr/bin/cloudflared line with no prefix" "      ExecStart=/usr/bin/cloudflared --no-autoupdate tunnel --metrics 127.0.0.1:20241 --grace-period 30s run
" "      ExecStart=/usr/bin/cloudflared --no-autoupdate tunnel --metrics 127.0.0.1:20241 --grace-period 30s run --post-quantum=false
"
unit_row "guard 5 (#14931): manager-wide /etc/systemd/system.conf.d/ override" RED "a drop-in overrides soleur-cloudflared.service: ['/etc/systemd/system.conf.d/99-x.conf']" "$UNIT_HEAD" "  - path: /etc/systemd/system.conf.d/99-x.conf
    content: |
      [Manager]
      DefaultIPAddressAllow=any
$UNIT_HEAD"
unit_row "guard 5 (#14931): cloud-init per-boot script override" RED "a drop-in overrides soleur-cloudflared.service: ['/var/lib/cloud/scripts/per-boot/x.sh']" "$UNIT_HEAD" "  - path: /var/lib/cloud/scripts/per-boot/x.sh
    content: |
      #!/bin/sh
      true
$UNIT_HEAD"
g5_h1="$(passes=0; fails=0; for r in "${G5_RED[@]}"; do check x RED true "$r" >/dev/null; done; printf '%s %s' "$passes" "$fails")"
cases=$((cases + 1))
G5_RED_N=110
if [[ "${#G5_RED[@]}" -eq "$G5_RED_N" && "$g5_h1" == "0 $G5_RED_N" ]]; then
  pass "connector unit H1: all $G5_RED_N guard 5 RED rows fail against tok_ok replaced by true"
else
  fail "connector unit H1: rows=${#G5_RED[@]} neutered=$g5_h1 (want $G5_RED_N)"
fi
# (#13782 D4/D10) The deploy. origin's trust anchor: one b64 entry, root:root 0644, not deferred, decoding to the
# input PEM, written before the token file so the probe (runcmd) and cloudflared find it on first start.
ca_ok() { python3 - "$1" "$WORK/wtls-ca.pem" <<'PY'
import base64, sys, yaml
L = open(sys.argv[1]).read().splitlines()
doc = yaml.safe_load("\n".join(L[1:-1] if L and L[0].startswith("<<") else L))
paths = [w["path"] for w in doc["write_files"]]
ca = [w for w in doc["write_files"] if w["path"] == "/etc/soleur/webhook-tls-ca.pem"]
assert len(ca) == 1, "%d webhook-tls-ca.pem entries" % len(ca)
w = ca[0]
assert {k: w.get(k) for k in ("encoding", "owner", "permissions", "defer")} == {"encoding": "b64", "owner": "root:root", "permissions": "0644", "defer": None}, "the CA entry is not b64, root:root 0644, undeferred: %r" % {k: w[k] for k in w if k != "content"}
assert base64.b64decode(w["content"]) == open(sys.argv[2], "rb").read(), "the CA entry does not decode to the input PEM"
assert paths.index("/etc/soleur/webhook-tls-ca.pem") < paths.index("/etc/soleur/bastion-tunnel.env"), "the CA entry follows the token file"
PY
}
check "connector on: the webhook TLS trust anchor is one b64 entry, root:root 0644, undeferred, the input PEM" PASS ca_ok "$WORK/on.raw"
if mutate "$TPL" "$WORK/ca1.yml" '    content: ${bastion_webhook_tls_ca_b64}
' '    content: ${bastion_webhook_tls_ca_b64}
    defer: true
' > "$WORK/ca1.out"; then
  CONN=true render "$WORK/ca1.yml" "$EGRESS_SH" "$WORK/ca1.raw"
  EXPECT="undeferred" check "connector on mutant: the CA entry deferred" RED ca_ok "$WORK/ca1.raw"
else cases=$((cases + 1)); fail "connector on mutant: the CA entry deferred (did not land)" "$(cat "$WORK/ca1.out")"; fi
CN_RED=()
cn_row() { # <label> <want> <from> <to> <expected> [lock]: a template edit, rendered on, through the egress lint
  local n="$WORK/cn$((cases + 1))"
  mutate "$TPL" "$n.yml" "$3" "$4" > "$n.out" || { cases=$((cases + 1)); fail "connector: $1 (did not land)" "$(cat "$n.out")"; return; }
  CONN=true render "$n.yml" "$EGRESS_SH" "$n.raw"
  [[ "$2" == RED ]] && CN_RED+=("$n.raw|${6:-$ORIGINS_LOCK}")
  EXPECT="$5" check "connector: $1" "$2" python3 "$LINT" egress "$n.raw" "$TF" "${6:-$ORIGINS_LOCK}"
}
ORIGIN_ROW='meta skuid cloudflared ip daddr . tcp dport { ${bastion_connector_origin_elems} } accept'
R7844='meta skuid cloudflared ip daddr { 198.41.192.0/24, 198.41.200.0/24 } tcp dport 7844 accept'
cn_row "guard 3 mutant 1: the uid dropped from the origin row" RED "$ORIGIN_ROW" 'ip daddr . tcp dport { ${bastion_connector_origin_elems} } accept' "not bound to meta skuid cloudflared"
cn_row "guard 3 mutant 2: 10.0.1.20:22 added as an extra origin row" RED "$ORIGIN_ROW" "$ORIGIN_ROW"' comment "soleur-egress: soleur-cloudflared.service"
      add rule inet soleur_bastion output meta skuid cloudflared ip daddr . tcp dport { 10.0.1.20 . 22 } accept' "not exactly bastion-connector-origins.lock"
cn_row "guard 3 mutant 3: 7844 bound to root" RED "$R7844" 'meta skuid root ip daddr { 198.41.192.0/24, 198.41.200.0/24 } tcp dport 7844 accept' "7844 row"
cn_row "guard 3 mutant 4: a 7844 /24 widened to a /16" RED "$R7844" 'meta skuid cloudflared ip daddr { 198.41.0.0/16, 198.41.200.0/24 } tcp dport 7844 accept' "7844 row"
cn_row "guard 3 mutant 5: a compliant origin row, then a duplicate with a wider port range" RED "$ORIGIN_ROW" "$ORIGIN_ROW"' comment "soleur-egress: soleur-cloudflared.service"
      add rule inet soleur_bastion output meta skuid cloudflared ip daddr . tcp dport { 10.0.1.12 . 22-9000 } accept' "not exactly bastion-connector-origins.lock"
cn_row "the udp 7844 row removed" RED 'meta skuid cloudflared ip daddr { 198.41.192.0/24, 198.41.200.0/24 } udp dport 7844 accept' 'meta skuid cloudflared ip daddr { 198.41.192.0/24, 198.41.200.0/24 } tcp dport 7844 accept' "7844 row"
CF_BOOT_SET='add set inet soleur_bastion soleur_egress_cf_bootstrap { type ipv4_addr; }'
CF_BOOT_RULE='add rule inet soleur_bastion output meta skuid cloudflared ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"'
cn_row "cf-bootstrap mutant: wrong uid (root)" RED "$CF_BOOT_RULE" 'add rule inet soleur_bastion output meta skuid root ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"' "cf-bootstrap / cloudflared row is not exactly"
cn_row "cf-bootstrap mutant: wrong uid (_apt)" RED "$CF_BOOT_RULE" 'add rule inet soleur_bastion output meta skuid _apt ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"' "cf-bootstrap / cloudflared row is not exactly"
cn_row "cf-bootstrap mutant: uid set { cloudflared, root }" RED "$CF_BOOT_RULE" 'add rule inet soleur_bastion output meta skuid { cloudflared, root } ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"' "cf-bootstrap / cloudflared row is not exactly"
cn_row "cf-bootstrap mutant: second non-cloudflared rule targeting @soleur_egress_cf_bootstrap" RED "$CF_BOOT_RULE" "$CF_BOOT_RULE"'
      add rule inet soleur_bastion output meta skuid _apt ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"' "cf-bootstrap / cloudflared row is not exactly"
cn_row "cf-bootstrap mutant: wrong port tcp/80" RED "$CF_BOOT_RULE" 'add rule inet soleur_bastion output meta skuid cloudflared ip daddr @soleur_egress_cf_bootstrap tcp dport 80 accept comment "soleur-egress: soleur-cloudflared.service"' "cf-bootstrap / cloudflared row is not exactly"
cn_row "cf-bootstrap mutant: wrong proto udp/443" RED "$CF_BOOT_RULE" 'add rule inet soleur_bastion output meta skuid cloudflared ip daddr @soleur_egress_cf_bootstrap udp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"' "cf-bootstrap / cloudflared row is not exactly"
cn_row "cf-bootstrap mutant: port set { 80, 443 }" RED "$CF_BOOT_RULE" 'add rule inet soleur_bastion output meta skuid cloudflared ip daddr @soleur_egress_cf_bootstrap tcp dport { 80, 443 } accept comment "soleur-egress: soleur-cloudflared.service"' "cf-bootstrap / cloudflared row is not exactly"
cn_row "cf-bootstrap mutant: wrong set @soleur_egress_allow" RED "$CF_BOOT_RULE" 'add rule inet soleur_bastion output meta skuid cloudflared ip daddr @soleur_egress_allow tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"' "cf-bootstrap / cloudflared row is not exactly"
cn_row "cf-bootstrap mutant: static IP 104.18.0.109" RED "$CF_BOOT_RULE" 'add rule inet soleur_bastion output meta skuid cloudflared ip daddr 104.18.0.109 tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"' "cf-bootstrap / cloudflared row is not exactly"
cn_row "cf-bootstrap mutant: static CIDR 104.16.0.0/13" RED "$CF_BOOT_RULE" 'add rule inet soleur_bastion output meta skuid cloudflared ip daddr 104.16.0.0/13 tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"' "cf-bootstrap / cloudflared row is not exactly"
cn_row "cf-bootstrap mutant: meta skuid{ cloudflared } spacing evasion" RED "$CF_BOOT_RULE" 'add rule inet soleur_bastion output meta skuid{ cloudflared } ip daddr 104.18.0.109 tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"' "cf-bootstrap / cloudflared row is not exactly"
cn_row "cf-bootstrap mutant: wrong consumer comment (cloud-init)" RED "$CF_BOOT_RULE" 'add rule inet soleur_bastion output meta skuid cloudflared ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment "soleur-egress: cloud-init"' "cf-bootstrap / cloudflared row is not exactly"
cn_row "cf-bootstrap mutant: rule placed above metadata drop" RED '      add rule inet soleur_bastion output ip daddr 169.254.169.254 drop' "      $CF_BOOT_RULE
      add rule inet soleur_bastion output ip daddr 169.254.169.254 drop" "wrong side of the metadata drop"
cn_row "cf-bootstrap mutant: set declaration removed (0 sets)" RED "      $CF_BOOT_SET
" '' "soleur_egress_cf_bootstrap"
cn_row "cf-bootstrap mutant: set declared twice (2 sets)" RED "      $CF_BOOT_SET" "      $CF_BOOT_SET
      $CF_BOOT_SET" "soleur_egress_cf_bootstrap"
cn_row "cf-bootstrap mutant: static inline elements = in set" RED "$CF_BOOT_SET" 'add set inet soleur_bastion soleur_egress_cf_bootstrap { type ipv4_addr; elements = { 104.18.0.109 }; }' "elements ="
cn_row "cf-bootstrap mutant: missing CF_BOOTSTRAP_HOST in connector-on env" RED '      CF_BOOTSTRAP_HOST=api.cftunnel.com
' '' "CF_BOOTSTRAP_HOST"
cn_row "cf-bootstrap mutant: wrong CF_BOOTSTRAP_HOST in connector-on env" RED '      CF_BOOTSTRAP_HOST=api.cftunnel.com' '      CF_BOOTSTRAP_HOST=evil.example.com' "CF_BOOTSTRAP_HOST"
if mutate "$EGRESS_SH" "$WORK/eg_cf_in_sh.sh" 'add rule inet soleur_bastion output ip daddr @soleur_egress_logs tcp dport 443 meta skuid root accept comment \"soleur-egress: bastion-kernel-marker.service\"' 'add rule inet soleur_bastion output ip daddr @soleur_egress_logs tcp dport 443 meta skuid root accept comment \"soleur-egress: bastion-kernel-marker.service\"
add rule inet soleur_bastion output meta skuid cloudflared ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment \"soleur-egress: soleur-cloudflared.service\"' > "$WORK/m.out"; then
  CONN=true render "$TPL" "$WORK/eg_cf_in_sh.sh" "$WORK/on_cf_in_sh.raw"
  EXPECT="never in bastion-egress.sh" check "connector: cf-bootstrap rule placed in bastion-egress.sh is rejected" RED python3 "$LINT" egress "$WORK/on_cf_in_sh.raw" "$TF" "$ORIGINS_LOCK"
else cases=$((cases + 1)); fail "connector: cf-bootstrap rule in bastion-egress.sh (did not land)" "$(cat "$WORK/m.out")"; fi
# Must-PASS (Guard 3 harness row): web-1 absent from var.web_hosts, the lock and the rows both drop its two rows.
grep -E '^\s*#' "$ORIGINS_LOCK" > "$WORK/noweb1.lock"; grep -vE '^\s*(#|$)' "$ORIGINS_LOCK" | grep -v '^10\.0\.1\.10:' >> "$WORK/noweb1.lock"
JI1="$WORK/noweb1"; mkdir -p "$JI1"; cp "$DIR/git-data.tf" "$JI1/"
WEB1_LINE="$(grep -E '^    "web-1" = \{' "$DIR/variables.tf")"
WEB1_IP="${DEPLOY_ORIGIN%:*}"
if mutate "$DIR/variables.tf" "$JI1/variables.tf" "$WEB1_LINE
" '' > "$WORK/nw.out"; then
  (
    # shellcheck disable=SC2086  # a space-separated address list, split on purpose
    JUMP_TARGETS="$(printf '%s\n' $JUMP_TARGETS | grep -vxF "$WEB1_IP" | paste -sd' ' -)"
    JUMP_PERMITOPEN="$(for t in $JUMP_TARGETS; do printf '%s:22 ' "$t"; done)"; JUMP_PERMITOPEN="${JUMP_PERMITOPEN% }"
    JUMP_SET="$(printf '%s' "$JUMP_TARGETS" | sed 's/ /, /g')"
    ORIGIN_ELEMS="$(grep -vE '^\s*(#|$)' "$WORK/noweb1.lock" | sed 's/:/ . /' | paste -sd, - | sed 's/,/, /g')"
    CONN=true render "$TPL" "$EGRESS_SH" "$WORK/noweb1.raw"
  )
  BASTION_LINT_INFRA="$JI1" check "connector: web-1 absent, the lock and the rows both drop web-1 (must pass)" PASS python3 "$LINT" egress "$WORK/noweb1.raw" "$TF" "$WORK/noweb1.lock"
  EXPECT="not exactly bastion-connector-origins.lock" check "connector: the web-1-free lock against rows that still carry web-1" RED python3 "$LINT" egress "$WORK/on.raw" "$TF" "$WORK/noweb1.lock"
else cases=$((cases + 2)); fail "connector: web-1 absent (did not land)" "$(cat "$WORK/nw.out")"; fail "connector: web-1-free lock (did not land)"; fi
# (#13918 item 3, Guard 3) The probe dials exactly the origins lock: the real bastion-connector.sh probe, through its
# BCN_TEST seam, over the nftables baseline of a connector-on render. The template input ORIGIN_ELEMS is itself read from
# the lock, so these rows prove the template's row and the probe's parsing of it; the lock against bastion.tf is the
# tftest's connector_origins_equal_the_lock. bastion-runcmd-rehearsal.test.sh C1 reads the same list on a real boot.
# The setpriv fake models the probe's two argvs and records each; any other argv is recorded as refused and exits 64
# (the probe reports that as an unreachable or unverified origin, so probe_ok reads the record, not only the probe's words).
# (#12868 PR 1) The env file is the render's own, so DEPLOY_ORIGIN reaches the probe as the host reads it.
PB="$WORK/pb"; mkdir -p "$PB/bin"
printf 'i-fixture-42\n' > "$PB/iid"
printf '#!/usr/bin/env bash\nexit 0\n' > "$PB/bin/cloudflared"
cat > "$PB/bin/setpriv" <<'SH'
#!/usr/bin/env bash
if [[ $# -eq 9 && "$1 $2 $3 $4 $5 $6 $7" == "--reuid=cloudflared --regid=cloudflared --clear-groups timeout 5 bash -c" && "$8" == ': < "/dev/tcp/${0%:*}/${0#*:}"' ]]; then
  printf 'dial %s\n' "$9" >> "$PB_LOG"; exit 0
fi
if [[ $# -eq 16 && "$1 $2 $3 $4 $5 $6 $7 $8 $9" == "--reuid=cloudflared --regid=cloudflared --clear-groups timeout 10 openssl s_client -tls1_3 -connect" \
      && "${11} ${13} ${14} ${15}" == "-CAfile -partial_chain -verify_return_error -verify_ip" ]]; then
  printf 'tls %s %s %s\n' "${10}" "${12}" "${16}" >> "$PB_LOG"; exit 0
fi
printf 'refused %s\n' "$*" >> "$PB_LOG"; exit 64
SH
chmod +x "$PB/bin/cloudflared" "$PB/bin/setpriv"
# probe_ok <render> <connector script> <origins lock>
probe_ok() {
  local n="$PB/r$((cases + 1))" out rc want_dial want_tls want_out got_dial got_tls
  want_dial="$(grep -vE '^[[:space:]]*(#|$)' "$3")"
  [[ -n "$want_dial" ]] || { echo "the origins lock has no data line"; return 1; }
  want_tls="$(grep ':9443$' <<<"$want_dial" | while IFS= read -r t; do printf '%s %s %s\n' "$t" "$WORK/wtls-ca.pem" "${t%:*}"; done)"
  [[ -n "$want_tls" ]] || { echo "the origins lock has no :9443 line"; return 1; }
  want_out="verified=$(grep ':9443$' <<<"$want_dial" | paste -sd,) reachable=$(grep -v ':9443$' <<<"$want_dial" | paste -sd,) missing=none"
  python3 - "$1" "$n.nft" "$n.env" 2> "$n.err" <<'PY' || { echo "the render's nftables or connector env entry was not read: $(tail -n 1 "$n.err")"; return 2; }
import sys, yaml
L = open(sys.argv[1]).read().splitlines()
doc = yaml.safe_load("\n".join(L[1:-1] if L and L[0].startswith("<<") else L))
for path, out in (("/etc/soleur/bastion-nftables.conf", sys.argv[2]), ("/etc/soleur/bastion-connector.env", sys.argv[3])):
    b = [w["content"] for w in doc["write_files"] if w["path"] == path]
    if len(b) != 1: sys.exit("%d %s entries" % (len(b), path))
    open(out, "w").write(b[0])
PY
  : > "$n.log" || return 2
  out="$(PB_LOG="$n.log" BCN_TEST=1 BCN_BIN="$PB/bin" BCN_NFT="$n.nft" BCN_CA="$WORK/wtls-ca.pem" BCN_ENV="$n.env" BCN_IID="$PB/iid" bash "$2" probe 2>&1)"; rc=$?
  ! grep -q '^refused ' "$n.log" || { echo "setpriv refused an unmodelled argv (exit 64): $(grep -m1 '^refused ' "$n.log") (probe rc=$rc: $out)"; return 1; }
  got_dial="$(sed -n 's/^dial //p' "$n.log")"; got_tls="$(sed -n 's/^tls //p' "$n.log")"
  [[ "$rc" -eq 0 && "$out" == verified=* ]] || { echo "the probe did not pass: rc=$rc out=$out dialled: ${got_dial//$'\n'/ }"; return 1; }
  [[ "$got_dial" == "$want_dial" ]] || { echo "the probe passed but dialled: ${got_dial//$'\n'/ } (the lock: ${want_dial//$'\n'/ })"; return 1; }
  [[ "$got_tls" == "$want_tls" ]] || { echo "the probe passed but handshook: ${got_tls//$'\n'/ | } (want: ${want_tls//$'\n'/ | })"; return 1; }
  [[ "$out" == "$want_out" ]] || { echo "the probe's record is [$out], want [$want_out]"; return 1; }
}
check "connector on: the probe dials exactly the origins lock" PASS probe_ok "$WORK/on.raw" "$CONN_SH" "$ORIGINS_LOCK"
# probe_mut <label> <expected> <render> <script> <lock>: a RED row whose one mutated input must differ from the real one.
probe_mut() {
  if cmp -s "$3" "$WORK/on.raw" && cmp -s "$4" "$CONN_SH" && cmp -s "$5" "$ORIGINS_LOCK"; then cases=$((cases + 1)); fail "connector probe: $1 (did not land: every input is the real one)"; return; fi
  EXPECT="$2" check "connector probe: $1" RED probe_ok "$3" "$4" "$5"
}
# 1: bastion.tf's join(", ") without the space. The egress lint reads the elements either way and passes this render.
( ORIGIN_ELEMS="${ORIGIN_ELEMS//, /,}"; CONN=true render "$TPL" "$EGRESS_SH" "$PB/m1.raw" ) || harness "guard 3 mutant 1 did not render"
probe_mut "guard 3 mutant 1: the origin elements joined with no space" "the probe did not pass: rc=1 out=why=no_deploy_origin" "$PB/m1.raw" "$CONN_SH" "$ORIGINS_LOCK"
# 2: the origin row split in two, the last element in the second rule (the probe reads the first match). The first
# rule keeps the :9443 origin, so the probe itself is satisfied.
[[ "${ORIGIN_ELEMS%, *}" == *" . 9443"* ]] || harness "guard 3 mutant 2 needs a :9443 origin before the last element of the lock"
if mutate "$TPL" "$PB/m2.yml" "$ORIGIN_ROW" "meta skuid cloudflared ip daddr . tcp dport { ${ORIGIN_ELEMS%, *} } accept comment \"soleur-egress: soleur-cloudflared.service\"
      add rule inet soleur_bastion output meta skuid cloudflared ip daddr . tcp dport { ${ORIGIN_ELEMS##*, } } accept" > "$PB/m.out"; then
  CONN=true render "$PB/m2.yml" "$EGRESS_SH" "$PB/m2.raw"
  probe_mut "guard 3 mutant 2: the origin row split into two rules" "the probe passed but dialled:" "$PB/m2.raw" "$CONN_SH" "$ORIGINS_LOCK"
else cases=$((cases + 1)); fail "connector probe: guard 3 mutant 2 (did not land)" "$(cat "$PB/m.out")"; fi
probe_script_mut() { # <label> <expected> <from> <to>: an edit to a copy of bastion-connector.sh
  local s="$PB/s$((cases + 1)).sh"
  if ! mutate "$CONN_SH" "$s" "$3" "$4" > "$PB/m.out" || ! bash -n "$s" 2>> "$PB/m.out"; then cases=$((cases + 1)); fail "connector probe: $1 (did not land)" "$(cat "$PB/m.out")"; return; fi
  probe_mut "$1" "$2" "$WORK/on.raw" "$s" "$ORIGINS_LOCK"
}
probe_script_mut "guard 3 mutant 3: the probe's separator rewrite made non-global" "the probe did not pass: rc=1 out=why=no_deploy_origin" 's/ \. /:/g' 's/ \. /:/'
probe_script_mut "guard 3 mutant 3b: the handshake verifies another address" "the probe passed but handshook:" '-verify_ip "${t%:*}"' '-verify_ip 127.0.0.1'
# 4: the two floors, each named by probe_ok itself (the probe has its own refusals for an empty row and no :9443).
grep -E '^[[:space:]]*(#|$)' "$ORIGINS_LOCK" > "$PB/nodata.lock"
probe_mut "guard 3 mutant 4a: a lock with no data line" "the origins lock has no data line" "$WORK/on.raw" "$CONN_SH" "$PB/nodata.lock"
grep -v ':9443$' "$ORIGINS_LOCK" > "$PB/no9443.lock"
probe_mut "guard 3 mutant 4b: a lock with no :9443 line" "the origins lock has no :9443 line" "$WORK/on.raw" "$CONN_SH" "$PB/no9443.lock"
probe_script_mut "guard 3 mutant 5: setpriv called with an unmodelled argv" "setpriv refused an unmodelled argv (exit 64): refused --reuid=cloudflared --regid=cloudflared --clear-groups timeout 6 bash" 'timeout 5 bash -c' 'timeout 6 bash -c'
# (#12868 PR 1) The target the render hands the probe: a render without it, or with another host's, is caught.
if mutate "$TPL" "$PB/m6.yml" '      DEPLOY_ORIGIN=${bastion_deploy_origin}
' '' > "$PB/m.out"; then
  CONN=true render "$PB/m6.yml" "$EGRESS_SH" "$PB/m6.raw"
  probe_mut "the env file without DEPLOY_ORIGIN" "the probe did not pass: rc=1 out=why=no_deploy_origin" "$PB/m6.raw" "$CONN_SH" "$ORIGINS_LOCK"
else cases=$((cases + 1)); fail "connector probe: the env file without DEPLOY_ORIGIN (did not land)" "$(cat "$PB/m.out")"; fi
# (#12868 PR 1) The boot block around the probe, lifted from the on render and run with a fake probe, _emit and systemctl:
# one record per boot, sent before the unit starts. arm_ok <render> prints the first case that differs.
arm_ok() {
  local n="$PB/a$((cases + 1))" c line rc want got
  python3 - "$1" "$n.blk" 2> "$n.err" <<'PY' || { echo "the probe block was not read: $(tail -n 1 "$n.err")"; return 2; }
import sys, yaml
L = open(sys.argv[1]).read().splitlines()
doc = yaml.safe_load("\n".join(L[1:-1] if L and L[0].startswith("<<") else L))
r = [x for x in doc["runcmd"] if isinstance(x, str) and "STAGE=tunnel_origin_probe" in x]
if len(r) != 1: sys.exit("%d runcmd items with the probe stage" % len(r))
a = r[0].index("STAGE=tunnel_origin_probe"); b = r[0].index("STAGE=ssh_listen", a)
open(sys.argv[2], "w").write(r[0][a:b].replace("/usr/local/sbin/bastion-connector.sh", "fake_connector"))
PY
  for c in "0|verified=a:9443,b:9443 reachable=a:22,r:5000 missing=none|emit tunnel_origin_probe info;systemctl;" \
           "0|verified=a:9443 reachable=a:22,r:5000 missing=b:9443|emit tunnel_connector_degraded warning;systemctl;" \
           "1|why=unreachable a:9443|emit tunnel_connector_probe warning;"; do
    IFS='|' read -r rc line want <<<"$c"
    got="$(D="$n.d" RC="$rc" LINE="$line" bash -euc '
      fake_connector() { [ "$*" = probe ] || exit 64; echo "$LINE"; return "$RC"; }
      _emit() { printf "emit %s %s" "$2" "$3"; [ "$(cat "$D")" = "$LINE" ] && printf ";" || printf "[detail lost];"; }
      timeout() { shift; "$@"; }
      systemctl() { printf "systemctl;" >&3; }
      exec 3>&1; . "$1"; [ ! -e "$D" ] || printf "detail left behind;"' _ "$n.blk" 2>&1)"
    [[ "$got" == "$want" ]] || { echo "probe rc=$rc [$line]: got [$got], want [$want]"; return 1; }
  done
}
check "connector on: a pass is recorded once before the start (degraded when an origin is missing); a refusal starts nothing" PASS arm_ok "$WORK/on.raw"
arm_mut() { # <label> <expected> <from> <to>
  local n="$PB/am$((cases + 1))"
  mutate "$TPL" "$n.yml" "$3" "$4" > "$n.out" || { cases=$((cases + 1)); fail "connector record: $1 (did not land)" "$(cat "$n.out")"; return; }
  CONN=true render "$n.yml" "$EGRESS_SH" "$n.raw"
  EXPECT="$2" check "connector record: $1" RED arm_ok "$n.raw"
}
arm_mut "a missing origin recorded as healthy" "want [emit tunnel_connector_degraded warning;systemctl;]" "if grep -q ' missing=none\$' \$D; then" "if grep -q ' missing=' \$D; then"
arm_mut "the degraded record sent as info" "want [emit tunnel_connector_degraded warning;systemctl;]" "tunnel_connector_degraded warning" "tunnel_connector_degraded info"
arm_mut "the record dropped" "want [emit tunnel_origin_probe info;systemctl;]" "      if grep -q ' missing=none\$' \$D; then _emit \"soleur-cloud-init boot stage\" tunnel_origin_probe info
      else _emit \"soleur-cloud-init boot stage\" tunnel_connector_degraded warning; fi
" ""
# The fake itself: a near miss of each modelled argv exits 64 and is recorded as refused, never as a dial or handshake.
: > "$PB/self.log"
PB_LOG="$PB/self.log" "$PB/bin/setpriv" --reuid=cloudflared --regid=cloudflared --clear-groups timeout 5 bash -c 'true' x:22; PB_A=$?
PB_LOG="$PB/self.log" "$PB/bin/setpriv" --reuid=cloudflared --regid=cloudflared --clear-groups timeout 10 openssl s_client -tls1_2 -connect x:9443 -CAfile c -partial_chain -verify_return_error -verify_ip x; PB_B=$?
cases=$((cases + 1))
if [[ "$PB_A $PB_B" == "64 64" && "$(grep -c '^refused ' "$PB/self.log")" -eq 2 && "$(wc -l < "$PB/self.log")" -eq 2 ]]; then pass "connector probe: the setpriv fake refuses a near miss of each argv with exit 64"
else fail "connector probe: the setpriv fake (rc $PB_A $PB_B)" "$(cat "$PB/self.log")"; fi

# (#13918 item 5, Guard 4) The tftest reads tunnel-connector-holders.lock as strictly as connector_holders_expected does.
# holders_expr lifts the left side of the holders_count_equals_the_lock condition from the tftest, so the expression
# evaluated here is the one CI runs; anything but one run, one condition and one file() of the lock exits 2.
holders_expr() { python3 - "$1" <<'PY'
import re, sys
def die(m): print("holders_expr: " + m, file=sys.stderr); sys.exit(2)
runs = re.findall(r'^run "holders_count_equals_the_lock" \{\n(.*?)^\}', open(sys.argv[1]).read(), re.M | re.S)
if len(runs) != 1: die("%d holders_count_equals_the_lock runs" % len(runs))
e = re.findall(r"^\s*condition\s*=\s*(\S.*) == length\(var\.tunnel_connector_holders\)$", runs[0], re.M)
if len(e) != 1: die("%d conditions comparing to length(var.tunnel_connector_holders)" % len(e))
if e[0].count('file("tunnel-connector-holders.lock")') != 1: die("the expression does not read the lock once: " + e[0])
print(e[0])
PY
}
HOLDERS_EXPR="$(holders_expr "$JUMP_TFTEST")" || harness "the holders-lock expression was not found in $JUMP_TFTEST"
[[ -n "$HOLDERS_EXPR" ]] || harness "the holders-lock expression is empty"
# The committed count, so a PR that changes it changes the lock only. The expression must read the same number.
HOLDERS_N="$(sed -nE 's/^tunnel_connector_holders ([1-9][0-9]*)$/\1/p' "$HOLDERS_LOCK")"
[[ "$HOLDERS_N" =~ ^[0-9]+$ ]] || harness "$HOLDERS_LOCK does not hold exactly one 'tunnel_connector_holders <n>' line"
# holders_row <label> <want: a number, or the text of terraform's error> <lock>: the lifted expression over that lock.
holders_row() {
  local out rc err="$WORK/hl.err" from='file("tunnel-connector-holders.lock")' to="file(\"$3\")"
  cases=$((cases + 1))
  printf '%s\n' "${HOLDERS_EXPR/"$from"/"$to"}" > "$WORK/hl.in"
  out="$(terraform -chdir="$WORK/tf" console < "$WORK/hl.in" 2> "$err")"; rc=$?
  if [[ "$2" =~ ^[0-9]+$ && "$rc" -eq 0 && "$out" == "$2" ]] || [[ ! "$2" =~ ^[0-9]+$ && "$rc" -ne 0 && "$(cat "$err")" == *"$2"* ]]; then pass "holders lock: $1"
  else fail "holders lock: $1 (want ${2}, rc=$rc)" "$out $(cat "$err")"; fi
}
holders_row "the real lock, comments included, reads its committed count" "$HOLDERS_N" "$HOLDERS_LOCK"
hl_ctl="$(passes=0; fails=0; cases=0; holders_row x "pattern did not match" "$HOLDERS_LOCK" >/dev/null; holders_row x "$((HOLDERS_N + 1))" "$HOLDERS_LOCK" >/dev/null; printf "tunnel_connector_holders 0%s\n" "$HOLDERS_N" > "$WORK/hl.ctl"; holders_row x "NO-SUCH-ERROR" "$WORK/hl.ctl" >/dev/null; echo "$passes $fails")"
[[ "$hl_ctl" == "0 3" ]] || harness "holders_row accepted a wrong number, a missing error or another error text (passes/fails=$hl_ctl)"
holders_mut() { # <label> <expected error> <the data line's replacement>
  if ! mutate "$HOLDERS_LOCK" "$WORK/hl.lock" $'\n'"tunnel_connector_holders $HOLDERS_N"$'\n' "$3" > "$WORK/m.out" || cmp -s "$HOLDERS_LOCK" "$WORK/hl.lock"; then cases=$((cases + 1)); fail "holders lock: $1 (did not land)" "$(cat "$WORK/m.out")"; return; fi
  holders_row "$1" "$2" "$WORK/hl.lock"
}
holders_mut "guard 4 mutant 1: the value 02 is an error" "pattern did not match" $'\n'"tunnel_connector_holders 0$HOLDERS_N"$'\n'
holders_mut "guard 4 mutant 2: the data line duplicated is an error" "must be a list, set, or tuple" $'\n'"tunnel_connector_holders $HOLDERS_N"$'\n'"tunnel_connector_holders $HOLDERS_N"$'\n'
holders_mut "guard 4 mutant 3: a junk line after the data line is an error" "must be a list, set, or tuple" $'\n'"tunnel_connector_holders $HOLDERS_N"$'\njunk\n'
# 4: an expression that is not found exits 2, which is the harness error above, never a skip.
cases=$((cases + 1))
if mutate "$JUMP_TFTEST" "$WORK/hl.tftest.hcl" 'run "holders_count_equals_the_lock" {' 'run "holders_count_renamed" {' > "$WORK/m.out"; then
  hl_out="$(holders_expr "$WORK/hl.tftest.hcl" 2>&1)"; hl_rc=$?
  if [[ "$hl_rc" -eq 2 && "$hl_out" == "holders_expr: 0 holders_count_equals_the_lock runs" ]]; then pass "holders lock: guard 4 mutant 4: a tftest without the run is a harness error (exit 2), not a skip"
  else fail "holders lock: guard 4 mutant 4 (rc=$hl_rc)" "$hl_out"; fi
else fail "holders lock: guard 4 mutant 4 (did not land)" "$(cat "$WORK/m.out")"; fi
# sshd on the on render: the connector stage order and the loopback key line.
sn_row() { # <label> <from> <to> <expected>
  local n="$WORK/sn$((cases + 1))"
  mutate "$TPL" "$n.yml" "$2" "$3" > "$n.out" || { cases=$((cases + 1)); fail "connector: $1 (did not land)" "$(cat "$n.out")"; return; }
  CONN=true render "$n.yml" "$EGRESS_SH" "$n.raw"
  EXPECT="$4" check "connector: $1" RED python3 "$LINT" sshd "$n.raw" "$TF"
}
sn_row "cloudflared_install moved after egress_load (stage renamed out of order)" '    STAGE=tunnel_origin_probe
' '    STAGE=cloudflared_install
    STAGE=tunnel_origin_probe
' "connector stage order"
sn_row "the loopback key line names another source" 'from="${private_ip}",restrict' 'from="10.0.1.12",restrict' "authorized_keys.d/soleur-jump"
h1="$(passes=0; fails=0; for r in "${CN_RED[@]}"; do check x RED true "${r%%|*}" "${r#*|}" >/dev/null; done; printf '%s %s' "$passes" "$fails")"
cases=$((cases + 1))
if [[ "${#CN_RED[@]}" -eq 24 && "$h1" == "0 24" ]]; then pass "connector H1: all 24 egress RED rows fail against a lint replaced by true"; else fail "connector H1: rows=${#CN_RED[@]} neutered=$h1"; fi
# The connector-on baseline AND full populated batch parse under nft -c (and tampered connector-OFF fails closed).
if [[ "$NFT_RAN" -eq 1 ]]; then
  python3 - "$WORK/on.raw" "$WORK" <<'PY' || harness "could not extract the connector-on ruleset"
import re, sys, yaml
L = open(sys.argv[1]).read().splitlines()
doc = yaml.safe_load("\n".join(L[1:-1] if L and L[0].startswith("<<") else L))
f = {w["path"]: w["content"] for w in doc["write_files"]}
fix = lambda t: re.sub(r"(?<![\w-])(cloudflared|soleur-jump|systemd-timesync|systemd-network|_apt)(?![\w-])(?= )", "root", t)
b = fix(f["/etc/soleur/bastion-nftables.conf"])
sh = f["/usr/local/sbin/bastion-egress.sh"]
rows = [l.replace('\\"', '"') for l in sh.splitlines() if re.match(r"^add (set|element|rule) ", l)]
rows += [m.group(1).replace('\\"', '"') for m in (re.search(r'BATCH\+="(add element [^"]*)$', l) for l in sh.splitlines()) if m]
assert any("soleur_egress_cf_bootstrap { ${cf_ips} }" in r for r in rows), "cf-bootstrap element line was not extracted"
rows = [fix(r.replace("${ips}", "192.0.2.10, 192.0.2.11").replace("${beat_ips}", "192.0.2.12").replace("${logs_ips}", "192.0.2.13").replace("${cf_ips}", "198.51.100.11, 198.51.100.12")) for r in rows]
open(sys.argv[2] + "/on.nft", "w").write(b)
open(sys.argv[2] + "/on-full.nft", "w").write('include "%s/on.nft"\n' % sys.argv[2] + "\n".join(rows) + "\n")
open(sys.argv[2] + "/off-tamper.nft", "w").write('include "%s/base.nft"\nadd element inet soleur_bastion soleur_egress_cf_bootstrap { 198.51.100.11 }\n' % sys.argv[2])
PY
  cases=$((cases + 1)); if nftc "$WORK/on.nft"; then pass "connector on: the rendered baseline (empty cf-bootstrap set) parses under nft -c"; else fail "connector on: the rendered baseline does not parse" "$($NFT_CHECK -c -f "$WORK/on.nft" 2>&1 | head -3)"; fi
  cases=$((cases + 1)); if nftc "$WORK/on-full.nft"; then pass "connector on: the full populated batch (with soleur_egress_cf_bootstrap elements) parses under nft -c"; else fail "connector on: the full populated batch does not parse" "$($NFT_CHECK -c -f "$WORK/on-full.nft" 2>&1 | head -3)"; fi
  sed 's/tcp dport 443 accept/tcp dport 443 acept/' "$WORK/on.nft" > "$WORK/on-bad.nft"
  sed "s#$WORK/on.nft#$WORK/on-bad.nft#" "$WORK/on-full.nft" > "$WORK/on-full-bad.nft"
  cases=$((cases + 1)); if cmp -s "$WORK/on.nft" "$WORK/on-bad.nft"; then fail "connector on: syntax mutation did not land"; elif nftc "$WORK/on-full-bad.nft"; then fail "connector on: syntax error in cf-bootstrap rule NOT caught"; else pass "connector on: syntax error in cf-bootstrap rule is caught"; fi
  cases=$((cases + 1)); if nftc "$WORK/off-tamper.nft"; then fail "connector off tamper: adding cf-bootstrap element to OFF baseline unexpectedly parsed"; else pass "connector off tamper: adding cf-bootstrap element to OFF baseline fails nft -c (fail-closed)"; fi
fi
# The connector-on stored size, printed (C-b's flip is refused by bastion.tf's cap precondition while it exceeds).
CONN=true render_stored "$TPL" "$EGRESS_SH" "$WORK/on.stored.raw"
ON_STORED_N=$(( $(tr -d '"\n' < "$WORK/on.stored.raw" | wc -c) ))
echo "  connector on: stored (base64gzip) ${ON_STORED_N} B against the ${CAP:-32768} B cap ($(( ${CAP:-32768} - ON_STORED_N )) B headroom)"

# ── BUDGET (Guard 5) ────────────────────────────────────────────────────────────────────────
echo "BUDGET"
CAP=32768
budget_ok() { local n; n=$(wc -c < "$1" | tr -d ' '); [[ "$n" =~ ^[0-9]+$ && "$n" -ge 1 && "$n" -le "$CAP" ]]; }
budget_row() { # <label> <want> <file>
  cases=$((cases + 1))
  if budget_ok "$3"; then got=PASS; else got=RED; fi
  if [[ "$got" == "$2" ]]; then pass "budget: $1 ($(wc -c < "$3" | tr -d ' ') bytes)"; else fail "budget: $1 (want $2, got $got)"; fi
}
# (#13157) Hetzner holds the STORED bytes: bastion.tf's base64gzip() of the render, measured here through
# terraform's own function (local gzip output is not those bytes). The raw render is printed, not capped.
render_stored "$TPL" "$EGRESS_SH" "$WORK/stored.raw"
python3 - "$WORK/stored.raw" "$WORK/stored.b64" <<'PY2' || harness "could not unquote the stored render"
import sys
s = open(sys.argv[1]).read().strip()
if not (s.startswith('"') and s.endswith('"')): sys.exit(1)
open(sys.argv[2], "w").write(s[1:-1])
PY2
RAW_N="$(wc -c < "$WORK/real.yml" | tr -d ' ')"; STORED_N="$(wc -c < "$WORK/stored.b64" | tr -d ' ')"
echo "  budget: raw render ${RAW_N} B, stored (base64gzip) ${STORED_N} B, cap ${CAP} B"
budget_row "the STORED render (base64gzip) fits the cap" PASS "$WORK/stored.b64"
# (#12867 C-a, CTO Q1) The connector-on STORED render fits the cap too: C-b's flip must not meet bastion.tf's
# cap precondition. The on render drops the template's prose (the !bastion_tunnel_connector comment blocks).
tr -d '"\n' < "$WORK/on.stored.raw" > "$WORK/on.stored.b64"
budget_row "the connector-on STORED render (base64gzip) fits the cap" PASS "$WORK/on.stored.b64"
cases=$((cases + 1))
# terraform console's heredoc closes with one newline the string does not carry, and body() keeps it, so
# the decoded bytes plus that one newline must equal real.yml exactly.
if base64 -d < "$WORK/stored.b64" 2>/dev/null | gunzip 2>/dev/null > "$WORK/roundtrip.yml" && printf '\n' >> "$WORK/roundtrip.yml" \
   && cmp -s "$WORK/roundtrip.yml" "$WORK/real.yml"; then
  pass "budget: the stored bytes decode (base64 -d | gunzip) to exactly the render the other rows check"
else fail "budget: the stored bytes do not round-trip to the render" "$(cmp "$WORK/roundtrip.yml" "$WORK/real.yml" 2>&1 | head -2)"; fi
cases=$((cases + 1))
if [[ "$STORED_N" -lt "$RAW_N" && "$(head -c 4 "$WORK/stored.b64")" == H4sI ]]; then pass "budget: the stored form is gzip (H4sI) and smaller than the raw render"
else fail "budget: the stored form is not a smaller gzip" "stored=$STORED_N raw=$RAW_N head=$(head -c 4 "$WORK/stored.b64")"; fi
# The shipped expression: the tested bytes are bastion.tf's only if user_data IS the base64gzip local, the
# local wraps the one templatefile, the template inputs are the ones tpl_inputs renders, and the
# precondition caps the stored length (comment-stripped bastion.tf).
tfpin() { SCRIPTS="${SCRIPTS[*]}" python3 - "$1" "$(tpl_inputs x y z)" > "$WORK/tfpin.out" 2>&1 <<'PY2'
import re, sys
src = "\n".join(re.sub(r"\s+#.*$", "", l) for l in open(sys.argv[1]).read().splitlines() if not l.lstrip().startswith("#"))
def one(pat, what):
    n = len(re.findall(pat, src, re.M))
    assert n == 1, "%s: %d occurrences" % (what, n)
one(r"^\s*user_data\s*=\s*local\.bastion_user_data\s*$", "user_data = local.bastion_user_data")
one(r"^\s*bastion_user_data\s*=\s*base64gzip\(local\.bastion_user_data_plain\)\s*$", "the base64gzip local")
one(r'^\s*bastion_user_data_plain\s*=\s*templatefile\("\$\{path\.module\}/bastion-cloud-init\.yml", \{\s*$', "the templatefile local")
assert src.count("templatefile(") == 1, "a second templatefile in bastion.tf"
one(r"condition\s*=\s*nonsensitive\(length\(local\.bastion_user_data\) <= 32768 && startswith\(local\.bastion_user_data_plain, \"#cloud-config\\n\"\)\)", "the stored-length precondition")
body = re.search(r"bastion_user_data_plain\s*=\s*templatefile\([^{]*\{(.*?)^\s*\}\)", src, re.M | re.S).group(1)
tf_keys = sorted(re.findall(r"^\s*([a-z0-9_]+)\s*=", body, re.M))
test_keys = sorted(re.findall(r"([a-z0-9_]+)=", sys.argv[2].split("{", 1)[1]))
test_keys = sorted(k for k in test_keys if not k.startswith(("HEARTBEAT_URL", "LOGS_")))
assert tf_keys == test_keys, "template inputs differ: tf=%s test=%s" % (tf_keys, test_keys)
# (B11) The #13157 inputs' full VALUE expressions, not only their key names: the baked emitter is the tested file,
# its env file carries the token and the whole ingest URL, and the egress Logs host is that URL's host.
one(r'^\s*bastion_kernel_marker_sh\s*=\s*file\("\$\{path\.module\}/bastion-kernel-marker\.sh"\)\s*$', "the kernel-marker script value (raw, #13414)")
one(r'^\s*bastion_kernel_marker_env_b64\s*=\s*base64encode\("LOGS_TOKEN=\$\{var\.bastion_betterstack_logs_token\}\\nLOGS_INGEST_URL=\$\{local\.bastion_betterstack_ingest_url\}\\n"\)\s*$', "the kernel-marker env value")
one(r'^\s*bastion_betterstack_ingest_host\s*=\s*local\.bastion_betterstack_ingest_host\s*$', "the egress Logs host value")
one(r'^\s*bastion_jump_log_sh\s*=\s*file\("\$\{path\.module\}/bastion-jump-log\.sh"\)\s*$', "the jump-log script value (raw, #12867 J-log)")
# (#12867 PR B) The proof script raw, and the jump inputs derived only from var.web_hosts, git-data and the CI key.
one(r'^\s*bastion_hostkey_proof_sh\s*=\s*file\("\$\{path\.module\}/bastion-hostkey-proof\.sh"\)\s*$', "the proof script value (raw)")
one(r'^\s*bastion_permitopen\s*=\s*join\(" ", \[for ip in local\.bastion_jump_targets : "\$\{ip\}:22"\]\)\s*$', "the PermitOpen value")
one(r'^\s*bastion_jump_set\s*=\s*join\(", ", local\.bastion_jump_targets\)\s*$', "the jump set value")
one(r'^\s*ssh_source_ip\s*=\s*local\.bastion_ssh_source_ip != null \? local\.bastion_ssh_source_ip : ""\s*$', "the ssh source value")
one(r'^\s*jump_authorized_key\s*=\s*local\.ci_ssh_pubkey\s*$', "the jump key value")
one(r'^\s*bastion_jump_targets\s*=\s*sort\(concat\(\[for h in values\(var\.web_hosts\) : h\.private_ip\], \[local\.git_data_private_ip\]\)\)\s*$', "the jump targets local")
one(r'^\s*bastion_ssh_source_ip\s*=\s*try\(var\.web_hosts\[one\(\[for k in var\.tunnel_connector_holders : k if k != "bastion"\]\)\]\.private_ip, null\)\s*$', "the ssh source local")
# (#12867 C-a/C-b) The connector inputs' value expressions, the flag local, and F17 graceful shutdown.
one(r'^\s*shutdown_before_deletion\s*=\s*true\s*$', "graceful shutdown before deletion (#12867 F17)")
one(r'^\s*bastion_tunnel_connector\s*=\s*contains\(var\.tunnel_connector_holders, "bastion"\)\s*$', "the connector flag local")
one(r'^\s*bastion_tunnel_connector\s*=\s*local\.bastion_tunnel_connector\s*$', "the connector flag value")
one(r'^\s*bastion_tunnel_token_env_b64\s*=\s*local\.bastion_tunnel_connector \? base64encode\("TUNNEL_TOKEN=\$\{cloudflare_zero_trust_tunnel_cloudflared\.web\.tunnel_token\}\\n"\) : ""\s*$', "the token env value")
one(r'^\s*bastion_connector_sh\s*=\s*file\("\$\{path\.module\}/bastion-connector\.sh"\)\s*$', "the connector script value (raw)")
one(r'^\s*bastion_connector_origin_elems\s*=\s*join\(", ", \[for o in local\.bastion_connector_origins : replace\(o, ":", " \. "\)\]\)\s*$', "the origin elements value")
one(r'^\s*bastion_deploy_origin\s*=\s*local\.bastion_deploy_origin\s*$', "the deploy target value")
one(r'^\s*bastion_deploy_origin\s*=\s*join\("", \[for k, h in var\.web_hosts : "\$\{h\.private_ip\}:9443" if k == "%s"\]\)\s*$' % __import__("os").environ["DEPLOY_KEY"], "the deploy target local")
one(r'^\s*bastion_betterstack_ingest_host\s*=\s*regex\("\^https://\(\[a-z0-9\.-\]\+\)/\$", local\.bastion_betterstack_ingest_url\)\[0\]\s*$', "the Logs host local")
# (#13414, CTO ruling A) The raw-script precondition: its whole condition text exactly once, and its path map is
# exactly SCRIPTS under /usr/local/sbin (whitespace-collapsed, so terraform fmt's alignment does not matter).
import os
flat = " ".join(src.split())
pc = re.findall(r'condition = nonsensitive\(alltrue\(\[for p, f in merge\(\{ (.*?) \}, local\.bastion_tunnel_connector \? \{ "/usr/local/sbin/bastion-connector\.sh" = "bastion-connector\.sh" \} : \{\}\) : try\(one\(\[for w in yamldecode\(local\.bastion_user_data_plain\)\.write_files : toset\(keys\(w\)\) == toset\(\["path", "content", "owner", "permissions"\]\) && w\.content == file\("\$\{path\.module\}/\$\{f\}"\) if w\.path == p\]\) == true, false\)\]\)\)', flat)
assert len(pc) == 1, "the raw-script precondition: %d occurrences" % len(pc)
pairs = re.findall(r'"([^"]+)" = "([^"]+)"', pc[0])
want = {"/usr/local/sbin/" + s: s for s in os.environ["SCRIPTS"].split()}
assert " ".join('"%s" = "%s"' % kv for kv in pairs) == pc[0] and dict(pairs) == want and len(pairs) == len(want), "the precondition path map %r is not SCRIPTS %r" % (pairs, sorted(want))
PY2
}
tfpin "$TF"; TFPIN_RC=$?
cases=$((cases + 1))
if [[ "$TFPIN_RC" -eq 0 ]]; then pass "budget: bastion.tf ships user_data = local.bastion_user_data = base64gzip(the one templatefile), capped by its precondition, with the inputs this suite renders"
else fail "budget: bastion.tf pins" "$(cat "$WORK/tfpin.out")"; fi
tfpin_mut() { # <label> <from> <to>: an edit to a copy of bastion.tf the pins must name
  cases=$((cases + 1))
  if ! mutate "$TF" "$WORK/tfpin.tf" "$2" "$3" > "$WORK/m.out"; then fail "budget mutant: $1 (did not land)" "$(cat "$WORK/m.out")"; return; fi
  if tfpin "$WORK/tfpin.tf"; then fail "budget mutant: $1 is NOT caught"; else pass "budget mutant: $1 is caught"; fi
}
tfpin_mut "user_data back to the raw render" 'user_data = local.bastion_user_data' 'user_data = local.bastion_user_data_plain'
tfpin_mut "the stored local loses base64gzip" 'bastion_user_data = base64gzip(local.bastion_user_data_plain)' 'bastion_user_data = base64encode(local.bastion_user_data_plain)'
tfpin_mut "the cap precondition raised" 'length(local.bastion_user_data) <= 32768 &&' 'length(local.bastion_user_data) <= 65536 &&'
tfpin_mut "a template input this suite does not render" '    bastion_betterstack_ingest_host = local.bastion_betterstack_ingest_host
' '    bastion_betterstack_ingest_host = local.bastion_betterstack_ingest_host
    extra_input                     = "x"
'
tfpin_mut "the kernel-marker key bakes the collector" 'file("${path.module}/bastion-kernel-marker.sh")' 'file("${path.module}/host-kernel-marker.sh")'
tfpin_mut "the env file bakes the bare host" 'LOGS_INGEST_URL=${local.bastion_betterstack_ingest_url}' 'LOGS_INGEST_URL=${local.bastion_betterstack_ingest_host}'
tfpin_mut "the egress Logs host is the Sentry host" '    bastion_betterstack_ingest_host = local.bastion_betterstack_ingest_host' '    bastion_betterstack_ingest_host = local.sentry_dsn_parts.host'
tfpin_mut "the Logs host local reads another URL" 'local.bastion_betterstack_ingest_url)[0]' 'local.git_data_betterstack_ingest_url)[0]'
# (#13414, CTO ruling A) The raw-script precondition deleted, weakened, or missing a SCRIPTS path.
PC_BLOCK="$(python3 -c 'import re, sys; m = re.findall(r"\n    precondition \{\n      condition = nonsensitive\(alltrue\(\[for p, f in merge\(\{\n.*?\n    \}\n", open(sys.argv[1]).read(), re.S); print(m[0] if len(m) == 1 else "<%d raw-script precondition blocks>" % len(m), end="")' "$TF")"
tfpin_mut "the raw-script precondition deleted" "$PC_BLOCK" '
'
tfpin_mut "the raw-script precondition falls back to true" '== true, false)]))' '== true, true)]))'
tfpin_mut "the raw-script precondition drops the kernel-marker path" '        "/usr/local/sbin/bastion-kernel-marker.sh" = "bastion-kernel-marker.sh"
' ''
tfpin_mut "the raw-script precondition drops the jump-log path" '        "/usr/local/sbin/bastion-jump-log.sh"      = "bastion-jump-log.sh"
' ''
tfpin_mut "the jump-log key bakes the kernel marker" 'file("${path.module}/bastion-jump-log.sh")' 'file("${path.module}/bastion-kernel-marker.sh")'
# Anti-vacuity: the precondition's condition, lifted verbatim from bastion.tf (with this suite's render as
# local.bastion_user_data_plain and the repo scripts beside it), is true on the real render and false on two
# broken ones. tfpin pins the same text, so the lifted condition is the shipped one.
pc_eval() { # <render.yml>: prints terraform's value of the lifted condition
  local d="$WORK/pc" s; rm -rf "$d"; mkdir -p "$d"
  for s in "${SCRIPTS[@]}" bastion-connector.sh; do ln -s "$DIR/$s" "$d/$s"; done
  python3 - "$TF" "$1" "$d/main.tf" "${PC_CONN:-false}" <<'PY2' || return 2
import re, sys
m = re.findall(r"^\s*condition\s*=\s*(nonsensitive\(alltrue\(\[for p, f in merge\(\{\n.*?, false\)\]\)\))$", open(sys.argv[1]).read(), re.M | re.S)
if len(m) != 1: sys.exit("lift: %d raw-script conditions in bastion.tf" % len(m))
open(sys.argv[3], "w").write('locals {\n  bastion_user_data_plain = sensitive(file("%s"))\n  bastion_tunnel_connector = %s\n  ok = %s\n}\n' % (sys.argv[2], sys.argv[4], m[0]))
PY2
  printf 'local.ok\n' | terraform -chdir="$d" console 2>&1
}
pc_row() { # <label> <want true|false> <render.yml>
  local out; cases=$((cases + 1)); out="$(pc_eval "$3")"
  if [[ "$out" == "$2" ]]; then pass "precondition: $1 is $2"; else fail "precondition: $1 (want $2)" "$out"; fi
}
pc_row "the lifted raw-script condition over the real render" true "$WORK/real.yml"
# (#12867 C-a) With the connector on, the map gains bastion-connector.sh: true on the on render, false on the off
# render (no connector script there).
body "$WORK/on.raw" > "$WORK/on.yml"
PC_CONN=true pc_row "the lifted raw-script condition over the connector-on render" true "$WORK/on.yml"
PC_CONN=true pc_row "the lifted raw-script condition (connector on) over the off render" false "$WORK/real.yml"
pc_mut() { # <label> <from> <to>: a template edit the lifted condition must read as false
  local n; n="pc$((cases + 1))"
  if ! mutate "$TPL" "$WORK/$n.yml" "$2" "$3" > "$WORK/m.out"; then cases=$((cases + 1)); fail "precondition: $1 (did not land)" "$(cat "$WORK/m.out")"; return; fi
  render "$WORK/$n.yml" "$EGRESS_SH" "$WORK/$n.raw"; body "$WORK/$n.raw" > "$WORK/$n.out.yml"
  pc_row "$1" false "$WORK/$n.out.yml"
}
pc_mut "the lifted condition over a render with the egress script base64-encoded" '  - path: /usr/local/sbin/bastion-egress.sh
    content: |
      ${indent(6, bastion_egress_sh)}
' '  - path: /usr/local/sbin/bastion-egress.sh
    encoding: b64
    content: ${base64encode(bastion_egress_sh)}
'
pc_mut "the lifted condition over a render whose egress entry carries a source: key" "    permissions: '0755'
  - path: /etc/systemd/system/bastion-egress.service
" "    permissions: '0755'
    source: {uri: \"https://example.invalid/x\"}
  - path: /etc/systemd/system/bastion-egress.service
"
# (B16) The bastion's Logs token variable: sensitive and with NO default (T4; hr-tf-variable-no-operator-mint-default).
tokvar() { python3 - "$1" > "$WORK/tokvar.out" 2>&1 <<'PY2'
import re, sys
src = open(sys.argv[1]).read()
m = re.search(r'^variable "bastion_betterstack_logs_token" \{\n(.*?)^\}', src, re.M | re.S)
assert m, "the variable block is missing"
body = "\n".join(l for l in m.group(1).splitlines() if not l.lstrip().startswith("#"))
attrs = sorted(re.findall(r"^\s*([a-z_]+)\s*=", body, re.M))
assert attrs == ["description", "sensitive", "type"], "attributes read %s" % attrs
assert re.search(r"^\s*sensitive\s*=\s*true\s*$", body, re.M), "sensitive is not true"
assert re.search(r"^\s*type\s*=\s*string\s*$", body, re.M), "type is not string"
PY2
}
VARS_TF="$DIR/variables.tf"
cases=$((cases + 1))
if tokvar "$VARS_TF"; then pass "variables: bastion_betterstack_logs_token is a sensitive string with no default"
else fail "variables: bastion_betterstack_logs_token" "$(cat "$WORK/tokvar.out")"; fi
tokvar_mut() { # <label> <from> <to>
  cases=$((cases + 1))
  if ! mutate "$VARS_TF" "$WORK/tokvar.tf" "$2" "$3" > "$WORK/m.out"; then fail "variables mutant: $1 (did not land)" "$(cat "$WORK/m.out")"; return; fi
  if tokvar "$WORK/tokvar.tf"; then fail "variables mutant: $1 is NOT caught"; else pass "variables mutant: $1 is caught"; fi
}
tokvar_mut "sensitive = false" '  sensitive   = true
}

variable "host_proxy_tls_enabled"' '  sensitive   = false
}

variable "host_proxy_tls_enabled"'
tokvar_mut "a default added" '  sensitive   = true
}

variable "host_proxy_tls_enabled"' '  sensitive   = true
  default     = ""
}

variable "host_proxy_tls_enabled"'
head -c 40000 /dev/zero | tr '\0' 'x' > "$WORK/b1"; budget_row "1: a render over the cap" RED "$WORK/b1"
: > "$WORK/b2"; budget_row "2: an empty render" RED "$WORK/b2"
head -c 32769 /dev/zero | tr '\0' 'x' > "$WORK/b3"; budget_row "3: one byte over the cap" RED "$WORK/b3"
head -c 32767 /dev/zero | tr '\0' 'x' > "$WORK/b4"; budget_row "H2: one byte under the cap" PASS "$WORK/b4"
cases=$((cases + 1))
if ( wc() { echo 0; }; ! budget_ok "$WORK/real.yml" ); then pass "budget H1: a measurement that returns 0 is RED, never a pass"; else fail "budget H1: a zero measurement passed"; fi

echo
# 456 unconditional rows (427 before #12867 C-a's 29 CONNECTOR, Guard 1 directive, JUMP holder and lifted-condition
# rows; 406 before #12867 J-log's 21: its script-bytes, render, tfpin, egress J2 and first-run rows; 399 before review round 2: 4 lint rows, 2 auto-restart rows and a mutant; 387 before round 1: 12 lint, heartbeat and bootcmd rows; 386 before #12867 PR B's G1-8b, a socket masked without being disabled; 360 before its heartbeat ssh arms: 19 rows and 7 mutants; 317 before PR B's egress
# connector/jump, SSHD, JUMP and pin rows; 309 before #12867's grace-boundary row, its review round's six timer-pin rows and grace-361
# control; 288 before #13414's second review round, CTO rulings A-C: six script-byte classes, the
# template-expression trio, six writer rows, three precondition pins and its three lifted-condition rows; 282 before its
# first: two script-byte mutants, the template-directive pair, the key and installed-script runcmd mutants; 270 before #13414's seven SCRIPT BYTES rows and five raw-script render rows; 223 before
# #13157's kernel-marker, egress-25/26 and stored-budget rows; 246 before its review
# round 1: egress 27, the heartbeat PATH/export rows, the value pins and the first-post journal reads), plus row 7's two where an nft checker could prove it discriminates (a leg
# without nft skips them loudly; a CI leg WITH an undiscriminating nft fails row 7 instead), plus the connector-on
# baseline's nft -c row under the same condition. +5 (CTO Q1): the connector-on stored budget row and the four
# prose-block mutants (P1-P4). +2 (#13782 D4): the connector-on webhook TLS trust-anchor row and its deferred mutant. +2 (#13782 review F5): the rehearsal render-key parity row and its mutant.
# +7 (#12867 J-b2 R11/U7): live freeze check, bastion+drifted lock RED, co-updated lock+vars RED, mutated ci_ssh RED, non-bastion lock/ci_ssh inert PASS, unreadable holder RED.
# +2 (#10582 G1b PR-C review): R11 ci_ssh_pubkey index-flip RED + /* ... */ comment-wrapped decoy RED.
# +42 (#13918): 28 connector-unit sandboxing rows (12 per-directive mutants, the [Unit] move, three drop-in paths, ten
# that undo the four in place, two must-PASS), 9 probe/lock parity rows and 5 holders-lock expression rows.
# +5 (#12868 PR 1): the env file without DEPLOY_ORIGIN, and the boot block's record row with its three mutants.
# +87 (#14823 + review hardening): 22 EG_RED/CF-H smuggling rows, 32 egress 28 dynamic/boundary/NUL/bad_answer/SKIP-CF rows,
# 5 Guard 1 connector-off leak mutants, 9 connector-on egresswhy/cf_reads/tok_ok rows, 19 CN_RED/sh cf-bootstrap rows, plus +3*NFT_RAN connector-on/tamper nft -c rows.
# +84 (#14931): 83 Guard 5 soleur-cloudflared.service hardening/parser-evasion/companion-bypass/closed-allowlist RED rows + 1 Guard 5 H1 neutered-validator row.
# NFT_RAN is re-bound here so the floor block stands alone (guard-vacuity-floor mutates only this block).
NFT_RAN="${NFT_RAN:-0}"
MIN_CASES=$((692 + 6 * NFT_RAN))
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'bastion: FAIL (only %d assertions ran; floor %d)\n' "$cases" "$MIN_CASES" >&2; exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf 'bastion: FAIL (accounting: passes+fails=%d != cases=%d)\n' "$((passes + fails))" "$cases" >&2; exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'bastion: FAIL (%d of %d assertions failed)\n' "$fails" "$cases" >&2; exit 1
fi
printf 'bastion: PASS (%d assertions, 0 failed)\n' "$cases"
