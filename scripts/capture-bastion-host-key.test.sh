#!/usr/bin/env bash
# Hermetic tests for scripts/capture-bastion-host-key.sh (#12867 J-a, F5, T2).
# The Doppler-wrapped terraform is a stub (DOPPLER_READ) that answers the one console expression and the one output read
# with a key generated here by ssh-keygen; TF_DATA_DIR points terraform's backend record at a scratch file. Nothing touches
# Doppler, Terraform state or the network, and no real host key is used.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SUT="$REPO_ROOT/scripts/capture-bastion-host-key.sh"
WRITER="$REPO_ROOT/.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh"
BTF="$REPO_ROOT/apps/web-platform/infra/bastion.tf"
LIB="$REPO_ROOT/scripts/lib/doppler-read.sh"
export TMPDIR="${TMPDIR:-/var/tmp}"
pass=0; fail=0; cases=0
ok() { pass=$((pass + 1)); echo "[ok] $1"; }
no() { fail=$((fail + 1)); echo "[FAIL] $1" >&2; }

# Instrument self-test: both verdict helpers move their counters.
ok "self-test" >/dev/null; no "self-test" 2>/dev/null
if [[ "$pass" -ne 1 || "$fail" -ne 1 ]]; then echo "FATAL: instrument broken (pass=$pass fail=$fail)" >&2; exit 2; fi
pass=0; fail=0

[[ -r "$SUT" ]] || { echo "FATAL: $SUT not readable" >&2; exit 2; }
S="$(mktemp -d -t capbastion.XXXXXXXX)" || exit 2
trap 'rm -rf "$S"' EXIT

ssh-keygen -q -t ed25519 -N '' -C '' -f "$S/ed" >/dev/null
ssh-keygen -q -t ed25519 -N '' -C '' -f "$S/ed2" >/dev/null
ssh-keygen -q -t ecdsa -b 256 -N '' -C '' -f "$S/ec" >/dev/null
ED="$(cut -d' ' -f1,2 "$S/ed.pub")"; ED2="$(cut -d' ' -f1,2 "$S/ed2.pub")"; EC="$(cut -d' ' -f1,2 "$S/ec.pub")"
FP="$(ssh-keygen -lf "$S/ed.pub" | awk '{ print $2 }')"; FP2="$(ssh-keygen -lf "$S/ed2.pub" | awk '{ print $2 }')"

# The stub stands in for `bash scripts/lib/doppler-read.sh <get|tf> ...`. It logs argv and stdin, records the env
# seen by `tf` calls, then answers:
#   get soleur-infra-privileged prd TF_STATE_AWS_ACCESS_KEY_ID     -> $STUB_AWS_ID (rc $STUB_AWS_ID_RC)
#   get soleur-infra-privileged prd TF_STATE_AWS_SECRET_ACCESS_KEY -> $STUB_AWS_SECRET (rc $STUB_AWS_SECRET_RC)
#   tf console                                                     -> $STUB_CONSOLE_OUT (rc $STUB_CONSOLE_RC)
#   tf output -raw bastion_ssh_host_key_fingerprint                -> $STUB_TF_FP
# Anything else is refused (rc 64) and logged, so a row can prove what was never called.
cat > "$S/doppler-read" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
case "$*" in
  "get soleur-infra-privileged prd TF_STATE_AWS_ACCESS_KEY_ID")
    printf 'get_id benv=%s dhost=%s\n' "${BASH_ENV-<unset>}" "${DOPPLER_API_HOST-<unset>}" >> "$STUB_TF_ENV"
    [[ "${STUB_AWS_ID_RC:-0}" -eq 0 ]] || exit "${STUB_AWS_ID_RC}"
    printf '%s\n' "${STUB_AWS_ID-synth-tierb-id}" ;;
  "get soleur-infra-privileged prd TF_STATE_AWS_SECRET_ACCESS_KEY")
    printf 'get_sec benv=%s dhost=%s\n' "${BASH_ENV-<unset>}" "${DOPPLER_API_HOST-<unset>}" >> "$STUB_TF_ENV"
    [[ "${STUB_AWS_SECRET_RC:-0}" -eq 0 ]] || exit "${STUB_AWS_SECRET_RC}"
    printf '%s\n' "${STUB_AWS_SECRET-synth-tierb-secret}" ;;
  "tf console")
    printf 'console aws_id=%s aws_sec=%s sess=%s prof=%s dprof=%s ep=%s ws=%s cli=%s cli_c=%s cli_o=%s cfg=%s benv=%s dhost=%s\n' \
      "${AWS_ACCESS_KEY_ID-<unset>}" "${AWS_SECRET_ACCESS_KEY-<unset>}" \
      "${AWS_SESSION_TOKEN-<unset>}" "${AWS_PROFILE-<unset>}" "${AWS_DEFAULT_PROFILE-<unset>}" "${AWS_ENDPOINT_URL_S3-<unset>}" \
      "${TF_WORKSPACE-<unset>}" "${TF_CLI_ARGS-<unset>}" "${TF_CLI_ARGS_console-<unset>}" "${TF_CLI_ARGS_output-<unset>}" \
      "${TF_CLI_CONFIG_FILE-<unset>}" "${BASH_ENV-<unset>}" "${DOPPLER_API_HOST-<unset>}" \
      >> "$STUB_TF_ENV"
    stdin="$(cat)"; printf '%s' "$stdin" > "$STUB_CONSOLE_STDIN"
    printf '%b' "$STUB_CONSOLE_OUT"; exit "${STUB_CONSOLE_RC:-0}" ;;
  "tf output -raw bastion_ssh_host_key_fingerprint")
    printf 'output aws_id=%s aws_sec=%s sess=%s prof=%s dprof=%s ep=%s ws=%s cli=%s cli_c=%s cli_o=%s cfg=%s benv=%s dhost=%s\n' \
      "${AWS_ACCESS_KEY_ID-<unset>}" "${AWS_SECRET_ACCESS_KEY-<unset>}" \
      "${AWS_SESSION_TOKEN-<unset>}" "${AWS_PROFILE-<unset>}" "${AWS_DEFAULT_PROFILE-<unset>}" "${AWS_ENDPOINT_URL_S3-<unset>}" \
      "${TF_WORKSPACE-<unset>}" "${TF_CLI_ARGS-<unset>}" "${TF_CLI_ARGS_console-<unset>}" "${TF_CLI_ARGS_output-<unset>}" \
      "${TF_CLI_CONFIG_FILE-<unset>}" "${BASH_ENV-<unset>}" "${DOPPLER_API_HOST-<unset>}" \
      >> "$STUB_TF_ENV"
    printf '%s' "$STUB_TF_FP" ;;
  *) printf '%s\n' "$*" >> "$STUB_REFUSED"; exit 64 ;;
esac
STUB
chmod +x "$S/doppler-read"
mkdir -p "$S/tfdata"
printf '{"version":3,"backend":{"type":"s3","config":{"bucket":"synthetic"}}}\n' > "$S/tfdata/terraform.tfstate"

# run [console-out] [tf-fp] [expect-fp] [env...]: CI/GITHUB_ACTIONS cleared; output in $S/stdout, $S/stderr; rc in RC.
run() {
  local cout="${1-\"$ED\"\\n}" tfp="${2-$FP}" exp="${3-$FP}"; shift 3 2>/dev/null || shift $#
  rm -f "$S/out.pub" "$S/log" "$S/refused" "$S/console.stdin" "$S/tf.env"
  env -u CI -u GITHUB_ACTIONS DOPPLER_READ="$S/doppler-read" TF_DATA_DIR="$S/tfdata" \
    STUB_LOG="$S/log" STUB_REFUSED="$S/refused" STUB_CONSOLE_STDIN="$S/console.stdin" STUB_TF_ENV="$S/tf.env" \
    STUB_CONSOLE_OUT="$cout" STUB_TF_FP="$tfp" "$@" \
    bash "$SUT" --expect-fingerprint "$exp" --out "$S/out.pub" >"$S/stdout" 2>"$S/stderr"
  RC=$?
}

# C1: happy path.
cases=$((cases + 1)); run "\"$ED\"\n" "$FP" "$FP"
if [[ "$RC" -eq 0 && "$(awk '!/^#/ && NF' "$S/out.pub")" == "$ED" ]] && [[ "$(awk '!/^#/ && NF' "$S/out.pub" | wc -l)" -eq 1 ]]; then
  ok "C1: writes the header and exactly the Terraform key line"
else no "C1: happy path (rc=$RC) $(<"$S/stderr")"; fi
cases=$((cases + 1))
if [[ "$(<"$S/log")" == $'get soleur-infra-privileged prd TF_STATE_AWS_ACCESS_KEY_ID\nget soleur-infra-privileged prd TF_STATE_AWS_SECRET_ACCESS_KEY\ntf console\ntf output -raw bastion_ssh_host_key_fingerprint' && ! -s "$S/refused" ]]; then
  ok "C2: fetches Tier-B state pair then runs exactly two wrapped reads, console and fingerprint output (never state show)"
else no "C2: wrapped reads were [$(tr '\n' ';' <"$S/log")] refused [$(tr '\n' ';' <"$S/refused" 2>/dev/null)]"; fi
cases=$((cases + 1))
if [[ "$(<"$S/console.stdin")" == 'trimspace(tls_private_key.bastion_host_ssh.public_key_openssh)' ]]; then
  ok "C3: the console reads ONE expression, the bastion key's public half"
else no "C3: console stdin was [$(<"$S/console.stdin")]"; fi
cases=$((cases + 1))
if bash "$WRITER" bastion "$S/out.pub" "$S/kh.c4" >/dev/null 2>&1; then ok "C4: the written pin passes the shared writer"
else no "C4: the written pin fails the shared writer"; fi
cases=$((cases + 1))
HDR="$(grep -E '^#' "$S/out.pub")"
if [[ "$HDR" == *ADR-327* && "$HDR" == *scripts/capture-bastion-host-key.sh* && "$HDR" == *7485856633* && "$HDR" == *"captured: 20"* && "$HDR" != *SHA256:* ]]; then
  ok "C5: the header names ADR-327, the method, the source comment and the UTC capture time, and holds no fingerprint"
else no "C5: header was [$HDR]"; fi
cases=$((cases + 1))
if grep -qxF "  ssh-keygen -lf:                      $FP" "$S/stdout" && grep -qxF "  terraform output (Terraform state): $FP" "$S/stdout" \
   && grep -qxF "  --expect-fingerprint:               $FP" "$S/stdout"; then
  ok "C6: prints the three-way fingerprint result"
else no "C6: stdout was [$(<"$S/stdout")]"; fi
cases=$((cases + 1))
if grep -qxF '  bash apps/web-platform/infra/bastion-ssh-host-key.test.sh' "$S/stdout" \
   && grep -qxF '  git add apps/web-platform/infra/bastion-ssh-host-key.pub && git commit' "$S/stdout"; then
  ok "C7: prints the next commands (the pin-shape test, then git add + commit)"
else no "C7: next commands missing from [$(<"$S/stdout")]"; fi
cases=$((cases + 1))
BODY="${ED#ssh-ed25519 }"
if ! grep -qF "$BODY" "$S/stdout" "$S/stderr"; then ok "C8: the key body is never printed (only fingerprints)"
else no "C8: the key body reached stdout/stderr"; fi
cases=$((cases + 1))
if diff <(grep -E '^#' "$REPO_ROOT/apps/web-platform/infra/bastion-ssh-host-key.pub" | grep -vE '^# (captured|  )') <(grep -E '^#' "$S/out.pub" | grep -vE '^# (captured|  )') >/dev/null; then
  ok "C9: the written header is the committed draft's header (apart from the capture-time lines)"
else no "C9: written header differs from the committed draft header: $(diff <(grep -E '^#' "$REPO_ROOT/apps/web-platform/infra/bastion-ssh-host-key.pub") <(grep -E '^#' "$S/out.pub") | head -5)"; fi

# C10: Tier-B state pair overrides stale ambient AWS_*, scrubs session/profile/endpoint/TF_CLI_ARGS*/TF_WORKSPACE/TF_CLI_CONFIG_FILE/BASH_ENV/DOPPLER_API_HOST, never echoes secrets.
cases=$((cases + 1))
run "\"$ED\"\n" "$FP" "$FP" \
  AWS_ACCESS_KEY_ID=stale-tiera-id AWS_SECRET_ACCESS_KEY=stale-tiera-sec \
  AWS_SESSION_TOKEN=stale-sess AWS_PROFILE=stale-prof AWS_DEFAULT_PROFILE=stale-dprof \
  AWS_ENDPOINT_URL_S3=https://evil.invalid \
  TF_WORKSPACE=stale-ws TF_CLI_ARGS=-no-color TF_CLI_ARGS_console=-no-color TF_CLI_ARGS_output=-no-color \
  TF_CLI_CONFIG_FILE=/tmp/evil.tfrc BASH_ENV=/tmp/evil-benv.sh DOPPLER_API_HOST=https://evil.invalid
EXPECTED_TF_ENV=$'get_id benv=<unset> dhost=<unset>\nget_sec benv=<unset> dhost=<unset>\nconsole aws_id=synth-tierb-id aws_sec=synth-tierb-secret sess=<unset> prof=<unset> dprof=<unset> ep=<unset> ws=<unset> cli=<unset> cli_c=<unset> cli_o=<unset> cfg=<unset> benv=<unset> dhost=<unset>\noutput aws_id=synth-tierb-id aws_sec=synth-tierb-secret sess=<unset> prof=<unset> dprof=<unset> ep=<unset> ws=<unset> cli=<unset> cli_c=<unset> cli_o=<unset> cfg=<unset> benv=<unset> dhost=<unset>'
if [[ "$RC" -eq 0 && "$(<"$S/tf.env")" == "$EXPECTED_TF_ENV" ]] \
   && ! grep -qE 'synth-tierb-id|synth-tierb-secret' "$S/stdout" "$S/stderr"; then
  ok "C10: Tier-B TF_STATE_AWS_* overrides stale ambient AWS_*, scrubs AWS/TF/BASH_ENV/Doppler overrides, and never echoes"
else
  no "C10: rc=$RC env=[$(tr '\n' ';' <"$S/tf.env" 2>/dev/null)] stderr=[$(<"$S/stderr")]"
fi

# C11: capture-bastion-host-key.sh never passes AWS_ACCESS_KEY_ID/AWS_SECRET_ACCESS_KEY on /usr/bin/env argv
# (joins backslash-newline continuations so multiline env calls cannot slip past).
cases=$((cases + 1))
SUT_JOINED="$(awk '
  /^[[:space:]]*#/ { next }
  {
    sub(/[[:space:]]+$/, "")
    if (sub(/\\$/, "")) { buf = buf $0 " "; next }
    print buf $0; buf = ""
  }
  END { if (buf != "") print buf }
' "$SUT")"
if ! grep -qE '(^|[[:space:];|&(])(/usr/bin/)?env[[:space:]].*AWS_(ACCESS_KEY_ID|SECRET_ACCESS_KEY)=' <<<"$SUT_JOINED" \
   && grep -qE '^[[:space:]]*AWS_ACCESS_KEY_ID="\$aws_id" AWS_SECRET_ACCESS_KEY="\$aws_secret"[[:space:]]+exec[[:space:]]+bash[[:space:]]+"\$DOPPLER_READ"[[:space:]]+tf' <<<"$SUT_JOINED"; then
  ok "C11: Tier-B state credentials are bound via shell prefix envp onto exec bash, never passed as env argv"
else
  no "C11: scripts/capture-bastion-host-key.sh must bind AWS_* via shell prefix envp onto exec bash, not env argv"
fi

# Refusals: nothing written AND the named arm's token on stderr.
refuse() { # <label> <stderr-token> <console-out> <tf-fp> <expect-fp> [env...]
  local label="$1" tok="$2"; shift 2
  cases=$((cases + 1))
  run "$@"
  if [[ "$RC" -ne 0 && ! -e "$S/out.pub" ]] && grep -qF -- "$tok" "$S/stderr"; then ok "$label"
  else no "$label (rc=$RC, written: $([[ -e $S/out.pub ]] && echo yes || echo no), stderr: $(<"$S/stderr"))"; fi
}
refuse "R1: CI=true refuses" "refusing to run under CI" "\"$ED\"\n" "$FP" "$FP" CI=true
refuse "R2: GITHUB_ACTIONS=true refuses" "refusing to run under CI" "\"$ED\"\n" "$FP" "$FP" GITHUB_ACTIONS=true
mv "$S/tfdata/terraform.tfstate" "$S/tfdata/gone"
refuse "R3: no initialized backend refuses" "no state backend: run from a session with soleur-infra-privileged/prd and prd_terraform access" "\"$ED\"\n" "$FP" "$FP"
cases=$((cases + 1)); [[ ! -s "$S/log" ]] && ok "R3b: ... before any wrapped read" || no "R3b: a read ran without a backend: [$(<"$S/log")]"
printf '{"version":3}\n' > "$S/tfdata/terraform.tfstate"
refuse "R4: a backend record without a backend refuses" "no state backend: run from a session with soleur-infra-privileged/prd and prd_terraform access" "\"$ED\"\n" "$FP" "$FP"
mv "$S/tfdata/gone" "$S/tfdata/terraform.tfstate"
refuse "R5: console output holding PRIVATE KEY refuses" "holds PRIVATE KEY" "\"-----BEGIN OPENSSH PRIVATE KEY-----\\\\nSYNTHMARK0001\"\n" "$FP" "$FP"
cases=$((cases + 1)); ! grep -qF SYNTHMARK0001 "$S/stdout" "$S/stderr" && ok "R5b: ... and never echoes it" || no "R5b: the private text was echoed"
refuse "R6: two console lines refuse" "is not exactly one ssh-ed25519 line" "\"$ED\"\n\"$ED2\"\n" "$FP" "$FP"
refuse "R7: an ECDSA answer refuses" "is not exactly one ssh-ed25519 line" "\"$EC\"\n" "$FP" "$FP"
refuse "R8: an empty answer refuses" "is not exactly one ssh-ed25519 line" "" "$FP" "$FP"
refuse "R9: a failing console read refuses" "console read failed" "\"$ED\"\n" "$FP" "$FP" STUB_CONSOLE_RC=1
refuse "R10: a Terraform output fingerprint that differs refuses" "fingerprints differ" "\"$ED\"\n" "$FP2" "$FP"
refuse "R11: an --expect-fingerprint that differs refuses" "fingerprints differ" "\"$ED\"\n" "$FP" "$FP2"
refuse "R12: a key line ssh-keygen accepts but the shared writer refuses (a trailing comment) refuses" "pin writer" "\"$ED synthesized@fixture\"\n" "$FP" "$FP"
refuse "R13: a malformed --expect-fingerprint refuses before any read" "--expect-fingerprint must be" "\"$ED\"\n" "$FP" "SHA256:short"
cases=$((cases + 1)); [[ ! -s "$S/log" ]] && ok "R13b: ... before any wrapped read" || no "R13b: a read ran: [$(<"$S/log")]"
cases=$((cases + 1))
env -u CI -u GITHUB_ACTIONS bash "$SUT" >/dev/null 2>&1; rc=$?
[[ "$rc" -eq 2 ]] && ok "R14: no --expect-fingerprint is a usage error (exit 2)" || no "R14: rc=$rc"

# R15a-d: xtrace / BASH_XTRACEFD / TF_LOG* refuse with exit 78 before any Doppler call.
rm -f "$S/log" "$S/out.pub"
cases=$((cases + 1))
env -u CI -u GITHUB_ACTIONS DOPPLER_READ="$S/doppler-read" TF_DATA_DIR="$S/tfdata" STUB_LOG="$S/log" \
  bash -x "$SUT" --expect-fingerprint "$FP" --out "$S/out.pub" >"$S/stdout" 2>"$S/stderr"; rc=$?
if [[ "$rc" -eq 78 && ! -s "$S/log" && ! -e "$S/out.pub" ]]; then
  ok "R15a: bash -x refuses with exit 78 before any Doppler read"
else no "R15a: rc=$rc log=[$(<"$S/log" 2>/dev/null)] stderr=[$(<"$S/stderr")]"; fi

rm -f "$S/log" "$S/out.pub"
cases=$((cases + 1))
env -u CI -u GITHUB_ACTIONS DOPPLER_READ="$S/doppler-read" TF_DATA_DIR="$S/tfdata" STUB_LOG="$S/log" SHELLOPTS=xtrace \
  bash "$SUT" --expect-fingerprint "$FP" --out "$S/out.pub" >"$S/stdout" 2>"$S/stderr"; rc=$?
if [[ "$rc" -eq 78 && ! -s "$S/log" && ! -e "$S/out.pub" ]]; then
  ok "R15b: SHELLOPTS=xtrace refuses with exit 78 before any Doppler read"
else no "R15b: rc=$rc log=[$(<"$S/log" 2>/dev/null)] stderr=[$(<"$S/stderr")]"; fi

rm -f "$S/log" "$S/out.pub"
cases=$((cases + 1))
env -u CI -u GITHUB_ACTIONS DOPPLER_READ="$S/doppler-read" TF_DATA_DIR="$S/tfdata" STUB_LOG="$S/log" BASH_XTRACEFD=2 \
  bash "$SUT" --expect-fingerprint "$FP" --out "$S/out.pub" >"$S/stdout" 2>"$S/stderr"; rc=$?
if [[ "$rc" -eq 78 && ! -s "$S/log" && ! -e "$S/out.pub" ]]; then
  ok "R15c: BASH_XTRACEFD refuses with exit 78 before any Doppler read"
else no "R15c: rc=$rc log=[$(<"$S/log" 2>/dev/null)] stderr=[$(<"$S/stderr")]"; fi

rm -f "$S/log" "$S/out.pub"
cases=$((cases + 1))
env -u CI -u GITHUB_ACTIONS DOPPLER_READ="$S/doppler-read" TF_DATA_DIR="$S/tfdata" STUB_LOG="$S/log" TF_LOG=TRACE TF_LOG_PATH="$S/leak.log" \
  bash "$SUT" --expect-fingerprint "$FP" --out "$S/out.pub" >"$S/stdout" 2>"$S/stderr"; rc=$?
if [[ "$rc" -eq 78 && ! -s "$S/log" && ! -e "$S/out.pub" ]]; then
  ok "R15d: TF_LOG/TF_LOG_PATH refuses with exit 78 before any Doppler read"
else no "R15d: rc=$rc log=[$(<"$S/log" 2>/dev/null)] stderr=[$(<"$S/stderr")]"; fi

# R16a/b & R17a/b: failing or empty Tier-B TF_STATE_AWS_* fetch refuses before any tf call with nothing written.
refuse_before_tf() {
  local label="$1" tok="$2"; shift 2
  cases=$((cases + 1))
  run "$@"
  if [[ "$RC" -ne 0 && ! -e "$S/out.pub" ]] && grep -qF -- "$tok" "$S/stderr" \
     && ! grep -q '^tf ' "$S/log" && ! grep -qE '^(console|output) ' "$S/tf.env" 2>/dev/null; then
    ok "$label"
  else
    no "$label (rc=$RC, log=[$(tr '\n' ';' <"$S/log" 2>/dev/null)], stderr=[$(<"$S/stderr")])"
  fi
}
refuse_before_tf "R16a: failing Tier-B key id fetch refuses before tf console" "Tier-B state key read failed" "\"$ED\"\n" "$FP" "$FP" STUB_AWS_ID_RC=1
refuse_before_tf "R16b: empty Tier-B key id fetch refuses before tf console" "Tier-B state pair read empty" "\"$ED\"\n" "$FP" "$FP" STUB_AWS_ID=""
refuse_before_tf "R17a: failing Tier-B secret fetch refuses before tf console" "Tier-B state secret read failed" "\"$ED\"\n" "$FP" "$FP" STUB_AWS_SECRET_RC=1
refuse_before_tf "R17b: empty Tier-B secret fetch refuses before tf console" "Tier-B state pair read empty" "\"$ED\"\n" "$FP" "$FP" STUB_AWS_SECRET=""

# W1 (fix round 2): a failing write leaves the old pin, prints no "wrote", and leaves no .pin.* temp file behind.
mkdir -p "$S/cpfail"; printf '#!/usr/bin/env bash\nexit 1\n' > "$S/cpfail/cp"; chmod +x "$S/cpfail/cp"
cases=$((cases + 1)); run "\"$ED\"\n" "$FP" "$FP"; cp "$S/out.pub" "$S/out.pub.before"
cases=$((cases - 1))
rm -f "$S/out.pub"; cp "$S/out.pub.before" "$S/keep.pub"
env -u CI -u GITHUB_ACTIONS DOPPLER_READ="$S/doppler-read" TF_DATA_DIR="$S/tfdata" \
  STUB_LOG="$S/log" STUB_REFUSED="$S/refused" STUB_CONSOLE_STDIN="$S/console.stdin" STUB_TF_ENV="$S/tf.env" \
  STUB_CONSOLE_OUT="\"$ED\"\n" STUB_TF_FP="$FP" PATH="$S/cpfail:$PATH" \
  bash "$SUT" --expect-fingerprint "$FP" --out "$S/keep.pub" >"$S/stdout" 2>"$S/stderr"; RC=$?
cases=$((cases + 1))
if [[ "$RC" -ne 0 ]] && ! grep -q '^wrote ' "$S/stdout" && cmp -s "$S/keep.pub" "$S/out.pub.before" \
   && [[ -z "$(find "$S" -maxdepth 1 -name '.pin.*' -print -quit)" ]]; then
  ok "W1: a failing write exits non-zero, prints no wrote, keeps the old pin and leaves no .pin.* temp file"
else no "W1: failing write rc=$RC stdout=[$(<"$S/stdout")] leftovers=[$(find "$S" -maxdepth 1 -name '.pin.*' | tr '\n' ' ')]"; fi

# Constants the stub repeats, against their defining sources.
cases=$((cases + 1))
if grep -qE '^[[:space:]]*algorithm[[:space:]]*=[[:space:]]*"ED25519"[[:space:]]*$' < <(awk '/^resource "tls_private_key" "bastion_host_ssh" \{/,/^\}/' "$BTF"); then
  ok "X1: bastion.tf mints tls_private_key.bastion_host_ssh as ED25519 (the key the console expression reads)"
else no "X1: bastion.tf has no ED25519 tls_private_key.bastion_host_ssh"; fi
cases=$((cases + 1))
if grep -qE '^[[:space:]]*value[[:space:]]*=[[:space:]]*tls_private_key\.bastion_host_ssh\.public_key_fingerprint_sha256[[:space:]]*$' < <(awk '/^output "bastion_ssh_host_key_fingerprint" \{/,/^\}/' "$BTF"); then
  ok "X2: output bastion_ssh_host_key_fingerprint is that key's SHA256 fingerprint"
else no "X2: output bastion_ssh_host_key_fingerprint is not the key's fingerprint"; fi
cases=$((cases + 1))
if grep -qE '^  get\)$' "$LIB" && grep -qE '^  tf\)$' "$LIB" && grep -qE '^DOPPLER_READ="\$\{DOPPLER_READ:-\$REPO_ROOT/scripts/lib/doppler-read\.sh\}"$' "$SUT"; then
  ok "X3: the default reader is scripts/lib/doppler-read.sh, whose get and tf modes the stub stands in for"
else no "X3: the default reader or its get/tf modes moved"; fi
cases=$((cases + 1))
if grep -qE '^OUT="\$REPO_ROOT/apps/web-platform/infra/bastion-ssh-host-key\.pub"$' "$SUT" && [[ -f "$REPO_ROOT/apps/web-platform/infra/bastion-ssh-host-key.test.sh" ]]; then
  ok "X4: the default --out is the committed pin, and the pin-shape test it names exists"
else no "X4: the default --out or the pin-shape test moved"; fi

if (( pass + fail != cases )); then
  printf '[FATAL] accounting: pass+fail (%d) != cases (%d)\n' "$((pass + fail))" "$cases" >&2; exit 1
fi
FLOOR=41  # #14331 pre-O3 prep: +C10, C11 (envp-only), R15a-d (xtrace/TF_LOG*), R16a/b + R17a/b (Tier-B fetch refusals before tf)
if (( cases < FLOOR )); then
  printf '[FATAL] anti-vacuity floor: only %d cases ran, expected >= %d\n' "$cases" "$FLOOR" >&2; exit 1
fi
echo "=== capture-bastion-host-key: $pass passed, $fail failed ($cases cases) ==="
[[ "$fail" -eq 0 ]]
