---
title: My review fix turned a loud sshd failure into a silent retry loop
date: 2026-12-06
category: security-issues
module: apps/web-platform/infra (bastion sshd gate, heartbeat, lint)
tags: [bastion, sshd, systemd, nftables, review, fix-round, lint, allowlist]
issues: [12867, 13428, 13607, 12549]
---

# Learning: my review fix turned a loud sshd failure into a silent retry loop

## Problem

PR #13428 puts the bastion's sshd behind an `ExecStartPre` gate that refuses to start unless the nft input
chain is closed and the host key matches git-data. The 12-seat review produced three classes of defect, and
the first fix round introduced a fourth.

1. **A presence check is not a property.** The gate looked for the policy-drop header and the connector row
   in `nft list chain` output. A runcmd line appending `tcp dport 22 accept` passed it, and so did a
   policy-drop header hidden inside a multi-line rule comment (reproduced with real nft). The property is
   "the chain is exactly this", and only an exact compare of the whole printed chain states it.
2. **A denylist widened by enumeration leaves the siblings.** The lint was widened by naming more verbs and
   paths (`start|enable|unmask`, `/etc/systemd/system/ssh.service.d`). A verification seat then passed
   eight more forms through it: `systemctl revert|preset`, `/sbin/sshd`, a drop-in under the
   `sshd.service` alias, under `service.d`, under `/run/systemd/system`, the marker written by
   `write_files`, and a sibling `sshd_config.d/03-*.conf`.
3. **The fix for "retry after a refusal" removed the signal for every other failure.** CTO ruling D8 set
   `StartLimitIntervalSec=0` + `RestartSec=10s` so a gate refusal recovers by itself. But a start that
   fails *outside* the gate (the vendor `ExecStartPre=/usr/sbin/sshd -t` after a bad upgrade) now also
   retries forever: the unit sits in `activating`/`auto-restart`, never reaches `failed`, writes no
   verdict, and the heartbeat's `activating → exit 108, no beat` arm kept it silent permanently. Before
   the fix, the start limit ended the unit `failed` within a second and the heartbeat paged
   `ssh_down_exit-code`. The full suite was green; only a seat scoped to the fix range found it.

## Solution

- Gate: build the expected chain text (table line, chain line, policy header, lo/ct/dhcp rows, the
  connector row from the gate env), trim each printed line, compare with `=`. Any difference is
  `chain_not_closed`. Rows for a tail after `}`, trailing whitespace (must pass), an extra accept row, and
  the multi-line comment; the prefix-match and no-trim mutants are both killed.
- Lint: replaced path enumeration with a `write_files` **allowlist** for every path under
  `/etc/systemd/system/{ssh,sshd,service}*`, `/run/systemd/`, `/lib/systemd/`, `/etc/ssh/`,
  `/var/lib/soleur/` (only the drop-in, `01-hardening.conf`, `02-jump.conf`, the jump ACL). Verbs gained
  `revert|preset|preset-all|edit`; `sshd` matches by any `/s?bin` path or inside `$(...)`.
- Heartbeat: on `activating`, read `SubState`; `auto-restart` with no verdict pages
  `ssh_down_<Result>`. Plain `activating`, `reloading`, `deactivating` still send nothing.
- Dispatch: the proof script loads as a library only with an explicit `lib` argument; no argument exits
  64 however invoked. The earlier `$0`-name test was fail-open for a renamed copy.

## Key Insight

When a fix removes a terminal state (a start limit, a timeout, a max-retries), every consumer that
reported on that terminal state goes quiet, not only the one the fix was aimed at. Before shipping such a
fix, list each failure that used to reach the removed state and name the signal each one now produces.
A failure with no answer is the regression. The pattern generalises the review skill's "a fix commit is
the least-audited surface": a verification seat scoped to `PANEL_SHA..HEAD` found what the 12-seat
panel could not, because the defect did not exist when the panel ran.

For guards over a namespace an attacker can write into (rule text, file paths, unit names), an allowlist
of the pinned members is the class fix; each enumerated denylist entry closes one instance.

## Session Errors

1. **Proof-suite floor miscounted** (64 vs 63, later 69 and 75). Recovery: set to the measured count.
   **Prevention:** raise the floor in the same edit as the rows, from the run's own count (already rule;
   the floor check caught it).
2. **bastion.test.sh mutants "did not land" after the code was reshaped** (indent change, a `case` arm
   folded into an `if`), plus a mutant producing invalid YAML and a stale `SS_RED_N`. Recovery:
   re-anchored on the new text. **Prevention:** none needed; the suite's own landing check reports it.
3. **Rehearsal regex `[^]]*` blind to `[::]:22`; SL-G expected the retired verdict word.** Recovery:
   `.*`, `chain_not_closed`. **Prevention:** grep every suite for a retired verdict word in the same
   commit that retires it.
4. **`BRH_ROWS` with spaces refused** (it takes commas). Recovery: commas. **Prevention:** one-off; the
   suite refuses loudly.
5. **Issue filing blocked three times by the filing hook** (needs `--milestone`, a `meta/machinery` or
   User-Impact label, and a body file inside the worktree because the scratchpad is unreadable to the
   hook). Recovery: all three. **Prevention:** already hook-enforced; read the hook's message once.
6. **The round-1 fix introduced a P2** (auto-restart silence above). Recovery: round 2.
   **Prevention:** the Key Insight above; route to the review skill's fix-round guidance.
7. **A bun timing assertion flaked** under load average 23-32 locally; passed alone. **Prevention:**
   one-off; rerun alone before treating a timing red as real.
8. **`gh run view --log` printed one line while the workflow was still running** (other jobs pending),
   and `gh api .../jobs/<id>/logs` refused output with escape sequences. Recovery:
   `gh api --allow-escape-sequences repos/<o>/<r>/actions/jobs/<id>/logs | sed 's/\x1b\[[0-9;]*[A-Za-z]//g'`.
   **Prevention:** use the job-logs API for a finished job inside a running workflow.
9. **`gh run rerun --job` refused while the workflow was still running.** Recovery: waited for the run to
   finish, then `gh run rerun <id> --failed`. **Prevention:** one-off.
10. **CI rehearsal red was the Ubuntu archive** (3 apt timeouts, 12 rows skipped, `BRH_SKIP_CEILING`),
    not the diff. Recovery: rerun. **Prevention:** tracked by #12549; read the `SKIP (loud)` lines before
    reading a ceiling failure as a code failure.
11. **A second CI monitor armed on the same PR**; the supersede hook flagged it. Recovery: stopped the
    old one. **Prevention:** already hook-enforced.
12. Forwarded from session-state (plan phase): collision pre-check exit 10, IaC write-guard on a prose
    path, technical-ruling-gate row format, an unbumped `BASELINE_DECLARED_PROBES`. All recovered in
    that phase. **Prevention:** recorded there.

## Tags

category: security-issues
module: apps/web-platform/infra
