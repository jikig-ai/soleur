#!/usr/bin/env bash
# Pre-destroy interlocks for the Inngest host dispatch paths (plan:
# knowledge-base/project/plans/archive/20261209-001122-2026-12-08-fix-inngest-host-dispatch-pre-destroy-interlocks-plan.md, Phase 1,
# Guard Contract 1-3, Deepen-Pass Corrections D1-D5, D7, D9, D10).
#
# EXECUTED, never sourced: `bash tests/scripts/lib/inngest-replace-preflight.sh <subcommand>`. Every check runs BEFORE any
# terraform step, so a refusal costs nothing: no destroy has happened. A check that cannot read its input is an
# `[instrument-fault]`, which also fails the run; an unreadable instrument is never a pass.
#
#   scope [--plan <tfplan.json>] [--image-tag vX.Y.Z]
#       The pinned CLI version (inngest.tf) and arch (variables.tf default, or the plan's hcloud_server.inngest
#       after.server_type) must equal the single build named by ledger row 6's `verified for Inngest vX.Y.Z linux <arch>
#       only` sentence. `--image-tag` also reads the tag's baked version with the `image` reader and judges both.
#   image    The version and sha baked in the pinned bootstrap image (IREF in cloud-init-inngest.yml) must equal inngest.tf.
#   names    soleur-inngest/prd must hold no name the new host's boot isolation check (the CHKEOF heredoc in
#            cloud-init-inngest.yml, EXECUTED here, not copied) would reject, and at least six admitted names.
#   all      scope, image, names in that order; every refusal is printed, then a verdict block; exit 1 if any refused.
#
# Rehearsal: INNGEST_PREFLIGHT_REHEARSAL exactly `true` AND GITHUB_EVENT_NAME exactly `workflow_dispatch` downgrade a
# REFUSAL (never an instrument-fault) to `::warning::would refuse: [tag] ...` and exit 0, inside `all` only (D5). The plan
# step's later `scope --plan` is not downgraded: under plan_only the workflow carries a recorded `scope=refused:` verdict,
# and nothing else, on to the rehearsal report.
#
# Environment: GH_TOKEN + GITHUB_ACTOR (image: GHCR login), DOPPLER_TOKEN_INNGEST_FLIP_READ (names), RUNNER_TEMP (verdict
# file), GITHUB_STEP_SUMMARY (backfill command). Test seams, honoured ONLY when GITHUB_ACTIONS is unset: CRANE_BIN,
# INNGEST_PF_TF, INNGEST_PF_VARS, INNGEST_PF_LEDGER, INNGEST_PF_CLOUDINIT.
#
# Verdict file: when RUNNER_TEMP is set, $RUNNER_TEMP/inngest-preflight-verdicts.txt carries one line per check run,
# `<check>=<ok|refused|would-refuse|instrument-fault>[:<tag>]`; a re-run of a check keeps one line, the WORSE verdict (ok < would-refuse < refused < instrument-fault); `all` starts it fresh.
#
# Exit: 0 every check ok (or only downgraded refusals); 1 a refusal or an instrument-fault; 64 usage; 78 xtrace refused.
case "$-" in
  *x*) printf '::error::[xtrace] inngest-replace-preflight: refusing to run under xtrace (a credential is in scope)\n'; exit 78 ;;
esac
set -u
set -o pipefail
export LC_ALL=C

# Repo root from this file, never GITHUB_WORKSPACE (D9).
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
INFRA="$ROOT/apps/web-platform/infra"
TF_FILE="$INFRA/inngest.tf"
VARS_FILE="$INFRA/variables.tf"
LEDGER_FILE="$ROOT/scripts/encryption-posture-ledger.json"
CLOUDINIT_FILE="$INFRA/cloud-init-inngest.yml"
if [ -z "${GITHUB_ACTIONS-}" ]; then
  TF_FILE="${INNGEST_PF_TF:-$TF_FILE}"
  VARS_FILE="${INNGEST_PF_VARS:-$VARS_FILE}"
  LEDGER_FILE="${INNGEST_PF_LEDGER:-$LEDGER_FILE}"
  CLOUDINIT_FILE="${INNGEST_PF_CLOUDINIT:-$CLOUDINIT_FILE}"
fi
LEDGER_REL="scripts/encryption-posture-ledger.json"
LEDGER_PREFIX='dedicated inngest host -> web-platform app sdk_url poll'
IMAGE_REPO="ghcr.io/jikig-ai/soleur-inngest-bootstrap"
RE_VER='^v[0-9]+\.[0-9]+\.[0-9]+$'
RE_SHA='^[0-9a-f]{64}$'
RE_STYPE='^(cax|cpx|cx|ccx)[0-9]+$'
# The scope sentence is anchored POSITIVELY: the row must read exactly "Hop 1 is verified for Inngest vX.Y.Z linux <arch>
# only". A negated or hedged form ("is not verified", "cannot be verified", "is yet to be verified") has no such stem, so
# it refuses without a list of negation words to keep complete. Mirrored in hop1ScopeViolations
# (apps/web-platform/test/seo-config-rules.test.ts); the drift rows there run both readers on every form.
SCOPE_STEM="Hop 1 is "
# Every crane/curl/tar child starts from an EMPTY environment plus these: the job carries every Tier-B key (#8209).
# STUB_* names pass through so the suite's stubs can read their fixtures; no workflow sets one.
child_env() {
  local -a keep=()
  local v
  # STUB_* carries the suite's PATH-stub controls (the Actions-mode rows need them too); no runner sets one.
  while IFS= read -r v; do case "$v" in STUB_*) keep+=("$v=${!v}") ;; esac; done < <(compgen -e)
  env -i PATH="$PATH" HOME="${PRIV:-/nonexistent}" LC_ALL=C ${keep[@]+"${keep[@]}"} "$@"
}

DOWNGRADE=0
IMAGE_MODE=pinned
PRIV=""
CRANE=""
DCFG=""
CRANE_READY=0
CHECK_STATE=ok
CHECK_TAG=""
DETAIL=""
RESULTS=()
ANY_FAIL=0

# ---------------------------------------------------------------- output (D4)
# The ONLY path to a workflow command. Strips CR/LF and collapses `::`, so no dynamic string can open a second annotation.
emit() { # $1 = error|warning, $2 = text
  local m="$2"
  m="${m//$'\r'/}"
  m="${m//$'\n'/}"
  while [[ "$m" == *::* ]]; do m="${m//::/:}"; done
  printf '::%s::%s\n' "$1" "$m"
}

refuse() { # $1 = tag, $2 = message; every dynamic part is shape-validated before it reaches here, emit() strips the rest
  [ "$CHECK_STATE" = fault ] && return 0
  [ -n "$CHECK_TAG" ] || CHECK_TAG="$1"
  if [ "$DOWNGRADE" = 1 ]; then
    CHECK_STATE=would-refuse
    emit warning "would refuse: [$1] $2"
  else
    CHECK_STATE=refused
    emit error "[$1] $2"
  fi
}

# An instrument fault names the stage, the exit code and the byte length of stderr, never the bytes.
fault() { # $1 = stage, $2 = fixed message, $3 = rc (optional), $4 = stderr file (optional)
  local extra=""
  [ -n "${3-}" ] && extra=" rc=$3"
  if [ -n "${4-}" ] && [ -f "$4" ]; then extra="$extra stderr_bytes=$(wc -c < "$4" | tr -d '[:space:]')"; fi
  CHECK_STATE=fault
  CHECK_TAG=instrument-fault
  emit error "[instrument-fault] stage=$1 $2$extra"
}

_verdict_rank() { case "$1" in ok*) echo 0 ;; would-refuse*) echo 1 ;; refused*) echo 2 ;; *) echo 3 ;; esac; }

record_verdict() { # $1 = check, $2 = state, $3 = tag
  local f v tmp old
  [ -n "${RUNNER_TEMP-}" ] && [ -d "$RUNNER_TEMP" ] || return 0
  f="$RUNNER_TEMP/inngest-preflight-verdicts.txt"
  v="$2"
  case "$2" in refused|would-refuse) v="$2:$3" ;; fault) v="instrument-fault" ;; esac
  # Worst wins within one job: the plan step's `scope --plan` re-records scope, and an ok there must never erase the
  # `all` step's would-refuse (the rehearsal report would then print a command a real dispatch refuses).
  old="$( { [ -f "$f" ] && grep -m1 "^$1=" "$f"; } 2>/dev/null || true)"
  old="${old#*=}"
  if [ -n "$old" ] && [ "$(_verdict_rank "$old")" -gt "$(_verdict_rank "$v")" ]; then return 0; fi
  tmp="$f.tmp.$$"
  { [ -f "$f" ] && grep -v "^$1=" "$f"; printf '%s=%s\n' "$1" "$v"; } > "$tmp" 2>/dev/null
  mv -f "$tmp" "$f" 2>/dev/null || true
}

run_check() { # $1 = check name (scope|image|image-tag|names), $2.. = its args
  local name="$1" line
  shift
  CHECK_STATE=ok
  CHECK_TAG=""
  DETAIL=""
  case "$name" in
    scope) check_scope "$@" ;;
    image) check_image ;;
    image-tag) check_image_tag "$@"; name=image ;;
    names) check_names ;;
  esac
  case "$CHECK_STATE" in
    ok) line="$name=ok${DETAIL:+ $DETAIL}" ;;
    refused) line="$name=refused:$CHECK_TAG"; ANY_FAIL=1 ;;
    would-refuse) line="$name=would-refuse:$CHECK_TAG" ;;
    *) line="$name=instrument-fault"; ANY_FAIL=1 ;;
  esac
  record_verdict "$name" "$CHECK_STATE" "$CHECK_TAG"
  RESULTS+=("$line")
}

need_priv() {
  [ -n "$PRIV" ] && return 0
  PRIV="$(mktemp -d)" || { fault priv "cannot create a private directory"; return 1; }
  chmod 700 "$PRIV"
  trap 'rm -rf "$PRIV"' EXIT
}

# ---------------------------------------------------------------- readers
# Full-line # and // comments and /* */ blocks removed, CR dropped (the pins below must not be satisfiable by a comment).
strip_hcl() { # $1 = file
  tr -d '\r' < "$1" | awk '
    { line = $0; out = ""
      while (length(line)) {
        if (c) { i = index(line, "*/"); if (!i) { line = ""; break } line = substr(line, i + 2); c = 0 }
        else { i = index(line, "/*"); if (!i) { out = out line; line = "" } else { out = out substr(line, 1, i - 1); line = substr(line, i + 2); c = 1 } }
      }
      print out }' | grep -v '^[[:space:]]*\(#\|//\)'
}

# Exactly one `^\s*<name> = "<value>"` assignment; prints the value, rc 1 otherwise.
tf_assign() { # $1 = file, $2 = name
  local src hits
  src="$(strip_hcl "$1")" || return 1
  hits="$(printf '%s\n' "$src" | grep -E "^[[:space:]]*$2[[:space:]]*=" || true)"
  [ -n "$hits" ] && [ "$(printf '%s\n' "$hits" | wc -l | tr -d '[:space:]')" = 1 ] || return 1
  printf '%s\n' "$hits" | sed -n 's/^[[:space:]]*[A-Za-z0-9_]*[[:space:]]*=[[:space:]]*"\([^"]*\)"[[:space:]]*\(#.*\)\{0,1\}$/\1/p' | grep . || return 1
}

arch_of() { # $1 = hetzner server type -> arm64|amd64 ; rc 1 for an unrecognised type
  [[ "$1" =~ $RE_STYPE ]] || return 1
  case "$1" in cax*) printf arm64 ;; *) printf amd64 ;; esac
}

# The `default` of variable "inngest_server_type", brace-depth aware, strings ignored for the depth count.
vars_default_server_type() { # $1 = file
  strip_hcl "$1" | awk '
    /^[[:space:]]*variable[[:space:]]+"inngest_server_type"[[:space:]]*\{/ { inb = 1; depth = 0 }
    inb {
      if (depth == 1 && match($0, /^[[:space:]]*default[[:space:]]*=[[:space:]]*"[^"]*"/)) {
        v = substr($0, RSTART, RLENGTH); sub(/^[^"]*"/, "", v); sub(/"$/, "", v); print v; n++
      }
      s = $0; gsub(/"[^"]*"/, "", s)
      o = gsub(/\{/, "{", s); cl = gsub(/\}/, "}", s); depth += o - cl
      if (depth <= 0) inb = 0
    }
    END { exit(n == 1 ? 0 : 1) }'
}

# ---------------------------------------------------------------- scope
check_scope() { # [--plan file]
  local plan="${1-}" tfver stype arch lver larch ledger_hits row sentences n_sent errf
  [ -f "$TF_FILE" ] || { fault scope-read "inngest.tf is not readable"; return; }
  tfver="$(tf_assign "$TF_FILE" inngest_cli_version)" \
    || { fault scope-read "inngest.tf must carry exactly one inngest_cli_version assignment"; return; }
  [[ "$tfver" =~ $RE_VER ]] || { fault scope-read "inngest_cli_version is not shaped vX.Y.Z"; return; }

  if [ -n "$plan" ]; then
    [ -f "$plan" ] || { fault scope-plan "the plan json is not readable"; return; }
    local n unk
    n="$(jq -r '[.resource_changes[]? | select(.address == "hcloud_server.inngest")] | length' "$plan" 2>/dev/null)" \
      || { fault scope-plan "the plan json is not parseable"; return; }
    [ "$n" = 1 ] || { fault scope-plan "the plan does not carry exactly one hcloud_server.inngest change"; return; }
    unk="$(jq -r '.resource_changes[] | select(.address == "hcloud_server.inngest") | (.change.after_unknown.server_type // false) | tostring' "$plan" 2>/dev/null)" \
      || { fault scope-plan "the plan json is not parseable"; return; }
    [ "$unk" = false ] || { fault scope-plan "the plan's hcloud_server.inngest server_type is unknown until apply"; return; }
    stype="$(jq -r '.resource_changes[] | select(.address == "hcloud_server.inngest") | .change.after.server_type | if type == "string" then . else "" end' "$plan" 2>/dev/null)" \
      || { fault scope-plan "the plan json is not parseable"; return; }
    arch="$(arch_of "$stype")" || { fault scope-plan "the plan's hcloud_server.inngest has no recognisable after.server_type"; return; }
  else
    [ -f "$VARS_FILE" ] || { fault scope-read "variables.tf is not readable"; return; }
    stype="$(vars_default_server_type "$VARS_FILE")" \
      || { fault scope-read "variables.tf must carry exactly one inngest_server_type default"; return; }
    arch="$(arch_of "$stype")" || { fault scope-read "inngest_server_type default is not a recognised Hetzner type"; return; }
  fi

  [ -f "$LEDGER_FILE" ] || { refuse scope-ledger-unreadable "the encryption posture ledger ($LEDGER_REL) is not readable; a dispatch cannot be judged against it."; return; }
  ledger_hits="$(jq -r --arg p "$LEDGER_PREFIX" '[.connections[]? | select((.connection | type) == "string" and (.connection | startswith($p)))] | length' "$LEDGER_FILE" 2>/dev/null)" \
    || { refuse scope-ledger-unreadable "the encryption posture ledger ($LEDGER_REL) is not parseable."; return; }
  if [ "$ledger_hits" != 1 ]; then
    refuse scope-ledger-unreadable "$LEDGER_REL must carry exactly one row labelled \"$LEDGER_PREFIX\" (found $ledger_hits)."
    return
  fi
  row="$(jq -r --arg p "$LEDGER_PREFIX" '.connections[] | select((.connection | type) == "string" and (.connection | startswith($p))) | .in_transit.does_not_defend | if type == "string" then . else "" end' "$LEDGER_FILE" 2>/dev/null | tr -d '\r')" \
    || { refuse scope-ledger-unreadable "the ledger row's does_not_defend is not readable ($LEDGER_REL)."; return; }
  sentences="$(printf '%s' "$row" | grep -oE 'verified for Inngest v[0-9]+\.[0-9]+\.[0-9]+ linux (amd64|arm64) only' || true)"
  n_sent=0
  [ -n "$sentences" ] && n_sent="$(printf '%s\n' "$sentences" | wc -l | tr -d '[:space:]')"
  if [ "$n_sent" != 1 ]; then
    refuse scope-ledger-unreadable "the ledger row must carry exactly one \"verified for Inngest vX.Y.Z linux <arch> only\" sentence (found $n_sent) in $LEDGER_REL."
    return
  fi
  if [[ "$row" != *"${SCOPE_STEM}${sentences}"* ]]; then
    refuse scope-ledger-unreadable "the ledger row's scope sentence must read exactly \"${SCOPE_STEM}${sentences}\" in $LEDGER_REL; a negated or hedged form verifies nothing."
    return
  fi
  lver="$(printf '%s' "$sentences" | sed -n 's/^verified for Inngest \(v[0-9.]*\) linux .*$/\1/p')"
  larch="$(printf '%s' "$sentences" | sed -n 's/^verified for Inngest v[0-9.]* linux \(amd64\|arm64\) only$/\1/p')"
  if [ "$lver" != "$tfver" ] || [ "$larch" != "$arch" ]; then
    refuse scope-out-of-ledger "this dispatch would boot Inngest $tfver linux $arch, but the ledger row names $lver linux $larch only (hop 1, the public-CA TLS leg). No destroy has happened. For a NEW build the remedy is the hop-1 re-take on it and its evidence comment on #12742, then the sentence in $LEDGER_REL; editing the sentence alone does not make the leg verified. For a ROLLBACK to a build already measured (v1.45.1 linux amd64, #12742 comment 7317031018), rotate the sentence back in the same revert commit, citing that comment (inngest-cli.provenance.md, Previous known-good pin)."
    return
  fi
  DETAIL="version=$tfver arch=$arch"
}

# ---------------------------------------------------------------- crane (D2, D7)
CRANE_VERSION="v0.20.2"
ensure_crane() {
  [ "$CRANE_READY" = 1 ] && return 0
  need_priv || return 1
  local d="$PRIV/crane" tgz url errf="$PRIV/crane-install.err" rc=0
  mkdir -p "$d"
  if [ -z "${GITHUB_ACTIONS-}" ] && [ -n "${CRANE_BIN-}" ]; then
    [ -x "$CRANE_BIN" ] || { fault crane-install "CRANE_BIN is not an executable"; return 1; }
    CRANE="$CRANE_BIN"
  else
    CRANE_SHA256="c14340087103ba9dadf61d45acd20675490fd0ccbd56ac7901fc1b502137f44b"
    tgz="$d/crane.tgz"
    url="https://github.com/google/go-containerregistry/releases/download/${CRANE_VERSION}/go-containerregistry_Linux_x86_64.tar.gz"
    child_env curl --fail --proto '=https' -sSL -o "$tgz" "$url" 2>"$errf" || rc=$?
    [ "$rc" -eq 0 ] || { fault crane-install "the pinned crane download failed" "$rc" "$errf"; return 1; }
    rc=0
    printf '%s  %s\n' "$CRANE_SHA256" "$tgz" | sha256sum -c - >/dev/null 2>"$errf" || rc=$?
    [ "$rc" -eq 0 ] || { fault crane-install "the pinned crane download failed its sha256 check" "$rc" "$errf"; return 1; }
    rc=0
    child_env tar -xzf "$tgz" -C "$d" crane 2>"$errf" || rc=$?
    [ "$rc" -eq 0 ] && [ -x "$d/crane" ] || { fault crane-install "the pinned crane archive did not yield a crane binary" "$rc" "$errf"; return 1; }
    CRANE="$d/crane"
  fi
  DCFG="$PRIV/docker"
  mkdir -p "$DCFG"
  chmod 700 "$DCFG"
  CRANE_READY=1
}

# crane never sees a token in its environment: it starts from an empty one, and the GHCR login rides stdin (D2).
run_crane() {
  child_env DOCKER_CONFIG="$DCFG" timeout 60 "$CRANE" "$@"
}

crane_login() {
  local rc=0 errf="$PRIV/crane-login.err"
  [ -n "${GH_TOKEN-}" ] || { fault crane-login "GH_TOKEN is empty"; return 1; }
  [ -n "${GITHUB_ACTOR-}" ] || { fault crane-login "GITHUB_ACTOR is empty"; return 1; }
  printf '%s' "$GH_TOKEN" | run_crane auth login ghcr.io -u "$GITHUB_ACTOR" --password-stdin >/dev/null 2>"$errf" || rc=$?
  [ "$rc" -eq 0 ] || { fault crane-login "the GHCR login failed" "$rc" "$errf"; return 1; }
}

# ---------------------------------------------------------------- image
# $1 = repo@sha256:digest to read, $2 = a label for messages (tag or IREF version)
image_judge() {
  local ref="$1" label="$2" cfg errf="$PRIV/crane-config.err" rc=0 tfver tfsha
  local nv ns bver bsha okv oks shown_v shown_s lo
  tfver="$(tf_assign "$TF_FILE" inngest_cli_version)" \
    || { fault image-read "inngest.tf must carry exactly one inngest_cli_version assignment"; return 1; }
  tfsha="$(tf_assign "$TF_FILE" inngest_cli_sha256)" \
    || { fault image-read "inngest.tf must carry exactly one inngest_cli_sha256 assignment"; return 1; }
  [[ "$tfver" =~ $RE_VER ]] && [[ "$tfsha" =~ $RE_SHA ]] \
    || { fault image-read "inngest.tf pin is not shaped vX.Y.Z / 64 hex"; return 1; }
  cfg="$(run_crane config "$ref" 2>"$errf")" || rc=$?
  [ "$rc" -eq 0 ] || { fault image-config "crane config failed" "$rc" "$errf"; return 1; }
  jq -e 'type == "object"' <<<"$cfg" >/dev/null 2>&1 || { fault image-config "the image config is not a JSON object"; return 1; }
  nv="$(jq -r '[.config.Env[]? | select(type == "string" and startswith("INNGEST_CLI_VERSION="))] | length' <<<"$cfg" 2>/dev/null)" || { fault image-config "the image config Env is unreadable"; return 1; }
  ns="$(jq -r '[.config.Env[]? | select(type == "string" and startswith("INNGEST_CLI_SHA256="))] | length' <<<"$cfg" 2>/dev/null)" || { fault image-config "the image config Env is unreadable"; return 1; }
  if [ "$nv" != 1 ] || [ "$ns" != 1 ]; then
    fault image-config "the image config Env must carry exactly one INNGEST_CLI_VERSION= and one INNGEST_CLI_SHA256= entry (found $nv and $ns)"
    return 1
  fi
  bver="$(jq -r '[.config.Env[] | select(type == "string" and startswith("INNGEST_CLI_VERSION="))][0] | ltrimstr("INNGEST_CLI_VERSION=")' <<<"$cfg" 2>/dev/null)" || { fault image-config "the image config Env is unreadable"; return 1; }
  bsha="$(jq -r '[.config.Env[] | select(type == "string" and startswith("INNGEST_CLI_SHA256="))][0] | ltrimstr("INNGEST_CLI_SHA256=")' <<<"$cfg" 2>/dev/null)" || { fault image-config "the image config Env is unreadable"; return 1; }
  okv=0; oks=0
  [[ "$bver" =~ $RE_VER ]] && okv=1
  [[ "$bsha" =~ $RE_SHA ]] && oks=1
  shown_v="<non-conforming>"; [ "$okv" = 1 ] && shown_v="$bver"
  shown_s="<non-conforming>"; [ "$oks" = 1 ] && shown_s="$bsha"
  if [ "$okv" = 1 ] && [ "$oks" = 1 ] && [ "$bver" = "$tfver" ] && [ "$bsha" = "$tfsha" ]; then
    DETAIL="baked=$bver image=$label"
    return 0
  fi
  if [ "$okv" = 1 ] && [ "$bver" != "$tfver" ]; then
    lo="$(printf '%s\n%s\n' "$bver" "$tfver" | sort -V | head -n 1)"
    if [ "$IMAGE_MODE" = tag ] && [ "$lo" = "$bver" ]; then
      refuse image-version-mismatch "the dispatched tag $label bakes INNGEST_CLI_VERSION=$shown_v, OLDER than inngest_cli_version=$tfver on this ref. Nothing was deployed. A rollback is a revert of the inngest.tf bump (and the ledger sentence) on main first, then this dispatch."
    elif [ "$IMAGE_MODE" = tag ]; then
      refuse image-version-mismatch "the dispatched tag $label bakes INNGEST_CLI_VERSION=$shown_v, NEWER than inngest_cli_version=$tfver on this ref. Nothing was deployed. Merge the inngest.tf bump (with its hop-1 re-take and ledger sentence) first, then this dispatch."
    elif [ "$lo" = "$bver" ]; then
      refuse image-version-mismatch "the pinned bootstrap image ($label) bakes INNGEST_CLI_VERSION=$shown_v, OLDER than inngest_cli_version=$tfver in the applied ref. No destroy has happened. Wait for the auto-authored pin PR (inngest-cli.provenance.md step 7) to merge, then re-dispatch."
    else
      refuse image-version-mismatch "the pinned bootstrap image ($label) bakes INNGEST_CLI_VERSION=$shown_v, NEWER than inngest_cli_version=$tfver in the applied ref: inngest.tf was reverted ahead of the image. No destroy has happened. Finish the rollback: the reverted pin's IREF must land too (inngest-cli.provenance.md, Previous known-good pin; its ledger sentence step keeps scope passing). Do not delete any tag."
    fi
  elif [ "$okv" = 1 ] && [ "$IMAGE_MODE" = tag ]; then
    refuse image-version-mismatch "the dispatched tag $label bakes INNGEST_CLI_VERSION=$shown_v (equal to inngest.tf) but INNGEST_CLI_SHA256=$shown_s differs from inngest_cli_sha256=$tfsha on this ref. Nothing was deployed. Dispatch a tag built from this ref's inngest.tf."
  elif [ "$okv" = 1 ]; then
    refuse image-version-mismatch "the pinned bootstrap image ($label) bakes INNGEST_CLI_VERSION=$shown_v (equal to inngest.tf) but INNGEST_CLI_SHA256=$shown_s differs from inngest_cli_sha256=$tfsha. No destroy has happened. Wait for the auto-authored pin PR (inngest-cli.provenance.md step 7), then re-dispatch."
  elif [ "$IMAGE_MODE" = tag ]; then
    refuse image-version-mismatch "the dispatched tag $label bakes INNGEST_CLI_VERSION=$shown_v and INNGEST_CLI_SHA256=$shown_s, which do not carry the expected shapes; inngest.tf pins $tfver. Nothing was deployed."
  else
    refuse image-version-mismatch "the pinned bootstrap image ($label) bakes INNGEST_CLI_VERSION=$shown_v and INNGEST_CLI_SHA256=$shown_s, which do not carry the expected shapes; inngest.tf pins $tfver. No destroy has happened."
  fi
  return 0
}

print_backfill() { # $1 = bootstrap image tag vX.Y.Z
  local text="mirror_only backfill (zot half, interim): gh workflow run build-inngest-bootstrap-image.yml -f ref=vinngest-$1 -f mirror_only=true"
  if [ -n "${GITHUB_STEP_SUMMARY-}" ]; then printf '%s\n' "$text" >> "$GITHUB_STEP_SUMMARY" 2>/dev/null || true; else printf '%s\n' "$text"; fi
}

check_image() {
  local lines strict loose iref tag dig
  [ -f "$CLOUDINIT_FILE" ] || { fault image-read "cloud-init-inngest.yml is not readable"; return; }
  lines="$(tr -d '\r' < "$CLOUDINIT_FILE")"
  strict="$(printf '%s\n' "$lines" | grep -E "^[[:space:]]*IREF=ghcr\.io/jikig-ai/soleur-inngest-bootstrap:v[0-9.]+@sha256:[0-9a-f]{64}$" || true)"
  loose="$(printf '%s\n' "$lines" | grep -E '^[[:space:]]*IREF=ghcr\.io/' || true)"
  if [ -z "$strict" ] || [ "$(printf '%s\n' "$strict" | wc -l | tr -d '[:space:]')" != 1 ] \
    || [ "$(printf '%s\n' "$loose" | wc -l | tr -d '[:space:]')" != 1 ]; then
    fault image-read "cloud-init-inngest.yml must carry exactly one well-formed IREF=ghcr.io/jikig-ai/soleur-inngest-bootstrap:vX.Y.Z@sha256:<64 hex> line"
    return
  fi
  iref="${strict#*IREF=}"
  tag="${iref#*:}"; tag="${tag%%@*}"
  dig="${iref#*@}"
  ensure_crane || return
  crane_login || return
  image_judge "$IMAGE_REPO@$dig" "$tag" || return
  unset GH_TOKEN
  print_backfill "$tag"
}

check_image_tag() { # $1 = bootstrap image tag vX.Y.Z
  local tag="$1" dig errf rc=0
  IMAGE_MODE=tag
  ensure_crane || return
  errf="$PRIV/crane-digest.err"
  crane_login || return
  dig="$(run_crane digest "$IMAGE_REPO:$tag" 2>"$errf")" || rc=$?
  [ "$rc" -eq 0 ] || { fault image-digest "crane digest failed" "$rc" "$errf"; return; }
  [[ "$dig" =~ ^sha256:[0-9a-f]{64}$ ]] || { fault image-digest "crane digest did not print a sha256 digest"; return; }
  image_judge "$IMAGE_REPO@$dig" "$tag" || return
  unset GH_TOKEN
}

# ---------------------------------------------------------------- names (D1, D3)
# The WHOLE heredoc body between `<<'CHKEOF'` and the closing CHKEOF; exactly one pair; dedented by the closer's indent.
extract_chk_body() { # $1 = file ; prints the body, rc 1 on any contract break
  local -a L
  local i line opens=0 closes=0 oi=-1 ci=-1 indent="" re_open re_close
  re_open="<<'CHKEOF'[[:space:]]*\$"
  re_close='^([[:space:]]*)CHKEOF[[:space:]]*$'
  L=()
  while IFS= read -r line || [ -n "$line" ]; do L+=("$line"); done < <(tr -d '\r' < "$1")  # no mapfile: bash 3.2
  for i in "${!L[@]}"; do
    line="${L[$i]}"
    if [[ "$line" =~ $re_open ]]; then
      opens=$((opens + 1)); oi=$i
    elif [[ "$line" =~ $re_close ]]; then
      closes=$((closes + 1)); ci=$i; indent="${BASH_REMATCH[1]}"
    fi
  done
  [ "$opens" -eq 1 ] && [ "$closes" -eq 1 ] && [ "$ci" -gt "$oi" ] || return 1
  for ((i = oi + 1; i < ci; i++)); do
    line="${L[$i]}"
    if [ -z "${line//[[:space:]]/}" ]; then printf '\n'; continue; fi
    [[ "$line" == "$indent"* ]] || return 1
    printf '%s\n' "${line#"$indent"}"
  done
}

# The body is `set -euo pipefail` plus ONE doppler|jq|grep|awk pipeline; anything else is not the check we mean to run.
chk_shape_ok() { # $1 = body
  local -a B=()
  local line q="'" re prog
  while IFS= read -r line; do [ -n "${line//[[:space:]]/}" ] && B+=("$line"); done <<<"$1"
  [ "${#B[@]}" -eq 2 ] && [ "${B[0]}" = "set -euo pipefail" ] || return 1
  re="^doppler secrets --only-names --json \\| jq -r ${q}keys\\[\\]${q} \\| grep -v ${q}\\^DOPPLER_${q} \\| awk -v re=${q}([^${q}]*)${q} ${q}([^${q}]*)${q}\$"
  [[ "${B[1]}" =~ $re ]] || return 1
  prog="${BASH_REMATCH[2]}"
  # shellcheck disable=SC2016
  # `||` is awk's own OR (the floor test); a lone `|` would be an output pipe, `>` a redirect.
  case "${prog//||/}" in
    *system*|*getline*|*'>'*|*'|'*|*'`'*|*'$('*|*close*|*ENVIRON*) return 1 ;;
  esac
  return 0
}

check_names() {
  local tok="${DOPPLER_TOKEN_INNGEST_FLIP_READ-}" raw reduced errf rc=0 body wd stub out berr
  local fs n_total n_inngest f
  local -a foreign=()
  [ -n "$tok" ] || { fault names-token "DOPPLER_TOKEN_INNGEST_FLIP_READ is empty"; return; }
  command -v doppler >/dev/null 2>&1 || { fault names-read "doppler is not installed"; return; }
  command -v jq >/dev/null 2>&1 || { fault names-read "jq is not installed"; return; }
  [ -f "$CLOUDINIT_FILE" ] || { fault names-extract "cloud-init-inngest.yml is not readable"; return; }
  need_priv || return
  errf="$PRIV/names-read.err"
  body="$(extract_chk_body "$CLOUDINIT_FILE")" \
    || { fault names-extract "cloud-init-inngest.yml must carry exactly one <<'CHKEOF' ... CHKEOF pair with a consistent indent"; return; }
  chk_shape_ok "$body" || { fault names-shape "the CHKEOF body is not the pinned set -euo pipefail plus one doppler|jq|grep|awk pipeline"; return; }

  raw="$(child_env DOPPLER_TOKEN="$tok" timeout 30 doppler secrets --only-names --json -p soleur-inngest -c prd 2>"$errf")" || rc=$?
  unset DOPPLER_TOKEN_INNGEST_FLIP_READ tok
  [ "$rc" -eq 0 ] || { fault names-read "the doppler names read failed" "$rc" "$errf"; return; }
  reduced="$(printf '%s' "$raw" | jq -c 'if type == "object" then (keys | map({(.): null}) | add // {}) else error("not an object") end' 2>/dev/null)" \
    || { fault names-read "the doppler names read is not a JSON object"; return; }
  [ -n "$reduced" ] || { fault names-read "the doppler names read was empty"; return; }
  raw=""
  stub="$PRIV/stub"
  mkdir -p "$stub"
  printf '%s\n' "$reduced" > "$PRIV/names.json"
  chmod 600 "$PRIV/names.json"
  printf '#!%s\n[ "$*" = "secrets --only-names --json" ] || exit 64\ncat %q\n' "$(command -v bash)" "$PRIV/names.json" > "$stub/doppler"
  chmod 700 "$stub/doppler"
  wd="$(mktemp -d "$PRIV/w.XXXXXX")" || { fault names-exec "cannot create a working directory"; return; }
  berr="$PRIV/names-body.err"
  rc=0
  out="$(cd "$wd" && timeout 30 env -i PATH="$stub:/usr/bin:/bin" HOME="$PRIV" bash -s <<<"$body" 2>"$berr")" || rc=$?
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 1 ]; then fault names-exec "the extracted check did not run to a verdict" "$rc" "$berr"; return; fi

  local re_out='^(\.foreign=[A-Z0-9_]{1,64})*\.n_total=[0-9]+\.n_inngest=[0-9]+$'
  local re_tail='\.n_total=[0-9]+\.n_inngest=[0-9]+$'
  if [[ "$out" =~ $re_out ]]; then
    fs="${out%.n_total=*}"
    n_total="${out##*.n_total=}"; n_total="${n_total%%.n_inngest=*}"
    n_inngest="${out##*.n_inngest=}"
    for f in ${fs//.foreign=/ }; do foreign+=("$f"); done  # each already matched [A-Z0-9_]{1,64} in re_out
    if [ "$rc" -eq 0 ]; then
      [ "${#foreign[@]}" -eq 0 ] || { fault names-exec "the extracted check passed but reported foreign names" 0 "$berr"; return; }
      # The boot check counts names and never asks for this one, but a boot without it is FATAL: refuse only what is doomed.
      jq -e 'has("INNGEST_REDIS_LUKS_KEY")' "$PRIV/names.json" >/dev/null 2>&1 \
        || { refuse names-luks-key "soleur-inngest/prd holds no INNGEST_REDIS_LUKS_KEY. A replace now would destroy the host, and the new one would stop at boot because it cannot open the Redis volume. Do not set a value by hand: follow runbook inngest-luks-cutover-6894.md section 5c, Doppler secret deleted."; return; }
      DETAIL="n_total=$n_total n_inngest=$n_inngest"
      return
    fi
  elif [ "$rc" -eq 1 ] && [[ "$out" =~ $re_tail ]]; then
    # The check ran to its verdict, but a name did not fit [A-Z0-9_]{1,64}: foreign by definition, never echoed.
    n_total="${out##*.n_total=}"; n_total="${n_total%%.n_inngest=*}"
    n_inngest="${out##*.n_inngest=}"
    foreign+=("<non-conforming>")
  else
    fault names-output "the extracted check printed output outside the pinned shape" "$rc" "$berr"
    return
  fi
  if [ "${#foreign[@]}" -gt 0 ]; then
    local shown="${foreign[*]}"
    shown="${shown// /, }"
    refuse foreign-secret-name "soleur-inngest/prd holds name(s) the new host's boot isolation check rejects (names only, never values): $shown. A replace now would destroy the host, then FATAL at the isolation check on the new one. Remove or relocate them first."
  fi
  # The body's non-zero status is the verdict: with no foreign name left, the floor is what refused.
  if [ "${#foreign[@]}" -eq 0 ] || [ "$n_inngest" -lt 6 ]; then
    refuse names-floor "soleur-inngest/prd: the boot isolation check's floor refuses this set (n_inngest=$n_inngest of n_total=$n_total admitted; it requires at least 6). No destroy has happened."
  fi
  [ "$CHECK_STATE" = ok ] && fault names-exec "the extracted check refused but no refusal could be derived" "$rc" "$berr"
  return 0
}

# ---------------------------------------------------------------- dispatch
usage() { printf '::error::[usage] %s scope [--plan <tfplan.json>] [--image-tag vX.Y.Z] | image | names | all\n' "$(basename "$0")"; exit 64; }

finish() {
  local r summary="" any=0
  for r in "${RESULTS[@]}"; do printf '%s\n' "$r"; done
  if [ "${#RESULTS[@]}" -gt 1 ]; then
    for r in "${RESULTS[@]}"; do summary="$summary${summary:+ }${r%% *}"; done
    printf 'verdicts: %s\n' "$summary"
  fi
  [ "$ANY_FAIL" -eq 0 ] || any=1
  exit "$any"
}

[ "$#" -ge 1 ] || usage
SUB="$1"
shift
case "$SUB" in
  scope)
    PLAN=""
    TAG=""
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --plan) [ "$#" -ge 2 ] || usage; PLAN="$2"; shift 2 ;;
        --image-tag) [ "$#" -ge 2 ] || usage; TAG="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    if [ -n "$TAG" ] && ! [[ "$TAG" =~ $RE_VER ]]; then usage; fi
    run_check scope "$PLAN"
    [ -z "$TAG" ] || run_check image-tag "$TAG"
    finish ;;
  image) [ "$#" -eq 0 ] || usage; run_check image; finish ;;
  names) [ "$#" -eq 0 ] || usage; run_check names; finish ;;
  all)
    [ "$#" -eq 0 ] || usage
    if [ "${INNGEST_PREFLIGHT_REHEARSAL-}" = "true" ] && [ "${GITHUB_EVENT_NAME-}" = "workflow_dispatch" ]; then DOWNGRADE=1; fi
    if [ -n "${RUNNER_TEMP-}" ] && [ -d "$RUNNER_TEMP" ]; then : > "$RUNNER_TEMP/inngest-preflight-verdicts.txt" 2>/dev/null || true; fi
    run_check scope ""
    run_check image
    run_check names
    finish ;;
  *) usage ;;
esac
