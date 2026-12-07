#!/usr/bin/env bash
# jump-holder.sh — the non-Terraform reader of the committed jump holder (#12867 J-a, F1, ADR-327).
#
#   jump_holder_committed <repo-root>
#
# Prints the committed default of `variable "jump_holder"` in <repo-root>/apps/web-platform/infra/variables.tf
# (one of `bastion` or `web-N`) and returns 0. Anything else is a refusal: nothing on stdout, one line
# `jump_holder_committed: refused (<reason>)` on stderr, and a non-zero return (1; 2 for a missing argument).
#
# It reads the file the way tunnel.tf's R12 precondition does (locals jump_holder_var_blocks, jump_holder_defaults,
# jump_holder_committed), and scripts/lib/jump-holder.test.sh proves the two give the same answer or the same
# refusal on every fixture:
#   * a block is the lines from exactly `variable "jump_holder" {` to the first line that is exactly `}`;
#     there must be exactly one such block;
#   * the default is a TOP-LEVEL line of that block, two-space indented (the `terraform fmt` shape CI enforces):
#     `  default<ws>=<ws>"<bastion|web-N>"<ws>`; there must be exactly one;
#   * a nested block's default (deeper indent) is ignored, and a `#` or `//` comment line can never open, close or
#     set anything, because every pattern is anchored to a non-comment token at a fixed column.
# Callers: tests/scripts/lib/jump-holder-gate.sh (DR-1, C2) and the bridge's generator read the holder through this.
#
# Sourced, never executed: it defines one function and changes no shell option.

jump_holder_committed() {
  local root="${1:-}" f out rc
  if [[ -z "$root" ]]; then
    printf 'jump_holder_committed: refused (usage: jump_holder_committed <repo-root>)\n' >&2
    return 2
  fi
  f="$root/apps/web-platform/infra/variables.tf"
  if [[ ! -f "$f" || ! -r "$f" ]]; then
    printf 'jump_holder_committed: refused (unreadable)\n' >&2
    return 1
  fi
  out="$(LC_ALL=C awk '
    BEGIN { blocks = 0; inb = 0; n = 0; v = "" }
    inb == 0 && $0 == "variable \"jump_holder\" {" { blocks++; inb = 1; next }
    inb == 1 && $0 == "}" { inb = 0; next }
    inb == 1 && blocks == 1 && match($0, /^  default[ \t]*=[ \t]*"(bastion|web-[0-9]+)"[ \t]*$/) {
      n++; v = $0; sub(/^  default[ \t]*=[ \t]*"/, "", v); sub(/"[ \t]*$/, "", v)
    }
    END {
      if (blocks != 1) { print "blocks=" blocks; exit 3 }
      if (n != 1) { print "defaults=" n; exit 4 }
      print "value=" v
    }
  ' "$f")"; rc=$?
  if [[ "$rc" -ne 0 || "$out" != value=* ]]; then
    printf 'jump_holder_committed: refused (%s)\n' "${out:-awk rc=$rc}" >&2
    return 1
  fi
  printf '%s\n' "${out#value=}"
}
