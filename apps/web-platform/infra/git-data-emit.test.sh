#!/usr/bin/env bash
#
# (#6982) Behavioural tests for /usr/local/bin/git-data-emit.
#
# WHY BEHAVIOURAL AND NOT STATIC. git-data-luks.test.sh already carries the static
# drift-guards (the emitter exists, reads the baked DSN, the traps carry the rc guard).
# Those cannot answer the question the CLO panel actually raised: does a repo path or a
# passphrase SURVIVE to the wire? On this host the repo identifier IS the user identifier
# — repos are <workspace_id>.git and workspace_id === user_id (mig-053 N2) — and Better
# Stack's shared `pii_scrub_string` does NOT scrub a bare UUID in free text. So the only
# assertion worth making is against the bytes that leave the process.
#
# The emitter is EXTRACTED FROM THE RENDERED TEMPLATE, never from a hand-copied fixture: a
# test that greps a copy of the script proves the copy is correct. Rendering is what makes
# this test track the artifact that actually ships.
#
# Run: bash apps/web-platform/infra/git-data-emit.test.sh
# Presence under apps/web-platform/infra/ IS registration — derived and run by run-registered-suites.sh (#8736).
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
passes=0
fails=0
pass() { passes=$((passes + 1)); }
fail() { fails=$((fails + 1)); echo "FAIL: $1" >&2; [ -n "${2:-}" ] && echo "      $2" >&2; }

# B5: a skip is not a pass, and under CI it is not even a skip — see _skip.
_skip() {
  if [ "${CI:-}" = "true" ]; then
    echo "$1 — and CI=true, so this is a FAILURE: the runner must provide this dependency. A gate that cannot run must not report success." >&2
    exit 1
  fi
  echo "$1" >&2
  exit 0
}

command -v terraform >/dev/null 2>&1 || _skip "git-data-emit: SKIP — terraform not on PATH (the emitter is extracted from a real render)"
command -v python3 >/dev/null 2>&1 || _skip "git-data-emit: SKIP — python3 absent"

TMP="$(mktemp -d -t gdemit.XXXXXXXX)"
trap 'kill "${SRV_PID:-}" 2>/dev/null; rm -rf "$TMP"' EXIT

# ---------------------------------------------------------------------------------
# Extract the emitter from a REAL terraform render of the template.
# ---------------------------------------------------------------------------------
RENDERED="$TMP/rendered.yml"
bash "$DIR/git-data-userdata-budget.sh" --min-headroom 512 "$RENDERED" >/dev/null 2>&1 || {
  echo "FAIL: could not render cloud-init-git-data.yml" >&2; exit 1;
}
python3 - "$RENDERED" "$TMP/git-data-emit" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
for wf in d["write_files"]:
    if wf["path"] == "/usr/local/bin/git-data-emit":
        open(sys.argv[2], "w").write(wf["content"])
        sys.exit(0)
sys.exit(1)
PY
[ -s "$TMP/git-data-emit" ] || { echo "FAIL: emitter not found in the rendered template" >&2; exit 1; }
chmod +x "$TMP/git-data-emit"

# ---------------------------------------------------------------------------------
# A capture server standing in for Sentry. Records every POST body to a file.
# ---------------------------------------------------------------------------------
CAPTURE="$TMP/capture.log"
: > "$CAPTURE"
python3 - "$CAPTURE" "$TMP/port" <<'PY' &
import sys, http.server, socketserver, threading
cap, portfile = sys.argv[1], sys.argv[2]
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        body = self.rfile.read(n)
        with open(cap, "ab") as f:
            f.write(body + b"\n")
        self.send_response(200); self.end_headers(); self.wfile.write(b"{}")
    def log_message(self, *a): pass
with socketserver.TCPServer(("127.0.0.1", 0), H) as httpd:
    open(portfile, "w").write(str(httpd.server_address[1]))
    httpd.serve_forever()
PY
SRV_PID=$!
for _ in $(seq 1 50); do [ -s "$TMP/port" ] && break; sleep 0.1; done
PORT="$(cat "$TMP/port" 2>/dev/null || true)"
[ -n "$PORT" ] || { echo "FAIL: capture server did not start" >&2; exit 1; }

# Point the extracted emitter at the capture server. Two rewrites, both HARNESS-ONLY —
# the shipped emitter is untouched:
#   1. the baked DSN (the rendered copy carries the budget script's stub value), and
#   2. the `https://` in the Sentry POST URL -> `http://`, because a local capture server
#      speaks plain HTTP. Without (2) curl fails TLS and NOTHING is captured, which
#      presents as every assertion failing at once rather than as a connection error.
# python rather than sed: the target contains `${SHOST}`, and `\{` is INTERVAL syntax in a
# BRE, so the natural sed form dies with "Invalid content of \{\}".
python3 - "$TMP/git-data-emit" "$PORT" <<'PY'
import sys
p, port = sys.argv[1], sys.argv[2]
s = open(p).read()
out = []
for line in s.split("\n"):
    if line.startswith("DSN='"):
        line = "DSN='https://testkey@127.0.0.1:%s/424242'" % port
    line = line.replace('"https://${SHOST}/api/${PROJ}/store/"',
                        '"http://${SHOST}/api/${PROJ}/store/"')
    out.append(line)
open(p, "w").write("\n".join(out))
PY
grep -q "127.0.0.1:${PORT}" "$TMP/git-data-emit" || { echo "FAIL: could not repoint the DSN" >&2; exit 1; }
grep -q 'http://${SHOST}' "$TMP/git-data-emit" || { echo "FAIL: could not downgrade the POST scheme for the harness" >&2; exit 1; }

emit() { ( cd "$TMP" && ./git-data-emit "$@" ); }
# (#7460 5.3) The mirror emits a SECOND Sentry body, stage:betterstack_ingest, whenever the
# Better Stack POST does not succeed -- which in this harness is EVERY arm that supplies a
# token, because no Better Stack sink is reachable from the runner. Every pre-existing arm
# here is about the PRIMARY emit, so body selection must skip the mirror; before this filter
# the mirror silently became `tail -1` and 24 arms read its tags instead of the emit's.
_primary() { grep -v '"stage":"betterstack_ingest"' "$CAPTURE" 2>/dev/null; }
last_body()   { _primary | tail -1; }
mirror_body() { grep '"stage":"betterstack_ingest"' "$CAPTURE" 2>/dev/null | tail -1; }

# ---------------------------------------------------------------------------------
# Mutation helpers.
#
# "A mutation that does not land is a null result wearing a pass's clothes" — both
# helpers EXIT NON-ZERO when the marker they were asked to change is absent, so a
# refactor that renames a rule turns the mutation arm RED instead of silently
# reporting "the mutant did not leak" (which reads identically to "the rule works").
# Every mutant is also `sh -n`-parsed: a mutation that breaks the script would emit
# nothing at all, and "nothing on the wire" is indistinguishable from "redacted".
# ---------------------------------------------------------------------------------
mutate_del() {  # <dst-basename> <marker-substring>  — drop every line containing marker
  python3 - "$TMP/git-data-emit" "$TMP/$1" "$2" <<'PY' || return 1
import sys
src, dst, marker = sys.argv[1], sys.argv[2], sys.argv[3]
lines = open(src).read().split("\n")
keep = [l for l in lines if marker not in l]
if len(keep) == len(lines):
    sys.stderr.write("marker not found: %r\n" % marker); sys.exit(3)
open(dst, "w").write("\n".join(keep))
PY
  chmod +x "$TMP/$1"
  sh -n "$TMP/$1" 2>/dev/null || { echo "mutant $1 does not parse" >&2; return 1; }
}
mutate_sub() {  # <dst-basename> <old-substring> <new-substring>
  python3 - "$TMP/git-data-emit" "$TMP/$1" "$2" "$3" <<'PY' || return 1
import sys
src, dst, old, new = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
s = open(src).read()
if old not in s:
    sys.stderr.write("substring not found: %r\n" % old); sys.exit(3)
open(dst, "w").write(s.replace(old, new))
PY
  chmod +x "$TMP/$1"
  sh -n "$TMP/$1" 2>/dev/null || { echo "mutant $1 does not parse" >&2; return 1; }
}
run_mutant() { ( cd "$TMP" && "./$1" "${@:2}" ); }

# Pull one field out of the captured Sentry payload. Returns empty on unparseable JSON,
# which is itself an assertable outcome (see AC25d).
sentry_field() {  # <dotted-path e.g. tags.detail>
  python3 - "$CAPTURE" "$1" <<'PY' 2>/dev/null
import sys, json
lines = [l for l in open(sys.argv[1], "rb").read().split(b"\n")
         if l.strip() and b'"stage":"betterstack_ingest"' not in l]
if not lines: sys.exit(1)
d = json.loads(lines[-1].decode("utf-8", "replace"))
for k in sys.argv[2].split("."):
    d = d[k]
sys.stdout.write(str(d))
PY
}

# ---------------------------------------------------------------------------------
# E1 — the emitter delivers, and reports delivery by EXIT CODE. This is what makes the
# Phase-3 delivery assertion (AC34) mechanical rather than decorative.
# ---------------------------------------------------------------------------------
if emit "hello" runcmd_early info "" >/dev/null 2>&1; then pass; else fail "E1 delivery: exit non-zero against a live endpoint"; fi
if printf '%s' "$(last_body)" | grep -c '"stage":"runcmd_early"' >/dev/null; then pass; else fail "E1 payload" "$(last_body)"; fi

# E2 — a NON-DELIVERING transport must exit non-zero, so the boot fails LOUDLY rather
# than continuing into a boot nothing can report on (R8: v1 asserted the opposite).
sed "s#127.0.0.1:${PORT}#127.0.0.1:1#" "$TMP/git-data-emit" > "$TMP/emit-dead"; chmod +x "$TMP/emit-dead"
if ( cd "$TMP" && ./emit-dead "x" s info "" ) >/dev/null 2>&1; then
  fail "E2 dead transport: exited 0 — the delivery assertion would pass on a dark boot"
else pass; fi

# ---------------------------------------------------------------------------------
# AC22 — NO repo path and NO workspace/user UUID reaches the wire.
#
# Asserted as a UUID-SHAPE regex, not as the literal fixture string: the sanitiser chain
# ends `tail -c 180`, so a truncated-but-still-identifying prefix would survive a literal
# grep. The fixture repo lives under the REAL REPO_ROOT (/mnt/git-data/repositories),
# because a fixture on the LUKS mount would pass vacuously — that volume is empty by
# construction until the cutover.
# ---------------------------------------------------------------------------------
UUID="3f2504e0-4f89-11d3-9a0c-0305e82c3301"
UUID_RE='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'

# TWO RULES, TWO FIXTURES — and they must not be conflated. The repo-path rule fires first
# and rewrites the whole path, so a UUID embedded in a repo path is redacted even with the
# UUID rule deleted. Testing only that fixture makes the UUID rule's mutation arm VACUOUS:
# measured, the mutant did not leak, because the other rule was doing the work.
#
# So the UUID rule is exercised against a BARE UUID in free text — which is precisely the
# case that matters, since Better Stack's pii_scrub_string handles userid=<tok> pairs,
# emails, bearer tokens and DSNs but NOT a bare UUID.

# --- (a) bare UUID in free text: only the UUID rule can catch this ---
: > "$CAPTURE"
emit "workspace ${UUID} failed to replicate" bootstrap info \
  "fatal: object store for ${UUID} is corrupt" >/dev/null 2>&1
BODY="$(last_body)"
if printf '%s' "$BODY" | grep -ciE "$UUID_RE" >/dev/null; then
  fail "AC22 bare UUID leaked to the wire" "$BODY"
else pass; fi
if printf '%s' "$BODY" | grep -c 'UUID_REDACTED' >/dev/null; then pass; else fail "AC22 UUID marker absent" "$BODY"; fi

# NON-VACUITY for (a): with the UUID rule deleted the bare UUID MUST reach the wire.
python3 - "$TMP/git-data-emit" "$TMP/emit-nouuid" <<'PY'
import sys
src, dst = sys.argv[1], sys.argv[2]
keep = [l for l in open(src).read().split("\n") if "UUID_REDACTED" not in l]
open(dst, "w").write("\n".join(keep))
PY
chmod +x "$TMP/emit-nouuid"
: > "$CAPTURE"
( cd "$TMP" && ./emit-nouuid "workspace ${UUID} failed" b info "" ) >/dev/null 2>&1
if printf '%s' "$(last_body)" | grep -ciE "$UUID_RE" >/dev/null; then
  pass  # the mutant leaks => the assertion above is load-bearing, not vacuous
else
  fail "AC22 MUTATION(uuid): deleting the UUID rule did not leak — that check is vacuous" "$(last_body)"
fi

# --- (b) a real repo path under the REAL repo root ---
# Fixtured at /mnt/git-data/repositories (git-data-provision.sh's REPO_ROOT), never the
# LUKS mount: that volume is EMPTY BY CONSTRUCTION until the cutover, so a fixture there
# would pass vacuously.
: > "$CAPTURE"
emit "pushed to /mnt/git-data/repositories/${UUID}.git" bootstrap info \
  "fatal: /mnt/git-data/repositories/${UUID}.git/objects is corrupt" >/dev/null 2>&1
BODY="$(last_body)"
if printf '%s' "$BODY" | grep -ciE "$UUID_RE" >/dev/null; then
  fail "AC22 repo-path UUID leaked to the wire" "$BODY"
else pass; fi
if printf '%s' "$BODY" | grep -c 'repositories/REDACTED' >/dev/null; then pass; else fail "AC22 repo-path marker absent" "$BODY"; fi

# ---------------------------------------------------------------------------------
# AC23 — BOTH redactor arms: the pattern chain AND the value-based substitution.
# ---------------------------------------------------------------------------------
: > "$CAPTURE"
emit "creds" bootstrap fatal 'token dp.st.prd_git_data.AAAAAAAAAAAAAAAAAAAAAAAA and ghp_AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' >/dev/null 2>&1
BODY="$(last_body)"
if printf '%s' "$BODY" | grep -c 'dp.REDACTED' >/dev/null; then pass; else fail "AC23 doppler-token pattern" "$BODY"; fi
if printf '%s' "$BODY" | grep -c 'REDACTED_GH' >/dev/null; then pass; else fail "AC23 github-token pattern" "$BODY"; fi

# The value arm: a PASSPHRASE-SHAPED value that no pattern could ever catch. This is the
# arm the pattern chain structurally cannot replace.
: > "$CAPTURE"
PASS='Xq7x2LmZ0pQvR8nT4wYb'
( cd "$TMP" && GIT_DATA_LUKS_KEY="$PASS" ./git-data-emit "luks" luks_open fatal "cryptsetup: bad passphrase $PASS supplied" ) >/dev/null 2>&1
BODY="$(last_body)"
if printf '%s' "$BODY" | grep -c "$PASS" >/dev/null; then fail "AC23 VALUE arm: the passphrase reached the wire" "$BODY"; else pass; fi
if printf '%s' "$BODY" | grep -c 'LUKS_KEY_REDACTED' >/dev/null; then pass; else fail "AC23 value-redaction marker absent" "$BODY"; fi

# ---------------------------------------------------------------------------------
# AC24 — a captured LOG EXCERPT is redacted too, not just inline strings. The detail
# argument may be a FILE (that is how the traps ship the tail of cloud-init-output.log),
# and that path must go through the same chain.
# ---------------------------------------------------------------------------------
: > "$CAPTURE"
LOGF="$TMP/excerpt.log"
{
  echo "Using DOPPLER_TOKEN from the environment"
  echo "-----BEGIN OPENSSH PRIVATE KEY-----"
  echo "b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAAB"
  echo "-----END OPENSSH PRIVATE KEY-----"
  echo "dp.st.prd_git_data.BBBBBBBBBBBBBBBBBBBBBBBB"
} > "$LOGF"
emit "boot failed" bootstrap fatal "$LOGF" >/dev/null 2>&1
BODY="$(last_body)"
if printf '%s' "$BODY" | grep -c 'BEGIN OPENSSH PRIVATE KEY' >/dev/null; then
  fail "AC24 private-key block reached the wire" "$BODY"
else pass; fi
if printf '%s' "$BODY" | grep -c 'dp.st.prd_git_data' >/dev/null; then
  fail "AC24 doppler token from the log excerpt reached the wire" "$BODY"
else pass; fi

# ---------------------------------------------------------------------------------
# AC25 — the FOUR rules of the _clean chain that had no fixture at all.
#
# Each of these could be deleted individually and the suite stayed 21/21 green, so
# each was a rule the suite ASSERTED THE EXISTENCE OF and never the behaviour of.
# One fixture per rule, each paired with the mutation that proves the fixture is
# load-bearing rather than incidentally satisfied by a neighbouring rule (the trap
# AC22 already documents for the UUID-vs-repo-path pair).
# ---------------------------------------------------------------------------------

# --- (a) the Bearer rule ---------------------------------------------------------
# An `Authorization: Bearer <token>` echoed into a log excerpt or a curl error is the
# shape the Better Stack ingest token itself has, and no other rule matches it.
BEARER_TOK='aGVsbG8td29ybGQtdG9rZW4xMjM0NTY'
: > "$CAPTURE"
emit "ingest rejected" gitdata_runcmd_early warning "curl: 401 with Authorization: Bearer ${BEARER_TOK}" >/dev/null 2>&1
BODY="$(last_body)"
if grep -qF "$BEARER_TOK" <<<"$BODY"; then fail "AC25a bearer token reached the wire" "$BODY"; else pass; fi
if grep -qF 'Bearer REDACTED' <<<"$BODY"; then pass; else fail "AC25a bearer marker absent" "$BODY"; fi

if mutate_del emit-nobearer 'Bearer REDACTED'; then
  : > "$CAPTURE"
  run_mutant emit-nobearer "ingest rejected" s warning "Authorization: Bearer ${BEARER_TOK}" >/dev/null 2>&1
  if grep -qF "$BEARER_TOK" <<<"$(last_body)"; then pass
  else fail "AC25a MUTATION: deleting the Bearer rule did not leak — the fixture is vacuous" "$(last_body)"; fi
else fail "AC25a MUTATION did not land (Bearer rule marker absent from the rendered emitter)"; fi

# --- (b) the ://user:pass@ rule --------------------------------------------------
# A git remote with inline credentials. `git clone` echoes the full URL on failure and
# the password is arbitrary — no pattern rule can match it, only the URL-shape rule.
URLPASS='s3cr3tP4ssw0rdX'
: > "$CAPTURE"
emit "clone failed" bootstrap fatal "fatal: could not read from https://gituser:${URLPASS}@github.com/o/r.git" >/dev/null 2>&1
BODY="$(last_body)"
if grep -qF "$URLPASS" <<<"$BODY"; then fail "AC25b inline URL password reached the wire" "$BODY"; else pass; fi
if grep -qF '://REDACTED@' <<<"$BODY"; then pass; else fail "AC25b URL-credential marker absent" "$BODY"; fi

if mutate_del emit-nourlcred '://REDACTED@'; then
  : > "$CAPTURE"
  run_mutant emit-nourlcred "clone failed" b fatal "https://gituser:${URLPASS}@github.com/o/r.git" >/dev/null 2>&1
  if grep -qF "$URLPASS" <<<"$(last_body)"; then pass
  else fail "AC25b MUTATION: deleting the URL-credential rule did not leak — the fixture is vacuous" "$(last_body)"; fi
else fail "AC25b MUTATION did not land (URL-credential rule marker absent)"; fi

# --- (c) the `tail -c 180` cap ---------------------------------------------------
# The cap is the only bound on payload size. Sentry's store endpoint rejects oversized
# envelopes, and `curl -f` turns that rejection into a non-zero exit — i.e. an uncapped
# detail does not merely ship noise, it can FAIL THE BOOT via the delivery assertion.
: > "$CAPTURE"
LONG="$(printf 'A%.0s' $(seq 1 400))"
emit "long detail" bootstrap info "$LONG" >/dev/null 2>&1
CAP_LEN="$(sentry_field tags.detail | wc -c | tr -d ' ')"
if [ "${CAP_LEN:-0}" -le 180 ] && [ "${CAP_LEN:-0}" -gt 0 ]; then pass
else fail "AC25c detail not capped at 180 bytes" "len=${CAP_LEN}"; fi

if mutate_sub emit-nocap 'tail -c 180' 'cat'; then
  : > "$CAPTURE"
  run_mutant emit-nocap "long detail" b info "$LONG" >/dev/null 2>&1
  UNCAP_LEN="$(sentry_field tags.detail | wc -c | tr -d ' ')"
  if [ "${UNCAP_LEN:-0}" -gt 180 ]; then pass
  else fail "AC25c MUTATION: removing the cap did not lengthen the detail — the cap check is vacuous" "len=${UNCAP_LEN}"; fi
else fail "AC25c MUTATION did not land (tail -c 180 absent)"; fi

# --- (d) `tr -d '"\'` — PAYLOAD INTEGRITY, not privacy ---------------------------
# The emitter builds its JSON with printf, not a serialiser. An unescaped `"` or `\`
# in a git error therefore produces MALFORMED JSON -> Sentry 400 -> `curl -f` non-zero
# -> the boot's delivery assertion fails. So this rule is load-bearing for the boot
# succeeding at all, and the assertion is "the captured body parses", not "a string is
# absent".
: > "$CAPTURE"
emit 'quote "test"' bootstrap info 'fatal: pathspec "a\b" did not match' >/dev/null 2>&1
if python3 -c 'import sys,json;ls=[l for l in open(sys.argv[1],"rb").read().split(b"\n") if l.strip() and b"betterstack_ingest" not in l];json.loads(ls[-1].decode())' "$CAPTURE" 2>/dev/null; then pass
else fail "AC25d a quote/backslash in the detail produced malformed JSON" "$(last_body)"; fi

if mutate_del emit-noquotestrip "tr -d '\"" ; then
  : > "$CAPTURE"
  run_mutant emit-noquotestrip 'quote "test"' b info 'fatal: pathspec "a\b" did not match' >/dev/null 2>&1
  if python3 -c 'import sys,json;ls=[l for l in open(sys.argv[1],"rb").read().split(b"\n") if l.strip() and b"betterstack_ingest" not in l];json.loads(ls[-1].decode())' "$CAPTURE" 2>/dev/null; then
    fail "AC25d MUTATION: dropping the quote strip still produced valid JSON — the check is vacuous" "$(last_body)"
  else pass; fi
else fail "AC25d MUTATION did not land (quote-strip marker absent)"; fi

# ---------------------------------------------------------------------------------
# AC30 — the boot-completion payload carries the four booleans and claims NOTHING about
# the repositories being encrypted at rest. They are NOT: REPO_ROOT is the PLAINTEXT
# volume until the GIT_DATA_STORE_ENABLED cutover, and duplicating that false claim into
# telemetry would be the same defect the Art. 30 register is being corrected for.
# ---------------------------------------------------------------------------------
: > "$CAPTURE"
emit "git-data bootstrap complete" boot_complete info "" \
  "luks_mounted=yes" "repo_root=yes" "hooks_path=yes" "provision=yes" \
  "fence_on_mapper=yes" "erasure_probe=yes" "plaintext_empty=yes" \
  "plaintext_volume=present" "served_repos=0" "plaintext_journal=dirty" "disk_pct=7" "inode_pct=9" >/dev/null 2>&1
BODY="$(last_body)"
# KEY **AND VALUE**. The former loop grepped `"$k"` only, so blanking every value on the
# wire left it 21/21 green — and the value is the entire content of this payload: THREE
# consumers read these four booleans to decide whether the birth succeeded. A key with an
# empty value is a boot report that says nothing while looking complete.
# (#8211) The three measured store checks join the fixture, and so do the two informational
# fields — the latter with NON-boolean values on purpose, because that is the shape the
# producer sends and the roster arm below is what keeps them out of the terminal set.
for kv in luks_mounted=yes repo_root=yes hooks_path=yes provision=yes \
          fence_on_mapper=yes erasure_probe=yes plaintext_empty=yes \
          plaintext_volume=present served_repos=0 plaintext_journal=dirty disk_pct=7 inode_pct=9; do
  k="${kv%%=*}"; v="${kv#*=}"
  if grep -qF "\"$k\":\"$v\"" <<<"$BODY"; then pass; else fail "AC30 boot_complete $k != $v" "$BODY"; fi
done

# B6 — PARITY WITH THE PRODUCER. The fixture above is a hand-written copy of the payload
# git-data-bootstrap.sh actually emits, and nothing tied the two together: dropping
# `hooks_path=yes` from the producer left this suite green and would surface only during a
# real birth, on the one signal whose ARRIVAL is supposed to mean every assertion passed.
#
# So derive the producer's key set from the producer and compare it to the set asserted here.
# Both directions: a key added to the producer and never asserted is untested, and a key
# asserted here but no longer produced is a fixture that has drifted off the artifact.
# COMMENTS STRIPPED FIRST, and the window anchored on the CALL, not on a bare token. Both
# `sed` addresses were unanchored greps over an unstripped file, and `|| true` already occurs
# in prose two lines above the emit. Measured: planting a comment above the call listing all
# six keys, while DELETING luks_mounted and hooks_path from the real emit, harvested the keys
# from the COMMENT and reported 44/44 GREEN — and because ADR-152 strips comments at render
# time, the text making the gate green does not exist on the host. The boot signal whose
# arrival is supposed to mean the LUKS device mounted would no longer say so, with three
# consumers reading a payload this suite swore was complete. (cq-assert-anchor-not-bare-token)
#
# `[a-z0-9_]` not `[a-z_]`: the old class was blind to any key containing a digit, so a
# `sha256_ok=` key would ship unasserted.
_producer_keys="$(grep -vE '^[[:space:]]*#' "$DIR/git-data-bootstrap.sh" \
  | sed -n '/^[[:space:]]*"\$GIT_DATA_EMIT".*boot_complete/,/|| true$/p' \
  | grep -oE '"[a-z0-9_]+=' | tr -d '"=' | sort -u | tr '\n' ' ')"
# (#7772 item 2) nft_metadata_drop joins the set. Unlike its four boolean siblings it is
# MEASURED at emit time (it reads the live nft chain) rather than `yes` by construction, so it
# is the one key here whose value carries information about the host rather than about the code
# path having been reached. That is deliberate: it covers the case the arm-time warning cannot,
# namely the ruleset being flushed AFTER a successful load.
# (#8210) luks_reopen_unit joins the set, MEASURED like nft_metadata_drop (systemctl
# is-enabled + Result=success on git-data-luks-reopen.service) and — unlike it — TERMINAL for
# both consumers; the roster arm below is what pins that distinction across files.
# (#8211) fence_on_mapper, erasure_probe and plaintext_empty join the set, each MEASURED like
# the two above (the fence's findmnt SOURCE, a real erasure run as `git`, the read-only
# plaintext count) and TERMINAL for every consumer. plaintext_volume and served_repos join it
# too, but as INFORMATIONAL: they carry present|absent and a count, not yes|no, so the roster
# arm below subtracts them rather than demanding a reader gate on them.
_asserted_keys="$(printf '%s\n' luks_mounted repo_root hooks_path provision nft_metadata_drop luks_reopen_unit fence_on_mapper erasure_probe plaintext_empty plaintext_volume served_repos plaintext_journal disk_pct inode_pct | sort -u | tr '\n' ' ')"
if [ -z "$_producer_keys" ]; then
  fail "AC30-parity: derived NO keys from git-data-bootstrap.sh — the extraction drifted, so this parity check would pass vacuously"
elif [ "$_producer_keys" = "$_asserted_keys" ]; then
  pass
else
  fail "AC30-parity: boot_complete key set drifted between producer and this suite" \
    "producer: ${_producer_keys}| asserted: ${_asserted_keys}"
fi

# The `[ -n "$k" ]` empty-key guard. A malformed tag (`=value`, the shape a `"$var=..."`
# with an unset var produces) must be DROPPED, not emitted as `"":"value"` — an empty JSON
# key is legal JSON that no consumer query can select, so the value would ride to the sink
# unreadable and unredactable-by-key.
: > "$CAPTURE"
emit "orphan tag" boot_complete info "" "=orphanvaluexyz" "ok=1" >/dev/null 2>&1
BODY="$(last_body)"
if grep -qF 'orphanvaluexyz' <<<"$BODY"; then fail "AC30 empty-key tag was emitted" "$BODY"; else pass; fi
if grep -qF '"ok":"1"' <<<"$BODY"; then pass; else fail "AC30 well-formed sibling tag was dropped" "$BODY"; fi

if mutate_sub emit-noemptyguard '[ -n "${k}" ] &&' 'true &&'; then
  : > "$CAPTURE"
  run_mutant emit-noemptyguard "orphan tag" b info "" "=orphanvaluexyz" >/dev/null 2>&1
  if grep -qF 'orphanvaluexyz' <<<"$(last_body)"; then pass
  else fail "AC30 MUTATION: removing the empty-key guard changed nothing — the check is vacuous" "$(last_body)"; fi
else fail "AC30 MUTATION did not land (empty-key guard absent)"; fi

# A VALUE CONTAINING `=`. `${kv#*=}` (shortest prefix) is correct; `${kv##*=}` (longest)
# would silently truncate `7=8` to `8`, and `${kv%%=*}` would yield the key. disk_pct-style
# values are the realistic carrier — any `k=a=b` shape reaches here.
: > "$CAPTURE"
emit "eq in value" boot_complete info "" "notes=a=b" >/dev/null 2>&1
GOT_EQ="$(sentry_field tags.notes)"
if [ "$GOT_EQ" = "a=b" ]; then pass; else fail "AC30 value containing '=' was mangled" "got='${GOT_EQ}' want='a=b'"; fi

if mutate_sub emit-noeqvalue 'kv#*=' 'kv##*='; then
  : > "$CAPTURE"
  run_mutant emit-noeqvalue "eq in value" b info "" "notes=a=b" >/dev/null 2>&1
  if [ "$(sentry_field tags.notes)" = "a=b" ]; then
    fail "AC30 MUTATION: ##-expansion still produced a=b — the '=' check is vacuous" "$(last_body)"
  else pass; fi
else fail "AC30 MUTATION did not land (kv#*= absent)"; fi
# RE-CAPTURE. $BODY was last assigned by the orphan-tag arm above, so this check used to
# inspect a payload that could never carry the phrase -- the only far-side fixture in the AC30
# family, and it was dead. Measured: making the boot_complete fixture claim "repos encrypted at
# rest" left the suite 44/44 GREEN, i.e. the exact Art. 30 misstatement the comment above says
# this exists to prevent was unguarded.
: > "$CAPTURE"
emit "git-data bootstrap complete" boot_complete info "" \
  "luks_mounted=yes" "repo_root=yes" "hooks_path=yes" "provision=yes" "disk_pct=7" "inode_pct=9" >/dev/null 2>&1
BODY="$(last_body)"
if printf '%s' "$BODY" | grep -ciE 'encrypted at rest|repos.*encrypted|at-rest encryption' >/dev/null; then
  fail "AC30 the emit claims at-rest encryption of the repositories" "$BODY"
else pass; fi

# ---------------------------------------------------------------------------------
# (#7460) TOKEN SOURCE, all three branches. The old arm here asserted that early boot
# stages are "Sentry-only BY CONSTRUCTION rather than by a flag anyone can set wrongly".
# #7460 DELETED that property: the emitter now reads a baked file when the env var is
# absent, so the split is a function of the file too. The arm kept passing only because
# the runner has no /etc/default/git-data-betterstack -- it had become a property of the
# TEST BOX, not of the code, and would have flipped red on any host where the file exists.
#
# The default path is absolute, so the branch was untestable until the emitter took
# GIT_DATA_BS_ENV_FILE. That override is the ONLY reason these four branches are reachable.
# ---------------------------------------------------------------------------------
# THE TEMPLATE MUST SHIP THE FILE, at the mode the whole security argument rests on.
# The behavioural arms below drive GIT_DATA_BS_ENV_FILE at a file the HARNESS writes, so
# they prove the emitter READS a baked file -- not that cloud-init CREATES one. Without
# this structural half, deleting the write_files entry outright left every suite green
# (measured). And nothing anywhere asserted `permissions: 0600`, which is the single
# property ADR-198 and the encryption-posture ledger both stake their claim on: a one
# character edit to '0644' rendered, booted and passed 53 assertions.
for _spec in "/etc/default/git-data-betterstack:BETTERSTACK_LOGS_TOKEN" \
             "/etc/default/git-data-doppler:DOPPLER_TOKEN"; do
  _wf_path="${_spec%%:*}"; _wf_var="${_spec##*:}"
  _wf=$(python3 - "$RENDERED" "$_wf_path" <<'PY2'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
for wf in d.get("write_files", []):
    if wf.get("path") == sys.argv[2]:
        print("%s|%s|%s" % (wf.get("permissions"), wf.get("owner"), "\\n" not in "" and "" or wf.get("content","").replace("\n","\\n")))
        sys.exit(0)
sys.exit(1)
PY2
) || _wf=""
  if [ -n "$_wf" ]; then pass; else
    fail "$_wf_path is not written by the template at all" "write_files entry absent"; fi
  case "$_wf" in
    "0600|root:root|"*) pass ;;
    *) fail "$_wf_path must be 0600 root:root -- the mode ADR-198 and the ledger both rely on" "$_wf" ;;
  esac
  case "$_wf" in
    *"$_wf_var="*) pass ;;
    *) fail "$_wf_path does not bind $_wf_var" "$_wf" ;;
  esac
done

sed -i "s#curl --connect-timeout 5 -m 10 -sf -X POST '.*'#curl --connect-timeout 5 -m 10 -sf -X POST 'http://127.0.0.1:${PORT}/bs'#" "$TMP/git-data-emit"
BAKED="$TMP/etc-default-betterstack"
printf 'BETTERSTACK_LOGS_TOKEN=%s\n' 'Qk7vN2pR9wLmNOT-A-REAL-TOKEN' > "$BAKED"

# (a) BAKED FILE ONLY, sink reachable: both arms deliver. This is the arm that reddens if
#     the write_files entry, the load block, or the token variable is removed -- the PR's
#     central artifact, which nothing covered before.
: > "$CAPTURE"
( cd "$TMP" && GIT_DATA_BS_ENV_FILE="$BAKED" ./git-data-emit "baked" gc info "" ) >/dev/null 2>&1
rc_baked=$?
n_baked=$(wc -l < "$CAPTURE")
if [ "$n_baked" -eq 2 ]; then pass; else
  fail "baked token: both arms must deliver from the baked file alone" "n=$n_baked"; fi
if [ "$rc_baked" -eq 0 ]; then pass; else
  fail "baked token: a delivered emit must exit 0" "rc=$rc_baked"; fi

# Repoint Better Stack at a CLOSED port so the mirror fires. Everything below is the 5.3
# silent-fallback mirror, which had zero coverage: no suite ever set BS_TOKEN_SOURCE.
sed -i "s#-X POST 'http://127.0.0.1:${PORT}/bs'#-X POST 'http://127.0.0.1:1/bs'#" "$TMP/git-data-emit"

# (b) BAKED, sink dead: mirror fires and reports token_source=baked.
: > "$CAPTURE"
( cd "$TMP" && GIT_DATA_BS_ENV_FILE="$BAKED" ./git-data-emit "baked-dead" gc info "" ) >/dev/null 2>&1
rc_mirror=$?
if printf '%s' "$(mirror_body)" | grep -c '"token_source":"baked"' >/dev/null; then pass; else
  fail "5.3 mirror: a failed POST on the baked token must report token_source=baked" "$(mirror_body)"; fi
# THE RC CONTRACT (plan AC :1104). 0 delivered / 1 transient / 2 STRUCTURAL, and only 2
# refuses a boot. A second-sink failure must never promote into a boot failure.
if [ "$rc_mirror" -ne 2 ]; then pass; else
  fail "5.3 mirror: a Better Stack failure must NOT promote to the boot-refusing rc=2" "rc=$rc_mirror"; fi

# (c) NO TOKEN ANYWHERE: the completely-dark case. The first draft nested the mirror inside
#     the -n guard, so this state -- the one that most needs reporting -- emitted nothing.
: > "$CAPTURE"
( cd "$TMP" && GIT_DATA_BS_ENV_FILE="$TMP/does-not-exist" ./git-data-emit "dark" gc info "" ) >/dev/null 2>&1
if printf '%s' "$(mirror_body)" | grep -c '"reason":"no_token"' >/dev/null; then pass; else
  fail "5.3 mirror: a dark channel (no token at all) must be reported, not silent" "$(cat "$CAPTURE")"; fi

# (d) EMPTY baked file: BS_TOKEN_SOURCE must NOT claim `baked` when nothing loaded, or the
#     tag asserts coverage exactly where there is none.
: > "$CAPTURE"
printf 'BETTERSTACK_LOGS_TOKEN=\n' > "$TMP/empty-baked"
( cd "$TMP" && GIT_DATA_BS_ENV_FILE="$TMP/empty-baked" ./git-data-emit "empty" gc info "" ) >/dev/null 2>&1
if printf '%s' "$(mirror_body)" | grep -c '"token_source":"baked"' >/dev/null; then
  fail "5.3 mirror: an empty baked file must not report token_source=baked" "$(mirror_body)"
else pass; fi

# (e) ENV token still wins over the baked file -- the whole rotation-degradation story.
: > "$CAPTURE"
( cd "$TMP" && GIT_DATA_BS_ENV_FILE="$BAKED" BETTERSTACK_LOGS_TOKEN=envtok ./git-data-emit "envwins" gc info "" ) >/dev/null 2>&1
if printf '%s' "$(mirror_body)" | grep -c '"token_source":"env"' >/dev/null; then pass; else
  fail "env token must win over the baked file (ignore_changes rotation path)" "$(mirror_body)"; fi

# (f) THE ARGV REGRESSION GUARD. The -K - change has no other coverage: reverting either POST
#     to -H "Authorization: Bearer $TOK" leaves every other arm green.
if grep -qE '^\s*-H "Authorization: Bearer|^\s*-H "X-Sentry-Auth' "$TMP/git-data-emit"; then
  fail "a credential is back on curl argv (-H) instead of -K - on stdin" \
       "$(grep -nE '\-H "(Authorization|X-Sentry-Auth)' "$TMP/git-data-emit" | head -3)"
else pass; fi

# Restore the reachable sink for the arms below.
sed -i "s#-X POST 'http://127.0.0.1:1/bs'#-X POST 'http://127.0.0.1:${PORT}/bs'#" "$TMP/git-data-emit"

# ---------------------------------------------------------------------------------
# The Better Stack payload is built by a SEPARATE printf with its own format string, so
# nothing above covers it: every redaction assertion so far read the Sentry body. A
# regression in that second format string (an unsanitised $${MSG}, a detail interpolated
# before _clean) would ship a bare workspace UUID — which IS auth.users.id — to a sink
# whose pii_scrub_string does not scrub bare UUIDs.
#
# The two bodies are told apart structurally: Sentry nests everything under "tags",
# Better Stack is flat.
# ---------------------------------------------------------------------------------
: > "$CAPTURE"
BSPASS='Zt5w9-NOT-A-REAL-TOKEN-K7vR4pYd'
( cd "$TMP" && BETTERSTACK_LOGS_TOKEN=stub GIT_DATA_LUKS_KEY="$BSPASS" \
    ./git-data-emit "workspace ${UUID} down" boot_complete fatal \
    "cryptsetup: bad passphrase ${BSPASS} for ${UUID}" "luks_mounted=no" ) >/dev/null 2>&1
BS_BODY="$(grep -vF '"tags":' "$CAPTURE" | tail -1)"
if [ -n "$BS_BODY" ]; then pass; else fail "channel split: no flat (Better Stack) body was captured" "$(cat "$CAPTURE")"; fi
if grep -qiE "$UUID_RE" <<<"$BS_BODY"; then
  fail "Better Stack body: a bare workspace UUID reached the wire" "$BS_BODY"
else pass; fi
if grep -qF "$BSPASS" <<<"$BS_BODY"; then
  fail "Better Stack body: the LUKS passphrase reached the wire" "$BS_BODY"
else pass; fi
if grep -qF 'UUID_REDACTED' <<<"$BS_BODY" && grep -qF 'LUKS_KEY_REDACTED' <<<"$BS_BODY"; then pass; else
  fail "Better Stack body: redaction markers absent — the payload may bypass _clean" "$BS_BODY"
fi
if grep -qF '"luks_mounted":"no"' <<<"$BS_BODY"; then pass; else
  fail "Better Stack body: k=v tags are not carried (three consumers read them from HERE)" "$BS_BODY"
fi

# --- (#7460) THE INGEST TOKEN IS NOW IN EVERY EMIT'S ENVIRONMENT ------------------
# Before #7460 the token reached this script only under `doppler run`. It is now baked and
# loaded on EVERY emit, and 5.3 adds an emit whose entire subject is a failing Better Stack
# POST — the detail most likely to carry it. `_clean`'s `Bearer <tok>` pattern does not catch
# a BARE token, so this is a VALUE redaction (_devalue_bs), exactly like the LUKS passphrase.
#
# The token is fixtured as a distinctive high-entropy literal so a hit is unambiguous, and it
# is planted BARE in the DETAIL — the operator-controlled field that carries vendor error text
# on the path 5.3 introduces. BARE IS THE POINT: written as `Bearer <tok>` the pattern rule in
# `_clean` catches it and collapses the value redaction's own marker, so that fixture proves
# the PATTERN rule and says nothing about `_devalue_bs`. A vendor rejection quoting a bare
# token is the shape the value rule exists for.
: > "$CAPTURE"
BSTOK='Qk7vN-NOT-A-REAL-TOKEN-X4tZ8yHc'
( cd "$TMP" && BETTERSTACK_LOGS_TOKEN="$BSTOK" \
    ./git-data-emit "ingest rejected" betterstack_ingest warning \
    "vendor said: source token ${BSTOK} not valid" ) >/dev/null 2>&1
TOK_BODIES="$(cat "$CAPTURE")"
if [ -n "$TOK_BODIES" ]; then pass; else fail "#7460: no body captured for the ingest-token redaction arm" ""; fi
if grep -qF "$BSTOK" <<<"$TOK_BODIES"; then
  fail "#7460: the Better Stack INGEST TOKEN reached the wire" "$TOK_BODIES"
else pass; fi
if grep -qF 'BETTERSTACK_TOKEN_REDACTED' <<<"$TOK_BODIES"; then pass; else
  fail "#7460: the ingest-token redaction marker is absent — _devalue_bs did not run" "$TOK_BODIES"
fi

# ── INSTRUMENT SELF-TEST (#7772 review) ───────────────────────────────────────────
# THE FLOOR BELOW IS A SUM OF THE TWO COUNTERS, SO A fail() THAT INCREMENTS THE WRONG ONE KEEPS
# IT EXACTLY SATISFIED. Measured against a real injected regression (renaming
# `nft_metadata_drop=` in the producer, which reds the AC30-parity arm):
#
#   fail() { passes=$((passes + 1)); ... }  -> 59 passed, 0 failed, rc=0 — byte-identical to a
#                                              clean run
#   fail() { :; }                           -> caught, but ONLY because the floor happens to
#                                              have zero headroom today (59 assertions, floor
#                                              59). One added assertion restores the headroom
#                                              and that mutant survives too.
#
# The canary is the missing dispatch: it drives both helpers on a sentinel, requires each
# counter to move by one, then unwinds so the reported total is unchanged.
_can_p0=$passes; _can_f0=$fails
pass
fail "CANARY — instrument self-test, not a real failure" 2>/dev/null
if [ "$passes" -ne $((_can_p0 + 1)) ] || [ "$fails" -ne $((_can_f0 + 1)) ]; then
  echo "FAIL CANARY: driving pass()/fail() once each moved passes ${_can_p0}->${passes} (want +1) and fails ${_can_f0}->${fails} (want +1)." >&2
  echo "      An assertion helper has been neutered. The floor below is the SUM of these two" >&2
  echo "      counters, so a bucket swap leaves it exactly satisfied and cannot be seen there." >&2
  exit 1
fi
passes=$_can_p0; fails=$_can_f0

# --- (#8210) CONSUMER-ROSTER PARITY: the TERMINAL vocabulary is DERIVED, not enumerated ----
#
# AC30-parity above pins the producer against THIS suite. It cannot see the two readers, and a
# fixture cannot see a dropped SQL projection — a boolean absent from the projection is simply
# absent from every row, so a "…":"no" fixture proves nothing about it. This arm closes both:
#
#   TERMINAL := producer_keys − NON_TERMINAL      (declared ONCE, here)
#
# and asserts the poll's `for f in` loop, the capture's FAIL alternation, and BOTH readers' SQL
# projections each equal (or, for projections, contain) exactly that set. Enumerating five names
# instead would make this guard restate the thing it is checking.
# (#8211) plaintext_volume and served_repos join the non-terminal list. They are the two
# INFORMATIONAL fields of the new store verification: plaintext_volume is present|absent and
# served_repos is a count, so neither can ever read `yes`, and a reader that required them to
# would refuse every healthy boot. What they describe is NOT unguarded — a non-zero
# served_repos is already a bootstrap FATAL (luks_residue), which both readers see on the
# fatal arm, and plaintext_empty is the terminal boolean that answers the same question.
# (#5274) plaintext_journal (dirty|clean|absent) joins them: the origin's journal state before the
# snapshot read, informational — a dirty journal is no longer a failure, and the terminal
# plaintext_empty still answers whether the post-replay tree was empty.
NON_TERMINAL="nft_metadata_drop disk_pct inode_pct plaintext_volume served_repos plaintext_journal"
# DERIVED FROM THE VARIABLE, not from a second hand-typed copy of the same three names. The
# first revision spelled them again in the grep, so `declared ONCE, here` was false: NON_TERMINAL
# was dead (shellcheck SC2034 named it), and adding a fourth non-terminal to it would have
# changed nothing while the comment said otherwise. Word-splitting is the point, so the
# expansion is deliberately unquoted; the non-vacuity floor below catches a derivation that
# collapses.
# shellcheck disable=SC2086,SC2046
_terminal="$(printf '%s\n' $_producer_keys \
  | grep -vxF $(for _nt in $NON_TERMINAL; do printf -- '-e\n%s\n' "$_nt"; done) \
  | sort -u | tr '\n' ' ')"
_root="$(cd "$DIR/../../.." && pwd)"
_poll="$_root/scripts/lib/git-data-boot-signal-poll.sh"
_cap="$_root/scripts/followthroughs/git-data-rung2-evidence-capture.sh"

if [ -z "$_terminal" ] || [ "$(printf '%s\n' $_terminal | grep -c .)" -lt 4 ]; then
  fail "consumer-roster: derived TERMINAL set is empty or implausibly small ('$_terminal') — the derivation drifted, so every arm below would pass vacuously"
else
  pass
fi

# (a) the poll's per-field loop
# EXACTLY ONE roster site per consumer, never `head -1` of however many there are: the first
# revision took `head -1`, which is blind to a second loop by construction — the identical
# first-match defect 414748b74 fixed in the Sentry op-contract test, reintroduced here in the
# same PR (review, git-history seat).
_poll_n="$(grep -cE '^GIT_DATA_BOOT_TERMINAL="[a-z0-9_ ]+"$' "$_poll" || true)"
if [ "${_poll_n:-0}" -eq 1 ]; then pass; else
  fail "consumer-roster: expected exactly ONE GIT_DATA_BOOT_TERMINAL= declaration in the poll, found ${_poll_n:-0}"
fi
_poll_loop="$(grep -oE '^GIT_DATA_BOOT_TERMINAL="[a-z0-9_ ]+"$' "$_poll" \
  | sed -E 's/^GIT_DATA_BOOT_TERMINAL="//; s/"$//' | tr ' ' '\n' | sort -u | tr '\n' ' ')"
# …and the loop consumes THAT variable, not a second literal list (the single-source-that-isn't
# shape, again).
if grep -qE '^[[:space:]]*for f in \$GIT_DATA_BOOT_TERMINAL; do' "$_poll"; then pass; else
  fail "consumer-roster: the poll's invariant loop does not iterate \$GIT_DATA_BOOT_TERMINAL"
fi
if [ "$_poll_loop" = "$_terminal" ]; then pass; else
  fail "consumer-roster: the boot-signal poll's terminal loop drifted from the producer" \
    "poll: ${_poll_loop}| terminal: ${_terminal}"
fi

# (b) the capture's terminal roster — the ONE `_TERMINAL=` declaration both of its checks
# derive from (the FALSE-assertion alternation and the presence loop). Exactly one, as for (a).
_cap_n="$(grep -cE '^_TERMINAL="[a-z0-9_ ]+"$' "$_cap" || true)"
if [ "${_cap_n:-0}" -eq 1 ]; then pass; else
  fail "consumer-roster: expected exactly ONE _TERMINAL= declaration in the capture, found ${_cap_n:-0}"
fi
_cap_fail="$(grep -oE '^_TERMINAL="[a-z0-9_ ]+"$' "$_cap" \
  | sed -E 's/^_TERMINAL="//; s/"$//' | tr ' ' '\n' | sort -u | tr '\n' ' ')"
if [ "$_cap_fail" = "$_terminal" ]; then pass; else
  fail "consumer-roster: the rung-2 capture's terminal roster drifted from the producer" \
    "capture: ${_cap_fail}| terminal: ${_terminal}"
fi

# (c) Every boolean a consumer's VERDICT reads must be in its own SQL projection — a name the
# verdict greps but the query never selects is the gap a fixture structurally cannot show (the
# row simply lacks the field, so a "…":"no" case proves nothing). Derived per consumer from what
# it actually greps, not from the producer: the capture legitimately never reads
# nft_metadata_drop, while the poll reads it on its warning path.
for _consumer in "$_poll" "$_cap"; do
  _read="$(grep -oE '"\{?[a-z0-9_|()]+\}?":"(yes|no)"' "$_consumer" \
    | sed -E 's/^"\(?//; s/\)?":"(yes|no)"$//' | tr '|' '\n' | sed 's/[{}]//g' \
    | grep -E '^[a-z0-9_]+$' | sort -u)"
  # The loop-variable form (`"\${f}":"no"`) contributes no literal name; the loop's own roster
  # is arm (a). Add it so a consumer whose only reads are loop-driven is still covered.
  _read="$(printf '%s\n%s\n' "$_read" "$(printf '%s\n' $_terminal)" | grep -E '^[a-z0-9_]+$' | sort -u)"
  _missing=""
  for _k in $_read; do
    grep -qF "JSONExtractString(raw,'${_k}')" "$_consumer" || _missing="$_missing $_k"
  done
  if [ -z "$_missing" ]; then pass; else
    fail "consumer-roster: $(basename "$_consumer") reads booleans its SQL never projects:${_missing}"
  fi
done

# ---------------------------------------------------------------------------------
# (B-2) THE PRODUCER SIDE OF THE NEW ROWS. Each shape the B-2 emitters send — the two new
# boot-fatal stages, the reopen decision rows and the enroll rows — goes through THIS emitter
# and must reach the wire with its stage, level and every tag the Sentry rules key on intact.
# The hex tags matter most: r_sha256/age_r_sha256 (64 hex) and host_key_fp (16 hex) are the
# enroll record the readback compares, and a sanitiser that mistook them for a secret or an
# identifier would blank the one field a later check reads.
# ---------------------------------------------------------------------------------
_B2_R="$(printf 'r-%s' "$$" | sha256sum | cut -d' ' -f1)"
_B2_A="$(printf 'a-%s' "$$" | sha256sum | cut -d' ' -f1)"
_B2_FP="$(printf 'f-%s' "$$" | sha256sum | cut -c1-16)"
_b2_row() {  # <msg> <stage> <level> <tag>...
  local msg="$1" stage="$2" level="$3" kv k v; shift 3
  : > "$CAPTURE"
  emit "$msg" "$stage" "$level" "" "$@" >/dev/null 2>&1
  BODY="$(last_body)"
  if grep -qF "\"stage\":\"$stage\"" <<<"$BODY" && grep -qF "\"level\":\"$level\"" <<<"$BODY"; then pass
  else fail "B2 $stage reaches the wire at stage=$stage level=$level" "$BODY"; fi
  for kv in "$@"; do
    k="${kv%%=*}"; v="${kv#*=}"
    if grep -qF "\"$k\":\"$v\"" <<<"$BODY"; then pass; else fail "B2 $stage tag $k=$v survives to the wire" "$BODY"; fi
  done
}
_b2_row "git-data keyward-host fetch FAILED" keyward_host_dl fatal "keyward_host=absent" "rc=pin_absent"
_b2_row "git-data liveness asset fetch FAILED" liveness_fetch fatal "liveness_timer=unarmed" "rc=22"
_b2_row "git-data LUKS mapper reopened at boot" luks_reopen_ok info \
  "action=reopened" "unlock_path=keyward" "reason=opened" "label=prd" "server_id=123456789" "unlock_ms=840" "swap=absent"
_b2_row "git-data LUKS opened via Doppler after keyward class=network reason=dial" luks_reopen_fallback error \
  "unlock_path=doppler" "fallback_class=network" "fallback_reason=dial" "kw_rc=12" "label=prd" "kw_warn=1"
_b2_row "git-data keyward enroll FAILED class=recipient reason=age_r_mismatch" keyward_enroll error \
  "label=prd" "mode=birth" "class=recipient" "reason=age_r_mismatch" "status=0" "op=enroll" "rc=17"
_b2_row "git-data keyward enroll recorded" keyward_enroll_ok info \
  "label=prd" "mode=reprint" "host_key_fp=$_B2_FP" "r_sha256=$_B2_R" "age_r_sha256=$_B2_A" "kek_version=1" "keyslots=3" "kw_warn=1"

# --- #14762: nft_metadata_drop capture-then-match (no pipefail SIGPIPE on Ubuntu 26.04) ---
_boot_file="$DIR/git-data-bootstrap.sh"
_boot_code="$(grep -vE '^[[:space:]]*#' "$_boot_file" || true)"
if grep -qE 'nft list .*\|[[:space:]]*grep' <<<"$_boot_code"; then
  fail "14762: git-data-bootstrap.sh still pipes nft list into grep under pipefail"
else
  pass
fi
if grep -qF '_nft_out="$(nft list chain inet soleur_git_data output 2>/dev/null)"' <<<"$_boot_code" \
   && grep -qF '[[ "$_nft_out" == *169.254.169.254* ]]' <<<"$_boot_code"; then
  pass
else
  fail "14762: git-data-bootstrap.sh missing capture-then-match for nft_metadata_drop"
fi
# Extract the live _nft_drop block from git-data-bootstrap.sh and verify extraction invariants
# before executing it under set -euo pipefail against a ~220 KB nft mock (#9392, #14762).
_nft_block="$(awk '/^_nft_drop=no$/{f=1} f{print} f && /^fi$/{exit}' "$_boot_file")"
_nft_block_lines="$(printf '%s\n' "$_nft_block" | wc -l | tr -d ' ')"
_nft_block_last="$(printf '%s\n' "$_nft_block" | tail -n 1)"
if [ -n "$_nft_block" ] && [ "$_nft_block_lines" -ge 4 ] && [ "$_nft_block_lines" -le 25 ] \
   && [ "$_nft_block_last" = "fi" ] \
   && grep -qF 'nft list chain inet soleur_git_data output' <<<"$_nft_block"; then
  pass
else
  fail "14762: extracted _nft_drop block shape invalid" "lines=$_nft_block_lines last=$_nft_block_last"
fi
_nft_shim="$TMP/nft-shim"
mkdir -p "$_nft_shim"
cat > "$_nft_shim/nft" <<'NFTMOCK'
#!/usr/bin/env bash
if [ "$*" != "list chain inet soleur_git_data output" ]; then
  printf 'nft-shim: unexpected args: %s\n' "$*" >&2
  exit 64
fi
if [ -e "${NFT_FAIL:-}" ]; then exit 1; fi
if [ ! -e "${NFT_ABSENT:-}" ]; then
  printf 'table inet soleur_git_data {\n  chain output {\n    ip daddr 169.254.169.254 meta skuid != 0 drop\n'
fi
awk 'BEGIN { for (i = 0; i < 4000; i++) printf "    # padding rule line %06d to exceed pipe buffer capacity\n", i }'
printf '  }\n}\n'
NFTMOCK
chmod +x "$_nft_shim/nft"
# Negative control: prove the old `nft list ... | grep -q` pipeline actually trips SIGPIPE (rc 141)
# under set -euo pipefail against the same mock (with default SIGPIPE disposition restored).
_old_pipe_rc=0
PATH="$_nft_shim:/usr/bin:/bin" bash -c "trap - PIPE; set -euo pipefail; nft list chain inet soleur_git_data output 2>/dev/null | grep -q '169\.254\.169\.254'" >/dev/null 2>&1 || _old_pipe_rc=$? # sigpipe-demo: intentional (negative control reproducing old nft|grep -q SIGPIPE under pipefail, #14762)
if [ "$_old_pipe_rc" -ne 0 ]; then
  pass
else
  fail "14762: negative control expected old pipe to fail under pipefail+SIGPIPE" "rc=$_old_pipe_rc"
fi
_nft_ok=1
_nft_err=""
for _trial in 1 2 3 4 5; do
  _rc=0
  _got="$(PATH="$_nft_shim:/usr/bin:/bin" bash -c "trap - PIPE; set -euo pipefail; ${_nft_block}; printf '%s' \"\$_nft_drop\"" 2>"$TMP/nft.err")" || _rc=$?
  if [ "$_rc" -ne 0 ] || [ "$_got" != yes ]; then
    _nft_ok=0; _nft_err="trial=$_trial rc=$_rc got=$_got err=$(cat "$TMP/nft.err")"; break
  fi
done
if [ "$_nft_ok" -eq 1 ]; then pass; else fail "14762: _nft_drop block must read yes on 5/5 large-output pipefail trials" "$_nft_err"; fi
_rc=0
_got_absent="$(PATH="$_nft_shim:/usr/bin:/bin" NFT_ABSENT="$_nft_shim/nft" bash -c "trap - PIPE; set -euo pipefail; ${_nft_block}; printf '%s' \"\$_nft_drop\"" 2>"$TMP/nft.err")" || _rc=$?
if [ "$_rc" -eq 0 ] && [ "$_got_absent" = no ]; then pass; else fail "14762: _nft_drop block must read no when 169.254.169.254 is absent" "rc=$_rc got=$_got_absent err=$(cat "$TMP/nft.err")"; fi
_rc=0
_got_fail="$(PATH="$_nft_shim:/usr/bin:/bin" NFT_FAIL="$_nft_shim/nft" bash -c "trap - PIPE; set -euo pipefail; ${_nft_block}; printf '%s' \"\$_nft_drop\"" 2>"$TMP/nft.err")" || _rc=$?
if [ "$_rc" -eq 0 ] && [ "$_got_fail" = no ]; then pass; else fail "14762: _nft_drop block must read no when nft exits non-zero" "rc=$_rc got=$_got_fail err=$(cat "$TMP/nft.err")"; fi

# --- Minimum-cardinality guard: a silently-empty harness must fail loud ---
# The floor literal and the message drifted apart: the message said `<47` while the test read
# 59, so an operator diagnosing a short run was told the wrong threshold. Both now read from
# one variable, which is also what stops them drifting again.
# RAISED 64 -> 72 (#8211): the AC30 fixture loop gained five key-and-value rows
# (fence_on_mapper, erasure_probe, plaintext_empty, plaintext_volume, served_repos), and the
# floor moves with them — a floor left at the old number is satisfied by a run that dropped
# every one of the rows this edit added. Measured: 72 ran, 72 passed.
# 72 -> 73 (#5274): the AC30 fixture loop gains plaintext_journal=dirty.
# 73 -> 111 (B-2): the producer rows for keyward_host_dl, liveness_fetch, luks_reopen_ok,
# luks_reopen_fallback, keyward_enroll and keyward_enroll_ok (6 stage rows + 32 tag rows).
# 111 -> 118 (#14762): 7 rows for nft_metadata_drop capture-then-match + block-shape guard + negative pipe control + pipefail SIGPIPE regression.
MIN_ASSERTIONS=118
total=$((passes + fails))
if [ "$total" -lt "$MIN_ASSERTIONS" ]; then
  echo "FAIL: ran only ${total} assertions (floor ${MIN_ASSERTIONS}) — suite did not execute fully" >&2
  exit 1
fi

echo "git-data-emit: ${passes} passed, ${fails} failed (${total} assertions)"
# AN EXPLICIT exit, NOT A TRAILING TEST EXPRESSION. As the final statement, `[ "$fails" -eq 0 ]`
# makes the suite's exit status a property of whichever line happens to be LAST: appending any
# command after it (a printf, a stray echo) permanently greens the suite while it goes on
# printing accurate failure text, and run_suite() classifies on the exit code alone. Deleting
# the line has the same effect. Pre-existing; fixed here because #7460 is already editing this
# file and the sibling suites already carry the explicit form.
exit $(( fails > 0 ))
