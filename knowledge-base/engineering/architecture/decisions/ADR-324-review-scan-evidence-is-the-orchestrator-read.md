---
title: The review SAST scan's evidence is the orchestrator's stdout receipt
status: accepted
date: 2026-11-10
issue: 12530
related_adrs: []
---

# ADR-324: The review SAST scan's evidence is the orchestrator's stdout receipt

Refs: #12530. Plan: `knowledge-base/project/plans/2026-11-10-feat-orchestrator-security-scan-gate-plan.md`.

## Status

Accepted 2026-11-10. Amended 2026-11-28 (#13098): ShellCheck evidence is a per-file completion set bounded by timeout, replacing the single multi-file argv invocation. Amended 2026-11-29 (#13098 review): a parse stop and an inconsistent output are refusals, `*.zsh` leaves the classified set, and a `refuse` ends with remedy lines. Amended 2026-12-06 (#13636): ShellCheck runs serialize through the shared polite host-locked wrapper (`plugins/soleur/scripts/lib/shellcheck-polite.sh`, per ADR-178) with lock wait excluded from the 30 s bound and early-137 check, high-load single wait-and-retry (`load1 >= 0.75 * ncpu`, 60 s cap), `load=<load1>/<ncpu>` timeout rows, and non-splitting `timeout-high-load` and `lock-timeout` refusals. In force when the review skill runs `plugins/soleur/skills/review/scripts/review-scan-gate.sh` before any review seat and continues only on that script's own `ok` or `skip` receipt.

## Context

`soleur:engineering:review:security-sentinel` could report a clean diff without a deterministic scan having run. `soleur:engineering:review:semgrep-sast` ran later, only when the diff looked like source, and its own report was the evidence the scan had happened. A seat can print a clean line when the scanner never ran, when the scanner exited without a rule summary, or when the output was not read. The pre-push secret scan is a different gate and does not close this hole.

## Decision

The review orchestrator's stdout receipt is the only evidence the review SAST scan ran. The script prints one status line, `SOLEUR_REVIEW_SCAN_GATE`, and the phase continues only when that line's status token is `ok` or `skip`. `probe` exits 0 and is not a scan. `refuse`, any other token, a non-zero exit, or a missing line stops the phase before any seat, including the design-validity pass and a fix-round.

A zero-finding SAST claim requires `ok` with `findings=0` and `files` equal to the classified source-and-shell target count. For semgrep or mixed, the rule count must be greater than zero, taken from semgrep's own `Ran N rules on M files` summary, singular or plural, and `paths.scanned` must map back to every source target. ShellCheck evidence is a per-file completion set: each shell input is scanned in its own invocation behind the per-UID host-wide polite lock (`plugins/soleur/scripts/lib/shellcheck-polite.sh`: `flock` serialization, `nice -n 19`, `ionice -t -c3`) bounded by `timeout -k 5s 30s` (or `gtimeout`) with full default analysis; lock-wait time is excluded from both the 30 s scan bound and the early-kill 137 (`< 30 s`) discriminator, and the lock is released immediately after each attempt. On a timeout under high host load (`load1 >= 0.75 * ncpu`), the gate waits up to 60 s (lock released) for load to drop and retries the file at most once if load drops; if the wait cap expires while load remains high, it refuses immediately without retrying. A receipt that involves a shell input or an `unscannable-` row carries `scanned=` and `unscannable=` so coverage is auditable directly. `ok` requires `scanned` equal to the classified shell count and `unscannable=0`. A run counts as scanned only when its status is 0 or 1, its output is a list of rows for that input that is non-empty exactly when the status is 1, and no row is a parse stop (SC1070, SC1071, SC1072, SC1073, SC1088, SC1089: ShellCheck read the file only up to that line). A quiet/unknown-load timeout (`unscannable-timeout load=<load1>/<ncpu>`), a high-load timeout (`unscannable-timeout-high-load load=<load1>/<ncpu>`), a lock-wait timeout (`unscannable-lock-timeout`), an outside kill (status 137 before the 30 s bound, reported as `unscannable-killed`), malformed or inconsistent output, a parse stop, a missing timeout or scanner binary, an unexpected scanner status, a classified name that is a dangling link or a special file, or a classified name that git quoted, that carries a control character or that starts with `next:` or `SOLEUR_`, and any argument that contains a newline (a path list passed as one argument) is a measured refusal — a `refuse` receipt with a `file:0 unscannable-<reason>` evidence row per failed input — never a silent findings-free scan. After its rows a `refuse` prints one static `next: <remedy>` line per distinct reason; a remedy never weakens the analysis or drops an input, and `timeout-high-load` and `lock-timeout` advise waiting and leaving the file as is rather than splitting it. ShellCheck runs with `--norc` and without `SHELLCHECK_OPTS`; semgrep runs in the caller's directory, the one the paths are relative to, without `SEMGREP_BASELINE_COMMIT` or `SEMGREP_RULES`. A source input semgrep does not list as scanned gets its own row; a semgrep run that fails as a whole refuses with a remedy and no row. `skip` (`engine=none`) does not authorize a SAST-clean claim. Findings stay on stdout as `file:line rule-id` and do not stop the phase.

`plugins/soleur/skills/ship/scripts/prepush-secret-scan.sh` remains a separate deterministic scan. It is not this receipt, and this decision does not change its exit codes.

Named ShellCheck residuals: in-file directives are not policed (`# shellcheck disable=all`, a `disable=` that covers a parse code, `extended-analysis=false`), so an `ok` says the scan completed and not that nothing was suppressed; `*.zsh`, `*.ksh`, `*.bats` and extensionless scripts are not classified; an absent path or a directory in the list is dropped; semgrep `nosemgrep` comments and its other environment variables are not policed; semgrep's `errors[]` is not read, so a semgrep run that timed out on a listed file can still be `ok`.

A non-zero rule count can still miss the language under scan. That residual is accepted here. The receipt proves the scan ran and was read. It does not prove the rule pack models every bug class.

## Consequences

- Review seats, including `semgrep-sast` and the shellcheck seat, quote the receipt. They do not invoke semgrep or shellcheck.
- An inline review that spawns no seat still runs the script before a zero-finding SAST claim. The claim needs `files` equal to the classified source-and-shell count of the path list for the range under review.
- A clean security verdict without an `ok` receipt with `findings=0` is not evidence; when shell inputs are involved it also needs `unscannable=0`, because an input ShellCheck never completed is unscanned coverage, not a clean scan.
- The bound is per input (`lock_wait + 30s + 60s + lock_wait + 30s` worst case under high-load retry, in sequence, with gate-wide capping of repeated lock-timeout and high-load waits across multiple failing shell inputs), not per run: several failing shell inputs can outlast a short tool timeout, and a receipt that never printed is a missing line, which stops the phase. A refusal before the shell arm prints `scanned=0` with no row for the shell inputs it never attempted.
- One pathological shell input degrades to a bounded `refuse` naming that input instead of wedging the review phase before any seat.
- The secret-scan pre-push gate stays on its own contract. A review that skips because nothing is scannable still runs the sentinel.
- The opt-in review workflow prototype is not this gate. The skill is the authority.
