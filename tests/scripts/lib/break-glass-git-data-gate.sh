# shellcheck shell=bash
# Break-glass full-apply mechanical refusal gate for git-data resources (#14149, ADR-341 D-9(ii)).
#
# Sourced-only library (mode 0644, no shebang) invoked by
# apps/web-platform/infra/scripts/break-glass-apply.sh after `terraform show -json` and
# before any operator confirmation prompt or `terraform apply`.
#
# Refuses any plan where any of the five protected git-data resources:
#   - hcloud_server.git_data
#   - hcloud_volume.git_data_luks
#   - hcloud_primary_ip.git_data_v4
#   - random_password.git_data_luks
#   - doppler_secret.git_data_luks_key
# has any `.change.actions` other than strictly `["no-op"]` or `["read"]`, carries a
# `.change.importing` block, or carries a `.previous_address` rename (moved into or out
# of a protected address). Enrolled in tests/scripts/lib/plan-gate-preamble.sh.

if ! declare -F plan_gate_assert_readable >/dev/null 2>&1; then
  _BG_GATE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=/dev/null
  source "${_BG_GATE_DIR}/plan-gate-preamble.sh"
fi

# break_glass_git_data_gate <plan-json>
# Returns 0 when none of the 5 protected git-data resources are mutated, imported, or moved.
# Returns 1 (with ABORT diagnostic on stderr) on any violation or unreadable/malformed plan.
break_glass_git_data_gate() {
  local plan_json="${1:-}"

  plan_gate_assert_readable "break_glass_git_data_gate" "$plan_json" >&2 || return 1
  plan_gate_assert_classifiable "break_glass_git_data_gate" "$plan_json" >&2 || return 1

  local jq_out jq_rc=0
  jq_out="$(
    jq -c '
      def protected_pairs:
        [
          ["hcloud_server", "git_data"],
          ["hcloud_volume", "git_data_luks"],
          ["hcloud_primary_ip", "git_data_v4"],
          ["random_password", "git_data_luks"],
          ["doppler_secret", "git_data_luks_key"]
        ];
      def addr_matches($a; $r):
        ($a | type) == "string"
        and ($a == $r
             or ($a | startswith($r + "["))
             or ($a | endswith("." + $r))
             or ($a | contains("." + $r + "[")));
      def entry_matches($t; $n):
        ($t + "." + $n) as $r
        | ((.type == $t and .name == $n)
           or addr_matches(.address; $r)
           or addr_matches(.previous_address // ""; $r));
      def is_protected:
        . as $e
        | any(protected_pairs[]; . as $pair | ($e | entry_matches($pair[0]; $pair[1])));
      def is_non_mutating:
        ((.change.actions == ["no-op"]) or (.change.actions == ["read"]))
        and ((.change.importing? // null) == null)
        and (((.previous_address? // "") == "") or (.previous_address == .address));
      def valid_entry_identity:
        ((.address | type) == "string" and (.address | length) > 0)
        and ((.type? // null) == null or (.type | type) == "string")
        and ((.name? // null) == null or (.name | type) == "string")
        and ((.previous_address? // null) == null or (.previous_address | type) == "string");
      def describe_offender:
        (
          .address
          + (if ((.previous_address? // "") != "" and (.previous_address != .address))
             then " (moved from " + .previous_address + ")"
             else "" end)
          + " [" + (.change.actions | join(",")) + "]"
          + (if (.change.importing? // null) != null then " [importing]" else "" end)
          + (if (.deposed? // "") != "" then " [deposed]" else "" end)
        );

      if (all(.resource_changes[]; valid_entry_identity) | not) then
        {status: "unaddressable", violations: 0, offenders: ""}
      else
        [
          .resource_changes[]
          | select(is_protected and (is_non_mutating | not))
          | describe_offender
        ] as $bad
        | {
            status: "ok",
            violations: ($bad | length),
            offenders: ($bad | join("; "))
          }
      end
    ' < "$plan_json" 2>/dev/null
  )" || jq_rc=$?

  if [[ "$jq_rc" -ne 0 || -z "$jq_out" ]]; then
    echo "break_glass_git_data_gate: ABORT — jq evaluation failed on ${plan_json} (rc=${jq_rc}). Fail-closed: cannot verify protected git-data resources." >&2
    return 1
  fi

  local status violations offenders
  status="$(jq -r '.status // ""' <<< "$jq_out" 2>/dev/null)" || status=""
  if [[ "$status" == "unaddressable" ]]; then
    echo "break_glass_git_data_gate: ABORT — one or more resource_changes entries lack a valid non-empty string .address or valid string identity fields. Fail-closed." >&2
    return 1
  fi
  if [[ "$status" != "ok" ]]; then
    echo "break_glass_git_data_gate: ABORT — unexpected gate status '${status}'. Fail-closed." >&2
    return 1
  fi

  violations="$(jq -r '.violations // ""' <<< "$jq_out" 2>/dev/null)" || violations=""
  offenders="$(jq -r '.offenders // ""' <<< "$jq_out" 2>/dev/null)" || offenders=""

  plan_gate_assert_numeric "break_glass_git_data_gate" "violations=${violations}" >&2 || return 1

  if [[ "$violations" -gt 0 ]]; then
    {
      echo "break_glass_git_data_gate: ABORT — refusing break-glass apply: ${violations} protected git-data resource(s) would be mutated/imported/moved: ${offenders}."
      echo "Do NOT bypass this refusal by running raw terraform apply."
      echo "Sanctioned recovery routes (ADR-341):"
      echo "  - hcloud_server.git_data: dispatch apply_target=git-data-host-replace in .github/workflows/apply-web-platform-infra.yml (enforces keyward window, B-3 availability, asset checksums, and root-key arm)."
      echo "  - hcloud_volume.git_data_luks, random_password.git_data_luks, doppler_secret.git_data_luks_key: never mutate in break-glass (the LUKS store holds every user's bare repos; apply_target=git-data-host-rotate is destructive and requires served_repos=0)."
      echo "  - hcloud_primary_ip.git_data_v4: managed by the per-merge apply or a reviewed removed {} block only (prevent_destroy = true)."
    } >&2
    return 1
  fi

  echo "break_glass_git_data_gate: PASS — 0 protected git-data resource changes (checked 5 protected resources: hcloud_server.git_data, hcloud_volume.git_data_luks, hcloud_primary_ip.git_data_v4, random_password.git_data_luks, doppler_secret.git_data_luks_key)"
  return 0
}

# break_glass_plan_has_changes <plan-json>
# Standalone-safe classifier:
#   returns 0 if the plan has any resource change (including import/moved) or output change;
#   returns 1 if the plan has strictly zero changes (all no-op/read and no mutating outputs);
#   returns 2 if the plan JSON or output_changes is unreadable or malformed (fail-closed).
break_glass_plan_has_changes() {
  local plan_json="${1:-}"

  plan_gate_assert_readable "break_glass_plan_has_changes" "$plan_json" >&2 || return 2
  plan_gate_assert_classifiable "break_glass_plan_has_changes" "$plan_json" >&2 || return 2

  local verdict jq_rc=0
  verdict="$(
    jq -r '
      def is_non_mutating:
        ((.change.actions == ["no-op"]) or (.change.actions == ["read"]))
        and ((.change.importing? // null) == null)
        and (((.previous_address? // "") == "") or (.previous_address == .address));
      def valid_rc_identities:
        all(.resource_changes[];
          ((.address | type) == "string" and (.address | length) > 0)
          and ((.previous_address? // null) == null or (.previous_address | type) == "string"));
      def valid_outputs:
        (.output_changes == null)
        or (
          (.output_changes | type) == "object"
          and all(.output_changes[];
            (type == "object")
            and ((.actions | type) == "array")
            and ((.actions | length) > 0)
            and all(.actions[]; type == "string"))
        );

      if ((valid_rc_identities | not) or (valid_outputs | not)) then
        "malformed"
      elif (
        any(.resource_changes[]; is_non_mutating | not)
        or (
          (.output_changes != null)
          and any(.output_changes[]; ((.actions == ["no-op"]) or (.actions == ["read"])) | not)
        )
      ) then
        "changes"
      else
        "none"
      end
    ' < "$plan_json" 2>/dev/null
  )" || jq_rc=$?

  if [[ "$jq_rc" -ne 0 ]]; then
    return 2
  fi

  case "$verdict" in
    changes) return 0 ;;
    none)    return 1 ;;
    *)       return 2 ;;
  esac
}
