---
title: Secret-scanning floor — operator runbook
status: active
audience: operators, on-call, contributors
related:
  - https://github.com/jikig-ai/soleur/issues/3121
  - https://github.com/jikig-ai/soleur/issues/3874
  - https://github.com/jikig-ai/soleur/issues/3877
  - knowledge-base/engineering/operations/golden-tests.md
last_updated: 2026-05-16
---

# Secret-scanning floor

This document is the operator runbook for the secret-scanning floor introduced
in [#3121](https://github.com/jikig-ai/soleur/issues/3121). It covers:

- The rule pack and its allowlist semantics.
- The `# gitleaks:allow` waiver discipline.
- The decision tree when an alert fires (rotate vs. history-rewrite).
- Per-token rotation playbooks.
- The notification flow (Discord, GDPR).
- The forensics workflow (why we don't upload `--report-path` JSON).
- Rule-pack maintenance (adding a new token shape).

## Architecture

Two CI enforcement layers plus a local pre-push scan, one source of truth.

| Layer | Where | When | Bypassable | Purpose |
|---|---|---|---|---|
| **Lefthook `gitleaks-staged`** | local pre-commit | every `git commit` | yes (`--no-verify`, hook removal) | fast feedback before a leak hits the local index |
| **Lefthook `lint-fixture-content`** | local pre-commit | every `git commit` | yes | catches semi-sensitive shapes (real emails, prod-shape UUIDs, Supabase project refs) gitleaks misses |
| **Ship `prepush-secret-scan.sh`** | local, run by `soleur:ship` and the review skill before their pushes | at the call sites that carry the skill text (not every push site) | yes: it runs only where the skill text calls it, so another script's push never reaches it (#11126 tracks the `git push` hook) | catches a secret-bearing commit while its history is still local, where a rewrite can still clear it; CI's scan starts only at the PR |
| **CI `secret-scan` workflow** | GitHub Actions | PR + merge_group + push:main + weekly cron | no (CODEOWNERS-protected) | load-bearing enforcer; the rule's `[hook-enforced: ...]` tag points here |

The Claude Code `PreToolUse` hook `git-commit-secret-scan` scans the would-be index for same-command staging
(`git add -A && git commit`, `commit -a`, a pathspec commit), because the real index does not hold that content
yet when the hook runs (#10696; see `.claude/hooks/README.md` and ADR-301). It is a courtesy layer with a stated
residual set, NOT a claim of full coverage: what an earlier command in the same call changes (a producer,
`sed -i`, an edit of `.gitignore` or config), a script or alias that stages inside, a host without perl, the raw-byte
scan (a clean filter or Git LFS may record other bytes) and checkout / stash / merge / cherry-pick / read-tree /
restore / mv / rm are not simulated. CI stays the enforcer for all of them.

Each trigger scans a **different set of commits** — see
[Ref scope per event](#ref-scope-per-event-which-commits-each-trigger-actually-scans)
below. That distinction is load-bearing: it is what determines whether a finding
on an in-flight branch can redden `main`'s gate.

The local hook is a **fast-feedback courtesy**, not a safety floor. The CI
workflow is what stops a secret from reaching `main`. Operators MUST NOT
disable the CI job to "unblock" a PR; if a finding is a false positive, add
a per-rule `[[rules.allowlists]]` block in `.gitleaks.toml` or a `# gitleaks:allow`
waiver in the source file.

## Smoke matrix is skipped by design on PRs that touch no smoke subject path

The `smoke (<case>)` matrix on a PR is gated by the `smoke-relevance` job (#9727, ADR-276 S1).
It lists the PR's files through the API and writes `smoke=false` only when the list is complete,
current (the PR head did not move) and no file matches `SUBJECT_RE` (in that job's step body). The
subject set is a superset of what the ten cases execute, read or create: `secret-scan.yml`,
`.gitleaks.toml`, `.gitleaksignore`, anything under `apps/web-platform/scripts/`, `.gitignore` or
`.gitattributes` at any depth, any path component named `smoke` (a directory or a file), everything
at and under `apps/web-platform/test/__synthesized__`, the directories the cases `mkdir -p` on the
way to a fixture (a tracked file at one of those paths would collide), `gitleaks` /
`gitleaks.tgz` at the repo root, and this runbook by exact path (the rename-laundering case only
quotes it in a `::warning::` message; listing it is over-inclusive on purpose, so a docs-only edit of
this page runs the matrix).

For such a PR the matrix renders as ONE skipped row named `smoke (${{ matrix.case }})` (GitHub does
not expand the matrix of a skipped job into ten rows), not ten grey rows. That is intended, not a
stall.

The gate **fails open**: a failed or partial file-list fetch, an empty list, an entry count that
differs from the event's `changed_files`, a list at the API's 3000-entry cap (`CHANGED_FILES >= 3000`),
a failed head lookup, a PR head that moved since the event, a matcher error, or a failure of the job
itself all leave the matrix running. To force the smoke matrix on a PR, touch a subject file. The
`secret-guards` required umbrella context (#12089) — whose five member verdicts (`scan`,
`lint-fixture-content`, `allowlist-diff`, `rename-guard`, `waiver-discipline`) cover the retired
per-gate contexts — has no `needs:` edge to the gate and runs on every PR as before. `smoke` must
never become a required context: a required rollup would make `skipped` read as green and turn this
cost optimisation into a control (ADR-032; `scripts/secret-scan-smoke-gate.test.sh` asserts neither
`scripts/required-checks.txt` nor the canonical ruleset JSON names a `smoke` context).

The gate is a cost optimisation, not a control. `scripts/secret-scan-smoke-gate.test.sh` pins it,
and CODEOWNERS covers the workflow and that suite, but code-owner review is **advisory until the CI
ruleset requires it**: a PR can edit the gate and its suite together.

### Reading the verdict (agents and operators)

The step summary and the job outputs have no API. The verdict is a `::notice::` annotation, readable
as soon as the gate job has finished, even while the rest of the run is still going:

```bash
JOB_ID=$(gh run view <run-id> --json jobs --jq '.jobs[]|select(.name|startswith("smoke-relevance"))|.databaseId')
gh api "repos/{owner}/{repo}/check-runs/$JOB_ID/annotations" --jq '.[].message'
```

The message reads `smoke-relevance: smoke=<true|false> (<reason>)`; every `true` carries the reason it
failed open or the subject path rule that fired. `gh run view --job "$JOB_ID" --log | grep
'smoke-relevance: smoke='` prints the same line, but only once the whole run has completed (while it is
in progress `gh` answers that logs are not available yet).

Observed on the real runner before merge (scratch commits on this PR, reverted): with the subject
alternatives this PR touches neutralised, run 37861019697 gave `smoke=false (no subject path changed)`
and the matrix posted one skipped row, `smoke (${{ matrix.case }})`; with the step forced to fail, run
37861115263 failed the gate and all ten legs ran.

### Accepted residuals

- A runner-image or tool change is no longer surfaced by every PR's smoke run; the next PR that
  touches a subject path is the drift canary for it.
- The file list can be stale for the window of GitHub API lag; the head check narrows that window
  but cannot close it.
- A cancelled run skips the matrix (`!cancelled()` stops a superseded run); the superseding run
  decides.
- The suite's operand anchor derives the subject set from the smoke job by membership: a whole token
  that is a tracked file, or a nested tracked directory. It cannot see a glob (`cat scripts/lint-*.sh`),
  a directory change followed by a bare name (`cd scripts && bash lint-workflows.sh`), a path composed
  from a variable, or a bare top-level directory word (`ls scripts`). A future smoke step that reads an
  input only in one of those forms would not be flagged, so a PR editing that input could skip the
  matrix. The `secret-guards` member scanners still run on every PR, and review of the new step is the check.
  These forms are recorded as decisions (shape rows expecting zero operands) in
  `scripts/secret-scan-smoke-gate.test.sh`.

## Ref scope per event: which commits each trigger actually scans

`gitleaks git` scans a **commit range**, not the working tree. Fixing a file in a
later commit does not clear a finding introduced by an earlier one — which is why
a red gate is sometimes unfixable by editing the file it names.

| Event | Range scanned | Invocation |
|---|---|---|
| `pull_request` | the PR diff, `base..head` | `--log-opts="--no-merges ${BASE_SHA}..${HEAD_SHA}"` |
| `pull_request` — **full tree** | the checked-out worktree | `gitleaks dir .` |
| `merge_group` | the merge-queue candidate diff, `base..head` | `--log-opts="--no-merges ${BASE_SHA}..${HEAD_SHA}"` |
| `merge_group` — **full tree** | the checked-out worktree | `gitleaks dir .` |
| `push` (main) — **blocking** | **main's ancestry only** | `--log-opts="--no-merges HEAD"` |
| `push` (main) — **full tree** | the checked-out worktree | `gitleaks dir .` |
| `push` (main) — **advisory** | **every fetched ref, merge commits included** | `-v --log-opts="-m --all"`, `\|\| echo ::warning` — never fails the job |
| `schedule` (weekly) | **every fetched ref, merge commits included** | `--log-opts="-m --all"`, plus `-v` |
| `schedule` (weekly) — **full tree** | the checked-out worktree | `gitleaks dir .` |

The `gitleaks dir` rows are the remedy for merge-commit-exclusive content on the
PR side (see the next section). They scan the **tree**, not a commit range, so
they catch anything still present in the checkout regardless of which commit
introduced it — and, unlike a range scan, a fix at the tip genuinely clears them.

`-m` is carried by the two **non-blocking** range scans — the weekly cron and the
push:main advisory sweep — and by no blocking one. That split is deliberate; see
"Why no BLOCKING range scan gets `-m`" below.

`push:main` runs **three** invocations on purpose (blocking ancestry, full tree, advisory sweep). Blocking *verdict* scope and scan
*breadth* are independent axes: the first decides whether `main`'s required check
goes red (main's ancestry only — the #6706 fix), the second keeps full all-refs
visibility as a `::warning` so a finding on a pushed branch that never opened a PR
still surfaces within minutes. The advisory step ends in `|| echo`, so it cannot
fail and cannot redden `main` no matter what it finds.

**Why `push:main` is explicitly scoped ([#6706](https://github.com/jikig-ai/soleur/issues/6706)).**
Bare `gitleaks git` defaults to walking every ref the checkout fetched, and
`actions/checkout` runs with `fetch-depth: 0` — which fetches *all* remote
branches. So before this was scoped, a finding on an unmerged in-flight branch
turned `main`'s required check red for a commit that had never merged, and the
output named no branch.

Reproduce the difference on any checkout that has an off-main ref present (exact
totals grow with `main`, so compare the two runs against each other, not against
a remembered number):

```bash
gitleaks git --redact --no-banner --exit-code 1                            # walks ALL refs
gitleaks git --redact --no-banner --exit-code 1 --log-opts="--no-merges HEAD"  # main only
```

The bare form scans strictly more commits — the ones reachable only from unmerged
remote-tracking branches — and it is exactly those extra commits that could redden
`main`. Compare the two runs against each other rather than against a remembered
number: the totals track `main`'s growth and go stale within days.

**Triaging a red weekly cron.** The cron keeps all-refs breadth on purpose — it
is the retroactive net that re-scans history against the *current* rule pack. `-v`
makes that breadth diagnosable, printing per finding:

```
RuleID:      <rule>
File:        <path>
Line:        <n>
Commit:      <full sha>
Fingerprint: <sha>:<file>:<rule>:<line>
```

Resolve the owning branch from the SHA:

```bash
git branch -r --contains <Commit>
```

If the answer is an unmerged feature branch, the finding is **not** on `main` — fix
it on that branch (or delete the branch); do not treat it as a `main` incident.

**Do this resolution step BEFORE the `## When an alert fires` decision tree below.**
That tree routes the `push:main / weekly cron` column straight to *ROTATE NOW /
assume exfil*, which is correct only once you know the finding is actually in
`main`'s ancestry. The all-refs surfaces (the advisory sweep and the cron) can both
report a commit that never merged. Resolve the owning ref first, then enter the
tree. (A secret pushed to any branch of a public repo still warrants rotation — but
"rotate" and "treat as a `main` incident" are different responses.)

**Un-PR'd branches: reduced, not removed.** A branch pushed to `origin` with no PR
opened is invisible to the `pull_request` job, and since #6706 it no longer
contributes to `main`'s **blocking** verdict. It is still swept on every push to
`main` by the advisory step above, which emits a `::warning` naming the commit —
so the practical detection window is minutes, not the weekly cron. What is
genuinely given up is *enforcement*: nothing blocks on such a finding, and if the
branch is deleted before anyone reads the warning it goes unnoticed. That is the
deliberate trade: `main`'s required check answers "is `main` clean?", and a branch
that never merged cannot make it red.

Note this is a detection question, not a `main`-integrity one — on a public repo a
secret pushed to any branch is already exposed at push time, so rotation is the
remedy regardless of which gate reports it.

**Blind spot: merge-commit-exclusive content.** `gitleaks git` drives `git log -p`
without `-m`/`--cc`, so a merge commit contributes **no** patch content to any
scan. Measured on `cbd6c948d`:

```bash
# patch portion only — everything from the first `diff --git` onward
git log -p -1 cbd6c948d          | sed -n '/^diff --git/,$p' | wc -c   # -> 0
git log -p -1 cbd6c948d^         | sed -n '/^diff --git/,$p' | wc -c   # -> 10901
```

(Note the total output for the merge is 302 bytes, not 0 — that is the commit
header alone, with zero diff beneath it. Measure the patch portion, or the
result looks like a contradiction.) Content introduced *only* by a merge commit's own tree — the
plausible shape being a hand-resolved conflict — was therefore invisible to **every**
job, including the weekly cron. `--no-merges` removes nothing that was ever
scanned. This is pre-existing and not a consequence of the #6706 scoping; it
matters because `main` genuinely carries merge commits (`allow_merge_commit` is
enabled).

**CLOSED by [#6721](https://github.com/jikig-ai/soleur/issues/6721).** The weekly
cron now walks `--log-opts="-m --all"`, and every job gained a `gitleaks dir .`
full-tree step. Measured on a purpose-built fixture (a genuine 2-parent merge
whose secret is in neither parent), pinned by
`plugins/soleur/test/gitleaks-merge-commit.test.sh`:

| walk | rc | detects merge-exclusive secret? |
|---|---|---|
| `--no-merges HEAD` (the old shape) | 0 | no |
| bare `HEAD` | 0 | no |
| `-m` | 1 | **yes** |
| `-m --first-parent` | 1 | yes |
| `--cc` | 0 | **no — see the trap below** |
| `gitleaks dir .` | 1 | yes (content still on the tree) |

**TRAP: `--cc` is NOT an equivalent of `-m`.** It looks like one, and it is a
silent no-op. On the same fixture it emits 195 bytes of patch content that
visibly contain the secret, and gitleaks detects **nothing** (rc=0) — its diff
parser does not consume combined-diff `@@@` format. Byte volume is not
detection. Shipping `--cc` as a cheaper `-m` would install a fresh gate that
cannot fail, which is the exact defect class this section documents. The test
asserts both halves (bytes > 0 **and** rc == 0) so the trap cannot be re-read as
"`--cc` simply sees nothing".

**Why only the cron gets `-m`.** `-m` is the wrong remedy for the PR and
merge_group jobs, because GitHub sets `BASE_SHA` to
`pull_request.base.sha` — main's **tip** at PR-event time, not the merge-base. A
routine "merge main into my branch" therefore puts main's own commits inside
`BASE..HEAD`. Without `-m` the merge commit contributes no patch and they stay
invisible; with `-m` the merge is diffed against each parent, and the
merge-vs-feature diff replays everything main brought in. Measured on a clean
main-sync fixture with no conflict anywhere:

| arm | log-opts | rc |
|---|---|---|
| shipped | `--no-merges BASE..HEAD` | 0 — main's secret not attributed to the PR |
| candidate | `-m BASE..HEAD` | 1 — main's secret counts against the PR |

So `-m` on the PR range would make every branch that syncs main inherit main's
findings as its own. The PR side gets `gitleaks dir` instead: an understood
failure mode (it scans the tree, so it misses content that was removed before
the tip) rather than a false-positive generator. Pinned by T7 of the same suite,
including preconditions — an earlier attempt at this measurement returned rc=0
on both arms because the fixture never reached the state under test, and a
silent rc=0/rc=0 reads exactly like "no coupling".

## Rule pack

`.gitleaks.toml` extends the upstream default pack and carries 18 `[[rules]]` blocks:
14 project-specific rules covering token shapes that appear in our `prd` Doppler config,
3 allowlist-extended overrides of default-pack ids (`jwt`, `generic-api-key`, `private-key`),
and 1 path-only rule (see "Path-only rules" below). See the file for the full list; key
categories:

- **Soleur BYOK** — `sk-soleur-` prefix.
- **Doppler** — `dp.{pt,st,sa,ct}.` prefix (personal / service / service-account / CLI tokens).
- **Supabase** — service-role JWT (HS256), anon JWT, access token (`sbp_`).
- **Stripe** — webhook secret (`whsec_`). Default pack covers API keys (`sk_live_`, etc.).
- **Anthropic / Resend / Sentry / Cloudflare / Discord webhook**.
- **Database URL** with embedded password.
- **VAPID** web-push private key.
- **Local Doppler CLI file** — path-only rule `doppler-cli-local-file` (`doppler.json` / `doppler.env`, any directory, any case).

### Path-only rules

`doppler-cli-local-file` flags any committed path whose basename is `doppler.json` or
`doppler.env` (case-insensitive), regardless of contents. It carries no regex, keywords or
rule-level allowlist. The root `.gitignore` also ignores both names in any directory. If it
fires: `git rm --cached <path>` (lowercase names are git-ignored). If the commit was already pushed,
remove the file from history and treat its contents as exposed.

Known limits:

- **Diff scans** (CI PR diff, merge queue, CI `push:main` ancestry, weekly history) miss a
  rename-only change, a mode-only change, a 0-byte file and content git treats as binary
  (`-diff`/`binary` attribute, NUL bytes).
- **Local pre-push scan** runs with `--text`, so it does see binary-treated content.
- **Full-tree scan** (`gitleaks dir .`) sees any such file at the tip except a 0-byte file and
  a symlink.
- **Added then removed within one PR**: the PR-diff scan still reports it (pinned by
  `gitleaks-merge-commit.test.sh` T9b), unless the change also falls into a diff blind spot above.
- **Inherited default allowlist**: the default pack's global allowlist still applies, so paths
  under `node_modules/`, `bower_components/`, some `vendor/` subdirectories and similar are
  exempt (pinned as a known-miss row in `gitleaks-rules.test.sh` T12).
- **Archives**: CI does not open archives, so a member inside a committed archive is not matched.
- **Case sensitivity**: the rule is case-insensitive, but the `.gitignore` entries match the
  lowercase names only on a case-sensitive filesystem (Linux), so `Doppler.json` or
  `DOPPLER.ENV` is not ignored there and only the scan catches it.
- **Other names**: only these two basenames are covered. `doppler secrets download` writes to
  any path it is given and supports other formats (`yaml`, `docker`, …), so a download saved
  under another name is not matched. `doppler.yaml` is excluded on purpose: it is also the
  repository setup file that `doppler setup` reads, and it can legitimately be committed.
  To keep secrets off disk, use `--no-file`, or write outside the repository.

### Allowlist semantics — read this carefully

gitleaks v8.24.2 supports **per-rule** `[[rules.allowlists]]` blocks. v8.25+
adds a top-level `[[allowlists]]` with `targetRules = [...]` syntax — we are
NOT on v8.25+, so the per-rule form is the only option.

**Default-pack rules do NOT inherit our project allowlists.** This is
intentional. Examples:

- An AWS access key under `__goldens__/foo.snap` would still trigger the
  default pack's `aws-access-token` rule. AWS keys never belong in fixtures
  even synthesized — if you need one for a contract test, paste it through
  the official sandbox docs and document the source.
- 17 of our 18 custom rules (all but the path-only `doppler-cli-local-file`) carry the same `paths` allowlist:
  - `__goldens__/.*` — golden snapshots from the A2 surface (#3121, #3143, #3144).
  - `(__snapshots__|__goldens__)/.*\.snap$` — anchored snapshot files.
  - `apps/web-platform/test/__synthesized__/.*` — fixtures with semi-sensitive
    shapes that need to look real (e.g., a JWT shape for a parser test).
  - `reports/mutation/.*` — Stryker output (also gitignored; defensive belt-and-suspenders).
- Two custom rules carry an **additional** carve-out for
  `knowledge-base/project/learnings/.*\.md$`, because learning files routinely
  document credential-shape symptoms in recovery runbooks:
  - The `private-key` rule — motivated by literal `BEGIN/END PRIVATE KEY`
    blocks in symptom reproductions (e.g.,
    `2026-05-05-leak-tripwire-self-trips-on-mask-registrations.md`, added via
    [#3268](https://github.com/jikig-ai/soleur/issues/3268) /
    [#3281](https://github.com/jikig-ai/soleur/issues/3281)).
  - The `database-url-with-password` rule — motivated by asterisk-redacted
    Postgres connection strings pasted from operator `doppler run` output
    (e.g., `2026-05-16-supabase-mcp-oauth-fallback-to-doppler-database-url.md`,
    motivated by issue [#3874](https://github.com/jikig-ai/soleur/issues/3874),
    landed in PR [#3875](https://github.com/jikig-ai/soleur/pull/3875)).
- Default-pack rules (AWS, Stripe, etc.) and the other 16 custom rules
  (Doppler API token, Supabase service-role/anon JWT and access token,
  Anthropic, Resend, Cloudflare, Sentry, Discord and Slack webhooks, VAPID,
  JWT, generic-API-key, Soleur BYOK, Stripe webhook secret, and the path-only
  local Doppler CLI file rule)
  remain LIVE on the learnings tree — only literal `BEGIN/END PRIVATE KEY`
  blocks and `postgres(ql)?://user:password@host` URLs are silenced.

`apps/web-platform/test/fixtures/qa-auth.ts` is **NOT** allowlisted. It is a
real auth-test fixture that interacts with a live Supabase test project; if
it ever needs a synthesized token, the file should move under
`apps/web-platform/test/__synthesized__/`.

**Path carve-out: `^plugins/soleur/skills/review/SKILL\.md$`**
([#6723](https://github.com/jikig-ai/soleur/issues/6723)), on
`database-url-with-password` only.

That file documents the DSN allowlist bypass in prose, using a
credential-shaped example. Widening the rule to span to the last `@` (the #6723
fix) turned its own example into a finding — on commit `48b8bc4a5`, which is
already on `main`. A line-level `# gitleaks:allow` **cannot** clear it: history
scans read the old blob, and the old blob carries no waiver. The only
alternatives were rewriting history or a path predicate, since path predicates
match identically across every commit.

The `^` and `$` are load-bearing. gitleaks matches `paths` entries as a
**search** against the scan-root-relative path, so unanchored, any parent
directory launders a real DSN — measured: `evil/plugins/soleur/skills/review/SKILL.md`
carrying a real credential was silenced without the anchors and is detected with
them.

Scope cost: exactly one file, blinded to exactly one rule. That file is skill
prose and never a credential carrier, and every other rule still applies to it,
alongside lint-fixture-content, GitHub push protection, and CODEOWNERS on
`.gitleaks.toml`. Pinned by T10 in `plugins/soleur/test/gitleaks-rules.test.sh`,
which asserts both the entry count and that the carve-out stays anchored.

The alternative — a finding-scoped `.gitleaksignore` entry — is a live open
question rather than a settled rejection; see the PR's decision-challenges
record. It was inherited from #6706's rejection ("the fingerprint embeds the
commit SHA, so survival is merge-strategy-dependent"), a premise that does not
hold here because `48b8bc4a5` is already an ancestor of `main` and its SHA is
frozen. It remains unmeasured, and the anchored path entry is what ships.

### Placeholder-regex allowlist — `database-url-with-password`

Orthogonal to the path carve-out above, the `database-url-with-password` rule
carries a per-rule `regexes = [...]` placeholder allowlist that silences
documentation-shape connection strings regardless of path. The current
allowlist covers:

- Literal placeholder user-and-password shapes — `postgres://USER:PASSWORD@host`,
  `postgres://user:password@host`, `postgres://postgres:secret@host`.
- Angle-bracket placeholders — `postgres://<user>:<password>@host`.
- Asterisk-redacted password shapes — `postgres://user:***@host` (one or more
  literal asterisks) — added via
  [#3877](https://github.com/jikig-ai/soleur/issues/3877) to recognize the
  canonical Doppler/`psql`/pooler-output redaction convention.

**CLOSED — a real password containing `@` used to be silenced.**
[#6723](https://github.com/jikig-ai/soleur/issues/6723). The rule's password class
was `[^@/\s]+`, which stops at the FIRST `@`, while every real URL parser takes
userinfo to the LAST one. Because the allowlist entry was an unanchored *search*
against the rule's match, a credential like
`<scheme>://user:password@<realsecret>@<host>` contained the substring
`<scheme>://user:password@` and allowlisted itself.

Two changes were needed, and shipping either alone would have left the gate
broken:

1. **The password class spans to the last `@`** — `[^/\s]+`. `/` stays excluded
   so a realistic DSN still terminates at its `/dbname` path.
2. **The allowlist entry is fully anchored** — `^...$`. Allowlist `regexes` match
   the Secret, and with no `secretGroup` the Secret is the whole rule match, so
   an unanchored entry means "the match CONTAINS a placeholder" when the only
   safe reading is "the match IS a placeholder".

**The obvious fix would have made things worse.** #6723's body proposed keeping
an `<[^>]+>` bracket branch. Once the password class permits `@` and `:`, that
branch lets an entire real credential masquerade as a placeholder:
`<scheme>://user:<admin:R3alPassw0rd@prod.db.internal>@x.com`. Measured: three
such shapes are detected under the *old* config and would have been **silenced**
by the proposed one — the same defect class that got #6706's widening reverted,
re-entering through a different branch. The shipped form hardens both branches to
`<[^>@:]+>`, which keeps every legitimate placeholder quiet (`<user>:<pw>`,
`USER:PASSWORD`, `user:***`, `user:password`) while closing that door.

This is also why the placeholder alternation is **deliberately not widened** with
short tokens. #6706 proposed adding `pass`/`passwd`/`pw` and the change was
reverted on measurement: those prefixes are far likelier to head a real password.

If you need to document a DSN shape in a comment, use the angle-bracket form
`<scheme>://<user>:<pw>@host` — that is what `apps/web-platform/infra/vector.toml`
does. **Elide the scheme in prose examples.** The rule is keyword-gated on the
literal `postgres://`, so writing it out makes the comment itself a finding; that
is not hypothetical, it happened twice in this very PR, in the comments
explaining these examples, and only the working-tree diff caught it.

`plugins/soleur/test/gitleaks-rules.test.sh` T6–T10 pin this rule's behaviour:
T6 that documentation shapes stay quiet, T7 that real credentials still fire (one
varied dimension per row), T7b the multi-`@` bypass, T7c the bracket-userinfo
regression net that keeps the rejected candidate from re-entering, T8 that the
allowlist stays a single entry, T9 that both anchors survive and no bare
`<[^>]+>` branch returns, T10 that the `paths` list keeps its exact arity and the
review carve-out stays anchored. T7 is also T6's positive control: T6 alone passes
vacuously if the scanner is degraded. Extend them together if you touch the rule.

The placeholder regex covers ONLY the canonical shapes. Prose-style redactions
that extend beyond placeholder form (e.g., a Supabase pooler URL like
`postgres.<projectref>:***@`, where the user portion is dotted-with-projectref)
still rely on the path carve-out for the learnings tree.

### Rename-laundering — empirical behavior (gitleaks v8.24.2)

The CI smoke matrix's `rename-laundering` case proved **empirically** that
gitleaks v8.24.2 **allows** a rename from a non-allowlisted path into an
allowlisted path. The path-based allowlist is evaluated against the
**destination** path of the staged change; the diff content (which carries
the same secret) is not re-evaluated against the source path.

This means a `git mv apps/web-platform/server/with-secret.ts
apps/web-platform/test/__synthesized__/now-allowed.ts` followed by
`git add` slips a real secret past the gate.

Mitigations in place:

1. **`rename-guard` CI job** (added 2026-05-15, [#3160](https://github.com/jikig-ai/soleur/issues/3160))
   — fails the PR check on any rename or copy git detects (status `R` or `C`) whose destination matches a regex
   in `.gitleaks.toml`'s allowlist surface **and whose source does not**.
   Override paths:
   - Apply the `secret-scan-allow-rename` label to the PR, OR
   - Include `Rename-Allowed-By: <name>` as a trailer on any commit in
     the PR (mirrors the `Co-Authored-By` convention; case-sensitive).

   **Allowlist → allowlist renames are exempt by construction** (2026-08-11,
   [#5095](https://github.com/jikig-ai/soleur/issues/5095) /
   [#5097](https://github.com/jikig-ai/soleur/issues/5097)). Laundering requires
   the source to be OUTSIDE the allowlist: when both sides match, gitleaks was
   already not scanning that content, so the rename creates no new unscanned
   surface and there is nothing to launder. This is the `archive-kb` shape —
   compound `git mv`s plans/specs into their own `archive/` subdirectory on every
   one-shot run, and the regex
   `knowledge-base/(?:plans|project/(?:plans|specs))/.*\.md$` matches both sides.
   Without the exemption the label was effectively mandatory rather than an
   exceptional opt-in.

   The exemption is evaluated **per rename pair**, so a laundering rename
   elsewhere in the same PR is still caught. Pre-applying the label — the
   originally-filed remedy — would instead have disarmed the guard for the whole
   PR. Source and target are resolved through one shared resolver against one
   array: two separately-derived sets would be two assemblies, and a source set
   wider than the target set fails the guard open.

   Logic lives in `apps/web-platform/scripts/rename-guard.sh`; the smoke
   matrix exercises it via three cases (`rename-guard-fires`,
   `rename-guard-label-override`, `rename-guard-trailer-override`), and
   `scripts/rename-guard.test.sh` carries the exemption's fixtures plus a
   two-row mutation battery (deleting the source check reverts the archival case
   to a violation; widening the source set fails the guard open).

   Since #8348 the guard diffs each merge commit against git's own re-merge of
   its parents (`--diff-merges=remerge`), so `main`'s renames and copies brought
   in by a sync merge are not listed. A red after a sync is therefore a real
   finding: a PR commit or the merge's own conflict resolution renamed a file
   into an allowlisted path. Fix that rename; do not apply the override for it
   (`plugins/soleur/skills/ship/references/ci-run-diagnosis.md`, the rename-guard
   merge bullet). The guard also scans the PR's net diff from the merge base, so
   a rename split across two commits is caught; a copy of a file the PR never
   touched is not (git detects copies only from changed sources).

   **Accepted residual (2026-12-07, #13657):** an overwriting `git mv -f` onto an
   existing allowlisted file is recorded as `M` + `D`, not as a rename, so the
   guard does not see it. gitleaks treats it exactly like pasting into an
   allowlisted file, which this guard has never covered; GitHub push protection
   is the backstop for token-shaped secrets.
2. **GitHub push protection** independently scans every committed line for
   well-known token shapes (Doppler, AWS, Stripe, etc.) and blocks the push
   regardless of allowlist scope. We confirmed this empirically when
   GitHub blocked our own smoke-test fixture commit until we split the
   token into prefix + body composed at runtime.
3. **CODEOWNERS** requires 2nd-reviewer for any change touching
   `.gitleaks.toml`, the workflow, the linter, or `AGENTS.md` — humans
   review the diff before merge.
4. **Reviewer awareness** — `git mv` into `__goldens__/` / `__synthesized__/`
   warrants extra scrutiny even when the gate is overridden.

The smoke matrix `rename-laundering` case stays as a **canary** on gitleaks
bumps — if a green run flips to blocked on a future bump, the upstream
behavior shifted and our smoke expectations need updating in the same PR.

**Operator note on label-based override.** Applying the
`secret-scan-allow-rename` label triggers a fresh `labeled` workflow event
that re-runs the gate with the new label list. This is why the workflow's
`pull_request:` trigger lists `types: [opened, synchronize, reopened,
labeled, unlabeled]` — without that, manually applying the label after a
failing run would NOT re-fetch labels (workflow re-runs replay the original
event payload per actions/runner #3149).

### Allowlist-diff gate (#3323)

Any PR that modifies `paths = [...]` under `[allowlist]` or
`[[rules.allowlists]]` in `.gitleaks.toml` triggers the `allowlist-diff`
CI job. The job:

1. Extracts the path-regex set at PR base and head via
   `apps/web-platform/scripts/parse-gitleaks-allowlists.mjs` (regex-only
   walker — no `@iarna/toml` dep).
2. Computes added / removed paths via `comm -13` / `comm -23`.
3. Posts (or updates) a sticky PR comment listing both sets. The comment
   is keyed on a leading marker line (`<!-- allowlist-diff-comment -->`)
   so re-runs `PATCH` the existing comment instead of stacking.
4. Blocks merge for **additions** until the PR carries either:
   - The `secret-scan-allowlist-ack` label, OR
   - An `Allowlist-Widened-By: <name>` trailer on any commit in the PR.

**Removals are auto-allowed** — a net-tightening edit shouldn't require
ceremony. Only widening fires the gate.

Same operator note as rename-guard: applying the
`secret-scan-allowlist-ack` label after a failing run requires the
`labeled` event variant on the workflow trigger (already wired) so the
gate re-runs naturally. Manual workflow re-runs do NOT re-fetch labels.

Logic lives in `apps/web-platform/scripts/allowlist-diff.sh`; the smoke
matrix's `allowlist-diff-fires` case proves the script exits 1 on
un-acknowledged widening.

### `# gitleaks:allow` waivers

Both gitleaks and the companion `lint-fixture-content.mjs` linter honor
line-level waivers. The vocabulary is:

```
# gitleaks:allow # issue:#NNN <one-line reason>
// gitleaks:allow # issue:#NNN <one-line reason>
```

The `# issue:#NNN <reason>` trailer is **mandatory** — the linter rejects
waivers without it. The intent is forensic: every waiver in the codebase
points to a tracked decision, so a future reviewer can ask "why is this
allowed?" and get an answer in <30 seconds.

When opening a PR that adds a waiver, link the issue in the PR body. When
closing the issue, audit any waivers that reference it and remove them if
the underlying constraint is gone.

**Why the trailer is enforced in CI, not just by `lint-fixture-content`:**
Native gitleaks `# gitleaks:allow` is honored on **any line in any file**
with no trailer enforcement. `lint-fixture-content.mjs` is glob-scoped to
fixture/golden/snapshot directories AND, as of 2026-05-15
([#3322](https://github.com/jikig-ai/soleur/issues/3322)),
`knowledge-base/project/learnings/**/*.md` so future learning-file waivers
also carry the `issue:#NNN <reason>` trailer. A developer could still
waive a real `whsec_` or `sk-ant-` token in a server-path file with bare
`# gitleaks:allow` outside those globs and gitleaks would honor it — that
gap is what the `waiver-discipline` job closes.

The `waiver-discipline` CI job closes this gap: it greps every PR-added
line containing `gitleaks:allow` (across the whole tree) and rejects any
without an `issue:#[0-9]+\s+\S{3,}` trailer. Failure blocks merge;
CODEOWNERS guards the job definition itself so the gate cannot be removed
without a 2nd-reviewer.

## Local pre-push range scan (`soleur:ship`)

`plugins/soleur/skills/ship/scripts/prepush-secret-scan.sh` runs `gitleaks git` over the non-merge commits of
`origin/main..HEAD` before `soleur:ship` pushes, using the same range shape as the CI `pull_request` arm
(`--log-opts="--no-merges ${BASE_SHA}..${HEAD_SHA}"`). The point is timing: a secret caught here sits in an
unpublished commit and is cleared by rewriting it. Once pushed, a later "fix" commit cannot clear the CI range scan,
because that scan reads every commit in the range, not the tip.

The contract is in the script header: exit `0` CLEAN, `1` FINDINGS (stop), `43` NOT_RUN (the environment lacks
something: record `secret-scan: not run (<reason>)` in the PR body and continue, since CI still gates the merge), `44`
INCOMPLETE (stop; the operator decides). Only `0` and `43` continue. `44` covers every outcome the PR's own content
can induce: a timeout, a crashed or empty scan, a scanned-count mismatch, `ERR`/`fatal:` output from an rc-0 scan
(an unreadable object), or no merge base in a non-shallow clone. A `CLEAN` verdict needs gitleaks to exit 0, write a
report of exactly `[]`, and print no error output. The receipt line carries the full base and head SHAs, the range
size, the commit count gitleaks reports, whether the range touched the gitleaks config, which config was read
(`cfg=base`), whether part of the range is already on `origin/<branch>` (`published=`), and the local gitleaks version.

Why the scan matters: CI's secret scan starts at the pull request, after the push, and a pushed SHA stays reachable
(`refs/pull/N/head`) even after a force-push. Only a local scan can prevent publication.

What the scan reads: the **base's** committed `.gitleaks.toml` and `.gitleaksignore`, never the working tree's and never
the PR's. A PR that widens, breaks or deletes its own config cannot scan itself clean; a legitimate allowlist-adding PR
therefore gets FINDINGS here, and CI's `allowlist-diff` job (label or `Allowlist-Widened-By:` trailer) arbitrates.
gitleaks is pointed at the repository's git dir (so a checked-out `.gitleaksignore` is not read), and runs with
`GIT_ATTR_SOURCE` set to the empty tree, `--text`, and the global/system git config replaced, so committed
`-diff`/`binary` attributes, NUL-byte files and a user's `diff.*` settings do not blind it. A base without a usable
`.gitleaks.toml` is NOT_RUN: the scan never falls back to the PR's own config. An inline `gitleaks:allow` added by the
PR is honoured here exactly as in CI.

What it does **not** cover (documented, not claimed away):

- **Content that exists only in a conflict-resolution merge commit.** `--no-merges` mirrors CI's range arm and
  misses it (measured: rc 0, while `-m` and `gitleaks dir` find it). CI's `gitleaks dir .` step is the net; a tip-tree
  pass belongs to #11126.
- **UTF-16 files** are invisible here and to CI. git older than 2.40 prints `attr=unpinned` (`GIT_ATTR_SOURCE` is
  ignored there; `--text` still holds).
- **Version skew.** CI pins gitleaks 8.24.2; a newer local pack can flag something CI accepts. That is still a stop;
  `.gitleaks.toml` is read from the base, so a false positive is cleared by a reviewed allowlist PR, not in place.
- **A commit made between the scan and the push.** A continue verdict covers the `head=` it printed and says so on stderr;
  re-run the scan if HEAD moves. Binding the scan to the pushed SHAs needs the `git pre-push` hook (#11126).
- **Pushes that never reach it.** Another script's push (`pre-merge-rebase.sh`, `sync-pr-behind.sh`), `merge-pr`,
  `fix-issue` and the resolve workflows rely on a `git pre-push` hook that does not exist yet (tracked in #11126).

## When an alert fires

```
                 secret-scan finding
                          │
                          ▼
              ┌───────────────────────┐
              │ Where did it appear?  │
              └───────────────────────┘
                          │
        ┌─────────────────┼─────────────────┐
        ▼                 ▼                 ▼
   pre-commit         PR diff           push:main /
   (local hook)       (CI gate)         weekly cron
        │                 │                 │
        ▼                 ▼                 ▼
   ┌─────────┐    ┌──────────────┐    ┌──────────────────┐
   │ Edit /  │    │ Push fix to  │    │ ROTATE NOW       │
   │ unstage │    │ same PR;     │    │ Do NOT rewrite   │
   │ before  │    │ never merge  │    │ history.         │
   │ commit. │    │ until green. │    │ Assume exfil.    │
   └─────────┘    └──────────────┘    └──────────────────┘
```

### Why "rotate, don't `filter-repo`" on `push:main`

Once `push:main` fires, the secret is on GitHub's CDN, replicated across
the issue/code search index, and potentially mirrored into every fork that
has fetched in the last few minutes. `git filter-repo` rewrites your local
copy and the canonical remote, but cannot scrub the CDN cache, the search
index, or any fork. Rotation is the only durable remediation.

History-rewrite is appropriate ONLY when:

1. The secret was committed in the **current PR** branch and has never been
   pushed to `main`. Push the rewritten branch (force-push to your own
   feature branch is fine) and proceed.
2. AND the secret was never visible in CI logs of a public-repo run (check
   the workflow logs even if the secret was redacted — `echo $TOKEN` in a
   `set -x` step bypasses redaction).

If both conditions hold, you may rewrite. Otherwise: rotate, document, move on.

## Per-token rotation playbook

Order: by blast radius — worst-case first.

### `BYOK_ENCRYPTION_KEY` — WORST CASE

The byok-encryption-key encrypts user-supplied provider keys at rest in
Supabase. Rotating it without re-encrypting stored ciphertexts will brick
every BYOK user's workspace.

1. Generate the new key. Do NOT swap immediately.
2. Stand up a dual-key migration: `BYOK_ENCRYPTION_KEY_NEXT` env var; the
   server-side decrypt path tries CURRENT, falls back to NEXT.
3. Run a backfill that re-encrypts every row under NEXT.
4. Promote NEXT → CURRENT; remove the fallback path.
5. Audit logs to confirm no further decrypt failures.

If the key was leaked publicly, also notify affected users (every BYOK
user is "affected" — assume their stored keys are compromised) and force
a re-enrollment on next login.

### `SUPABASE_SERVICE_ROLE_KEY`

1. Supabase dashboard → Project Settings → API → "Reset service_role key".
2. Update Doppler `prd` immediately: `doppler secrets set SUPABASE_SERVICE_ROLE_KEY="..." -p soleur -c prd`.
3. Coordinate with deploy: the running container holds the old key in env
   until the next restart. Either redeploy immediately or accept a window
   where server-side calls 401 until the next deploy.
4. Audit logs for unexpected requests in the gap.

### `SUPABASE_ACCESS_TOKEN` (CLI / `sbp_`)

1. <https://supabase.com/dashboard/account/tokens> → revoke compromised token.
2. Generate new token; update the Doppler `prd` **root** — its current home,
   inherited by every `prd_*` branch including `prd_terraform` for the Terraform
   provider; #7716 item 6 moves the migrate job onto the GH secret and removes
   the root copy, because `ci-deploy.sh resolve_env_file()` downloads the whole
   root into the app container env and nothing in app code reads this token — AND
   any local `~/.zshrc` exports. The GitHub Actions secret of the same name is
   Terraform-published: `terraform apply` of
   `github_actions_secret.supabase_access_token` rewrites it from the
   `supabase_access_token` variable.
3. Re-run any in-flight `terraform apply` that may have authenticated with
   the old token.
4. Blast radius: the post-migration PostgREST reload
   (`apps/web-platform/scripts/postgrest-reload-schema.sh`) authenticates with
   this token, and a rejected credential fails the prd `migrate` job on the
   very next release (#8028 made that loud — `release-outcome` emails ops@).
   No `dev` config carries this token by design (a `pull_request` job reads
   `dev_scheduled`); the sole Management-API credential is this one —
   `SUPABASE_PAT` was retired in #8028.

### `ANTHROPIC_API_KEY`

1. <https://console.anthropic.com> → API Keys → revoke + regenerate.
2. Update Doppler `prd` AND `dev` (separate keys per env if possible).
3. No re-deploy needed — server reads at request time.

### `STRIPE_SECRET_KEY` + `STRIPE_WEBHOOK_SECRET`

1. Stripe dashboard → API keys → roll. (Restricted-key rotation is fine
   in flight; live secret-key rotation requires coordination.)
2. Webhook secret is a separate rotation: Developers → Webhooks → endpoint
   → "Roll secret". Update env var. The previous secret stays valid for
   24 hours by default — you have a window, use it.
3. Redeploy webhook handler to pick up new env var.

### `GITHUB_APP_PRIVATE_KEY`

1. <https://github.com/settings/apps/><app> → Private keys → generate new.
2. Update Doppler `prd`.
3. **All installations re-authenticate.** The old private key is still
   accepted by GitHub for ~ 5 minutes; after that, every active
   installation token expires and must be re-minted with the new key.
4. Confirm the GitHub App callback service successfully mints a new
   installation token before declaring rotation complete.

### Other tokens (lower blast radius)

| Token | Where to rotate | Notes |
|---|---|---|
| `RESEND_API_KEY` | <https://resend.com/api-keys> | No re-deploy; reads at request time |
| `CF_API_TOKEN_PURGE` | <https://dash.cloudflare.com/profile/api-tokens> | Scoped to cache-purge; rotate + update Doppler |
| `SENTRY_*` (DSN, auth-token) | <https://sentry.io> → Settings → Auth Tokens / Project DSNs | DSN is public-by-design; auth-token rotation needs CI re-deploy |
| `GOOGLE_CLIENT_SECRET` | <https://console.cloud.google.com> → APIs & Services → Credentials | OAuth flow re-auth; no token invalidation |
| `GITHUB_CLIENT_SECRET` | <https://github.com/settings/applications/><id> | Same as above |
| `BUTTONDOWN_API_KEY` | <https://buttondown.email/settings/programming> | Newsletter integration only |
| `VAPID_PRIVATE_KEY` | regenerate keypair, redeploy server, push subscriptions re-register | Web-push subscribers need to re-subscribe |
| `DISCORD_OPS_WEBHOOK_URL` | Discord channel → Edit Webhook → Regenerate URL | Internal-only |
| `DATABASE_URL` password | Supabase dashboard → Database → Connection pooler → reset password | Coordinate with deploy |

## Notification flow

When a secret is rotated due to a leak:

1. **Immediately** post to `#security-incidents` Discord via
   `DISCORD_OPS_WEBHOOK_URL`. Template:
   > Secret rotated: `<name>`. Source: <PR-link / commit-SHA / workflow-run>.
   > Blast radius: <one line>. Status: <rotated / re-deployed / monitoring>.
2. If the leaked secret could have allowed read access to **customer data**
   (Supabase service-role, BYOK encryption key, database URL with password):
   - Open a private incident in the security tracker.
   - Determine GDPR Article 33 obligation (notify supervisory authority
     within 72 hours if there is a "risk to the rights and freedoms of
     natural persons").
   - Determine GDPR Article 34 obligation (notify affected data subjects
     directly if "high risk").
   - Coordinate with CLO before any external statement.
3. Internal-only secrets (Discord webhook, Resend key for transactional
   email): Discord notification is sufficient; no external disclosure.

## Forensics workflow

The CI workflow does **NOT** upload `--report-path` JSON as an artifact.
Rationale: gitleaks v8.18+ redacts the `Secret` field in the JSON output,
but on a public repo the safer default is "logs only" — any future change
that disables `--redact` would leak via the artifact. The forensics path is:

1. Read the redacted finding from the workflow log: `<rule-id>` + `<file>:<line>`.
2. Locally re-run the scan against the offending commit:

   ```bash
   git fetch origin pull/<PR>/head:pr-<PR>
   git checkout pr-<PR>
   gitleaks git --redact=false --no-banner --log-opts="-1 <commit-SHA> --"
   ```

3. The local scan shows the unredacted secret. Do this in a private terminal
   on a trusted workstation; do NOT paste the unredacted secret anywhere.
4. Identify which `prd` token shape matched, then follow the rotation
   playbook above.
5. After rotation, re-run the workflow on the PR to confirm the finding
   does not re-fire (it should still fire — the secret is in git history;
   the point is to confirm the scan is detecting the same line).

## Author-Side Pitfalls

Pitfalls discovered while authoring the rule pack and CI workflow during
PR1 of #3121. Read before adding a new custom rule or smoke-test fixture.

### A line waiver cannot clear a history finding

`# gitleaks:allow` is evaluated against the blob being scanned. A range scan
reads the blob **as it was in the commit that introduced it**, and that blob does
not contain the waiver you just added. So for anything already committed — and
especially anything already on `main` — a line waiver is inert. The real options
are a path predicate in `.gitleaks.toml` (path matching is commit-independent), a
`.gitleaksignore` fingerprint, or a history rewrite. Fixing the file at the tip
clears only the `gitleaks dir` full-tree steps, never the range scans.

The corollary catches authors constantly: **fixing the file the red gate names
does not turn the gate green.** See "Ref scope per event" for why.

### `--cc` looks like `-m` and detects nothing

If you are tempted to "simplify" a `-m` walk to `--cc`, don't. `--cc` emits patch
bytes that visibly contain the secret and gitleaks detects **none** of it — its
diff parser does not consume combined-diff `@@@` format. It is a gate that cannot
fail, which is worse than no gate because it reads as coverage. Measured and
pinned in `plugins/soleur/test/gitleaks-merge-commit.test.sh` T2, which also
asserts that no step ships `--cc` as a `log-opts` value. The workflow itself
only documents the trap in a comment — the assertion lives in the test.

### The comment explaining a rule is itself scanned

Writing a credential-shaped example into a comment — in `.gitleaks.toml`, in a
test file, in a workflow — makes that comment a finding, because the scanner has
no notion of "this is documentation". Elide the part the rule is keyword-gated on
(`<scheme>://` rather than the literal `postgres://`), or assemble the example at
runtime the way the test suites do.

This is not a hypothetical: it happened twice while fixing #6723, in the very
comments that explained the bypass, and neither the 29/29 test suite nor review
caught it. Only a working-tree finding comparison did — baseline config vs
shipped config against the same tree. Run that comparison whenever you change a
rule:

```bash
git show origin/main:.gitleaks.toml > /tmp/baseline.toml
gitleaks dir . --config /tmp/baseline.toml --report-format json --report-path /tmp/base.json --exit-code 0
gitleaks dir . --config .gitleaks.toml   --report-format json --report-path /tmp/ship.json --exit-code 0
# anything only in ship.json is a finding YOUR change introduced
```

### Always use non-capturing groups in custom rule regexes

Gitleaks auto-picks the **first capturing group** as `secretGroup` when
the rule does not set `secretGroup` explicitly. A token-shape alternation
like `(pt|st|sa|ct)` becomes the secret body, and the rule extracts only
that fragment instead of the full token — detection silently degrades.

```
# Wrong — first group captured by gitleaks as secretGroup
regex = '''dp\.(pt|st|sa|ct)\.[A-Za-z0-9_\-]{40,}'''

# Right — non-capturing group; gitleaks captures the whole match
regex = '''dp\.(?:pt|st|sa|ct)\.[A-Za-z0-9_\-]{40,}'''
```

**Rule:** every custom regex in `.gitleaks.toml` must use `(?:...)` for
grouping unless an explicit `secretGroup = N` is set with intent. The
smoke-fixture for the rule should include the full token shape so that a
silent capture-group regression is caught at CI time, not in production.

### Doppler-shape literals in workflow files trip GitHub push protection

GitHub server-side push protection scans every committed line for the
contiguous Doppler shape (and Slack, Stripe, AWS PATs, GitHub PATs, etc.)
regardless of file path or surrounding context. A YAML env literal like:

```yaml
env:
  FAKE_DOPPLER: "dp.pt.SMOKETEST..."
```

is rejected at push time with `GH013: Push cannot contain secrets`, even
though the value is a fixture and the file is `.github/workflows/*.yml`.

**Workaround:** split the shape across two env vars and concatenate at
runtime in the step:

```yaml
env:
  FAKE_DOPPLER_PREFIX: "dp.pt."
  FAKE_DOPPLER_BODY: "SMOKETEST..."
run: |
  echo "${FAKE_DOPPLER_PREFIX}${FAKE_DOPPLER_BODY}" > /tmp/fixture
```

Same trick applies to any vendor whose token shape GitHub push-protection
recognizes when a fake fixture token is genuinely needed for a smoke test.
Generating the fixture from random bytes inside a `run:` step is also
acceptable; the split-env pattern is preferred when you need fixture
stability across runs.

### Override default-pack rules by id, don't add parallel rules

Per-rule allowlists do **not** apply across rules. A custom rule named
`doppler-api-token-custom` with a `paths` allowlist will not silence the
default pack's `doppler-api-token` rule on the same file. To extend the
default pack with allowlists, declare a custom rule with the **same id**
as the default-pack rule — gitleaks treats the local definition as an
override, not an addition.

### Smoke-test fakes should map to allowlistable rules

`jwt` (default rule, v8.24.2) cannot be allowlisted per-path. If a smoke
matrix needs a fake JWT-shaped fixture, either upgrade gitleaks to a
version that supports per-path allowlist for `jwt`, or pick a different
fake-token shape whose rule you can allowlist. We chose Doppler shapes
for the smoke matrix because our custom rules carry the path allowlist.

## Rule-pack maintenance

When a new token shape lands in Doppler that the current pack misses:

1. Open a PR adding a `[[rules]]` block to `.gitleaks.toml`. Include:
   - `id` — kebab-case, prefix with vendor (e.g., `vendor-product-key`).
   - `description` — one line.
   - `regex` — anchored on a fixed prefix (`whsec_`, `sk-ant-`, etc.) to
     reduce false positives. Use `entropy = 4.5` or higher when shape alone
     would over-match.
   - `keywords` — array of literal substrings; gitleaks pre-filters lines
     by these before running the regex (cheap perf optimization).
   - Per-rule `[[rules.allowlists]]` block with the standard four paths.
2. Add a smoke-test case to `secret-scan.yml` matrix: stage a synthetic
   token in `__goldens__/` (expect pass) and at a server path (expect fail).
3. The weekly cron will re-scan history on Monday with the new rule pack;
   any pre-existing leak surfaces there.
4. **When widening a rule's `paths` allowlist toward a path already
   covered by another rule's allowlist** (e.g., adding
   `knowledge-base/project/learnings/.*\.md$` to a second rule when
   `private-key` already carves it out), the `allowlist-diff` CI gate
   will NOT fire — the parser dedups paths across the union of all
   rules' allowlists. Add the `Allowlist-Widened-By: <name>` commit
   trailer manually as belt-and-suspenders. Diagnostic: run
   `gitleaks git --no-banner --exit-code 1 --redact -v` (with `-v`) to
   surface per-finding file/line/rule on stdout; `--redact` alone hides
   the metadata you need. See #3874 / #2026-05-16 learning.

**Path-only rules** (`path` key, no `regex`) are the exception: they carry no regex, keywords
or rule-level allowlist by design, and `gitleaks-rules.test.sh` T12b pins that key set with
`tomllib`. Their smoke cases are `gitleaks-rules.test.sh` T12/T12c/T13 (scan, one
gitleaks scan with the file planted in every tracked directory, and `.gitignore` probes) and `gitleaks-merge-commit.test.sh` T9/T9b (PR-diff log-opts). Their limits are listed
under "Path-only rules" above.

## Upgrading gitleaks

`.gitleaks.toml` and `secret-scan.yml` are pinned to v8.24.2 with a
hardcoded SHA256.

To upgrade:

1. Read the gitleaks CHANGELOG between current and target. Pay special
   attention to schema changes — v8.25 introduced top-level `[[allowlists]]`
   with `targetRules = [...]`. Migrating to v8.25+ would let us collapse 13
   per-rule allowlist blocks into one. Worth doing on the next bump.
2. Fetch the new SHA256 from the release's `checksums.txt`:

   ```bash
   curl -sL https://github.com/gitleaks/gitleaks/releases/download/v<NEW>/gitleaks_<NEW>_checksums.txt \
     | grep linux_x64.tar.gz
   ```

3. Update `GITLEAKS_VERSION` and `GITLEAKS_SHA256` in `.github/workflows/secret-scan.yml`.
4. Verify the smoke-test matrix still passes on the bump PR.
5. Update the version pin reference in this runbook's frontmatter.

## See also

- [`golden-tests.md`](./golden-tests.md) — the partner runbook for the
  `__goldens__/` convention introduced in PR2 of #3121.
- [`AGENTS.md` rule `cq-test-fixtures-synthesized-only`](../../../AGENTS.md) —
  the workflow rule that documents the no-real-data invariant.
