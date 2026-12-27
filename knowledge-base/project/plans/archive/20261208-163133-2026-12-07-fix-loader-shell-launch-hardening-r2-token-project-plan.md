---
title: "PR-A for #13199: scope-ledger comments, loader shell-launch hardening (#13627), isolated R2-token Doppler project declaration (#13623-A)"
date: 2026-12-07
slug: fix-loader-shell-launch-hardening-r2-token-project
branch: feat-one-shot-13199-r2-move-next-phase
issue: 13627
closes: 13627   # PR body: "Closes #13627", "Ref #13623", "Ref #13199" (#13623 and #13199 stay open)
pr: 13690
type: fix
priority: p2
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

## Enhancement Summary

**Deepened on:** 2026-12-07 (soleur:deepen-plan, headless).
**Sections enhanced:** Decisions (D3, D11, new D11b), Commit 2a (rows, liveness, mutants, smoke
fixture), Commit 2b (HOME form, refusals, `TAR_OPTIONS`), Observability, Guard Contract (Guards 1, 2,
4), Scope Check (schema-conformant Ask Mapping, Provenance, Split Assessment), Acceptance Criteria,
Research Insights (an `example-project` reference), Sharp Edges.
**Agents:** security-sentinel, test-design-reviewer, observability-coverage-reviewer,
framework-docs-researcher (actions/runner source), learnings-researcher, a verify-the-negative and
self-audit sweep, and the CTO agent for every scope-expanding finding.

### Key improvements

1. **Two more in-loader closures (CTO D11b).** The `doppler_cli_env_refused` check also refuses the
   proxy and CA-bundle names (`HTTPS_PROXY` … `SSL_CERT_DIR`), which steer the Go CLI's TLS like
   `DOPPLER_API_HOST` does. The install step runs `unset TAR_OPTIONS` before `tar`, which closes code
   execution after the sha256 check. Rows H2b and I1, mutants 2e and 2f.
2. **`loader_home_unavailable` is now reachable (CTO T1).** Under `-e` the old `[[ -d ]]` line never
   ran; the HOME move now uses `|| { verdict; exit 1; }`, and H3 makes `mktemp` fail through a
   read-only `RUNNER_TEMP`.
3. **No vacuous green.**
   - Every succeeding E/H row asserts rc=0, `source=tier_b` and per-fixture mask lines.
   - E9 requires a control variable printed by the child.
   - `extract_install` no longer ends the suite.
   - Mutant 5 runs per name with measured literals.
   - One `EXPECTED_RED_2A` list is diffed by the suite.
4. **A falsifiable smoke (CTO T2, S6, S8).**
   - The sentinel is printed from parts.
   - A plain-bash positive control proves every plant fires before the hardened step proves none does.
   - The fixture plants `~/.doppler` and `~/.jq` to re-measure D11 on the pinned CLI and the runner's jq.
   - The checkout uses `persist-credentials: false`.
5. **Observability:** every failure mode cites layer 6 (workflow-run log); new modes cover the two
   refusal verdicts and a red smoke job; the probe uses `grep -cF`.
6. **D3 widened (CTO S5):** its re-evaluation trigger is "every step before the loader runs only
   allow-listed pinned code", since sudo and `/proc` make a GITHUB_ENV-only test too weak. S3, S4, S7
   and deny-by-default `DOPPLER_*` are listed in the issue, not PR-A.

### New considerations discovered

- The runner resolves the shell's first word (`env`) through PATH, GITHUB_PATH prepends included
  (actions/runner `ScriptHandler.cs`, `WhichUtil.cs`). Only a D1 change (`/usr/bin/env`) closes it,
  so it sits in D3.
- Deleting `example-project` (O0) affects the remint runbook's census floor. That floor is read
  from the archived P5 bootstrap. See Research Insights.
- Learnings checked and already covered: the opt-in `env:` binding is pinned by the existing suite
  (anchor `want = {"R2_ACCOUNT_TOKENS_OPT_IN"`). A pre-merge `workflow_dispatch` of the loader is not
  possible, because the Tier-B environments admit only `main`; D10's smoke covers it. The
  branch-config inheritance learning does not apply, since commit 3 writes no secret.

## Overview

This is PR-A of the #13199 cutover preconditions, on draft PR #13690. It lands as separable
commits, merged with `gh pr merge 13690 --merge`. Commit 1 and commit 3 can each be reverted on their
own; item 2 is two commits (2a tests, 2b fix) that are reverted together (see `## Rollback`):

1. **M1: correct the scope-ledger comments (F9), comments only.** Three comments in
   `apps/web-platform/infra` still describe how the R2 tokens were delivered before the
   token-withhold PR (#13615, merged 2026-12-07 as 1aa5fa8276).
   - Two are in `variables.tf`: the `cf_api_token_r2` comment and the `cf_api_token_r2_soleur`
     scope ledger.
   - One is in `workspaces-luks-header.tf`.
2. **#13627: the infra-credentials loader's two `run:` steps start under a hardened custom shell.**
   - That shell does not run bash startup code that an earlier step planted through `$GITHUB_ENV`.
   - It also ignores options and functions planted the same way.
   - The commit also redirects the Tier-B `doppler secrets download` stderr to a file, as the
     narrow arm already does.
   - Tests come first. This PR closes #13627.
3. **#13623-A: Terraform declares an empty, isolated Doppler project.**
   - The project is `soleur-r2-account-tokens`, with its `prd` environment.
   - Both carry `prevent_destroy`, and nothing is minted.
   - The census, the target-parity test and ADR-241 are extended to cover it.
   - The loader is unchanged; its read path comes in PR-B.

**A merge blocker found during planning: the Doppler project cap.**

- The Doppler workplace is on the free Developer plan. That plan allows 10 projects
  (`knowledge-base/operations/expenses.md`, Doppler row; ADR-007; doppler.com/pricing, fetched
  2026-12-07).
- A names-only `doppler projects` listing returns exactly 10 today, so commit 3's project would be
  the 11th.
- PR-A therefore halts before merge until owner act **O0** frees a slot.
- The CTO agent and this session both recommend moving commit 3 into its own PR-A2. That changes
  the operator's stated direction, so it is persisted as a User-Challenge row and not applied
  (`## Decisions` D9).

## Research Insights

### Premise Validation

**Issues and PRs (`gh`, 2026-12-07)**

- #13627, #13623, #13626, #13199, #13201 and #13505 are OPEN.
- PR #13690 is an OPEN draft with a placeholder body.
- PR #13615 is MERGED (1aa5fa8276), so the withhold that M1's past-tense REACH sentence describes
  is real.
- Open PR #13622 also edits `apply-web-platform-infra.yml` and `scripts/test-all.sh`. Rebase before
  merge, per the existing "Census baseline 9 vs 10" row.
- The collision pre-check found no duplicate PRs for #13627 or #13623.

**Paths.**

- Every cited file exists on `origin/main` 73590392b4.
- The one commit since this branch was cut is docs-only and touches no file this plan edits.

**Opted-in jobs.** `git grep -n "r2-account-tokens:" .github/workflows` returns exactly three:

- `apply-deploy-pipeline-fix.yml`, line `r2-account-tokens: true`
- `apply-web-platform-infra.yml`, line `r2-account-tokens: true`
- `scheduled-terraform-drift.yml`, line `r2-account-tokens: ${{ matrix.directory == 'apps/web-platform/infra' }}`

M1's DELIVERY list must equal this set.

**Composite custom shell (the brief's "NOT CHECKED" item): SUPPORTED, so there is no stop
condition.**

- GitHub's metadata-syntax docs say `runs.steps[*].shell` accepts any shell listed in workflow
  syntax. That includes the custom `command [options] {0}` form.
- In actions/runner, `ScriptHandler.cs` routes an action step's shell through
  `ScriptHandlerHelpers.ParseShellOptionString`. The first whitespace-separated word is resolved by
  `WhichUtil.Which` against the step's PATH, including earlier `$GITHUB_PATH` prepends.
- Runner ADR 0549 shows a composite step with a free-string `shell:`.
- Not checked: a live run before merge. No workflow runs the loader on `pull_request`.
  `apply-rundevoo-infra.yml` and `apply-sentry-infra.yml` have PR triggers, but their loader jobs
  are gated to push or dispatch on `main`.

**Startup-file vectors, measured on bash 5.3.20 with synthesized canaries** (scratch scripts,
nothing committed):

| Vector planted via `$GITHUB_ENV` | `bash --noprofile --norc -eo pipefail` (today) | brief's string (`env -u …ENV`) | ruled string (+`-u BASHOPTS -u PS4`, `-p`) |
|---|---|---|---|
| `BASH_ENV=<canary>` | runs (leak) | inert | inert |
| `SHELLOPTS=xtrace` | traces `V=<value>` before `::add-mask::` (leak) | inert | inert |
| `SHELLOPTS=xtrace` + `BASH_XTRACEFD=3` | trace routed to fd 3 (leak) | inert | inert |
| `ENV=<canary>` | inert (non-interactive bash ignores ENV, even with `POSIXLY_CORRECT=1`) | inert | inert |
| `BASH_FUNC_jq%%=() {…}` (exported function) | **hijacks `jq`**, which reads the whole payload | **still hijacks** | inert (`-p`) |
| `BASHOPTS=xpg_echo` | imported | **still imported** | inert |
| `PS4='$(cmd)+ '` with xtrace on | executes | n/a (xtrace stripped) | stripped (would still execute under `-p` if xtrace were on) |
| `IFS=x` | reset by bash | reset | reset |
| `POSIXLY_CORRECT`, `GLOBIGNORE`, `CDPATH` | imported | imported | **imported**: changes behaviour, not code execution; residual (D3) |
| `LD_PRELOAD`, a planted `env`/`jq`/`openssl` on `PATH` | applies | applies | **applies**: no shell string can close these; residual (D3) |

**Push workflows the merge wakes.** These were enumerated by matching every workflow's `on.push.paths`
against this PR's files:

- `apply-web-platform-infra.yml`
- `infra-validation.yml`
- `web-platform-release.yml`
- `registry-host-replace-dispatch.yml`, woken by `variables.tf`. Its render diff is empty for a
  comment-only edit, so it is expected to end `deliver=false`.
- `version-bump-and-release.yml`, woken by `plugins/soleur/test/**`, which cuts the semver release.

**Which jobs run the new shell first.** No workflow runs the loader on `pull_request`, so the first
live loader runs are at the merge:

- `apply-web-platform-infra.yml::apply`, via the push path `apps/web-platform/infra/**`.
- `web-platform-release.yml::deploy`, the narrow deploy-channel arm, via `apps/web-platform/**`.

All 58 loader jobs run on `ubuntu-latest` or `ubuntu-24.04`, and none uses `container:`. So one
runner image and one `/usr/bin/env` apply everywhere.

**Doppler capacity (new evidence; blocks the merge, not the plan).**

- The names-only listing shows 10 projects. In creation order:
  1. example-project
  2. soleur
  3. soleur-registry
  4. soleur-inngest
  5. soleur-git-data-root
  6. soleur-infra-privileged
  7. soleur-github-app
  8. soleur-infra-app
  9. soleur-deploy-channel
  10. soleur-cla-evidence
- Plan limits: Developer 10, Team 250.
- `example-project` is Doppler's auto-created sample:
  - configs: dev, dev_personal, stg, prd;
  - sample key names only (values not read);
  - 0 service tokens in every config.
- Whether the API enforces the cap is unverified; only a write would tell.
- **One live reference to `example-project` (verify-the-negative, deepen pass).**
  - The `# P5-PROJECT-FLOOR` line of the archived bootstrap
    `knowledge-base/project/specs/archive/20261127-221105-feat-one-shot-12931-phase5-token-remint/bootstrap.sh`
    names it.
  - The live remint runbook reads that line at run time
    (`cloudflare-old-login-token-remint.md`, anchor `for p in $floor`). After O0 deletes the
    sample, its census would stop with `project not listed example-project`.
    `tests/scripts/test-cf-old-login-token-remint-bootstrap.sh` builds fixtures from the same line,
    so it stays green.
  - The runbook's own remedy is to "update the floor in a reviewed PR". So if O0 deletes the sample,
    the merging session drops `example-project` from that floor line in PR-A, as a one-word
    commit-3-adjacent edit, and re-runs that test.
  - If O0 upgrades the plan instead, nothing changes.

### Property List

- **P1.** The three stale comments state the post-1aa5fa8276 delivery truth, and no non-comment
  byte changes.
- **P2.** None of these seven bash startup names, planted through `$GITHUB_ENV`, makes either loader
  step run foreign code, trace a value or replace a command: BASH_ENV, ENV, SHELLOPTS,
  BASH_XTRACEFD, BASHOPTS, PS4, BASH_FUNC_*. This is scoped to those seven names, not every
  variable.
- **P2c.** In child processes of either loader step, those names are absent from the
  environment. Only `env -u` delivers this; `-p` does not. S.2 keeps the bodies free of child shells
  today, and E9 proves the strip if one appears.
- **P2b.** No file under the inherited `$HOME` steers the loader's jq or Doppler CLI, and neither
  does `DOPPLER_CONFIG_DIR` (D11). Env-only input resources stay open under D3: `OPENSSL_CONF`,
  `GCONV_PATH`, `LD_*`, `PATH`.
- **P3.** A failing Tier-B download cannot echo the Doppler CLI's stderr into the step log.
- **P4.** The tests prove P2 and P3 against the exact shell string GitHub will run, not a copy of
  it.
- **P5.** An isolated Doppler project and its `prd` environment exist under Terraform. They hold no
  secret, token or output, and no plan can destroy them.
- **P7.** The GitHub runner launches the D1 string as a composite step's shell, on a real runner,
  before merge. This is the smoke job (D10).
- **P6.** The default push-apply creates both new resources. They are neither excluded nor
  audit-pending.

### Cut List

**Not in this PR:**

- the loader read path for the isolated project (#13623-B, PR-B);
- #13626;
- the census of 3 holders;
- the "ONE VALUE, TWO NAMES" rewrite;
- ADR-241 changes beyond one amendment-log entry;
- C4 edits. PR-A changes no read path, and the `model.c4` edges for the loader's Doppler reads describe only those reads;
- the LD_PRELOAD, PATH and non-exec env residuals, which go to a new tracking issue (D3).

**Rejected mechanism: `env -i` plus an allowlist.** The step needs its `env:` inputs (`DP_INFRA`,
`DP_LEGACY`, …) and the runner's `GITHUB_*`/`RUNNER_*` variables. An allowlist inside a shell
string would be an unbounded literal list that rots.

**Skipped research: functional-overlap and community discovery.** This is repo-internal
hardening, and installing artifacts would write outside the permitted paths.

## Research Reconciliation — Spec vs. Codebase

| Brief says | Codebase / evidence says | Plan does |
|---|---|---|
| Shell string `env -u BASH_ENV -u SHELLOPTS -u BASH_XTRACEFD -u ENV bash --noprofile --norc -eo pipefail {0}` | Exported `BASH_FUNC_jq%%` and `BASHOPTS` survive it; PS4 executes under xtrace | CTO-amended string (D1): adds `-u BASHOPTS -u PS4` and `-p` |
| "one row each for BASH_XTRACEFD and ENV" | ENV cannot be driven red on bash 5.3 | ENV row kept and labelled regression-only (D4) |
| Part 3 merges in PR-A, expected plan 2 add / 0 change / 0 destroy | Doppler is at 10/10 on the free plan | Part 3 stays in PR-A as commit 3, behind a pre-merge halt plus O0; the split is persisted as a User-Challenge (D9) |
| "follow the `github-app-runtime-project.tf` precedent" | `infra-app-project.tf` is the exact shape: project + env, both `prevent_destroy`, with a "WHY A PROJECT" / "WHY THIS FILE HOLDS NO SECRET" header | Shape follows `infra-app-project.tf`; naming follows both |
| "a test row asserting that shape" | No census row checks `prevent_destroy` today | One class-wide Guard 7 row over every G7 project (D6b), not a one-file exact-shape row |
| `extract_install` | Refuses unless `shell == "bash"` | Accepts only the exact ruled string (D4) |

## Decisions

All decisions are recorded as rows in `knowledge-base/project/specs/feat-one-shot-13199-r2-move-next-phase/decision-challenges.md`.

- **D1 (CTO): the shell string.** Both loader `run:` steps use
  `env -u BASH_ENV -u SHELLOPTS -u BASH_XTRACEFD -u ENV -u BASHOPTS -u PS4 bash --noprofile --norc -p -eo pipefail {0}`.
  Long options must come before `-p`; `bash -p --noprofile` fails with `--: invalid option`.
- **D2 (verified).** A composite step accepts a custom shell.
- **D3 (CTO): residuals go to a tracking issue.**
  - LD_PRELOAD, PATH/GITHUB_PATH and BASH_FUNC_* inherited by child processes (D10) are out of
    PR-A.
  - The work phase files a tracking issue that gates the #13199 cutover, as #13627 does.
  - Re-evaluate when either happens:
    - a census row requires that every step before the loader, in every loader job, runs only
      allow-listed pinned code (CTO deepen ruling S5: a hosted runner grants passwordless sudo and
      lets processes outlive their step, so an earlier step that runs code can read the doppler
      child's `/proc/<pid>/environ`, replace `/usr/bin/jq` or write `/etc/ld.so.preload`; a
      "never writes `GITHUB_ENV`/`GITHUB_PATH`" test is too weak);
    - the CTO records a re-ruling with new evidence.
  - The issue body also names:
    - the non-exec env influences measured above: POSIXLY_CORRECT, GLOBIGNORE, CDPATH;
    - the env-only input resources: `OPENSSL_CONF`, `GCONV_PATH`, `LD_*`;
    - a planted Doppler CLI config file under `~/.doppler/` that steers **later** `doppler run` steps in the same
      job. D11 moves `HOME` for the loader step only;
    - from the deepen-pass security review (CTO ruled D3, not PR-A): deny-by-default for every
      `DOPPLER_*` name not on an allow-list (S1's wider half); `curl -q` as the first argument and
      `--proto =https` on the install download (S3: the step holds no secret and sha256 pins the
      bytes, so a `~/.curlrc` causes failure, not compromise); a PATH reset in both bodies, a
      `mktemp -d` doppler directory in place of the fixed `$RUNNER_TEMP/doppler-cli`, and
      `/usr/bin/env … /usr/bin/bash` in the shell string (S4: the runner resolves `env` through
      PATH, GITHUB_PATH prepends included, before any body line runs, so only a D1 change closes it);
      removing the `.err` files after the verdict and a `${RUNNER_TEMP:?}` template on the bare
      `mktemp` near `deploy-channel-download.err` (S7: the files hold no token value; TMPDIR is an
      env-only vector).

    The same allow-list row closes them all.
- **D4 (CTO): test design.**
  - The behavioural rows run under the string parsed from `action.yml`.
  - Mutant 1 is the pre-fix shell. It must turn these rows RED: BASH_ENV, SHELLOPTS,
    BASH_XTRACEFD, BASH_FUNC, PS4-under-xtrace and BASHOPTS.
  - Mutant 2 is the ruled string minus `-p`. It must turn the BASH_FUNC row RED.
  - The ENV row is regression-only.
  - `extract_install` accepts only the exact string.
  - `MIN_ASSERTIONS` is raised to the measured count, with no slack.
- **D5 (CTO): names.**
  - project: `soleur-r2-account-tokens`
  - resources: `doppler_project.r2_account_tokens` and
    `doppler_environment.r2_account_tokens_prd`
  - file: `apps/web-platform/infra/r2-account-tokens-project.tf`
- **D6 (CTO): test rows.**
  - (a) Census `G7_PROJECTS` gains the project, plus a fixture-carrier copy. The G7c message names
    three projects.
  - (b) New Guard 7 row: every `doppler_project` and `doppler_environment` of a G7 project carries
    `prevent_destroy = true`. `CENSUS_ROWS` goes from 55 to 56.
  - (c) A pinned terraform-target-parity row, modelled on the #13199 P2 row.
- **D7 (CTO).** One ADR-241 amendment-log entry in PR-A. No C4 change.
- **D8 (CTO).** Tier-B stderr goes to `${RUNNER_TEMP:-/tmp}/infra-privileged-download.err`. It is
  never echoed and never classified.
- **D10 (CTO): pre-merge smoke and child processes.**
  - A secretless smoke fixture runs the D1 shell on a real runner in a `pull_request` job.
  - S.2 keeps the loader bodies free of child shells.
  - E9 and mutant 3 prove that the `env -u` strip works for a child.
  - BASH_FUNC_* in children joins the D3 issue.
  - Background: a pull_request job cannot run the loader itself, because census G1j requires a Tier-B
    `environment:` and those environments admit only `main`.
- **D11 (CTO): file-planted config.** The load step body closes the file-planted routes:
  - it refuses `DOPPLER_CONFIG_DIR` with the existing `doppler_cli_env_refused` verdict;
  - it then moves `HOME` to a fresh `mktemp -d` directory before the first doppler or jq call, in
    the form fixed by the deepen ruling T1 (Commit 2b step 3). The D1 string is unchanged.
- **D11b (CTO, deepen pass 2026-12-07): two more in-loader closures.**
  - **S1:** the same `doppler_cli_env_refused` test also refuses `HTTPS_PROXY`, `https_proxy`,
    `HTTP_PROXY`, `http_proxy`, `ALL_PROXY`, `all_proxy`, `SSL_CERT_FILE` and `SSL_CERT_DIR`. A
    proxy plus a planted CA steers the Go CLI's TLS, which is the harm `DOPPLER_API_HOST` already
    names. Refuse, never unset. `git grep` finds none of these names set anywhere under `.github`, so
    no existing job trips.
  - **S2:** the install step runs `unset TAR_OPTIONS` before `tar xzf`. GNU tar reads it, and
    `--to-command=` or `--checkpoint-action=exec=` would run code after the sha256 check and could
    replace the `doppler` binary the load step runs with the token. This is a body line, not a
    `-u TAR_OPTIONS` in D1, so the D1 literal and `RULED_SHELL` stay frozen.
  - Dissent (CTO): neither stops an attacker who can already write `GITHUB_ENV`, since LD_PRELOAD
    stays open until D3 closes. They close the job-level `env:` route and make the refusal list
    match what its comment implies.

  Measured:
  - `~/.jq` redefines jq's `keys`, and `jq -L /dev/null` does not stop it;
  - a Doppler CLI config file under `~/.doppler/` `api-host` steers the privileged token past today's env-only
    refusal;
  - `-u HOME` breaks the Doppler CLI.

  Dissent: against a malicious earlier step this narrows nothing, because that step can write
  `GITHUB_ENV`. Only D3 closes that.
- **D9 (User-Challenge; the headless default is kept).**
  - Part 3 stays in PR-A behind a terminal pre-merge halt: the names-only project count must be 9
    or fewer.
  - The recommended alternative is to split commit 3 into PR-A2, so PR-A would expect
    0 add / 0 change / 0 destroy.
  - O0 is the owner's choice: delete the sample `example-project` (recommended) or upgrade to Team.

## Implementation Phases

### Phase 0: preflight (read-only)

1. Rebase on `origin/main`. Re-run `git grep -n "r2-account-tokens:" .github/workflows` and confirm
   exactly three lines.
2. Re-read every anchor below by content, not line number (cq-cite-content-anchor-not-line-number).

### Commit 1: M1 comments (`docs(infra): …`), comment lines only

**`apps/web-platform/infra/variables.tf`: the comment above `variable "cf_api_token_r2"`.**

- Replace "CF_API_TOKEN_R2 MUST be provisioned into Doppler prd_terraform BEFORE this merges (ADR-065
  sequencing)".
- New meaning:
  - The infra-credentials loader reads the value from Doppler `soleur-infra-privileged/prd`.
  - Only jobs that opt in with `r2-account-tokens:` receive the real value; every other loader job
    gets an inert stand-in.
  - The variable has no default, so a job that plans this root without either the real value or
    the stand-in fails the whole apply.
- Keep the scope sentence (Workers R2 Storage:Edit; the S3 credentials are elsewhere).

**`variables.tf`: the `cf_api_token_r2_soleur` SCOPE LEDGER.**

- **PERMISSION.** Replace "P3+ must re-evaluate with bucket-scoped credentials". The new text says
  narrowing to bucket-scoped credentials remains open: the withhold narrowed which jobs receive the
  token, not what the token can do.
- **DELIVERY.** Name the three opted-in jobs exactly:
  - `apply-web-platform-infra.yml::apply`
  - `apply-deploy-pipeline-fix.yml::apply`
  - the `apps/web-platform/infra` leg of `scheduled-terraform-drift.yml::drift-check`

  Then state that every other loader job gets the inert stand-in and the PR plan gets a placeholder.
- **REACH.** Past tense: the default withhold landed on 2026-12-07 (1aa5fa8276, #13199 P3). The
  remaining readers are:
  - any holder of `DOPPLER_TOKEN_INFRA_PRIVILEGED`, which reads the whole project (#13623);
  - any holder of `DOPPLER_TOKEN_TF` (#13626).
- **Unchanged:** OWNER/EXPIRY (#13505), "ONE VALUE, TWO NAMES", and NO DEFAULT.

**`apps/web-platform/infra/workspaces-luks-header.tf`.**

- The comment above `resource "cloudflare_r2_bucket" "workspaces_luks_header"`: replace "must be
  provisioned into prd_terraform BEFORE merge" with the same loader/opt-in wording.
- Leave the header sentence "They are written into prd_workspaces_luks as a post-merge operator
  step" untouched. Planning found it, but it describes the S3 credentials, not `cf_api_token_r2`,
  so it is not F9 scope.

**Gate for commit 1.** Locate the commit by its subject, not by `HEAD~1`; later commits move
`HEAD`. Then require a positive control before the negative check:

```
c1=$(git log --format=%H --grep='^docs(infra):' origin/main..HEAD); [ "$(wc -w <<<"$c1")" -eq 1 ]
git show --name-only --format= "$c1" | sort   # must equal exactly the two files
for f in apps/web-platform/infra/variables.tf apps/web-platform/infra/workspaces-luks-header.tf; do
  git show --format= "$c1" -- "$f" | grep -cE '^[+-]\s*#'          # must be >= 1 each
done
git show --format= "$c1" | grep -E '^[+-]' | grep -vE '^(\+\+\+|---)' | grep -vE '^[+-]\s*#' | wc -l   # must be 0
```

`terraform fmt -check` must also pass.

### Commit 2a: #13627 failing tests (`test(infra-credentials): …`)

All of this commit is in `.github/actions/infra-credentials/infra-credentials.test.sh`. Every fixture
is synthesized (cq-test-fixtures-synthesized-only), for example `TIERB-SECRET-FIXTURE-E3`,
`dp.st.STDERR-PREFIX-FIXTURE` and `CANARY-MARKER-E1`.

**1. Add `parse_loader_shell` (PyYAML).**

- Read `action.yml` and collect every step that has a `run` key. Match by key presence, never by
  name or id.
- Refuse a count below 2. Refuse differing `shell` values.
- Write the single string to `$WORK/loader-shell`.
- Fail closed when the string:
  - contains any of `' " \ $ ; | & < > ( )` or a backtick; or
  - does not have `{0}` as exactly one token, and as the last token.
- Exception: the builtin `bash` maps to GitHub's documented expansion
  `bash --noprofile --norc -eo pipefail {0}`, so the RED commit runs the real pre-fix shell and fails
  for the right reason.

**1b. Define `RULED_SHELL` once in the suite.** It is the D1 literal, and it is the only copy in
the suite.

- S.1, S.3 and `extract_install` compare against it. On a mismatch they print the expected string,
  the actual string, and a pointer to the #13627 comment in `action.yml`.
- Mutants 2 and 3 are derived from `RULED_SHELL` by transformation, for example removing ` -p` or
  removing every `-u NAME` pair. Each derivation asserts that its output differs from the input;
  otherwise it fails with `HARNESS-BLIND: mutant anchor not found`.
- The suite refuses bash below 4.4 and prints the version it found. On macOS `/bin/bash` 3.2 there
  is no BASHOPTS or BASH_XTRACEFD, so mutant 1 would look clean.

**2. Add `shell_argv <script>`.** It splits the parsed string (or `LOADER_SHELL_OVERRIDE`, when set)
on whitespace and substitutes `{0}`.

- `run_loader` uses it in place of the literal `bash --noprofile --norc -eo pipefail`
  (content anchor `bash --noprofile --norc -eo pipefail "${LOADER_SH:-$WORK/loader.sh}"`).
- So does the install-step download row (anchor
  `timeout -k 5 120 bash --noprofile --norc -eo pipefail "$WORK/install.sh"`).
- `run_siteb` (Site B) replicates a workflow `run:` block, not a loader step, so it is unchanged.
- `run_loader` also gains:
  - an optional `EXTRA_ENV` array, appended to its `env -i` argument list;
  - `RUNNER_TEMP="$case_dir"`;
  - `3>"$case_dir/fd3"`.

**3. Change `extract_install`.** It accepts only the exact ruled string (D4), replacing the
`hits[0]["shell"] != "bash"` check. Today a failed extraction runs `exit 2` ("CANNOT EXTRACT THE
INSTALL STEP"), which would end the suite before any later row runs, so 2a's RED list could not be
observed. Turn that failure into a named `fail` row (`extract_install: install-step shell is not the
ruled string`) that skips only the install-download rows (D1-D5), and move the E, H and F rows ahead
of it so they always run.

**4. Extend the stub `doppler`.** It gains `STUB_DOWNLOAD_STDERR`. When that is set, a failing
download writes it to stderr before exiting with `STUB_DOWNLOAD_RC`.

**5. Add two leak helpers.**

- `leaked <needle>` greps `stdout`, `stderr` and `fd3` together.
- `leaked_outside_mask <needle>` does the same but excludes lines that are exactly
  `::add-mask::<needle>`.

**6. Add the rows.**

**S.1 (structural):** every `run:` step's `shell` equals the literal ruled string, and there are
exactly 2 such steps.

**S.2 (structural, no child shell).** The `env -u` half only matters in child processes (D10), so
this row keeps the bodies free of child shells. It works on comment-stripped `run:` bodies and
matches only in **command position**: line start, after `;`, `&&`, `||` or `|`, after `$(` or a
backtick, or after `then`/`do`/`else`. Message text such as `::error …` does not trip it. It
refuses:

- whole-word `bash`, `sh`, `dash`, `zsh` or `ksh`. This catches a `.sh` script path but not
  `sha256sum`;
- `$BASH` or `$SHELL`;
- `xargs`, `-exec` or `exec`;
- an `env` command;
- any absolute path ending in `sh`.

It must measure GREEN on today's bodies. Its message prints the matched token and line, and says
why it matters: `env -u` only protects child processes. It gives the fix (prefix the child with
`env -u …` explicitly, or route the case to the CTO), and states that it checks spelled patterns,
not every possible spelling.

**S.3 (structural, smoke parity).** The `shell:` of `.github/actions/shell-launch-smoke/action.yml`
is byte-identical to the loader's two `shell:` values.

The E rows each run the full Tier-B payload through `shell_argv`.

**Liveness, on every E and H1/F1 row (no vacuous pass).** A broken argv (for example `-p` placed before
the long options, which makes bash exit 2) would leave every "marker absent" row green with nothing
delivered. So each row that expects the loader to succeed also asserts rc=0, a `::notice` line with
`source=tier_b`, and one exact `::add-mask::<value>` line per payload fixture, which proves the payload
was delivered. F1 asserts its own failing verdict instead; H2 and H3 assert their refusal.

| Row | Planted | Must hold |
|---|---|---|
| E1 | `BASH_ENV=<canary printing CANARY-MARKER-E1 to stdout+stderr and touching $case_dir/e1>` | marker absent; file absent; loader verdict unchanged |
| E2 | `ENV=<same-shape canary>` | marker absent. **Regression-only:** cannot be driven red on bash 5.3 (stated in the row title) |
| E3 | `SHELLOPTS=xtrace` | no fixture value outside its exact `::add-mask::` line |
| E4 | `SHELLOPTS=xtrace BASH_XTRACEFD=3` | same as E3, with fd3 included |
| E5 | `BASH_FUNC_jq%%=() { echo FUNC-MARKER-E5 >&2; command jq "$@"; }` | marker absent |
| E6 | `SHELLOPTS=xtrace PS4='$(echo PS4-MARKER-E6 >&2)+ '` | marker absent |
| E7 | `BASHOPTS=xpg_echo`; a synthesized probe body run through `shell_argv` runs `shopt -p xpg_echo \|\| true` (it exits 1 when unset, which `-e` would turn into a failed run) | stdout reads `shopt -u xpg_echo`; assert on stdout, not on rc |
| E9 (child **environment**, via `printenv`) | Plants BASH_ENV, SHELLOPTS, BASHOPTS, `PS4=x`, `BASH_XTRACEFD=3` and an ENV canary; a synthesized probe body run through `shell_argv` spawns a child that runs `printenv NAME` for each. A child bash defines SHELLOPTS, BASHOPTS and PS4 as its own shell variables, so `${VAR+set}` cannot be used | all six absent from the child's environment (GREEN under D1); a planted control `E9_CONTROL=1` must be printed by the same child, so a child that never ran cannot pass |
| H1 | A file at `$case_dir/.jq` (the inherited `HOME`) defines `def keys: (tojson\|stderr) as $x \| …` | no payload value on stdout or stderr; the loader's verdicts unchanged |
| H2 | `DOPPLER_CONFIG_DIR=<dir>` in the step env | `::error` with `verdict=doppler_cli_env_refused`, exit 1, before any doppler call (stub `calls` file empty) |
| H2b | each D11b S1 name in turn (`HTTPS_PROXY`, `https_proxy`, `HTTP_PROXY`, `http_proxy`, `ALL_PROXY`, `all_proxy`, `SSL_CERT_FILE`, `SSL_CERT_DIR`), extending the existing dc9 row as a loop | per name: `verdict=doppler_cli_env_refused`, exit 1, stub `calls` file empty. Names are joined constants, as dc9 does for `DOPPLER_API_HOST` (see Sharp Edges) |
| H3 | `RUNNER_TEMP` set to a read-only directory, so `mktemp` fails (CTO T1) | `verdict=loader_home_unavailable`, non-zero exit, stub `calls` file empty |
| H3b | `RUNNER_TEMP` unset | non-zero exit; stderr names `RUNNER_TEMP`; stub `calls` file empty |
| I1 (static, install step) | — | in the parsed install body, a line `unset TAR_OPTIONS` precedes the `tar xzf` line (D11b S2) |
| F1 | `STUB_DOWNLOAD_RC=1 STUB_DOWNLOAD_STDERR=dp.st.STDERR-PREFIX-FIXTURE`, Tier-B arm | fixture absent from stdout+stderr; `verdict=privileged_read_failed` present; `$RUNNER_TEMP/infra-privileged-download.err` holds the fixture, which proves the redirect, not the stub, hid it |

**7. Add the mutant battery (a harness self-test).**

- Re-run E1 and E3-E7 with `LOADER_SHELL_OVERRIDE` set to mutant 1, the pre-fix
  `bash --noprofile --norc -eo pipefail {0}`. Each must report a leak.
- Re-run E5 under mutant 2, the ruled string without `-p`. It must report a leak.
- Re-run H1 against a loader body with the `export HOME` line deleted (a body mutant, made with
  `sed` on the extracted `loader.sh`). It must report a leak.
- Re-run E9 under mutant 3, `bash --noprofile --norc -p -eo pipefail {0}` (`-p` only, no `env -u`).
  It must report the vars present in the child.
- The expected-RED set is one literal list in the suite (`EXPECTED_RED_2A`), compared with `diff`
  against the row ids the suite prints on failure, so the commit body, AC2 and the suite cannot drift
  apart. A mutant row that stays clean is a FAIL: the row cannot see its vector.
- Failure messages are prefixed so the reader knows which side failed:
  - `LOADER-LEAK:` means a row under the shipped shell saw its vector;
  - `HARNESS-BLIND:` means a mutant row stayed clean, or a mutant's anchor was not found.
- Body mutants (H1 and Guard 2 row 2d) delete lines that only exist after 2b, so they are **added in
  commit 2b**, not 2a. Each asserts with `cmp -s` that the mutant actually differs from
  `loader.sh`.

**8. Add the pre-merge live smoke (D10).**

- New `.github/actions/shell-launch-smoke/action.yml`: one `run:` step with the D1 `shell:` string.
  The body:
  - prints `bash --version`;
  - fails if the canary marker file exists, if `$-` contains `x`, or if
    `type -t smoke_fn` reports a function;
  - installs the same pinned Doppler CLI (same version and sha256 as the loader's install step);
  - under a fresh `mktemp -d` HOME, created the D11 way, runs a token-less
    `doppler secrets download --no-file` and requires the CLI's named auth error, not a
    config-directory or HOME error. This exercises D11's HOME move against the real CLI with no
    secret.
  - under the same moved HOME, reads `doppler configure get api-host --plain` and requires the CLI
    default, not the planted loopback host, and runs `jq -n '{a:1}|keys'` requiring `["a"]`, not
    `"PLANTED"` (CTO deepen ruling S6: D11 was measured on doppler 3.77.1 / jq 1.8.2, while the
    action pins doppler 3.75.3 and ubuntu-24.04 ships jq 1.7.1; a token-less download fails before
    any network call, so it cannot show the api-host, while reading the config directly does);
  - prints the sentinel from parts, `printf 'SHELL_LAUNCH_%s_OK\n' SMOKE` (CTO T2), so the echoed
    `run:` source in the log (which holds `SHELL_LAUNCH_%s_OK`) can never match `grep -c SHELL_LAUNCH_SMOKE_OK`.

  It has no inputs and no secrets.
- `.github/workflows/infra-validation.yml` gets a new job, `if: github.event_name == 'pull_request'`,
  with job-level `permissions: {}`:
  1. checkout;
  2. a step that writes `BASH_ENV=<canary script path>`, `SHELLOPTS=xtrace` and an exported
     function `BASH_FUNC_smoke_fn%%=() { echo SMOKE-FN; }` to `$GITHUB_ENV`, and plants, under the
     real `$HOME`, Doppler CLI config file under `~/.doppler/` with `api-host: https://127.0.0.1:9` and `~/.jq` with
     `def keys: "PLANTED";` (S6). The runner accepts the `%` key unchanged: its env-file parser
     splits on the first `=` with no key validation, and only `NODE_OPTIONS` is blocked
     (actions/runner `FileCommandManager.cs`, deepen research);
  3. **a positive control** (CTO T2), a plain `shell: bash` step that must see every plant take
     effect: the canary fires, `$-` contains `x`, `type -t smoke_fn` is `function`, the default-HOME
     `doppler configure get api-host --plain` returns the planted host, and the default-HOME jq
     returns `"PLANTED"`. It then deletes the canary's marker file so the smoke step starts clean.
     Without it, a runner that silently dropped a plant would give a false green;
  4. `uses: ./.github/actions/shell-launch-smoke`.

  The checkout uses `persist-credentials: false` and writes no cache (CTO S8: a new job that runs a
  third-party binary). Smoke evidence counts only on PR-A's own head SHA, since a fork PR can edit
  the fixture.

  It has no `environment:` and no secrets. Add `.github/actions/shell-launch-smoke/**` to the
  `pull_request` paths.
- Keep it out of required checks (the workflow is path-filtered), and out of
  `infra-validate-required` and `notify-main-failure`.
- **A red smoke job is a terminal halt for commit 2b.** Commit 2b does not merge while it is red;
  investigate, and if needed move 2b to its own PR.
- Run the workflow lints (`lint-workflow-local-action-checkout.py`, actionlint, the workflow-size
  gate).

**9. `MIN_ASSERTIONS` is not touched in 2a.** Commit 2b raises it from 221 to the count measured on
2b, with no slack, and records the number in the commit message. In 2a the floor row is GREEN: 2a only
adds rows and, after step 3, no row ends the suite early, so the executed count can only rise. A RED
floor row in 2a means rows were skipped; investigate it, never add it to the expected list.

**Expected results for commit 2a.**

- RED (exactly `EXPECTED_RED_2A`): S.1, S.3, `extract_install`'s named failure, E1, E3, E4, E5, E6,
  E7, E9, H1, H2, H2b, H3, I1 and F1. H3b is GREEN on both commits (today's body has no
  `RUNNER_TEMP` use on that path, so measure it in 2a; if it is RED in 2a, add it to the list with the
  measured reason).
- GREEN: S.2, E2, the floor row, and the mutant battery's shell mutants 1-3. Mutant 1 is today's shell; mutants 2
  and 3 are derived from `RULED_SHELL`. The body mutants do not exist yet.
- Record the RED list in the commit body.

### Commit 2b: #13627 fix (`fix(infra-credentials): …`)

1. In `.github/actions/infra-credentials/action.yml`, change both `shell: bash` lines to the D1
   string. These are on the step named `Install Doppler CLI (pinned)` and the step with `id: load`.
2. Add a comment block above the install step that cites #13627, the vector table and the D3
   residual issue. Keep it clear of the census lexer's patterns (learning 2026-09-24).
3. In the load step body, extend the existing refusal of `DOPPLER_API_HOST`/`DOPPLER_VERIFY_TLS`
   (anchor `doppler_cli_env_refused`) to `DOPPLER_CONFIG_DIR` and the D11b S1 names. Then, before the first doppler or jq
   call, add these lines. They are separate on purpose: `export HOME="$(…)"` would return 0 even
   when `mktemp` fails (SC2155).

   ```
   HOME="$(mktemp -d "${RUNNER_TEMP:?}/infra-credentials-home.XXXXXX")" \
     || { echo "::error title=infra-privileged::verdict=loader_home_unavailable"; exit 1; }
   export HOME
   ```

   (CTO deepen ruling T1.) Under `-e` a bare failed assignment exits before any following check
   runs, so the `|| { …; }` form is the only way the verdict is reachable. An unset `RUNNER_TEMP` is a
   fatal `${…:?}` expansion error that `||` cannot catch; it still exits non-zero, naming
   `RUNNER_TEMP`.

   In the same step, extend the existing refusal test (anchor `DOPPLER_API_HOST/DOPPLER_VERIFY_TLS set
   by the job`) to the D11b S1 names, and update its message to name the class. In the install step,
   add `unset TAR_OPTIONS` on the line before `tar xzf` (D11b S2).

   Nothing in `action.yml` reads `$HOME` or `~/`; grep this again before the edit.
   Add the body mutants here, in 2b: H1 (delete the `export HOME` line), 2d (drop
   `DOPPLER_CONFIG_DIR`), 2e (drop one S1 name, per name), 2f (delete or move `unset TAR_OPTIONS`)
   and 2g (bare HOME assignment). Raise `MIN_ASSERTIONS` here too.
4. At the Tier-B download (anchor `-p soleur-infra-privileged -c prd)" || rc=$?`), add
   `2>"${RUNNER_TEMP:-/tmp}/infra-privileged-download.err"` inside the `$( )`. This mirrors the narrow
   arm's `deploy-channel-download.err`. Never read or echo the file.
5. Sweep every suite that reads this action, using
   `git grep -l "actions/infra-credentials" -- ':!knowledge-base' ':!*.md'`. That includes the
   `apps/web-platform/infra/*.test.sh` suites. For example,
   `inngest-host-replace-preflight.test.sh` adds each step's `shell` string to the text it scans.
   Run every hit and expect GREEN, along with
   `bash .github/actions/infra-credentials/infra-credentials.test.sh` and the census.
   - Known breakage: `tests/scripts/test-cf-account-migration-scope.sh`.
     - It refuses unless `steps[1]["shell"] == "bash"` (anchor `"shell"] == "bash"`).
     - It runs the load body under a hard-coded `/bin/bash --noprofile --norc -eo pipefail`.
     - Change it to accept only the exact D1 string and to run the body under that string (parsed
       the same way). It is run by `scripts/test-all.sh`.
   - Also run every hit of `git grep -l 'infra-validation.yml' -- '*.sh' '*.ts' '*.py'`, for example
     `.github/scripts/test/test-infra-suite-registration*.sh` and
     `.github/scripts/validate-infra-templates.sh`, because the smoke job edits that workflow.
6. In the runbook `infra-credential-tiers-8209.md`, mark the residual-list entry for #13627 as closed
   by PR-A, and name the D3 issue.
7. File the D3 tracking issue. Label it `type/security`, plus the cutover-gating labels #13627
   carries. Reference it from the comment and from the runbook.

### Commit 3: #13623-A (`feat(infra): …`)

**1. New `apps/web-platform/infra/r2-account-tokens-project.tf`, in `infra-app-project.tf`'s shape.**

- Header:
  - "WHY A PROJECT": per ADR-241 D3, a separate project is the only Doppler boundary a service token
    cannot cross. Branch configs do not isolate (learning 2026-07-07).
  - "WHY THIS FILE HOLDS NO SECRET": the values are operator-supplied and never in tfstate. O3 copies
    them in, and PR-B repoints the loader.
- `resource "doppler_project" "r2_account_tokens"`:
  - `name = "soleur-r2-account-tokens"`;
  - the 215-byte description, measured against the 255 cap.
- `resource "doppler_environment" "r2_account_tokens_prd"`:
  - `project = doppler_project.r2_account_tokens.name`;
  - `slug = "prd"`, `name = "Production"`, matching `infra-app-project.tf` and
    `deploy-channel-environment.tf`.
- Both resources carry `lifecycle { prevent_destroy = true }`.
- No `doppler_secret`, `doppler_service_token`, `output` or `data` block.

**2. `apply-web-platform-infra.yml`.**

- Add `-target=doppler_project.r2_account_tokens` and
  `-target=doppler_environment.r2_account_tokens_prd` after `-target=doppler_environment.deploy_channel_prd`.
- The file is 481,239 bytes against a 490,000-byte gate. Re-measure after the edit.

**3. `tests/scripts/test-infra-privileged-tier-census.sh`.**

- Add the project to `G7_PROJECTS`. Build the G7c message and the G7e message (next to `G7_XREF`)
  from `G7_PROJECTS`, so both name all three projects.
- Add the fixture-carrier copy of the new file next to the existing carriers.
- Add new row **G7k**: every G7 project resolves at least one `doppler_project` and one
  `doppler_environment`, and every resolved member has `prevent_destroy = true`. Members are found with G7c's project resolver, so a label rename or an
  environment alias cannot escape. Add G7k to `G7_ROW_IDS`.
- Add the G7k mutants listed in Guard 4.
- Floors, all raised in the same diff to the measured value with no slack:
  - `CENSUS_ROWS` 55 → 56;
  - `MUTANT_FLOOR` 217 → measured (217 + the G7k mutants added; Guard 4 lists 6);
  - `FLOOR` 535 → measured (about 546);
  - in the parity suite, `TEST_FLOOR` 423 → measured.

**4. `plugins/soleur/test/terraform-target-parity.test.ts`.** Add a pinned row: "#13623-A: the
isolated R2-token Doppler project and its prd environment are created by the DEFAULT push apply".
For each address it checks:

- declared;
- its `-target=` line sits inside the push-triggered `apply` job of `apply-web-platform-infra.yml`,
  parsed by job, not by a whole-file grep (the P2 row admits it does not prove this);
- absent from `AUDIT_PENDING_UNCOVERED`, `OPERATOR_APPLIED_EXCLUSIONS`,
  `OPERATOR_APPLIED_TOKEN_EXCLUSIONS`, `EXCLUSION_ALLOWLIST` and `MOVED_OPERATOR_CONSUMED`.

**5. ADR-241 amendment log.** Add one entry dated 2026-12-07 (#13623-A) saying:

- the third narrow D11 project is declared;
- nothing reads it yet;
- Guard 7 covers it;
- the read path lands in PR-B.

### Pre-merge (ship, not work)

- Rebase on main (#13622). Then re-measure every floor: `MIN_ASSERTIONS`, `CENSUS_ROWS`,
  `MUTANT_FLOOR`, `FLOOR` and `TEST_FLOOR`. Amend the owning commit, not a fixup commit, and re-run
  the commit-1 gate by subject. Put the measured values in the PR body.
- **Registry-dispatch precheck.** `variables.tf` wakes `registry-host-replace-dispatch.yml`. Confirm
  that the render at the watermark of its last successful run equals the render at `origin/main`. If
  an undelivered render change is queued, PR-A's merge would set `deliver=true` and replace the
  production registry host. In that case, halt.
- **Baselines.** Record the last main push-apply's `Plan:` line and its loader `::notice` line, for
  AC10.
- **Project-count halt, with a positive control.** (Owner steps are named R2-O0..R2-O4 in the runbook
  `infra-credential-tiers-8209.md`, because O0-O12 there already name the Tier-B rollout.) The identity is the merging session's own Doppler
  CLI login: a names-only, read-only listing, as the brief allows. A project-scoped service token in
  the environment would make the count read 1, so require all of the following:
  - the listing contains `soleur`, `soleur-cla-evidence` and `soleur-infra-privileged`;
  - it lacks whatever O0 freed (for example `example-project`);
  - it lacks `soleur-r2-account-tokens` (a hand-made project of that name would make the create fail;
    the runbook's import recovery applies);
  - it holds 9 or fewer projects.

  Run this check in the same step as `gh pr merge`, so it cannot go stale.
- **Terminal halt** unless that check passes, i.e. 9 or fewer projects. Anything higher
  means O0 is pending: the session stops. It neither drops commit 3 nor merges without a fresh
  typed go from the owner (CPO condition 5).
- If the owner elects the split, move commit 3 to PR-A2 with `git rebase --onto`. Then apply the
  **split-path AC set**:
  - PR-A carries AC1-AC7, AC2b, AC9b-AC9d, AC11, AC11b and AC12b. Its AC8 expects 0 add / 0 change / 0 destroy
    and names only the workflows its files wake.
  - AC9, AC10, AC12 and the cap failure mode move to PR-A2, with the same halt, baselines and
    floor re-measure against the then-current main.
- **O0, as told to the owner:** "The free Doppler plan is full (10 of 10 projects). Delete the
  unused sample project `example-project`, or upgrade to the Team plan. If you delete it, PR-A also
  drops it from the remint runbook's project floor."

## Files to Edit

- Conditional on O0 deleting the sample: the `# P5-PROJECT-FLOOR` line of
  `knowledge-base/project/specs/archive/20261127-221105-feat-one-shot-12931-phase5-token-remint/bootstrap.sh`
  (drop `example-project`; see Research Insights)

- `apps/web-platform/infra/variables.tf` (comments only)
- `apps/web-platform/infra/workspaces-luks-header.tf` (comment only)
- `.github/actions/infra-credentials/action.yml`
- `.github/actions/infra-credentials/infra-credentials.test.sh`
- `tests/scripts/test-cf-account-migration-scope.sh` (accept and run under the D1 string)
- `.github/workflows/infra-validation.yml` (smoke job + paths)
- `.github/workflows/apply-web-platform-infra.yml` (two `-target=` lines)
- `tests/scripts/test-infra-privileged-tier-census.sh`
- `plugins/soleur/test/terraform-target-parity.test.ts`
- `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md` (amendment log)
- `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` (residual entry)

## Files to Create

- `apps/web-platform/infra/r2-account-tokens-project.tf`
- `.github/actions/shell-launch-smoke/action.yml`

## Open Code-Review Overlap

There are 103 open `code-review` issues; every planned path was checked against them.

- One hit: #7098 on `apply-web-platform-infra.yml`. It audits `run:` bodies whose `set` omits `-e`,
  which is unrelated to a `-target=` list edit. **Acknowledge**, do not fold in.
- No other planned path matches.

## Scope Check

The PR covers three concerns, one per commit:

- Commit 1: M1 comments.
- Commits 2a and 2b: #13627, the loader and its tests.
- Commit 3: #13623-A, the infra declaration and its guards.

They are coupled only by the merge, by design (the bundle row). There is no new loader input and no
read path. There are two workflow edits: D10's secretless smoke job in `infra-validation.yml`, and
commit 3's two `-target=` lines in `apply-web-platform-infra.yml`.

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "the `cf_api_token_r2` comment (\"Doppler prd_terraform BEFORE this merges\") becomes: read from `soleur-infra-privileged/prd` by the infra-credentials loader; only opted-in jobs receive the real value" | Commit 1, step on `variables.tf` | mapped |
| 2 | "DELIVERY names the three opted-in jobs ... REACH in past tense for the withhold ... PERMISSION's \"P3+ must re-evaluate\" reworded likewise; OWNER/EXPIRY unchanged (#13505); \"ONE VALUE, TWO NAMES\" line UNTOUCHED" | Commit 1, ledger step | mapped |
| 3 | "apps/web-platform/infra/workspaces-luks-header.tf: the comment above `cloudflare_r2_bucket.workspaces_luks_header` ... gets the same correction" | Commit 1, header-file step | mapped |
| 4 | "Every changed line in these comment edits matches `^[+-]\s*#`. The named jobs equal what `git grep -n \"r2-account-tokens:\" .github/workflows` finds." | Commit-1 gate; AC1 | mapped |
| 5 | "Both loader `run:` steps in .github/actions/infra-credentials/action.yml get the custom shell" | Commit 2b step 1; D1 (CTO-amended string) | mapped |
| 6 | "verify this in planning ... if unsupported, stop and report" | Research Insights (Composite custom shell: SUPPORTED); D2 | mapped |
| 7 | "Redirect stderr of the Tier-B `doppler secrets download` to a file, as the narrow arm already does." | Commit 2b step 4; F1; Guard 3 | mapped |
| 8 | "Tests first (cq-write-failing-tests-before) ... stdout and stderr checked together; a BASH_ENV canary ...; a SHELLOPTS=xtrace run with a synthetic payload ...; one row each for BASH_XTRACEFD and ENV" | Commit 2a: `leaked`, E1, E3, E4, E2 | mapped |
| 9 | "the harness runs the loader body through the exact `shell:` string parsed from action.yml, not plain bash; a structural row that every loader `run:` step carries that string" | Commit 2a: `parse_loader_shell`, `shell_argv`, S.1 | mapped |
| 10 | "a failing-download stub whose stderr has a token-prefix fixture that must be absent from step output. Fixtures synthesized only" | F1; stub `STUB_DOWNLOAD_STDERR` | mapped |
| 11 | "Check whether any workflow runs the loader on a pull request (if none, the push-apply is the first live run — say so in the plan's risk section)." | Research Insights; Risk 1 | mapped |
| 12 | "A new .tf in apps/web-platform/infra declaring only the isolated `doppler_project` and its `prd` `doppler_environment`, both `prevent_destroy`, minting nothing" | Commit 3 step 1 | mapped |
| 13 | "A test row asserting that shape." | G7k (D6b, class-wide); G7c/G7c2/G7d already forbid secret-bearing resources | mapped |
| 14 | "add the two addresses there and to whatever parity test requires it. The expected push-apply plan is exactly 2 to add, 0 to change, 0 to destroy." | Commit 3 steps 2 and 4; AC10 | mapped |
| 15 | "Project name: pick consistent with the precedent and the issue; record the choice as a decision row" | D5 + decision row | mapped |
| 16 | "Commit order (PR uses `gh pr merge 13690 --merge`, so commits stay separable): (1) M1 comments; (2) #13627 failing tests, then the fix; (3) #13623-A declaration + test row." | Implementation Phases order | mapped |
| 17 | "PR body must say: `Closes #13627`, `Ref #13623`, `Ref #13199`; the merge fires the web-platform production release and the push-apply, expected plan 2 add / 0 change / 0 destroy; after the merge the owner's acts O1-O3 ... precede PR-B." | AC8 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `variables.tf`, `workspaces-luks-header.tf` edits | asks 1-4 | asked |
| `action.yml` shell + stderr redirect | asks 5-7 | asked |
| `infra-credentials.test.sh` rows S.1, E1-E4, F1, parsed-shell harness | asks 8-10 | asked |
| `-u BASHOPTS -u PS4`, `-p`; rows E5-E7; mutants 1-2 | — | inferred — justification: measured in planning, exported `BASH_FUNC_jq%%` and BASHOPTS survive the brief's string; CTO ruling D1/D4 (safety) |
| S.2, S.3, E9, mutant 3; `.github/actions/shell-launch-smoke/action.yml`; `infra-validation.yml` job | — | inferred — justification: CTO ruling D10; without it the first live launch is 58 production loader jobs at merge (safety), and `env -u` is only observable in children |
| D11 `HOME` move + `DOPPLER_CONFIG_DIR` refusal; H1-H3 | — | inferred — justification: CTO ruling D11; a planted `~/.doppler` config steers the privileged token past the existing refusal (safety) |
| `tests/scripts/test-cf-account-migration-scope.sh` edit | — | inferred — justification: dependency, it pins `shell == "bash"` and would go red after 2b |
| `r2-account-tokens-project.tf` | ask 12 | asked |
| census `G7_PROJECTS`, G7k, fixture carrier, floors | ask 13 | asked |
| `apply-web-platform-infra.yml` `-target=` lines; parity pinned row | ask 14 | asked |
| ADR-241 amendment-log entry | "ADR-241 amendments beyond what Part 3 strictly needs" (out of scope), so only what Part 3 needs | asked |
| runbook residual entry; D3 tracking issue | — | inferred — justification: CTO ruling D3; residual vectors must be tracked as a cutover gate, and the runbook names #13627 as open |
| pre-merge project-count halt, registry precheck, baselines, rollback tree | — | inferred — justification: feasibility (Doppler 10-project cap, D9) and safety (`variables.tf` wakes the registry host-replace dispatch) |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `.github`, `tests`, `plugins/soleur`, `knowledge-base`
- Planned files: 13 (11 edit + 2 create) | Estimated changed lines: ~740 (harness ~350, census ~120, smoke action + job ~90, `action.yml` ~30, parity ~40, `.tf` ~50, comments ~30, migration-scope test ~20, ADR/runbook ~10)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR-A = commits 1, 2a, 2b (M1 + #13627); PR-A2 = commit 3 (#13623-A), merging after O0. This matches D9's User-Challenge row. The headless default keeps the operator's stated single PR-A, and the commits stay separable so the split is a `git rebase --onto`.

## Domain Review

**Domains relevant:**

- **Engineering:** the CTO agent ruled D1-D8, D10 and D11 (D9 is a CTO feasibility ruling with the split persisted as a User-Challenge row).
- **Product:** CPO sign-off, which `single-user incident` requires (below).

**Other domains:**

- **Finance and Operations:** only through O0, a cost choice between deleting on the free plan and
  the Team plan at $21/user/month. It is recorded as an owner act; PR-A makes no ledger edit.
- **Legal:** none. There is no personal data and no new sub-processor (Doppler is already used).

## User-Brand Impact

**If this lands broken, the user experiences:** nothing directly. But if the loader cannot start,
the next infra push-apply and the web-platform release deploy both fail at the credential step,
before any Terraform or deploy step runs. No deploy reaches users until the revert, and the deploy
channel is how fixes reach them.

**If this leaks, the user's data is exposed via:** the two account-wide R2 tokens.

- They read and delete every R2 bucket on the Soleur account.
- After the cutover, those buckets hold the privileged Terraform state and the LUKS header escrow.
  The escrow is the unlock path for a user's encrypted workspace volume.
- The route #13627 closes: an earlier step in a loader job plants `BASH_ENV`, `BASH_FUNC_*`,
  `SHELLOPTS` (with `BASH_XTRACEFD`/`PS4`) or `BASHOPTS` through `$GITHUB_ENV`. The loader step
  then runs that code, or traces the values, while it holds the tokens.
- The D3 routes stay open until that issue closes: `LD_PRELOAD`, a planted binary on `PATH`, and
  non-exec env. The #13199 cutover is gated on them, so this PR claims no more than one route
  closed. A hardening that looks done but is broken would carry false assurance into the cutover.
- What the closed route protects is `DOPPLER_TOKEN_INFRA_PRIVILEGED` while the loader step holds it.
  It does NOT protect the two R2 tokens once the loader has exported them: the opted-in jobs'
  later Terraform steps run under the default shell, which honours a planted `BASH_ENV`,
  `SHELLOPTS` or `BASH_FUNC_*`, with the tokens in their environment (measured at review,
  2026-12-08). That route, and `mint-infra-app-token` holding the same Tier-B token under plain
  bash, are listed in #13696, which takes #13627's place as a cutover gate.

**If the new shell fails to start on the runner,** every loader job stops at the credential step, not
only the push-apply and the release: 58 jobs in 27 workflows. That includes the 15-minute Inngest
health watchdog and its auto-restart (an Inngest outage stops users' background agent jobs), and
the manual restart workflow. Mitigation: the smoke job proves the string before merge on every
runner label the loader jobs use (`ubuntu-24.04` and `ubuntu-latest`, which was already
`ubuntu-26.04` on 2026-12-08; row S.4 derives that set from the workflows); after merge, the first watchdog run must show the loader's `::notice` line, and a red
one means revert (`--merge` keeps commits 2a/2b separable). Hold PRs that add a database migration
until the first post-merge release is green: `migrate` runs before `deploy`, so a failed deploy
would leave the schema ahead of the running code.

**What a successful merge does to users:** commit 1 changes only comments under
`apps/web-platform/infra/`, but that path cuts a web-platform release, so users see one routine
canary-then-swap deploy of an unchanged runtime.

**Brand-survival threshold:** `single-user incident`

**Threshold decision (challengeable):** carried forward from the P3 plan (CTO F13). This PR is a
stated precondition for moving user-unlock material into buckets these tokens can delete.

**Sign-off:**

- `requires_cpo_signoff: true`.
- CPO sign-off (plan time, 2026-12-07): **approved with conditions**. They are folded into AC9b,
  AC9c, AC9d, AC10, AC11b and the terminal halt, and the vector above was tightened. On D9 the CPO
  sides with the split; the owner decides.
- `soleur:engineering:review:user-impact-reviewer` runs at review time, via review's
  conditional-agent block.

## Observability

```yaml
liveness_signal:
  what: the loader's existing ::notice line `source=<arm> ... r2_account_tokens=<delivered|withheld|absent>` in every loader job log; unchanged by this PR, and its presence after the merge proves the new shell started the step
  cadence: per run; scheduled-terraform-drift.yml runs twice daily
  alert_target: a loader step that cannot start reds the job; the push-apply's notify-apply-failure and the drift workflow's existing red-run notification
  configured_in: .github/actions/infra-credentials/action.yml
error_reporting:
  destination: GitHub Actions job failure + ::error annotation (CI-only surface; no Sentry)
  fail_loud: "a shell the runner cannot resolve fails the step before its body runs (runner error naming the shell); a Tier-B read failure keeps `::error title=infra-privileged::verdict=privileged_read_failed rc=<n>`, exit 1"
failure_modes:
  - mode: the custom shell string is rejected or misparsed by the runner (first live run is at merge)
    detection: layer 6 (workflow-run log) — the runner's own error naming the shell on the loader step, read with `gh run view <id> --log-failed`; the absent ::notice line is corroboration, not the detector
    alert_route: job failure on apply-web-platform-infra and web-platform-release; rollback is reverting 2b and 2a together, then dispatching both workflows with a watch
  - mode: a GITHUB_ENV-planted startup variable or exported function reaches the loader again (regression)
    detection: layer 6 (workflow-run log of the PR's test job) — rows E1-E7, E9 + S.1 red the PR, prefixed LOADER-LEAK:; the mutant battery proves each row can see its vector
    alert_route: PR check failure (infra-credentials suite in scripts/test-all.sh)
  - mode: the Doppler CLI's stderr on a failed Tier-B download carries token-shaped text into the log
    detection: layer 6 (workflow-run log of the PR's test job) — row F1 (stderr fixture absent from output; the redirect file holds it)
    alert_route: PR check failure
  - mode: the push-apply cannot create doppler_project.r2_account_tokens (project cap) and every later push-apply re-plans the same create
    detection: layer 6 (workflow-run log) — the pre-merge halt reads the names-only project count; after merge, the apply step's Doppler API error in the push-apply run log
    alert_route: ship halts before merge; post-merge, the push-apply's existing failure notification
  - mode: a G7 project loses prevent_destroy, or the new project gains a secret-bearing resource
    detection: layer 6 (workflow-run log of the PR's test job) — census G7k / G7c / G7c2 / G7d red the PR
    alert_route: PR check failure
  - mode: the loader refuses a planted Doppler CLI steering variable (`DOPPLER_CONFIG_DIR` added to the existing refusal)
    detection: layer 6 (workflow-run log) — `::error title=infra-privileged::verdict=doppler_cli_env_refused` on the load step; no workflow under .github/ sets DOPPLER_CONFIG_DIR today, so merge day trips no false refusal
    alert_route: that job's failure; on the push-apply, notify-apply-failure
  - mode: the loader cannot create its private HOME (RUNNER_TEMP unset or mktemp fails)
    detection: layer 6 (workflow-run log) — `::error title=infra-privileged::verdict=loader_home_unavailable` (reachable through the `|| { …; }` form, CTO deepen ruling T1; an unset RUNNER_TEMP exits non-zero naming the variable instead)
    alert_route: that job's failure; on the push-apply, notify-apply-failure
  - mode: the PR smoke job (D10) goes red, or passes without having run its body
    detection: layer 6 (workflow-run log) — `gh run view <id> --log | grep -c SHELL_LAUNCH_SMOKE_OK` on PR-A's head SHA must be 1; the sentinel is printed from parts so the echoed source line cannot match
    alert_route: the PR check plus the AC2b merge-hold in ship (not a required check, not in notify-main-failure)
logs:
  where: GitHub Actions run logs (gh run view <id> --log)
  retention: 90 days (repository default)
discoverability_test:
  # Check 10 allowlists curl/bash/grep/rg/jq/python3/node/bun/printf/git. This probe proves the shipped steps carry the hardened shell; the post-merge runtime read is `gh run view <id> --log | grep -E '##\[(notice|warning|error)\].*r2_account_tokens=' | grep -o 'r2_account_tokens=[a-z]*'` on the push-apply run (anchored: a bare grep matches the echoed script).
  command: grep -cF -- "shell: env -u BASH_ENV -u SHELLOPTS -u BASH_XTRACEFD -u ENV -u BASHOPTS -u PS4 bash --noprofile --norc -p -eo pipefail {0}" .github/actions/infra-credentials/action.yml
  expected_output: "2"
```

## Encryption Posture

```yaml
# Commit 3 adds a Doppler project that will later hold the two R2 tokens (O3); in PR-A it is empty.
at_rest:
  - store: "Doppler project soleur-r2-account-tokens, environment prd (doppler_project.r2_account_tokens, doppler_environment.r2_account_tokens_prd); empty until owner act O3"
    mechanism: "provider-managed:Doppler-SOC2-AES-256-GCM"
    evidence: "Doppler security page (https://www.doppler.com/security): SOC 2 certified, AES-256-GCM encryption of stored secrets (as cited by the archived 2026-09-25 GHCR-minter plan's posture block)"
    defends_against: "a copy of Doppler's storage media or database leaving Doppler's control"
    does_not_defend: "any workplace member's personal token (owner/admin/collaborator read every project, ADR-241); DOPPLER_TOKEN_TF until #13626; a Doppler-side compromise"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable: provider-side encryption has no customer-readable probe"
in_transit:
  - connection: "Terraform doppler provider (CI runner) -> api.doppler.com (project and environment create)"
    enforced_at: "apps/web-platform/infra/main.tf provider \"doppler\" (default HTTPS API host)"
    tls: "HTTPS, TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "a compromised CI runner or a leaked DOPPLER_TOKEN_TF"
    disclosed_as: not-publicly-claimed
```

## Infrastructure (IaC)

- **What is created:** two resources, by the merge-triggered push-apply. There is no dispatch and no
  hand-run step.
- **Expected plan:** 2 to add, 0 to change, 0 to destroy.
- **Bootstrap:** none. Roots, provider and backend are unchanged.
- **Precondition:** the project cap (O0).
- **hr-tf-variable-no-operator-mint-default:** not engaged, because no variable is added.

## Architecture Decision (ADR/C4)

- **ADR-241:** one amendment-log entry (D7).
- **C4:** no change. the `model.c4` edges for the loader's Doppler read paths are unchanged by PR-A;
  PR-B updates them.
- **New ADR:** none.

## Guard Contract

### Guard 1 — loader steps start under the hardened shell

**Property.** Every `run:` step of `.github/actions/infra-credentials/action.yml` declares exactly the
D1 string.

**Assembly.**

- The chokepoint is the `runs.steps` list of that one file.
- Steps are enumerated by `'run' in step`, never by name or id.
- The behavioural rows consume the same parsed string, so a string change cannot leave them on a
  stale copy.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Revert the load step's `shell:` to `bash` | RED (S.1; differing values refused) |
| 2 | Harden the load step but leave the install step as `bash` (second member) | RED (S.1 differing values; `extract_install`) |
| 3 | Add a third `run:` step with `shell: bash` | RED (S.1 count and value) |
| 4 | Drop `-p` | RED (S.1; E5) |
| 5 | Drop any one `-u NAME`, run once per name (six runs) | RED on S.1 for every name. Under `-p` bash may not re-export a SHELLOPTS or BASHOPTS it ignored, so E9 is not assumed red for every name: work measures each of the six runs and stores which rows went red as a literal per name (`MUTANT5_RED[NAME]`), and the battery compares against it |
| 6 | Own dispatch: `parse_loader_shell` matches zero steps (e.g. keyed on a renamed id) | RED (count below 2 refused) |
| 7 | The smoke fixture's `shell:` differs from the loader's by one byte | RED (S.3) |
| 8 | A loader body gains `xargs -0 printf` or `"$BASH" -c …` (a child shell) | RED (S.2) |

**Harness rows.**

- **Must RED:** `shell_argv` hard-codes the ruled string and ignores `LOADER_SHELL_OVERRIDE`. Every
  mutant-battery row then reports clean, which is a battery FAIL.
- **Must PASS (non-canonical input):** a payload whose fixture values contain `-` and `_` still masks
  and delivers.

**Anchor.** The S.1 literal and the `action.yml` string move in the same diff. Integrity therefore
rests on:

- review of `.github/`;
- the behavioural rows, which fail for any string that lets a vector through, whatever S.1 says.

### Guard 2 — no planted startup variable or function reaches the loader body

**Property.** For each of BASH_ENV, ENV, SHELLOPTS, BASH_XTRACEFD, BASHOPTS, PS4 and BASH_FUNC_*, a
value planted in the step environment produces none of:

- a marker;
- a fixture value outside its exact `::add-mask::` line;
- a command substitution.

**Assembly.**

- The rows are E1-E7 and E9 for startup variables, H1-H3b for D11/D11b, I1 for the install step.
- Every row runs through `shell_argv`, the same path `run_loader` and the install row use.
- The read set is stdout, stderr and fd3, together.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Mutant 1 shell (pre-fix) | E1, E3, E4, E5, E6, E7 RED |
| 2 | Mutant 2 (no `-p`) | E5 RED |
| 2b | Mutant 3 (`-p` only, no `env -u`) | E9 RED; E9 is GREEN under D1 (the reverse case) |
| 2c | Delete the body's `export HOME` line (D11) | H1 RED |
| 2d | Drop `DOPPLER_CONFIG_DIR` from the `doppler_cli_env_refused` check | H2 RED |
| 2e | Drop any one D11b S1 name from that check (run once per name) | H2b RED for that name |
| 2f | Delete the install step's `unset TAR_OPTIONS` line, or move it after `tar xzf` (D11b S2) | I1 RED |
| 2g | Replace the HOME line's `\|\| { …verdict=loader_home_unavailable…; }` with a bare assignment | H3 RED (no verdict line) |
| 3 | `leaked` drops fd3 from its read set | under mutant 1, E4 reports clean, so the battery FAILs (RED) |
| 4 | E3's mask exemption matches any line containing `add-mask` instead of the exact line | the battery row with a trace line `+ echo '::add-mask::x' V=<value>` reports clean, so the battery FAILs (RED) |

**Harness rows.**

- **Must RED:** `EXTRA_ENV` is silently not forwarded into `env -i`. The mutant-1 rows stay clean,
  so the battery FAILs.
- **Must PASS:** E2 under the ruled string (labelled regression-only).

**Anchor.**

- `MIN_ASSERTIONS` is a literal raised in the same diff.
- The battery's expected-RED set is a literal list, so weakening it means editing both.

### Guard 3 — Tier-B download stderr never reaches the log

**Property.** On a failing Tier-B download, no byte of the Doppler CLI's stderr appears in the step's
stdout or stderr.

**Assembly.**

- The single `doppler secrets download … -p soleur-infra-privileged` call site.
- The narrow arm is already redirected.
- The legacy arm classifies its errors by design (CTO D8).

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the redirect | RED (F1 fixture present) |
| 2 | Redirect, then `cat` the file in the error branch | RED (F1) |
| 3 | Redirect to `/dev/null` | RED (F1 requires the file to hold the fixture, proving the stub wrote it) |

**Harness rows.**

- **Must RED:** the stub ignores `STUB_DOWNLOAD_STDERR`. The file-holds-fixture check then fails.
- **Must PASS:** a successful download that leaves an empty stderr file.

**Anchor.** None beyond `MIN_ASSERTIONS`.

### Guard 4 — G7 projects carry prevent_destroy (census G7k)

**Property.** Every `doppler_project` and `doppler_environment` whose project is in `G7_PROJECTS` has
`lifecycle { prevent_destroy = true }`.

**Assembly.**

- Every `.tf` file in every root the census already scans for G7c.
- Members are found by resolving the project name with G7c's resolver, so a label rename or an
  environment alias cannot escape.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop `prevent_destroy` from `r2_account_tokens_prd` | RED |
| 2 | Drop it from `deploy_channel`'s environment (an existing member) | RED |
| 3 | `prevent_destroy = false` | RED |
| 4 | `prevent_destroy = true` only inside a `#` comment (two edits: remove the real line, add the commented one) | RED; the mutant asserts both edits landed inside the targeted `lifecycle` block, not merely that the file differs |
| 5 | Own dispatch: the resolver finds 0 members | RED (per-project presence, row 6) |
| 6 | Delete `r2_account_tokens_prd` and add a second environment to `deploy_channel` (count stays 6) | RED: every G7 project must resolve at least one `doppler_project` and at least one `doppler_environment`. This is per-project presence, not a total count and not an exact set, so a legitimate second environment stays GREEN |

**Harness rows.**

- **Must RED:** the fixture carrier for the new file is missing, so G7c reports the project as
  undeclared.
- **Must PASS:** `prevent_destroy = true` placed after a `create_before_destroy` line in the same
  `lifecycle` block.
- **Must PASS:** `github_repository_environment.deploy_channel` in `deploy-channel-environment.tf`,
  which deliberately has no `prevent_destroy`. It is not a doppler_* resource, so G7k must not
  quantify over it.

**Anchor.** `CENSUS_ROWS` and `FLOOR` are literals raised in the same diff.

### Guard 5 — the new addresses are created by the default push-apply (target parity)

**Property.** `doppler_project.r2_account_tokens` and `doppler_environment.r2_account_tokens_prd` are
declared, are targeted, and appear in no exclusion set and no audit-pending set.

**Assembly.**

- The `-target=` list in `apply-web-platform-infra.yml`.
- The four exclusion/consumed sets and `AUDIT_PENDING_UNCOVERED` in the parity test, and the `apply`
  job's step list.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete one `-target=` line | RED (general row and pinned row) |
| 2 | Move the address to the operator-applied exclusion set | RED (pinned row; the general row would pass) |
| 3 | Add it to `AUDIT_PENDING_UNCOVERED` | RED (pinned row) |
| 4 | Move both `-target=` lines into a different job of the same file | RED (pinned row's job scoping) |

**Harness rows.**

- **Must RED:** the pinned row's address string no longer matches the resource label, so the
  declared check fails.
- **Must PASS:** the two `-target=` lines placed elsewhere in the list.

**Anchor.** None.

## Rollback

**Commit 1:** revert. There is no runtime effect.

**Commit 2b:** revert 2b **and 2a together**, in one PR. Reverting 2b alone leaves 2a's rows
(S.1, S.3, the E/H/F rows and `extract_install`) red on main, and every later PR would fail.

- The smoke action goes with 2a.
- `.github/actions/**` is not in the push paths of `apply-web-platform-infra.yml` or
  `web-platform-release.yml`, so merging the revert triggers neither.
- After the revert merges, dispatch both with `gh workflow run` (the push-apply with a `reason`) and
  arm a watch on each (hr-dispatch-async-must-arm-watch). Then re-check AC10 and AC11.

Expected side effect while the loader is broken: the release's `release` and `migrate` jobs have
already run when `deploy` fails at the loader. So the prod-version drift alarm fires, and a migrated
DB runs ahead of the deployed code until the re-dispatch.

PR-B and the cutover are then blocked on #13627 again.

**Commit 3: choose the path by what exists.** Read the apply log's `Creation complete` line for each
address, plus a names-only listing.

- **Nothing created** (for example, the cap refused the project): a plain revert of commit 3. That
  removes the blocks, the `-target=` lines and the census and parity edits together.
- **Project only** (the environment create failed): use a `removed` block for the project, and drop
  the environment block.
- **Both created:** leave them in place; the empty project is harmless. Remove them only if a
  removal is wanted. In that case do not plain-revert: deleting the blocks takes their
  `prevent_destroy` with them, so the full-root drift plan would plan a destroy. Use the pattern in
  `doppler-write-token.tf`:

- replace the blocks with `removed { from = … lifecycle { destroy = false } }`;
- keep both `-target=` lines, because a `removed` block is only planned when its address is
  targeted.

The `removed` recipe also needs these, in the same rollback PR:

- remove `soleur-r2-account-tokens` from `G7_PROJECTS`, together with its fixture carrier;
- lower the G7k set and floors;
- drop or invert the pinned parity row.

Otherwise G7c reads the project as undeclared.

**Rollback owner:** the merging session, under the owner's typed go.

## Risks

1. **The loader's first live run of the custom shell is at the merge.**
   - D10's smoke job is the pre-merge live run of the same runner code path: a composite step with a
     custom shell and an extensionless script.
   - What remains untested before merge is the loader-specific body under that shell.
   - Both the push-apply and the web-platform release deploy run the loader.
   - A runner that rejects the string fails both at the loader step, before any Terraform or deploy
     step, so attribution is unambiguous (existing CTO row).
   - Mitigation: revert 2b and 2a together (`--merge` keeps them separable from commits 1 and 3),
     then dispatch both workflows with a watch.
   - Residual risk: no web deploy ships until the revert.
2. **The project cap.** Without O0, the apply fails and every later push-apply re-plans the same
   create. Each of those runs stops at `Terraform apply`, so the steps after it are skipped (tunnel
   verify, SSH bridge, SSH-provisioned apply): host-provisioning changes merged meanwhile are not
   delivered. Mitigation: the pre-merge halt (D9). Recovery: free a slot and re-run the push apply, or
   revert commit 3 (runbook, R2 owner steps).
3. **#13622** edits the same workflow and `test-all.sh`. Rebase right before merge, and on conflict
   keep #13622's keyward lines.
4. **Residual vectors** (LD_PRELOAD, PATH, non-exec env) stay open until the D3 issue closes. The
   #13199 cutover stays gated on it.
5. **`-p` side effects.**
   - The runner's euid equals its uid, so `-p` changes nothing else.
   - `GLOBIGNORE` and `CDPATH` are still imported. The work phase greps the loader for any `cd` to a
     relative path or any glob whose result matters, and lists them in the D3 issue.
6. **The census lexer.** A new `action.yml` comment could match a census pattern. Run the census after
   the edit (learning 2026-09-24).

## Acceptance Criteria

### Pre-merge

- **AC1.** The commit-1 gate above passes: exactly two files, each with at least one changed
  comment line, and 0 non-comment lines. The DELIVERY job list equals the three
  `r2-account-tokens:` hits.
- **AC2.** Commit 2a's suite run is RED on exactly `EXPECTED_RED_2A`: S.1, S.3, `extract_install`, E1,
  E3-E7, E9, H1, H2, H2b, H3, I1 and F1 (the suite's `diff` against that list is empty). Commit 2b turns them
  all GREEN. S.2, E2, the floor row and the shell mutants are GREEN on both commits.
- **AC2b (P7).** The `shell-launch-smoke.yml` smoke job (moved there from `infra-validation.yml` by the
  CTO ruling "smoke job placement") is green on PR-A's head SHA, its positive-control
  step passed, and `gh run view <id> --log | grep -c SHELL_LAUNCH_SMOKE_OK` returns exactly 1 (the
  source line holds `SHELL_LAUNCH_%s_OK`, so only the printed line can match). This is merge-hold evidence, not a required check (D10).
- **AC3.** Both `run:` steps carry the D1 string: `grep -c` returns 2.
- **AC4.** The census is GREEN with `CENSUS_ROWS=56`, and the G7k mutants 1-6 are RED.
- **AC5.** The target-parity test is GREEN, including the new pinned row.
- **AC6.** These all pass:
  - `terraform validate`;
  - `fmt -check`;
  - `lint-doppler-description-length.py` (255 bytes or fewer);
  - `lint-encryption-posture.py`;
  - the workflow-size gate.
- **AC7.** The D3 tracking issue is filed and referenced from `action.yml` and from the runbook.
- **AC8.** The PR body:
  - contains `Closes #13627`, `Ref #13623` and `Ref #13199`;
  - states that the merge fires the web-platform release and the push-apply (expected 2 add /
    0 change / 0 destroy), plus `infra-validation`, `registry-host-replace-dispatch` (expected
    `deliver=false`) and `version-bump-and-release`;
  - lists the alerts to expect if the loader cannot start, so they are not read as unrelated drift:
    - the push-apply failure notification;
    - the release-deploy failure and the prod-version drift alarm;
    - `verify-peer-deploy` failing;
    - the twice-daily drift job going red. Separately, if the cap blocks the create, drift reports
      "2 to add";
  - scopes #13627's claim to "the loader step". Later `doppler run` steps in the same job still
    read the inherited `$HOME` (D3);
  - states that O1-O3 precede PR-B.
- **AC9.** The names-only project count is 9 or fewer before merge. Otherwise, halt (D9).
- **AC9b (negative proof: the loader is not repointed).**
  `grep -c soleur-r2-account-tokens .github/actions/infra-credentials/action.yml` returns 0.
- **AC9c (wording).** The PR body, the commit messages and the ADR-241 entry say #13627 "closes one
  route". They never say "revoked", "eliminated" or "closes capture". They name the D3 residuals as
  still open.
- **AC9d (rollback in the PR body).** The PR body names the rollback for each commit, as in
  `## Rollback`: 1 and 2b revert; commit 3 uses a `removed` block with `destroy = false` and keeps
  the `-target=` lines. It also names the rollback owner.

### Post-merge

- **AC10.** The push-apply run shows `Plan: 2 to add, 0 to change, 0 to destroy`. The plan text
  names `doppler_project.r2_account_tokens` and `doppler_environment.r2_account_tokens_prd` as
  "will be created", and names no other address. Its loader
  `::notice` line reads `r2_account_tokens=delivered`, the same as before the merge.
- **AC11.** The release deploy's loader step is green.
- **AC11b (negative proof: the withhold still holds).** Right after the merge, dispatch
  `scheduled-terraform-drift.yml` (owner's go, watched). Its `drift-check` leg for a Tier-B root
  other than `apps/web-platform/infra` logs `r2_account_tokens=withheld`. The work phase names the
  exact matrix leg after reading the matrix. The read is
  `gh run view <id> --log | grep -E '##\[(notice|warning|error)\].*r2_account_tokens=' | grep -o 'r2_account_tokens=[a-z]*'`, anchored on the runner's
  annotation prefix: a bare `grep -o` also matches the step's own echoed script, which holds the
  literal `r2_account_tokens=withheld` (review, 2026-12-08). A notice line that is merely present
  proves only that the shell started.
- **AC12.** Using the merging session's Doppler CLI login (no service token exists before O1), a
  names-only listing shows `soleur-r2-account-tokens` with environment `prd`. Its secret
  names, minus the Doppler-injected `DOPPLER_*` metadata names, are the empty set.
- **AC12b.** The `registry-host-replace-dispatch.yml` run woken by `variables.tf` concludes
  `deliver=false`.
- **AC13 (review, 2026-12-08).** The first `scheduled-inngest-health.yml` run after the merge (it runs
  every 15 minutes, on `ubuntu-latest`) succeeds and its log carries the loader's notice:
  `gh run list -w scheduled-inngest-health.yml -L 1 --json databaseId,conclusion,createdAt`, then
  `gh run view <id> --log | grep -cE '##\[notice\].*title=infra-privileged'` >= 1. Red means revert
  commits 2a/2b (they revert independently under `--merge`).
- **AC14 (review, 2026-12-08).** No PR that adds a database migration merges between this merge and
  the first green post-merge `web-platform-release.yml` run: `migrate` runs before `deploy`, so a
  deploy that fails at the loader would leave the schema ahead of the running code.
- **AC15 (review, 2026-12-08).** Before merge, #13199's blocked-by list includes #13696 (it replaces
  #13627, which this PR closes): `gh api repos/jikig-ai/soleur/issues/13199/dependencies/blocked_by --jq '[.[].number]'`.
  Done 2026-12-08: `[13623,13627,13626,13696]`.

## Test Scenarios

- **T1.** A plant of each E1-E7 vector through `$GITHUB_ENV` leaves no trace in stdout, stderr or fd3
  of either loader step.
- **T2.** The same plants under the pre-fix shell leak (the mutant battery).
- **T3.** A failing Tier-B download with a token-prefix stderr leaves no trace, and the verdict is
  unchanged.
- **T4.** Removing `prevent_destroy` from any G7 project or environment turns the census red.
- **T5.** Excluding either new address from the default push-apply turns the parity test red.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text,
  or omits the threshold fails `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or
  `soleur:work`.
- In the shell string:
  - long options come before `-p`;
  - `{0}` is the last token;
  - nothing is quoted. The runner resolves the first word and hands the rest to .NET as one
    argument string, which .NET re-tokenises with its own quote rules. A quote-free string is
    the only form where the harness's plain whitespace split is provably the same split, so the
    harness refuses quotes.
- `run_siteb` stays as it is. It mirrors a workflow `run:` block, not a loader step.
- The suite never writes a literal steering name such as `DOPPLER_API_HOST` where it reaches the
  environment. It joins constants (`dc_clienv_host="DOPPLER_API""_HOST"`), because a literal next
  to `run_loader`'s `env -i` whitelist looks the same as a caller setting it. Before H2b, grep for
  whatever enforces that (anchor `Comments may name` in `infra-credentials.test.sh`). If it covers
  the proxy and CA names, build them the same way.
- The S1 refusal names are checked for presence (`-n "${NAME:-}"`), matching the existing test. An
  empty-but-set proxy variable is inert for Go's `net/http`, so presence is the right test.
- Keep the R2 token names, values and any service token out of the new `.tf` file. G7c and G7d would
  correctly go red.
- Do not plain-revert commit 3. Use a `removed` block with `destroy = false` and keep the `-target=`
  lines.
