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
untaint_attempted=0
cleanup() {
  if [[ -n "${state_file:-}" && "${state_file}" == /* ]]; then
    rm -f -- "$state_file"
  fi
  if [[ "$untaint_attempted" -eq 1 && "${CI:-}" == "true" && -f errored.tfstate && ! -L errored.tfstate ]]; then
    rm -f -- errored.tfstate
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

if timeout -k 5 "$tf_timeout" terraform state pull > "$state_file"; then
  pull_rc=0
else
  pull_rc=$?
fi
if [[ "$pull_rc" -ne 0 ]]; then
  printf '::error::untaint-git-data-primary-ip: terraform state pull failed (exit %d)\n' "$pull_rc" >&2
  exit 1
fi
if [[ ! -s "$state_file" ]]; then
  printf '::error::untaint-git-data-primary-ip: terraform state pull returned empty output\n' >&2
  exit 1
fi

if ! verdict="$(jq -rs '
  def is_root_ip:
    .mode == "managed"
    and ((has("module") | not) or (.module == null) or (.module == ""))
    and .type == "hcloud_primary_ip"
    and .name == "git_data_v4";

  def valid_unassigned_v4_attrs:
    (type == "object")
    and (.name == "soleur-git-data-ipv4")
    and (.type == "ipv4")
    and (((.id | type) == "string") or ((.id | type) == "number"))
    and ((.id | tostring) | test("\\A[1-9][0-9]*\\z"))
    and ((.ip_address | type) == "string")
    and (.ip_address | test("\\A(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])(\\.(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])){3}\\z"))
    and (.auto_delete == false)
    and (.delete_protection == true)
    and ((.assignee_id == null) or (.assignee_id == 0))
    and ((.assignee_type == null) or (.assignee_type == "unassigned"))
    and ((.labels | type) == "object")
    and (.labels["soleur-role"] == "git-data");

  if (type != "array") or (length != 1) then
    "invalid_state"
  else
    .[0] as $doc
    | if ($doc | type) != "object"
        or ($doc.version != 4)
        or ($doc | has("resources") | not)
        or (($doc.resources | type) != "array")
        or ($doc.resources | any(type != "object"))
      then
        "invalid_state"
      else
        [ $doc.resources[] | select(is_root_ip) ] as $res
        | if ($res | length) > 1 then
            "multi_resource"
          elif ($res | any((.instances | type) != "array")) then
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
                  elif ($i | has("deposed")) and ($i.deposed != null) and ($i.deposed != "") then
                    "deposed"
                  elif ($i | has("index_key")) then
                    "indexed"
                  elif ($i | has("status") | not) or ($i.status == null) then
                    "clean"
                  elif $i.status == "tainted" then
                    ($i.attributes) as $a
                    | if ($a | valid_unassigned_v4_attrs) then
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

if [[ "$verdict" == *$'\n'* ]]; then
  printf '::error::untaint-git-data-primary-ip: refusing untaint (verdict=multiline)\n' >&2
  exit 1
fi

case "$verdict" in
  absent|clean)
    printf 'untaint-git-data-primary-ip: state=%s action=noop\n' "$verdict"
    ;;
  tainted_valid$'\t'*)
    IFS=$'\t' read -r _ ip_id ip_addr <<< "$verdict"
    printf 'untaint-git-data-primary-ip: state=tainted_valid id=%s ip=%s action=untaint\n' "$ip_id" "$ip_addr"
    untaint_attempted=1
    if timeout -k 5 "$tf_timeout" terraform untaint -no-color hcloud_primary_ip.git_data_v4; then
      rc=0
    else
      rc=$?
    fi
    if [[ "$rc" -ne 0 ]]; then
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
