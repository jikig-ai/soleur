---
title: Production-mutating authorization is satisfiable by a verified Standing Delegation plus a CTO Production Envelope
status: adopting
date: 2026-10-15
supersedes: none
issue: 10333
related: [10333, 9757, 10348, 10361, 12441, 12846, 13859]
related_adrs: [ADR-084, ADR-083, ADR-277, ADR-159, ADR-178, ADR-249, ADR-260, ADR-264, ADR-285]
tags: [authorization, delegation, cto, production, non-technical-operator]
brand_survival_threshold: single-user incident
---

# ADR-289: Production-mutating authorization is satisfiable by a verified Standing Delegation plus a CTO Production Envelope

## Status

**Adopting.** The mechanism ships in PR #10348. The status moves to `accepted` after the first real delegated act has run end to end
under it (the epic #9757); that flip is mechanical and is not a deferral. The ordinal was verified free against `origin/main` and
every `origin/*` branch ref (highest ADR-287) and is re-verified at ship. This ADR extends ADR-084 and does not supersede it.

What this mechanism is, in one sentence: a recorded, revocable, expiring operator consent plus a drift guard that keeps the
executed command identical to a committed, allowlisted line. It is NOT separation of duties. The same `gh` identity posts the
record and the CTO agent authors, commits and runs the envelope, so a misbehaving agent is not stopped by it; a cooperating one is
kept inside what the operator agreed to and leaves an attributable trail. Independence from the agent's identity arrives with the
receipt hook tracked in #10361.

## Context

Hard rule `hr-menu-option-ack-not-prod-write-auth` made destructive writes against shared production, and ADR-084's closed
operator-only list made the production-mutating category, a per-command go-ahead from the operator. Soleur's users are not
technical: they cannot judge a command, so the per-command question either stalls the epic or gets answered by reflex, which is
the failure the rule exists to prevent. A resume brief's own `HOLDS` list had the same defect; it was treated as the operator's
even when each hold was a checkable fact.

On 2026-10-15 the founder ruled (quoted exactly in the compound learning): the CTO should own the decision and proceed
autonomously to complete the arc or epic, and the workflow and skills should be improved to that effect because users are not
technical. The design question was how to satisfy that without removing the one control that guards single-user incidents: one
unauthorized merge or workflow dispatch on a user's repository ends trust in "the CTO owns it".

### What the amended rule gives up

Be exact about the loss. Commit `fa06eef79a` (#2883, 2026-04-24) wrote that "the load-bearing safety net is the per-command
confirmation (user reads the exact command before approving)", and
`knowledge-base/project/learnings/2026-04-19-menu-option-ack-not-authorization-for-prod-writes.md` (#2618) records the incident
behind it: an agent read a menu "A" as authorization for an unattended production infrastructure change (the `-auto-approve` form). Inside a recorded delegation, for merge,
dispatch and revert only, this ADR removes the operator's per-command read of the exact command. The words merge, dispatch and
revert name intents; the closed command set is merge, ready, dispatch of a named workflow file and PR creation (`gh pr create
--fill`, scoped by a Scope item that names the act), and never a hook-gated form. It also makes the epic-start
confirmation a deliberate, single menu-style acknowledgement that DOES extend to commands the operator never saw. The rule's
sentence "Menu acks and prior approvals never cover new commands" is therefore paired with an explicit second path: a Standing
Delegation that `plugins/soleur/scripts/delegation-verify.sh` reports valid (exit 0; any other result is no authority). The trade
is accepted because the question is plain-language, names act classes, is recorded verbatim and is revocable, and because the
allowlist below bounds what a "Yes" can mean.

The widening is larger than "merge, ready and a named file". Dispatching a named workflow file can run a CI production apply
that has no environment reviewer. The example is `apply-web-platform-infra.yml` with `apply_target=registry-host-replace`, the
exact act in the live #9757 scope. The verifier binds the file name and the `-f` inputs, not what the workflow does. Inputs named
`confirm` or `rollback_ack*` are the typo-guards of the destructive host create/replace and credential-rotation targets, so the
verifier rejects any `gh workflow run` that passes one, with the `non-delegable-command` verdict; those targets stay
operator-only. The rest of a delegated dispatch is a production change that no human reads command by command. This was
reviewed by the CTO agent on 2026-10-18 on founder instruction (users are not asked; the CTO reviews when no human does). The
ack row for the rule records the same facts.

### Precedents

- **Not every production-mutating act was per-command before this ADR.** ADR-260 section 2 (Accepted, 2026-09-28) lets a scheduled
  watchdog POST a restart on the prd project "without a per-occurrence human ack", an "express, bounded deviation from
  `hr-menu-option-ack-not-prod-write-auth`" justified by a recorded delegation, a trigger predicate and a circuit breaker. Ship also
  arms auto-merge of an ordinary PR without a per-merge ack (`wg-after-marking-a-pr-ready-run-gh-pr-merge`). ADR-289 follows the
  ADR-260 shape (the ADR records the delegation, the bounds fail closed) for a different class of act.
- **Why merge and dispatch differ from the operator-script class.** ADR-249 rejects prompt, nonce and hookify-style acknowledgements
  and makes a production write by an operator script "a person-at-a-terminal step on purpose"; ADR-264 builds a harness-approved,
  one-time, command-bound receipt for the same class and records the residual "an agent that reads the hook can mint its own
  receipt". Those scripts take arbitrary shell and hold credentials. A merge or dispatch under this ADR is one of four fixed command
  shapes (`gh pr merge`, `gh pr ready`, `gh workflow run <file>`, `gh pr create`) that run through GitHub's own gates (required
  checks, merge queue, rulesets) and are revertible by a revert PR. That bounds the act; it does not make a dispatched workflow
  safe, because the allowlist binds the workflow file name and inputs, not what the workflow does (see residuals).
- **Receipts.** The execution receipt below is the ADR-264 idea at much lower strength: the CTO writes it, so it carries the same
  residual ADR-264 states. #10361 is the stronger follow-up (a receipt the agent cannot write).
- **Identity.** ADR-285 shows a GitHub App (soleur-infra) authoring CI-side writes. It cannot serve here: a local session has no
  App installation token, and the delegation must be provably the operator's own words posted from their machine. Option G is
  revisited under the flip conditions.
- **Hook-to-plugin anchoring.** ADR-178 is the precedent for a repo-local hook reaching into `plugins/soleur/`. This ADR removes
  the only hook that would have done so (ruling R2), so no new hook-to-plugin dependency is added.
- **Prior art on standing grants.** ADR-159 rejected a standing root-restart grant ("a grant is pure surface"). The rule has been
  loosened three times, each argued from operational friction: #2883 (2026-04-24), ADR-260 (2026-09-28) and this ADR (2026-10-15).
  A future reviewer should weigh that trend; it is the reason the ack row for this rule asks for human review.

## Considered Options

- **Option A: keep the per-command operator go-ahead only.** Pros: zero new surface. Cons: a non-technical operator cannot judge a
  command, so every epic stalls on a question they cannot answer. Rejected.
- **Option B: a pinned local copy of the delegation.** Pros: no network. Cons: a copy cannot see revocation, expiry or an edit.
  Rejected (CTO ruling T1).
- **Option C: trust an act-class label written by the CTO.** Pros: simple. Cons: the same agent would attest its own authority.
  Rejected (T3). The executed command must be a byte-identical full line of a committed envelope, that line must match the closed
  command allowlist (V1), and the cited Scope item's text must name that command's target (V2).
- **Option D: a dedicated `epic-driver` or `production-change` skill now.** Pros: one named runner. Cons: the epic-driver is
  covered by the CTO agent's "Own the epic" interface; the production-change runner has no consumer until the first delegated act
  has run. Epic-driver rejected, production-change deferred to a follow-up issue (T8).
- **Option E: a PreToolUse hook that enforces byte-identical execution.** Pros: execution becomes the authorization point. Cons:
  `prod-write-defer-gate.sh` and `guardrails.sh` are ruled unchanged, and a new hook adds a surface this slice cannot test.
  Rejected for now; it is #10361.
- **Option F: a `delegated-exec.sh` wrapper that verifies and runs in one step.** Pros: verification and execution cannot be
  separated. Cons: it hides the inner command from the unchanged text-matching guards and is itself an execution surface.
  Rejected (CTO ruling C1).
- **Option G: a GitHub App identity or web-UI posting for the delegation comment.** Pros: author differs from the agent's identity.
  Cons: a local session has no App installation token (ADR-285's App serves CI-side writes only), and web-UI posting conflicts with
  the non-technical-user constraint. Rejected (CTO ruling C2); revisited under the flip conditions.
- **Option H (chosen): recorded operator consent plus a drift guard.** A recorded Standing Delegation plus a CTO-authored
  Production Envelope, checked by one shared verifier. The earlier "two independent keys" framing is withdrawn: both artifacts are
  produced by the same agent identity, so they are not independent factors (see Status).

## Decision

**Option H.** Production-mutating stays on the operator-only list as a CATEGORY. It becomes satisfiable by a recorded delegation and
an envelope checked together:

1. **The Standing Delegation.** An issue comment on the epic: line 1 exactly `<!-- soleur-delegation v1 -->`, authored by a real
   user (not a bot, and not posted through a GitHub App) who is the repository owner or holds `admin` permission, with a verbatim
   operator quote of at least 40 bytes, a `Confirmation:` line that starts with `Yes`, numbered Scope items, the fixed
   Excluded paragraph, and an expiry no later than 30 days after creation. The epic closing also ends it. Revocation is deleting or
   editing the comment. The operator gives it once, in plain language, at epic start; the calling skill writes the record through
   `delegation-verify.sh render` and reads it straight back through `verify`.
2. **The Production Envelope.** A committed `## Production Envelope` section authored by the CTO: delegation URL, `Epic: #N`, Scope
   item number, the exact command(s) in a fenced block, blast radius, machine-checkable `Gate:` preconditions, verification
   commands, abort, a named rollback (at least three words, never "none" or "irreversible") and stop conditions. The executed
   command is a byte-identical full line of that block.

### Verifier decisions (V1 to V5)

These close the gaps the review found between what the earlier text said and what the code enforced.

- **V1 allowlist.** Every line of every `Command:` block, and every `--command` value, must match exactly one of
  `gh pr merge <N> [--squash|--merge|--rebase] [--auto]`, `gh pr ready <N>`, `gh workflow run <file>.yml|.yaml [-f k=v]...`,
  `gh pr create --fill [--head <branch>] [--base <branch>]`. Any character outside `[A-Za-z0-9 ._=:/@+,-]` rejects the line
  (`command-not-delegable`). The earlier denylist stays as a second layer, widened, but it is no longer the gate: a denylist over text
  a shell later re-interprets is bypassed by quoting.
- **V2 scope binding.** The cited Scope item's text must name the command's target as a whole token (the PR number and the word
  merge or ready; the workflow file name; the word revert), else `scope-mismatch`. Before this, only the item's number
  was checked.
- **V3 epic binding.** The envelope carries `Epic: #N`, which must equal the issue number of the delegation comment
  (`envelope-incomplete`, `epic-mismatch`). Any valid delegation on any open epic can no longer authorize any envelope.
- **V4 envelope read from git.** The envelope path must be relative, free of `..` and glob characters, and inside the current
  repository; its bytes are read with `GIT_LITERAL_PATHSPECS=1 git show HEAD:<path>`, never from the working tree, and the tree
  mode must be a regular file. A symlink, a glob-named untracked file or a file in another repository no longer verifies. On
  success the verifier prints `verified-envelope-sha256`.
- **V5 audit needs a time.** `--audit` requires `--at <ISO8601 UTC>` and enforces `created_at <= at <= expiry`, skipping only
  `epic-closed`. A bare `--audit` that skipped expiry as well is gone; plain `verify` enforces expiry and epic-open against now.

### What stays non-delegable

User-data loss or sole-copy destruction, money, legal exposure, brand, scope, force-push to main, bypassing required checks or
rulesets, editing the delegation, credential rotation that can lock users out, anything on third-party or tenant systems, and any
act whose rollback is not named. Under V1 most of this is not reachable at all: only four command shapes verify. Acts that
`prod-write-defer-gate.sh` recognises still defer to the harness approval prompt; a delegation does not bypass it. The Excluded
paragraph is a fixed template sentence, compared after whitespace normalisation; the earlier ten-keyword check is removed because
it only caught a malformed record, which a same-identity agent can always write well formed.

### The verifier is the single chokepoint, and its trust base

`plugins/soleur/scripts/delegation-verify.sh` holds every validity conjunct. The Technical-Ruling Gate
(`technical-ruling-gate.sh`, delegation arm), the hold evaluator (`hold-gate-eval.sh`) and the CTO's own pre-execution call all call
it; none re-implements a check. Exit 0 is valid, 1 is invalid, 2 is unverifiable and always blocks its caller. There is no seam in
the script: no flag or variable makes it answer `valid`. The trust base is outside the script: `PATH` (`gh`, `jq`, `git`, `date`),
the `gh` authentication, and the working tree the script itself is read from. A PR that edits the verifier is judged by its own edit;
CI's mutation suite is the only backstop, and the flip conditions below name pinning to `origin/main`. The format lives in one
reference, `plugins/soleur/skills/brainstorm-techniques/references/standing-delegation.md`, and a test instantiates its templates
and requires the verifier to accept them.

### Mechanical holds

A resume brief's holds become `Gate:` predicates that `hold-gate-eval.sh` evaluates at the ship draft exit and a second time at the
start of Phase 6.45, before the plan and spec are archived (the last point at which they are readable); any hold it cannot evaluate
STANDS. The grammar is `Gate: pr-merged <N>` and `Gate: no-inflight-run <workflow-file>` only. **`command` and `run-green` are
deferred. The first real consumer re-adds them, and only by CTO ruling.** (Ruling R1; an unknown kind makes the evaluator exit 2 and
the hold stands.) With no `Delegation:` line in the plan, the evaluator exits 3 before any other check and the legacy prose path is
unchanged. `soleur:go` routes an epic's production holds to the CTO outside the eval-gated routing block; the trigger, its hold-list
sources and its negative cases are defined in `go.md` Step 1.5, which is the authority (see the 2026-10-22 addendum below); a
message that merely says "ask the operator" is an ordinary message.

> **Superseded in part, see Addendum 2026-11-05 (PR #12187, ADR-319) at the end of this ADR.**

### What the ship gate checks (execution receipts)

The Technical-Ruling Gate does not and cannot prove what ran. After each delegated act the CTO itself (`cto.md` step 6) posts the
receipt and records the row `Authorized by delegation <url>, envelope <path>, ran <ISO UTC>` (class `operator
(production-mutating)`) in `decision-challenges.md`; it replaces the plan-time row for that act. Receipt enforcement fires ONLY for
rows carrying `ran`: the gate cannot know that an act happened that no row names, so a row without `ran` gets the plain strict
`verify` and no receipt check. For a row carrying `ran` the gate checks that the delegation was in force at that time
(`verify --audit --at <ran>`) and that the epic holds a **receipt**: a comment starting
`<!-- soleur-delegated-act v1 delegation=<url> envelope=<path> sha256=<verified-envelope-sha256> result=ok|rolled-back run=<url|none> -->`
followed by a plain sentence. The exact rules, which are the gate's contract:

- every field matches exactly: the delegation URL and the envelope string equal the row's, `sha256` equals the verifier's
  `verified-envelope-sha256`, and `result` is `ok` or `rolled-back`;
- the receipt was created inside the delegation's life (not before the delegation, not after the end of its expiry day), is not in
  the future, and was created after the `ran` instant it vouches for;
- it was never edited (`updated_at` equals `created_at`) and was posted by a person (`user.type` is `User`), not a bot or App;
- its `author_association` is OWNER, MEMBER or COLLABORATOR; a missing association is a mismatch;
- each receipt satisfies at most one row, so three rows cannot share one receipt;
- a `ran` time in the future is `delegation-invalid`.

A missing, mismatched or unreadable receipt exits 2 (`receipt-missing`, `receipt-mismatch`, `receipt-unreadable`). So the gate
establishes that a receipt exists, is attributable to a repository participant, sits in the right window and matches the envelope;
it does not establish that the recorded command is the command that ran, because the CTO writes the receipt. The calling skill also
states each delegated act in-session and lists delegated acts in the run summary, so the operator can see them.

### CTO interfaces

`cto.md` gains a Rule interface and an Own-the-epic interface behind a prompt-keyed selector with its frontmatter description
unchanged, so no agent mirror regenerates.

### Rulings recorded in this round

Ruled by CTO agent, 2026-10-15:

- **R1.** Defer `Gate: command` and `Gate: run-green` (code, tests and grammar removed). The evaluator then runs no repository
  script, which restores AP-024 for it. Flip: the first real consumer re-adds them, by CTO ruling only.
- **R2.** Remove the delegation arm from `pre-ask-technical-fork-gate.sh`; the hook and its suite are restored to their
  `origin/main` versions, and the hook-side GitHub edge leaves the C4 model. The arm denied only a question `cto.md` already forbids
  asking, and the deny text read as a grant of execution. Flip: re-add the arm only after an observed instance of an agent asking
  a question a live delegation covers.
- **R3.** Enforce execution receipts in the gate as described above. #10361 is the stronger follow-up.
- **R4.** Keep `pr-overlap-preflight.sh` in this PR, hardened, as the separate section below.

### Accepted residuals

Each is a statement of what this design does not prevent.

- **Shared gh identity.** The delegation is posted through the same `gh` identity as the agent. The `Confirmation:` line, the
  40-byte quote, the 30-day cap and edit-as-revocation are tamper-evidence and an audit trail, NOT prevention: a same-identity
  agent can still render and post a record, delete and re-create a comment (which resets the "never edited" check), or author the
  envelope. The verifier cannot tell who typed a comment, only which account posted it.
- **The envelope is not pinned to `origin/main`.** V4 reads the committed HEAD blob, but HEAD may be an unpushed local commit that
  no one reviewed, and the CTO authors it. Flip: require the envelope blob to equal `origin/main` once one delegated act has run (so
  an envelope needs a merged PR first), or when #10361 lands, whichever comes first.
- **Verifier trust base.** `PATH`, the `gh` authentication and the working-tree copy of the scripts (verifier, gate and hold
  evaluator, all read from the branch under review) are trusted (see above). Flip: refuse at ship when a PR that touches one of
  these scripts also carries a delegation row, or run them from `origin/main`.
- **The receipt is authored by the CTO.** It is evidence of a claim, not proof of execution.
- **`ran` is self-asserted, now bound to a receipt window.** The act time in a row is written by the same agent that did the act. It
  is no longer free: the delegation must have been in force at that time, the receipt must exist inside the delegation's life and
  not in the future, and a receipt cannot be reused across rows. A row that omits `ran` skips the receipt check altogether.
- **A hold discharges when its condition is true, whoever the hold is reserved to.** The evaluator checks facts (`pr-merged`,
  `no-inflight-run`); it cannot read that a hold was worded as the operator's decision. The mitigation is the `Operator-reserved:`
  grammar: a hold whose words begin with it always stands, and the evaluator exits 2 and does not probe its gates. The old
  allowance, that the CTO could clear a hold on the operator's spoken say-so, is not a delegable path: `operator-holds.md` section 1
  still says an `Operator-reserved:` hold is cleared only by the operator saying so, after which the CTO removes or rewrites the line.
  That removal is an agent edit on a conversational claim, so it is covered by the same shared-identity residual as the record
  itself. A hold not marked so, an unusual spelling of the prefix, and a gate that does not mention the hold's target remain the
  CTO's authoring and review's check.
- **The second look precedes the archive commit, not the arming.** The pre-arming check (hold re-evaluation, overlap preflight,
  vehicle lookup) runs at the start of Phase 6.45, because afterwards the plan and the decision challenges are archived and no
  longer readable at their live paths. "Immediately before arming" is therefore not literally true: the archive commit, the CI wait
  and the queue lie between. `no-inflight-run` is true only at an instant, so a run that starts and ends inside that gap is not seen.
  Closing it needs the archived paths. Envelopes must not live in the directories ship archives (`knowledge-base/project/specs`,
  `plans`, `brainstorms`): an archived envelope path no longer exists at HEAD, and its whole-file fingerprint moves with every edit
  of that file. A vehicle row written at Phase 6.45 reaches the PR body through the normal body update.
- **Text in the envelope other than the `Command:` block is vetted by a denylist, not an allowlist.** `Verification:`, `Abort:`,
  `Stop conditions:` and `Rollback:` are checked against the denylist (Rollback also against the command grammar for its backticked
  spans), because the CTO runs them. Plain prose in those parts is read by the CTO and is not parsed. Known limits: a denylist is dodged by a wrapper or prefix word
  (`timeout 5 kubectl ...`); comment markers inside a code fence can hide a line from the check; hidden-text constructs other than
  HTML comments are counted as live scope; scope negation is a word list, so phrasings such as "unless" or "avoid" are not seen;
  a Rollback span is not bound to the cited Scope item; and two PR numbers in one Scope item both count as covered.
- **A same-identity author can always forge a record** (the first residual). The review panel's verification pass found no P1: every
  finding that remains either fails closed or is listed here.
- **`updated_at` and reactions.** The verifier treats any `updated_at` different from `created_at` as edited (the strict reading;
  it fails closed). Whether a reaction moves `updated_at` was not probed with a write. As an observation only, not proof for this
  repository: a read-only look at `cli/cli` found 8 of 8 reacted comments with `updated_at` equal to `created_at`. If a reaction
  does move it here, a legitimate record is read as `edited` and the epic stalls with a plain re-record message.
- **A dispatched workflow is trusted by name.** The allowlist binds the workflow file and its inputs; what the workflow does is
  bounded by the envelope's blast radius and rollback and by the Excluded list, not by the verifier.
- **Revocation stops the next act.** Deleting the comment makes the next `verify` fail; it does not recall an auto-merge already
  armed or a run already dispatched. This ADR does not rely on the stop path to disarm them.
- **A gate may encode a hold unfaithfully.** The operator's wording stays beside the `Gate:` lines so a weakened gate is visible in
  review; whether a gate faithfully encodes a hold remains the CTO's authoring and review's check.

### What would flip the identity ruling

An App identity usable for local-session comment writes, one observed self-authorization, or a hook-written receipt of the
operator's answer to the confirmation question that the comment must cite (#10361, the cheapest strict route).

## Consequences

**Easier.** A non-technical operator is asked once, in plain language, and never a technical question; the CTO completes the epic
inside a recorded envelope. Revoking, expiring, closing the epic or editing the comment stops the autonomy with no code change.
Every state the machinery cannot evaluate leaves the old behaviour (hold stands, gate fails). A session with no recorded delegation
behaves exactly as before, including a plan whose `## Operator Holds` section is free prose.

**Harder.** One more authorization path to keep honest: three callers depend on the verifier, so a change to it is a change to all
three and needs the full mutation suite. The unedited check is strict and may stall an epic on a benign `updated_at` movement.
The live canonical delegation on #9757 predates `Confirmation:` and verifies `invalid`; it is re-recorded at first use, an
operator-confirmed act outside this PR.

**Amends.** ADR-084's closed operator-only list: its production-mutating category is now satisfiable by delegation plus envelope. An
`Amended by ADR-289` pointer is appended to ADR-084. `hr-technical-fork-is-not-an-operator-question` is left byte-unchanged
because it says "category". The `hr-menu-option-ack-not-prod-write-auth` body gained the second path (a delegation the verifier
reports valid) in place of a prose description of one, with its manifest hash regenerated and an append-only ack row that asks for
human review by @deruelle and records the dispatch widening.

**Verified by.** `plugins/soleur/scripts/delegation-verify.test.sh` pins the typo-guard rejection: the dispatch
`apply-web-platform-infra.yml -f apply_target=registry-host-replace` still verifies as valid inside a Scope item that names the
file, the same line plus `-f confirm=...` or `-f rollback_ack_luks_writes=...` (and the `-F`, `--field`, `--raw-field`, glued and
`=` spellings) is refused with `non-delegable-command`, and mutants that delete or narrow the pattern are killed.

**Follow-ups tracked as issues.** The `soleur:production-change` skill (envelope pre-flight, merge, watch, verify, rollback),
a delegated-act digest for the operator digest, and the receipt hook (#10361).

## Cost Impacts

None. The verifier makes read-only `gh api` calls; no new vendor, subscription or recurring cost. Each call is bounded by `timeout`
or `gtimeout` where one exists; a host with neither is reported `unverifiable reason=tool-missing` rather than run uncapped, so no
cap is promised beyond that.

## NFR Impacts

None against a tracked NFR. The change adds no runtime service; it touches plugin scripts and documentation.

## Principle Alignment

- AP-004 (Agent-native parity): Aligned. An agent can complete an epic a human could, under a recorded human decision.
- AP-007 (Exhaust automation before manual steps): Aligned. Operator steps shrink to one confirmation per epic.
- AP-011 (ADRs for architecture decisions): Aligned. This is the record.
- AP-020 (Untrusted input at the agent boundary): Aligned by removal. The delegation arm of the ask hook is REMOVED (ruling R2), so
  nothing in this change lets the model-controlled tool-call envelope produce a grant. Flip: re-add the arm only after an observed
  instance of an agent asking a question a live delegation covers.
- AP-024 (A verification surface does not actuate): Aligned. The verifier reads and reports. The hold evaluator now runs no
  repository script, because `Gate: command` and `Gate: run-green` are deferred (ruling R1); its only write is a `git fetch` of the
  default branch (local ref state) for `pr-merged`. Flip: the first real consumer re-adds them, by CTO ruling only.

## Separable section: PR overlap preflight

`plugins/soleur/skills/ship/scripts/pr-overlap-preflight.sh` is not part of the authorization decision above and is recorded
separately (ruling R4: kept in this PR, in its own commit range, which the PR body names so it can be split if review load
requires). It is read-only. It stops a merge only for a duplicate or a CTO-designated vehicle, and only on the strength of an
open PR by an OWNER, MEMBER or COLLABORATOR; shared files alone, or any other author, are informational. It adds a second
advisory step in the merge path that fails open on an unreadable list (exit 2 continues with a visible notice), which is why
it carries its own deadline and disclosure and why nothing in the authorization path depends on it.

## Diagram

The C4 model shows the CTO component and one read-only edge to GitHub from the plugin side (verifier, hold evaluator, ship gate's
receipt read of the epic's comments, overlap preflight; authenticated per-user reads of the user's own repository). There is no hook-side edge: the delegation arm was removed
(R2). See `knowledge-base/engineering/architecture/diagrams/model.c4`.

## Addendum 2026-10-22 (#10783)

The hold-list source of the `soleur:go` trigger widened from the brief alone to any of: the brief, the body of an open epic (read
only when its `author_association` is OWNER, MEMBER or COLLABORATOR), or the `## Operator Holds` section of a plan the brief or
epic names. `go.md` Step 1.5 is the authority for the trigger. The trigger only routes; it never discharges a hold. Its author
check is weaker than the delegation's admin-author rule and grants no authority: every production act still needs a valid
recorded Standing Delegation, verified by `delegation-verify.sh`, or an in-session per-command go (the runbook's Production
Envelope for the Inngest TLS acts records which acts are envelope-delegable and which are in-session go only).

## Addendum 2026-10-29 (#9927)

The `soleur:go` trigger gained a classification-only form: a label plus open items (owner-side, blocked or waiting) that belongs
to an open epic the brief cites, found in the brief or in an owner-authored (OWNER, MEMBER or COLLABORATOR) epic body, routes to the CTO to be classified, not to
a delegation. `go.md` Step 1.5 stays the authority for the trigger and is not restated here. The route uses the existing Rule
interface (a prompt that never starts `Own the epic`) and discharges nothing: it records no delegation, calls no `render` and
leaves every hold standing. A list in which nothing is delegable (a No delegable act reply) raises no epic-start question and
files no `Standing-delegation` issue; when the message names a merge, ready, dispatch or revert, the ACTION is named in one plain sentence and nothing is asked. The author check is on the issue creator, not the last editor; this is inherited from the 2026-10-22 widening and is mitigated
by one snapshot that is never re-read, by passing the items as untrusted data, and by epic text only ever moving an item toward
the operator: epic text can only add operator-class items, through the set-aside, and a technical ruling never discharges a hold.
Rulings derived from epic text are passed on only as inert quoted data, never as an instruction. This widening supersedes the 2026-10-15 literal-token premise (that a missed trigger is safe), recorded in the
archived decision-challenges of the cto-standing-delegation-envelope feature (rows T5 then RF-5), because the 2026-10-19 miss
refuted it. An owner's own `Operator-reserved:` text is not CTO-ruled: it is set aside before the CTO is asked and stays
operator-class.

## Addendum 2026-11-03 (Ref #10205)

A read-only and preparatory class, Class R (`standing-delegation.md` section 9), needs no delegation. The CTO, or the
session itself, runs reads, prepares pull requests, files and triages issues and runs local tests before it lists any
hold, and reports each as an "I checked" line. It was added because a hold list that handed reads back to the founder
was the failure this ADR exists to remove for a non-technical operator.

What it changes, stated plainly:

- The Context line that a session with no recorded delegation "behaves exactly as before" is qualified for these acts:
  they need no confirmation question.
- The fixed Excluded sentence of section 5 ("anything on third-party or tenant systems") is byte-identical, but section 9
  reads a read-only look at the operator's own Sentry, Better Stack, Cloudflare and GitHub accounts as not an act on a
  third-party system for that list. The carve-out is read-only, limited to those named vendors, bars tenant data, and
  grants no authority over production.

What it does not change: it is not a delegation, adds no Gate kind and discharges no hold (the 2026-10-29 addendum's
"discharges nothing" is intact). Dispatching any workflow (including a `mode=plan` run), merging, arming, marking ready,
any production write and the owner's other hard limits stay exactly as section 9 states them. A read is evidence put in
front of the owner and never a precondition: an act whose go rests on a read stays a hold under the in-session
per-command owner go, and the read is re-run immediately before the act. The two relaxations the owner excluded (a
`mode=plan` dispatch as delegable, the CTO arming merges) are not added. `status: adopting` is unchanged.

No C4 change: the model draws no agent-read relationships to Sentry, Better Stack or Cloudflare today, and Class R adds
none. That omission is deliberate, not an oversight.

## Addendum 2026-11-04 (Ref #10205, #10479)

Cloudflare is a Class R vendor for four named reads (zone SSL mode, the config-settings ruleset entrypoint, legacy page
rules limited to SSL actions, and a bounded change-history count), run only through the GET-only wrapper
`plugins/soleur/scripts/cloudflare-readonly.sh` under a CTO-agent ruling of 2026-11-04 that the owner reviews on the
draft pull request (it is not an independent gate). The 2026-11-03 addendum named Cloudflare as a Class R account but no
reader existed; this fills that stated gap. The wrapper prints a status, a count or a field subset, never a rule
expression, description, actor or IP, and a 403 is recorded as `unverified` and never answered by widening a token.
Placement, the item 4 push-bar exemption and the closed set of four subcommands live in `standing-delegation.md`
section 9 and are pinned in `components.test.ts`; they are not restated. The item 4 exemption is an owner-visible
widening of the push bar by exactly two named files (the wrapper and its test), not a clarification of the glob.

Credentials exception, stated plainly: the `ssl-mode` and `config-entrypoint` subcommands read with
`CF_API_TOKEN_ZONE_SETTINGS` and `CF_API_TOKEN_RULESETS`, which are Terraform-scoped and write-capable because no
read-only equivalent exists. (Amendment 2026-11-05, Ref #10205: `pagerules-ssl` no longer shares `CF_API_TOKEN_RULESETS`, which returned 403 on page rules; it reads with the zone-scoped read-only `CF_API_TOKEN_PAGERULES_READ`, no fallback, so it is outside this exception.) That is the one exception to the read-only-token rule, accepted because the wrapper
hardcodes GET, fixes the host and URL templates, and starts curl, jq and date each with an empty environment. The
exception is a bridge, not a standing rule: it expires when read-only equivalents of those two tokens are minted (the credential mint tracked in #11857, which is the owner's act), and the wrapper's Cloudflare subcommands are then rebound to them. The audit read uses a separate read-only `CF_API_TOKEN_AUDIT`, which is documented under the Doppler dev config:
moving it into the provisioned config is part of the same owner credential act, and until it moves `change-history` is expected to record
`no-credential` or a refused source. `CF_API_TOKEN` is never used. Residual, not claimed fixed: BASH_ENV, exported
BASH_FUNC_* functions, SHELLOPTS and PS4, LD_PRELOAD and the shebang's PATH lookup are caller-environment channels that act in the wrapper's own bash; the caller is
the operator's `doppler run`. The stricter alternative (refuse until a read-only token is minted) is recorded as dissent in
the feature's decision challenges. The feature's brand-survival threshold is `single-user incident`; the CPO-agent sign-off that
threshold requires was given with conditions on 2026-11-04 (recorded in the plan), and the CLO checked read E and ruled it legal-ok. `status: adopting` is unchanged, and there is no C4 change: the
model still draws no agent-read edges to Cloudflare.

> **Superseded in part 2026-11-09 (Ref #12441):** "four named reads", "the GET-only wrapper" and "the closed set of four subcommands" above describe the wrapper as of 2026-11-04; the wrapper now has six subcommands and one separately pinned read-only POST site. See the Addendum 2026-11-09 (Ref #12441, #10479, #10205) below. This addendum is otherwise left as written.

## Addendum 2026-11-05 (PR #12187, ADR-319)

The "Mechanical holds" section above is superseded on two points; its body is unchanged.

1. **A third gate kind, `web-acceptance <key> <hash>`.** The grammar is now `pr-merged`, `no-inflight-run` and `web-acceptance`. The new kind is true only when the founder's recorded decision for exactly one committed legal text is `accepted` (the verify endpoint of ADR-319, read through `plugins/soleur/scripts/lib/bearer-fetch.sh`). `command` and `run-green` remain deferred.
2. **A no-delegation evaluation path for web-acceptance-only plans.** "With no `Delegation:` line the evaluator exits 3 before any other check" now has one exception: a plan whose every non-reserved hold carries at least one gate and only `web-acceptance` gates is evaluated without a delegation, because the gate is its own evidence. A web acceptance mixed with another kind of gate, or with a hold that has no gate, and no delegation is exit 2. A plan with no web acceptance on a non-reserved hold (reserved-only and gate-less plans included) still exits 3 before any other check. An `Operator-reserved:` hold stands in every case. The ship Phase 6.45 re-evaluation is therefore run for any plan whose `## Operator Holds` carries a hold with a `Gate:` or a `Delegation:` line, not only one with a `Delegation:` line. Exit 3 at that second look (a plan with no web acceptance on a non-reserved hold and no `Delegation:` line, such as a reserved-only or legacy prose plan) is **not** a stop: the hand check done at the draft exit stands and nothing evaluable changed; exit 1, exit 2 and a status that is not a result still stop the arming.

Binding between a hold and its gate (CTO ruling D1, 2026-11-05): the hold's own `Hold:` line must name the gate's key as a whole word, or the gate is unevaluable (exit 2), with or without a delegation; a `web-acceptance` gate is never evaluated in `--file` (envelope) mode. The check is lexical. **Accepted residual:** it proves the hold's words and the gate name the same key, not that the words faithfully describe what the accepted text covers, so an author can still attach an unrelated accepted text to a hold that names it; the guards against that are review of the plan and the `Operator-reserved:` marking for any spend, pricing or production decision. A recorded Yes grants no merge, deploy or spend authority. A text whose front matter `valid_until` day is past needs a revised text (the gate stands as a person's matter).

## Addendum 2026-11-09 (Ref #12443)

The always-standing reserved class splits in two. `Operator-reserved:` keeps its meaning — a closed founder-only list where the operator executes (console-only, credential entry, payment, 2FA/CAPTCHA, signing a record, closing a tracker, arming a pull request on an epic's behalf, the webhook-secret change, credential minting, and any hold that reserves a founder DECISION). The new `Operator-authorizes:` prefix covers an act the agent can run once authorized: outside the delegation grammar and the Excluded list, phrased "ask me before", "explicit go-ahead" or "operator approval". Both prefixes always stand once evaluation runs and then exit 2 from `hold-gate-eval.sh` (a reserved-only, gate-less plan exits 3 before evaluation — the stand is unchanged); their verdict lines differ (`Reserved for you:` vs `Say go and I run it:`). The authorizes lane adds no capability: it is the already-sanctioned per-command lane of the section-9 hard limits and `hr-menu-option-ack-not-prod-write-auth` — a typed in-session go naming the exact command, never a menu click or a bare go — and it never goes to the Undeferred Operator-Step Gate, which keeps the founder-physical class.

The Excluded sentence and the delegation denylist are unchanged and bound standing approvals only, not per-command authorization; an act the Excluded list bars from a delegation — but that is not on the never-authorizable set (money, scope, legal-risk, brand, force-push to main, bypassing required checks, editing the delegation, credential rotation that can lock users out, user-data loss) — can still be run by the agent after a typed go, because the go — not a standing record — is the authorization. Scope drafting tightens the other way: `{SCOPE_ITEMS}` enumerates the epic's full remaining grammar-compatible act chain, an act whose target token does not yet exist is listed in words, and the Scope is re-verified at each act boundary, so a gap fails closed as `scope-mismatch`/`no-scope-item` into the `Operator-authorizes:` path, never an errand.

No C4 impact and no new external actor or system: the same human, the same commands, the same two lanes; only the classification of the second lane is named. `status: adopting` is unchanged.

## Addendum 2026-11-09 (Ref #12441, #10479, #10205)

On the merge of the pull request that carries this addendum, the Class R Cloudflare reads widen from four GET-only reads to six: the wrapper `plugins/soleur/scripts/cloudflare-readonly.sh` gains two analytics subcommands that each send one POST of a fixed GraphQL query to `api.cloudflare.com`, under a CTO-agent ruling of 2026-11-09 on the mechanism and a CLO-agent ruling of 2026-11-09 that the POST read stays Class R, both of which the owner reviews on the draft pull request (it is not an independent gate). Class R is defined by effect (a read of the operator's own vendor account), not by HTTP verb; the POST is a read because the query text is compiled into the script, the only caller input is one bounded integer of hours back, and the token `CF_API_TOKEN_ANALYTICS_READ` is bound with no fallback (owner-supplied description: Analytics:Read on the zone soleur.ai only; not verified by this pull request; the compiled-in query is the structural fence), so the wrapper has no path that writes. Output is per-hour aggregate counts, timings and status-code counts; no IP, user agent, URL query string, referrer or per-visitor field is selected. Data protection: no personal data is selected, no new processor or transfer, no compliance-posture entry (CLO ruling of 2026-11-09); a query selecting any per-visitor dimension re-runs the GDPR gate first. This is not a delegation, adds no Gate kind and discharges no hold; a read stays evidence and never a precondition, and `gh api graphql` stays outside Class R because its query text is caller-supplied. `status: adopting` is unchanged and there is no C4 change. On the same merge, a GraphQL api-error may print its first error message when it passes a fixed in-full shape check (letters, digits, spaces and basic punctuation, at most 160 characters, no credential word, no live token, nothing shaped like an IP address); it is the one stated departure from the Boundary no-copy sentence and the one stated exception to the wrapper's value-free message rule.

Invariant change (CTO-agent ruling of 2026-11-09, no new ADR): the wrapper's request surface moves from one GET call site pinned by one closed argv vector to one GET site plus one separately pinned POST site (`cf_graphql`, its own closed vector `EXP_POST`, URL the script constant `$BASE/graphql`, the finished body on curl's stdin config as a `data-raw` line, never argv). The pins that enforce it live in `plugins/soleur/test/cloudflare-readonly.test.sh` (a call-site census of exactly two, a `cf_graphql` caller census of exactly two, full argv equality per vector, a stub that accepts `-X POST` only for the GraphQL URL, the masked request body compared with the compiled-in constant, an empty-environment child per site) and in `plugins/soleur/test/components.test.ts` (the section 9 text and the wrapper's token set must move together). The write-capable Terraform tokens accepted in the 2026-11-04 addendum "because the wrapper hardcodes GET" stay out of reach of the POST site: the analytics token is bound only by the two analytics arms and no other token is bindable to them (pinned: token-binding rows and mutations G2.A1 to G2.A5b, plus the `cf_graphql` caller census of two).

The CLO also ruled: the owner-review items on the draft PR are four (the widening from four GET reads to six reads two of which POST; the new read-only token `CF_API_TOKEN_ANALYTICS_READ`; Class R's definition moving from the HTTP verb to fixed, read-only, aggregate-only; and one bounded vendor-authored error line that can now reach the transcript, the only place wrapper output carries vendor free text, which the owner can reject by not merging, the alternative being a fixed message with no vendor text).

The CLO's conditions for a POST read to stay Class R: only the named analytics subcommands send a POST and every other method stays refused; the query text is compiled into the script and the only caller input is the validated hours integer; the body goes to curl on stdin config, never the command line; host exact `api.cloudflare.com`, fixed path; the token is bound with no fallback and a 401 or 403 is recorded `unverified`; output is aggregate only; the empty-environment, xtrace, drift-check and cloud-ack conditions are unchanged; any further field, filter or dataset needs a new CTO ruling and CLO re-review.

> **Superseded in part 2026-11-19 (Ref #12846):** "six" reads, "the only caller input is one bounded integer of hours back" and "output is aggregate only" above describe the wrapper as of 2026-11-09; the wrapper now has seven subcommands, `analytics-health-colo` takes a second bounded integer (the end offset), and its output also prints the validated zone id it read. See the Addendum 2026-11-19 (Ref #12846) below. This addendum is otherwise left as written.

## Addendum 2026-11-19 (Ref #12846)

On the merge of the pull request that carries this addendum, the Class R Cloudflare reads widen from six to seven: the wrapper `plugins/soleur/scripts/cloudflare-readonly.sh` gains a third analytics subcommand, `analytics-health-colo <hours> <end-offset-hours>`, which sends one POST of a fixed GraphQL query to `api.cloudflare.com` through the same POST chokepoint and the same bound token `CF_API_TOKEN_ANALYTICS_READ`, under a CTO-agent ruling of 2026-11-19 on the mechanism and a CLO-agent ruling of 2026-11-19 that the read stays Class R, both of which the owner reviews on the draft pull request (it is not an independent gate). The query reads `httpRequestsAdaptiveGroups` filtered to a datetime window, the host `app.soleur.ai` and the path `/health`, grouped by `datetimeHour` and `coloCode`, and selects the count and the average, p50 and p90 of `originResponseDurationMs`; every literal is compiled in, and the new host filter and `coloCode` dimension are the further filter and field that the 2026-11-09 conditions send to re-review. This amends the 2026-11-09 condition that the only caller input is one bounded integer of hours back: this subcommand alone takes a second, a whole number of hours from 0 to 527 by which the window end moves back from the current hour, with the two numbers together at most 743; both are digits only and range-checked before the credential is loaded and before anything is sent, and only stamps the wrapper computes from the clock enter the query. Data protection (CLO ruling of 2026-11-19): `coloCode` names the Cloudflare data center that served a request, an infrastructure dimension and not a visitor attribute; on this fixed host and path, with no IP, user agent, client country, client network, URL query string, referrer or per-visitor field selected, a per-hour, per-colo sampled count is not personal data under Art. 4(1) GDPR, in the wrapper's output or in evidence committed to this public repository, even where a count is small, so no minimum-count suppression is required; ePrivacy Art. 5(3) is not engaged; there is no new processor, no transfer and no compliance-posture entry. That determination covers the host `app.soleur.ai` and path `/health` only: a colo, country or network split on any other path or host re-runs the GDPR gate first and starts from a minimum-count suppression. The projection prints `coloCode` only when it is three capital letters, and it prints the zone id the read used (the validated 32-character hex value from the environment, a resource identifier and not a credential, never a value from the response) and no other value from the environment. This is not a delegation, adds no Gate kind and discharges no hold; a read stays evidence and never a precondition. `status: adopting` is unchanged and there is no C4 change. The CLO's 2026-11-09 conditions for a POST read to stay Class R otherwise stand unchanged, including that any further field, filter or dataset needs a new CTO ruling and CLO re-review.

> **Superseded in part 2026-12-12 (Ref #13859, #12867):** On the merge of the pull request that carries the 2026-12-12 addendum below, "seven" reads above describes the wrapper as of 2026-11-19; on that merge the wrapper widens to eight subcommands (five GET reads and three fixed read-only POST reads) and six bound token variables. See the Addendum 2026-12-12 (Ref #13859, #12867) below. This addendum is otherwise left as written.

## Addendum 2026-12-12 (Ref #13859, #12867)

On the merge of the pull request that carries this addendum, the Class R Cloudflare reads widen from seven to eight (five GET reads and three fixed read-only POST reads): the wrapper `plugins/soleur/scripts/cloudflare-readonly.sh` gains a fifth GET subcommand, `tunnel-connections`, which sends one GET to `api.cloudflare.com` (`/accounts/{account}/cfd_tunnel/{tunnel_id}/connections`) through the existing `cf_get` chokepoint, under a CTO-agent ruling of 2026-12-12 on the mechanism (rulings T1 to T6) and a CLO-agent ruling of 2026-12-12 that it stays Class R, both of which the owner reviews on the draft pull request (it is not an independent gate).

CTO rulings recorded on 2026-12-12 (T1 to T6):

- **T1 (dedicated read-only token, fail closed):** `tunnel-connections` binds exclusively to the new dedicated read-only `CF_API_TOKEN_TUNNEL_READ` (owner-supplied description: `Account: Cloudflare Tunnel Read` on the operator's account only; not verified by this pull request), with no fallback to `CF_API_TOKEN` or any other bound token, outside the 2026-11-04 write-capable exception. It fails closed with exit 10 (`unverified - no-credential (CF_API_TOKEN_TUNNEL_READ)`) until the owner completes the `Operator-reserved:` post-merge credential mint and provisioning in Doppler `soleur/prd_terraform` (matching the #10479 `CF_API_TOKEN_AUDIT` precedent). `CF_API_TOKEN_TUNNEL_READ` is added to the `#7797` xtrace refusal guard and the closed-environment allowlist (`case "$ENV_N"`).
- **T2 (tunnel identifier from environment):** `CF_TUNNEL_ID` is read from the environment inside `load_credential` (shared `account | tunnel)` arm alongside `CF_ACCOUNT_ID` checked against `ID_RE`) and validated against `UUID_RE` (lowercase UUID; exit 10 when absent, exit 64 when malformed), with `CF_API_TOKEN_TUNNEL_READ` and `CF_TUNNEL_ID` added on their own `case "$ENV_N"` allowlist branch. This keeps `tunnel-connections` a zero-argument GET subcommand with a single `cf_get` call and no query parameters.
- **T3 (two-line JSON projection and structural `origin_ip` omission):** `sub_tunnel_connections()` preserves the wrapper's two-line output contract (`cloudflare-readonly: tunnel-connections ok` plus one single-line compact JSON object carrying `subcommand`, `connector_count`, and deterministically sorted `connectors` entries with `client_id`, `colos`, `opened_at`, and `conn_count`). `guard_body` and `project` count only `.result[]` entries with non-empty `.conns`, require every connection in an active entry to carry the same lowercase UUID `conns[].client_id` (else exit 14 `bad-response (shape)`, honoring the #12867 F5 connector-identity ruling), sanitize `colo_name` through `JQ_DEFS` `tcolo` (`\A[A-Za-z]{3}[0-9]{0,2}\z`, otherwise `"invalid"`), project earliest `opened_at` via `min_by(tkey)` (`strings | select(test(rfc))`), and structurally omit `origin_ip` at the jq projection boundary (pinned with synthetic non-null `origin_ip` fixtures and `LEAK_NEEDLES` in `plugins/soleur/test/cloudflare-readonly.test.sh`).
- **T4 (`jump-flip-preflight.sh` `it_connector_census()`):** `scripts/jump-flip-preflight.sh` (`--act jb2-merge`) reads committed `tunnel-connector-holders.lock` and `variables.tf` (`tunnel_connector_holders` default) at `main`'s tip via `_main_load` and direct-execs `plugins/soleur/scripts/cloudflare-readonly.sh tunnel-connections` under `env -u`. It returns `ok` only when committed holders at `main`'s tip is `["web-2"]` (count 1) and live `connector_count == 1` with a valid UUID `client_id` (explicitly attributing host identity to F5 elimination), returns `bad` on zero or multiple live connectors, lock-vs-`variables.tf` drift, or an unexpected single holder, and fails closed as `unverified` on post-C-b multi-holder states (local preflight holds no `SENTRY_ACTIONS_RO_TOKEN` for `bastion-identity`) or on any missing, non-zero, or malformed wrapper output. `CF_API_TOKEN_TUNNEL_READ` and `CF_API_TOKEN` are added to its `#7797` xtrace refusal guard.
- **T5 (hermetic test and mutation budget):** `tunnel-connections` projection tests and targeted mutants are isolated in `grp_proj_tunnel` alongside narrow fast-group mutants (`source`, `xtrace`, `wire`, `token`, `refuse`, `proj_tunnel`) inside `plugins/soleur/test/cloudflare-readonly.test.sh` to stay within the 540,000 ms runtime ceiling (600,000 ms hard cap), keeping the §9 item 4 push-bar exemption at its exact two files.
- **T6 (governance and threshold):** `brand_survival_threshold` stays `single-user incident` (with plan-time CPO sign-off); `standing-delegation.md` section 9, `plugins/soleur/test/components.test.ts` (`SUBCOMMANDS`, `TOKVAR=`, `VENDOR_SENTENCE`), and this addendum move in lockstep.

Data protection and Class R classification (CLO ruling of 2026-12-12): `tunnel-connections` stays Class R under ADR-289 as a fixed, read-only GET against the operator's own Cloudflare account through `cf_get` with a dedicated read-only bound token and no caller-supplied host, path, query, or method. Zero personal data under Art. 4(1) GDPR is processed: `client_id` is a `cloudflared` daemon UUID, `colos` is a Cloudflare edge data-center code (`[A-Za-z]{3}[0-9]{0,2}`), `opened_at` is a daemon connection timestamp, and `conn_count` is an integer count. `origin_ip` is structurally omitted in `sub_tunnel_connections()` rather than relying on Cloudflare continuing to return `null`, and its non-emission is pinned by synthetic non-null `origin_ip` fixtures in `plugins/soleur/test/cloudflare-readonly.test.sh`. ePrivacy Art. 5(3) is not engaged, and no GDPR Art. 30 record update, DPA/Chapter V change, `docs/legal/*` edit, or `compliance-posture.md` entry is required. Any future change that selects `origin_ip` or any per-visitor or personal-data field re-runs the GDPR gate and CLO review first.

The CLO also ruled that the owner-review items on the draft pull request are four:

1. Widening Class R Cloudflare reads from seven subcommands (four GET, three fixed POST) to eight (five GET, three fixed POST) by adding `tunnel-connections` (`GET /accounts/{account}/cfd_tunnel/{tunnel_id}/connections`).
2. Binding a sixth read-only token variable, `CF_API_TOKEN_TUNNEL_READ` (`Account: Cloudflare Tunnel Read` on the operator's account only; owner-supplied description, not verified by this pull request; outside the 2026-11-04 write-capable exception; fail-closed `unverified` until the owner provisions it alongside `CF_TUNNEL_ID` in Doppler `soleur/prd_terraform`).
3. Preserving the wrapper's two-line JSON output contract (`connector_count` and `connectors` carrying `client_id`, `colos`, `opened_at`, `conn_count`) and structurally omitting `origin_ip` (departing from issue #13859's prose mention of `origin IP` and one line per connector to honor #12867 F5 and the Class R no-IP rule).
4. Wiring `scripts/jump-flip-preflight.sh` `it_connector_census()` to invoke `cloudflare-readonly.sh tunnel-connections` and return `ok` on single-connector F5 elimination against committed `tunnel_connector_holders = ["web-2"]` at `main`'s tip (and `unverified` on post-C-b multi-holder states), while leaving the section 9 item 4 push bar unchanged at its exact two files (`plugins/soleur/scripts/cloudflare-readonly.sh` and `plugins/soleur/test/cloudflare-readonly.test.sh`).

This is not a delegation, adds no Gate kind, and discharges no hold; a read stays evidence and never a precondition. `status: adopting` is unchanged and there is no C4 change: the model still draws no agent-read edges to Cloudflare.

> **Superseded in part 2026-12-21 (Ref #12867):** T4's clause "fails closed as `unverified` on post-C-b multi-holder states (local preflight holds no `SENTRY_ACTIONS_RO_TOKEN` for `bastion-identity`)" and owner-review item 4's "(and `unverified` on post-C-b multi-holder states)" above describe `it_connector_census()` as of 2026-12-12. With committed holders exactly {bastion, web-2} the item now attributes both live connectors. See the Addendum 2026-12-21 (Ref #12867) below. This addendum is otherwise left as written.

## Addendum 2026-12-21 (Ref #12867)

Ruled by CTO agent, 2026-12-21 (rulings F1 to F34, and the review rulings D1 to D7, in `knowledge-base/project/specs/archive/20261221-163009-feat-one-shot-12867-preflight-two-connector-census/decision-challenges.md`).

`scripts/jump-flip-preflight.sh` `it_connector_census()` gains a two-holder branch. It applies when the committed `tunnel_connector_holders` at `main`'s tip is exactly {bastion, web-2}; the single-holder `["web-2"]` branch T4 describes is unchanged.

- **Committed set.** More than one web host in the committed set is `bad` (the `variables.tf` validation admits one). A single web host other than `web-2` is `bad` with `want bastion,web-2` (F23 supersedes F5's `unverified` for these sets).
- **Live set.** The live connectors come from the same `cloudflare-readonly.sh tunnel-connections` read. A live count other than 2 is `bad`, with no identity read. Two connectors that share a `client_id` are `unverified`.
- **Bastion server.** The current bastion server id comes from the memoized `_live_load`: the READY notice of the newest bastion replace or birth job that may have applied. One that did not report READY, or that gave no usable verdict (cancelled or cut short after its apply began), is `bad` (`bastion_replace_not_ready`). An unreadable server id, including absent Better Stack query credentials, is `unverified`.
- **Bastion identity.** The bastion's latest `tunnel_connector` identity event for that server is read through the production replace guard's own reader, `_bhrg_cg_sent_id` in `tests/scripts/lib/bastion-host-replace-gate.sh`. That reader already queries organization events with `dataset=errors`, `project:bastion-identity` and a 48-hour window. The preflight binds `SENTRY_ISSUE_RO_TOKEN` to the name the reader expects, inside a subshell that keeps only `PATH`, `LC_ALL` and `TMPDIR` exported from the caller and exports `HOME` and `TMPDIR` set to its own temp directory. After loading the guard lib it refuses if xtrace or allexport is on, and it un-exports the bound name. The token reaches curl only on stdin; no started child inherits it. This is hygiene, not a boundary: a function imported under the name of a builtin the sweep itself calls (`compgen`, `unset`, `read`) is not removed.
- **Verdict.** `ok` only when the bastion's latest identity id equals one live `client_id` on the full UUID; the other live connector is web-2 by elimination. No identity event in 48 hours is `bad` (`bastion_no_identity_48h`). When the latest identity matches no live `client_id`, it is `bad` (`bastion_identity_stale`) if a live connector opened in a later second than the identity event, else `bad` (`bastion_sent_id_not_live`). An absent credential, an unavailable reader, a failed read, malformed reader output or an unreadable event time is `unverified`, never `ok`.

Accepted residuals, disclosed on every `ok` as `web2_by_elimination=<id> web2_opened_at=<time>`:

1. The F5 elimination T4 already accepted. If web-2's connector were down and a foreign connector holding the tunnel token were up, the count stays 2 and the item reads `ok`.
2. A second connector held by bastion infrastructure, such as the old server still running after a partial replace, is invisible to the current-server filter. It would read `ok`, with `web2_by_elimination` naming a bastion connector.

The identity read is read-only preflight evidence for the owner's go. It is not a Class R act and does not widen standing-delegation section 9; reconciling the preflight header's "Class R reads" wording is #14496. When #14301 lands, the preflight moves to the shared Sentry constructor alongside the guard. This is not a delegation, adds no Gate kind, and discharges no hold. `status: adopting` is unchanged and there is no C4 change.

> **Superseded in part 2026-12-28 (Ref #13918):** the shared reader's window is now 72 hours, not 48, and the token is `bastion_no_identity_72h`, not `bastion_no_identity_48h`. An identity event without one of its columns is a failed read (`unverified`, `cause=columns_missing`). See the ADR-327 addendum of that date. This addendum is otherwise left as written.
