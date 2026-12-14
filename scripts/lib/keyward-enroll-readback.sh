#!/usr/bin/env bash
# keyward-enroll-readback.sh — the post-replace keyward readback and the reboot route's reopen
# read (keyward slice B-2, #13890, ADR-341; plan §5 "Boot verify" and §5b; rulings T7, S4, PR-D3).
#
# WHAT IT READS. The git-data host emits, through git-data-emit, one Better Stack row per enroll
# (`keyward_enroll_ok` info / `keyward_enroll` error) and one per reopen (`luks_reopen_ok` /
# `luks_reopen_fallback`). Each row carries `label` and `server_id` (the instance id from
# /var/lib/cloud/data/instance-id, S4) as top-level fields. Every read here is FIELD-SCOPED: stage,
# label and server_id are compared as parsed fields and the read is anchored on Better Stack's ingest
# clock (`dt > fromUnixTimestamp(<since>)`, AP-027), so a row from a destroyed host generation, a
# rehearsal host or another label can never feed a printout. Table pin, credential scope and the
# answered/classify helpers are git-data-boot-signal-poll.sh's; kwrb_read mirrors git_data_boot_read.
#
# WHAT IT NEVER DOES. It never fails the replace (T7): every outcome of keyward_enroll_readback is
# rc 0, except a wiring fault in its own arguments (rc 2). It never prints an `ack-recovery` line from
# a `keyward_enroll` error row, from a `keyward_escrow` line (it never reads one), from another
# server id, or when two rows of the same host disagree on r_sha256/age_r_sha256 or a value fails its
# 64/64/16-hex shape. Row integrity rests on the Better Stack ingest token, so a forged row can only
# cause a refusal; `ack-recovery --expect-*` against keyward's own record is the binding check.
#
# FUNCTIONS (contract shared with git-data-host-reboot.yml and git-data-rung2-rehearsal.yml):
#   keyward_enroll_readback <label> <server_id> <since_epoch> [max_polls=20] [interval_s=30]
#                                                           when interval_s > 0, wall-clock bound
#                                                           max_polls x interval_s (+ one read)
#   keyward_enroll_row_present <label> <server_id> [since]  rc 0 present, 1 absent, 2 unreadable/bad args
#                                                           (counts ok rows and mode=birth failure rows)
#   keyward_reopen_verify <label> <server_id> <since_epoch> <verify|any> [max_polls=20] [interval_s=30]
#                                                           rc 0 green, 1 red, 2 bad args/unreadable
#   keyward_git_data_server_id                              prints the live soleur-git-data id (Hetzner)
#   keyward_enroll_readback_step <label> <since_epoch>      the apply workflow's step body; rc 0 always
# Every read needs DOPPLER_TOKEN (prd_terraform) in the environment, like the boot poll.

_kwrb_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/git-data-boot-signal-poll.sh
. "$_kwrb_dir/git-data-boot-signal-poll.sh"

# The SQL takes its operands from these globals, set only by _kwrb_rows after validation:
# _git_data_bs_read calls an argument-less SQL function.
KWRB_LABEL=""; KWRB_SERVER=""; KWRB_SINCE=""; KWRB_KIND=""
KWRB_ROWS=""; KWRB_CLASS="none"; KWRB_REPRINT_WARNED=0
# The rows that can decide birth state (C4): every keyward_enroll_ok row and mode=birth failure rows.
# A mode=reprint failure row (a later boot's reprint, or the launch row for the reprint unit) never does.
KWRB_DECIDING='select(.stage == "keyward_enroll_ok" or (.stage == "keyward_enroll" and .mode == "birth"))'

# _kwrb_args_ok <label> <server_id> <since_epoch>
# The only gate in front of the SQL: label is one of two words, server_id is digits, since is a
# 10-digit epoch. Nothing else ever reaches the query text.
# Canonical copy of plugins/soleur/test/test-helpers.sh's guard (the fixture-dir-operand-assert suite
# pins every tracked copy byte-identical). It guards kwrb_read's stdout file, a caller-supplied path.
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

_kwrb_args_ok() {
  case "${1-}" in prd|rehearsal) : ;; *) printf '::error::keyward readback: label must be prd or rehearsal (got %q)\n' "${1-}"; return 2 ;; esac
  [[ "${2-}" =~ ^[0-9]{1,12}$ ]] || { printf '::error::keyward readback: server_id must be 1-12 digits (got %q)\n' "${2-}"; return 2; }
  [[ "${3-}" =~ ^[1-9][0-9]{9}$ ]] || { printf '::error::keyward readback: since must be a 10-digit epoch (got %q)\n' "${3-}"; return 2; }
  return 0
}

kwrb_sql() {
  local stages
  case "$KWRB_KIND" in
    enroll) stages="'keyward_enroll_ok','keyward_enroll'" ;;
    reopen) stages="'luks_reopen_ok','luks_reopen_fallback'" ;;
    *) stages="'__none__'" ;;
  esac
  cat <<SQL
              SELECT dt,
                     toUnixTimestamp(dt)                  AS epoch,
                     JSONExtractString(raw,'stage')       AS stage,
                     JSONExtractString(raw,'label')       AS label,
                     JSONExtractString(raw,'server_id')   AS server_id,
                     JSONExtractString(raw,'host_key_fp') AS host_key_fp,
                     JSONExtractString(raw,'r_sha256')    AS r_sha256,
                     JSONExtractString(raw,'age_r_sha256') AS age_r_sha256,
                     JSONExtractString(raw,'kek_version') AS kek_version,
                     JSONExtractString(raw,'keyslots')    AS keyslots,
                     JSONExtractString(raw,'class')       AS class,
                     JSONExtractString(raw,'reason')      AS reason,
                     JSONExtractString(raw,'mode')        AS mode,
                     JSONExtractString(raw,'fallback_class') AS fallback_class,
                     JSONExtractString(raw,'fallback_reason') AS fallback_reason,
                     JSONExtractString(raw,'kw_rc')       AS kw_rc,
                     JSONExtractString(raw,'op')          AS op,
                     JSONExtractString(raw,'rc')          AS rc,
                     JSONExtractString(raw,'unlock_path') AS unlock_path,
                     JSONExtractString(raw,'unlock_ms')   AS unlock_ms
              FROM (SELECT dt, raw FROM remote(\$BS_TABLE)
                    UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)
              WHERE dt > fromUnixTimestamp($KWRB_SINCE)
                AND JSONExtractString(raw,'stage') IN ($stages)
                AND JSONExtractString(raw,'label') = '$KWRB_LABEL'
                AND JSONExtractString(raw,'server_id') = '$KWRB_SERVER'
              ORDER BY dt DESC LIMIT 20 FORMAT JSONEachRow
SQL
}

# kwrb_read <outfile> <errfile> — one read of kwrb_sql. The same table pin (betterstack-sources.sh's
# git-data table), credential scope (`--only-secrets` the query trio from prd_terraform, `env -u` the
# Doppler and R2 credentials the reader has no use for) and wall-clock cap as git_data_boot_read,
# whose header carries the reasoning. stdout and stderr stay in separate files.
kwrb_read() {
  local outfile="$1" errfile="$2" reader
  case "$outfile" in /*) : ;; *) return 78 ;; esac
  case "$errfile" in /*) : ;; *) return 78 ;; esac
  assert_fixture_dir "$outfile"
  reader="$(bs_absence_query_script)"
  BS_TABLE="$BS_GIT_DATA_TABLE" BS_TABLE_S3="$BS_GIT_DATA_TABLE_S3" \
    timeout -k 5 "$GIT_DATA_BOOT_READ_TIMEOUT_S" \
    doppler run -p soleur -c prd_terraform \
      --only-secrets BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD \
      --no-exit-on-missing-only-secrets \
      -- env -u DOPPLER_TOKEN -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY -u HCLOUD_TOKEN \
      bash "$reader" "$(kwrb_sql)" \
    >"$outfile" 2>"$errfile"
}

# _kwrb_rows <enroll|reopen> <label> <server_id> <since>
# One read. rc 0 = answered (KWRB_ROWS holds the rows that re-pass the field filter in jq, newest
# first), rc 2 = unreadable (KWRB_CLASS names why). Re-filtering in jq means a row the SQL should not
# have returned is dropped rather than trusted.
_kwrb_rows() {
  local scratch rc=0 out err
  KWRB_KIND="$1"; KWRB_LABEL="$2"; KWRB_SERVER="$3"; KWRB_SINCE="$4"; KWRB_ROWS=""; KWRB_CLASS="none"
  # lint-trap-ownership: ok sourced library — a trap here would REPLACE the caller's (ADR-129)
  scratch="$(mktemp -d -t kwrb.XXXXXXXX)" || { KWRB_CLASS=runner; return 2; }
  out="$scratch/rows"; err="$scratch/err"
  kwrb_read "$out" "$err" || rc=$?
  if ! git_data_boot_answered "$out" "$rc"; then
    KWRB_CLASS="$(bs_read_classify "$rc" "$out")"
    rm -rf "$scratch"
    return 2
  fi
  local want
  case "$KWRB_KIND" in enroll) want='["keyward_enroll_ok","keyward_enroll"]' ;; *) want='["luks_reopen_ok","luks_reopen_fallback"]' ;; esac
  KWRB_ROWS="$(jq -c --arg l "$KWRB_LABEL" --arg s "$KWRB_SERVER" --argjson t "$KWRB_SINCE" --argjson w "$want" \
    'select(type == "object" and .label == $l and .server_id == $s and (.stage as $st | $w | index($st)) != null
            and ((.epoch | tostring | tonumber? // 0) > $t))' \
    "$out" 2>/dev/null)" || KWRB_ROWS=""
  rm -rf "$scratch"
  return 0
}

# _kwrb_word <value> — a value from a row reduced to [a-z0-9_], at most 40 characters; `unknown` if empty.
_kwrb_word() { local w; w="$(printf '%s' "${1-}" | LC_ALL=C tr -cd 'a-z0-9_' | cut -c1-40)"; printf '%s' "${w:-unknown}"; }

# _kwrb_flags <row> — the class/reason/op/rc words of a failure row.
_kwrb_flags() {
  printf 'class=%s reason=%s op=%s rc=%s' "$(_kwrb_word "$(jq -r '.class' <<<"$1")")" "$(_kwrb_word "$(jq -r '.reason' <<<"$1")")" \
    "$(_kwrb_word "$(jq -r '.op' <<<"$1")")" "$(_kwrb_word "$(jq -r '.rc' <<<"$1")")"
}

# _kwrb_judge_enroll <label> — reads KWRB_ROWS. Prints the verdict line and the printout.
# rc 0 = the ack-recovery line was printed; 1 = a birth failure row decided; 3 = refused
# (disagreeing or malformed values); 4 = no deciding row yet. The newest KWRB_DECIDING row decides;
# a newer non-deciding failure row is warned (once per readback when nothing decides yet).
_kwrb_judge_enroll() {
  local label="$1" newest dec stage ok n r a fp kek slots first_epoch deadline
  newest="$(head -1 <<<"$KWRB_ROWS")"
  [[ -n "$newest" ]] || return 4
  dec="$(jq -c "$KWRB_DECIDING" <<<"$KWRB_ROWS")"
  ok="$(jq -c 'select(.stage == "keyward_enroll_ok")' <<<"$KWRB_ROWS")"
  if [[ "$(jq -r '.stage' <<<"$newest")" == "keyward_enroll" && "$(jq -r '.mode' <<<"$newest")" != "birth" ]]; then
    if [[ -n "$ok" ]]; then
      printf '::warning title=keyward reprint failed::%s (server_id=%s): a reprint fault on a later boot; the enrollment stands and its ok rows decide below.\n' "$(_kwrb_flags "$newest")" "$KWRB_SERVER"
    elif [[ -z "$dec" ]]; then
      if [[ "$KWRB_REPRINT_WARNED" != 1 ]]; then
        KWRB_REPRINT_WARNED=1
        printf '::warning title=keyward reprint failed::%s (server_id=%s): reprint fault on an enrolled host (or launch fault at birth): not a birth verdict; no replace.\n' "$(_kwrb_flags "$newest")" "$KWRB_SERVER"
      fi
      return 4
    fi
  fi
  newest="$(head -1 <<<"$dec")"
  [[ -n "$newest" ]] || return 4
  stage="$(jq -r '.stage' <<<"$newest")"
  if [[ "$stage" == "keyward_enroll" ]]; then
    printf '::error title=keyward enroll failed::%s (server_id=%s). No ack-recovery line is printed from a failure row. Repair is a window plus a replace (ADR-341, runbook git-data-luks-cutover-5274.md).\n' "$(_kwrb_flags "$newest")" "$KWRB_SERVER"
    return 1
  fi
  n="$(jq -s '[.[] | [.r_sha256, .age_r_sha256]] | unique | length' <<<"$ok")"
  if [[ "$n" != "1" ]]; then
    printf '::error title=keyward readback refused::%s keyward_enroll_ok rows from server_id=%s disagree on r_sha256/age_r_sha256; no ack-recovery line is printed. Treat it as a security incident (README, ack-recovery refused).\n' "$(jq -s 'length' <<<"$ok")" "$KWRB_SERVER"
    return 3
  fi
  r="$(head -1 <<<"$ok" | jq -r '.r_sha256')"; a="$(head -1 <<<"$ok" | jq -r '.age_r_sha256')"
  fp="$(head -1 <<<"$ok" | jq -r '.host_key_fp')"
  if ! [[ "$r" =~ ^[0-9a-f]{64}$ && "$a" =~ ^[0-9a-f]{64}$ && "$fp" =~ ^[0-9a-f]{16}$ ]]; then
    printf '::error title=keyward readback refused::the keyward_enroll_ok row from server_id=%s fails the r_sha256/age_r_sha256/host_key_fp shape (64/64/16 lowercase hex); no ack-recovery line is printed.\n' "$KWRB_SERVER"
    return 3
  fi
  kek="$(head -1 <<<"$ok" | jq -r '.kek_version')"; [[ "$kek" =~ ^[0-9]{1,6}$ ]] || kek=unknown
  slots="$(head -1 <<<"$ok" | jq -r '.keyslots')"; [[ "$slots" =~ ^[0-9]{1,3}$ ]] || slots=unknown
  first_epoch="$(jq -s 'map(.epoch | tostring | tonumber? // empty) | min // empty' <<<"$ok")"
  if [[ "$first_epoch" =~ ^[0-9]+$ ]]; then
    deadline="$(date -u -d "@$((first_epoch + 86400))" +'%Y-%m-%d %H:%M UTC')"
  else
    deadline="24 h after the enroll"
  fi
  printf 'keyward readback: keyward_enroll_ok from server_id=%s (label=%s)\n' "$KWRB_SERVER" "$label"
  printf '  host_key_fp=%s kek_version=%s keyslots=%s\n' "$fp" "$kek" "$slots"
  if [[ "$slots" =~ ^[0-9]+$ ]] && (( 10#$slots >= 16 )); then
    printf '::warning title=keyward keyslots::keyslots=%s (>= 16): around 29 a correct R cannot open inside OpenGrace; plan a slice-C retire.\n' "$slots"
  fi
  printf '  ack deadline: %s (keyward /health degrades for every label after 24 h unacked)\n' "$deadline"
  # lint-infra-ignore: operator-typed custody act (ADR-341, binding brief) — printed, never run by CI
  printf '  pass show keyward/age-identity | bun apps/keyward/bin/keyward-admin.ts ack-recovery --label %s --expect-r-sha256 %s --expect-age-r-sha256 %s\n' "$label" "$r" "$a"
  {
    printf '### keyward enroll readback (%s, server_id %s)\n\n' "$label" "$KWRB_SERVER"
    printf 'host_key_fp `%s`, kek_version `%s`, keyslots `%s`. Ack deadline: %s.\n\n' "$fp" "$kek" "$slots" "$deadline"
    printf '```\npass show keyward/age-identity | bun apps/keyward/bin/keyward-admin.ts ack-recovery --label %s --expect-r-sha256 %s --expect-age-r-sha256 %s\n```\n' "$label" "$r" "$a"
  } >> "${GITHUB_STEP_SUMMARY:-/dev/null}" 2>/dev/null || :
  return 0
}

# keyward_enroll_readback <label> <server_id> <since_epoch> [max_polls] [interval_s]
keyward_enroll_readback() {
  local label="${1-}" server="${2-}" since="${3-}" max="${4:-20}" interval="${5:-30}" i rc v deadline start reads=0
  _kwrb_args_ok "$label" "$server" "$since" || return 2
  [[ "$max" =~ ^[1-9][0-9]{0,2}$ && "$interval" =~ ^(0|[1-9][0-9]{0,2})$ ]] || { echo "::error::keyward readback: bad poll budget"; return 2; }
  KWRB_REPRINT_WARNED=0; start=$SECONDS
  deadline=$(( SECONDS + max * interval ))
  for (( i = 1; i <= max; i++ )); do
    reads=$i
    rc=0; _kwrb_rows enroll "$label" "$server" "$since" || rc=$?
    if (( rc == 0 )); then
      v=0; _kwrb_judge_enroll "$label" || v=$?
      case "$v" in
        0|1|3) return 0 ;;
        *) printf 'readback %d/%d: answered, no keyward enroll row from server_id=%s yet\n' "$i" "$max" "$server" ;;
      esac
    else
      printf 'readback %d/%d: read FAILED class=%s\n' "$i" "$max" "$KWRB_CLASS"
    fi
    # No read starts past the deadline, so a slow read path cannot stretch the poll.
    if (( i < max )) && [[ "$interval" != "0" ]]; then
      (( SECONDS + interval < deadline )) || break
      sleep "$interval"
    fi
  done
  printf '::warning title=keyward enroll readback::no keyward enroll row from server_id=%s (label=%s) within %d reads over %d s (last class=%s). The replace stands. Re-run the readback alone (it reboots nothing): gh workflow run git-data-host-reboot.yml --ref main -f mode=readback -f label=%s -f server_id=%s -f since_epoch=%s\n' \
    "$server" "$label" "$reads" "$(( SECONDS - start ))" "$KWRB_CLASS" "$label" "$server" "$since"
  return 0
}

# keyward_enroll_row_present <label> <server_id> [since] — a KWRB_DECIDING enroll row (ok, or a
# mode=birth failure) for that server after <since> (default: the whole archive). A reprint row is
# not one (C4): it does not prove the birth enroll finished.
keyward_enroll_row_present() {
  local rc=0 since="${3:-1000000000}" dec
  _kwrb_args_ok "${1-}" "${2-}" "$since" || return 2
  _kwrb_rows enroll "$1" "$2" "$since" || rc=$?
  (( rc == 0 )) || return 2
  dec="$(jq -c "$KWRB_DECIDING" <<<"$KWRB_ROWS" 2>/dev/null)" || return 2
  [[ -n "$dec" ]] && return 0
  return 1
}

# keyward_reopen_verify <label> <server_id> <since_epoch> <verify|any> [max_polls] [interval_s]
# The newest reopen row from that server after <since> decides. Green needs a well-formed row
# (stage, unlock_path non-empty); in `verify` mode also unlock_path=keyward; in `any` mode a
# luks_reopen_ok row (a newest luks_reopen_fallback is red: it is sent before the mount).
keyward_reopen_verify() {
  local label="${1-}" server="${2-}" since="${3-}" mode="${4-}" max="${5:-20}" interval="${6:-30}" i rc newest up rs ms st cl fc fr kr ex final=unread
  _kwrb_args_ok "$label" "$server" "$since" || return 2
  case "$mode" in verify|any) : ;; *) echo "::error::keyward_reopen_verify: mode must be verify or any"; return 2 ;; esac
  [[ "$max" =~ ^[1-9][0-9]{0,2}$ && "$interval" =~ ^(0|[1-9][0-9]{0,2})$ ]] || { echo "::error::keyward_reopen_verify: bad poll budget"; return 2; }
  for (( i = 1; i <= max; i++ )); do
    rc=0; _kwrb_rows reopen "$label" "$server" "$since" || rc=$?
    if (( rc == 0 )); then
      final=answered
      newest="$(head -1 <<<"$KWRB_ROWS")"
      if [[ -n "$newest" ]]; then
        st="$(jq -r '.stage' <<<"$newest")"
        up="$(jq -r '.unlock_path // ""' <<<"$newest")"; rs="$(jq -r '.reason // ""' <<<"$newest")"; ms="$(jq -r '.unlock_ms // ""' <<<"$newest")"
        cl="$(jq -r '.class // ""' <<<"$newest")"; fc="$(jq -r '.fallback_class // ""' <<<"$newest")"
        fr="$(jq -r '.fallback_reason // ""' <<<"$newest")"; kr="$(jq -r '.kw_rc // ""' <<<"$newest")"
        if ! [[ "$up" =~ ^[a-z_]{1,24}$ && "$rs" =~ ^[a-z0-9_]{0,40}$ && "$ms" =~ ^[0-9]{0,7}$ && "$cl" =~ ^[a-z_]{0,24}$
                && "$fc" =~ ^[a-z_]{0,24}$ && "$fr" =~ ^[a-z0-9_]{0,40}$ && "$kr" =~ ^([0-9]{1,3}|none)?$ ]]; then
          printf '::error title=keyward reopen::the %s row from server_id=%s has a malformed body; not a verdict.\n' "$(_kwrb_word "$st")" "$server"
          return 1
        fi
        ex="${cl:+ class=$cl}"
        [[ "$st" != "luks_reopen_fallback" ]] || ex+=" fallback_class=${fc:-unknown} fallback_reason=${fr:-unknown} kw_rc=${kr:-none}"
        printf 'stage=%s unlock_path=%s reason=%s unlock_ms=%s%s\n' "$st" "$up" "${rs:-none}" "${ms:-unknown}" "$ex"
        if [[ "$mode" == "verify" && "$up" != "keyward" ]]; then
          printf '::error title=keyward reopen::the reboot reopened through unlock_path=%s (reason=%s%s), not keyward. The volume is open; the keyward path is not proven.\n' "$up" "${rs:-none}" "$ex"
          return 1
        fi
        if [[ "$st" == "luks_reopen_fallback" ]]; then
          printf '::error title=keyward reopen::the newest reopen row is luks_reopen_fallback (unlock_path=%s%s): sent before the mount; a later luks_reopen fatal means it did not mount.\n' "$up" "$ex"
          return 1
        fi
        return 0
      fi
      printf 'reopen %d/%d: answered, no reopen row from server_id=%s yet\n' "$i" "$max" "$server"
    else
      final=unread
      printf 'reopen %d/%d: read FAILED class=%s\n' "$i" "$max" "$KWRB_CLASS"
    fi
    if (( i < max )) && [[ "$interval" != "0" ]]; then sleep "$interval"; fi
  done
  if [[ "$final" == "answered" && "$mode" == "any" ]]; then
    printf '::error title=keyward reopen::no reopen since %s: the host has not rebooted since then (server_id=%s).\n' "$since" "$server"
    return 1
  elif [[ "$final" == "answered" ]]; then
    printf '::error title=keyward reopen::no luks_reopen_ok/luks_reopen_fallback row from server_id=%s within %d reads after the reboot. If the host did not come back, the host-down monitors page; the remedy is the replace route.\n' "$server" "$max"
    return 1
  fi
  printf '::error title=keyward reopen::the final read failed (class=%s); the reopen is UNMEASURED, not failed.\n' "$KWRB_CLASS"
  return 2
}

# keyward_git_data_server_id — the live soleur-git-data id from Hetzner, read-only. Prints nothing
# and returns 1 unless exactly one server of that name exists.
keyward_git_data_server_id() {
  local body code id
  # shellcheck source=scripts/lib/bearer-curl.sh
  . "$_kwrb_dir/bearer-curl.sh" || return 1
  # lint-trap-ownership: ok sourced library (a trap would REPLACE the caller's, ADR-129); the one rm -f below runs on every path (curl and jq failures are absorbed, no return in between)
  body="$(mktemp)" || return 1
  code="$(bc_curl keyward-readback 'Authorization:Bearer :HCLOUD_TOKEN' -- -sS --proto =https --max-redirs 0 --max-time 20 \
            -o "$body" -w '%{http_code}' 'https://api.hetzner.cloud/v1/servers?name=soleur-git-data' 2>/dev/null)" || code=000
  if [[ "$code" == "200" ]]; then
    id="$(jq -r 'if (.servers | type) == "array" and (.servers | length) == 1 and .servers[0].name == "soleur-git-data" then (.servers[0].id | tostring) else empty end' "$body" 2>/dev/null)" || id=""
  fi
  rm -f "$body"
  [[ "${id:-}" =~ ^[0-9]{1,12}$ ]] || return 1
  printf '%s' "$id"
}

# keyward_enroll_readback_step <label> <since_epoch> — the apply workflow's readback step. Never fails.
keyward_enroll_readback_step() {
  local label="${1-}" since="${2-}" id
  if ! id="$(keyward_git_data_server_id)"; then
    printf '::warning title=keyward enroll readback::could not resolve the soleur-git-data server id from Hetzner; the readback did not run. The replace stands. Re-run it: gh workflow run git-data-host-reboot.yml --ref main -f mode=readback -f label=%s\n' "$(_kwrb_word "$label")"
    return 0
  fi
  keyward_enroll_readback "$label" "$id" "$since" || :
  return 0
}
