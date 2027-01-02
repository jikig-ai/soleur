# Follow-Through Convention

A `follow-through` is a tracker issue whose closure depends on wall-clock
time passing AND a verifiable condition being true (e.g. "wait 48 hours
then check that Sentry monitors received check-ins"). The
follow-through sweeper closes them automatically when both gates pass.

## Why

Without automation, the engineer who filed the tracker has to remember
to come back and check. Sessions close, calendar reminders get lost,
and the issue rots open. With the sweeper, the issue closes the day the
verification passes — no human revisit required.

## Author workflow

1. **File the tracker** with label `follow-through` and a clear close-criteria description in the body.
2. **Write the verification script** under `scripts/followthroughs/<short-name>-<issue-num>.sh`. Conventions:
   - Exit 0 = PASS (close-criteria met → sweeper closes the issue)
   - **Optional directive attribute `autoclose=never`** (added with the PR #15103 escalated review panel): a tracker whose directive carries `autoclose=never` keeps exit 0 as a strong PASS *signal* but the sweeper posts the evidence comment and **leaves the issue open for human closure** — it never auto-closes. Use it for regulated-data or compliance-linked trackers where detector precision cannot be proven (three review rounds demonstrated that every recognizer-based probe has evasion shapes; a false PASS silently auto-closing a live compliance tracker is irreversible, while a false open costs one human review). Default is `autoclose=auto` (current behavior) for every directive that omits the attribute; an unrecognized value fails safe to `never` and logs loudly. The attribute sits inside the same column-0 unfenced `<!-- soleur:followthrough ... -->` directive, e.g. `<!-- soleur:followthrough script=scripts/followthroughs/x.sh earliest=2027-01-31T00:00:00Z autoclose=never -->`.
   - Exit 1 = FAIL (criteria not met → sweeper comments, leaves open)
   - Any other exit = TRANSIENT (network failure, timeout → sweeper retries next sweep)
   - **Per-probe wall-clock cap (#11215).** The sweeper runs every probe under `timeout -k 10 $FT_PROBE_TIMEOUT` (default **300 s**). A probe that outlives it is killed with its whole process group, logged as `<script> TIMED OUT after <N>s (rc 124 -> 3, CANNOT ESTABLISH)`, and rendered as CANNOT ESTABLISH (exit 3) on the tracker. A probe that routinely needs more than a few minutes is a defect in the probe (bound its own reads), not a reason to raise the cap; the job ceiling (`timeout-minutes` in `scheduled-followthrough-sweeper.yml`) must stay above the cap times the number of slow probes.
   - **Exit 78 = refused to run under shell tracing** (`EX_CONFIG`, #7797). It lands in the TRANSIENT bucket above, which is the fail-safe direction — never a false PASS — but it is a *configuration* signal, not a network one: the probe declined because tracing was on while a live credential was in scope. Re-run with the credential unset to trace safely. A probe stuck reporting 78 every sweep is a caller enabling `-x`, not a flaky dependency.
   - The script may print human-readable output to stdout/stderr; the sweeper captures the last 4 KB and posts it as a comment.
   - **A registered sub-vocabulary inside the TRANSIENT bucket, for NOTIFY-ONLY probes.** Some
     trackers must never be closed by a probe — a legal record whose close is an operator's
     judgement, say. Such a probe can take neither 0 (the close verb) nor 1 (which comments
     "still exits 1" and reads as a regression), so *every* verdict it has lands in the bucket
     above and the sweeper's heading renders them identically. Three codes are reserved so the
     heading distinguishes them: **2 = NOT YET** (measured, nothing qualifies yet — the normal
     daily state), **3 = CANNOT ESTABLISH** (the probe could not measure, and says why), and
     **5 = ACTION REQUIRED** (the condition fired; a human must act). `sweep-followthroughs.sh`
     maps these to words in the comment heading; anything else still reads TRANSIENT. First use:
     `scripts/followthroughs/ccla-representative-icla-7922.sh`. A probe for a HUMAN-GATED step may pair the same 3 and 5
     with 0: 0 once the step is done, 5 until then, never 1 (`inngest-flip-canary-retired-12878.sh`). A session is not an
     executor: the soak gate voids an override that names one. A notify-only probe should say
     so in its header and assert the never-0/never-1 invariant in its own suite — an exit-code
     contract nothing drives is a comment. The operator ends such a tracker by closing it AND removing
     its `follow-through` label: the sweeper's closed-set pass keeps running the probe of a tracker
     closed as completed, for the lookback window, for as long as the label is on.
   - **State the probe's CREDENTIAL POSTURE in its header, and be exact about what "none" covers.**
     A probe declaring no `secrets=` holds no credential *in its environment*. That is not the same
     as running unauthenticated: `actions/checkout` persists a token into `.git/config`, so any
     `git fetch` the probe makes uses it whether or not the probe knows. If the probe's reads are
     genuinely anonymous, set `persist-credentials: false` on the workflow's checkout and measure
     the anonymous read once — do not infer it.
   - **A probe that will one day be RETIRED needs its retirement written down where the probe is.**
     When the tracker closes, the probe file usually goes with it — and anything else that
     references it (a parity arm in another suite, a back-pointer comment in a third file, a
     runbook section) is left dangling, discovered by whoever next reddens that suite. List those
     references in the probe's header under a `RETIREMENT:` line, so the deletion is one grep.
     Enumerate generated-registry rows (a `suite-shard-legs.tsv` manifest row, an index entry)
     and mid-document mentions, not just the file's own siblings — the issue-8006 probe's
     RETIREMENT listed 3 sites and the true footprint was 5. Treat the header as a seed: at
     retirement time, re-census `git grep <unnumbered-stem>` over live-code dirs and disposition
     every hit in the plan.
   - The script must be deterministic in its exit semantics: do not exit 0 on partial success.
   - **A probe that greps `gh run view --log` for a marker must anchor on the EMITTED line, and prove "ran" from the jobs JSON.** GitHub echoes each step's `run:` source into the log, so a marker that a workflow prints with `echo "MARKER ..."` appears in the log of every healthy run as source text; an unanchored regex counts it and the probe reads success as failure. Match the timestamp-prefixed, end-anchored line (`<ISO-8601Z> MARKER ...$`), put a log fixture containing the echoed source in the probe's suite, and count a workflow as exercised only when the converted step's conclusion is `success` in `gh run view --json jobs` (a run can conclude `success` with that step skipped). **Why:** #9905 — the S4 first-runs probe would have false-FAILed on the merge's own release run (11 echoed marker literals in the release workflow's own source); see `knowledge-base/project/learnings/2026-10-10-a-log-scraping-probe-matched-the-script-it-echoed-and-the-inline-copies-dropped-the-trim-the-library-had.md`.
   - **Correlate a measurement probe to the exact artifact its producer emitted, and keep the verifier outside the population it measures.** If a step log emits a durable artifact URL or id (for example an `#issuecomment-<id>` URL), parse and fetch that exact artifact; a time window is only a sanity bound, never identity. Before PASS, require positive evidence that the mechanism under test was reached — absence of the target failure is not success when a pre-gate failure produces the same absence. Before enrolling the tracker, compare its labels with the automation population being verified and exclude self-referential verification issues while open (for machinery-drain, `keep-open`). **Why:** #13124 — review caught indirect time-window comment correlation, missing post-gate liveness evidence, and a tracker that would have entered the drain population it existed to measure; see `knowledge-base/project/learnings/workflow-issues/indirect-evidence-made-followthrough-probe-nonbinding-20261128.md`.
   - **A probe suite's stubs that fail on demand must drain their input before exiting, and the suite runs the probe with SIGPIPE ignored.** CI job steps run with SIGPIPE ignored. So a stub that exits without reading leaves its writer with EPIPE and a stderr line, which flakes an empty-stderr verdict. Judge the exit code AND the full stdout line and line count, never the exit code alone; match a prefix only where a must-pass row proves the rewording is allowed. A mutation control only appends a comment line. A mutant counts as killed only when a case fails on it, never when a row fails to apply its edit. **Why:** #13308 — the suite was red in 9 of 30 runs under ignored SIGPIPE; see `knowledge-base/project/learnings/test-failures/2026-12-01-my-failable-stubs-exited-without-reading-and-ci-ignores-sigpipe.md`.
   - **Never name the retired Sentry credential.** The sweeper's Sentry read is `SENTRY_ACTIONS_RO_TOKEN` (the org-level read-only `actions-read-prd` integration, ADR-031, repo secret only). The canonical vendor env-var name it replaced is banned anywhere under `scripts/followthroughs/` — any file at any depth, executable line or comment (one recursive literal grep; a superstring counts) — because a workstation `doppler run -c prd_terraform` binds a *personal*, human-account-scoped token under it (#7797, #7946). Enforced as **rule 2** of `scripts/lint-followthrough-varq-ban.sh` (the executable form of this census); rotation: `sentry-actions-ro-token-rotation.md`.
   - **Never gate the exit code on `: "${VAR:?msg}"`.** Under a non-interactive shell that word-expansion aborts with status **1** (= FAIL in this contract), so a trailing `|| { echo TRANSIENT; exit 2; }` is dead code and an unprovisioned/empty secret reports FAIL instead of TRANSIENT. Use `if [[ -z "${VAR:-}" ]]; then echo "TRANSIENT: ..." >&2; exit 2; fi`. **Enforced mechanically by `scripts/lint-followthrough-varq-ban.sh`** (registered in `scripts/test-all.sh`, merge-blocking `test-scripts` shard; #6757) — a banned form on any executable probe line reddens CI. Accept both `200` AND `201` from the Supabase Management query endpoint (`/database/query` returns 201). Verified in `scripts/followthroughs/autovacuum-thrash-6168.sh` (PR #6164) — see `knowledge-base/project/learnings/best-practices/2026-07-07-followthrough-and-shape-gate-silent-falseness.md`.
   - **Query a sink the signal is ACTUALLY written to, and fail-safe when the signal path is unproven.** A soak that greps a sink the target signal never reaches PASSes vacuously and auto-closes the tracker blind (#5934: queried Sentry for an in-sandbox line that this host's `vector.toml` never mirrors to Sentry — only Better Stack). Verify the emit→sink wiring before trusting a zero-count; require a positive liveness marker (proof the producer ran) before treating "zero bad events" as PASS, and exit **TRANSIENT** (not PASS) on any auth/query failure or missing-liveness — so the gate can never false-close.
   - **Pin an ordering on every Sentry `/events/` coverage argument.** Also pass `dataset=` (for example `dataset=errors`) to the organization-wide `/events/` endpoint: without it Sentry answers 410. `sort` is an optional request param — `get_orderby` returns `None` when it is absent, so there is no ORDER BY guarantee and "newest-first" is observed behavior, not contract. A `statsPeriod=…&per_page=N` read that argues "the newest N rows provably cover the window" is unsound unless it pins `&sort=-timestamp` or bounds the window with `start=`/`end=` — and the bound must sit on the same logical line as the `/events/` literal (a bound on a separate statement is invisible to the lint). A `field=<name>()` aggregate select is exempt. Enforced as **rule 6** of `scripts/lint-followthrough-varq-ban.sh` — an unbound `/events/` call fails CI, so a dropped param reddens the harness. **Why:** CTO ruling on PR #11543; see `knowledge-base/project/learnings/2026-10-29-sentry-events-sort-optional-pin-it-for-coverage-arguments.md` (its census of unpinned sibling probes was closed by #11553).
3. **Declare needed secrets** via the directive's `secrets=` clause. Only the named secrets get exported into the script's environment. Add the secret to `.github/workflows/scheduled-followthrough-sweeper.yml` `env:` block if it isn't already wired.
4. **Add the directive** to the issue body:

   ```html
   <!-- soleur:followthrough
     script=scripts/followthroughs/sentry-checkins-3859.sh
     earliest=2026-05-17T18:00:00Z
     secrets=SENTRY_ACTIONS_RO_TOKEN
   -->
   ```

   **Paste it UNFENCED, at column 0.** The example above is fenced only so it renders in this
   document; the sweeper SKIPS fenced blocks by design (#4200 Gap 3 — a fenced directive is an
   example, not an enrolment) and anchors the opener at column 0. A fenced or indented
   directive is visibly present in the issue body and enrols nothing, which is the hardest
   version of this failure to notice: six of 56 open trackers were dead that way, the oldest
   silent since 2026-06 (#7490). Both the `gh issue create` hook and the sweeper now name the
   fence as the cause instead of reporting a missing directive.

   Place it inline anywhere in the body. Multiple directives in one body: only the first is honored.

5. **Open a PR** that lands the script + (optionally) any new secrets in the workflow env. CI on the PR includes the workflow file's syntax check.

**Before shipping a change to a probe, dry-run the REAL sweeper on the branch.** A fixture suite
certifies the probe's logic. It cannot see whether the host can still answer the query at today's
data volume, and an open-topped window's volume grows daily. Run
`gh workflow run scheduled-followthrough-sweeper.yml --ref <branch> -f dry_run=true`. It is
read-only and posts nothing. A run on any branch but `main` never comments or closes, also when `dry_run` is left out; a branch cut before #15034 merged has the old workflow file and still needs `dry_run=true`. Then read the tracker's `exit=` line and output tail in the run log.
**Why:** #6178/PR #8835. A 144/0 suite shipped pins for a probe whose heaviest slice timed out on
the host's page 8 every time, and only the dry run showed it
([learning](../../../project/learnings/2026-09-25-a-fixture-suite-cannot-see-that-the-probe-can-no-longer-take-its-reading.md)).

## Directive fields

| Field | Required | Notes |
|---|---|---|
| `script` | yes | Path MUST start with `scripts/followthroughs/`. Other paths are refused (defense against tampered issue bodies pointing at arbitrary files). |
| `earliest` | yes | ISO-8601 UTC timestamp. The sweeper skips the issue until `now >= earliest`. |
| `secrets` | optional | Comma-separated GitHub secret names. Only these are exported into the script's environment. Omit if the script needs no secrets. |
| **Placement** | yes | The `<!--` opener MUST be at **column 0 and outside any code fence**. Fenced blocks are skipped wholesale and the anchor is column-0, so an indented or fenced directive parses as no directive at all. This is a field of the directive in every sense that matters — get it wrong and the other three are never read. |

**Where the gate resolves `script=` (worktree caveat).** The PreToolUse
directive gate resolves `script=` under `HOOK_CWD` — the MAIN checkout, not
the worktree — so a probe that exists only inside the PR worktree is
reported "does not exist" at `gh issue create` time (measured on PR #9113).
Copy the probe to `<main-checkout>/scripts/followthroughs/` (untracked; the
PR lands the canonical copy) before filing, and give `earliest=` the full
ISO-8601 form (`YYYY-MM-DDTHH:MM:SSZ`, not a bare date).

## Trigger → verification mapping

Deferred-scope-out issues (filed by `/soleur:review` §5) carry a **re-evaluation
trigger** in one of four concrete shapes. The review skill auto-wires each into
this substrate: it adds the `follow-through` label, scaffolds a verification
script (from [`../../../../plugins/soleur/skills/ship/references/followthrough-stub-template.sh`](../../../../plugins/soleur/skills/ship/references/followthrough-stub-template.sh)),
and embeds the directive — so the issue auto-closes the moment its trigger fires
instead of rotting open. Each trigger shape maps 1:1 to an exit-code probe:

| Trigger shape | `earliest=` | `secrets=` | Verification script body (fill into the stub) |
|---|---|---|---|
| **Date** — `Re-evaluate by YYYY-MM-DD` | `<date>T00:00:00Z` | none | trivial `exit 0` (a real `exit 0` script file is still required — the gate rejects an empty/absent `script=`); the `earliest` wall-clock gate alone defers closure until the date |
| **Dependency** — `Re-evaluate when #N lands` | filing date | `GH_TOKEN` | `[[ "$(gh issue view N --json state --jq .state)" == CLOSED ]] && exit 0 \|\| exit 2` |
| **Event-grep** — `Re-evaluate when <pattern> matches in <corpus>` | filing date | `GH_TOKEN` (gh corpus) | corpus probe nonempty ? `exit 0` : `exit 2` — e.g. `gh run list --workflow X --status success --created ">=<cutoff>" --json conclusion \| jq -e 'length >= 1' >/dev/null && exit 0 \|\| exit 2` |
| **Counter** — `Re-evaluate when <counter> exceeds <threshold>` | filing date | `GH_TOKEN` (gh/API counter) | `[[ "$count" -ge "$threshold" ]] && exit 0 \|\| exit 2` where `$count` comes from `gh`/SQL/grep |
| **Soak** — `<signal> stays at ~0 for N days post-deploy` (often gating an ADR `adopting → accepted` flip) | `<deploy>+Nd` (UTC; gates the first check to after the soak window) | `SENTRY_ACTIONS_RO_TOKEN` (Sentry-rate soaks; the org-level read-only `actions-read-prd` integration, ADR-031) | rate==0 over a window pinned strictly after deploy ? `exit 0` : `exit 1` — mirror [`reconcile-ff-only-sentry-4977.sh`](../../../../scripts/followthroughs/reconcile-ff-only-sentry-4977.sh) / [`ac8-founder-ambiguous-soak-5673.sh`](../../../../scripts/followthroughs/ac8-founder-ambiguous-soak-5673.sh) (`start=` pins the window past deploy so pre-deploy events don't contaminate the verdict). Enforced at ship time by the **Soak-Gated Follow-Through Enrollment Gate** (ship/SKILL.md Phase 5.5) — a soak declared in PR/plan prose blocks PR-ready until its tracker is enrolled here. |
| **Post-deploy incident soak** — alert channels stay clean for Nh after a merge/deploy (generic; epic #10390, ADR-298) | `<deploy>+Nh` (UTC; for THIS script `earliest` is the soak END — it derives `deploy_ts` as `earliest − window`, so `earliest=<deploy>+Nh` both gates the first sweep and pins the window) | `GH_TOKEN,BETTERSTACK_API_TOKEN` (gh reads the `ci/` issue family — `secrets=GH_TOKEN` is MANDATORY for any gh-using probe even though the soak files nothing; `BETTERSTACK_API_TOKEN` is the account-wide uptime-API read already bound in the sweeper env) | zero new Better Stack incidents AND zero new `ci/`-labeled issues in `[deploy_ts, deploy_ts+Nh]` → `exit 0`, else `exit 1`; every read failure → CANNOT ESTABLISH; a `paused`/`pending` member is tolerated but cannot establish liveness alone (zero armed members → CANNOT ESTABLISH, the 2026-07-24 learning). Use [`post-deploy-incident-soak.sh`](../../../../scripts/followthroughs/post-deploy-incident-soak.sh) verbatim — it is generic (no pinned issue number); enroll it per merge on the merge's tracker. |

**A probe's required inputs must be derivable or forwardable under `env -i`.** The sweeper forwards only `PATH` and the `secrets=` names that are also bound in the workflow `env:`. A required variable that is neither (an author-set deploy floor, a date) is `unset` in CI: the probe exits "cannot establish" on every sweep and never reaches its escalation. Derive the value from the checkout (the sweeper uses `fetch-depth: 0`, e.g. the committer time of the commit that added the probe) and keep the variable only as an optional override. #10552. For post-deploy windows, however, merge-queue commit time precedes production deploy completion (sometimes by hours): derive the deploy-end floor with `scripts/lib/deploy-window-start.sh` (`deploy_window_start_epoch <commit-sha>`, declaring `secrets=GH_TOKEN`) instead, or pin the verified deploy-end epoch for trackers that outlive GitHub Actions' 90-day log retention or run under `sweep-deploy-channel`.

**`secrets=GH_TOKEN` is MANDATORY for any gh-using probe.** The sweeper runs
verification scripts under `env -i` (PATH + HOME + directive-declared `secrets=`
ONLY). On the CI runner `gh` authenticates from `GH_TOKEN`, not `~/.config/gh`,
so a gh-using script with NO `secrets=GH_TOKEN` is unauthenticated → `gh` fails →
the probe returns exit 2 (transient) on every sweep and the issue **never closes**
(a silent never-close, not a loud failure). The date shape is the only one that
needs no `secrets=` (its body never calls `gh`). This is the same opt-in
mechanism `sentry-checkins-3859.sh` uses (`secrets=SENTRY_ACTIONS_RO_TOKEN`).

**Exit contract** (same as Author workflow): `0` = PASS → sweeper closes;
`1` = FAIL → sweeper comments + leaves open (reserve for a genuine "this should
NOT close" regression, not a not-yet condition); any other exit = TRANSIENT →
retry next sweep (use `exit 2` for "the trigger has not fired yet").

**`earliest=` semantics.** It is a hard wall-clock gate evaluated BEFORE the
script runs (`scripts/sweep-followthroughs.sh` skips the issue until
`now >= earliest`). For the **date** shape it IS the verification. For
dependency / event-grep / counter shapes the *script* self-gates via its
transient exit, so set `earliest=` to the filing date — do NOT set a far-future
`earliest=` (that double-gates and delays verification).

**Scaffolding contract.** `cp` the stub template → replace the TODO body with the
probe for the trigger shape → `chmod +x` → embed the directive (include
`secrets=GH_TOKEN` for any gh-using shape — dependency / event-grep / counter).
The script must exist + be executable on disk BEFORE `gh issue create --label
follow-through` runs — `.claude/hooks/follow-through-directive-gate.sh` (and the
sweeper) reject a missing/non-executable `script=` path. For review-time filings
the script lands in the review PR's branch.

**Enrolling on a PRE-EXISTING issue** (the auto-wire only fires on issue
create): manually add the `follow-through` label — the sweeper enumerates by
label and never parses bodies, so an unlabeled directive is invisible; verify
no prior directive; directive at column 0; canonical
`script=scripts/followthroughs/<name>.sh` (a bare name fails path
canonicalization **silently** — stderr-only, zero comments, every run);
post-merge, verify the sweeper run log shows the script actually ran — "it
didn't comment" is indistinguishable from "it worked". And note: the sweeper
comments on EVERY non-0/1 verdict with no dedup, so an indefinite-horizon
"watch for upstream" directive spams the tracker (~30 comments/month) — use a
dedicated `scheduled-*-drift.yml` workflow + `Ref #N` for that shape instead.

**First deferred-scope-out instance**: #3950 (review: cla-evidence scripts
hardening bundle) — `scripts/followthroughs/cla-evidence-hardening-3950.sh` is the
worked event-grep example (asserts the 4 hardening markers are intact, then
probes for a post-PR-#4784-merge green `cla-evidence.yml` run; `earliest=` is the
merge timestamp; its directive declares `secrets=GH_TOKEN`).

## Security guarantees

- Verification scripts are code-reviewed at PR time and live committed in the repo. Issue body editors cannot inline-execute code, only reference an existing path.
- The sweeper exports a narrow allowlist of secrets (declared per-script), not the full workflow env.
- Issue body content reaches the sweeper via `awk` on stdin (no shell interpolation). Directive values are passed to the verification script as environment values and command-line args, never via shell-evaluated strings.
- The sweeper uses `gh` CLI for issue close/comment, not raw token interpolation.

- **An operator-confirmed probe filters verdicts through `scripts/lib/trusted-verdict.sh`, never an
  inline `authorAssociation` (GraphQL) or `author_association` (REST) select.** `jikig-ai/soleur` is public with issues open, so an
  unfiltered `.comments[].body` accepts a verdict from any authenticated GitHub user (#7448). The
  filter that closed that hole introduced a quieter one: **`authorAssociation` is computed against
  the READING token's visibility**, so a member whose org membership is PRIVATE renders as
  `CONTRIBUTOR` under the sweeper's `GITHUB_TOKEN` and their verdict is dropped silently.

  Measured 2026-09-19 on the same comment, two tokens, in the same hour:

  | Token | `authorAssociation` for `deruelle` | Old filter's verdict |
  |---|---|---|
  | operator PAT | `MEMBER` | honoured |
  | sweeper `GITHUB_TOKEN` | `CONTRIBUTOR` | **dropped** |

  That is why #6617 reported FAIL every night for two months against an issue whose
  `RESULT: PASS` had been recorded on 2026-07-20 (sweeper run 35470503032 prints the
  `CONTRIBUTOR` reading next to `would close with verdict=PASS`, i.e. the reading AND the fix in
  one log). `GET /repos/{owner}/{repo}/collaborators/{login}/permission` resolves EFFECTIVE
  permission, does not depend on membership visibility, and answers 200 under `GITHUB_TOKEN`
  (measured in that same run, so the CODEOWNERS fallback the plan held in reserve was not needed).
  The lib honours `admin`/`maintain`/`write` only.

  Two arms of it are easy to get wrong and both have fixtures: a permission read that FAILS
  (403, network) is `TRANSIENT`, never "untrusted" — absence of evidence is not evidence; but an
  HTTP **404** (`"<login> is not a user"`) is DEFINITIVE and drops just that author. `github-actions`
  comments on nearly every tracker and answers 404, so collapsing the two makes every such thread
  permanently unresolvable — the same permanent red, reached from the other side.

  `scripts/lint-followthrough-varq-ban.sh` rule 4 enforces the POSITIVE OBLIGATION: a probe
  under `scripts/followthroughs/` that reads issue comments AND branches on a `RESULT:` verdict or
  an `S<n>-<WORD>` soak marker must route that decision through the lib. Which comment-read
  spellings, marker spellings and files it covers, and what it does NOT, is one paragraph: the
  COVERAGE paragraph in the rule-4 section of that script (this runbook does not restate it). Rule 5 (#9818) is the complementary SPELLING ban: no non-test probe may name
  `author_association` or `authorAssociation` (either spelling, any case) on an executable line
  (whole-line comments are stripped, a trailing `# why` mention fires, no per-line opt-out). Rule 5
  bans the spelling; rule 4 owns the obligation. Rule 4 alone stayed green over the S2 and S3 soak
  probes because it keyed on `RESULT:`, which a marker probe never writes: they filtered on
  `author_association` and dropped the operator's activation marker (#9818). Incident and
  measurement: `knowledge-base/project/learnings/2026-10-13-a-lint-anchored-on-the-verdict-word-stayed-green-over-the-marker-probes-that-had-the-same-defect.md`.

  **Which view.** Need the comment's created time -> `trusted_verdict_comments <issue>`; otherwise
  `trusted_verdict_bodies <issue>`. The bodies view returns the trusted bodies, stripped of fenced
  blocks and HTML comments, of authors who have a marker line at all (a
  `RESULT:` probe, or a marker probe that orders markers by the marker's own timestamp, like S2).
  The comments view returns one compact JSON object `{t,b}` per trusted comment (`t` = `createdAt`,
  `b` = the stripped body): a probe that orders by comment time (S3's CONFIRMED-before-
  ACTIVATED) reads `.t` and projects `.b` with `jq -r '.b'`. Both are views of one core. The causes of
  rc 2 are the ONE list in the header of `scripts/lib/trusted-verdict.sh` (the comments view has one
  cause of its own there); this runbook does not restate it. Map rc 2 to the probe's CANNOT ESTABLISH
  exit: a NEW probe exits 3 (the sweeper renders 3 as CANNOT ESTABLISH and 2 as NOT YET, so an `exit 2`
  on a failed read tells the operator to wait). The three `RESULT:` probes that predate the rule
  (`concierge-strand-754ee124-5733.sh`, `cpx22-invoice-reconcile-7431.sh`,
  `inngest-zot-client-authz-6500.sh`) exit 2 on rc 2, which renders NOT YET and is still non-closing;
  they are not migrated here. Check any projection too, and check the marker chains: an empty
  projection after a jq failure erases every marker, and a bare `x="$(... | grep | sed | sort | tail)"`
  drops the status of every stage (a failing sed/sort/tail or a grep error reads as "no marker", so a
  dropped DEACTIVATED marker can turn a FAIL into a PASS). Take the whole `PIPESTATUS` array in one
  assignment and treat grep rc 1 as the only non-zero answer: the stub template shows the shape and the
  two soak probes carry it.

  **Paging.** `gh issue view --json comments` returns ALL pages of comments: measured 214 returned
  against 214 on the issue (`gh api` comment count) on #9777 at review time, and 220 against 220 on
  2026-10-13 after the thread grew, gh 2.102.0. The fake `gh` in the suites cannot model pagination,
  so no suite pins it; the rows named `latebatch` / `M-NOSLICE` pin only that the probe's and the
  lib's own jq do not slice a long comment list.

  **Semantics to state, not to rediscover.**
  - Trust is resolved at READ time: a commenter demoted later stops counting retroactively (an old
    `ACTIVATED` can become live again if its `DEACTIVATED` author is demoted), and a user promoted
    later retroactively legitimizes their earlier markers.
  - `createdAt` is CREATION time, not edit time (`gh` exposes no `updatedAt`), so S3's
    CONFIRMED-before-ACTIVATED check guards operator mistakes, not tampering by a writer.
  - A seated bot must never relay raw issue text at line start (a relayed `S2-ACTIVATED:` line
    authored by a writer-level bot would count).
  - WHO COUNTS changed once, in #9818, and the old and new sets are NOT nested. The trusted set is
    now `admin`/`maintain`/`write` (a `write` author can therefore close a tracker even where a
    tracker's issue text says "owner/member/collaborator"). GAINED: a private-org member who holds
    one of those permissions (read as CONTRIBUTOR under the sweeper's token, dropped before). LOST:
    an OWNER/MEMBER/COLLABORATOR association that carries only `read` or `triage` (a collaborator
    invited with `read`, an org member whose only access is the org base permission), who counted
    under the association. Also new: fenced blocks and HTML comments are stripped (a marker inside a
    CommonMark-style fence or a `<!-- -->` comment counted before and is ignored now), and an author
    is looked up only if some comment of theirs has a line starting `RESULT:` or `S<n>-<WORD>:`
    (a commenter who posts no such line is never looked up; anyone CAN post one and become a candidate,
    and a candidate whose permission read errors with a non-404 still makes the lib rc 2. The lib
    header is the single statement of this and of the marker-family contract for lib-routed probes).

  The difference is load-bearing and was measured. While the rule banned the wrong MECHANISM, a
  live probe read `.comments[].body` with **no author filter at all** — strictly worse than what
  was banned, and invisible to it: the lint ran rc 0 over the verbatim #7448 forgery shape. A rule
  green over the exact hole it advertises protection from is worse than the doc, because it
  converts "we wrote this down" into "we gated it".

  What the rule does and does not see. It reads comments through `gh issue view --json comments`,
  `--comments`, `.comments[]` or the `gh api .../issues/N/comments` REST route; it treats any
  `RESULT:` on an executable line as a verdict branch, so extracting the verdict and comparing it
  later is still branching on it; and **calling the lib does not exempt a raw read beside it** —
  a compliant probe has no direct comment read at all, because it takes its bodies from the lib.
  It is comment-stripped, so a comment explaining any of this is still writable. Its own floor is
  keyed on comment-reading probes by ANY route (direct or via the lib), so migrating a probe onto
  the lib moves it within the corpus instead of out of it.

  **Three further requirements follow from the same public-repo fact, and the lib does not cover
  any of them — they are the consuming probe's job.** All three were measured on real probes (#7448):

  1. **Anchor the verdict with `\b`.** A bare `^RESULT: PASS` matched `RESULT: PASSing on this for
     now` — prose that is not a verdict, read as one.
  2. **Never echo the matched line unredacted.** The sweeper posts a probe's stdout back as an
     issue comment, and the next run re-reads that comment as input: a probe that echoes the
     verdict it matched re-seeds it, latching the issue unclosable.
  3. **Hardcode the tracker number; never self-locate by searching issues for the probe's own
     filename.** GitHub's issue search matches COMMENT bodies as well as issue bodies and is
     relevance-ordered, so taking the first hit can point the probe at one issue while the sweeper
     closes another.

## Sharp edges for Better Stack log-content probes

- **A PASS built from "positive evidence exists AND a violation is absent" is only as wide as its NARROWEST absence query — and the test stub must filter on every dimension the real reader does.** Write the scope of each positive predicate (a LIVE heartbeat, an owner row, a stamp) and of each absence query (drift, refusal, pre-boundary rows) along shape, host, clock (`dt` vs the host's `start_ts`), machine and page completeness. Anywhere the positive side is wider is a false PASS. A stub that shape-checks `--since`/`--until` but does not filter on them leaves every time bound in the probe deletable at green. **Why:** #7761/PR #8690 — seven reproduced false-PASS paths on a green 223-assertion suite. See `knowledge-base/project/learnings/2026-09-24-my-probe-accepted-more-evidence-than-its-absence-queries-could-see.md`.
- **Discriminate on the journald SYSLOG_IDENTIFIER FIELD, never a bare payload substring, and model fixtures on the REAL escaped JSONEachRow shape.** The Vector source is shared: inngest ships GitHub-webhook logs (SYSLOG_IDENTIFIER=doppler etc.) that embed branch names, issue/PR bodies, and quoted marker strings — so any marker a human types into GitHub appears in *another* producer's rows, and a bare-substring probe self-contaminates (the tracker's own body quotes the marker → false-FAIL → sweeper re-seeds it). Isolate the field in both byte-forms: server `--grep 'SYSLOG_IDENTIFIER":"<tag>'` (LIKE, unescaped column) + client `grep -F 'SYSLOG_IDENTIFIER\":\"<tag>\"'` (escaped stdout). Fixtures must reproduce the escaped JSON `raw`, not bare syslog. **Run the live discoverability query at /work, not post-merge** — it is the only check that surfaces the escaping and the contamination before merge. See `knowledge-base/project/learnings/2026-07-18-betterstack-followthrough-probe-must-field-isolate-syslog-identifier.md` (#6475).

- **A probe that reads a resource's ARMED/enabled/unpaused state has a hidden dependency on the per-member wiring that arms it — and that wiring does NOT fan out with `for_each`.** When a soak asserts a new host/tenant's Better Stack heartbeat is `up`, trace the ENABLE path (the apply arm-gate's `arm_one` calls, the `systemctl enable`, the `paused=false` flip) and confirm it was extended to the new member, exactly like the roster-coupled parity guards. A `for_each`-created monitor is born in its declared state (`paused=true` + `ignore_changes=[paused]`), so it reads `paused`, **never `ABSENT`** — a probe's "not-provisioned ⇒ ABSENT ⇒ TRANSIENT" contract silently does not hold for the born-but-not-yet-armed window, and the probe **false-FAILs a healthy target** (paused ≠ up → DARK) with the tracker never closing. Route `paused`/`pending` to TRANSIENT, distinct from ABSENT and a genuinely-down status. See `knowledge-base/project/learnings/2026-07-24-followthrough-soak-must-arm-every-new-member-monitor.md` (#6459).
- **A probe that proves a ONE-TIME event through a `--since` window stops proving it once the window slides past the event, and on a CLOSED tracker the resulting exit 1 REOPENS it.** When the tracker closes, retire its directive in the same step, or key the verdict on a recurring terminal-state row instead of the transition row. **Why:** #8296 — `inngest-luks-cutover-6894.sh` read `--since 48h --grep cutover-complete`; the only such row was 2026-09-20 15:29Z, so every sweep from 2026-09-23 (its `earliest`) would have exited 1 and falsely reopened the operator-closed #8295.

- **In a NOTIFY-ONLY probe, put the xtrace refusal first and the rc-remapping EXIT trap directly after it, with nothing in between.** `lint-shell-trace-credential-refusal.py` requires the refusal in the prologue, and the refusal can only exit 78, so no 0/1 path opens before the trap. Assert the ordering, exactly one `trap`, and no `exec`/`kill` in the probe's suite: `exec true` and `trap - EXIT` both bypass the remap. Also pin BOTH `.host` and `.host_name` on the rows: every host writes into one Logs source. **Why:** #8296 PR-2 review — the structural seat found all three open in a green 91-case suite (the retired #8296 probe).

- **A decoded warehouse line is not necessarily ONE row from ONE emitter — pin each signal to its emitter at offset 0 AND to its row shape, decode to exactly one line per row, and count server fields once (#7556).** The source is shared with webhook receipts that quote attacker-influenceable text; `jq -r` re-emits an embedded newline as a row break (one message can forge a whole sample floor), a client-controlled `User-Agent`/`path`/`username` inside a correctly-pinned row can quote the signal or carry a second `statusCode:`/`latency:`, and a read whose empty answer reads as "none" (a drop guard) must account for every row it fetched. Reference implementation: `scripts/followthroughs/zot-upload-ceiling-7556.sh` (`DECODE_PY`, `CONFIG_PY`, `CLASSIFIER_PY`) and its forgery rows in the `.test.sh`.

- **A tracker closed on PASS drops its probe out of the sweep after `CLOSED_LOOKBACK_DAYS`
  (14) days — a check meant to outlive its tracker is NOT a follow-through probe.** Enroll it as
  a standing alert (the ADR-218 `logtail_exploration_alert` pattern) and say so in the probe's
  header; a probe whose header claims post-close regression detection while its tracker is
  closed is a defect class (#10321 — `zot-log-channel-7440.sh` claimed "enrolled as a REGRESSION
  detector" for ~7 dormant weeks). When closing such a tracker, land the standing vehicle in the
  same or a linked PR and correct the probe header's enrollment claim.

## Sharp edges for `gh run view --log` probes

- **GitHub drops step-name attribution ~2-3 weeks after a job completes**: every
  log line returns under field 2 `UNKNOWN STEP` while the content survives.
  A probe anchoring on the step-name column (`index($2, step)`) reads a proven
  trail as zero-line and takes its own tripwire on every aged job in its
  window (#11600). The countermeasure — proven in
  `git-data-boot-poll-8178.sh` (#8262) and adapted in
  `web-first-deploy-10585.sh` (#11603), `web-fresh-boot-zot-8651.sh` and
  `git-data-rehearsal-evidence.sh` (#11607): strip CR + the UTF-8 BOM globally
  (`${log//.../}` or `sed 's/\xef\xbb\xbf//g'` — exact three-byte sequence, one
  mark per section; NEVER `tr -d`, which deletes the bytes independently and
  corrupts other UTF-8), then slice the step's output region on the runner's
  `##[group]Run` headers, first header stamped at or after the step's
  `started_at` from the jobs API, next header or EOF closing the region. Feed
  the region through the same emitted-vs-echoed filter as the named path, and
  evaluate any zero-parseable tripwire AFTER recovery — an empty region, no
  `started_at`, or a region with no trail-pattern lines is the same CANNOT
  ESTABLISH. Two spelling/scope variants to check before copying: `gh run view
  --json jobs` embeds camelCase `startedAt` (the 10585 probe's REST
  `gh api …/jobs` reads snake_case `started_at`), and a WHOLE-RUN log
  (`gh run view <id> --log`, not `--job`) carries every job's sections in one
  stream — `git-data-rehearsal-evidence.sh` pre-filters the slice by field-1
  job name so a sibling job's `##[group]Run` header cannot open the wrong
  region, and re-attributes each region line as `<job>\t<step>\t<ts>
  <content>` so the SAME anchored awk re-reads it (one parse grammar, no
  second copy).
- **`awk -v` binds its operand by POSITION in `var=value` form — `-v name
  "$val"` (two argv entries) is not `-v name="$val"`.** Split, the name trips
  gawk's `var=value` validation while the value falls into the program-text
  position and nothing is written; under `2>/dev/null` plus an output-emptiness
  check the crash lands on the helper's DESIGNED "unrecoverable" code and is
  indistinguishable from it (#11607 — `step_region` in
  `git-data-rehearsal-evidence.sh`, caught only by a fixture whose expected
  outcome was a SUCCESSFUL recovery). See
  `knowledge-base/project/learnings/2026-11-01-a-two-word-awk-v-mapped-the-helpers-crash-onto-its-designed-failure-code.md`.

## What the sweeper does NOT cover

- **One-shot scheduling**: every sweep checks every open follow-through. If you want a script to run exactly once at a specific timestamp, that's a regular scheduled workflow, not a follow-through.
- **Inline scripts**: scripts must be committed. We considered allowing inline shell in directives and rejected it for security.
- **Multi-step verification**: each script is one binary pass/fail. For verifications that span multiple days with different criteria, file multiple follow-through issues that block each other.

## A probe that closes its tracker over a time window (#10972, 2026-10-26)

A probe whose exit 0 closes the issue after a window of recurring check-ins must prove the property it names, not a count that usually implies it.

- **Cover slots, not rows.** "One ok per 12-hour slot" is a claim about distinct slots: bucket each row by its own timestamp and require every bucket. A row count is satisfied by a duplicate or manual re-dispatch standing in for a slot that never ran.
- **Allowlist statuses, never denylist.** An unrecognised status word is exit 3 (cannot establish), printed from a closed token set so response text never reaches the public comment.
- **Pin the window and the clock in the probe.** The sweeper re-reads and honours an edited `earliest=`, so the probe refuses to judge before its own pinned window end. Validate the clock and bounds as `^[1-9][0-9]{0,15}$` (a leading zero is octal in bash arithmetic and falls through to PASS).
- **Judge one JSON document** (`jq -s`, exactly one array), cap the reply (`--max-filesize` plus `--max-time`), and never echo the body.
- Reference implementation and its mutation-proven suite: `scripts/followthroughs/git-data-rehearsal-evidence.test.sh` (the retired `orphan-sweeps-relook-10972` pair, deleted by the #6590 PR-B prune, was the prior reference — see git history for its curl-shim clock-injection pattern).

## Sharp edges for mutation-grading harnesses (2026-11-16, #12698)

A grading harness that defaults an expected value to a sentinel (`*) echo 9`,
`-ge` slack floors) fabricates credit instead of flagging defects: any real
exit code differs from the sentinel, so a forgotten or typo'd row id counts as
"caught"/"red" toward a pass.

- **One write site per expectation.** Record `want` where the row is declared
  (e.g. `WANT[$name]=$want` inside `row()`) — never a second hand-maintained
  lookup table the row can drift from.
- **Fail loud on unregistered keys.** Consumers of the table check
  `[ -z "${WANT[$r]+x}" ]` and fail, so a typo'd row id is a suite red, not a
  free credit.
- **Pin new guards both ways.** A fail-closed probe guard whose deletion
  leaves the suite green is untested: add a fixture whose malformed input
  yields a different verdict class without the guard, plus a mutant that
  deletes the guard.
- **`-eq` counters, never `-ge` floors.** Assertion floors, mutant counts, and
  harness-row counts pinned at the actual number force a deliberate bump on
  every row addition; a slack floor silently re-drifts.
- **Grade the grader (#13579).** Helper self-tests and an exact count do not
  prove `mutate()` can report a failure: in a subshell, run one mutant killed
  for the wrong reason and one survivor, and require each exact `[FAIL] ...`
  line. Output-filter mutants print the minimal string each clause must catch
  and sit on the length threshold (counted in bytes). Measured: this catches a
  `[ -n "$got" ]`, `[ -z "$got" ] || ...` or `[[ "$3" == *"$got"* ]]` grader and a
  narrowed `^::` regex; a grader matching only the first word of the expected
  reason still passes, so keep the comparison exact. Reference:
  `scripts/followthroughs/r2-soleur-token-expiry-13505.test.sh`.

Reference: `scripts/followthroughs/main-health-monitor-mutations-12626.test.sh`;
learning `knowledge-base/project/learnings/workflow-issues/generated-tsv-conflicts-resolve-semantically-20261116.md`.

## Relayed records (owner-knowledge acts, 2026-11-02)

A marker probe whose act only the owner can complete (a knowledge claim, a risk acceptance) cannot tell an agent's post from the owner's:
both come from the owner's login and `scripts/lib/trusted-verdict.sh` checks permission only. So the agent never writes the owner's DONE
marker; it posts a sibling `<marker>-RELAYED:` record, in one unfenced comment, after the owner's one in-session reply
(`technical-ruling-delegation.md`, section 9):

```text
<MARKER>-RELAYED: <UTC time ending in Z>
relayed-by: agent
owner-words: «the owner's sentence, verbatim»
owner-reply-at: <UTC time ending in Z>
run=<id>
```

The parser is `scripts/lib/relayed-verdict.sh` (`relayed_verdict_state <marker> <text> <verifier> <now_epoch>`), fed the text from
`trusted_verdict_bodies`; its header is the one description of the format. In short: the lines after the marker are read up to the next
marker line or 8 non-blank lines; each label may occur once (a repeat makes the block malformed, never last-wins); the quote is in
`« »` or straight double quotes and not empty; `owner-reply-at` is a real time, not later than the post and not in the future; the marker is
case-sensitive; the first well-formed block wins. `run=` is required only when the probe passes a verifier, a function the probe keeps (the
artifact check is the probe's, not the lib's): it is called with the id and the reply epoch, and returns 0 qualifies, 1 refused, 2 read failed.
A failed or empty read is CANNOT ESTABLISH (exit 3), never a malformed record and never an ask. A probe that accepts a relayed record
names a malformed one in the ask that waits for it (as for a malformed DONE line), lets the trusted-verdict lib drop a fenced or
HTML-commented one, and says in its output that the act was recorded by relay. The probe checks shape and artifact, never the truth of the
owner's words. It cannot tell who typed a DONE line either, so "an agent-posted DONE line does not count" rests on agents never writing
one; the asks say so.

Worked example: `scripts/followthroughs/inngest-a5-a6-owner-ask-10136.sh` and its suite. Its verifier reads the run with `gh run view` and
accepts a completed, successful `workflow_dispatch` run of the Inngest Key Rotate workflow on `main`, titled as a rotate or converge of
the signing key (`keys` signing or both), that finished no later than `owner-reply-at`.

## Retiring a probe

- **Deleting a probe script leaves live GitHub state behind.** The sweeper re-scans CLOSED `follow-through` issues for 14 days, so a closed *promotion* tracker (not just the tracker the probe is named for) whose directive names the deleted script logs a `missing in repo HEAD` ERROR on every daily sweep until the window lapses. Before merging a deletion, `gh issue list --state closed --label follow-through -L 200 --search "closed:>=<14 days ago>" --json number,body` and `grep` the directive for the script name; after merge, remove the `follow-through` label from any hit (reversible, closed body untouched). Found on G1 PR-4a, where the plan checked the named tracker (#2640) and missed its promotion tracker (#9888).

## Operator reference

- **Workflow**: `.github/workflows/scheduled-followthrough-sweeper.yml`
- **Driver script**: `scripts/sweep-followthroughs.sh`
- **Manual run**: `gh workflow run scheduled-followthrough-sweeper.yml`
- **Dry run**: `gh workflow run scheduled-followthrough-sweeper.yml -f dry_run=true`
- **First user**: #3859 (Sentry cron monitor check-in receipts after #3849 rotation)

## The positive control must be impossible for the OLD artifact (#7220, 2026-08-04)

A soak probe proves a NEW thing is live. Its liveness control must therefore be a signal the
**pre-change** artifact cannot produce. A signal both versions emit cannot discriminate
"deployed and healthy" from "never deployed" — and on a delivery channel, "never deployed" is
usually the failure being verified.

Measured: #7220's first probe counted the handler's `starting:`/`writing:`/`wrote:`/`complete:`
journald rows. The pre-fix handler emits all four. Run against production it returned **PASS on
40 such rows while the host was dying at `daemon-reload`** — and `sweep-followthroughs.sh` closes
the issue on exit 0, so it would have closed the incident while the incident was happening.

Valid controls are things the old version structurally cannot emit: a marker string introduced by
the change, or a KEY the new writer adds unconditionally (so its ABSENCE proves the old artifact
even on a healthy run).

**And when the probe cannot resolve the ambiguity, exit TRANSIENT.** `PASS` is an auto-close;
spending it on "I could not tell" converts an unverified channel into a closed issue. Ask of every
PASS branch: *what would this report if the change were never deployed?*

- **Fixture keys must be the API's wire fields, not the convenient CLI's.** `gh api repos/…/actions/runs` returns `id`; `databaseId` only exists in `gh run list --json` (GraphQL). A fixture keyed on the wrong field makes suite and probe agree with each other and disagree with the wire — a null projection collapses the TSV into permanent CANNOT-ESTABLISH or false NOT-YET. Verify once against the real endpoint (`gh api <path> --jq '.[0] | keys'`) before keying fixtures. And `jq`'s `//` swallows `false` — when absent/null/false carry different verdicts, write `== null`, never `// []`. **Why:** #11994 fix-round — see `knowledge-base/project/learnings/2026-11-03-fixture-fields-must-match-the-wire-shape-and-jq-coalesce-swallows-false.md`.
