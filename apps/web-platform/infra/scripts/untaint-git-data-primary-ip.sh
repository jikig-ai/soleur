#!/usr/bin/env bash
# (#14198) Temporary guarded, idempotent pre-plan state recovery for
# hcloud_primary_ip.git_data_v4 tainted during Apply web-platform infra run 49387383838.
# Removed by #14200 once Apply web-platform infra converges green on main (CTO ruling T1).
set -euo pipefail
case "$-" in *x*) printf '::error::untaint-git-data-primary-ip: xtrace refused\n' >&2; exit 78 ;; esac

if [[ $# -ne 0 ]]; then
  printf '::error::untaint-git-data-primary-ip: unexpected arguments (expected none)\n' >&2
  exit 64
fi

umask 077
TMPDIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
if [[ "$TMPDIR" != /* || ! -d "$TMPDIR" ]]; then
  printf '::error::untaint-git-data-primary-ip: TMPDIR is not an existing absolute directory\n' >&2
  exit 1
fi
export TMPDIR

state_file=""
cleanup() {
  if [[ -n "${state_file:-}" && "${state_file}" == /* ]]; then
    rm -f -- "$state_file"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

state_file="$(mktemp -t untaint-git-data-primary-ip.XXXXXXXX)"
tf_timeout="${TF_CMD_TIMEOUT_S:-15}"
if [[ ! "$tf_timeout" =~ ^[1-9][0-9]*$ ]]; then
  printf '::error::untaint-git-data-primary-ip: invalid TF_CMD_TIMEOUT_S\n' >&2
  exit 1
fi

if ! timeout "$tf_timeout" terraform state pull > "$state_file"; then
  printf '::error::untaint-git-data-primary-ip: terraform state pull failed\n' >&2
  exit 1
fi
if [[ ! -s "$state_file" ]]; then
  printf '::error::untaint-git-data-primary-ip: terraform state pull returned empty output\n' >&2
  exit 1
fi

if ! verdict="$(jq -r '
  if (type != "object") or (.version != 4) or (has("resources") | not) or ((.resources | type) != "array") then
    "invalid_state"
  else
    [ .resources[] | select((type == "object") and .mode == "managed" and ((.module // "") == "") and .type == "hcloud_primary_ip" and .name == "git_data_v4") ] as $res
    | if ($res | any((.instances | type) != "array")) then
        "bad_instances_type"
      else
        [ $res[] | .instances[] ] as $insts
        | if ($insts | length) == 0 then
            "absent"
          elif ($insts | length) > 1 then
            "multi_instance"
          else
            $insts[0] as $i
            | if ($i | type) != "object" then
                "bad_instance_type"
              elif ($i | has("deposed")) and (($i.deposed // "") != "") then
                "deposed"
              elif ($i | has("index_key")) then
                "indexed"
              else
                (if ($i | has("status")) and ($i.status != null) then
                  (if ($i.status | type) == "string" then $i.status else "__invalid__" end)
                 else "" end) as $st
                | if $st == "" then
                    "clean"
                  elif $st == "tainted" then
                    ($i.attributes) as $a
                    | if ($a | type) != "object" then
                        "tainted_invalid_attrs"
                      elif ($a.name == "soleur-git-data-ipv4")
                        and ($a.type == "ipv4")
                        and ((($a.id | type) == "string") or (($a.id | type) == "number"))
                        and (($a.id | tostring) | test("\\A[1-9][0-9]*\\z"))
                        and (($a.ip_address | type) == "string")
                        and ($a.ip_address | test("\\A(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])(\\.(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])){3}\\z"))
                        and ($a.auto_delete == false)
                        and ($a.delete_protection == true)
                        and (($a.labels | type) == "object")
                        and ($a.labels["soleur-role"] == "git-data")
                      then
                        "tainted_valid\t\($a.id | tostring)\t\($a.ip_address)"
                      else
                        "tainted_invalid_attrs"
                      end
                  else
                    "bad_status"
                  end
              end
          end
      end
  end
' "$state_file" 2>/dev/null)"; then
  printf '::error::untaint-git-data-primary-ip: failed to parse state JSON\n' >&2
  exit 1
fi

case "$verdict" in
  absent|clean)
    printf 'untaint-git-data-primary-ip: state=%s action=noop\n' "$verdict"
    ;;
  tainted_valid$'\t'*)
    IFS=$'\t' read -r _ ip_id ip_addr <<< "$verdict"
    printf 'untaint-git-data-primary-ip: state=tainted_valid id=%s ip=%s action=untaint\n' "$ip_id" "$ip_addr"
    if timeout "$tf_timeout" terraform untaint -no-color hcloud_primary_ip.git_data_v4; then
      rc=0
    else
      rc=$?
    fi
    if [[ "$rc" -ne 0 ]]; then
      if [[ "${CI:-}" == "true" && -f errored.tfstate && ! -L errored.tfstate ]]; then
        rm -f -- errored.tfstate
      fi
      printf '::error::untaint-git-data-primary-ip: terraform untaint failed (exit %d)\n' "$rc" >&2
      exit 1
    fi
    printf 'untaint-git-data-primary-ip: state=tainted_valid id=%s ip=%s outcome=ok\n' "$ip_id" "$ip_addr"
    ;;
  *)
    printf '::error::untaint-git-data-primary-ip: refusing untaint (verdict=%s)\n' "$verdict" >&2
    exit 1
    ;;
esac
