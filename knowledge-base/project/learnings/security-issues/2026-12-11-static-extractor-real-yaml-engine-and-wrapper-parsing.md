---
title: Replace Hand-Written YAML/Shell Stand-Ins with Real AST Engines in Static Security Linters
date: 2026-12-11
category: security-issues
tags: [pqc, luks, static-analysis, pyyaml, base-loader, compose-all, wrapper-parsing, ci-guards]
symptoms:
  - Hand-written YAML scalar extraction missed multi-line mapping-key scalars, block-sequence execve arrays, and Terraform template branches across 5 review fix rounds
  - Global argv scanning for wrapper options (env -S, flock -c, runuser -u, doppler run -t) collided with wrapped cryptsetup flags
  - yaml.safe_load silently coerced unquoted numeric flags (--key-size 256) to int and yaml.load_all overwrote duplicate keys across Terraform %{ if }/%{ else } branches
module: EncryptionPosture
synced_to: []
component: encryption_posture_linter
problem_type: security_issue
resolution_type: code_fix
root_cause: hand_rolled_parser_drift
severity: high
---

# Learning: Replace Hand-Written YAML/Shell Stand-Ins with Real AST Engines in Static Security Linters

## Problem

While upgrading Layer A Guard 4 (`scripts/lib/encryption_posture/luks_cipher.py`, `MB-P7b`) for `#13772` (Epic `#13780`) to enforce mandatory `--cipher aes-xts-plain64 --key-size 512` pinning on every non-test `cryptsetup luksFormat` under `apps/*/infra/`, iterative review rounds uncovered five successive bypass/regression classes:

1. **Hand-written YAML line/block scanners drift from the YAML spec:** Folded/literal block scalars (`>-`, `|2-`), mapping-key scalars (`content: >-`), and block-sequence execve arrays (`- [cryptsetup, luksFormat, ...]`) each needed ad-hoc regexes and still left corner cases.
2. **Global wrapper flag scans collide with wrapped commands:** Scanning `cmd[1:]` for `-S` (`env -S`) or `-c` (`flock -c`) matched `cryptsetup`'s own `-c`/`-S` flags when positioned after the wrapped command name, while misclassifying boolean wrapper flags (`doppler run --silent`, `runuser -u <user> <cmd>` without `--`).
3. **`yaml.safe_load` and `yaml.load_all` have silent semantic traps on IaC templates:**
   - `yaml.safe_load` coerces unquoted numeric tokens (`256`, `512`) to `int`, dropping execve array rows checked with `all(isinstance(x, str) for x in seq)`.
   - `yaml.load_all` materializes Python `dict`s, so duplicate mapping keys emitted across Terraform `%{ if ... } ... %{ else } ... %{ endif }` branches (once template directives are blanked) silently overwrite earlier branches.

## Solution

1. **Use `yaml.compose_all(..., Loader=yaml.BaseLoader)` and walk the AST (`MappingNode` / `SequenceNode` / `ScalarNode`):**
   - `BaseLoader` keeps every scalar as `str` (zero implicit int/bool/date coercion, zero arbitrary tag construction).
   - Walking `MappingNode.value` tuples visits *every* key/value pair without Python `dict` key deduplication, preserving both sides of Terraform `%{ if }/%{ else }` blocks.
   - Multi-document YAML streams (`---`) are traversed cleanly, with a single Terraform `%{ ... }` directive-blanking retry and a stdlib fallback when PyYAML is absent.
2. **Unify wrapper stripping with option-bounded scanning:**
   - Stop scanning wrapper flags at the first positional token (the wrapped command name) or `--`, using explicit per-wrapper option tables (`env`, `sudo`, `timeout`, `flock`, `doppler run`, `runuser`, `su`, `nohup`, `nice`, `ionice`, `stdbuf`, `setsid`, `chrt`, `taskset`).
   - Extract shell here-strings (`<<<`) *after* wrapper unwrapping and forward `<<<` across `wrapper_payload` so `sudo bash <<< '...'` and `env -S '-i FOO=1' bash <<< '...'` are both inspected.
3. **Document the static-extractor contract & explicit residuals (R1–R4):**
   - State clearly in module docstrings what the static AST/token extractor enforces versus dynamic shell indirection (runtime variables, `eval`, base64 payloads), so reviewers evaluate exact guarantees rather than chasing halting-problem edges.

## Session Errors

- **Hand-written YAML line/block scanner double-count (`PQC-G4-11`) & multi-round parser bypasses (`CQA-7/8/11/12/13/14/16`, `PRS-R3/R4`, `GHA-R3/R4/R5`, `VP-1`)** — Recovery: Replaced regex YAML extraction with `yaml.compose_all(..., Loader=yaml.BaseLoader)` AST walk + unified option-bounded `_scan_wrapper_options` + Terraform `%{ if }/%{ else }` duplicate-key regression fixture (`047b770e1c`). — Prevention: When a static security guard parses YAML or structured IaC, start with `yaml.compose_all(..., Loader=yaml.BaseLoader)` (AST walk, never `safe_load`/`load_all` dict coercion) and option-bounded wrapper scanners from commit 1.
- **Stale `apps/web-platform/infra/git-data-rung2-boot-evidence.env` tripped `deploy-script-tests-fixed` in CI after editing `cloud-init-git-data.yml`** — Recovery: Deleted the voided evidence file per ADR-149 two-PR sequence (`db79a458f2`) and cross-linked `#13989` step 5 for the combined post-merge `git-data-rung2-rehearsal.yml --ref main` dispatch. — Prevention: Whenever editing `cloud-init-git-data.yml`, check `git-data-rung2-boot-evidence.env` and `git-data-reboot-evidence-landed-8210.test.sh` locally in Work before pushing.
- **`Verify summary` step in `.github/workflows/workspaces-luks-verify.yml` referenced nonexistent `steps.verify.outputs.*` instead of `steps.reassert.outputs.*` (`ANR-4`/`ARCH-R1-1`/`SE-R1-02`)** — Recovery: Fixed step id to `steps.reassert.outputs.*` and pinned it mechanically via `(H2)` in `workspaces-luks-verify-workflow.test.sh` (`0d627f151b`). — Prevention: Covered by `workspaces-luks-verify-workflow.test.sh` `(H2)` guard; always cross-check `steps.<id>.outputs.*` against the producer step's exact `id:` when adding workflow summary steps.
- **Local `workspaces-luks-verify-workflow.test.sh` `(H2)` Python `SyntaxError` on insertion before `except`** — Recovery: Moved `(H2)` block below the `except` handler and re-ran (`376/376 PASS`). — Prevention: Always run the modified test file immediately after every inline Python edit.
- **`token-sweep-preflight.sh` created stray untracked `./24` file when ambient `$LINES=24` was exported in PTY** — Recovery: Removed `./24` and invoked with `env -u LINES`. — Prevention: Run `token-sweep-preflight.sh` with `env -u LINES` and check `git status --short` before committing.
- **`review-scan-gate.sh` Semgrep rejected `.gemini` symlink path dot-segments** — Recovery: Invoked `./plugins/soleur/skills/review/scripts/review-scan-gate.sh` (identical symlink target). — Prevention: Invoke `review-scan-gate.sh` via the repo-relative path when `CLAUDE_PLUGIN_ROOT` contains a `.gemini` hidden segment.
- **Transient CI `apt-get update` HTTP 403 from `packages.microsoft.com` (`deploy-script-tests 2/4`) and local `vector-pii-scrub.test.sh` missing `vector` binary** — Recovery: Transient runner failure cleared on next push; `Validate Vector config +...` verified green in CI. — Prevention: One-off environment/network artifacts; rely on CI for `vector` binary validation when absent locally.

## Prevention & Verification

- Regression tests added in `scripts/lint-encryption-posture.test.sh` (`PASS=394 FAIL=0`, `MIN_CASES=394`) covering `MB-P7b` missing flags, option-bounded wrapper parsing (`env -S`, `flock -c`, `runuser -u`, `doppler run -t`, `sudo bash <<<`), `BaseLoader` unquoted numeric execve arrays, and Terraform `%{ if }/%{ else }` duplicate-key branches.
- Related issues & ADRs: `#13772`, Epic `#13780`, `ADR-343`, `ADR-149`, `#13989`, `#14019`, `#14020`.
