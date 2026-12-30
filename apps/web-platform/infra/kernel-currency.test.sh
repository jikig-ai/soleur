#!/usr/bin/env bash
# Suite for first-boot kernel currency on web hosts (#12008, ADR-326).
#
# PROPERTY. A web host born by create or replace installs the archive's generic kernel inside the
# bounded apt block, and the runcmd item RIGHT AFTER that block reboots it ONCE onto that kernel,
# before any item that is not safe to run twice (Doppler, docker, /mnt/data, LUKS). The reboot
# removes cloud-init's scripts_user semaphore so runcmd re-runs from item 1 on the new kernel; a
# root-disk marker makes a second mismatch a named fatal (stage=kernel_settle), never a loop.
#
# INSTRUMENT. cloud-init.yml is a templatefile() source, so the suite renders it through terraform
# (the `$${…}` escapes exist only in the render), parses the YAML, and extracts runcmd item 1 (the
# _emit/on_err/trap arm) JOINED with the settle item. All runcmd items run in ONE /bin/sh, so that
# join is the real execution context of the settle item. Host paths are rewritten into a sandbox;
# dpkg-query, uname, reboot, sleep, curl and docker are PATH stubs that refuse argv they were not
# taught. Every kernel string is SYNTHESIZED (0.0.0-N-generic): no real version appears here (ADR-322).
#
# ANTI-VACUITY. `cases` moves at the CALL SITE of every assertion helper, independently of
# pass()/fail(); the floor and the passes+fails==cases identity are reported by printf + exit 1,
# never through fail() (ADR-193).
set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/cloud-init.yml"
BOOT="$DIR/soleur-host-bootstrap.sh"
TRAIL="$DIR/scripts/fresh-host-boot-trail.sh"
WF="$DIR/../../../.github/workflows/apply-web-platform-infra.yml"
# #12866: the bastion birth's body (reusable; its caller job sits in $WF).
BWF="$DIR/../../../.github/workflows/bastion-host-create.yml"
# #12879: the bastion replace's body (reusable; its caller job sits in $WF).
BRWF="$DIR/../../../.github/workflows/bastion-host-replace.yml"

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '[ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '[FAIL] %s\n' "$1" >&2; }

# INSTRUMENT SELF-TEST: drive both verdict helpers once; refuse to continue unless both counters moved.
pass "instrument self-test (pass)"
fail "instrument self-test (fail) - EXPECTED, subtracted below"
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: self-test left passes=%d fails=%d, expected 1/1.\n' "$passes" "$fails" >&2
  exit 2
fi
passes=0
fails=0

eq() { # <name> <actual> <expected>
  cases=$((cases + 1))
  if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (got [$2], want [$3])"; fi
}
ok() { # <name> <rc>: 0 = holds
  cases=$((cases + 1))
  if [[ "$2" -eq 0 ]]; then pass "$1"; else fail "$1"; fi
}

ST_P="$passes"; ST_F="$fails"; ST_C="$cases"
{
  eq "selftest eq (must fail)" a b
  ok "selftest ok (must fail)" 1
  eq "selftest eq (must pass)" a a
  ok "selftest ok (must pass)" 0
} > /dev/null 2>&1
if [[ "$fails" -ne $((ST_F + 2)) || "$passes" -ne $((ST_P + 2)) || "$cases" -ne $((ST_C + 4)) ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: eq/ok self-test left passes=%d fails=%d cases=%d, expected +2/+2/+4.\n' "$passes" "$fails" "$cases" >&2
  exit 2
fi
passes="$ST_P"; fails="$ST_F"; cases="$ST_C"

harness() { printf '[HARNESS] %s\n' "$1" >&2; exit 2; }
for f in "$SRC" "$BOOT" "$TRAIL" "$WF" "$BWF"; do [[ -f "$f" ]] || harness "missing $f"; done

WORK="$(mktemp -d "${TMPDIR}/kernel-currency.XXXXXXXX")" || harness "mktemp failed"
trap 'rm -rf "${WORK:?}"' EXIT

# ── Budget rows (pure text; no render needed) ─────────────────────────────────────────────────
# The host's boot window and the trail's deadline move TOGETHER (deadline = window + 60 s), and the
# trail's worst case fits each job's timeout-minutes. Worst case, from the trail's own literals: the
# deadline applies until cloud_init_complete is seen, then CC_GRACE more, plus one more iteration
# (sleep + the curl --max-time bound). PRE_POLL_S is the create job's own declared pre-poll budget
# (digest ~1m + preflight pull ~3m + plan ~2m + apply ~5m, the comment above its timeout-minutes);
# a replace also destroys first, so it is given one more minute.
W=$(sed -n 's/^SOLEUR_FRESH_BOOT_WINDOW_SECONDS=\([0-9][0-9]*\)$/\1/p' "$BOOT" | head -1)
D=$(sed -n 's/^BOOT_TRAIL_DEADLINE_S=\([0-9][0-9]*\)$/\1/p' "$TRAIL" | head -1)
G=$(sed -n 's/^CC_GRACE="\${SOLEUR_BOOT_TRAIL_CC_GRACE:-\([0-9][0-9]*\)}"$/\1/p' "$TRAIL" | head -1)
SL=$(sed -n 's/^  sleep \([0-9][0-9]*\)$/\1/p' "$TRAIL" | head -1)
CM=$(sed -n 's/.*curl --disable --noproxy .\*. -s --max-time \([0-9][0-9]*\) -G .*/\1/p' "$TRAIL" | head -1)
RQ=$(sed -n 's/.*curl --disable --noproxy .\*. -s --max-time \([0-9][0-9]*\) -o "\$tmp".*/\1/p' "$TRAIL" | head -1)
job_timeout() { awk -v j="  $1:" '$0==j{f=1;next} f&&/^  [a-z_]+:$/{exit} f&&/^    timeout-minutes: [0-9]+$/{print $2; exit}' "${2:-$WF}"; }
TC=$(job_timeout web_host_create); TR=$(job_timeout web_host_replace)
# The bastion route reads the trail in STRICT mode, whose deadline is its own literal (the bastion
# has no SOLEUR_FRESH_BOOT_WINDOW_SECONDS; a slow-mirror apt retry boot needs more than 1200 s).
# Fail closed when it is absent: a budget over a guessed deadline proves nothing.
TB=$(job_timeout bastion_host_create "$BWF")
TBR=$(job_timeout bastion_host_replace "$BRWF")
DS=$(sed -n 's/^BOOT_TRAIL_STRICT_DEADLINE_S=\([0-9][0-9]*\)$/\1/p' "$TRAIL" | head -1)
for v in W D G SL CM RQ TC TR TB TBR DS; do [[ "${!v}" =~ ^[0-9]+$ ]] || harness "budget operand $v unreadable ('${!v}')"; done
eq "budget: trail deadline = host boot window + 60 s (moved together)" "$D" "$((W + 60))"
ok "budget: the boot window covers the settle reboot (>= 1140 s)" "$([[ "$W" -ge 1140 ]]; echo $?)"
grep -qF 'DEADLINE=$(( SECONDS + BOOT_TRAIL_DEADLINE_S ))' "$TRAIL"; ok "budget: the poll deadline is computed from BOOT_TRAIL_DEADLINE_S" $?
grep -qF 'within ${BOOT_TRAIL_DEADLINE_S}s' "$TRAIL" && ! grep -qE 'within [0-9]+s \(the host' "$TRAIL"
ok "budget: the timeout ::error:: names the deadline variable, not a stale literal" $?
grep -qF "SOLEUR_FRESH_BOOT_WINDOW_SECONDS is ${W})" "$TRAIL"; ok "budget: the timeout ::error:: quotes the host's current window ($W s)" $?
PRE_POLL_S=660
# Upper bound: the sum of every bounded wait the trail can make, whichever terminal it reaches (the
# deadline, the grace window, a late iteration on each, and its three server-side origin_query reads).
WORST=$((D + G + 2 * (SL + CM) + 3 * RQ))
ok "budget: create worst case ($((PRE_POLL_S + WORST)) s) fits timeout-minutes $TC" "$([[ $((PRE_POLL_S + WORST)) -le $((TC * 60)) ]]; echo $?)"
# The connector guard runs twice before the apply (plan step and stock step), four reads of about 80 s at most each: the
# census, the Hetzner server, the 72 h id and (#13918 V-4) the 90-day id.
WORST_W=$((PRE_POLL_S + 60 + 2 * 4 * 80 + WORST))
ok "budget: replace worst case ($WORST_W s) fits timeout-minutes $TR" "$(if [[ "$WORST_W" -le $((TR * 60)) ]]; then echo 0; else echo 1; fi)"
# Bastion (#12866): no digest or image pull, so the web create's PRE_POLL_S is an upper bound for
# init + plan + stock + apply; +60 s for the power-off lookup, the poweroff call and the #12879
# comment, all of which run INSIDE the verify step and must finish before the job is killed.
WORST_B=$((DS + G + 2 * (SL + CM) + 3 * RQ))
ok "budget: bastion strict deadline ($DS s) is at least the web deadline ($D s)" "$([[ "$DS" -ge "$D" ]]; echo $?)"
ok "budget: bastion birth worst case ($((PRE_POLL_S + 60 + WORST_B)) s) fits timeout-minutes $TB" "$([[ $((PRE_POLL_S + 60 + WORST_B)) -le $((TB * 60)) ]]; echo $?)"
# Bastion replace (#12879): the birth's budget plus 60 s for the destroy that precedes the create, plus the connector
# check after READY (#12868 PR 1), whose own timeout-minutes bounds it, plus the two connector-guard runs before the
# apply: a bastion target makes three reads of about 80 s at most (census, Hetzner server, 72 h id).
CNM=$(awk '/^        id: connector$/{f=1;next} f&&/^      - name:/{exit} f&&/^        timeout-minutes: [0-9]+$/{print $2; exit}' "$BRWF")
[[ "$CNM" =~ ^[0-9]+$ ]] || harness "budget operand CNM unreadable ('$CNM')"
WORST_R=$((PRE_POLL_S + 60 + 60 + 2 * 3 * 80 + WORST_B + CNM * 60))
ok "budget: bastion replace worst case ($WORST_R s, $CNM min of it the connector check) fits timeout-minutes $TBR" "$(if [[ "$WORST_R" -le $((TBR * 60)) ]]; then echo 0; else echo 1; fi)"
# The check's own worst case (its header): reads until the poll limit, a gap and a read, the settle and a read, a gap and a read.
CNL="$DIR/../../../scripts/lib/bastion-boot-verify.sh"
read -r CP CGAP CSET < <(sed -nE 's/^_BBV_CN_POLL_S=([0-9]+) _BBV_CN_TRIES=[0-9]+ _BBV_CN_GAP_S=([0-9]+) _BBV_CN_SETTLE_S=([0-9]+)$/\1 \2 \3/p' "$CNL")
read -r CEV CID < <(sed -nE 's/^_BBV_CN_EVENTS_S=([0-9]+) _BBV_CN_ID_S=([0-9]+)$/\1 \2/p' "$CNL")
for v in CP CGAP CSET CEV CID; do [[ "${!v}" =~ ^[0-9]+$ ]] || harness "budget operand $v unreadable ('${!v}')"; done
CNW=$((CP + CGAP + CSET + CGAP + 3 * (CEV + CID)))
ok "budget: the connector check's worst case ($CNW s) ends before its step's $CNM min" "$(if [[ "$CNW" -lt $((CNM * 60)) ]]; then echo 0; else echo 1; fi)"
ok "budget: the replace job's timeout is the birth's plus one destroy minute ($TB + 1 = $TBR)" "$(if [[ "$TBR" -eq $((TB + 1)) ]]; then echo 0; else echo 1; fi)"

# ── Raw-template structural rows ───────────────────────────────────────────────────────────────
SEM_PATH=/var/lib/cloud/instance/sem/config_scripts_user
eq "structural: the scripts_user semaphore path appears exactly once in cloud-init.yml" "$(grep -cF "$SEM_PATH" "$SRC")" 1
eq "structural: no top-level power_state: key" "$(grep -cE '^power_state:' "$SRC")" 0
eq "structural: no top-level packages: key (#6090: apt stays in instrumented runcmd)" "$(grep -cE '^(packages|package_update|package_upgrade|package_reboot_if_required):' "$SRC")" 0
# (#12659) The renders below set web_colocate_inngest and web_tunnel_connector both ways, so those two must be the only
# conditionals: any other %{...} directive, or a ${...} holding an expression, would go unrendered. The
# escapes $${ and %%{ are literal text and not counted.
tmpl_facts() { # < template: one line, "directives=<sorted multiset> expr=<non-identifier interpolations>"
  python3 -I -c '
import re, sys
t = sys.stdin.read()
d = sorted(" ".join(x.split()) for x in re.findall(r"(?<!%)%\{[^}]*\}", t))
e = [x for x in re.findall(r"(?<!\$)\$\{([^}]*)\}", t) if not re.fullmatch(r"[a-z_][a-z0-9_]*", x)]
print("directives=%s expr=%s" % ("|".join(d), "|".join(e)))
'
}
# The extractor splits lines in Python, the host in a shell; the two disagree on these characters.
odd_breaks() { python3 -I -c 'import re, sys; print(len(re.findall("[\r\x0b\x0c\x1c-\x1e\x85\u2028\u2029]", sys.stdin.buffer.read().decode())))'; }
eq "structural: the template has no line break other than newline" "$(odd_breaks < "$SRC")" 0
eq "mutation: each odd line break is seen" "$(printf 'a\rb\vc\fd\x1ce\x1df\x1eg\xc2\x85h\xe2\x80\xa8i\xe2\x80\xa9\n' | odd_breaks)" 9
eq "mutation: an expression interpolation, an escape and a third conditional are told apart" \
  "$(tmpl_facts <<<'${a} ${b ? 1 : 2} $${c d} %{ if x ~} %%{ if y ~}')" "directives=%{ if x ~} expr=b ? 1 : 2"
eq "structural: the settle marker path appears on exactly one non-comment line of cloud-init.yml" "$(grep -vE '^[[:space:]]*#' "$SRC" | grep -cF /var/lib/soleur/kernel-settle)" 1
eq "structural: the template's only conditionals are the two rendered both ways, and every interpolation is a bare name" \
  "$(tmpl_facts < "$SRC")" "directives=%{ endif ~}|%{ endif ~}|%{ if web_colocate_inngest ~}|%{ if web_tunnel_connector ~} expr="
# (#12659) The settle item (K=) and the readiness verdict (KT=) must resolve the kernel target with one expression:
# each assigned once, at the start of its line, equal from `dpkg-query` on after $$ -> $ and without KT's 2>/dev/null.
k_parity() { # <cloud-init.yml text> <bootstrap text>
  local k kt
  k="$(grep -vE '^[[:space:]]*#' <<<"$1" | grep -E '(^|[^A-Za-z0-9_])K=')"
  kt="$(grep -vE '^[[:space:]]*#' <<<"$2" | grep -E '(^|[^A-Za-z0-9_])KT=')"
  printf 'k=%s kt=%s ' "$(grep -c . <<<"$k")" "$(grep -c . <<<"$kt")"
  k="${k//'$$'/'$'}"; kt="${kt/' 2>/dev/null'/}"; k="${k#"${k%%[![:space:]]*}"}"
  if [[ "$k" == 'K=$(dpkg-query '* && "${k#K=}" == "${kt#KT=}" && "$kt" == 'KT='* ]]; then printf same; else printf differ; fi
}
SRC_TEXT="$(< "$SRC")"; BOOT_TEXT="$(< "$BOOT")"
eq "structural: the settle target (K=) and the readiness target (KT=) are one expression" "$(k_parity "$SRC_TEXT" "$BOOT_TEXT")" "k=1 kt=1 same"
# The operands are plain variables: bash 5.2 does not parse an unpaired quote or `$(` inside "$(... "${V/'..'/..}" ...)".
H1='| head -1 | cut -c13-)'; T1='| tail -1 | cut -c13-)'; K_AT='    K=$('; KT_AT='KT=$('; GUARD='[ -n x ] || '
K_TAIL="${SRC_TEXT/"$H1"/"$T1"}"; KT_TAIL="${BOOT_TEXT/"$H1"/"$T1"}"
K_GUARD="${SRC_TEXT/"$K_AT"/"    $GUARD${K_AT#    }"}"; KT_GUARD="${BOOT_TEXT/"$KT_AT"/"$GUARD$KT_AT"}"
eq "mutation: K= resolved with tail -1 is seen" "$(k_parity "$K_TAIL" "$BOOT_TEXT")" "k=1 kt=1 differ"
eq "mutation: a guarded K= is seen" "$(k_parity "$K_GUARD" "$BOOT_TEXT")" "k=1 kt=1 differ"
eq "mutation: a guarded KT= is seen" "$(k_parity "$SRC_TEXT" "$KT_GUARD")" "k=1 kt=1 differ"
eq "mutation: a comment naming K= or KT= changes nothing (must pass)" "$(k_parity "$SRC_TEXT"$'\n# K=x' "$BOOT_TEXT"$'\n# KT=x')" "k=1 kt=1 same"
eq "mutation: KT= resolved with tail -1 is seen" "$(k_parity "$SRC_TEXT" "$KT_TAIL")" "k=1 kt=1 differ"

# ── Render (terraform templatefile) ───────────────────────────────────────────────────────────
if ! command -v terraform >/dev/null 2>&1; then
  if [[ -n "${CI:-}" ]]; then
    printf 'kernel-currency: FAIL (terraform is absent under CI; the render-based half cannot run)\n' >&2; exit 1
  fi
  echo "[skip] terraform not installed locally; render-based rows not executed"
  printf 'kernel-currency: SKIP-PARTIAL (%d assertions, %d failed)\n' "$cases" "$fails"
  [[ "$fails" -eq 0 ]]; exit $?
fi
mkdir -p "$WORK/tf"
DSN="https://pubkey123@o1.ingest.de.sentry.io/4242"
# render <template> <web_colocate_inngest> <web_tunnel_connector>: the console's raw output, on stdout. Bounded: TERM at
# 120 s, KILL 5 s later, so a console that never answers fails the suite instead of hanging it. The image, DSN and
# host name are ones no template hard-codes, so the pins below see a ${name} replaced by a real host's value.
render() {
  printf 'templatefile("%s", { image_name="fixture.invalid/image:v0", fail2ban_sshd_local_b64="x", host_scripts_content_hash="h", tunnel_token="tt", webhook_deploy_secret="w", webhook_deploy_secret_next="", doppler_token="d", sentry_dsn="%s", resend_api_key="r", ci_ssh_public_key_openssh="k", workspaces_volume_id="v", workspaces_luks_fresh_boot_token="lt", webhook_tls_token="wt", registry_endpoint="10.0.1.9:5000", web_colocate_inngest=%s, web_tunnel_connector=%s, host_name="fixture-host", private_ip="10.0.1.3", web_probes_token="t", expected_ip="10.0.1.3", web_host_key="web-2", zot_probe_repo="zr", betterstack_ingest_url="bs", soleur_doppler_token_env_b64="RE9QUExFUl9UT0tFTj1k", zot_pull_user="zot-pull", zot_pull_token="zz" })\n' \
      "$1" "$DSN" "$2" "$3" | timeout -k 5 120 terraform -chdir="$WORK/tf" console
}
render "$SRC" false false > "$WORK/r.raw" 2> "$WORK/r.err" || harness "terraform render failed (rc=$?): $(head -c 400 "$WORK/r.err")"
# (#12659) Both conditionals on, so an item behind either is seen by the rows below; then each alone (production runs
# the connector without the colocated Inngest).
render "$SRC" true true > "$WORK/tt.raw" 2> "$WORK/tt.err" || harness "terraform render (true/true) failed (rc=$?): $(head -c 400 "$WORK/tt.err")"
render "$SRC" false true > "$WORK/ft.raw" 2> "$WORK/ft.err" || harness "terraform render (false/true) failed (rc=$?): $(head -c 400 "$WORK/ft.err")"
render "$SRC" true false > "$WORK/tf.raw" 2> "$WORK/tf.err" || harness "terraform render (true/false) failed (rc=$?): $(head -c 400 "$WORK/tf.err")"
cmp -s "$WORK/r.raw" "$WORK/tt.raw" && harness "the true/true render equals the false/false render (the flags did not reach the template)"

# extract.py <raw-render> <sandbox> <out-script> <out-report>: validates the render as YAML, writes the
# joined item1+settle script with host paths rewritten, and a report of structural facts (key=value).
cat > "$WORK/extract.py" <<'PY'
import hashlib, re, sys, yaml
L = open(sys.argv[1]).read().splitlines()
body = "\n".join(L[1:-1]) if (L and L[0].lstrip().startswith("<<")) else "\n".join(L)
doc = yaml.safe_load(body)
sb, out, rep = sys.argv[2], sys.argv[3], sys.argv[4]
items = doc["runcmd"]
S = [i if isinstance(i, str) else " ".join(i) for i in items]
def one(pred, name):
    hits = [k for k, i in enumerate(S) if pred(i)]
    if len(hits) != 1:
        print("extract: %s matched %d items" % (name, len(hits)), file=sys.stderr); sys.exit(2)
    return hits[0]
i1 = one(lambda i: "STAGE=runcmd_early" in i, "item1")
ia = one(lambda i: "STAGE=apt_install" in i, "apt")
ik = one(lambda i: "STAGE=kernel_settle" in i, "settle")
for need in ("_emit()", "on_err()", "trap on_err EXIT"):
    if need not in S[i1]:
        print("extract: item1 lacks " + need, file=sys.stderr); sys.exit(2)
# A reboot call, in the listed spellings: reboot, shutdown with an r flag, systemctl reboot/soft-reboot/kexec or
# start|isolate reboot.target, init/telinit 6, kexec -e; bare or in a bin directory; the whole call quoted, in a
# substitution or followed by `>`. A word in an echoed or logged string counts too: reword it, or review it here.
REBOOT = re.compile(r"""(?:^|[;&|(\s\x27"`])(?:/(?:usr/(?:local/)?)?s?bin/)?(?:reboot|(?:tel)?init[ \t]+6|kexec[ \t]+-e
  |shutdown[ \t]+(?:[^\s;&|]+[ \t]+)*?(?:-[A-Za-qs-z]*r[A-Za-z]*|--reboot)
  |systemctl[ \t]+(?:-[^\s;&|]+[ \t]+)*(?:soft-reboot|kexec|(?:start|isolate)[ \t]+(?:[^\s;&|]+[ \t]+)*?reboot\.target))(?=[\s;&|)\x27"`>]|$)""", re.M | re.X)
def strip_comments(t):
    return "\n".join(l for l in t.splitlines() if not l.lstrip().startswith("#"))
# The idempotent allowlist: every item before the settle item is one of these, each exactly once.
ALLOW = [
    ("arm", lambda i: "STAGE=runcmd_early" in i and "trap on_err EXIT" in i),
    ("hosts_deny", lambda i: i.lstrip().startswith("for f in /etc/hosts /etc/cloud/templates/hosts.debian.tmpl;")),
    ("networkctl_reload", lambda i: i.startswith("networkctl reload ||")),
    ("sshd_restart", lambda i: i == "systemctl restart sshd"),
    ("apt", lambda i: "STAGE=apt_update" in i and "STAGE=apt_install" in i),
]
pre = S[:ik]
names = []
for i in pre:
    m = [n for n, p in ALLOW if p(i)]
    names.append(m[0] if len(m) == 1 else "UNLISTED:" + i.splitlines()[0][:60])
# The exact text of every pre-settle item (#12659), as a digest: each of them runs twice on a host that settles. A
# whole-line comment is dropped unless it follows a line continuation, where it would change the command.
def pin(t):
    L = t.splitlines()
    kept = [l for n, l in enumerate(L) if not (l.lstrip().startswith("#") and not (n and L[n - 1].endswith("\\")))]
    return hashlib.sha256("\n".join(kept).encode()).hexdigest()[:12]
# Non-idempotent references before the settle item (comments stripped; the arm's on_err cleanup of the
# seed container runs only on a failure path and is removed exactly). `docker` is matched as a command
# word, so the hosts deny's docker.pkg.github.com (a name it blocks) is not a docker call.
forbid = re.compile(r"doppler|\bdocker\b(?![.-])|/mnt/data|luks|cloudflared", re.I)
bad = []
for i in pre:
    t = strip_comments(i).replace("docker rm -f soleur-hostscript-seed >/dev/null 2>&1 || true", "")
    if forbid.search(t):
        bad.append(t.splitlines()[0][:60] if t.strip() else "?")
apt = S[ia]
inst = [l for l in apt.splitlines() if "apt-get install" in l]
settle = S[ik]
def pos(t, s):
    return t.find(s)
with open(rep, "w") as r:
    r.write("settle_after_apt=%d\n" % (1 if ik == ia + 1 else 0))
    r.write("pre_names=%s\n" % ",".join(names))
    r.write("pre_pins=%s\n" % ",".join("%s:%s" % (n, pin(i)) for n, i in zip(names, pre)))
    r.write("pre_forbidden=%d\n" % len(bad))
    r.write("apt_install_lines=%d\n" % len(inst))
    r.write("apt_install_has_kernel=%d\n" % (1 if inst and re.search(r"(^|\s)linux-image-generic(\s|$)", inst[0]) else 0))
    r.write("apt_install_bounded=%d\n" % (1 if inst and "until timeout 300 apt-get install" in inst[0] else 0))
    r.write("apt_install_repairs_dpkg=%d\n" % (1 if inst and re.search(r"; do .*dpkg --configure -a.*; done", inst[0]) else 0))
    r.write("top_power_state=%d\n" % (1 if "power_state" in doc else 0))
    r.write("top_packages=%d\n" % (1 if "packages" in doc else 0))
    r.write("marker_root_disk=%d\n" % (1 if re.search(r"\bM=/var/lib/soleur/kernel-settle;", settle) and not re.search(r"\bM=/run/", settle) else 0))
    tr, rm, rb, em = pos(settle, "trap - EXIT"), pos(settle, "rm -f "), pos(settle, "; reboot "), pos(settle, "kernel_reboot info")
    r.write("order_ok=%d\n" % (1 if -1 not in (tr, rm, rb, em) and em < tr < rm < rb else 0))
    r.write("flags=connector:%d,colocate:%d\n" % (any("cloudflared service install" in strip_comments(i) for i in S), any("inngest-bootstrap.sh" in strip_comments(i) and "EXTRACT_DIR" in i for i in S)))
    r.write("reboot_items=%s\n" % "|".join("settle" if k == ik else i.splitlines()[0][:40] for k, i in enumerate(S) if REBOOT.search(strip_comments(i))))
    r.write("reboots_in_runcmd=%d\n" % sum(len(REBOOT.findall(strip_comments(i))) for i in S))
script = "set -e\n" + S[i1] + "\n" + settle + "\necho __AFTER_SETTLE__\ntrap - EXIT\nexit 0\n"
for p in ("/var/lib/soleur", "/var/lib/cloud/", "/run/"):
    script = script.replace(p, sb + p)
resid = re.findall(r"(?:^|[^A-Za-z0-9_./-])/(?:var/lib/soleur|var/lib/cloud|run)/?", script, re.M)
if resid:
    print("extract: residual host paths after rewrite: %r" % resid[:3], file=sys.stderr); sys.exit(2)
open(out, "w").write(script)
PY
SB="$WORK/sb"
python3 "$WORK/extract.py" "$WORK/r.raw" "$SB" "$WORK/settle.sh" "$WORK/report" || harness "extraction failed"
rv() { sed -n "s/^$1=//p" "${2:-$WORK/report}"; }
python3 "$WORK/extract.py" "$WORK/tt.raw" "$SB" "$WORK/settle-tt.sh" "$WORK/report-tt" || harness "extraction failed (true/true render)"
python3 "$WORK/extract.py" "$WORK/tf.raw" "$SB" "$WORK/settle-tf.sh" "$WORK/report-tf" || harness "extraction failed (true/false render)"
python3 "$WORK/extract.py" "$WORK/ft.raw" "$SB" "$WORK/settle-ft.sh" "$WORK/report-ft" || harness "extraction failed (false/true render)"

eq "structural: the settle item is the runcmd item right after the apt block" "$(rv settle_after_apt)" 1
eq "structural: every item before the settle item is on the idempotent allowlist, in order" "$(rv pre_names)" "arm,hosts_deny,networkctl_reload,sshd_restart,apt"
# (#13782) apt pin updated 53162562eefe -> c080b51595da for stunnel4 in STAGE=apt_install.
eq "structural: the text of every item before the settle item is the reviewed one (a deliberate edit re-pins; the failure prints the new pins)" "$(rv pre_pins)" "arm:a106fc249ce9,hosts_deny:19160012c17c,networkctl_reload:a1edbaf25762,sshd_restart:4a972c1dbd37,apt:c080b51595da"
eq "structural: each flag reaches its own item (neither, colocate only, connector only, both)" "$(rv flags) $(rv flags "$WORK/report-tf") $(rv flags "$WORK/report-ft") $(rv flags "$WORK/report-tt")" "connector:0,colocate:0 connector:0,colocate:1 connector:1,colocate:0 connector:1,colocate:1"
seen=""
for v in tt:true/true tf:true/false ft:false/true; do
  seen="$seen $v"
  eq "structural: the ${v#*:} render reports the same facts as the false/false one" "$(grep -vE '^(reboots_in_runcmd|reboot_items|flags)=' "$WORK/report-${v%%:*}")" "$(grep -vE '^(reboots_in_runcmd|reboot_items|flags)=' "$WORK/report")"
  cmp -s "$WORK/settle.sh" "$WORK/settle-${v%%:*}.sh"; ok "structural: the joined arm + settle script is identical in the ${v#*:} render" $?
  eq "structural: exactly one reboot call (listed spellings) in all of runcmd (${v#*:} render)" "$(rv reboots_in_runcmd "$WORK/report-${v%%:*}")" 1
done
eq "structural: the three other renders are compared, each once" "$seen" " tt:true/true tf:true/false ft:false/true"
eq "structural: no Doppler/docker/mnt-data/LUKS/cloudflared reference before the settle item" "$(rv pre_forbidden)" 0
eq "structural: the apt block has exactly one apt-get install line" "$(rv apt_install_lines)" 1
eq "structural: linux-image-generic is on the bounded install line" "$(rv apt_install_has_kernel)" 1
eq "structural: the install line keeps its timeout bound" "$(rv apt_install_bounded)" 1
eq "structural: the install retry runs dpkg --configure -a before attempt 2" "$(rv apt_install_repairs_dpkg)" 1
eq "structural: rendered doc has no power_state key" "$(rv top_power_state)" 0
eq "structural: rendered doc has no packages key" "$(rv top_packages)" 0
eq "structural: the settle marker lives on the root disk (/var/lib/soleur), never /run" "$(rv marker_root_disk)" 1
eq "structural: settle order is emit kernel_reboot < trap - EXIT < semaphore removal < reboot" "$(rv order_ok)" 1
eq "structural: exactly one reboot call (listed spellings) in all of runcmd" "$(rv reboots_in_runcmd)" 1

# ── Mutation rows over a template copy (#12659): one copy carries every mutation; each must land. The anchors are
# exact template text; a mutation that does not land is a counted failure, so the behaviour rows still run. ──
python3 -I - "$SRC" "$WORK/mut.yml" "$SEM_PATH" <<'PY' > "$WORK/mut.landed" 2>&1
import re, sys
t = open(sys.argv[1]).read()
def edit(a, b):
    global t
    if t.count(a) != 1:
        print("did not land: %r" % a); sys.exit(0)
    t = t.replace(a, b)
edit("    export HOME=/root\n", "    export HOME=/mutant\n")
edit("      for h in ghcr.io ", "      for h in mutant.invalid ")
edit("  - networkctl reload || { printf 'gate=reload' ", "  - networkctl reload || { printf 'gate=mutant' ")
edit("until timeout 240 apt-get update ", "until timeout 241 apt-get update ")
edit("  - systemctl restart sshd\n", "  - systemctl restart sshd\n%{ if web_tunnel_connector ~}\n  - echo mutant\n%{ endif ~}\n")
at = re.compile(r"(?m)^  - ").search(t, t.index(sys.argv[3]))
if not at:
    print("did not land: no runcmd item after settle"); sys.exit(0)
for c in ("/sbin/reboot", "/usr/sbin/reboot>/dev/null", "shutdown --reboot now", "/usr/sbin/shutdown now -fr", "sh -c 'reboot'", "echo `reboot`",
          "init 6", "telinit 6", "kexec -e", "systemctl soft-reboot", "systemctl start reboot.target", "systemctl --no-block kexec",
          "/usr/local/sbin/reboot", "systemctl isolate a reboot.target", "/bin/systemctl reboot", "/usr/bin/reboot",
          "test -e /run/reboot-required", "systemctl status x-reboot", "systemctl mask reboot.target", "cat /var/log/reboot",
          "shutdown -c", "shutdown --poweroff", "kexec-tools -e", "echo init 60"):
    t = t[:at.start()] + '  - "%s"\n' % c + t[at.start():]
open(sys.argv[2], "w").write(t)
print("landed")
PY
eq "mutation: every template mutation landed" "$(cat "$WORK/mut.landed")" landed
: > "$WORK/report-mut"
if [[ -f "$WORK/mut.yml" ]]; then
  if ! render "$WORK/mut.yml" true true > "$WORK/mut.raw" 2> "$WORK/mut.err"; then printf '[mutant] render failed: %s\n' "$(head -c 400 "$WORK/mut.err")" >&2
  elif ! python3 "$WORK/extract.py" "$WORK/mut.raw" "$SB" /dev/null "$WORK/report-mut"; then printf '[mutant] extraction failed\n' >&2; fi
fi
eq "mutation: the settle item and the sixteen reboot spellings are seen, the eight look-alikes are not" "$(rv reboot_items "$WORK/report-mut")" \
  "settle|/usr/bin/reboot|/bin/systemctl reboot|systemctl isolate a reboot.target|/usr/local/sbin/reboot|systemctl --no-block kexec|systemctl start reboot.target|systemctl soft-reboot|kexec -e|telinit 6|init 6|echo \`reboot\`|sh -c 'reboot'|/usr/sbin/shutdown now -fr|shutdown --reboot now|/usr/sbin/reboot>/dev/null|/sbin/reboot"
eq "mutation: a conditional item before settle is seen in the true/true render" "$(rv pre_names "$WORK/report-mut")" "arm,hosts_deny,networkctl_reload,sshd_restart,UNLISTED:echo mutant,apt"
eq "mutation: one changed word moves the arm, hosts_deny, networkctl and apt pins, and sshd_restart's alone stays" \
  "$(grep -Fxf <(rv pre_pins | tr , '\n') <(rv pre_pins "$WORK/report-mut" | tr , '\n') | cut -d: -f1 | paste -sd, -)" "sshd_restart"

# ── Behaviour (stubbed) ────────────────────────────────────────────────────────────────────────
SH="$(command -v dash || command -v sh)"
BIN="$WORK/bin"; mkdir -p "$BIN"
cat > "$BIN/dpkg-query" <<'STUB'
#!/bin/sh
[ "$#" -eq 3 ] && [ "$1" = "-W" ] && [ "$2" = '-f=${Depends}' ] && [ "$3" = "linux-image-generic" ] || { echo "REFUSED dpkg-query $*" >> "$KC_CAP"; exit 64; }
[ "${KC_DPKG_RC:-0}" = 0 ] || exit "$KC_DPKG_RC"
if [ -n "$KC_TARGET" ]; then printf 'linux-image-%s, linux-firmware, intel-microcode' "$KC_TARGET"; else printf 'linux-firmware'; fi
STUB
cat > "$BIN/uname" <<'STUB'
#!/bin/sh
[ "$#" -eq 1 ] && [ "$1" = "-r" ] || { echo "REFUSED uname $*" >> "$KC_CAP"; exit 64; }
printf '%s\n' "$KC_UNAME"
STUB
# reboot: records the state the settle step must have reached BEFORE it (semaphore gone, marker
# written), then either kills its parent shell (a real reboot ends the script) or returns (a reboot
# that never happened, which must end in a named fatal rather than in the next runcmd item).
cat > "$BIN/reboot" <<'STUB'
#!/bin/sh
[ "$#" -eq 0 ] || { echo "REFUSED reboot $*" >> "$KC_CAP"; exit 64; }
s=absent; [ -e "$KC_SEM" ] && s=present
m=absent; [ -e "$KC_MARK" ] && m=present
echo "reboot sem=$s marker=$m" >> "$KC_CAP"
[ "${KC_REBOOT:-kill}" = kill ] || exit 0
# Signal only the sandbox's run.sh: KC_RUN must be this suite's mktemp-nonced run.sh, and the parent's argv must
# carry it. The guard shares the kill's line so the ancestor-signal baseline row pins guard and kill together.
case "${KC_RUN-}" in /*/kernel-currency.????????/run.sh) ;; *) echo "REFUSED reboot bad-KC_RUN" >> "$KC_CAP"; exit 65 ;; esac
c=$(tr '\0' ' ' < "/proc/$PPID/cmdline" 2>/dev/null) || c=; case "$c" in *"$KC_RUN"*) kill -KILL "$PPID" ;; *) echo "REFUSED reboot parent-not-run.sh" >> "$KC_CAP"; exit 65 ;; esac
exit 0
STUB
cat > "$BIN/sleep" <<'STUB'
#!/bin/sh
echo "sleep $*" >> "$KC_CAP"
STUB
cat > "$BIN/curl" <<'STUB'
#!/bin/sh
prev=""
for a in "$@"; do
  if [ "$prev" = "-d" ]; then
    st=$(printf '%s' "$a" | sed -n 's/.*"stage":"\([^"]*\)".*/\1/p'); lv=$(printf '%s' "$a" | sed -n 's/.*"level":"\([^"]*\)".*/\1/p')
    echo "emit $st $lv" >> "$KC_CAP"
  fi
  prev="$a"
done
exit 0
STUB
printf '#!/bin/sh\nexit 0\n' > "$BIN/docker"
chmod +x "$BIN/"*

# run_settle: sets R_RC R_OUT R_EMITS R_REBOOT R_SLEEP R_REFUSED; KC_SETTLE overrides the script text.
run_settle() {
  rm -rf "${SB:?}"; mkdir -p "$SB/var/lib/cloud/instance/sem" "$SB/run"
  local cap="$WORK/cap" sem="$SB/${SEM_PATH#/}" mark="$SB/var/lib/soleur/kernel-settle"
  : > "$cap"
  [[ "${KC_SEM_PRESENT:-1}" == 1 ]] && : > "$sem"
  if [[ "${KC_MARK_PRESENT:-0}" == 1 ]]; then mkdir -p "$SB/var/lib/soleur"; : > "$mark"; fi
  printf '%s' "${KC_SETTLE-$(cat "$WORK/settle.sh")}" > "$WORK/run.sh"
  R_OUT="$(PATH="$BIN:$PATH" KC_CAP="$cap" KC_SEM="$sem" KC_MARK="$mark" KC_TARGET="${KC_TARGET-0.0.0-2-generic}" \
    KC_UNAME="${KC_UNAME:-0.0.0-2-generic}" KC_DPKG_RC="${KC_DPKG_RC:-0}" KC_REBOOT="${KC_REBOOT:-kill}" KC_RUN="$WORK/run.sh" \
    "$SH" "$WORK/run.sh" 2>/dev/null)"; R_RC=$?
  R_EMITS="$(sed -n 's/^emit \(.*\)$/\1/p' "$cap" | paste -sd';' -)"
  R_REBOOT="$(grep '^reboot ' "$cap" | paste -sd';' -)"
  R_SLEEP="$(grep -c '^sleep 600$' "$cap" || true)"
  R_REFUSED="$(grep -F 'REFUSED ' "$cap" | paste -sd';' -)"
  R_SEM=absent; [[ -e "$sem" ]] && R_SEM=present
  R_MARK=absent; [[ -e "$mark" ]] && R_MARK=present
  R_AFTER=0; [[ "$R_OUT" == *__AFTER_SETTLE__* ]] && R_AFTER=1
  R_WHY="$(cat "$SB/run/soleur-stage-detail" 2>/dev/null || true)"
}
# summary line the cases compare against (one string per case keeps every field in one assertion).
summ() { printf 'rc=%s after=%s emits=[%s] reboot=[%s] sleep600=%s sem=%s marker=%s refused=[%s] detail=[%s]' \
  "$R_RC" "$R_AFTER" "$R_EMITS" "$R_REBOOT" "$R_SLEEP" "$R_SEM" "$R_MARK" "$R_REFUSED" "$R_WHY"; }

FATAL_SETTLE="runcmd_start info;kernel_settle fatal"
case_match()      { KC_TARGET=0.0.0-2-generic KC_UNAME=0.0.0-2-generic run_settle; summ; }
case_reboot()     { KC_TARGET=0.0.0-2-generic KC_UNAME=0.0.0-1-generic run_settle; summ; }
case_second()     { KC_TARGET=0.0.0-2-generic KC_UNAME=0.0.0-1-generic KC_MARK_PRESENT=1 run_settle; summ; }
case_settled()    { KC_TARGET=0.0.0-2-generic KC_UNAME=0.0.0-2-generic KC_MARK_PRESENT=1 run_settle; summ; }
case_unreadable() { KC_DPKG_RC=1 KC_UNAME=0.0.0-1-generic run_settle; summ; }
case_empty()      { KC_TARGET='' KC_UNAME=0.0.0-1-generic run_settle; summ; }
case_nosem()      { KC_TARGET=0.0.0-2-generic KC_UNAME=0.0.0-1-generic KC_SEM_PRESENT=0 run_settle; summ; }
case_stuck()      { KC_TARGET=0.0.0-2-generic KC_UNAME=0.0.0-1-generic KC_REBOOT=return run_settle; summ; }

W_MATCH="rc=0 after=1 emits=[runcmd_start info] reboot=[] sleep600=0 sem=present marker=absent refused=[] detail=[]"
W_SETTLED="rc=0 after=1 emits=[runcmd_start info] reboot=[] sleep600=0 sem=present marker=present refused=[] detail=[]"
W_REBOOT="rc=137 after=0 emits=[runcmd_start info;kernel_reboot info] reboot=[reboot sem=absent marker=present] sleep600=0 sem=absent marker=present refused=[] detail=[]"
W_SECOND="rc=1 after=0 emits=[$FATAL_SETTLE] reboot=[] sleep600=0 sem=present marker=present refused=[] detail=[why=second_mismatch]"
W_UNREAD="rc=1 after=0 emits=[$FATAL_SETTLE] reboot=[] sleep600=0 sem=present marker=absent refused=[] detail=[why=no_target]"
W_NOSEM="rc=1 after=0 emits=[$FATAL_SETTLE] reboot=[] sleep600=0 sem=absent marker=absent refused=[] detail=[why=no_semaphore]"
W_STUCK="rc=1 after=0 emits=[runcmd_start info;kernel_reboot info;kernel_settle fatal] reboot=[reboot sem=absent marker=present] sleep600=1 sem=absent marker=present refused=[] detail=[why=reboot_returned]"

eq "behaviour: running kernel = target -> no reboot, runcmd continues, no marker" "$(case_match)" "$W_MATCH"
eq "behaviour: mismatch, first pass -> marker, kernel_reboot info, semaphore removed BEFORE one reboot" "$(case_reboot)" "$W_REBOOT"
eq "behaviour: mismatch on the second pass (marker present) -> named fatal, no reboot" "$(case_second)" "$W_SECOND"
eq "behaviour: second pass on the target kernel (marker present) -> no reboot, runcmd continues" "$(case_settled)" "$W_SETTLED"
eq "behaviour: unreadable dpkg -> named fatal, no reboot" "$(case_unreadable)" "$W_UNREAD"
eq "behaviour: meta package with no linux-image dependency -> named fatal, no reboot" "$(case_empty)" "$W_UNREAD"
eq "behaviour: semaphore absent (cloud-init renamed it) -> named fatal, no reboot, no marker" "$(case_nosem)" "$W_NOSEM"
eq "behaviour: reboot returned without rebooting -> waits, then named fatal, never the next item" "$(case_stuck)" "$W_STUCK"

# ── Mutation rows (Guard 2) over the joined script ────────────────────────────────────────────
REAL="$(cat "$WORK/settle.sh")"
MUTATION_ROWS=0
mut_row() { # <name> <case-fn> <want> <from> <to>
  local name="$1" fn="$2" want="$3" from="$4" to="$5" mutated got
  MUTATION_ROWS=$((MUTATION_ROWS + 1))
  mutated="${REAL/"$from"/"$to"}"
  if [[ "$mutated" == "$REAL" ]]; then cases=$((cases + 1)); fail "mutation: $name did not land"; return; fi
  got="$(KC_SETTLE="$mutated" "$fn")"
  cases=$((cases + 1))
  if [[ "$got" != "$want" ]]; then pass "mutation: $name is caught by $fn"; else fail "mutation: $name SURVIVED $fn"; fi
}
mut_row "marker ignored (always reboot on mismatch)" case_second "$W_SECOND" "[ ! -e \$M ] || { printf 'why=second_mismatch' > \$D; exit 1; }" ''
mut_row "semaphore-exists guard dropped" case_nosem "$W_NOSEM" "[ -f \$S ] || { printf 'why=no_semaphore' > \$D; exit 1; }" ''
mut_row "empty target treated as a match" case_empty "$W_UNREAD" "[ -n \"\$K\" ] || { printf 'why=no_target' > \$D; exit 1; }" ':'
mut_row "post-reboot fatal dropped (stuck reboot falls through)" case_stuck "$W_STUCK" '> $D; on_err' '> $D'
mut_row "semaphore not removed" case_reboot "$W_REBOOT" 'rm -f $S || on_err; ' ''
mut_row "marker not written" case_reboot "$W_REBOOT" ': > $M' ':'

echo
# #12659: re-measured; 40 ran on a floor of 36 before
MIN_CASES=68
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'kernel-currency: FAIL (only %d assertions ran; floor %d - the suite may have been truncated)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$MUTATION_ROWS" -ne 6 ]]; then
  printf 'kernel-currency: FAIL (%d mutation rows ran, expected exactly 6)\n' "$MUTATION_ROWS" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf 'kernel-currency: FAIL (accounting: passes+fails=%d != cases=%d; a verdict helper was neutered)\n' "$((passes + fails))" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'kernel-currency: FAIL (%d of %d assertions failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf 'kernel-currency: PASS (%d assertions, 0 failed)\n' "$cases"
