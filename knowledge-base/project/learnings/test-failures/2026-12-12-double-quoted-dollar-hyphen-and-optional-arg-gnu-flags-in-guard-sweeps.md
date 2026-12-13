---
title: Double-quoted dollar-hyphen expansion, optional-arg GNU wrapper flags, and fixture ratchets in guard sweeps
date: 2026-12-12
category: test-failures
module: tests/scripts (test-no-tofu-ssh.sh, test-jump-holder-gate.sh)
tags: [bash-quoting, regex, guard-sweep, gnu-flags, fixture-ratchet, review]
issues: ["#13764", "#12867"]
pr: 14031
---

# Learning: double-quoted dollar-hyphen expansion, optional-arg GNU wrapper flags, and fixture ratchets in guard sweeps

## Problem

During the J-a P3 sweep (#13764, PR #14031), review and CI ratchets surfaced four subtle defect shapes across static guard suites:

1. **Bash `$-` expansion inside double-quoted regexes (`P_J` in `test-no-tofu-ssh.sh`).** Writing `\\$-` inside a double-quoted bash assignment expanded `\\` to a literal backslash and `$-` to the active shell option flags (e.g., `ehuB`), silently turning `[A-Za-z0-9@._\\$-]` into `[A-Za-z0-9@._\ehuB]` and dropping both `-` and `$` from the character class so hyphenated bundled jump hosts (`ssh -nJw-1`) failed open.
2. **Optional-argument GNU wrapper flags classified as mandatory-value (`WRAP_VAL_OPTS` in `test-jump-holder-gate.sh`).** Placing GNU optional-argument flags (`xargs -l`, `--max-lines`, `--replace`, `--eof`; `env --block-signal`, `--default-signal`, `--ignore-signal`) in a mandatory-value skip table (`i += 2`) caused the parser to skip the following command word (`xargs -l ln -s`, `xargs -l terraform "apply"`).
3. **`mktemp -d "${TMPDIR:-/tmp}/..."` trips `fixture-relative-assert` (`root=mktemp-inherits`).** Parallelizing `test-no-tofu-ssh.sh` with `mktemp -d "${TMPDIR:-/tmp}/..."` created 22 `p1b` relative-operand sites; `mktemp -d -t <prefix>.XXXXXX` plus the exact canonical `assert_fixture_dir()` cleared all 22 sites without touching the baseline.
4. **Registered test asserting on a `knowledge-base/` error string trips `test-affected-kb-consumers`.** Asserting that `action.yml`'s `jump_hostkey_mismatch` output names `knowledge-base/engineering/operations/runbooks/bastion-host.md` in `bridge-run-bodies.test.sh` required declaring `AFFECTED_ACTIONS_CF_TUNNEL_SSH_BRIDGE_BRIDGE_RUN_BODIES_PATHS` in `scripts/lib/test-affected-paths.sh` (including `server.tf`).

## Solution

- Use `\$-` (single backslash before `$`) inside double-quoted bash regexes (or single-quoted regex literals), and verify the expanded string via `printf '%s\n'` plus a hyphenated-host mutation row (`G2-S3-6b`).
- Verify every flag in `WRAP_VAL_OPTS`/`WRAP_SHORT_VAL` takes a mandatory argument; never add GNU optional-argument flags to `i += 2` skip tables.
- Use `mktemp -d -t <prefix>.XXXXXX` and the canonical `assert_fixture_dir()` body (verified by `fixture-dir-operand-assert.test.sh` and `fixture-relative-assert.test.sh`).
- Run `test-affected-kb-consumers.test.sh` and `infra-config-gate.test.sh` locally before committing edits that cite `knowledge-base/` paths or modify workflow `trap`/`rm -f` cleanup lines.

## Session Errors

1. **Duplicate PR collision on #14023 (PR #14029 vs sibling PR #14028):** Sibling session created draft PR #14028 4 seconds before #14029; CTO ruled `vehicle=14028`, #14029 was held back untouched, and this session pivoted to disjoint prerequisite #13764.
2. **Cross-agent `RB2` failure in `bastion-host.md`:** Initial runbook edit included a commented `tfapply apply -refresh-only` command that tripped `test-jump-holder-gate.sh` `RB2`, and the first replacement (`terraform state pull`) violated J-a R3; fixed in Fix Round 1 to stay strictly read-only without dumping cleartext state JSON.
3. **Repo-global ratchets tripped on first combined run:** `fixture-relative-assert.test.sh` flagged 22 `mktemp-inherits` sites in `test-no-tofu-ssh.sh`, `test-affected-kb-consumers.test.sh` flagged `bastion-host.md` in `bridge-run-bodies.test.sh`, and CI `deploy-script-tests (4/4)` flagged `#7104 CARDINALITY PIN` in `infra-config-gate.test.sh` after upgrading `rm -f tfplan-repush.json` to `shred -u`; all three fixed and verified green.
4. **Stray untracked `./24` file in worktree root:** Flagged by `test-no-tofu-ssh.sh --untracked` during Fix Round 2; removed cleanly before commit.
5. **Fix-Round 1 regressions caught by targeted seats:** Double-quoted `\\$-` bash expansion in `P_J`, GNU optional-arg flags in `WRAP_VAL_OPTS`, `deq_applies` `j == head` blocking `bash -c 'terraform${IFS}apply'`, and `teardown.test.sh` `B6` vacuity under GNU bash `IFS` reset; all closed in Fix Round 2 and verified 0 P1 / 0 P2 / 0 P3.
