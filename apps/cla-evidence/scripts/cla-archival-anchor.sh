#!/usr/bin/env bash
# apps/cla-evidence/scripts/cla-archival-anchor.sh
# Sibling cumulative SHA-512 archival hash-chain builder, offline verifier, and
# future NIST FIPS 204/205 RFC 3161 re-timestamping CLI for CLA evidence archives (#13779).
#
# AP-025: Statement 1 (before set -euo pipefail) unconditionally refuses xtrace and BASH_XTRACEFD.
# shellcheck disable=SC2317
case "$-" in
  *x*) builtin printf '[FATAL] refusing to run under xtrace\n' >&2; exit 78; : "${!:?refusal bypassed}" ;;
esac
if [[ -n "${BASH_XTRACEFD+x}" ]]; then
  builtin printf '[FATAL] refusing to run with BASH_XTRACEFD set\n' >&2
  exit 78
  # shellcheck disable=SC2317
  : "${!:?refusal bypassed}"
fi

set -euo pipefail
umask 077

readonly YM_RE='^[0-9]{4}-(0[1-9]|1[0-2])$'

_CLEANUP_PATH=""
# shellcheck disable=SC2329  # invoked via EXIT trap below
on_exit() {
  if [[ -n "${_CLEANUP_PATH:-}" ]]; then
    rm -rf -- "$_CLEANUP_PATH" 2>/dev/null || true
  fi
}
trap on_exit EXIT

die() {
  local rc="$1"
  shift
  printf 'cla-archival-anchor: ERROR: %s\n' "$*" >&2
  exit "$rc"
}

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

usage() {
  cat <<'EOF'
Usage:
  cla-archival-anchor.sh build --yyyy-mm YYYY-MM --manifest PATH --tsr PATH --timestamps-dir DIR --out PATH
  cla-archival-anchor.sh verify-chain --timestamps-dir DIR --freetsa-ca PEM --freetsa-tsa CRT [--pq-ca PEM --pq-tsa CRT]
  cla-archival-anchor.sh re-timestamp-pq --anchor PATH --tsa-url HTTPS_URL --ca-file PEM --tsa-cert CRT --out-tsr PATH
EOF
}

# Reject symlink at target path (after stripping trailing slashes) or any ancestor component.
reject_symlink_path() {
  local p="$1"
  local label="$2"
  while [[ "$p" != "/" && "$p" == */ ]]; do
    p="${p%/}"
  done
  local cur="$p" parent=""
  while [[ -n "$cur" && "$cur" != "/" && "$cur" != "." ]]; do
    if [[ -L "$cur" ]]; then
      die 1 "refusing symlink for ${label}: ${cur}"
    fi
    parent="${cur%/*}"
    if [[ "$parent" == "$cur" ]]; then
      parent="."
    elif [[ -z "$parent" ]]; then
      parent="/"
    fi
    [[ "$parent" != "$cur" ]] || break
    cur="$parent"
  done
}

sha256_file() {
  local f="$1"
  local digest
  digest="$(openssl dgst -sha256 -r < "$f" | awk '{print $1}')"
  if ! [[ "$digest" =~ ^[0-9a-f]{64}$ ]]; then
    die 1 "failed to compute sha256 for $f"
  fi
  printf '%s' "$digest"
}

sha512_file() {
  local f="$1"
  local digest
  digest="$(openssl dgst -sha512 -r < "$f" | awk '{print $1}')"
  if ! [[ "$digest" =~ ^[0-9a-f]{128}$ ]]; then
    die 1 "failed to compute sha512 for $f"
  fi
  printf '%s' "$digest"
}

compute_chain_sha512() {
  local anchor_ym="$1"
  local m256="$2"
  local m512="$3"
  local t256="$4"
  local t512="$5"
  local prev_ym_tok="$6"
  local prev_c512="$7"
  local digest
  digest="$(printf 'cla-archival-anchor/v1\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n' \
    "$anchor_ym" "$m256" "$m512" "$t256" "$t512" "$prev_ym_tok" "$prev_c512" \
    | openssl dgst -sha512 -r | awk '{print $1}')"
  if ! [[ "$digest" =~ ^[0-9a-f]{128}$ ]]; then
    die 1 "failed to compute chain_sha512"
  fi
  printf '%s' "$digest"
}

# Verify manifest.jsonl line 1 binds manifest_yyyy_mm == expected_ym (prevents cross-month replay).
validate_manifest_header() {
  local mf="$1"
  local expected_ym="$2"
  local header_line=""
  IFS= read -r header_line < "$mf" || [[ -n "$header_line" ]] || die 1 "manifest unreadable or empty: $mf"
  if ! jq -e -n --stream '
    [inputs | select(length == 2) | .[0]] | (length > 0) and all(.[]; length == 1) and (length == (unique | length))
  ' <<<"$header_line" >/dev/null 2>&1; then
    die 1 "manifest header JSON malformed or contains duplicate keys: $mf"
  fi
  if ! jq -e -s --arg ym "$expected_ym" '
    length == 1 and (.[0] | type == "object" and .schema_version == "1.0" and .manifest_yyyy_mm == $ym)
  ' <<<"$header_line" >/dev/null 2>&1; then
    die 1 "manifest header manifest_yyyy_mm mismatch (expected ${expected_ym}): $mf"
  fi
}

# Validate closed 9-key schema of a chain-anchor.json file (rejecting duplicate JSON keys).
# Exits 3 if valid duplicate-free JSON object has schema_version != "1.0"; exits 1 on any other violation.
validate_anchor_json() {
  local f="$1"
  local expected_ym="${2:-}"
  reject_symlink_path "$f" "anchor"
  if [[ ! -f "$f" || ! -r "$f" ]]; then
    die 1 "anchor file missing or unreadable: $f"
  fi

  # Reject duplicate JSON keys (blocks jq last-key-wins PII smuggling) before reading any fields.
  if ! jq -e -n --stream '
    [inputs | select(length == 2) | .[0]] | (length > 0) and (length == (unique | length))
  ' < "$f" >/dev/null 2>&1; then
    die 1 "anchor JSON malformed or contains duplicate keys: $f"
  fi

  local sv_check=""
  sv_check="$(jq -r -s 'if length == 1 and (.[0] | type == "object") and (.[0] | has("schema_version")) then (.[0].schema_version | tostring) else "__INVALID__" end' "$f" 2>/dev/null || printf '__INVALID__')"
  if [[ "$sv_check" == "__INVALID__" ]]; then
    die 1 "malformed anchor JSON (not a single object with schema_version): $f"
  fi
  if [[ "$sv_check" != "1.0" ]]; then
    die 3 "unsupported anchor schema_version=${sv_check} (expected 1.0): $f"
  fi

  # Pin flat exact-9-key stream cardinality as well as closed schema values.
  if ! jq -e -n --stream '
    [inputs | select(length == 2) | .[0]] | (length == 9) and all(.[]; length == 1) and (length == (unique | length))
  ' < "$f" >/dev/null 2>&1; then
    die 1 "anchor JSON failed flat 9-key uniqueness check: $f"
  fi

  if ! jq -e -s --arg exp_ym "$expected_ym" '
    length == 1 and (.[0] |
      type == "object"
      and ((keys | sort) == [
        "anchor_yyyy_mm",
        "chain_sha512",
        "manifest_sha256",
        "manifest_sha512",
        "prev_chain_sha512",
        "prev_yyyy_mm",
        "schema_version",
        "tsr_sha256",
        "tsr_sha512"
      ])
      and .schema_version == "1.0"
      and (.anchor_yyyy_mm | type == "string" and test("^[0-9]{4}-(0[1-9]|1[0-2])$"))
      and (if $exp_ym != "" then .anchor_yyyy_mm == $exp_ym else true end)
      and (.manifest_sha256 | type == "string" and test("^[0-9a-f]{64}$"))
      and (.manifest_sha512 | type == "string" and test("^[0-9a-f]{128}$"))
      and (.tsr_sha256 | type == "string" and test("^[0-9a-f]{64}$"))
      and (.tsr_sha512 | type == "string" and test("^[0-9a-f]{128}$"))
      and (.chain_sha512 | type == "string" and test("^[0-9a-f]{128}$"))
      and (
        if .prev_yyyy_mm == null then
          .prev_chain_sha512 == "GENESIS"
        else
          (.prev_yyyy_mm | type == "string" and test("^[0-9]{4}-(0[1-9]|1[0-2])$"))
          and (.prev_yyyy_mm < .anchor_yyyy_mm)
          and (.prev_chain_sha512 | type == "string" and test("^[0-9a-f]{128}$"))
        end
      )
    )
  ' "$f" >/dev/null 2>&1; then
    die 1 "anchor JSON failed closed-9-key schema validation: $f"
  fi
}

reject_symlinks_under() {
  local dir="$1"
  local found
  found="$(find -P "$dir" -type l 2>/dev/null || true)"
  if [[ -n "$found" ]]; then
    die 1 "refusing symlink(s) under ${dir}: ${found}"
  fi
}

verify_tsr_data() {
  local tsr_f="$1"
  local data_f="$2"
  local ca_f="$3"
  local tsa_f="$4"
  local label="$5"
  local vout=""
  local vrc=0
  vout="$(openssl ts -verify -in "$tsr_f" -data "$data_f" -CAfile "$ca_f" -untrusted "$tsa_f" 2>&1)" || vrc=$?
  if [[ "$vrc" -ne 0 ]] || ! grep -qE '^Verification: OK$' <<<"$vout"; then
    die 1 "${label}: openssl ts -verify failed (rc=${vrc}): ${vout}"
  fi
}

# Scope Hash Algorithm verification strictly to the TST info..Message data section (BSD-portable ERE).
verify_pq_tsr_sha512_alg() {
  local tsr_f="$1"
  local label="$2"
  local rtxt=""
  local rrc=0
  rtxt="$(openssl ts -reply -in "$tsr_f" -text 2>&1)" || rrc=$?
  if [[ "$rrc" -ne 0 ]]; then
    die 1 "${label}: openssl ts -reply -text failed (rc=${rrc})"
  fi
  local tst_block alg_lines alg_count
  tst_block="$(awk '/^TST info:$/{f=1;next} /^Message data:$/{f=0} f' <<<"$rtxt")"
  alg_lines="$(grep -iE '^[[:space:]]*Hash Algorithm:' <<<"$tst_block" || true)"
  alg_count="$(printf '%s\n' "$alg_lines" | grep -c . || true)"
  if [[ "$alg_count" -ne 1 ]] || ! grep -qiE '^[[:space:]]*Hash Algorithm:[[:space:]]*(sha512|sha3-512)([^A-Za-z0-9_-]|$)' <<<"$alg_lines"; then
    die 1 "${label}: PQ .tsr TST info Hash Algorithm is not uniquely sha512/sha3-512 (downgrade refused)"
  fi
}

cmd_build() {
  local ym="" manifest="" tsr="" ts_dir="" out_path=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --yyyy-mm) [[ $# -ge 2 && -z "$ym" ]] || die 64 "missing or duplicate value for $1"; ym="$2"; shift 2 ;;
      --manifest) [[ $# -ge 2 && -z "$manifest" ]] || die 64 "missing or duplicate value for $1"; manifest="$2"; shift 2 ;;
      --tsr) [[ $# -ge 2 && -z "$tsr" ]] || die 64 "missing or duplicate value for $1"; tsr="$2"; shift 2 ;;
      --timestamps-dir) [[ $# -ge 2 && -z "$ts_dir" ]] || die 64 "missing or duplicate value for $1"; ts_dir="$2"; shift 2 ;;
      --out) [[ $# -ge 2 && -z "$out_path" ]] || die 64 "missing or duplicate value for $1"; out_path="$2"; shift 2 ;;
      *) die 64 "unknown option for build: $1" ;;
    esac
  done

  [[ -n "$ym" && -n "$manifest" && -n "$tsr" && -n "$ts_dir" && -n "$out_path" ]] || die 64 "build requires --yyyy-mm, --manifest, --tsr, --timestamps-dir, --out"
  [[ "$ym" =~ $YM_RE ]] || die 1 "invalid --yyyy-mm: ${ym}"

  reject_symlink_path "$manifest" "manifest"
  reject_symlink_path "$tsr" "tsr"
  reject_symlink_path "$ts_dir" "timestamps-dir"
  reject_symlink_path "$out_path" "out"

  [[ -f "$manifest" && -s "$manifest" ]] || die 1 "manifest missing or empty: ${manifest}"
  [[ -f "$tsr" && -s "$tsr" ]] || die 1 "tsr missing or empty: ${tsr}"
  [[ -d "$ts_dir" ]] || die 1 "timestamps-dir missing: ${ts_dir}"
  reject_symlinks_under "$ts_dir"
  validate_manifest_header "$manifest" "$ym"

  if [[ -e "${ts_dir}/${ym}/chain-anchor.pq.tsr" ]]; then
    die 1 "refusing to rebuild ${ym}: ${ts_dir}/${ym}/chain-anchor.pq.tsr already exists"
  fi

  local prev_ym=""
  local entry name
  local -a anchored_months=()
  for entry in "${ts_dir}"/*; do
    [[ -d "$entry" ]] || continue
    name="$(basename "$entry")"
    [[ "$name" =~ $YM_RE ]] || continue
    if [[ -f "${entry}/chain-anchor.json" ]]; then
      anchored_months+=("$name")
    fi
  done

  local ym_num=$((10#${ym//-/}))
  if [[ "${#anchored_months[@]}" -gt 0 ]]; then
    local sorted_months m m_num
    sorted_months="$(printf '%s\n' "${anchored_months[@]}" | LC_ALL=C sort)"
    while IFS= read -r m; do
      [[ -n "$m" ]] || continue
      m_num=$((10#${m//-/}))
      if [[ "$m_num" -gt "$ym_num" ]]; then
        die 1 "refusing prior-month overwrite for ${ym}: later anchored month ${m} already exists"
      fi
      if [[ "$m_num" -lt "$ym_num" ]]; then
        prev_ym="$m"
      fi
    done <<<"$sorted_months"
  fi

  local prev_ym_tok="null"
  local prev_c512="GENESIS"
  if [[ -n "$prev_ym" ]]; then
    local prev_anchor="${ts_dir}/${prev_ym}/chain-anchor.json"
    validate_anchor_json "$prev_anchor" "$prev_ym"
    prev_ym_tok="$prev_ym"
    prev_c512="$(jq -r '.chain_sha512' "$prev_anchor")"
  fi

  local m256 m512 t256 t512 c512
  m256="$(sha256_file "$manifest")"
  m512="$(sha512_file "$manifest")"
  t256="$(sha256_file "$tsr")"
  t512="$(sha512_file "$tsr")"
  c512="$(compute_chain_sha512 "$ym" "$m256" "$m512" "$t256" "$t512" "$prev_ym_tok" "$prev_c512")"

  local out_dir
  out_dir="$(dirname "$out_path")"
  mkdir -p "$out_dir"
  out_dir="$(cd "$out_dir" && pwd -P)"
  assert_fixture_dir "$out_dir"
  out_path="${out_dir}/$(basename "$out_path")"
  assert_fixture_dir "$out_path"
  local tmp_out
  tmp_out="$(mktemp "${out_dir}/.chain-anchor.XXXXXX")"
  assert_fixture_dir "$tmp_out"
  _CLEANUP_PATH="$tmp_out"

  jq -n -S \
    --arg schema_version "1.0" \
    --arg anchor_yyyy_mm "$ym" \
    --arg manifest_sha256 "$m256" \
    --arg manifest_sha512 "$m512" \
    --arg tsr_sha256 "$t256" \
    --arg tsr_sha512 "$t512" \
    --arg prev_ym_tok "$prev_ym_tok" \
    --arg prev_chain_sha512 "$prev_c512" \
    --arg chain_sha512 "$c512" \
    '{
      anchor_yyyy_mm: $anchor_yyyy_mm,
      chain_sha512: $chain_sha512,
      manifest_sha256: $manifest_sha256,
      manifest_sha512: $manifest_sha512,
      prev_chain_sha512: $prev_chain_sha512,
      prev_yyyy_mm: (if $prev_ym_tok == "null" then null else $prev_ym_tok end),
      schema_version: $schema_version,
      tsr_sha256: $tsr_sha256,
      tsr_sha512: $tsr_sha512
    }' > "$tmp_out"

  validate_anchor_json "$tmp_out" "$ym"
  mv "$tmp_out" "$out_path"
  _CLEANUP_PATH=""
  printf 'OK: built chain-anchor for %s (prev=%s chain_sha512=%s)\n' "$ym" "$prev_ym_tok" "$c512"
}

cmd_verify_chain() {
  local ts_dir="" freetsa_ca="" freetsa_tsa="" pq_ca="" pq_tsa=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --timestamps-dir) [[ $# -ge 2 && -z "$ts_dir" ]] || die 64 "missing or duplicate value for $1"; ts_dir="$2"; shift 2 ;;
      --freetsa-ca) [[ $# -ge 2 && -z "$freetsa_ca" ]] || die 64 "missing or duplicate value for $1"; freetsa_ca="$2"; shift 2 ;;
      --freetsa-tsa) [[ $# -ge 2 && -z "$freetsa_tsa" ]] || die 64 "missing or duplicate value for $1"; freetsa_tsa="$2"; shift 2 ;;
      --pq-ca) [[ $# -ge 2 && -z "$pq_ca" ]] || die 64 "missing or duplicate value for $1"; pq_ca="$2"; shift 2 ;;
      --pq-tsa) [[ $# -ge 2 && -z "$pq_tsa" ]] || die 64 "missing or duplicate value for $1"; pq_tsa="$2"; shift 2 ;;
      *) die 64 "unknown option for verify-chain: $1" ;;
    esac
  done

  [[ -n "$ts_dir" && -n "$freetsa_ca" && -n "$freetsa_tsa" ]] || die 64 "verify-chain requires --timestamps-dir, --freetsa-ca, --freetsa-tsa"
  if [[ -n "$pq_ca" || -n "$pq_tsa" ]]; then
    [[ -n "$pq_ca" && -n "$pq_tsa" ]] || die 64 "verify-chain requires both --pq-ca and --pq-tsa together"
    reject_symlink_path "$pq_ca" "pq-ca"
    reject_symlink_path "$pq_tsa" "pq-tsa"
    [[ -f "$pq_ca" && -f "$pq_tsa" ]] || die 1 "PQ cert bundle missing"
  fi
  reject_symlink_path "$ts_dir" "timestamps-dir"
  reject_symlink_path "$freetsa_ca" "freetsa-ca"
  reject_symlink_path "$freetsa_tsa" "freetsa-tsa"
  [[ -d "$ts_dir" ]] || die 1 "timestamps-dir missing: ${ts_dir}"
  [[ -f "$freetsa_ca" && -f "$freetsa_tsa" ]] || die 1 "FreeTSA cert bundle missing"
  reject_symlinks_under "$ts_dir"

  local entry name
  local -a ym_dirs=()
  for entry in "${ts_dir}"/*; do
    [[ -d "$entry" ]] || continue
    name="$(basename "$entry")"
    [[ "$name" =~ $YM_RE ]] || continue
    ym_dirs+=("$name")
  done

  if [[ "${#ym_dirs[@]}" -eq 0 ]]; then
    die 1 "no YYYY-MM directories found under ${ts_dir}"
  fi

  local sorted_ym
  sorted_ym="$(printf '%s\n' "${ym_dirs[@]}" | LC_ALL=C sort)"

  local genesis_seen=0
  local anchored_count=0
  local pre_genesis_count=0
  local pq_verified_count=0
  local expected_prev_ym=""
  local expected_prev_c512=""
  local ym
  while IFS= read -r ym; do
    [[ -n "$ym" ]] || continue
    local mdir="${ts_dir}/${ym}"
    local mf="${mdir}/manifest.jsonl"
    local tsr="${mdir}/manifest.tsr"
    local anchor="${mdir}/chain-anchor.json"
    local pq_tsr="${mdir}/chain-anchor.pq.tsr"

    if [[ ! -f "$anchor" ]]; then
      if [[ "$genesis_seen" -eq 1 ]]; then
        die 1 "${ym}: post-genesis month missing chain-anchor.json"
      fi
      [[ -f "$mf" && -s "$mf" && -f "$tsr" && -s "$tsr" ]] || die 1 "${ym}: pre-genesis month missing paired non-empty manifest.jsonl/manifest.tsr"
      validate_manifest_header "$mf" "$ym"
      verify_tsr_data "$tsr" "$mf" "$freetsa_ca" "$freetsa_tsa" "${ym} (pre-genesis FreeTSA)"
      pre_genesis_count=$((pre_genesis_count + 1))
      continue
    fi

    [[ -f "$mf" && -s "$mf" && -f "$tsr" && -s "$tsr" ]] || die 1 "${ym}: missing manifest.jsonl or manifest.tsr beside chain-anchor.json"
    validate_manifest_header "$mf" "$ym"
    verify_tsr_data "$tsr" "$mf" "$freetsa_ca" "$freetsa_tsa" "${ym} (FreeTSA)"
    validate_anchor_json "$anchor" "$ym"

    local got_m256 got_m512 got_t256 got_t512 got_prev_ym got_prev_c512 got_c512
    IFS=$'\t' read -r got_m256 got_m512 got_t256 got_t512 got_prev_ym got_prev_c512 got_c512 \
      < <(jq -r '[.manifest_sha256, .manifest_sha512, .tsr_sha256, .tsr_sha512, (.prev_yyyy_mm // "null"), .prev_chain_sha512, .chain_sha512] | @tsv' "$anchor")

    local act_m256 act_m512 act_t256 act_t512 act_c512
    act_m256="$(sha256_file "$mf")"
    act_m512="$(sha512_file "$mf")"
    act_t256="$(sha256_file "$tsr")"
    act_t512="$(sha512_file "$tsr")"

    [[ "$got_m256" == "$act_m256" ]] || die 1 "${ym}: manifest_sha256 mismatch"
    [[ "$got_m512" == "$act_m512" ]] || die 1 "${ym}: manifest_sha512 mismatch"
    [[ "$got_t256" == "$act_t256" ]] || die 1 "${ym}: tsr_sha256 mismatch"
    [[ "$got_t512" == "$act_t512" ]] || die 1 "${ym}: tsr_sha512 mismatch"

    if [[ "$genesis_seen" -eq 0 ]]; then
      if [[ "$got_prev_ym" != "null" || "$got_prev_c512" != "GENESIS" ]]; then
        die 1 "${ym}: first anchored month must be GENESIS (got prev_yyyy_mm=${got_prev_ym})"
      fi
      genesis_seen=1
    else
      if [[ "$got_prev_ym" == "null" || "$got_prev_c512" == "GENESIS" ]]; then
        die 1 "${ym}: duplicate GENESIS anchor after ${expected_prev_ym}"
      fi
      if [[ "$got_prev_ym" != "$expected_prev_ym" ]]; then
        die 1 "${ym}: prev_yyyy_mm mismatch (expected ${expected_prev_ym}, got ${got_prev_ym})"
      fi
      if [[ "$got_prev_c512" != "$expected_prev_c512" ]]; then
        die 1 "${ym}: prev_chain_sha512 discontinuity against ${expected_prev_ym}"
      fi
    fi

    act_c512="$(compute_chain_sha512 "$ym" "$act_m256" "$act_m512" "$act_t256" "$act_t512" "$got_prev_ym" "$got_prev_c512")"
    [[ "$got_c512" == "$act_c512" ]] || die 1 "${ym}: chain_sha512 recomputation mismatch"

    if [[ -f "$pq_tsr" ]]; then
      [[ -n "$pq_ca" && -n "$pq_tsa" ]] || die 1 "${ym}: chain-anchor.pq.tsr present but --pq-ca/--pq-tsa missing"
      verify_tsr_data "$pq_tsr" "$anchor" "$pq_ca" "$pq_tsa" "${ym} (PQ .tsr)"
      verify_pq_tsr_sha512_alg "$pq_tsr" "${ym} (PQ .tsr)"
      pq_verified_count=$((pq_verified_count + 1))
    fi

    expected_prev_ym="$ym"
    expected_prev_c512="$act_c512"
    anchored_count=$((anchored_count + 1))
  done <<<"$sorted_ym"

  if [[ "$anchored_count" -eq 0 ]]; then
    die 1 "0 anchored months verified under ${ts_dir}"
  fi
  if [[ -n "$pq_ca" && "$pq_verified_count" -eq 0 ]]; then
    die 1 "0 chain-anchor.pq.tsr files verified despite --pq-ca/--pq-tsa (silent PQ strip refused)"
  fi

  printf 'OK: verified %d anchored month(s) (%d pre-genesis, %d pq-tsr)\n' \
    "$anchored_count" "$pre_genesis_count" "$pq_verified_count"
}

cmd_re_timestamp_pq() {
  local anchor="" tsa_url="" ca_file="" tsa_cert="" out_tsr=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --anchor) [[ $# -ge 2 && -z "$anchor" ]] || die 64 "missing or duplicate value for $1"; anchor="$2"; shift 2 ;;
      --tsa-url) [[ $# -ge 2 && -z "$tsa_url" ]] || die 64 "missing or duplicate value for $1"; tsa_url="$2"; shift 2 ;;
      --ca-file) [[ $# -ge 2 && -z "$ca_file" ]] || die 64 "missing or duplicate value for $1"; ca_file="$2"; shift 2 ;;
      --tsa-cert) [[ $# -ge 2 && -z "$tsa_cert" ]] || die 64 "missing or duplicate value for $1"; tsa_cert="$2"; shift 2 ;;
      --out-tsr) [[ $# -ge 2 && -z "$out_tsr" ]] || die 64 "missing or duplicate value for $1"; out_tsr="$2"; shift 2 ;;
      *) die 64 "unknown option for re-timestamp-pq: $1" ;;
    esac
  done

  [[ -n "$anchor" && -n "$tsa_url" && -n "$ca_file" && -n "$tsa_cert" && -n "$out_tsr" ]] \
    || die 64 "re-timestamp-pq requires --anchor, --tsa-url, --ca-file, --tsa-cert, --out-tsr"

  reject_symlink_path "$anchor" "anchor"
  reject_symlink_path "$ca_file" "ca-file"
  reject_symlink_path "$tsa_cert" "tsa-cert"
  reject_symlink_path "$out_tsr" "out-tsr"

  if [[ -e "$out_tsr" ]]; then
    die 1 "refusing to overwrite existing --out-tsr: ${out_tsr}"
  fi

  # DT-EU-CB: validate closed 9-key hash-only anchor schema + self-consistent chain_sha512
  # BEFORE hashing or contacting any network endpoint.
  validate_anchor_json "$anchor"
  local a_ym a_m256 a_m512 a_t256 a_t512 a_pym a_pc512 a_c512 expected_c512
  IFS=$'\t' read -r a_ym a_m256 a_m512 a_t256 a_t512 a_pym a_pc512 a_c512 \
    < <(jq -r '[.anchor_yyyy_mm, .manifest_sha256, .manifest_sha512, .tsr_sha256, .tsr_sha512, (.prev_yyyy_mm // "null"), .prev_chain_sha512, .chain_sha512] | @tsv' "$anchor")
  expected_c512="$(compute_chain_sha512 "$a_ym" "$a_m256" "$a_m512" "$a_t256" "$a_t512" "$a_pym" "$a_pc512")"
  [[ "$a_c512" == "$expected_c512" ]] || die 1 "anchor chain_sha512 is not self-consistent (refusing before network)"

  if ! [[ "$tsa_url" =~ ^https://[^[:space:]]+$ ]]; then
    die 1 "refusing non-https --tsa-url: ${tsa_url}"
  fi
  [[ -f "$ca_file" && -f "$tsa_cert" ]] || die 1 "CA or TSA cert file missing"

  local out_dir
  out_dir="$(dirname "$out_tsr")"
  mkdir -p "$out_dir"
  out_dir="$(cd "$out_dir" && pwd -P)"
  assert_fixture_dir "$out_dir"
  out_tsr="${out_dir}/$(basename "$out_tsr")"
  assert_fixture_dir "$out_tsr"
  local tmp_dir tmp_tsq tmp_tsr
  tmp_dir="$(mktemp -d "${out_dir}/.pq-tsr.XXXXXX")"
  assert_fixture_dir "$tmp_dir"
  _CLEANUP_PATH="$tmp_dir"
  tmp_tsq="${tmp_dir}/request.tsq"
  tmp_tsr="${tmp_dir}/response.tsr"

  # Fresh RFC 3161 random nonce (omit -no_nonce) binds the reply to this query under -queryfile verify.
  openssl ts -query -data "$anchor" -sha512 -cert -out "$tmp_tsq"

  local crc=0
  curl --disable --globoff --noproxy '*' --fail --silent --show-error \
    --proto '=https' --proto-redir '=https' --tlsv1.2 \
    --connect-timeout 10 --max-time 30 \
    -H 'Content-Type: application/timestamp-query' \
    --data-binary "@${tmp_tsq}" \
    -o "$tmp_tsr" \
    -- "$tsa_url" || crc=$?
  if [[ "$crc" -ne 0 || ! -s "$tmp_tsr" ]]; then
    die 1 "PQ TSA request failed (curl rc=${crc})"
  fi

  local vout=""
  local vrc=0
  vout="$(openssl ts -verify -in "$tmp_tsr" -queryfile "$tmp_tsq" -CAfile "$ca_file" -untrusted "$tsa_cert" 2>&1)" || vrc=$?
  if [[ "$vrc" -ne 0 ]] || ! grep -qE '^Verification: OK$' <<<"$vout"; then
    die 1 "PQ .tsr failed -queryfile verification (rc=${vrc}): ${vout}"
  fi
  verify_pq_tsr_sha512_alg "$tmp_tsr" "re-timestamp-pq"

  mv "$tmp_tsr" "$out_tsr"
  rm -rf -- "$tmp_dir"
  _CLEANUP_PATH=""
  printf 'OK: verified and wrote PQ .tsr to %s\n' "$out_tsr"
}

if [[ $# -lt 1 ]]; then
  usage >&2
  exit 64
fi

subcmd="$1"
shift
case "$subcmd" in
  build) cmd_build "$@" ;;
  verify-chain) cmd_verify_chain "$@" ;;
  re-timestamp-pq) cmd_re_timestamp_pq "$@" ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; die 64 "unknown subcommand: ${subcmd}" ;;
esac
