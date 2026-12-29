---
title: "R2 state move P3 pilot: a leak-free token mint path, and the runbook claims nobody measured"
date: 2026-12-14
category: integration-issues
module: infra/r2-state-move
tags: [r2, doppler, playwright, secrets, runbook, gh-run-log, merge-queue]
issue: 13199
---

# Learning: R2 state move P3 pilot (#13199)

The P3 pilot moved the privileged git-data-root-key Terraform state from the legacy Cloudflare account's R2
bucket to the Soleur account (merged 2026-12-14 at 0c08818; post-merge apply run 49184483539 succeeded;
receipt on #13199, issuecomment-7683540848). The model it proved is fence by revocation, copy and prove by
digest, rollback boundary by `state-meta`, never repoint (runbook:
`knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`). This note records what
the run taught beyond that model.

## Problem

1. Minting an R2 token yields an S3 key pair that Cloudflare shows once, on a dashboard success page. Every
   obvious way to move it into Doppler (copy from a screenshot, paste into a `doppler secrets set` argv,
   echo it) puts the secret into the transcript, the shell history or a process listing.
2. `gh run view <id> --log` prints each `run:` step's script source before its output, as lines carrying
   the ANSI sequence `ESC[36;1m`. A `grep` for a verdict token such as `verdict=ok` matched the script's own
   text (`echo "verdict=ok"`) as well as the real output line.
3. Runbook step 14 said the `doppler run clean --dry-run --all` would "list nothing". The real dry run listed
   about 200 fallback files from other projects, because `--all` covers every project on the workstation and
   `--no-fallback` only stops this runbook's own lines from writing new ones.
4. The agent proposed revoking `CF_API_TOKEN_R2_SOLEUR` as cleanup before grepping for its consumers. It is
   `var.cf_api_token_r2_soleur`, which every push apply of the web-platform root needs for the
   `cloudflare.r2_soleur` provider alias. A revoke would have broken the next apply.
5. Plans assumed the merge queue runs a reduced check set. It runs the full battery (ADR-276).
6. The receipt's `prd overwrite (UTC): 2026-12-13T23:01:30Z` was written from memory. `doppler activity
   --json` later showed the two keys written at 23:01:45.847Z and 23:01:46.750Z.

## Solution

**Leak-free mint.** Playwright `browser_run_code_unsafe` drives the dashboard, mints the token, reads the
access key id and secret off the success page inside the page context, and `fetch`es them as JSON to a
one-shot HTTP receiver bound to `127.0.0.1` (a short Python script in the session scratchpad). The receiver
accepts exactly one POST, shape-checks both values (lengths and character class), then pipes each value to
`doppler secrets set <NAME> -p <project> -c <config>` on **stdin**, never argv, and exits. The browser tool
returns only `ok`/`shape-fail`. A `prd` overwrite from a staging config pipes
`doppler secrets get <NAME> --plain -p <p> -c <src>` straight into `doppler secrets set <NAME> -p <p> -c prd`.
No value ever enters the transcript. The owner accepted this path for minting, revoking and deleting tokens,
each act on its own typed go.

**Run-log verdicts.** Drop echoed source before grepping:
`gh run view <id> --log | grep -v $'\e\\[36;1m' | grep -E 'verdict='` (or `grep -vF '36;1m'`).

**Runbook claims.** Step 14 now states the measured expectation: other projects' fallback files are listed,
and only a path naming `soleur-infra-privileged` or `prd_r2_move_13199` is a failure. Step 11 now says to
take the overwrite time from `doppler activity --json`.

## Key Insight

An expected-output line in a runbook is a claim about a command, and it gets the same treatment as any
other claim: run the command once before writing what it prints. The same goes for a cleanup proposal: a
token is not "temporary" until `git grep` over `apps/`, `infra/`, `.github/` and `scripts/` shows that
nothing reads it.

## Session Errors

1. **The first write into the session scratchpad failed (`No such file or directory`).** Recovery: `mkdir -p`
   the scratchpad, then retry. **Prevention:** create the scratchpad directory before the first redirect into it.
2. **`cleanup-merged` did not reap `.worktrees/postmerge-14068`.** It was an ad-hoc detached-HEAD worktree
   the previous session created, and the reaper only handles merged branches by design. Recovery: confirmed
   it was clean, then `git worktree remove`. **Prevention:** a session that creates a detached verification
   worktree removes it at the end of that verification; never count on `cleanup-merged` for it.
3. **#14104 still held the placeholder `<receipt dispatch UTC date + 30 days>` after P3 closed.** The runbook
   says the date is filled from the receipt, but no step did it. Recovery: filled it in as 2027-01-13 from run
   49184483539's `createdAt`. **Prevention:** P4's runbook receipt step edits the T+30 issue body and reads it
   back with `grep -c '<receipt'`, expecting 0.
4. **Runbook step 14's "dry run lists nothing" was never measured.** Recovery: corrected in the P4 PR.
   **Prevention:** every `Expected:` line in a runbook is pasted from a real run, or marked unmeasured.
5. **The agent proposed revoking CF_API_TOKEN_R2_SOLEUR before grepping its consumers.** Recovery: caught before
   any revoke ran; the token stays. **Prevention:** before proposing any revoke or delete of a credential, run
   `git grep -n <SECRET_NAME>` and its lower-case Terraform variable name, and quote the consumer list in the
   proposal (the per-item live check of `hr-bulk-delete-per-item-live-infra-role-check` applied to one token).
6. **A `gh run view --log` grep matched the echoed script source.** Recovery: filtered the `36;1m` lines.
   **Prevention:** routed as a postmerge Notes bullet.
7. **Plans assumed a reduced merge-queue check set.** Recovery: none needed; the full battery ran.
   **Prevention:** cite ADR-276 in plans that estimate merge time.
8. **The receipt's prd overwrite time was approximate.** Recovery: the runbook now records the measured
   times. **Prevention:** step 11 reads the time from `doppler activity --json`.

## Tags

category: integration-issues
module: infra/r2-state-move
