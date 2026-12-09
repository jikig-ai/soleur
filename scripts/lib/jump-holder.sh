#!/usr/bin/env bash
# jump-holder.sh — the non-Terraform reader of the committed jump holder (#12867 J-a, F1, ADR-327).
#
#   jump_holder_committed <repo-root>
#
# Prints the value of `local.jump_holder` in <repo-root>/apps/web-platform/infra/tunnel.tf (one of `bastion` or `web-N`)
# and returns 0. Anything else is a refusal: nothing on stdout, one line `jump_holder_committed: refused (<reason>)` on
# stderr, and a non-zero return (1; 2 for a missing argument).
#
# The holder is a Terraform local, not a variable (Ruled by CTO agent, 2026-12-08, D2), so the committed line is the
# only value Terraform can use: there is no TF_VAR_ channel for this reader to disagree with. The rule:
#   * a locals block is the lines from exactly `locals {` to the first line that is exactly `}`;
#   * inside one, the holder is a TOP-LEVEL line, two-space indented (the `terraform fmt` shape CI enforces):
#     `  jump_holder<ws>=<ws>"<bastion|web-N>"<ws>`; across the file there must be exactly one;
#   * a `#` or `//` comment line, a deeper-indented line, `jump_holder_private_ip`, or a line with a trailing comment can
#     never match, because the pattern is anchored at a fixed column and ends at the closing quote.
# The `bastion|web-[0-9]+` pattern is a SYNTAX check only. Membership (a web_hosts key or "bastion") is Terraform's
# map index in tunnel.tf and the generator's table in .github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh.
# Callers: the bridge's jump-holder resolve step (action.yml), tests/scripts/lib/jump-holder-gate.sh (DR-1, C2), and
# apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh.
#
# Sourced, never executed: it defines one function and changes no shell option. Safe under a caller's `set -e`: every
# non-zero inside it is captured, so a refusal always prints its reason and returns 1.

jump_holder_committed() {
  local root="${1:-}" f out rc=0
  if [[ -z "$root" ]]; then
    printf 'jump_holder_committed: refused (usage: jump_holder_committed <repo-root>)\n' >&2
    return 2
  fi
  f="$root/apps/web-platform/infra/tunnel.tf"
  if [[ ! -f "$f" || ! -r "$f" ]]; then
    printf 'jump_holder_committed: refused (unreadable)\n' >&2
    return 1
  fi
  out="$(LC_ALL=C awk '
    BEGIN { inb = 0; n = 0; v = "" }
    inb == 0 && $0 == "locals {" { inb = 1; next }
    inb == 1 && $0 == "}" { inb = 0; next }
    inb == 1 && match($0, /^  jump_holder[ \t]*=[ \t]*"(bastion|web-[0-9]+)"[ \t]*$/) {
      n++; v = $0; sub(/^  jump_holder[ \t]*=[ \t]*"/, "", v); sub(/"[ \t]*$/, "", v)
    }
    END {
      if (n != 1) { print "holder_lines=" n; exit 4 }
      print "value=" v
    }
  ' "$f")" || rc=$?
  if [[ "$rc" -ne 0 || "$out" != value=* ]]; then
    printf 'jump_holder_committed: refused (%s)\n' "${out:-awk rc=$rc}" >&2
    return 1
  fi
  printf '%s\n' "${out#value=}"
}
