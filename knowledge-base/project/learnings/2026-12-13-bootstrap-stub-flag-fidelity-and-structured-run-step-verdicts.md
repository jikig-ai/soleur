---
title: "Bootstrap CLI stub flag fidelity, structured GHA step verdicts, and tri-state API absence checks"
date: 2026-12-13
category: best-practices
tags: [bootstrap, doppler, github-actions, testing, security, g1b, 10582]
module: apps/web-platform/infra/scripts
---

# Bootstrap CLI stub flag fidelity, structured GHA step verdicts, and tri-state API absence checks

## Context

During the 3-seat pre-merge review of G1b (`#10582`) PR-A (`apps/web-platform/infra/scripts/g1b-ssh-trio-bootstrap.sh` and `cf-access-deploy-token-mint.sh`), independent reviewers caught three silent runtime failure modes that all passed the initial 25/25 unit test suite because the test stubs were more permissive than the live CLIs and APIs.

## Root Causes

1. **Unverified vendor subcommand flags hidden behind permissive stubs and `|| true`:** `doppler configs tokens revoke` does not accept `--yes` (unlike `doppler secrets delete`). Passing `--yes` with `>/dev/null 2>&1 || true` caused live token revocation to fail silently while leaving prior Tier-B read tokens active. In addition, revoking prior tokens *before* minting and seeding all 4 GitHub environments would break live CI if a mid-sequence `gh secret set` failed.
2. **Grepping raw `gh run view --log` for step-summary text and `$GITHUB_OUTPUT` assignments:** `apply-web-platform-infra.yml` writes `**SSH stage:** ran` to `$GITHUB_STEP_SUMMARY` (absent from `gh run view --log`) and prints `echo "ssh_apply_skip=true" >> "$GITHUB_OUTPUT"` in the step script header, so `! grep -qF 'ssh_apply_skip=true'` rejects every real run. Omitting `--event push` on `gh run list` also allowed a `workflow_dispatch` run to shadow the push-apply run.
3. **Binary exit codes conflating API errors with resource absence:** `gh_env_has_secret()` returned `1` for both `gh api` failures (403/500/rate-limit) and confirmed absence of a secret, causing transient GitHub API errors to look like missing secrets and trigger live token rotation/revocation.

## Prevention

- Verify every vendor subcommand flag against `<cli> <subcmd> --help` before coding, never swallow revocation errors with `|| true`, and revoke prior credentials only **after** all target consumers hold the replacement credential.
- Make PATH-shimmed CLI stubs in `*.test.sh` validate exact flag sets and exit `64` (logged to `refused.log`) on any unmodeled flag, paired with a positive control proving a disallowed flag (such as `--yes` on `doppler configs tokens revoke`) is caught.
- Verify GitHub Actions workflow stage outcomes via structured `gh run view <id> --json conclusion,jobs` step conclusions (plus `--event push` when querying push-apply runs) rather than grepping raw logs.
- Use tri-state return codes (`0` present, `1` confirmed absent, `2` API error) for every existence check that gates destructive or credential-rotating actions, failing closed on `2`.
