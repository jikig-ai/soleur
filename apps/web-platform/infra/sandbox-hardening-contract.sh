#!/usr/bin/env bash
# Local discoverability probe for the sandbox-hardening cluster
# (#9723 vendor tail /proc bind, #9725 WORKTREE_ROOT deny gap, #9558 support
# credential surface).
#
# Prints `sandbox-hardening-contract:ok` when every control is present in the
# tree, and `sandbox-hardening-contract: FAIL <what>` (exit 1) otherwise. It is
# a static invariant probe: it proves the controls are WIRED, not that they
# work; the behavioural proof is the suites each comment names.
#
# Compares with `grep -c` counts, never a negated grep: a pattern that fails to
# compile must not read as "nothing found, all good".
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
app="$root/apps/web-platform"
fail=0

need_file() { # need_file <path>
  if [ ! -f "$1" ]; then
    echo "sandbox-hardening-contract: FAIL missing file ${1#"$root"/}"
    fail=1
    return 1
  fi
}

check() { # check <label> <count> <minimum>
  case "$2" in
    '' | *[!0-9]*)
      echo "sandbox-hardening-contract: FAIL $1 (unreadable count '$2')"
      fail=1
      ;;
    *)
      if [ "$2" -lt "$3" ]; then
        echo "sandbox-hardening-contract: FAIL $1 (found $2, want at least $3)"
        fail=1
      fi
      ;;
  esac
}

# --- #9723/#10032: the shim neutralizes procfs mounts at /proc + re-homes --
shim="$app/infra/bwrap-shim/bwrap"
if need_file "$shim"; then
  # #10032: never a --proc splice (EPERMs under docker's masked /proc) — the
  # realization is drop-every-procfs-mount + tmpfs mask + literal-path fd
  # re-home. Pin the three code shapes a gutted rewrite can't fake.
  check "shim drops procfs mounts at /proc (filter_proc_exposure)" \
    "$(grep -c 'filter_proc_exposure' "$shim" || true)" 3
  check "shim appends --tmpfs /proc when the stream lacks a mask" \
    "$(grep -cF 'emit+=(--tmpfs /proc)' "$shim" || true)" 1
  check "shim re-homes command-side /proc/self/fd refs (ro-bind rung)" \
    "$(grep -cF '"$tgt" "/proc/self/fd/$n"' "$shim" || true)" 1
  # Code-shaped: the empty-payload refuse + the pidns refuse are the two
  # fail-closed arms a gutted fail() can't fake.
  check "shim refuses an empty --args payload (fail-closed)" \
    "$(grep -c 'empty --args payload' "$shim" || true)" 1
  check "shim refuses a pidns-less merged argv" \
    "$(grep -c 'unshare-pid' "$shim" || true)" 2
fi
# The Claude CLI starts the shim only because this root-owned file names it.
settings="$app/infra/claude-managed-settings.json"
if need_file "$settings"; then
  check "admin settings name the shim as the sandbox binary" \
    "$(grep -cF '"bwrapPath":"/usr/local/bin/bwrap"' "$settings" || true)" 1
  check "Dockerfile installs the admin settings read-only" \
    "$(grep -cxF 'COPY --from=builder --chmod=0444 /app/infra/claude-managed-settings.json /etc/claude-code/managed-settings.json' "$app/Dockerfile" || true)" 1
  # COPY --chmod=0444 gives a directory it creates 0444 as well, which hides the file from the server's uid.
  check "Dockerfile creates the settings directory (0755) right before that COPY" \
    "$(grep -B1 -E '^COPY .* /etc/claude-code/managed-settings\.json$' "$app/Dockerfile" | grep -cxF 'RUN install -d -o root -g root -m 0755 /etc/claude-code' || true)" 1
  check ".dockerignore lets the admin settings into the build" \
    "$(grep -cxF '!infra/claude-managed-settings.json' "$app/.dockerignore" || true)" 1
fi
# Canary probe discriminates on ANY real procfs visibility (/proc/<pid>
# entries), green only on the legitimately-empty tmpfs mask (#10032).
canary="$app/scripts/sandbox-canary.mjs"
if need_file "$canary"; then
  check "proc_mask probe keys on /proc/<pid> entries" \
    "$(grep -cF '/proc/[0-9]' "$canary" || true)" 1
fi

# --- #9725: dual-root tenant deny (WORKSPACES_ROOT + WORKTREE_ROOT) ----------
resolver="$app/server/workspace-resolver.ts"
cfg="$app/server/agent-runner-sandbox-config.ts"
if need_file "$resolver"; then
  check "workspaceTenantDenyRoots exported from the resolver" \
    "$(grep -c 'export function workspaceTenantDenyRoots' "$resolver" || true)" 1
  # The deny helper must read the RAW WORKTREE_ROOT itself — a flag-collapsed
  # body (calling getWorkspaceWorktreeRoot) is the #9725 regression shape.
  check "deny helper reads the RAW WORKTREE_ROOT in-body" \
    "$(sed -n '/export function workspaceTenantDenyRoots/,/^}/p' "$resolver" | grep -cF 'process.env.WORKTREE_ROOT' || true)" 1
fi
if need_file "$cfg"; then
  check "sandbox config consumes workspaceTenantDenyRoots (call site)" \
    "$(grep -cE '=[[:space:]]*workspaceTenantDenyRoots\(' "$cfg" || true)" 1
fi
# Committed canary fixture pins the second deny landing.
fixture="$app/infra/sandbox-canary-argv.json"
if need_file "$fixture"; then
  check "fixture carries the worktree-root tmpfs deny" \
    "$(grep -c 'soleur-sandbox-canary-worktrees' "$fixture" || true)" 1
  check "fixture still ends on the vendor tail /proc bind" \
    "$(grep -c '"/proc"' "$fixture" || true)" 2
fi
# Cutover gate refuses a flip onto a pre-deny image.
precheck="$app/infra/git-data-flag-precheck.sh"
wf="$root/.github/workflows/git-data-cutover.yml"
if need_file "$precheck"; then
  # Code-shaped needles: the detector function, its verdict vocabulary, and
  # the write-arm gate — a comment mentioning SANDBOX_DENY_ROOTS can't pass.
  check "precheck carries the detect_deny_roots detector (def + call sites)" \
    "$(grep -c 'detect_deny_roots' "$precheck" || true)" 3
  check "precheck denies covered state via verdict=sandbox_deny_coverage_" \
    "$(grep -c 'sandbox_deny_coverage_' "$precheck" || true)" 2
fi
if need_file "$wf"; then
  check "workflow carries the GIT_DATA_DENY_FLOOR precondition" \
    "$(grep -c 'GIT_DATA_DENY_FLOOR' "$wf" || true)" 2
fi

# --- #9558: support persona mints/clone/askpass/egress are all gated ----------
cc="$app/server/cc-dispatcher.ts"
if need_file "$cc"; then
  check "installation resolve gated on runRepoLifecycle" \
    "$(grep -c 'mode.runRepoLifecycle' "$cc" || true)" 4
  check "mint + askpass belt on sandboxWrite" \
    "$(grep -c 'sandboxWrite !== "none"' "$cc" || true)" 2
  check "egress posture log carries persona (all emit sites)" \
    "$(grep -c 'persona: args.persona' "$cc" || true)" 3
  check "dispatch-level reprovision gated on runRepoLifecycle (both arms)" \
    "$(grep -c 'resolveWorkspaceMode(args.persona).runRepoLifecycle' "$cc" || true)" 2
fi

if [ "$fail" -ne 0 ]; then
  exit 1
fi
echo "sandbox-hardening-contract:ok"
