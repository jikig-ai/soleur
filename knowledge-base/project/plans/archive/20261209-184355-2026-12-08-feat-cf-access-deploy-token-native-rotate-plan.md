---
title: "feat(infra): native Cloudflare /rotate mode for the deploy Access service token"
date: 2026-12-08
slug: cf-access-deploy-token-native-rotate
branch: feat-one-shot-9294-cf-access-native-rotate
issue: 9294
type: feat
priority: p2
domain: engineering
brand_survival_threshold: aggregate pattern
requires_cpo_signoff: false
lane: cross-domain
---

# feat(infra): native Cloudflare /rotate mode for the deploy Access service token

## Enhancement Summary

**Deepened on:** 2026-12-08
**Sections enhanced:** Script design, Runbook, Phase 1 tests, Guard Contract, Acceptance Criteria, Test Scenarios, Dependencies and Risks.
**Agents used (all sonnet):** security-sentinel, learnings-researcher, test-design-reviewer, plus the CTO agent for rulings Q3 and Q4. Gates run mechanically and passed: user-brand impact, observability, encryption posture, guard contract (`lint-guard-contract.py`), scope check, PAT-shaped variable sweep (no hits), cited rule ids (all active or migrated), cited PRs and issues (all resolved live).

### Key improvements

1. The signal-ignore trap now arms before the POST (not after) and covers QUIT; Doppler calls are bounded by `timeout -s KILL`, and the runbook says to stop a running apply only with `kill -9` (security finding 1).
2. Recovery text is keyed on `cause=` (`write-refused`, `readback-failed`, `digest-mismatch`), because "the new secret exists nowhere" was false for two of the three (security finding 2); post-POST secret validation no longer discards a freshly rotated secret on a header-alphabet check (finding 3).
3. An apply-mode write probe on both holders runs before the one-shot POST (CTO Q3), so a missing Doppler write grant surfaces before the secret exists only in memory.
4. The runbook now specifies how to stage the account-wide Service Tokens Edit token safely, a pinned no-print copy recipe that the suite runs, and a verifiable revoke.
5. The suite design gains a pinned clock for boundary rows, an exact two-holder stub allowlist, a recording `jq` shim, signal rows with a negative control, per-row messages and landing proofs for Guard 1, and instrument controls; the byte-for-byte first-mint claim is replaced by pinned deltas.

### New considerations

- No ruling here needed the operator; Q3 and Q4 are recorded in `decision-challenges.md` (Q3 flips to option B if a same-value Doppler write turns out to fire a sync or webhook, which was not verifiable read-only).
- Learnings worth carrying into work: run the suite under the CI interpreter, drain stdin in refusing stubs, give a guard's self-test both answers for every input, and run the repo-global ratchets by name after each registration edit (see References).

Spec lacks valid lane: - defaulted to cross-domain (TR2 fail-closed).

Ref #9294 (do NOT close it; the PR body uses `Ref #9294`, never `Closes`). Draft PR: #13756.

## Overview

The deploy webhook is reached through Cloudflare Access with one service token (`github-actions-deploy`, id
`1755f023-7f9b-456b-90ca-97ce27d3420e`, committed as `local.deploy_service_token_ids` in
`apps/web-platform/infra/tunnel.tf`). Its pair lives only in the two Tier-B Doppler holders
`soleur-infra-privileged/prd` and `soleur-deploy-channel/prd`. Today the only documented way to rotate it is a
two-PR sequence that swaps the token id (admit both, switch the secrets, drop the old id), each PR carrying
`[ack-deploy-policy]`, with a window in which consumers can hold a pair the policy still denies.

This plan salvages, by hand onto current `origin/main`, the native overlap rotation that an uncommitted WIP
(`/tmp/claude-1000/s/515299428477/scratchpad/wip-9294/salvage.patch`) built: Cloudflare's
`POST /accounts/{account_id}/access/service_tokens/{service_token_id}/rotate`. The token id and client id stay;
only the client secret changes; the previous secret keeps working until a caller-chosen time
(`previous_client_secret_expires_at`). So `local.deploy_service_token_ids` and the deploy Access policy do not
change and no `[ack-deploy-policy]` PR is involved. The rotation RUN itself is an operator go and is out of scope.

Binding CTO rulings (2026-12-08, recorded as rows in `decision-challenges.md`, not re-litigated): salvage `/rotate`
as its own PR and rotate through it; take only the four WIP files; add whatever census rows and ADR lines the
census needs and re-date the four `cf-access-deploy-token-mint` fuse rows; the `tunnel.tf` comment edit must be
a no-op apply; never recreate a trio name in `soleur/prd_terraform` or as a GitHub Actions secret; merge AFTER
#13751 and by 2026-12-12.

## Research Reconciliation — Spec vs. Codebase

| Claim in the brief / WIP | Reality (verified 2026-12-08 against `origin/main` 350ec081bb) | Plan response |
|---|---|---|
| The patch covers four files and "re-apply by hand, never `git apply` blindly" | `salvage.patch` has exactly four `diff --git` headers (test, mint script, `tunnel.tf`, runbook). Base blobs: mint script `9757782f8d` and `tunnel.tf` `265f7fd77b` are byte-identical to `origin/main`; the runbook base `cb9fe98c0f` differs from main `39abec169b` only by additive content (a "Names-only absence check" section and one `Secrets:` line in Key Details), so its three hunks land without conflict. | Re-apply the four files by hand (copy each hunk's intent), then review the diff against `origin/main` file by file. A throwaway scratch worktree proved the patch is behaviourally sound on today's main (rotate test 35 passed; existing mint test 35 passed; deploy-access-token-forget 215 passed; first-run-log 169 passed; guard-vacuity-floor 32 passed; no gitleaks hit). |
| "Drop the WIP's server.tf, webhook-dual-secret-render, ship-deploy-pipeline-fix-gate and suite-*.tsv hunks; verify hunk by hunk" | None of those four is in `salvage.patch` (it carries none of their hunks), so nothing needs cutting from it. Their merged equivalents are on main from #13382 (`1d4a2c6025`): `server.tf` carries `webhook_secret_generation = "0"` and credential-free trigger renders; `apps/web-platform/infra/webhook-dual-secret-render.test.sh` and `plugins/soleur/test/ship-deploy-pipeline-fix-gate.test.ts` exist; the infra `suite-*.tsv` files hold the #13382 rows. The WIP worktree they came from is not on disk (the only 9294 worktree is `.claude/worktrees/feat-9294-rotation-prep`, #13382 itself, already merged). | Take none of them. The ONE suite-registry change this PR needs is new and is not a salvaged hunk: the new test file needs one row in each infra `suite-*.tsv` (precedent #13671, #13382). |
| "Expect the census to go red otherwise" | Measured on the patched tree: `tests/scripts/test-trio-baseline-census.sh` is red at live T1 only, because `cf-access-deploy-token-rotate.test.sh` computes tier-a for `CF_ACCESS_CLIENT_ID`/`CF_ACCESS_CLIENT_SECRET`. Bisected: the only trigger is the two stub-log lines `printf 'doppler %s\n' "$*"`; with them renamed the file has NO key (exempt `.test.sh` class), so no baseline rows and no `@allow` are needed. The ratchet admits a NEW key only through an `@allow` reserved at the merge-base by an earlier baseline/ADR-only PR, and a new tier-a row also contradicts the baseline's zero-tier-a terminal state. | CTO F2: rename the two log literals; zero new rows, zero `@allow`, zero `Allow:` lines. |
| "re-date the four `cf-access-deploy-token-mint` fuse rows that expire 2026-12-15" | The ratchet admits an expiry extension only with an ADR-241 `Re-date: <date> ... Ruled by <owner>` line in a diff that touches ONLY `tests/scripts/trio-baseline.tsv` and ADR-241 (census mutants m26/m26b prove a code file or a plan doc in the same diff reds T4). | CTO F1: a sibling baseline/ADR-only PR-0 carries the re-date and the ADR-241 entry; it merges before this PR. See Phase 0. |
| WIP comment: "Cloudflare's documented overlap window is one hour to thirty days" | Context7 plus the rotate page: the API takes any RFC 3339 `previous_client_secret_expires_at` and states no minimum or maximum; 1 hour to 30 days is only the DASHBOARD grace choice (changelog 2026-08-25). Omitting the field revokes the previous secret immediately. A token reported leaked cannot have a future grace. | CTO F4: keep the local 1h..30d check as the script's own policy, reword the comment, always require `--expires-at`. |
| WIP: "a partial write is convergent: both old and new secrets are accepted until expiry" | True only when the first holder already took the new secret. Cloudflare keeps ONE previous secret, so a second `/rotate` revokes the original old secret at once. If the first write fails the new secret exists nowhere (process memory only) and re-running `--rotate-secret` makes the lost secret the "previous" one while both holders still hold the revoked original. | CTO F3: ship the WIP behaviour, add a hazard banner, document both recoveries and the leaked-token fallback in the runbook. No new converge mode (scope). |
| "The tunnel.tf comment edit fires an apply on merge; it must be a no-op" | `apply-web-platform-infra.yml` runs `deploy_policy_gate` from `tests/scripts/lib/deploy-policy-gate.sh` over three jq counters in `tests/scripts/lib/destroy-guard-filter-web-platform.jq`. A comment-only change plans as `["no-op"]` for every gated address: `deploy_policy_changes` (non-no-op gated entries, +1 if the deploy policy is absent from the plan) reads 0; `deploy_policy_unsafe` (a planned include list that differs from the committed one, or any create/delete/forget/replace) reads 0; `access_token_stray_forgets` reads 0. The committed-ids reader needs exactly ONE non-comment line matching `^\s*deploy_service_token_ids\s*=`; the hunk leaves that line (tunnel.tf:195) untouched and adds no comment line that starts with that token. | Confirmed from the gate logic; AC verifies on the merge run's plan counters (post-merge). |
| "Must merge AFTER the inngest-host-replace hygiene PR (#13751)" | #13751 (`feat-one-shot-inngest-replace-hygiene`) is an open draft with no changed files yet, so there is no textual overlap to check today. | Merge-order constraint only; re-check overlap when it gains files. |
| Collision pre-check for #9294 | One hit: #13756, which is THIS branch's own draft PR. No foreign `proc.sh` rows. | None. |

## Research Insights

**Premise Validation.** #9294 is open (the issue is a long-running umbrella, so `Ref`, not `Closes`). #13751 is open
and draft. The cited paths exist on `origin/main` (mint script, `tunnel.tf`, runbook, `trio-baseline.tsv`, ADR-241,
the deploy-policy gate). The ADR corpus does not contradict the mechanism: ADR-241 never states "two PRs" (only the
`tunnel.tf` comment and the runbook do), and the token being a non-Terraform resource is ADR-241 D10 / ADR-329
(`removed { destroy = false }`), which `/rotate` respects: it never re-declares or replaces the token.

**Cloudflare `/rotate` semantics (Context7 `/websites/developers_cloudflare_api` and `/cloudflare/cloudflare-docs`,
plus the rotate reference page, 2026-12-08).**

- `POST /accounts/{account_id}/access/service_tokens/{service_token_id}/rotate`; optional body
  `previous_client_secret_expires_at` (format `date-time`; the page does not say RFC 3339 or the `Z` suffix is
  mandatory, the docs example uses `2030-01-01T00:00:00Z`).
- Omitted body field = the previous secret expires immediately. The field can be changed after rotation by updating
  the token (extend, or move into the past to invalidate).
- Response envelope `success/errors/messages/result`; `result` fields `id`, `client_id`, `client_secret`,
  `duration`, `enabled`, `name`, `tags`. The client id is unchanged by rotation; the new `client_secret` is only
  ever returned in this response.
- No documented minimum or maximum for the expiry; 1 hour to 30 days is the dashboard grace choice only.
- A token reported as leaked cannot have a future grace period; its previous secret is discarded at once.
- `GET .../service_tokens/{id}` (used by the script's target check) is the standard read endpoint and returns the
  same `id`, `name`, `client_id`.
- Verified CLI form, if ever needed in the runbook: `cf zero-trust access service-tokens rotate
  --previous-client-secret-expires-at <RFC3339>` (docs: cloudflare-one/access-controls/service-credentials/service-tokens).

**Property List (Phase 0.6b).**

1. The deploy Access secret can be replaced with the token id, client id, committed id list and Access policy unchanged.
2. The old secret keeps authenticating until a chosen time, so the two non-transactional Doppler writes never open a window in which the holders carry a pair Access denies.
3. A rotation writes only the changed value (`CF_ACCESS_CLIENT_SECRET`) and only to the two surviving Tier-B holders; no value is ever printed; both writes are digest-verified.
4. The routine procedure is documented as the native path, with the two-PR id swap kept only for a new token id.
5. The census, the pipe-guard, the suite registry and the deploy-policy gate stay green, and no trio name reappears in `soleur/prd_terraform` or as a GitHub Actions secret.

**Cut List (Phase 0.6b).** Mechanisms the ask names that an existing mechanism already covers:

- A converge/resume mode for partial writes: NOT built (CTO F3). Property 2 holds for the failure the script can
  recover from; the other case is covered by a documented re-run and the delete-and-remint fallback.
- New baseline rows and `@allow` lines for the new test: NOT built (CTO F2); renaming two log literals removes the key.
- Re-dating inside this PR: NOT possible (the lane is baseline/ADR-only); moves to sibling PR-0.
- The WIP's `server.tf`, dual-secret-render, ship-gate and `suite-*.tsv` hunks: superseded by #13382, not in the patch.
- A second source of the token id: the script hard-codes the id (WIP). It is kept because the script must refuse
  a token it cannot identify, but a parity guard ties it to `tunnel.tf` (Guard 1).

**Measured baselines (scratch worktree = `origin/main` + the patch, committed).** Census: 652 passed, 1 failed (live
T1, the two new keys). `.claude/hooks/grep-q-pipe-guard.test.sh`: RED with two lines (an unlisted pair
`cf-access-deploy-token-rotate.test.sh | doppler`, and `437` derived triples against `PJ_TRIPLES=436`); it was
GREEN while the new file was untracked, so run it on a COMMITTED tree. `guard-vacuity-floor.test.sh` 32/32 green
without any `PROMOTED_FILES` edit. S4 argv-bearer sweep: only the expected instrument self-test line fails;
no S4 floor moves (the rotate call reuses the one `http()` wrapper's `bc_curl`). ShellCheck: the two SC2100 findings in
`write_doppler` pre-exist on main; the patch adds none. The rotate suite takes about 12 s wall time (too slow for a
preflight Check 10 probe, so the Observability probe below is a different command).

**Institutional learnings applied** (all under `knowledge-base/project/learnings/`):

- `2026-11-29-the-mutant-text-that-proved-my-fix-was-itself-a-credential-read-to-the-census.md` and
  `2026-12-02-the-fix-commits-reintroduced-the-classes-they-closed-and-the-rollback-op-only-re-armed-the-defect.md`:
  a quoted `doppler ...` string in a test, comment or notice is read by the census as a credential read; keep such
  shapes out of the new test and re-run the census on every commit.
- `2026-12-01-draft-ci-hid-three-ratchets-and-a-generated-header-cost-three-merge-conflicts.md`: draft CI skips the
  scripts shards; run `.claude/hooks/grep-q-pipe-guard.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh`
  and `scripts/test-affected-kb-consumers.test.sh` by name before ready; a new `.sh` suite is exactly what trips them.
- `2026-12-04-taking-mains-copy-of-a-generated-table-dropped-this-branchs-rows.md`: for the generated shard tables take
  main's copy, then add this branch's rows, and keep main's `# generated-at=` header.
- `2026-10-12-a-text-pipe-derivation-read-an-annotation-echo-as-a-pipe-and-a-stub-drain-called-a-binary-its-sandbox-lacked.md`:
  the producer-join guard derives (suite, stubbed verb, producer) triples from text; a new triple needs a row and a deliberate `PJ_TRIPLES` bump.
- `2026-10-14-my-stubs-checked-the-shape-of-argv-and-never-the-value-and-a-glob-registered-suite-degrades-the-affected-gate.md`
  and `2026-10-22-a-stub-refusal-the-sut-swallows-and-a-ruling-whose-flip-clause-fired.md`: stubs must refuse a
  contract violation (exit 64 plus a refused-log asserted empty) and the script under test must not swallow the refusal.
- `2026-11-27-five-ci-red-classes-surfaced-by-one-merge-jq17-pool-flush-literal-names.md`: the mint script is a
  bearer-curl user kept in the S4 manifest; do not discard `bc_curl` stderr; jq must work on CI's 1.7.1.
- `2026-11-20-the-plan-gate-fixture-was-a-shape-the-provider-never-emits-and-a-per-shape-guard-lost-to-five-siblings.md`:
  the deploy-policy gate; judge it on shapes the provider really emits (a no-op plan), not a hand-made fixture.

## Problem Statement / Motivation

The deploy Access token is the one credential of the deploy-channel trio that still rotates through a two-PR,
two-policy-apply sequence, with a mixed-pair outage window and an `[ack-deploy-policy]` dance, while the credential
sits inside the #9294 "rotate after de-shaping" tail. Cloudflare now offers native overlap rotation. Using it makes
the routine rotation a single owner-named command plus a canary, leaves the Access policy untouched, and removes
the window. The two-PR id swap stays as the documented fallback when a NEW token id is unavoidable (a re-mint after
a leak or a disaster).

## Proposed Solution

Four salvaged files plus the registrations they force, in two PRs:

- **This PR (#13756):** mint script `--rotate-secret` mode (with the CTO F3 banner and the F4 comment fix), new
  stub test (log literals renamed per F2, plus the Guard 1 parity row), runbook, `tunnel.tf` comment,
  one `PRODUCER_JOIN` row + `PJ_TRIPLES` bump in the pipe-guard suite, one row in each infra `suite-*.tsv`.
- **PR-0 (sibling, baseline/ADR-only):** the four-row re-date and the ADR-241 entry. Merges first.

### Script design (mint script, `--rotate-secret`)

Modes are disjoint: default = first mint (unchanged behaviour, only the `token-exists` refusal message now points at
`--rotate-secret`); `--rotate-secret --expires-at <RFC3339Z> [--apply]` = rotation, default dry-run.

Rotation order (all reads and checks before the one-shot POST): parse args (a repeated flag, an unknown flag, or
`--expires-at` without `--rotate-secret` exits 2) -> tool check (`doppler jq curl sha256sum date`) -> refuse an
ambient `CF_API_TOKEN` -> trap -> `discover_holders` (names listing of both holders; the `prd_terraform` listing is
mint-mode only) -> `validate_expiry` (strict `YYYY-MM-DDTHH:MM:SSZ`, a real instant, 1 hour <= delta <= 30 days;
script policy, not an API limit) -> `read_rotate_token` (`CF_API_TOKEN_ACCESS_ROTATE` or its `_NEXT` stage in
`soleur-infra-privileged/prd`; both present refuses) -> `read_current_pair` (both Tier-B holders read, byte-equal,
header-safe) -> `check_rotate_target` (GET the committed UUID; require `success`, same id, name `github-actions-deploy`,
`enabled` not false, and `client_id` equal to the holders' client id) -> dry run stops here and prints
`would-write ... names=CF_ACCESS_CLIENT_SECRET` per holder -> `rotate_service_token` (POST `/rotate` with body exactly
`{"previous_client_secret_expires_at": "<expiry>"}`; refuse on a changed id/name/client id, a missing or unusable secret,
or a secret equal to the current one) -> `write_all` (privileged holder first, deploy-channel second, digest readback
each) -> `verdict=ok action=rotate-secret token_id=<uuid> written=2 expires_at=<ts>`. Output never carries a client
id, a secret or the API token.

Hardening added by plan review (Kieran findings 1, 5, 8; mechanical, no ruling needed):

- Apply mode only (CTO Q3): after every read and check and before the signal-ignore trap, a write probe does an idempotent
  same-value write of `CF_ACCESS_CLIENT_SECRET` with the digest readback on the privileged holder, then the deploy-channel
  holder (same helper and `timeout -s KILL 60` as `write_all`, nothing printed); a failed or mismatching probe aborts with a
  named `reason=` and nothing is POSTed. The dry run does not probe, so apply-mode writes are four (two probe lines before the
  POST, two real writes after) and `written=` still lists only the post-POST writes. No `_PREV` name is staged (CTO Q4).
- Right before the POST (after every read and check has passed) the script runs `trap '' INT TERM HUP QUIT` and keeps it
  through `write_all`, so a signal during the POST or between the POST and the two writes cannot discard the only copy of
  the new secret (the `EXIT` cleanup trap stays). Because an ignored signal is inherited by `doppler`, each Doppler call in
  `write_all` runs under `timeout -s KILL 60`, and the runbook says to stop a running `--apply` only with `kill -9` from another terminal.
- The `rotate-failed` and `rotate-response-invalid` refusals no longer say "nothing was written"; they say a rotation
  MAY have occurred (a timeout or 5xx can follow a server-side rotate) and point at the runbook's partial-write section.
- `write_all` prints recovery text keyed on `cause=` (deepen-plan security finding 2), not on `written=` alone:
  `write-refused` (the set itself failed, holder 1 untouched) -> "the new secret is probably lost; the original is still
  accepted until the previous-secret expiry; follow the runbook banner path"; `readback-failed` -> "holder 1 probably holds
  the new secret; compare the holders by digest, canary holder 1's pair, then converge holder 2 from holder 1";
  `digest-mismatch` -> "holder 1 holds a wrong value; restore it from holder 2, then re-run"; any cause with `written=`
  non-empty -> "converge the failed holder from the written one". Tests assert each text separately, and that a re-run
  after `readback-failed` refuses as `current-pair-skewed`.
- After the POST the new secret is validated only as non-empty, single-line and free of control characters (all the Doppler
  stdin sink needs), not against the request-header alphabet: the script writes first, then warns if the value is not
  header-safe. Every post-POST refusal says "rotation occurred; the new secret was not stored".
- The four `<<< "$HTTP_BODY"` here-strings become `printf '%s' "$HTTP_BODY" | jq ...` (a here-string uses a temp file on bash < 5.1).
- `validate_expiry` adds a round-trip check (`date -u -d "$X" +%Y-%m-%dT%H:%M:%SZ` equals `$X`) and the tool check
  refuses with a clear `missing-gnu-date` reason when `date -d` is unavailable.
- The holders' client id reaches `jq` through a per-command environment prefix (`CID="$CURRENT_ID" jq ... '$ENV.CID'`, no `export`), not `--arg`, so it never sits in a process argv; the suite proves it with a recording `jq` PATH shim and a mutant that restores `--arg cid`.

The banner (CTO F3, new relative to the WIP) is one line printed in both dry-run and apply, in the same
`<script> <word>=...` register as the existing verdict lines, naming the hazard: Cloudflare keeps one previous
secret, so a second rotation revokes the first secret at once; converge a partial write instead of re-running.

### Runbook (Cloudflare service-token rotation)

Make `/rotate` the routine path (stage the short-lived scoped token, dry run, owner-authorized apply, revoke the
token, canary while the overlap is open, probe the old pair denied after expiry); keep the two-PR id swap as the
fallback for a NEW token id; and add what the WIP lacks, per CTO F3/F4 and the risk list:

1. **One-previous-secret hazard** paragraph.
1b. **Staging the rotation token safely** (deepen-plan security finding 5): the loader exports every name of
   `soleur-infra-privileged/prd` to every Tier-B job, and `CF_API_TOKEN_ACCESS_ROTATE` (Service Tokens Edit) can rotate or
   delete any Access service token in the account. The runbook therefore requires: a Cloudflare `expires_on` of about 2 hours
   and a client-IP restriction at mint; staging with `read -rs` piped to `doppler secrets set NAME --silent --no-interactive`
   with output discarded (never argv, never a `!` prefix); no Tier-B workflow dispatched while it is staged; and a verifiable
   revoke (the Cloudflare token deleted, and a names-only listing of the holder showing neither `CF_API_TOKEN_ACCESS_ROTATE`
   nor its `_NEXT`).
2. **Partial-write recovery:** `written=` non-empty -> copy the holder-1 value to holder 2 through a no-print pipe
   and re-verify (an owner-named command; the recipe is pinned in the runbook with `set -o pipefail`, an empty-value guard, the
   setter's output discarded, and a digest compare of both holders that prints only `equal` or `differ`, because a failed
   get piped into a set would blank the deploy-channel secret, and an un-silenced set prints values); `written=` empty and `cause` not `digest-mismatch` -> re-run only when no deploy is in flight and accept
   the seconds-long window until the next successful write, because the re-run revokes the original secret at once;
   `written=` empty with `cause=digest-mismatch` (holder 1 now holds a wrong value, so a re-run refuses as
   `current-pair-skewed`) -> first restore holder 1 from holder 2 through the same no-print pipe, then re-run;
   if that run also fails to write, both holders carry a dead secret and the last resort is the existing
   delete-and-remint path (new token id, so the two-PR swap).
3. **Leaked-token fallback** (a heading distinct from the existing `Leak response (follow-through exit 5)` heading so that anchor stays unique): not a case for this script (it refuses an expiry under 1 hour and a leaked token takes no
   grace); point to the delete-and-remint fallback (item 2's last resort) instead of repeating its steps: it changes the
   token id, so it is the two-PR swap with `[ack-deploy-policy]`. That fallback is written once, in the runbook's existing
   id-swap section, and items 2 and 3 link to it.
4. **Expiry wording:** the 1h..30d bounds are the script's policy mirroring the dashboard; omitting an expiry in a
   direct API call revokes immediately.
5. State plainly that merging this PR does not run a rotation; a rotation is its own operator go (`--apply` is not delegable).
6. Verification section: the owner-named canary/probe (the WIP's rewrite of the old "trigger `web-platform-release.yml`" paragraph stays).

Keep literal `doppler secrets get`/`doppler run` shapes out of any file the census scans as code; the runbook is
non-code under `knowledge-base/` so the no-print copy recipe may name them, but the recipe takes the value through
a pipe and never prints it.

## Implementation Phases

### Phase 0 — PR-0: baseline/ADR-only re-date (sibling branch, merges first)

Separate worktree off `origin/main` (e.g. `feat-one-shot-9294-trio-redate`), touching ONLY
`tests/scripts/trio-baseline.tsv` and ADR-241:

- Change the four expiries (`cf-access-deploy-token-mint.test.sh` x2, `scripts/cf-access-deploy-token-mint.sh` x2)
  from `2026-12-15` to `2027-01-31` (CTO F1; under `MAX_EXPIRY` 2027-03-31). Update the baseline header's
  "CURRENT STATE" sentence only if its wording names the date (it does not today).
- ADR-241: one Amendment-log bullet and a short dated entry (about five lines, status unchanged: the deploy Access pair rotates through Cloudflare's native `/rotate`, token id and policy unchanged, the two-PR id swap is the fallback for a new token id; links #13756),
  and exactly one line `Re-date: 2027-01-31 <reason: rotation machinery, not migration residue; the three argv-bearer rows stay with #13102>. Ruled by CTO agent, 2026-12-08.`
- The three argv-bearer rows sharing the 2026-12-15 expiry are out of scope (they belong to #13102).
- Verify: `bash tests/scripts/test-trio-baseline-census.sh` green on that branch with `TRIO_BASE_REF=origin/main`; the diff is exactly those two files.
- Deadline: merged before 2026-12-15 (after that, T3 is hard-red on any blocking event touching a row's file, including this PR).

### Phase 1 — Tests first (`cq-write-failing-tests-before`)

Create `apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh` from the WIP's intent (PATH stubs for `curl`,
`doppler`, `gh`; synthetic credentials; per-case store; unmodeled calls refused with exit 64 and a refused-log asserted
empty at the end; no credential value in any output or recorded argv; `MIN_CASES` floor reported by `printf` + `exit 1`
outside the helpers; an instrument self-test) with these changes against the WIP:

- the two doppler-stub log lines become `printf 'dp %s\n' "$*"` (CTO F2), the assertions that scan `argv.log`/`refused.log` follow;
- add ONE Guard 1 parity row (the script's `DEPLOY_TOKEN_UUID` is a member of the list that `deploy_policy_committed_ids` parses from `tunnel.tf`; zero parsed ids fails), reusing the committed reader, plus a row that the rotate reader refuses when both `CF_API_TOKEN_ACCESS_ROTATE` and its `_NEXT` exist (CTO Q2: `read_rotate_token` stays a separate copy of `read_mint_token`, which is untouched);
- add a banner row (dry-run and apply both print the hazard line) and a `--rotate-secret` without `--expires-at` usage row;
- relabel the WIP's `badexp` row as "a repeated `--expires-at` exits 2" (`run()` already supplies a valid expiry, so the row can only prove the duplicate-flag refusal; the separate `malformed` row covers a malformed value);
- add the rows the WIP lacks (Kieran finding 2; measured: mutating `delta > 2592000` and `delta < 3600` and removing the name check each left the suite green): an expiry of +30 minutes, +31 days, and exactly +1 hour and +30 days (boundary accepted); a renamed token on the GET and a renamed token in the rotate response;
- add rows for the new hardening: per-case recovery text (`written=` empty vs non-empty vs `digest-mismatch`), the `rotate-failed` wording ("may have occurred"), the round-trip date check;
- replace `! has 'CF_ACCESS_CLIENT_ID,'` with an exact assertion of the `names=CF_ACCESS_CLIENT_SECRET` line;
- deepen-plan test-design additions (a PATH `date` wrapper pins `date -u +%s` to a `FAKE_NOW`, never asserting on the live clock): boundary rows at 3599 s (refused), 3600 s (accepted), 2592000 s (accepted), 2592001 s (refused); an in-window `T24:00:00Z` row asserting `reason=expiry-invalid`; a mode where `date -d` fails asserting `missing-gnu-date`; `run()` parametrised by expiry;
- the stub allowlists the exact `(project, config)` pair per verb (list, get, set on the two Tier-B holders only; anything else exit 64 plus a `refused.log` line); assert `argv.log` never contains `prd_terraform` in a rotate run, the sorted `writes.log` equals the two expected holders twice on apply (probe plus real) and is empty on a failed-probe abort and is a subset of them in every partial case, and the dry run prints exactly two `would-write` lines;
- every Guard 1 row asserts its own message (`on 0 line(s)`, `on 2 line(s)`, `constant missing`), each mutation helper proves its edit landed, the decoy comment sits BEFORE the constant in one row and AFTER it in another, one row changes the last hex digit (kills a prefix or glob test), and a real-file pass row plus harness row (b) are the positive controls; harness row (a) is replaced by testing the case-count floor as a function with a synthetic counter (no nested 12 s suite run, no recursion);
- parse and branch rows the WIP lacks: `--expires-at=<v>` form, `--expires-at` with no value, repeated `--apply` and repeated `--rotate-secret`; HTTP 200 with `success:false` on the GET and on the POST; an `id` mismatch in the POST response; a secret outside the header alphabet (must still be written); a staged rotation token that is unreadable or malformed; the first holder's pair unreadable; a pair containing a newline; a digest mismatch on the SECOND holder; `date` missing from the tool list; mint-mode `ambient-token-present` and a mint-mode dry run free of `/rotate`; delete the unreachable `MINTED_ID != CURRENT_ID` branch;
- signal rows: the doppler stub signals the script PID (not `kill 0`) on its first secret write, looped over INT, TERM and HUP, under `set -m`; a second row blocks the stub curl during the POST; a negative row signals at the first GET and expects rc 130 or 143 with no POST; a mutant that deletes the trap line must go red;
- instrument controls: a planted-value control for the leak scan, an unmodeled-call control for the refused-log check, every run directory must hold a non-empty `out`, stubs drain stdin before refusing, and the suite is also run under the CI interpreter and with `env -i` and SIGPIPE ignored;
- the PR body lists which rows were already green at the RED run and why each is acceptable (`badexp`/`badarg`, `xtrace`, the end-of-suite scans), and the `--rotate-secret` usage row asserts the NEW usage text so it reds;
- replace, do not append beside, the WIP's `part-first` and `part-second` assertions of "Both old and new secrets remain accepted";
- set `MIN_CASES` to the exact case count (the sibling mint suite does the same), so deleting any row, including the parity rows, fails the suite.
Run it RED against the unmodified script (the rotate mode does not exist yet), then implement.

### Phase 2 — Script

Hand-apply the rotate hunks to `scripts/cf-access-deploy-token-mint.sh` (header, constants, `parse_args`,
`validate_expiry`, `read_rotate_token`, `read_pair`, `read_current_pair`, `check_rotate_target`, `rotate_service_token`,
`write_all` rotate branch, `main`), then: reword the expiry comment per F4; add the F3 banner; keep the
`token-exists` message change. Do not touch the first-mint behaviour or its test.

### Phase 3 — `tunnel.tf` comment

Hand-apply the comment-only hunk (the `local.deploy_service_token_ids` comment and the in-locals comment). Do not touch
line 195 (`deploy_service_token_ids = [...]`); no new comment line may begin with `deploy_service_token_ids`; `terraform fmt -check`.

### Phase 4 — Runbook

Hand-apply the three WIP hunks onto main's version of the runbook (which also carries the Names-only absence check and
Webhook HMAC sections the WIP base lacked), plus the F3/F4 additions above. Keep the `#leak-response-follow-through-exit-5`
anchor and the `#names-only-absence-check-13587` anchor intact (other files link them:
`scripts/lib/test-affected-paths.sh` pins the runbook path).

### Phase 5 — Registrations

- `.claude/hooks/grep-q-pipe-guard.test.sh`: add `'apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh | doppler | drains | 1 | secrets set'`
  beside the mint suite's row; bump `PJ_TRIPLES` 436 -> 437 (recompute on the committed tree once the `date` and `jq` shims exist; they may add triples) and extend its trailing note; verify with the recompute snippet
  in that file's header on a COMMITTED tree. (Measured on the scratch tree: exactly one new triple, `doppler`; the `gh` stub adds none.)
- `apps/web-platform/infra/suite-durations.tsv`: `apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh<TAB>4000<TAB>floor`;
  `apps/web-platform/infra/suite-shard-legs.tsv`: one row with the leg `python3 scripts/regenerate-shard-manifest.py --group infra --incremental`
  (no `--write`) places the new suite on (CTO F5; take main's copy of both tables, keep main's `# generated-at=`, then add the row);
  re-run the dry run and expect `1 new` to become `0 new`.
- Do NOT edit `tests/scripts/trio-baseline.tsv` or ADR-241 in this PR (that is PR-0, and the baseline/ADR lanes are diff-scoped).

### Phase 6 — Full verification on a committed tree

Census, pipe-guard, fixture-relative-assert, affected-kb-consumers, the S4 argv-bearer sweep, `guard-vacuity-floor`,
`test-deploy-access-token-forget.sh`, `test-all-weight-drift.test.sh`, shellcheck on the two scripts (no NEW finding
beyond the two pre-existing SC2100), `terraform fmt -check` on `tunnel.tf`, markdownlint on the runbook.

## Files to Edit

- `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh`
- `apps/web-platform/infra/tunnel.tf` (comment lines only)
- `knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md`
- `.claude/hooks/grep-q-pipe-guard.test.sh` (one `PRODUCER_JOIN` row, `PJ_TRIPLES`)
- `apps/web-platform/infra/suite-durations.tsv`, `apps/web-platform/infra/suite-shard-legs.tsv` (one row each)
- PR-0 only: `tests/scripts/trio-baseline.tsv`, `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md`

## Files to Create

- `apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh` (executable)
- `knowledge-base/project/specs/feat-one-shot-9294-cf-access-native-rotate/decision-challenges.md` and `tasks.md` (planning artifacts)

All paths verified to exist on `origin/main` (or listed as new) with `git ls-tree`; no glob is prescribed.

## Open Code-Review Overlap

None. `gh issue list --label code-review --state open` (200 issues) was searched for the mint script, its test,
`tunnel.tf`, the runbook, `trio-baseline.tsv`, ADR-241 and `suite-shard-legs.tsv`; no body names any of them.

## Architecture Decision (ADR/C4)

### ADR

The decision (routine deploy Access rotation moves from the two-PR id swap to native overlap `/rotate`) is recorded
as a dated ADR-241 amendment entry, and it ships in PR-0, a deliverable of THIS plan, never a deferred issue. The
ADR file is the one the census already ties the rotation machinery to (`Re-date` / `Allow` lines live there). No new
ADR number is needed (an amendment to ADR-241, with no ordinal to collide on). The entry also records the status of
the old two-PR sequence: demoted to the new-token-id fallback.

### C4 views

No C4 change. Read: `model.c4` (system `cloudflare` at the "TWO ACCOUNTS, ONE VENDOR" block, `doppler`, actor `founder`,
and the `founder -> doppler` / `founder -> cloudflare` edges), `views.c4`, `spec.c4`. Checked against the rubric:
(a) external human actor: the operator, already modeled as `founder`, same role; (b) external systems: Cloudflare and
Doppler, both modeled, and the first-mint of this very token (ADR-329/#12931) shipped with no dedicated edge, so rotate
mode adds none; (c) containers / data stores: none added or moved (the two Doppler holders are existing projects);
(d) actor-to-surface access relationships: unchanged (no new reader or writer, same two holders, same operator).
No derived cardinality moves (no new workflow, monitor, registry row or `.c4`-counted suite), so no `c4-count-parity`
input changes; deepen-plan re-runs `plugins/soleur/test/c4-count-parity.test.sh` to back that claim.

### Sequencing

PR-0 first (its entry says "adopting until #13756 lands"), then this PR.

## Infrastructure (IaC)

### Terraform changes

None. `tunnel.tf` receives comment lines only; no resource, provider, variable or sensitive value changes. The
token stays a non-Terraform resource (ADR-241 D10); `removed { destroy = false }` is untouched.

### Apply path

**Does merging THIS alone mutate production? No.** (PR body first line carries this answer.) Every workflow whose `paths:` filter matches an edited file was enumerated: only `apply-web-platform-infra.yml` (`apps/web-platform/infra/**`, which the script, the new test, the two `suite-*.tsv` files and `tunnel.tf` all match, so it fires on this merge even without the `tunnel.tf` edit); `apply-deploy-pipeline-fix.yml` lists named host scripts and does not match any file this PR edits; `apply-sentry-infra.yml` and `apply-inngest-rls.yml` do not match. The merge click is the only authorization and it authorizes a no-op plan.

(a) The merge to `main` fires `apply-web-platform-infra.yml` (it path-matches `apps/web-platform/infra/*.tf`). Expected
result: a no-op plan, the deploy-policy counters `deploy_policy_changes=0`, `deploy_policy_unsafe=0`,
`access_token_stray_forgets=0`, no `[ack-deploy-policy]` needed, no downtime. The post-merge check reads those counters
from the run (AC below).

### Host fan-out

Not applicable: no `terraform_data` SSH provisioner, no host-side file or unit is touched.

### Distinctness / drift safeguards

The script's hard-coded token id is tied to `tunnel.tf` by Guard 1. The ambient-credential rule (`CF_API_TOKEN` must
not be exported) and the two-holder byte-equality precondition are tested.

### Vendor-tier reality check

Cloudflare Access service-token rotation is available on the account's current plan (the mint of this token already
ran through the same API family). The short-lived scoped API token (`Access: Service Tokens Edit`) is staged for the held run and revoked after it.

## User-Brand Impact

- **If this lands broken, the user experiences:** a blocked or delayed release (the deploy webhook returns 403 at
  Access) if a rotation writes a wrong or partial secret; end users keep using the running app, no data is touched.
- **If this leaks, the user's workflow is exposed via:** a printed or logged `CF_ACCESS_CLIENT_SECRET`; alone it does
  not sign a deploy (the webhook HMAC secret is a separate credential of the trio), but together with it the trio
  authenticates the host's infra-config path. The script and its test pin "no value in any output or recorded argv".
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** not `single-user incident` because one leaked trio member cannot act alone and
  a botched rotation degrades release flow, not any user's data; not `none` because the path is a deploy-credential writer.

## Observability

```yaml
liveness_signal:
  what: the script's own verdict line (verdict=ok / dry-run / refuse / partial) in the operator's terminal for a held run; the standing expiry monitors of the token are unchanged (Terraform notification policy service_token_expiry plus the Inngest function event-cf-token-expiry-check)
  cadence: per rotation run (about once a year) plus the standing expiry checks
  alert_target: the operator terminal for the run; the existing token-expiry email and GitHub issue for the standing monitors
  configured_in: apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh (verdict lines); apps/web-platform/infra/tunnel.tf (notification policy); apps/web-platform/server/inngest/functions/event-cf-token-expiry-check.ts
error_reporting:
  destination: stderr and `::error::` lines of the script (no Sentry path exists for an operator-workstation script; the failure surface is the operator's terminal and exit code)
  fail_loud: non-zero exit (1 refused or partial, 2 usage, 78 xtrace) with a named `reason=` or `verdict=partial ... failed=<holder:name>` line
failure_modes:
  - mode: Cloudflare rejects the rotate call or returns a malformed response
    detection: `verdict=refuse reason=rotate-failed` or `rotate-response-invalid`, exit 1, nothing written
    alert_route: operator terminal (layer: script exit code and stderr; no host or server surface involved)
  - mode: a holder write or its digest readback fails (partial write)
    detection: `verdict=partial action=rotate-secret ... written=<list> failed=<holder>:CF_ACCESS_CLIENT_SECRET not_attempted=<list> cause=<slug>` (an empty `written=` means the new secret exists only in process memory)
    alert_route: operator terminal plus the runbook's two recovery paths (written non-empty: converge holder 2 from holder 1; written empty: re-run revokes the original secret, so the hazard banner and runbook name it)
  - mode: the deploy path denies the new pair after rotation
    detection: the owner-named canary through the deploy path while the overlap is open (a `mode=redeploy` dispatch of `git-data-cutover.yml`), and the post-expiry probe (old pair 403, new pair deploys)
    alert_route: the canary's run result; the existing deploy-failure surfaces of the release workflows
  - mode: a deploy-channel name is re-created in soleur/prd_terraform by the tooling
    detection: the twice-daily `deploy-channel-absent-check` job (names only) and the census; the script never writes that project
    alert_route: the infra-drift issue and the ops email the job already files
logs:
  where: the operator terminal only; the script persists nothing and prints no value
  retention: none by design (a persisted log is a credential-leak surface)
discoverability_test:
  command: grep -o -m 1 -e action=rotate-secret apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh
  expected_output: action=rotate-secret
```

Observability layer citation (`hr-observability-layer-citation`): the surface is an operator-workstation script (no
server, container or cron), so the layers are the script's exit code and stderr (layer 1), the existing Cloudflare
expiry monitors (unchanged), and the deploy path's own canary. No in-surface probe is needed because the script is the
surface and prints its decision fields (`reason=`, `written=`, `failed=`, `not_attempted=`, `cause=`) in one line.
The probe is a static read of the committed script (the verdict register the operator will see exists), needs no credential, has no shell-active byte, and returns in milliseconds; it was run once against the patched scratch tree and printed `action=rotate-secret`. The runtime behaviour is covered by the stub suite, whose 12 s run is too slow for a Check 10 probe.

## Encryption Posture

Skipped: no persistent store and no new cross-component connection. The change adds a call from the existing operator
helper to the Cloudflare API over HTTPS with certificate verification on (the helper's existing `bc_curl` path), and
writes only to two existing Doppler projects.

## Guard Contract

### Guard 1 — the script's token id equals the committed admitted id

**Property.** The token id the rotation script targets is a MEMBER of the list committed in
`local.deploy_service_token_ids` (the id-swap fallback holds two ids), so a rotation script can never drift to a token the
Access policy does not admit.

**Assembly.** Two sources must agree: the `readonly DEPLOY_TOKEN_UUID` literal in
`apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh` and the list on the one non-comment
`deploy_service_token_ids = [...]` line of `apps/web-platform/infra/tunnel.tf`. The chokepoint is ONE parity row in the new
suite that parses the list with the committed reader `deploy_policy_committed_ids` from
`tests/scripts/lib/deploy-policy-gate.sh` (no second regex) and asks for MEMBERSHIP of the script's id, not for equality
with the first element (the id-swap fallback holds two ids). CTO Q1: the runtime GET in `check_rotate_target` compares the
token only to the two Tier-B holders and never sees `tunnel.tf`, so it cannot catch a script id the policy does not admit;
this row does, at CI time. The runtime GET is the second, independent line that refuses a wrong id before the one-shot POST.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | change one hex digit of `DEPLOY_TOKEN_UUID` in a copy of the script | RED (id not a member of the list) |
| 2 | a `tunnel.tf` copy with the declaration line commented out, so the reader parses zero ids (the guard's own dispatch: zero parsed must fail, never pass) | RED |
| 3 | the script copy carries a decoy comment line holding the right UUID while the `readonly DEPLOY_TOKEN_UUID=` constant is changed (the script parse anchors on `readonly DEPLOY_TOKEN_UUID=`, not on any UUID in the file) | RED |
| 4 | the script copy has no `readonly DEPLOY_TOKEN_UUID=` line (zero constants parsed fails, never passes) | RED |
| 5 | a `tunnel.tf` copy with two non-comment declaration lines (the gate itself treats n other than 1 as unreadable; the row must fail too) | RED |
| 6 | a `tunnel.tf` copy whose list is `[<an unrelated id>, <the script id with one digit changed>]`: a wrong first member then a near-miss second (a check that stops at the first member, or at a prefix, would pass it) | RED |

**Harness rows.** (a) delete the parity call from a copy of the suite: the case count drops under `MIN_CASES` and the suite
exits 1; (b) a must-PASS input that is NOT the canonical: a `tunnel.tf` copy holding two ids with the script id second.

**Anchor.** Only this suite ties the script's constant to `tunnel.tf`: the deploy-policy gate compares the planned include
list against the committed list and never reads the script, and the live GET proves only that the hard-coded id names a
token whose client id matches the holders. The suite compares two committed values, so one diff could edit both; that
residual is accepted (a wrong id then fails closed at the GET before the POST).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Salvage the native Cloudflare service-token `/rotate` mode into apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh as its own PR" [brief] | Phase 2, Files to Edit (mint script) | mapped |
| 2 | "re-apply by hand onto origin/main, never `git apply` blindly" [brief] | Phase 2-4 (hand-apply; scratch worktree used only to measure) | mapped |
| 3 | "a new apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh" [brief] | Phase 1, Files to Create | mapped |
| 4 | "the runbook ... (make /rotate the routine path, keep the two-PR id swap as the fallback for a new token id)" [brief] | Phase 4 | mapped |
| 5 | "the `local.deploy_service_token_ids` comment in apps/web-platform/infra/tunnel.tf" [brief] | Phase 3 | mapped |
| 6 | "Take only those four files. Drop the WIP's server.tf, webhook-dual-secret-render, ship-deploy-pipeline-fix-gate and suite-*.tsv hunks ... Verify that hunk by hunk against origin/main and say what you found." [brief] | Research Reconciliation row 2 | mapped |
| 7 | "Add whatever tests/scripts/trio-baseline.tsv rows and ADR-241 `Allow:` lines the census needs for the new script surface, and re-date the four `cf-access-deploy-token-mint` fuse rows that expire 2026-12-15." [brief] | Phase 0 (PR-0 re-date), Research Reconciliation row 3 (zero rows/Allow lines needed after F2) | mapped |
| 8 | "The tunnel.tf comment edit fires an apply on merge; it must be a no-op (the deploy-policy counters read 0). Confirm that from the deploy-policy gate's logic." [brief] | Research Reconciliation row 7, Infrastructure Apply path, post-merge AC | mapped |
| 9 | "Never recreate any trio name in soleur/prd_terraform or as a GitHub Actions secret; the names-only absence check must stay green." [brief] | Property 5; script writes only the two Tier-B holders; AC (names-only check green) | mapped |
| 10 | "Must merge AFTER the inngest-host-replace hygiene PR (#13751) and by 2026-12-12." [brief] | Dependencies & Risks; PR-0 deadline | mapped |
| 11 | "verify the /rotate endpoint shape and `previous_client_secret_expires_at` semantics with Context7 ... rather than trusting the WIP" [brief] | Research Insights (Cloudflare semantics), Research Reconciliation row 5 | mapped |
| 12 | "record them as rows in decision-challenges.md" [brief] | `decision-challenges.md` | mapped |
| 13 | "the plan's `## Operator Holds` lists it as `- Hold: Operator-authorizes: run the rotation`" [brief] | Operator Holds | mapped |
| 14 | "The actual rotation run is an operator go and is OUT of this PR's scope" [brief] | Non-Goals | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Script rotate mode, runbook, `tunnel.tf` comment, new test | asks 1-5 | asked |
| Suite registry rows (2 files) | asks 3 ("a new ...rotate.test.sh") | inferred — justification: every infra suite added in #13671 and #13382 registered one row in each table; an unregistered suite degrades shard placement and trips the manifest drift check |
| Pipe-guard `PRODUCER_JOIN` row and `PJ_TRIPLES` bump | ask 3 | inferred — justification: measured RED on a committed tree (unlisted pair, 437 vs 436 triples); the guard is a required check |
| PR-0 (re-date + ADR-241 entry) | ask 7 ("re-date the four ... fuse rows") | asked (the baseline/ADR-only lane forces it into a sibling PR, CTO F1) |
| Hazard banner line in the script | ask 1 | inferred — justification: CTO F3 ruled the one-previous-secret hazard must be visible at the point of use; it is one printed line, not a mode |
| Leaked-token and partial-write runbook sections | ask 4 | inferred — justification: without them the runbook's routine path hides the one case it cannot handle (CTO F3, F4, risk 1) |
| Guard 1 parity rows | ask 1 | inferred — justification: the script holds a second copy of an authorization constant; without the parity row the copy rots silently and a rotation targets a non-admitted token |
| ADR-241 dated entry | ask 7 | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable`: the rotation mechanism a doc states changes |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform/infra`, `knowledge-base`, `.claude/hooks` (PR-0 adds `tests/scripts`, a separate PR)
- Planned files: 8 (this PR) + 2 (PR-0) | Estimated changed lines: about 700 (mint script about +220, new test about +260, runbook about +60, others small)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: two PRs, boundary forced by the census lane (baseline/ADR-only), not by size.

## Acceptance Criteria

### Pre-merge (PR)

- [ ] `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh --rotate-secret --expires-at <ts>` is a read-only dry run; `--apply` rotates once, writes only `CF_ACCESS_CLIENT_SECRET` to `soleur-infra-privileged/prd` then `soleur-deploy-channel/prd`, digest-verifies each; no client id, secret or API token appears in any output (`apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh`, the "no credential value" rows).
- [ ] `bash apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh` passes with `MIN_CASES` equal to its case count, and the same file run against the UNMODIFIED script is RED (tests-first evidence recorded in the PR body).
- [ ] `bash apps/web-platform/infra/cf-access-deploy-token-mint.test.sh` still passes (35/35 on the scratch tree; evidence only, the criterion is a zero exit).
- [ ] `bash tests/scripts/test-trio-baseline-census.sh` is green on the committed PR tree with NO edit to `tests/scripts/trio-baseline.tsv` (the new test file computes no key; verified with `--emit-baseline | grep rotate.test` printing nothing).
- [ ] `bash .claude/hooks/grep-q-pipe-guard.test.sh` is green on a committed tree after the `PRODUCER_JOIN` row and `PJ_TRIPLES=437`.
- [ ] `python3 scripts/regenerate-shard-manifest.py --group infra --incremental` (dry run) reports `0 new`, and `bash scripts/test-all-weight-drift.test.sh` passes.
- [ ] Guard Contract Guard 1: the six mutation rows and two harness rows exist in the suite and each mutation reds exactly its row.
- [ ] `git diff origin/main...HEAD` (merge-base form) for `apps/web-platform/infra/tunnel.tf` shows only comment-line changes; `terraform fmt -check` clean; `tests/scripts/test-deploy-access-token-forget.sh` passes (215/215 on scratch; evidence only).
- [ ] The runbook states: `/rotate` routine path, two-PR swap as the new-token-id fallback, the one-previous-secret hazard and both partial recoveries, the leaked-token fallback, "merging does not rotate", and keeps anchors `#names-only-absence-check-13587` and `#leak-response-follow-through-exit-5`.
- [ ] No trio name (`CF_ACCESS_CLIENT_ID`, `CF_ACCESS_CLIENT_SECRET`, `WEBHOOK_DEPLOY_SECRET` and their `_NEXT`/`TF_VAR_` forms) is written to `soleur/prd_terraform` or a repository-level Actions secret by any new code (the script's write targets are exactly the two Tier-B holders; the suite asserts the stub refused no other target).
- [ ] Every verdict, `reason=` and `cause=` slug the runbook cites appears at an emitting call site in the script, checked by a grep with a negative control (a runbook copy citing a slug the script lacks must fail); the runbook recovery recipe is extracted and run against the stubs in the suite (exit 0, equal holders, no value in output; dropping `pipefail`, the empty guard or the redirects must go red).
- [ ] The first-mint behaviour deltas are pinned or declared intentional (the plan no longer claims byte-for-byte): `action=first-mint` on the dry-run lines, "minted or rotated" in refusals, `date` in the tool list, and `ambient-token-present` now applying to first-mint, each with a row.
- [ ] The no-op claim holds before merge: with `tests/scripts/lib/deploy-policy-gate.sh` sourced, `deploy_policy_committed_ids` prints identical output for this branch's `tunnel.tf` and `origin/main`'s, and `git diff -U0 origin/main...HEAD -- apps/web-platform/infra/tunnel.tf` shows no added or removed line that is not a comment (the post-merge run only confirms it).
- [ ] A tracking issue exists for the `2027-01-31` expiry exit (de-shape `read_pair` through `doppler-read.sh` as `read_rotate_token` already does, or obtain a durable-class ruling), milestoned, before PR-0 merges (`wg-when-deferring-a-capability-create-a`).
- [ ] The PR body says `Ref #9294` (not `Closes`), names PR-0, and carries the Operator Hold.
- [ ] PR-0 merges before 2026-12-15 (a date dependency, not an order one: this PR edits no baseline row). Ordering and date for this PR (after #13751, by 2026-12-12) are in Dependencies & Risks.

### Post-merge (operator-visible, no rotation run)

- [ ] The merge-triggered `apply-web-platform-infra.yml` run shows a no-op plan for `tunnel.tf` and the deploy-policy counters at 0 (read from the run's plan-step log with `gh run view`), without `[ack-deploy-policy]`.

### PR-0 acceptance (sibling baseline/ADR-only PR)

- [ ] `git diff origin/main...HEAD --name-only` lists exactly `tests/scripts/trio-baseline.tsv` and the ADR-241 file.
- [ ] The four `cf-access-deploy-token-mint` rows read `2027-01-31`; the ADR-241 diff adds one `Re-date: 2027-01-31 ... Ruled by CTO agent, 2026-12-08.` line; `bash tests/scripts/test-trio-baseline-census.sh` is green on that branch.
- [ ] Merged before 2026-12-15 and before this PR is marked ready.

## Test Scenarios

Pyramid: the whole `cf-access-deploy-token-rotate.test.sh` is one `unit`-layer file (PATH stubs, no network, no server boot); the per-scenario `(integration)` labels below describe the depth of each scenario, not a second layer.

- Given a dry run with valid holders and token, when `--rotate-secret --expires-at <+2h>` runs without `--apply`, then no POST and no write happen and `verdict=dry-run action=rotate-secret` prints with `token_id=` and `expires_at=`. (integration)
- Given `--apply`, when Cloudflare returns a new distinct secret and the same client id, then both holders hold the new secret byte-exact, the client id is not rewritten, exactly four writes happen (two same-value probe writes before the POST, two real writes after), each digest-verified, and a failed probe aborts before the POST. (integration)
- Given the rotation token staged as `_NEXT`, when it is the only one present, then it is used; given both, then `rotate-token-ambiguous`; given neither, `rotate-token-missing`. (integration)
- Given skewed, unreadable or missing current pairs in either holder, then refuse before any POST (`current-pair-skewed` / `current-pair-unreadable`). (integration)
- Given the live token is missing, disabled, renamed, a different id, or has a different client id, then `token-target-mismatch`, nothing rotated. (integration)
- Given an expiry in the past, +30 minutes, +31 days, or a non-round-tripping date, then refuse; given exactly +1 hour and exactly +30 days, then accept; given an expiry under one hour, over thirty days, malformed, or `--expires-at` supplied twice or without `--rotate-secret`, then refuse or exit 2 before touching anything. (integration)
- Given the POST fails, returns no secret, a changed client id, or the SAME secret, then refuse with nothing written and no value printed. (integration)
- Given the first write fails, then `verdict=partial ... written= failed=<h1> not_attempted=<h2>`; given the second fails, `written=<h1> failed=<h2>`; given a digest mismatch, `cause=digest-mismatch` and the second holder is not attempted. (integration)
- Given a failure AFTER the POST (the first write fails, or `rotate-failed`/`rotate-response-invalid`), then the printed text says a rotation may have occurred and, for an empty `written=`, that the new secret exists nowhere; given SIGINT after a successful POST, then the script still reaches the writes. (integration)
- Given an ambient `CF_API_TOKEN`, then `ambient-token-present`; given xtrace, then exit 78 before any call. (integration)
- Given any run, then no credential value is in the output or any recorded argv, and no stub recorded a refused (unmodeled) call. (integration)
- Given the script's id and a `tunnel.tf` list, then membership holds; each Guard 1 mutation reds its row. (unit)
- Regression: the first-mint mode keeps its behaviour; its intentional deltas (`action=first-mint` label, wording, `date` tool, ambient-token refusal) are pinned by rows in the new suite, and the existing mint suite (35 rows) still passes.
- Deterministic verification commands: the observability probe above; and `bash apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh --rotate-secret` exits 2 with the usage line containing `--rotate-secret --expires-at <RFC3339Z>` (stderr).

## Domain Review

**Domains relevant:** Engineering (infrastructure/security tooling)

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings of 2026-12-08 (given in the brief) plus the sonnet CTO consultation recorded in
`decision-challenges.md` (F1-F5). No product, marketing, legal, finance, sales or support surface: an operator-run
credential helper, a runbook and a comment-only Terraform edit. No new sub-processor, spend, data egress or
personal data (GDPR gate not triggered: no schema, auth flow, API route, LLM call or distribution surface).

## Rollback

Revert recipe (to be executed once in a scratch detached worktree before this PR is marked ready, per the sharp-edge rule): `git revert --no-commit` the PR's commits, then run the census, the pipe-guard suite (it must go back to `PJ_TRIPLES=436`), `scripts/test-all-weight-drift.test.sh` and the existing mint suite; all must be green. The change is dormant at runtime until an operator runs `--rotate-secret --apply`, so a revert has no production effect; if a rotation had already run, the new secret in the two holders stays valid (Cloudflare keeps it), so a revert never needs a secret rollback. Revert PR-0 only if its census run reds; the old `2026-12-15` rows would then expire on 2026-12-15 and need a re-date again.

## Non-Goals

- Running the rotation (an operator go; see Operator Holds). Staging the scoped API token.
- A converge/resume mode, a PUT-based overlap-edit mode, or any new script surface beyond `--rotate-secret` (scope; the
  runbook may name the Cloudflare update call as an owner-named step).
  > **Amended 2026-12-09 (PR #13756 follow-up 2, decision-challenges F4b/R1b):** `--rotate-secret --revoke-previous-now`
  > is added as the one exception, for a leaked secret (immediate revocation, empty rotate body). The R1 wording that a
  > leaked token "is not a case for this script" is superseded.
- Changing `local.deploy_service_token_ids`, the Access policy, or any Terraform resource.
- Re-dating the three argv-bearer tier-a rows (#13102) or retiring any tier-a row.
- Rotating the webhook HMAC secret (separate, three-generation procedure already in the runbook).

## Operator Holds

- Hold: Operator-authorizes: run the rotation

## Dependencies & Risks

- **Merge order:** PR-0 -> (#13751 merged) -> this PR, by 2026-12-12. #13751 is a draft with no files today; re-check overlap when it gains files.
- **PR-0 timing risk:** if PR-0 slips past 2026-12-15, T3 turns hard-red on any blocking event touching the mint script/test, including this PR.
- **Second-rotation hazard (CTO F3):** documented and bannered, not eliminated. Cloudflare's "one previous secret" behaviour is inferred from the endpoint wording ("generates a new secret and revokes the old one") and the single `previous_client_secret_expires_at` field, not measured; the held run's dry run cannot test it.
- **Leaked-token path:** this script refuses under-1h expiries and a leaked token takes no grace; the fallback changes the token id and therefore needs the two-PR swap with `[ack-deploy-policy]`.
- **Token expiry:** whether `/rotate` changes the token's own `expires_at` (the 8760h duration) is undocumented; the held run should read the token's expiry before and after, because the Inngest/notification monitors key on it.
- **Census/pipe-guard drift:** a later main merge can move `PJ_TRIPLES` or the baseline; recompute on the committed tree after the final rebase.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6; this one carries all three lines.
- Any file under the census scan that spells `doppler secrets get ...` or `doppler <word>` next to a trio name becomes a tier-a key; the new test must keep the `dp` log label, and comments in the script's usage text must not quote read shapes.
- Run `.claude/hooks/grep-q-pipe-guard.test.sh` on a committed tree only; it reads `git ls-files`, so an untracked new suite hides the red.
- The PR body must not say `Closes #9294`.
- A `Re-date:` or `Allow:` ADR-241 line in the same diff as ANY non-baseline, non-ADR file (a code file or a plan document) is itself a T4 red; this PR therefore adds none.

## References & Research

- Brief and source patch: `/tmp/claude-1000/s/515299428477/scratchpad/wip-9294/salvage.patch`
- `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh`, `apps/web-platform/infra/cf-access-deploy-token-mint.test.sh`, `apps/web-platform/infra/tunnel.tf`
- `tests/scripts/lib/deploy-policy-gate.sh`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, `tests/scripts/test-deploy-access-token-forget.sh`
- `tests/scripts/test-trio-baseline-census.sh`, `tests/scripts/trio-baseline.tsv`, ADR-241 (`...terraform-credentials-are-tiered-main-only-environment-secrets.md`), ADR-329, ADR-331
- Deepen-plan learnings (new): `learnings/test-failures/2026-11-30-my-suites-were-green-on-a-bash-ci-does-not-run.md`, `learnings/test-failures/2026-12-01-my-failable-stubs-exited-without-reading-and-ci-ignores-sigpipe.md`, `learnings/2026-12-01-my-guards-checked-the-rule-text-and-every-self-test-case-shared-the-failing-input.md`, `learnings/2026-10-23-fix-round-agents-reported-green-on-their-own-files-and-broke-three-repo-global-gates.md`, `learnings/2026-11-30-my-closed-guards-pinned-counts-and-one-sample-per-axis.md`, `learnings/2026-10-29-a-runbook-failure-table-written-from-the-plan-contradicted-the-script-it-documents.md`.
- Related PRs: #13382 (rotation preparation), #13640 (names-only absence check), #13671 and #13751 (merge-order neighbours), #13756 (this draft), #13288 and #13114 (re-date and `@allow` precedents), #12931/#12958 (first mint, re-home)
- Cloudflare docs: `https://developers.cloudflare.com/api/resources/zero_trust/subresources/access/subresources/service_tokens/methods/rotate/`; `https://developers.cloudflare.com/cloudflare-one/access-controls/service-credentials/service-tokens/` (grace periods changelog 2026-08-25)
