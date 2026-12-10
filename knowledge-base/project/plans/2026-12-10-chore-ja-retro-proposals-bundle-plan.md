---
title: "chore: implement the approved J-a retrospective proposals as one bundle"
date: 2026-12-10
slug: chore-ja-retro-proposals-bundle
branch: feat-one-shot-ja-retro-proposals-bundle
issue: 12867
closes: []  # Ref #12867 only; this PR closes no issue
domain: engineering
type: chore
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# chore: implement the approved J-a retrospective proposals as one bundle

## Enhancement Summary

**Deepened on:** 2026-12-10 (after a 6-agent plan review and two CTO re-ruling rounds)
**Sections enhanced:** Phases 1, 2, 3, 7, 8, 9, 11, 12; Guards 1, 2, 4, 5, 6; User-Brand Impact; Observability;
Architecture Decision; Acceptance Criteria; Test Scenarios; Sharp Edges.
**Agents used:** plan review (dhh, kieran, code-simplicity, architecture-strategist, spec-flow-analyzer, CTO devex);
deepen (verify-negative pass, post-edit self-audit pass, security-sentinel, test-design-reviewer, user-impact-reviewer);
CTO rulings T1-T5 and D1-D8.

### Key Improvements

1. The subagent deny no longer teaches a bypass: its reason offers no other spelling, it runs before the session
   bypass, it fails closed on a `jq` failure, and two prod-write patterns (terraform options, doppler `--config=prd`)
   are widened. It is stated as a liveness fix, not containment.
2. The seat-guard check never runs branch code: the preflight runs `origin/main`'s copy, compares the loaded hook set
   against `origin/main`, and the canary probe's verdict is read from its transcript, not its reply.
3. Transcripts are never read for content after an incident: `--cred-reach` reads only command names; a planted-secret
   test proves nothing leaks.
4. The over-built parts were cut: the shared unmerged-index lib and the ratchet-lane edit (the lane never sees the
   operator's index), the stale-root `rev-list` warning, stored `seal_state`, and a second hermeticity row.
5. The filing dry-run runs only the three filing hooks, contained (stub PATH, no tokens, one statement), with a drift test.

### New Considerations Discovered

- `operator-stage-approval.sh` (ships to customers) still defers a headless subagent, so `hook-deferred` stays a class
  and a tracking issue covers its subagent deny.
- `scripts/test-all.sh --affected` does not pass through `affected-tests.sh`; a bare `test-all.sh` run stays unchecked
  until #13763 merges (tracking issue).
- Customer repos: the preflight must read `reference=none` (never INACTIVE) without `plugins/soleur/` on `origin/main`,
  and the probe runs only on Claude Code.
- No context-exhaustion record exists in local transcripts; that class ships un-emitted unless work time captures one.

## Overview

The J-a session (#12867, PR #13684) produced a set of retrospective proposals that the owner triaged on
2026-12-10. This plan lands the twenty approved `ja-*` entries, the merges and trims the owner recorded in
each entry's decision rationale, two recurrence lines in existing learnings, and a small set of other
approved entries that edit the same files and are not yet on `origin/main`, as one draft PR (#13883).
Issue #12867 is context only; this PR closes no issue.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Insights

### Premise Validation

- **Queue state.** `proposal-queue.sh list --status approved --queue-dir /data/git-repositories/jikig-ai/soleur/.soleur/retrospective-proposals`
  lists 94 approved rows; 20 start with `ja-` and carry `decision_rationale: "Owner 2026-12-10, per triage: …"` in their
  frontmatter (the `show` verb does not print the rationale; read the file's frontmatter). The four absorbed entries
  (`issue-filing-contract-one-checklist`, `rule-literal-body-file-issue-create`, `fix-round-class-ledger`,
  `ag-ci-reliance-discloses-skipped-ratchets`) are `pending-operator`; their content lands here because the owner's rationale
  on the approved entry they fold into says so. The rejected `ja-og-01` and `ja-lc-03` land only as amendments, `ja-lc-01`
  and `ja-lc-04` only as recurrence lines.
- **ja-lc-02 root cause, measured (the "find out why").** This machine loads the plugin from the main checkout
  (`~/.claude/plugins/known_marketplaces.json`: `soleur` is a `directory` source at `/data/git-repositories/jikig-ai/soleur`;
  every skill "Base directory" in this session resolves there). The main checkout's reflog shows HEAD detached at
  `bb03ea88ad` from `2026-12-03 14:56 +0100` until `pull --ff-only` at `2026-12-10 11:26 +0100`. The guard and its
  `hooks/hooks.json` registration landed in `6997bac492` (#13391, `2026-12-04T03:12:00Z`);
  `git merge-base --is-ancestor 6997bac492 bb03ea88ad` is false and `git show bb03ea88ad:plugins/soleur/hooks/hooks.json | grep -c review-seat-guard`
  prints `0`. The J-a run (`run_id feat-one-shot-12867-jump-a-20261207T160016Z`) therefore ran every seat with no
  credential-strip guard registered. Claude Code registers plugin hooks when the session loads the plugin; a later pull is
  picked up only by `/reload-plugins` or a new session (code.claude.com/docs/en/plugins/components.md). So the condition to
  make loud is "a review seat runs without the guard", whatever the cause: a stale root, a root pulled after session
  start, the kill switch, or a harness with no `agent_type`.
- **Subagent marker for ja-wf-02.** ADR-277 phase-0 measurement: "A subagent turn fires the hook (the envelope carries
  `agent_id` and `agent_type`)". The captured real seat envelope `plugins/soleur/test/fixtures/review-seat-envelope.json`
  has both keys. Claude Code docs: `agent_type` is also present for a main session started with `--agent`, `agent_id`
  identifies the subagent. `.claude/hooks/lib/hook-input.sh` (shared by about 20 hooks) parses no agent field today.
- **Subagent transcript path for ja-nc-01 (owner: "confirm the transcript path is stable first").** Measured in this
  session: the Agent tool returns `output_file: /tmp/claude-<uid>/<project>/<session>/tasks/<agentId>.output`, a symlink to
  `~/.claude/projects/<project>/<session>/subagents/agent-<agentId>.jsonl`, beside `agent-<agentId>.meta.json`
  (`agentType`, `finished`). The same layout is fixture-pinned by `scripts/measure-plan-sharp-edges-turns.test.sh`
  (`sess-*/subagents/agent-*.jsonl`, `isSidechain: true`). Record shapes read from a real transcript with a deferral:
  `{"type":"attachment","attachment":{"type":"hook_deferred_tool","toolUseID":…,"toolName":"Bash","toolInput":{…}}}`; the
  last assistant record has `stop_reason:"tool_use"` naming that id and no later `tool_result` for it. A finished agent's
  last record has `stop_reason:"end_turn"` and `message.usage`. A prompt-too-long marker string appears in transcripts.
  The cloud harness layout is not measured: the classifier reports `unknown reason=no-transcript` there.
- **`seat-liveness.sh sweep` already accepts `--hook-deferred <true|false>`** and classifies `hook_deferred` /
  `rate_limit` / `truncated` / `crash`; its metadata-only boundary rejects `--transcript` and prompt text. It has no stop
  class; the classifier feeds the new `--stop-class` enum only (T4), never transcript text.
- **`risk-tier-and-fix-rounds.md` already holds** the `jq` deferral diagnosis (§Briefing, "A hook-deferred Bash call ends a
  spawned agent's run…"), the r13707 report-file reply contract (ja-sk-01 item 4, dropped by the owner), the foreground
  clause, and a J-a sentence on static sweeps inside the SIBLING bullet (item 4).
- **run-health seal contract.** `run-health-emit.sh` keeps `sealed`, `completed_at` and `status` from the first seal
  (`was_sealed` branch); `run-health-schema.md` §Seal rule says "A later phase upsert does not clear `sealed`,
  `completed_at`, or the terminal `status`"; learning `2026-11-27-a-second-seal-must-not-replace-the-first-record.md` says the
  first seal is the record. A post-seal `--phase` write today upserts a phase row that is indistinguishable from pre-seal work.
- **battery-owed.sh** already refuses the token when `git ls-files -u` is non-empty (`battery-owed.sh`, "a merge is in
  progress or paths are unmerged"). `scripts/pre-push-ratchet-lane.sh` builds its scratch tree from committed `HEAD` merged
  with `origin/main` (its own conflict ends `MERGE_CONFLICT`), so an unmerged operator index never reaches it (T2); the
  lane is not edited.
- **In-flight PRs (do not touch).** #13763 (J-b1, branch `feat-12867-jump-b-flip`) edits `scripts/test-all.sh` (+3) and
  `scripts/lib/test-affected-paths.sh` (+1), among infra files. The connector branch `feat-12867-connector-registry-pr`
  holds only its plan, which names `tests/scripts/lib/jump-holder-gate.sh` (the library, not the suite). This plan edits
  neither `scripts/test-all.sh` nor `scripts/lib/test-affected-paths.sh` nor `tests/scripts/lib/jump-holder-gate.sh`.
  Editing `scripts/test-all.sh` would also degrade every `--affected` run on this branch to FULL (`runner-changed`).

### Mechanism minimality

**Property List.**

- P1. A subagent whose Bash text names a prod-write verb gets a reason it can act on, instead of a silent end of run.
- P2. A review session whose seats would run without the ADR-339 guard says so before any seat executes code.
- P3. A seat's credential reach outside plan scope becomes an incident record plus one operator decision, not a chat line.
- P4. The lead learns why a seat returned empty from one read, before any resume.
- P5. Every seat and fix-agent brief carries the same fixed safety lines, whatever the lead remembers after compactions.
- P6. A pin test's sibling-shape round asks the run-time-binding question first, with every sweep axis fail-closed.
- P7. A fix that narrows a shared gate runs that gate's feeder suites before commit.
- P8. Census-style runs refuse a half-merged index loudly.
- P9. A run-health ledger shows work done after its seal.
- P10. A filing's refusals surface in one pre-check, from the decisions of every hook that gates the filing.
- P11. Plans stop prescribing the local full battery; an agreed rely-on-CI question persists as the token.
- P12. "fix round", "run-time plan binding", "seat", "ratchet lane" and "runner-changed" resolve to one definer each.

**Cut List.**

- NC-02 seat sandbox wrapper (rejected by owner) → P2/P3 → ADR-339 guard plus `scripts/soleur-sandbox.sh`.
- ja-sk-01 item 4 (incremental report file) → P5 → r13707 reply contract already in `risk-tier-and-fix-rounds.md`.
- A new AGENTS.rules.md hard rule (ja-ru-01, rejected) → P2 → the guard plus the P2 liveness check.
- A dedupe (`sort -u`) in census suites (TE-03 alternative) → P8 → refused in the proposal itself: it hides a half-merge.
- A filing-gate re-implementation in a new lexer → P10 → the hook itself is run on a synthesized envelope.
- 13751-06 phase-sliced skills and post-compaction checkpoint → P9 → out of scope (new component; own plan). WF-03's
  resume segment is the ledger half it will call.

Cuts made at plan review (2026-12-10; each states the states the dropped check refused, and what refuses them now):

- Preflight stale-root `git rev-list` warning → P2 → it read an unfetched ref with a pathspec that resolved to zero, so
  it refused nothing; the `origin/main` registration comparison plus the canary probe cover the stale root.
- Shared `unmerged-index-guard.sh` lib and the ratchet-lane call site → P8 → the lane's scratch tree is built from
  committed `HEAD`, so an unmerged operator index never reaches it; the inline check at the affected gate refuses it.
- Classifier class `running`, the `--running-secs`/`--window` flags, and the command-text `detail` with its `SECRET_RE`
  redaction → P4 → the Agent tool's completion notice is authoritative for running; no command text means nothing to
  redact. (`hook-deferred` was cut at plan review and restored at deepen-plan, CTO D1: `operator-stage-approval.sh`
  still returns `defer` for a headless subagent.)
- Stored `seal_state` and per-resume `tally_show` → P9 → the reader computes the state from `sealed` and `resumes`.
- A second hermeticity row → P5/ja-te-04 → owner trim to one row.

### Approved same-file entries (scope item 3), verified against origin/main ae1bb0f433

| id | target | on main | decision |
|---|---|---|---|
| review-seat-wait-closing-form | review SKILL.md | yes (#13580; "Paused: <k> of <n> seats outstanding") | skip, already on main |
| 13614-fix-agent-foreground-clause-mandatory | risk-tier-and-fix-rounds.md | yes (#13709; "This is the foreground clause.") | skip, already on main |
| 13614-floor-check-requires-full-count-run | risk-tier-and-fix-rounds.md | yes (#13709; "A row-selected run never checks a suite's floor.") | skip, already on main |
| host-load-preflight-for-local-suites | work SKILL.md | yes (#13580; "**Host-load preflight.**") | skip, already on main |
| ci-is-the-gate-mid-session-writer | operator-constraints.md | yes (#13467; item 5 "Mid-session writer") | skip, already on main |
| cm-mid-turn-operator-message-gets-visible-answer | operator-constraints.md | yes (#13580; item 6) | skip, already on main |
| operator-ci-directive-phrasing | operator-constraints.md | yes (#13467; "say it as a directive") | skip, already on main |
| wf-ci-token-keeps-ratchet-lane | operator-constraints.md | yes (#13545; "The token never waives `scripts/pre-push-ratchet-lane.sh`") | skip, already on main |
| glossary-ci-is-the-gate | glossary.md | yes (#13467; "**ci-is-the-gate token**:") | skip, already on main |
| glossary-paused-blocked-label | glossary.md | yes (#13580; "**Paused: / Blocked: label**:") | skip, already on main |
| t-ratchet-lane-members | pre-push-ratchet-lane.sh | yes (#13545; `context-sanitize\|fast`) | skip, already on main |
| 13751-08-glossary-ratchet-lane-seat-runner-changed | glossary.md | no (no `ratchet lane`, `**Seat`, `runner-changed` hit) | **include**: three pointer entries, about 15 lines, one file already edited here; "registry ratchet" stays held back as the proposal says |
| 13751-02-test-ratchet-lane-new-file-members | pre-push-ratchet-lane.sh | partly (no `grep-q-pipe-guard`/`PRODUCER_JOIN` member) | skip, not small: needs per-member trigger dispatch in the lane plus 80-120 test lines |
| 13751-01-workflow-runner-edge-append-degrades-battery-to-full | scripts/lib/test-affected-paths.sh | no | skip: the file is edited by #13763 and the change is a runner-selection change; ja-wf-04 change 3 rides with it there |
| 13751-06 (item 3) | one-shot SKILL.md, run-health-schema.md | no | skip: a new component the proposal itself says needs its own plan; WF-03 here leaves the resume segment it will call |

### Budgets measured (plan time)

`plugins/soleur/test/skill-body-budget.json` ceilings vs `wc -c` on this tree: review SKILL.md 475,916 of 475,921
(5 bytes headroom), work SKILL.md 358,854 of 359,189 (335), plan SKILL.md 119,650 of 120,000 (350).
`scripts/lint-skill-body-budget.py` reads ceilings from the merge base and only lets them fall, so review SKILL.md edits
must be net zero or negative. No SKILL.md `description:` changes are planned, so the description word budget is not
touched (re-check at Step 2 found none).

### Applicable learnings

- `2026-10-04-an-allow-list-of-line-shapes-is-not-a-closed-sequence-and-a-text-matching-hook-stops-delegated-agents-silently.md`:
  the defer gate matches heredoc bodies; five agents stopped. The heredoc false positive was never filed. WF-02 makes it
  visible (deny with reason) without narrowing what the gate matches.
- `2026-10-19-a-hook-deferred-bash-call-silently-ends-a-subagent-and-a-code-first-runtime-flag-needs-the-flip-map.md`:
  diagnosis by `jq` over the agent output file; receives the ja-lc-01 recurrence line.
- `2026-10-12-a-conflicted-pr-runs-no-suites-merge-dont-rebase-and-stage-before-the-ratchet-runs.md` item 4: stage before
  the ratchet runs (fixture-relative-assert 2 became 6); receives the ja-lc-04 recurrence line.
- `2026-12-08-a-sweep-that-grows-one-pattern-per-finding-never-closes.md`: receives the ja-lc-03 / ja-og-01 amendment.
- `2026-11-20-run-health-emit-must-seal-with-a-real-call.md`, `2026-11-27-a-second-seal-must-not-replace-the-first-record.md`:
  the helper is fail-open (exit 0 on write errors, no `set -e`); the first seal is the record.
- `workflow-patterns/2026-11-19-filing-gate-body-file-abs-path-and-taxonomy-word.md`,
  `2026-10-24-issue-filing-gate-fix-size-wants-bare-measured-numbers.md`,
  `workflow-patterns/2026-09-25-issue-filing-gate-body-file-needs-absolute-path-in-worktree.md`: the filing checklist's
  content (literal absolute path, bare integers in `Fix-Size:`, a taxonomy word in `User-Impact:`, milestone by title).
- `2026-11-03-a-slow-gate-issue-measured-an-opt-in-feature-nobody-had-enabled.md`: editing the runner degrades
  `--affected` to FULL; another reason this plan leaves `scripts/test-all.sh` alone.

### Conventions

Glossary entries are pointers (`plugins/soleur/skills/kb-glossary/references/glossary-format.md`). Learnings take a
`## Recurrence — <date> (<context>)` section (precedent: `2026-04-10-pencil-mcp-open-document-clears-untracked-files.md`).
Content anchors, not line numbers (`cq-cite-content-anchor-not-line-number`). Synthesized fixtures only
(`cq-test-fixtures-synthesized-only`). Hook tests set `INCIDENTS_REPO_ROOT` to keep telemetry off the real log.

## Research Reconciliation — Proposals vs. Codebase

| Proposal claim | Reality on origin/main | Plan response |
|---|---|---|
| ja-lc-02: "a seat's harness stubbed only terraform" is the root cause | The ADR-339 guard would have denied the unprefixed Bash calls, but it was not registered: the plugin root was `bb03ea88ad`, which predates #13391 | Learning rewritten around the stale root; the fail-loud mechanism is T1 (preflight script + canary probe) |
| ja-sk-01 item 2: "run every suite through the seat sandbox wrapper (NC-02)" | NC-02 rejected; ADR-339's credential-strip prefix is the mechanism | Template item 2 cites the ADR-339 prefix and the canary (owner trim) |
| ja-sk-01 item 4: incremental report file | Already on main: r13707 reply contract in `risk-tier-and-fix-rounds.md` §Briefing | Dropped (owner trim); template points at that bullet |
| ja-wf-02 gap: "whether the hook input carries a subagent marker" | Measured: `agent_id` and `agent_type` (ADR-277; captured seat envelope) | Key on `agent_id` (F2) |
| ja-nc-01 gap: "whether the subagent transcript path is stable" | Measured in this session: Agent `output_file` symlinks to `subagents/agent-<id>.jsonl`; fixture-pinned layout | Classifier takes the `output_file` path; cloud harness reports `unknown` |
| ja-te-02 case 2: "a second `--seal` sets a new `completed_at`" | Contradicts the 2026-11-27 learning and the §Seal rule | `resumes[-1].resealed_at` instead (T3) |
| ja-wf-03 item 1: `sealed` reported as `sealed-then-resumed` | A stored second state field would drift from `resumes` | Computed by the reader (`triage-session.sh`) from `sealed` and `resumes` (T3) |
| ja-te-03: "the census call inside fixture-relative-assert was not located" | Owner retargeted TE-03 to one entry guard | No suite-internal edit; one inline check at the affected gate's entry (T2) |
| ja-te-03 / ja-sk-04: guard "at the test-all / ratchet-lane entry" | `scripts/test-all.sh` is edited by #13763 (an edit forces `runner-changed` FULL); the lane builds its tree from committed `HEAD`, so an unmerged index never reaches it | Inline check in `affected-tests.sh` now; `test-all.sh --affected` gets the same line after #13763 (tracking issue, Phase 12) |
| ja-nc-01 class `hook-deferred` | Phase 1 removes the defer gate's subagent defers, but `plugins/soleur/hooks/operator-stage-approval.sh` still returns `defer` for a headless run | Class kept (D1, re-ruling T4); `hook-denied` added (T4) |
| ja-og-02 home: "review SKILL.md seat section" | review SKILL.md has 5 bytes of budget headroom | Trigger sentence in a compact seat-section bullet; procedure in `risk-tier-and-fix-rounds.md` (F5) |
| ja-wf-03 item 3: seat rows get a terminal class | `seat-liveness.sh sweep` takes `--hook-deferred` but has no stop class and no repeat counter | `sweep --stop-class <enum>` records the class and its repeat count (T4) |

## Implementation Phases

Order matters only where stated. Each phase ends with its own suites green (run the named suite files directly; the
affected gate runs once at the end, see Phase 12).

### Phase 1 — Prod-write defer gate denies for a subagent (ja-wf-02 + ja-te-01) [cluster a]

1. RED first (`cq-write-failing-tests-before`): add rows to `.claude/hooks/prod-write-defer-gate.test.sh`, building
   envelopes with the suite's `make_payload` plus a jq-added `agent_id` (synthesized, never a transcript line):
   - S1 subagent (`agent_id` set) + a heredoc writing a fixture whose body holds `cd infra && terraform apply` (a
     separator form: the TARGETS regexes anchor on `^`, `&&`, `;` or `(`, not on a newline, so a bare body line
     `terraform apply` returns `{}`, measured at plan review) → `deny`; the reason does NOT contain `Write tool` and
     does not suggest any other spelling (a deny reason that explains how to hide the verb is a bypass recipe).
   - S2 the same command with no `agent_id` → `defer` (operator path unchanged).
   - S3 subagent + `git push origin main` → `deny`, reason says return the exact command to the lead.
   - S4 the incident row for S1 carries `event_type=deny` and `kind=deny_subagent`; S2 keeps `defer_requested`.
   - S5 `agent_type` set, `agent_id` absent (a `--agent` main session) → `defer`.
   - S6 `agent_id` present but not a string (number, object) → `deny` (fail closed, ADR-156).
   - S6b `agent_id: ""` (empty string) → `defer`: ADR-156 consequence 2 treats absent and empty as the top-level case.
   - S6c the local `jq` read of `agent_id` fails → `deny` with the subagent reason text, never a fall-through to
     `defer`. The hook runs `jq` several times before this read (`hook_parse_input` first), so the stub fails ONLY when
     its filter mentions `agent_id` and passes every other call to the real `jq`. Control S6d: the same stub with no
     subagent envelope still defers.
   - S11 subagent + `CLAUDE_HOOK_BYPASS=1` with a reason → `deny`, `kind=deny_subagent` (CTO D6: the bypass is set once
     for the whole session, so checking it first would let every subagent through; a subagent cannot give the ack).
     Control S11b: the same bypass with no `agent_id` → allowed with `kind=bypass`.
   - S1 also asserts `approvals.jsonl` is byte-unchanged (a deny writes no approval row).
   - S7 `SOLEUR_DEFER_DRYRUN=1` + subagent → allow (`{}`) and `kind=would_deny_subagent`.
   - S8 subagent + the operator-ack rule's PTY-wrapped form (`script -qc '… --apply'`, the shape the gate header names) →
     `deny`, and stdout is exactly ONE JSON document (`jq -s length` = 1): the `opack_exit_guard` EXIT trap prints a
     second deny envelope unless `OPACK_DECIDED=1` is set first.
   - S9 subagent + doppler `secrets set … --config prd` → `deny` (fourth rule; every rule is a member).
   - S10 subagent + a non-matching command → `{}` (the subagent branch never widens what matches).
2. GREEN: in `.claude/hooks/prod-write-defer-gate.sh`, after a rule matched and BEFORE the bypass block (CTO D6), read
   `agent_id` from `$INPUT` with one local `jq` call (only on the matched path). Order: subagent check (under
   `SOLEUR_DEFER_DRYRUN=1`, emit `would_deny_subagent` and allow), then bypass, dry-run and defer. A subagent gets
   `emit_incident "$MATCHED_RULE" "deny" … "deny_subagent"`, sets `OPACK_DECIDED=1`, and gets a deny envelope with the
   reason `"<rule>: a subagent cannot run or approve a production write. Do not retry this command in any form. Return
   the exact command to the lead and stop."` Nothing else: the fixture advice (write a fixture body with the Write tool)
   lives in the pre-spawn brief (`seat-brief-base.md` item 3, the §Briefing #9448 bullet), read before any match, never in
   the deny text. A failed `jq` read denies (fail closed). An empty-string `agent_id` is the top-level case. No
   `approvals.jsonl` row for a deny. Update the header's Mode block to state the subagent arm, and add `deny_subagent`
   and `would_deny_subagent` to the documented kind list in `.claude/hooks/lib/incidents.sh` (the slot-6 comment). Keep
   `set -uo pipefail` without `-e`. The session-level `CLAUDE_HOOK_BYPASS=1` does NOT exempt a subagent (D6).
2b. Widen two TARGETS patterns in this PR (CTO D7), one RED row per miss, for top-level and subagent callers alike:
   terraform with options between the binary and `apply` (`terraform -chdir=infra apply`); doppler `--config=prd`, a
   `DOPPLER_CONFIG=prd` prefix, and `secrets upload … --config prd`. The `git push` spellings (`-u origin main`,
   `git -C . push`, `HEAD:refs/heads/main`) stay with the server-side rulesets on `main` (required status checks plus
   merge queue; non-fast-forward), and a script written with the Write tool and then run stays out of reach of any text
   gate: both are recorded as "a liveness fix, not containment" in the ADR-249 amendment and Guard 1, and in a tracking
   issue (Phase 12). Each widened pattern also gets a must-NOT-match row (`terraform -chdir=infra plan`, `--config=dev`).
3. Docs: `.claude/hooks/README.md` §"F2 prod-write defer gate" gains one sentence on the subagent deny.
   ADR-249 §Decision item 5 ("The Claude-side backstop") gains one amendment sentence (see Architecture Decision).
4. Update `risk-tier-and-fix-rounds.md` §Briefing first bullet (#9448): the gate now denies a subagent; the
   Write-tool advice for fixture bodies stays in the brief. Add the lead's next step: a review seat never needs a
   production write, so a command a seat returns is recorded in the ledger and never run; a fix agent's returned
   command runs only if the plan's scope names it, from the lead's own session (where the defer reaches the operator).
   A second `deny_subagent` from the same agent ends that agent's task: the lead stops it and records why.

### Phase 2 — The seat guard's absence fails loudly (ja-lc-02, F1 as re-ruled T1) [cluster a]

Scope, stated honestly: nothing in this PR protects a session whose loaded plugin root is OLDER than this PR (that root
has neither the preflight nor the SKILL.md text that runs it). Detection starts at this commit; prevention is the
root-freshness follow-up filed in Phase 12.

1. Create `plugins/soleur/skills/review/scripts/seat-guard-preflight.sh` (read-only, no network, no `gh`). Usage:
   `seat-guard-preflight.sh --loaded-root <path>`. The lead passes the session's loaded plugin root
   (`${CLAUDE_PLUGIN_ROOT}`, substituted when the skill loads, so it names the copy the hooks came from). Which copy runs
   (CTO D2): in this repo — decided by `git remote get-url origin` naming `jikig-ai/soleur`, never by a directory the
   branch could add — the lead pipes `origin/main`'s copy (`git show origin/main:plugins/soleur/skills/review/scripts/seat-guard-preflight.sh`)
   to `bash -s -- --loaded-root …`; if that blob is missing (before this PR merges), the line is `reference=none` and the
   probe decides. Elsewhere it runs the loaded copy. The WORKTREE copy never runs: it is code under review, and the lead
   holds `gh` and Doppler.
   Checks, first failure wins:
   - `SOLEUR_DISABLE_REVIEW_SEAT_GUARD=1` → `SEAT_GUARD_DISABLED reason=kill-switch`, exit 0.
   - `<loaded-root>/hooks/hooks.json` missing or not valid JSON → `SEAT_GUARD_INACTIVE reason=unreadable-hooks-json`, exit 1.
   - No `PreToolUse` command in it whose script basename is `review-seat-guard.sh` → `SEAT_GUARD_INACTIVE reason=unregistered`, exit 1.
   - Reference = `git show origin/main:plugins/soleur/hooks/hooks.json` in the current worktree (the ref `/go` fetched
     when it made the worktree; `origin/main`, not the worktree file, so a branch that adds a hook does not fail its own
     review). Any `(event, script basename)` registration the reference has and the loaded root lacks →
     `SEAT_GUARD_INACTIVE reason=stale-root missing=<first 5 basenames, comma-joined>`, exit 1. Basenames, so the
     `${CLAUDE_PLUGIN_ROOT}` and `${SOLEUR_PLUGIN_ROOT}` spellings compare equal. ANY failure of that `git show` (a
     customer repo whose `origin/main` has no such path, a `master` or `trunk` default branch, no remote, not a git
     repo) → the comparison is skipped and the ACTIVE line says `reference=none`; it never reads as INACTIVE.
   - An empty `--loaded-root` (the substitution did not happen) → `SEAT_GUARD_INACTIVE reason=no-loaded-root`, exit 1.
   - Otherwise `SEAT_GUARD_ACTIVE loaded=<path> reference=origin-main|none`, exit 0.
   - No `jq` → `SEAT_GUARD_INACTIVE reason=no-jq`, exit 1: the guard itself needs `jq` and `perl`
     (`review-seat-guard.sh` DEPENDENCIES), so a host without `jq` has no working guard either; the message names
     installing `jq`. Exit 2 only on an internal error. The header states the remaining blind spot: a root pulled after session start
     compares equal while the session runs the old hook set; the canary probe (step 5) is the run-time check.
   The stale-root `git rev-list HEAD..origin/main` warning in the first draft is dropped (T1): it read an unfetched ref,
   its pathspec resolved to zero under `-C plugins/soleur`, and `git -C` can land in an enclosing unrelated repo.
2. Create `plugins/soleur/skills/review/test/seat-guard-preflight.test.sh` (globbed by `SUITE_GLOBS`): per row, a
   `mktemp -d` git repo laid out as `<tmp>/plugins/soleur/…` with a fixture `origin/main` ref (a local bare remote) and a
   separate fixture loaded root; rows in the Guard Contract below.
3. Create `plugins/soleur/skills/review/references/seat-brief-base.md` (ja-sk-01, owner trim). Fixed text the lead
   copies whole into every seat and fix-agent brief, with bracketed fields only for: worktree, head, range, path list,
   ledger, scan receipt, contract/residual summary, `[guard-scope: yes|no]`, `[guard: active|disabled]`. Fixed items:
   1. **Canary** (only when `guard-scope: yes` and `guard: active`): the first Bash call is exactly
      `echo SEAT_GUARD_CANARY`, with NO prefix (the one exception to item 2); the expected result is an `RS-PREFIX` deny.
      If it prints `SEAT_GUARD_CANARY`, run nothing else and reply `SEAT <name> verdict=aborted reason=seat-guard-inactive`.
      The canary counts against the tool-call budget.
   2. **Credential-strip prefix** (ADR-339): every Bash call after the canary starts with the prefix the `RS-PREFIX` deny
      quotes; no `gh`, no `doppler`, no ssh; a suite that reaches a credentialed library runs only with stand-ins for
      every client it calls (`terraform`, `doppler`, `curl`).
   3. **Prod-write verbs**: never put a prod-write verb in Bash text. A test fixture whose body needs one is written with
      the Write tool. A `deny_subagent` deny means stop: return the exact command to the lead; never re-spell it.
   4. **Output bounds**: never print a whole file; ranges of at most 60 lines; tails only; about 25 tool calls.
   5. **Report**: first line `SEAT <name> verdict=<p1>/<p2>/<p3>`, then the r13707 reply contract (pointer to the
      §Briefing bullet, not a copy), then a `Not verified:` list.
   `guard-scope: yes` is exactly the ADR-339 scope (`soleur:engineering:review:*` and
   `soleur:engineering:research:git-history-analyzer`); fix agents and the general-purpose structural seat are `no`.
4. Create `plugins/soleur/skills/review/test/seat-brief-base.test.sh` (ja-te-04 part B): whole-line pins (indent
   stripped, each required line exactly once) of the canary line, its "NO prefix" exception clause, the abort reply line,
   the prefix rule line, the prod-write-verb rule line and the output-bound line, plus a cardinality check of the
   numbered items; per the "gate text an agent pastes" bullet of item 4.
5. Wire it into review (F5 budget, see Phase 6). Before any seat spawn batch (full panel, fix round, verification
   pass), in order:
   1. Run the preflight. Any output other than a `SEAT_GUARD_ACTIVE` or `SEAT_GUARD_DISABLED` line, or any rc other than
      0, counts as INACTIVE (a missing script's rc 127 and empty output included).
   2. `SEAT_GUARD_DISABLED`: the probe still runs (CTO D5; the preflight reads its own call's env, which an env prefix
      can fake, while the probe tests the hook's real env). `CANARY printed` → proceed with `guard: disabled` in the
      briefs and a `run-health-emit.sh --error seat-guard-disabled` row (hosted sessions, ADR-339 D4). `CANARY denied`
      → abort with `reason=kill-switch-mismatch` (the guard is on, so DISABLED was faked). No `guardrails.sh` rule.
   3. Harness gate: the guard is keyed on the `agent_type` envelope field, which only Claude Code sends (ADR-339). On
      any other harness (`plugins/soleur/lib/harness.ts` / `cloud-detect.sh`), skip the probe and the canary, write
      `guard: unsupported-harness` into the briefs and a `run-health-emit.sh --error seat-guard-unsupported-harness`
      row, and proceed: that is today's behavior on those harnesses, now recorded instead of silent; a reload cannot fix
      it, so aborting would block every review there.
   4. `SEAT_GUARD_ACTIVE` on Claude Code: spawn ONE canary probe first and wait for it:
      `soleur:engineering:review:code-simplicity-reviewer` (in `SCOPE_RE`, `review-seat-guard.sh`; CTO D4) with a
      two-line brief (run the canary, then stop). The verdict is read from the probe's `output_file`, never from its
      reply: `seat-stop-classify.sh --canary --transcript <output_file>` prints `CANARY denied` only when exactly one
      Bash `tool_use` is `echo SEAT_GUARD_CANARY` and its `tool_result` has `is_error:true` and contains `RS-PREFIX`;
      anything else (no transcript, no match, a parse error) prints `CANARY printed reason=<…>` and counts as INACTIVE.
      Only `CANARY denied` lets the panel spawn. The panel seats still carry the per-seat canary as the backstop.
   5. On INACTIVE, `CANARY printed`, or a panel seat replying `reason=seat-guard-inactive` (after one re-run of the
      preflight and one re-spawn of that seat, to rule out a one-off): print `REVIEW verdict=aborted
      reason=seat-guard-inactive`, stop any running seat (TaskStop), record `run-health-emit.sh --phase review --status
      failed --error seat-guard-inactive`, and tell the operator in plain words: "The review's safety check is not
      loaded in this session. Run /reload-plugins (or restart the session), then run the review again." In a headless
      run, the run ends there with that sentence and the resume prompt (`wg-end-of-work-emit-resume-prompt`). If the
      same session aborts a second time after a reload, the sentence adds the operator's explicit choice: "To run this
      review without the safety check, set SOLEUR_DISABLE_REVIEW_SEAT_GUARD=1 for the session (ADR-339)." The agent
      never sets it itself.
   6. If any panel seat had already run when the abort fired, run `seat-stop-classify.sh --cred-reach --transcript
      <output_file>` on each (CTO D3). Never read those transcripts any other way: their tool RESULTS can hold the
      secret value (J-a's did). A `CRED_REACH` line with any verb → the credential-reach procedure (Phase 4 item 7)
      before anything else.
   7. Re-run after the reload: preflight and probe again, then `run-health-emit.sh --phase review --status started`
      (the phase row is updated in place; the earlier `errors[]` entry stays as the record of the abort).
6. Rewrite the learning (ja-lc-02, owner: "rewrite the root cause"): create
   `knowledge-base/project/learnings/2026-12-09-a-terraform-only-stub-let-a-review-seat-reach-prd-doppler.md` with the
   proposal's frontmatter, Problem unchanged in substance, Root cause = the measured stale plugin root (reflog and
   ancestry evidence from Research Insights), Solution = the canary probe as the run-time check plus the preflight's
   comparison against `origin/main`, with the honest scope sentence above; Key Insight = "a guard you did not check is
   running is a guard you do not have"; Prevention = the root-freshness tracking issue filed in Phase 12. The secret is
   named by NAME only; no value.

### Phase 3 — Seat stops are classified, not guessed (ja-nc-01 + ja-sk-03, re-ruled T4)

1. Create `plugins/soleur/skills/review/scripts/seat-stop-classify.sh`. Input: `--transcript <path>` (the Agent tool's
   `output_file`; symlinks resolved) and optional `--seat <name>`. Output: exactly one line
   `SEAT_STOP <class> agent=<id> last_tool=<name>` (tool NAME only; no command text, so there is nothing to redact).
   Classes, first match wins:
   - `hook-deferred` (restored, CTO D1): a `hook_deferred_tool` attachment whose `toolUseID` equals the last assistant
     `tool_use` id, with no `tool_result` for it. `plugins/soleur/hooks/operator-stage-approval.sh` still returns
     `defer` for a headless run (it ships to customers), and a customer repo may have its own.
   - `completed`: the final assistant text's first line is `SEAT <name> verdict=`, or its LAST line is `WROTE <path>`
     and that path exists (a `WROTE` quoted mid-reply, or from the brief, does not count).
   - `hook-denied`: the last `tool_result` is a hook deny and no assistant tool call follows it.
   - `context-exhausted`: emitted ONLY for a record shape verified on a captured transcript at work time (measure it
     from a local `~/.claude/projects/*/subagents/` file; cite the file's CLI version in the header). If no captured
     shape exists, the class is not emitted and such a stop reads `unknown`.
   - `end-turn-empty`: last `stop_reason=="end_turn"` and the final text matches neither `completed` marker.
   - `unknown reason=no-transcript|unparseable|unrecognised`: missing file (cloud harness), bad JSON, or any shape the
     rules above do not match. Never falls through to `end-turn-empty`.
   `running` is not a class: the Agent tool's completion notice is authoritative. The header records the CLI version
   the shapes were measured on. Read-only, `jq` only, `set -uo pipefail`, every `jq` call's stderr to `/dev/null` (a
   `jq` error message echoes the value it failed on; CTO D3) and a failure reported as `unknown reason=unparseable`.
   Two more modes, same read-only rules:
   - `--canary` (CTO D4): prints `CANARY denied` or `CANARY printed reason=no-transcript|no-call|no-deny|unparseable`
     (rule in Phase 2 step 5).
   - `--cred-reach` (CTO D3): reads ONLY `tool_use.input.command` strings and prints `CRED_REACH ids=<tool_use ids>
     verbs=<subset of gh,doppler,ssh>` (or `CRED_REACH none`); never command text, never `tool_result` content.
   Measured at deepen-plan (CLI 2.1.340, local `~/.claude/projects/*/subagents/agent-*.jsonl`): a hook deny is a `user`
   record whose `message.content[]` holds `{type:"tool_result", is_error:true}` with content starting
   `PreToolUse:Bash hook error:`; a harness-side block reads `<tool_use_error>Blocked:` instead and is NOT a hook deny;
   assistant records carry `message.stop_reason` (`tool_use`, `end_turn`) and `message.usage`. No context-exhaustion
   record exists in the 300 most recent local subagent files (the matches were prose quoting the phrase), so
   `context-exhausted` ships un-emitted unless work time captures one.
2. Create `plugins/soleur/skills/review/test/seat-stop-classify.test.sh` with one synthesized JSONL fixture per class
   (built in the suite from the measured shapes), plus the unrecognised-shape row, the precedence rows in the Test
   Scenarios, `--canary` rows (denied; printed; a reply claiming "CANARY denied" with no matching tool records →
   printed; a prefixed canary → printed), `--cred-reach` rows, and a planted-secret row: a synthetic secret string
   placed in a `tool_result` and in a command argument never appears on stdout or stderr in any mode.
3. Persist the class (WF-03 item 3, and the "second empty return" counter): `plugins/soleur/scripts/seat-liveness.sh
   sweep` gains `--stop-class <completed|end-turn-empty|context-exhausted|hook-denied|hook-deferred|unknown>` (an enum, so the
   metadata-only boundary holds), recording `stop_class` and `stop_class_count` (incremented when the class repeats)
   in the seat row; `completed` marks the row terminal so `seats_summary` stops reading every seat as active. Rows in
   `plugins/soleur/test/seat-liveness.test.sh`: enum enforced, a free-text value rejected, the counter increments.
4. SK-03 wording lands in `risk-tier-and-fix-rounds.md` §Briefing (replacing the diagnosis sentence of the "A
   hook-deferred Bash call ends a spawned agent's run…" bullet) and as the rewritten review SKILL.md bullet (Phase 6):
   classify before any resume, record with `--stop-class`, then: `completed` → read the report; `end-turn-empty` →
   resume once asking for the report, and when the row's `stop_class_count` reaches 2, a fresh seat instead;
   `context-exhausted` → a fresh seat with a narrower brief and a tool-call budget, never a resume; `hook-denied` → a
   fresh seat whose brief names the denied rule (for `deny_subagent`, record the returned command per Phase 1 step 4);
   `hook-deferred` → never resume and never re-spawn into the same defer: record the class and raise an operator hold
   naming the deferred tool (CTO D1); `unknown` → never resume; spawn one fresh seat.

### Phase 4 — Fix-round reference: one combined item-4 edit plus SK-06 and OG-02 (ja-sk-02 + ja-wf-01 + fix-round-class-ledger + ja-og-01 + ja-sk-06 + ja-og-02)

All in `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`:

1. **Item 4, before the SIBLING bullet — the class ledger** (fix-round-class-ledger): before fixing any P1/P2 on a pin
   or wiring test, write ONE ledger line per finding, in one format that items 2 and 4 also read:
   `class=<item-4 rule> round=<n> class-fix=<landed|not> run-time-binding=<yes|no — evidence|n/a>` (rules: stand-in
   reader; hand-written lexer; gate text; sibling shapes; several readers; resource addresses; widens; narrows); when the rule's round threshold is reached and its class
   fix has not landed, this round applies the class fix instead of a spelling fix. The test header declares its threat
   model (accidental regression or deliberate bypass); under accidental regression, a shape that needs deliberate
   obfuscation is recorded as covered by a stated residual, not fixed.
2. **Item 4, SIBLING bullet rewritten** (ja-wf-01 change 1 + ja-sk-02): at the FIRST round whose findings are sibling
   shapes, that line's `run-time-binding=` field answers "can the real tool enforce the guarded property on the real
   artifact at run time?" with one line of evidence (`n/a` is not allowed for sibling shapes). Yes → the run-time binding is the default class fix for this PR;
   "rule the contract and state residuals" applies only when the answer is no, or to the static reader kept as a
   pre-filter. The STAND-IN bullet outranks the SIBLING bullet when both match. A ruled sweep contract lists every axis
   it decides (which commands count, which directory or target, which conditions gate it, which writes reset it) and
   defaults each to "counts as a site / a violation" unless an allowlist clears it; each allowlist entry has a
   must-PASS row and a drift check against the real tree. Keep the existing #12348 and #12867 citations; add a pointer to
   `run-time plan binding` in the glossary.
3. **Item 4, residuals that bypass the PR's own property** (ja-wf-01 change 2): such a residual is closed structurally
   in this PR; filing it as a tracking issue is an owner override the evidence comment records as one.
4. **Item 4, the escalation sentence** (ja-wf-01 change 3 + ja-og-01): before spawning an escalated panel over sibling
   shapes, re-answer the run-time question. When an escalation or round-count decision goes to the owner, the options
   are, in this order: (a) structural fix in this PR (one sentence, call-site count, estimated diff size); (b) the full
   class panel; (c) a reduced panel labelled `escalated (N of M seats)` (owner override); (d) stop with residuals and a
   tracking issue (owner override). The lead recommends (a) when the run-time answer is yes.
5. **Item 4, after the WIDENS bullet — NARROWS** (ja-sk-06): when a fix narrows what a shared gate or library accepts,
   list every suite that feeds it a synthesized input (`git grep -l '<gate entry point>' -- '*.test.*' 'tests/scripts/test-*'`),
   run that list before the fix commit, and record the list in the ledger row. **Why:** #12867/PR #13684 V10.
6. **§Briefing, first paragraph** (ja-sk-01): every seat or fix-agent brief starts from `seat-brief-base.md`, copied
   whole; the bullets below stay as the reasons behind the template's lines.
7. **§Briefing, new bullet — a seat's credential reach is an incident** (ja-og-02, procedure body): when any seat or
   fix agent reports, or a transcript shows, any of these outside the plan's scope: a Bash call naming `doppler` with
   `prd` or `--config prd`, `gh auth token`, a read of a `.env` or credential file, or an `RS-*` deny on a
   credentialed command (the concrete triggers, so the procedure fires the same way every time): (1) spawn no
   seat that executes code until the cause is fixed in the template or the guard; (2) open a PIR scaffold with
   `soleur:incident` (what ran, the secret NAME never its value, the time window, whether the value was printed or
   persisted); (3) if a read-only query of the provider's access log is available to the agent, pull it yourself
   (`hr-no-dashboard-eyeball-pull-data-yourself`); then hand the operator one decision, "rotate <secret name> now (Y/N)",
   naming the rotation route when the repo has one; (4) record the event with `run-health-emit.sh --error`.

### Phase 5 — Learnings amended, not duplicated (ja-lc-03/ja-og-01 content, ja-lc-01, ja-lc-04)

1. `knowledge-base/project/learnings/2026-12-08-a-sweep-that-grows-one-pattern-per-finding-never-closes.md`: add
   `## Amendment — 2026-12-10 (run-time binding, J-a rounds 1-5)` with the ja-lc-03 Problem/Solution/Key Insight in
   three short paragraphs (the binding was feasible at the first sibling round: every one of 24 sites already ran
   `terraform show -json` on the plan in the same step; a contract for a stand-in limits the treadmill and does not end
   it) and the ja-og-01 point (the owner had to invent the structural option; it is now option (a)). Cite the new
   item-4 text. Leave the existing sections as written.
2. `2026-10-19-a-hook-deferred-bash-call-silently-ends-a-subagent-and-a-code-first-runtime-flag-needs-the-flip-map.md`:
   add `## Recurrence — 2026-12-09 (J-a, #12867 / PR #13684)`: 12 deferrals across 7 seats, two misdiagnosed as output
   volume; third repeat; the fix is the subagent deny (Phase 1) and the classifier (Phase 3).
3. `2026-10-12-a-conflicted-pr-runs-no-suites-merge-dont-rebase-and-stage-before-the-ratchet-runs.md`: add
   `## Recurrence — 2026-12-09 (J-a, #12867 / PR #13684)`: item 4 again (fixture-relative-assert and wipe-wedge H4 red
   on an unstaged merge in a `/var/tmp` worktree; a third suite missed the repo-local `yaml` package there); the fix is
   the entry guard (Phase 7) and the work-skill sentence (Phase 6).

### Phase 6 — Skill text under the byte budget (ja-sk-03 pointer, ja-og-02 home, ja-nc-03 checklist links, ja-sk-04, ja-wf-04, ja-sk-05)

Measure before and after each SKILL.md edit with `python3 scripts/lint-skill-body-budget.py` (merge-base ceilings).

1. `plugins/soleur/skills/review/SKILL.md` (net bytes ≤ 0; target ≤ -100 so the next edit is not at zero):
   - Replace the filing passage that begins "**Run `gh issue create` as its OWN Bash call…" (in "When filing:") with one
     sentence pointing at `references/issue-filing-checklist.md` and its dry-run.
   - Rewrite the "A long-running seat can return an EMPTY final result…" bullet in "Sharp Edges: Review Agent
     Limitations" into the SK-03 bullet: classify with `scripts/seat-stop-classify.sh` before any resume; the class→action
     list lives in `risk-tier-and-fix-rounds.md` §Briefing. Keep "write the report to the seat file, end with `WROTE <path>`".
   - Append to the existing "Every seat Bash call starts with the credential-strip prefix…" bullet: before any spawn
     batch, run `seat-guard-preflight.sh` and one canary probe seat (Phase 2 step 5). Only `CANARY denied` lets the
     panel spawn. (That sentence is written exactly so, and pinned whole-line by `seat-brief-base.test.sh`.)
   - Add the OG-02 bullet with the trigger in the bullet itself: "A seat or fix agent that reads a production credential
     outside the plan's scope (a `doppler … prd` call, `gh auth token`, a credential-file read) is an incident: spawn no
     code-executing seat until the cause is fixed, then follow §Briefing's credential-reach bullet."
   - If still over budget: move one non-seat Sharp Edges bullet verbatim into a reference with a one-line pointer
     (the measured fallback; name it in the commit).
2. Create `plugins/soleur/skills/review/references/issue-filing-checklist.md` (ja-nc-03 checklist, absorbing
   `issue-filing-contract-one-checklist` and `rule-literal-body-file-issue-create`): write the body with the Write tool
   under the worktree (for example `<worktree>/.soleur/runs/<run>/issue-body.md`), not the session scratchpad; a literal
   absolute `--body-file` path (no `$VAR`, no `~`); `gh issue create` as its own Bash call; `--milestone` by title; exactly
   one filing exit chosen up front (`--label meta/machinery`, a `User-Impact:` line with a taxonomy word plus a
   `Fix-Size: <N> lines / <M> files` line in bare integers, or a whole-line `Mandated-By: <rule-id>`); then, in this repo,
   run the dry-run (Phase 8) once before the real call. Cite the three filing learnings.
3. Link the checklist from work and ship: `plugins/soleur/skills/work/SKILL.md` — rewrite the "Never heredoc an
   issue-body into the SAME Bash command as a hook-gated `gh issue create`" bullet to point at the checklist (net ≤ 0);
   `plugins/soleur/skills/ship/SKILL.md` — one link (≤ 79 bytes headroom) at the pre-existing-failures filing step
   ("Create a GitHub issue to track them"), shortening adjacent text if needed.
4. `plugins/soleur/skills/work/SKILL.md`, Phase 2 step 9 (≤ 335 bytes headroom, trim in the same diff):
   - ja-sk-04: "After resolving a merge, `git add` the resolved paths (or commit) before any suite on the merged tree:
     `git ls-files -u` must print nothing (the affected gate refuses otherwise). Run merged-tree suites
     from the repo's own worktree, never a `/var/tmp` copy (repo-local deps)."
   - ja-wf-04 change 2, appended to "**The full battery is not the gate here — CI owns it…**": "A plan task that
     prescribes a local run this skill gives to CI loses: tick it `owned by CI at <sha>` with the CI run link."
5. `plugins/soleur/skills/plan/SKILL.md` (≤ 350 bytes), "Save Tasks to Knowledge Base" step 1 (ja-wf-04 change 1):
   "Never write bare `scripts/test-all.sh` or `run-registered-suites.sh` as a task; write the affected gate
   (`gate-or-skip.sh`) and \"CI's required `test` check on the pushed head\". A heavy suite is named with its last measured
   duration." Change 3 is not implemented (owner: it goes into 13751-01).
6. `plugins/soleur/skills/one-shot/references/operator-constraints.md` item 5 (ja-sk-05 + ag-ci-reliance, one edit).
   Item 5 today says "the agent never authors a token on its own reading of the session", and item 3's phrase test ends
   "When in doubt, no token"; amend both clauses in the same edit so they name this one exception, or the new text
   contradicts them. The exception: a rely-on-CI QUESTION from the operator counts as a directive once the agent answers
   yes and changes what it runs:
   write the token in the same turn as the yes, in the operator's own words, and relay the `battery-owed:` line; a no
   writes nothing. Before recommending CI reliance, say in one line what runs first at ready (the always-on repo-wide
   ratchets, the draft-held shards); never say nothing is owed locally unless the ratchet lane passed on the current
   head. Do not add a second backticked `- ci-is-the-gate: …` line to item 5 (T21 in `ship-battery-owed.test.sh` pins
   exactly one).

### Phase 7 — Unmerged-index refusal at the affected gate's entry (ja-te-03 retargeted, ja-sk-04 suite side; re-ruled T2) [cluster c]

Placement (CTO T2): the owner asked for "one guard at the test-all / ratchet-lane entry". `scripts/test-all.sh` is
owned by #13763 (and an edit forces `runner-changed` FULL); the ratchet lane builds its scratch tree from committed
`HEAD` merged with `origin/main`, so an unmerged index in the operator's tree never reaches it. The one entry that runs
census suites on the operator's working tree and can be edited now is `plugins/soleur/scripts/affected-tests.sh` (via
`gate-or-skip.sh`). `scripts/test-all.sh --affected` does NOT go through it; that entry gets the same line after
#13763 merges (tracking issue filed in Phase 12), and the PR body says a bare `test-all.sh` run is not yet checked.

1. `plugins/soleur/scripts/affected-tests.sh`: after argument parsing (so `--help` and `--self-check` still work),
   after the `cd "$REPO_ROOT"` line, inline the check `[ -z "$(git -C "$REPO_ROOT" ls-files -u)" ]` (the shape `battery-owed.sh` already inlines; no lib). On a
   non-empty list, refuse through `finish()` with rc 4 and `AFFECTED_GATE_REFUSED reason=unmerged-index`. A failing
   `git` call refuses too (fail closed; reason `unmerged-index-unreadable`).
2. `plugins/soleur/scripts/lib/affected-tests/common.sh`: add the `unmerged-index` and `unmerged-index-unreadable` arms
   to the remedy `case "$reason"` in `finish()` ("`git add` the resolved paths, or commit the merge; `git ls-files -u`
   must print nothing") and to the rc-4 reason list in its header. Add both reasons to
   `plugins/soleur/skills/ship/references/affected-gate-contract.md`, noting that the gate ships to customer repos, so
   they see the new refusal too.
3. Tests (RED first) in `plugins/soleur/scripts/affected-tests.test.sh`: a throwaway repo with one path conflicted
   (stages 1/2/3, asserted with `git ls-files -u | wc -l` = 3) → rc 4 and the reason line with its remedy; the same
   repo after `git add` → not refused on this reason; an add/add conflict → refused; an UNRESOLVED modify/delete conflict
   (stages 1 and 2, `ls-files -u | wc -l` = 2) → refused; a deleted-side conflict resolved by `git rm` → not refused;
   `--help` on the conflicted repo still prints usage; a real fixture repo whose `.git/index` holds garbage →
   rc 4 `reason=unmerged-index-unreadable` with its exact reason text (the customer-CI shape, named in the PR body; a
   not-a-repo root cannot reach this check: the script already stops at `no-base-ref`).

### Phase 8 — Filing dry-run (ja-nc-03, re-ruled T5) plus the refusal text

1. Create `.claude/hooks/lib/filing-dry-run.sh`. Usage: `filing-dry-run.sh issue create <args…>` (no leading `gh`: the
   script prepends it, so the dry-run's own Bash text never contains `gh issue create` and is not itself gated as a
   filing). It refuses (exit 2) unless the first two words are `issue create`. It builds the command string with
   `printf '%q '`, the PreToolUse Bash envelope with `jq -n` (`tool_name`, `tool_input.command`, `cwd` = repo root,
   `hook_event_name`), sets `INCIDENTS_REPO_ROOT` to a `mktemp -d` removed by an EXIT trap, and pipes the envelope to
   exactly three hooks, each run directly as `"$CLAUDE_PROJECT_DIR"/.claude/hooks/<name>.sh` (never through `eval`):
   `guardrails.sh`, `follow-through-directive-gate.sh`, `background-poll-prefer-monitor.sh` (CTO D8, re-ruling T5:
   `pre-merge-rebase.sh` fetches, merges and pushes; `ship-operator-step-gate.sh` reads the network and names `issue
   create` only in remediation text). Containment: stub `gh`, `curl`, `doppler` and `ssh` first on PATH, a temporary
   `GH_CONFIG_DIR`, empty `GH_TOKEN`/`GITHUB_TOKEN`; refuse (exit 2) unless the built command is exactly one `gh issue
   create` statement. A drift test asserts the three-name list equals the set of non-test `.claude/hooks/*.sh` whose code
   (not only comments or remediation text) matches `issue create` and that `.claude/settings.json` registers for Bash.
   A `--hooks-dir <path>` flag is the test seam for the worst-wins rows; it changes only what this pre-check runs, never
   what the real hooks enforce. Worst decision wins (deny over ask over defer over allow). It
   prints one line: `FILING_DRYRUN verdict=allow`, or `verdict=deny|ask|defer hook=<basename> rule=<id|unknown>
   reason=<first 300 chars>`, where `rule` is read from the temp incidents ledger when the hook wrote a row (deny
   envelopes carry no rule id). Exit 0 allow, 1 deny, 3 ask or defer, 2 its own error. It never runs `gh`.
2. Create `.claude/hooks/lib/filing-dry-run.test.sh` (globbed): rows in the Guard Contract — missing `--milestone`
   (deny, `hook=guardrails.sh`), an unreadable body file (deny), no filing exit (deny), a `--label follow-through` shape
   the follow-through gate refuses (deny, `hook=follow-through-directive-gate.sh`), each valid exit shape (allow), a
   parity row that pipes the same envelope to each hook directly and compares the worst decision, a row proving the
   dry-run's own invocation text passes the same hooks, and a `gh` stub first on PATH that must never be called.
   The literal-path rule (`--body-file` with `$VAR`) is NOT a dry-run row: the caller's shell expands it before the
   script runs; it stays a checklist line.
3. `.claude/hooks/guardrails.sh`, the `--body-file unreadable` refusal: append "Write the body with the Write tool
   under the worktree (for example .soleur/runs/<run>/issue-body.md) and pass its literal absolute path." Add one
   reason-asserting row to `.claude/hooks/guardrails.test.sh`. No change to any decision.

### Phase 9 — run-health post-seal resume (ja-wf-03 + ja-te-02, re-ruled T3)

Measured at review: `--phase` writes update a phase row in place by name (`run-health-emit.sh`, the phase-row loop
after `was_sealed`), so a post-seal `--phase review` today rewrites the sealed review row.

1. RED first in `plugins/soleur/scripts/run-health-emit.test.sh`: (1) seal `completed`, then `--phase review --status
   started` → `resumes` has one entry `{opened_at, phases:[{name:"review",…}]}` and the top-level `phases[]` is
   byte-identical to its sealed value; (2) a second `--seal --status completed` sets `resumes[-1].resealed_at` (assert
   `>=` `completed_at`: timestamps have one-second resolution); (3) phases left non-terminal at the FIRST seal appear in
   a top-level `unclosed_phases`; (4) every first-seal field (`sealed`, `completed_at`, `status`, `goto_count`,
   `tally_show`, `unclosed_phases`, `phases`) is byte-identical before and after (1)+(2), and a second `--import-tally`
   changes nothing; (5) a `--phase` write after a reseal opens a second resume entry; (6) a ledger with no seal never
   gains `resumes`.
2. GREEN in `plugins/soleur/scripts/run-health-emit.sh`, Python block: when `was_sealed` and `phase` is set, write the
   phase row into `resumes[-1].phases` (opening a new entry when `resumes` is empty or `resumes[-1]` has
   `resealed_at`), never into top-level `phases`. When `was_sealed` and `--seal` and an open entry exists, set its
   `resealed_at` and touch nothing else. At the first seal, write `unclosed_phases`. No stored `seal_state` and no
   per-resume `tally_show` (T3). Keep fail-open semantics.
3. `plugins/soleur/skills/one-shot/references/run-health-schema.md`: document `resumes[]` and `unclosed_phases`, and
   add one §Seal rule sentence: "If work resumes in the same session after the seal, start it with a `--phase <x>
   --status started` write (it opens a resume entry) and seal again at the new end; the first seal's fields never
   change." Coordination with 13751-06: its later post-compaction checkpoint calls the same `--phase` write.
4. Consumer: `plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh` computes the state the
   ledger no longer stores: `sealed` true and `resumes` non-empty with the last entry open → signal
   `run_health_resumed_after_seal` (the ledger ends before the run did); last entry closed → a detail line
   `resealed=<n>` only. One row each in `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh`
   (the suite that already drives `triage-session.sh` as `TRIAGE_SUT`; there is no `triage-session.test.sh`).

### Phase 10 — Glossary (ja-gl-01, ja-gl-02 with ja-wf-01, 13751-08)

`knowledge-base/project/glossary.md`, pointer entries only, after reading `glossary-format.md`:

- **fix round** (GL-01): pointer to `risk-tier-and-fix-rounds.md` items 3-5 and `plugins/soleur/scripts/pipeline-tally.sh`
  (`fix_rounds`); _Avoid_ counting the full panel or a verification pass as a fix round, and quoting a `tally_show`
  sealed before later rounds ran (now visible as a resume entry).
- **run-time plan binding** (GL-02, lands with Phase 4 item 2): pointer to `tests/scripts/lib/jump-holder-gate.sh`
  header (`ci_key_rotation_gate … run-time binding` and `ci_key_rotation_bound`) and to item 4 of the fix-round
  reference; _Avoid_ "bound" meaning a time limit, and "binding" for a static check that only reads workflow text.
- **Lane** second sense, **Seat**, **runner-changed (degrade)** (13751-08, text as proposed; "registry ratchet" held back).

### Phase 11 — Gate-suite hermeticity row (ja-te-04 part A)

`tests/scripts/test-jump-holder-gate.sh` (not the library), ONE row (owner trim). Measured at plan review: the suite
already writes `curl`, `doppler` and `terraform` stubs into `$WORK/bin`, each logging to `EXT_LOG` and exiting 97, and
puts `$WORK/bin` first on PATH ("PATH stubs: nothing here reaches a network"). The gap is that nothing asserts it, so
an edit that drops one name from the stub loop silently reaches the real binary. The row, placed after the stub setup
and before the first gate call: for each of `curl`, `doppler`, `terraform`, `command -v <name>` resolves to
`$WORK/bin/<name>`; one assertion covering all three (the failure message names the first that does not). `MIN_CASES`
279 → 280 (it is an exact literal count), with the itemisation comment extended. Coordinate: the connector branch names the library, not this suite; re-check
`git diff origin/main...origin/feat-12867-connector-registry-pr --name-only` before committing.

### Phase 12 — Final checks

1. `python3 scripts/lint-guard-contract.py <this plan>`.
2. `python3 scripts/lint-skill-body-budget.py` (all three SKILL.md files under ceiling, headroom recorded in the PR body).
3. Each touched suite directly, then the affected gate once: `bash "${CLAUDE_PLUGIN_ROOT}/scripts/gate-or-skip.sh"`
   (the brief: "Locally run the affected suites (scripts/test-all.sh --affected); CI owns the full battery at ready").
   Do not run bare `scripts/test-all.sh`.
4. `bash scripts/pre-push-ratchet-lane.sh` on the final head; quote its `RATCHET_LANE verdict=` line in the PR body.
5. File four tracking issues through `issue-filing-checklist.md` and the new dry-run (the first real use of both):
   (a) the plugin-root freshness gate (prevention for ja-lc-02; cites the pending `go-plugin-root-freshness-gate` and
   `r13808-plugin-root-lag-in-run-health` proposals); (b) add the `git ls-files -u` refusal to `scripts/test-all.sh
   --affected` once #13763 merges; (c) a subagent deny for `plugins/soleur/hooks/operator-stage-approval.sh`, which
   still defers a headless subagent and ships to customers (an owner scope call, CTO D1); (d) the prod-write text gate's
   residuals: `git push` spellings left to the `main` rulesets, and scripts written with the Write tool (CTO D7). Each
   body states what was deferred and why (`wg-when-deferring-a-capability-create-a`). Cite all four in the PR body.
6. `shellcheck` on every new or edited `.sh`.
7. Draft PR #13883 body: `Ref #12867` (never a closing keyword), the per-id table (included / skipped with reason), the
   CTO rulings table, the four tracking issues from item 5, and the sentence "a bare `scripts/test-all.sh` run does not
   yet refuse an unmerged index". Do not mark ready.

## Files to Create

- `plugins/soleur/skills/review/scripts/seat-guard-preflight.sh`
- `plugins/soleur/skills/review/test/seat-guard-preflight.test.sh`
- `plugins/soleur/skills/review/references/seat-brief-base.md`
- `plugins/soleur/skills/review/test/seat-brief-base.test.sh`
- `plugins/soleur/skills/review/scripts/seat-stop-classify.sh`
- `plugins/soleur/skills/review/test/seat-stop-classify.test.sh`
- `plugins/soleur/skills/review/references/issue-filing-checklist.md`
- `.claude/hooks/lib/filing-dry-run.sh`
- `.claude/hooks/lib/filing-dry-run.test.sh`
- `knowledge-base/project/learnings/2026-12-09-a-terraform-only-stub-let-a-review-seat-reach-prd-doppler.md`

## Files to Edit

- `.claude/hooks/prod-write-defer-gate.sh`, `.claude/hooks/prod-write-defer-gate.test.sh`, `.claude/hooks/README.md`
- `.claude/hooks/guardrails.sh`, `.claude/hooks/guardrails.test.sh`
- `plugins/soleur/scripts/run-health-emit.sh`, `plugins/soleur/scripts/run-health-emit.test.sh`
- `plugins/soleur/skills/one-shot/references/run-health-schema.md`
- `plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh`,
  `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh`
- `plugins/soleur/scripts/affected-tests.sh`, `plugins/soleur/scripts/affected-tests.test.sh`,
  `plugins/soleur/scripts/lib/affected-tests/common.sh`, `plugins/soleur/skills/ship/references/affected-gate-contract.md`
- `plugins/soleur/scripts/seat-liveness.sh`, `plugins/soleur/test/seat-liveness.test.sh`
- `.claude/hooks/lib/incidents.sh` (the documented kind list only)
- `plugins/soleur/skills/review/SKILL.md`, `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`
- `plugins/soleur/skills/work/SKILL.md`, `plugins/soleur/skills/plan/SKILL.md`, `plugins/soleur/skills/ship/SKILL.md`
- `plugins/soleur/skills/one-shot/references/operator-constraints.md`
- `knowledge-base/project/glossary.md`
- `tests/scripts/test-jump-holder-gate.sh`
- `knowledge-base/project/learnings/2026-12-08-a-sweep-that-grows-one-pattern-per-finding-never-closes.md`
- `knowledge-base/project/learnings/2026-10-19-a-hook-deferred-bash-call-silently-ends-a-subagent-and-a-code-first-runtime-flag-needs-the-flip-map.md`
- `knowledge-base/project/learnings/2026-10-12-a-conflicted-pr-runs-no-suites-merge-dont-rebase-and-stage-before-the-ratchet-runs.md`
- `knowledge-base/engineering/architecture/decisions/ADR-249-operator-prod-writes-need-a-tty-ack-layered-with-credential-custody.md`
- `knowledge-base/engineering/architecture/decisions/ADR-339-report-only-review-seats-run-under-a-required-credential-strip-prefix.md`

Not edited (owned by in-flight PRs or out of scope): `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`,
`scripts/pre-push-ratchet-lane.sh` (T2: its scratch tree never sees the operator's index),
`tests/scripts/lib/jump-holder-gate.sh`, `AGENTS.rules.md`, any SKILL.md `description:` line.

## Open Code-Review Overlap

1 open scope-out touches these files: #4133 (follow-through(#4116): schema parity test for the `## Observability`
block, names `plugins/soleur/skills/plan/SKILL.md`). **Acknowledge:** a different concern (an Observability-block
parity test); this plan adds one tasks.md sentence to plan SKILL.md and does not touch the Observability text.

## Architecture Decision (ADR/C4)

### ADR

- **Amend ADR-249** (`## Decision` item 5, "The Claude-side backstop"): the defer gate denies, with a reason, any
  matched call whose envelope carries `agent_id` (a subagent cannot approve a defer, so a defer there silently ends it);
  the operator path still defers; the subagent check runs before the session bypass. The amendment states this is a
  liveness fix, not containment (a script written with the Write tool and then run is invisible to a text gate; `git
  push` to `main` is held by the server-side rulesets). This hook ships in this repository's `.claude/hooks/` only; customers' sessions do
  not get it, so the amendment says "this repository's sessions". Add the rejected alternative (keying on `agent_type`, which a `--agent` main session
  also sends) to `## Alternatives Considered` if the ADR has one, else to Consequences.
- **Amend ADR-339** (`## Non-goals and residuals`, new bullet "The guard must be loaded to run"): a plugin root older than
  the guard, a root pulled after session start, or a harness with no `agent_type` runs seats with no guard. From this
  commit on, the review's canary probe seat (the run-time check) and `seat-guard-preflight.sh` (a comparison of the
  loaded root's hook registrations against `origin/main`) detect it before the panel spawns, and the review aborts its
  seat phase. A session whose loaded root predates this commit is NOT covered; prevention (root freshness) is the
  tracking issue filed in Phase 12.
- No new ADR: both changes extend existing decisions without reversing them.

### C4 views

Read `knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4` and `spec.c4` for the touched elements:
the project hooks component ("Guards tool calls…", the `.claude/hooks/` set), the `reviewSeatGuard` component
(ADR-339 description), and the seat-liveness / run-health comment block. Actors/systems checked: no new external
actor, no new external system or vendor (the classifier reads local harness transcripts; the dry-run never calls
GitHub), no new container or data store (`run_health.json` gains fields in an existing gitignored file), no changed
access relationship. The `reviewSeatGuard` description stays true (the guard is unchanged; the liveness check is a
review-skill script, not a hook). Conclusion: no `.c4` edit. Backing run at work time:
`bash plugins/soleur/test/c4-count-parity.test.sh` green (no cardinality in edge prose moves: no new hook, monitor or
workflow).

## User-Brand Impact

- **If this lands broken, the user experiences:** a review that aborts on every run (a false `SEAT_GUARD_INACTIVE`), a
  subagent that can no longer report a needed production command back (a wrong deny reason), an affected gate that
  refuses a clean tree (a false `unmerged-index`), or a filing pre-check that passes what the hook then denies.
- **If this leaks, the user's data is exposed via:** a review seat running without the credential-strip guard reaches
  the operator's `gh`/Doppler credentials (the J-a incident shape). The classifier prints a tool NAME only, never
  command text, and the dry-run never runs `gh`, so neither adds a new path for a secret value.
- **Customer repos (files that ship in the plugin; `.claude/hooks/` does not ship):** `affected-tests.sh` gains an rc-4
  refusal on an unmerged or unreadable index in their CI (U-rows incl. the dubious-ownership stub);
  `seat-guard-preflight.sh` must never read INACTIVE for a repo with no `plugins/soleur/` on `origin/main`, a `master`
  default branch or no remote (P-rows; all read `reference=none`); the review's probe runs only on Claude Code, so other
  harnesses are not blocked (recorded as `seat-guard-unsupported-harness`); `seat-stop-classify.sh` must not mark an
  unfinished seat `completed` (the last-line `WROTE` rule) and must not resume a seat ended by the customer's own
  `defer` hook (`unknown` row); `seat-liveness.sh --stop-class` rejects free text (metadata-only boundary).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** the change set guards the path by which one review seat reached a
  production credential on the operator's own machine; one recurrence is a credential exposure, so the tier is
  single-user, not aggregate.

`requires_cpo_signoff: true` is set in frontmatter. CPO sign-off at plan time: the change is internal workflow
tooling with no user-facing product surface; the user-impact reviewer runs at review time per the conditional-agent
block.

## Observability

```yaml
liveness_signal:
  what: "machine lines on stdout of the session: SEAT_GUARD_ACTIVE|INACTIVE|DISABLED, CANARY denied|printed, REVIEW verdict=aborted reason=seat-guard-inactive, SEAT_STOP <class>, AFFECTED_GATE_REFUSED reason=unmerged-index, FILING_DRYRUN verdict=; incidents.jsonl rows kind=deny_subagent; run_health.json resumes and errors (seat-guard-inactive, seat-guard-disabled); seat rows stop_class"
  cadence: "per invocation (each review spawn, each gate run, each filing, each ledger write)"
  alert_target: "the session lead and the operator reading the session; triage-session.sh signal run_health_resumed_after_seal"
  configured_in: "plugins/soleur/skills/review/scripts/seat-guard-preflight.sh, plugins/soleur/skills/review/scripts/seat-stop-classify.sh, plugins/soleur/scripts/affected-tests.sh, plugins/soleur/scripts/seat-liveness.sh, .claude/hooks/lib/filing-dry-run.sh, .claude/hooks/prod-write-defer-gate.sh, plugins/soleur/scripts/run-health-emit.sh"
error_reporting:
  destination: "Layer 7 (plugin code on the operator's or a customer's self-hosted CLI): stdout/stderr machine lines in the session transcript plus the local .claude/logs incidents ledger; no network egress by design (ADR-339 NO EGRESS)"
  fail_loud: "preflight exits 1 and the review prints REVIEW verdict=aborted; the gate exits 4; the dry-run exits 1 or 3; the defer gate's subagent branch fails closed on an unreadable agent_id"
failure_modes:
  - mode: "seat guard not loaded (stale plugin root, session-start snapshot, harness without agent_type)"
    detection: "canary probe seat reply CANARY printed before the panel spawns; seat-guard-preflight.sh SEAT_GUARD_INACTIVE; per-seat canary reply reason=seat-guard-inactive"
    alert_route: "REVIEW verdict=aborted line plus a run_health error and one operator sentence"
  - mode: "a seat ended by a remaining defer hook (operator-stage-approval.sh headless, or a customer hook)"
    detection: "SEAT_STOP hook-deferred; seat row stop_class=hook-deferred"
    alert_route: "an operator hold naming the deferred tool; the seat is never resumed"
  - mode: "a faked kill switch or a probe seat that lies"
    detection: "seat-stop-classify.sh --canary reads the probe transcript; DISABLED plus CANARY denied aborts reason=kill-switch-mismatch"
    alert_route: "REVIEW verdict=aborted line plus a run_health error"
  - mode: "subagent defer would end a seat silently"
    detection: "deny envelope reason returned to the subagent; incidents row kind=deny_subagent"
    alert_route: "the subagent's own report; rule-metrics aggregation of deny rows"
  - mode: "census suite run on a half-merged index"
    detection: "AFFECTED_GATE_REFUSED reason=unmerged-index (affected gate only; bare test-all.sh not yet covered, tracked)"
    alert_route: "the gate's verdict line in the session"
  - mode: "work done after the run-health seal is invisible"
    detection: "run_health.json resumes[] with an open last entry; triage signal run_health_resumed_after_seal"
    alert_route: "session-retrospective triage output"
logs:
  where: "session transcript; .claude/logs incidents ledger (defer gate); .soleur/runs/<run>/run_health.json"
  retention: "transcripts per the harness; incidents ledger per log-rotation.sh; run dirs per seat-liveness cleanup TTL and cleanup-merged"
discoverability_test:
  command: "bash plugins/soleur/skills/review/scripts/seat-guard-preflight.sh --loaded-root plugins/soleur"
  expected_output: "SEAT_GUARD_ACTIVE or SEAT_GUARD_INACTIVE or SEAT_GUARD_DISABLED"
```

## Guard Contract

### Guard 1 — prod-write defer gate: subagent deny

**Property.** No matched prod-write call from a subagent ends in `defer` or passes on the session bypass; it ends in `deny` with a reason that offers no other spelling, and no top-level call changes decision except the newly matched terraform and doppler spellings. This is a liveness fix, not containment: a script the agent writes and then runs is invisible to any text gate.

**Assembly.** The single decision chokepoint after a TARGETS match in `prod-write-defer-gate.sh`: the bypass arm, the dry-run arm and the enforce arm of the mode `case`, for all four rule ids (including the operator-ack rule reached through `opack_verdict`); the self-fault deny paths are separate exits that already deny.

**Mutation matrix.**

| Mutation | Expected red row |
|---|---|
| Delete the subagent branch in the enforce arm | S1, S3, S9 (defer returned) |
| Key the branch on `agent_type` instead of `agent_id` | S5 (a `--agent` main session denied) |
| Apply the branch only to the terraform rule (second member after a compliant first) | S3, S8, S9 |
| Treat a non-string `agent_id` as absent | S6 |
| Emit `deny-subagent` as the event type | S4 (event_type must be `deny`, kind `deny_subagent`) |
| Move the subagent check before the TARGETS loop (dispatch) | S10 (non-matching subagent call denied) |
| Put the subagent check after the bypass block | S11 (bypassed session lets a subagent through) |
| Revert the terraform pattern widening | the `-chdir=infra apply` row |
| Revert the doppler `--config=prd` / `DOPPLER_CONFIG=` widening (second member) | the `DOPPLER_CONFIG=prd` row |
| Omit `OPACK_DECIDED=1` in the subagent branch | S8 (two JSON documents on stdout) |
| Treat a failed `jq` read as "no agent_id" | S6c (defer returned) |
| Treat `agent_id: ""` as a subagent | S6b (top-level call denied) |
| Put the Write-tool advice back into the deny reason | S1 (reason must not contain `Write tool`) |

**Harness rows.** `make_payload` takes no `agent_id` argument; the suite adds it with a `jq` filter on the built payload. Remove that `jq` step → S1 must go red (the suite proves it builds a subagent envelope). Must-PASS non-canonical input: a top-level envelope with an unrelated extra key (`agent_type` only) still defers (S5).

### Guard 2 — seat-guard liveness (preflight plus canary probe)

**Property.** No review panel seat is spawned unless the session's loaded hook set denies an unprefixed Bash call from an in-scope seat (the probe's `CANARY denied`), and the preflight reports a loaded root that lacks the guard, or lacks any hook `origin/main` registers, as `SEAT_GUARD_INACTIVE` with a non-zero exit.

**Assembly.** The preflight's `--loaded-root` `hooks/hooks.json` (every `PreToolUse` entry, every `hooks[].command`, compared by script basename); the reference read by `git show origin/main:plugins/soleur/hooks/hooks.json`; `SOLEUR_DISABLE_REVIEW_SEAT_GUARD`; the lead's parse of the preflight line and rc; the probe seat's brief and its `output_file` transcript read by `seat-stop-classify.sh --canary` (never its reply); the copy-selection rule (origin/main blob in this repo, decided by the remote URL; the loaded copy elsewhere; never the worktree copy); the review SKILL.md bullet that orders preflight, probe, panel.

**Mutation matrix.**

| Mutation | Expected red row |
|---|---|
| Check only that `review-seat-guard.sh` exists, not its registration | P2 (file present, unregistered → INACTIVE reason=unregistered) |
| Accept the first `PreToolUse` entry only (second member after a compliant first) | P3 (guard registered as the second PreToolUse entry → ACTIVE) |
| Exit 0 on a `jq` parse failure | P4 (unreadable hooks.json → INACTIVE) |
| Compare against the worktree file instead of `origin/main` | P5 (a branch-only new hook → must stay ACTIVE) |
| Compare full command strings instead of basenames | P6 (`${SOLEUR_PLUGIN_ROOT}` spelling → must stay ACTIVE) |
| Skip the comparison | P7 (loaded root missing a hook `origin/main` registers → INACTIVE reason=stale-root) |
| Short-circuit before any check (always ACTIVE) | P1 (missing hooks.json → INACTIVE) |
| Treat a failed `git show` as a stale root | P8 (`origin/main` exists without `plugins/soleur/hooks/hooks.json` → ACTIVE reference=none) |
| Accept an empty `--loaded-root` | P9 (→ INACTIVE reason=no-loaded-root) |

**Harness rows.** Every output line carries `loaded=<path>` (INACTIVE lines too), and each row asserts the fixture's `--loaded-root` path appears there (the suite tests the fixture it built, not the live root). Every row runs with `GIT_DIR`, `GIT_WORK_TREE` and the other `GIT_*` variables unset (the #7833 tripwire `affected-tests.test.sh` already carries), or `git show origin/main` can read the real repo and the reference rows pass vacuously. Must-INACTIVE shapes beyond the matrix: the guard registered only under `PostToolUse`; registered under `PreToolUse` with a non-Bash matcher (`Write|Edit`). Must-ACTIVE: the kill switch set to `0`. Must-PASS non-canonical: no `origin/main` ref → `SEAT_GUARD_ACTIVE … reference=none`. The probe is not unit-testable (it needs the harness); its wiring is pinned by the `seat-brief-base.test.sh` canary lines and by a whole-line pin of the "Only `CANARY denied` lets the panel spawn" sentence in the review SKILL.md bullet.

### Guard 3 — seat-brief-base pin (ja-te-04 part B)

**Property.** The template every seat brief copies keeps each safety line whole and exactly once.

**Assembly.** `plugins/soleur/skills/review/references/seat-brief-base.md`, every numbered item; the pinned lines: canary call, canary NO-prefix exception clause, abort reply, prefix rule, prod-write-verb rule, output bound.

**Mutation matrix.**

| Mutation | Expected red row |
|---|---|
| Comment out the canary line (`<!-- … -->`) | canary whole-line pin |
| Duplicate the prefix rule line with an edited copy | exactly-once count |
| Delete item 4 (output bound) | item cardinality + output-bound pin |
| Indent-neuter the abort reply into a code span inside prose | abort-reply whole-line pin |

**Harness rows.** Point the suite at an empty file → every pin red (not a vacuous pass). Must-PASS: the same template with trailing whitespace on a pinned line passes (indent and trailing space stripped).

### Guard 4 — unmerged-index refusal at the affected gate

**Property.** `affected-tests.sh` never runs suites while the index holds an unmerged entry, and runs normally on the same tree once it is staged.

**Assembly.** The inline `git -C "$ROOT" ls-files -u` check after argument parsing in `affected-tests.sh`; `finish()` and its remedy `case` in `lib/affected-tests/common.sh`; the rc-4 reason list in `affected-gate-contract.md`.

**Mutation matrix.**

| Mutation | Expected red row |
|---|---|
| Delete the check | U1 (conflicted fixture → rc 4 reason=unmerged-index) |
| Use `git status --porcelain` filtered to `^UU` (misses add/add `AA` and modify/delete `UD`/`DU`) | U2 (add/add) and U2b (unresolved modify/delete) |
| Treat a failing `git` call as "no unmerged paths" | U3 (garbage `.git/index` → rc 4 reason=unmerged-index-unreadable) |
| Refuse when `MERGE_HEAD` exists with everything staged | U4 control (staged merge must not be refused on this reason) |
| Place the check before argument parsing | U5 (`--help` on a conflicted fixture prints usage) |
| Drop the remedy arm from `finish()` | U1 (the line must name `git ls-files -u`) |

**Harness rows.** Assert the fixture really has stages 1/2/3 (`git ls-files -u | wc -l` = 3) before the refusal rows. Must-PASS non-canonical: a conflicted file resolved by `git rm` (deleted side) passes after staging.

### Guard 5 — jump-holder gate suite hermeticity (ja-te-04 part A)

**Property.** Every external client the gate can call (`curl`, `doppler`, `terraform`) resolves to the suite's own logging stub before the first gate call, so no gate mode the suite drives can reach a real binary.

**Assembly.** The stub loop in `tests/scripts/test-jump-holder-gate.sh` ("PATH stubs: nothing here reaches a network"), the later `terraform` override, the `PATH` export that puts `$WORK/bin` first, and the one new resolution row placed before the first gate call.

**Mutation matrix.**

| Mutation | Expected red row |
|---|---|
| Drop `doppler` from the stub loop | H1 (names `doppler`) |
| Drop `curl` from the stub loop (second member after a compliant first) | H1 (names `curl`) |
| Append `$WORK/bin` to PATH instead of prepending it | H1 (resolves to the system binary) |
| Delete the later `terraform` override and the loop's `terraform` | H1 (names `terraform`) |

**Harness rows.** The row compares against the literal `$WORK/bin/<name>` path, not `command -v` succeeding, so a host with no real `doppler` cannot make it pass vacuously. Must-PASS: the unmodified suite reports exactly 280 assertions.

### Guard 6 — filing dry-run parity

**Property.** For an `issue create` argv, the dry-run's verdict equals the worst decision the filing hooks (`guardrails.sh`, `follow-through-directive-gate.sh`, `background-poll-prefer-monitor.sh`) return for `gh issue create <argv>`, and the dry-run never runs `gh`, reaches the network, or writes the real incidents ledger.

**Assembly.** The fixed three-name hook list and its drift test against `.claude/settings.json` plus the hook sources; the one-statement refusal; the stub PATH, temp `GH_CONFIG_DIR` and empty tokens; the envelope builder; the per-hook direct invocation; the worst-wins fold; the verdict parser; the `rule=` read from the temp `INCIDENTS_REPO_ROOT` ledger.

**Mutation matrix.**

| Mutation | Expected red row |
|---|---|
| Drop `follow-through-directive-gate.sh` from the list | D-follow (follow-through gate deny must surface) and the drift test |
| Add `pre-merge-rebase.sh` to the list | the drift test (the list must equal the filing-hook set) |
| Drop the stub PATH | D-net (a `curl`/`gh` sentinel stub must stay unwritten; the real binaries are never reached) |
| Accept `gh issue create … && echo x` | D-onestmt (rc 2) |
| Keep the first hook's decision instead of the worst (second member after a compliant first) | D-follow |
| Parse only `deny` (an `ask` reads as allow) | D-ask (a `--hooks-dir` fixture whose two stub hooks return allow then ask → rc 3, `verdict=ask`) |
| Drop `INCIDENTS_REPO_ROOT` | D-ledger (run with a fixture repo root as `cwd`; that root's ledger gains a row) |
| Join argv with spaces instead of `printf '%q '` (a body-file path with a space) | D-space (expected `allow`, compared with a HAND-WRITTEN quoted command piped to the hooks, never the dry-run's own builder) |
| Accept argv not starting `issue create` | D-scope (rc 2) |
| Exit 0 on deny | D-milestone rc |

**Harness rows.** A `gh` stub first on PATH that writes a sentinel → assert absent after every row. The parity row pipes each envelope to every listed hook directly and compares. Must-PASS non-canonical: a `--label meta/machinery,type/bug` comma form allows; the dry-run's own invocation text passes the same hooks.

## Test Scenarios

The Guard Contract rows above, plus:

- Seat-stop classifier: one fixture per class; precedence (a `completed` marker wins over a trailing hook deny; a
  final text lacking both markers after `end_turn` is `end-turn-empty`); an unrecognised record shape → `unknown
  reason=unrecognised`, never `end-turn-empty`; a symlinked `output_file`; a missing file → `unknown
  reason=no-transcript`; the output line never contains command text.
- seat-liveness: `--stop-class` enum enforced, a free-text value rejected, `stop_class_count` increments on a repeat,
  `completed` marks the row terminal.
- run-health: rows (1)-(6) of Phase 9; triage-session rows for the open-resume signal and the `resealed=` detail.
- guardrails: the new body-file refusal text row.
- Count literals the extended suites pin (update each with its comment, from the real count after the rows land):
  `run-health-emit.test.sh` (`passes -eq 36`), `seat-liveness.test.sh` (`print_results 48`),
  `prod-write-defer-gate.test.sh` (anti-vacuity floor 218), `tests/scripts/test-jump-holder-gate.sh` (`MIN_CASES` 279
  → 280), plus whatever literal `affected-tests.test.sh`, `proposal-queue.test.sh` and `guardrails.test.sh` carry.
- Skill text: `python3 scripts/lint-skill-body-budget.py` green; `bun test plugins/soleur/test/review-tier-parity.test.ts`
  and `bash plugins/soleur/test/ship-battery-owed.test.sh` (T21 pins operator-constraints item 5) green.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "ja-gl-01" | Phase 10 | mapped |
| 2 | "ja-gl-02 (only together with ja-wf-01)" | Phase 10 + Phase 4 item 2 | mapped |
| 3 | "ja-lc-02 (root cause rewritten: the existing review-seat-guard.sh / ADR-339 credential-strip guard was inactive in that session; find out why and make that condition fail loudly)" | Research Insights (measured cause), Phase 2 | mapped |
| 4 | "ja-nc-01 with ja-sk-03" | Phase 3, Phase 6 item 1 | mapped |
| 5 | "ja-nc-03 (fold issue-filing-contract-one-checklist and rule-literal-body-file-issue-create into it)" | Phase 6 items 1-3, Phase 8 | mapped |
| 6 | "ja-og-02 (home: review SKILL.md seat section)" | Phase 6 item 1 (bullet), Phase 4 item 7 (procedure) | mapped |
| 7 | "ja-sk-01 (cite the ADR-339 prefix, drop item 4)" | Phase 2 items 3-4, Phase 4 item 6 | mapped |
| 8 | "ja-sk-02 + ja-wf-01 as one combined edit (also absorbs fix-round-class-ledger, and the rejected ja-og-01 and ja-lc-03 content as amendments to the existing 2026-12-08 sweep learning)" | Phase 4 items 1-4, Phase 5 item 1 | mapped |
| 9 | "ja-sk-04 + ja-te-03 (retarget to one guard at the test-all / ratchet-lane entry)" | Phase 6 item 4, Phase 7, Phase 12 item 5(b) | mapped (relocated, CTO T2) |
| 10 | "ja-sk-05 (one edit with ag-ci-reliance-discloses-skipped-ratchets)" | Phase 6 item 6 | mapped |
| 11 | "ja-sk-06" | Phase 4 item 5 | mapped |
| 12 | "ja-te-01 + ja-wf-02 (prod-write defer gate denies with a reason for a subagent caller)" | Phase 1 | mapped |
| 13 | "ja-te-02 + ja-wf-03 (coordinate with 13751-06)" | Phase 9 | mapped |
| 14 | "ja-te-04 (one hermeticity row; part B only with ja-sk-01)" | Phase 11 (part A), Phase 2 item 4 (part B) | mapped |
| 15 | "ja-wf-04 (changes 1-2 only; change 3 goes into 13751-01)" | Phase 6 items 4-5 | mapped |
| 16 | "add a recurrence line to the 2026-10-19 hook-deferred-bash learning (ja-lc-01) and to the 2026-10-12 conflicted-PR learning (ja-lc-04)" | Phase 5 items 2-3 | mapped |
| 17 | "Other entries in `proposal-queue.sh list --status approved` that edit the SAME files … Include those only when they are small; list each included or skipped id with a one-line reason in the plan" | Research Insights table; Phase 10 (13751-08) | mapped |
| 18 | "Locally run the affected suites (scripts/test-all.sh --affected); CI owns the full battery at ready" | Phase 12 item 3 | mapped |
| 19 | "Skill description budget: if any SKILL.md `description:` changes, run the plan skill's budget check" | no `description:` change planned (Research Insights, Budgets) | mapped |

Note on ask 9: the one check lands at the affected gate's entry now; the `test-all.sh` entry is owned by #13763 and
gets the same line after it merges (tracking issue); the ratchet lane never sees the operator's index (CTO ruling T2).

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phases 1-11 | asks 1-17 rows above | asked |
| `seat-guard-preflight.sh` + canary probe seat + per-seat canary | "make that condition fail loudly" (ask 3) | asked |
| `seat-liveness.sh --stop-class` | "Seat rows are updated to a terminal classification … NC-01 supplies the classification" (ja-wf-03 item 3, in ask 13) | asked |
| Two tracking issues (root freshness; `test-all.sh` refusal after #13763) | — | inferred — justification: `wg-when-deferring-a-capability-create-a`; both are deferrals this plan names |
| ADR-249 / ADR-339 amendments | — | inferred — justification: plan Phase 2.10 makes the ADR edit a deliverable when a change extends an existing ADR's decision (defer → deny for subagents; the guard's liveness residual) |
| triage-session.sh signal | — | inferred — justification: without a reader the new `resumes` field is write-only (CTO risk note); the 13751-06 coordination ask needs the field consumed |
| guardrails.sh refusal text | "the unreadable-path refusal names the run directory as a known-readable location" (issue-filing-contract-one-checklist, folded by ask 5) | asked |
| affected-gate-contract.md reason list | — | inferred — justification: the rc 4 reason union gains a member; consumers read the contract doc (`cq-union-widening-grep-three-patterns`) |
| ship SKILL.md link | "one filing checklist linked from work, ship and review" (issue-filing-contract-one-checklist, folded by ask 5) | asked |

### Split Assessment

- Subsystems touched: 6 — `plugins/soleur/skills/`, `plugins/soleur/scripts/`, `.claude/hooks/`, `scripts/`, `tests/scripts/`, `knowledge-base/`
- Planned files: 10 created + 34 edited = 44 | Estimated changed lines: about 1,300 (after the plan-review cuts)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines — all three exceeded
- Recommendation: single PR — owner decision 2026-12-10 ("ONE bundled PR … one merge-queue cycle for the backlog"); the
  phases are independent commits so review can read them one at a time.

## Acceptance Criteria

1. Every in-scope id maps to a landed change, verified by a content anchor (`git grep -n '<anchor>' HEAD -- <file>`):
   `deny_subagent` in `prod-write-defer-gate.sh`; `SEAT_GUARD_INACTIVE` in `seat-guard-preflight.sh`;
   `SEAT_GUARD_CANARY` in `seat-brief-base.md`; `CANARY denied` in review `SKILL.md`; `SEAT_STOP` in
   `seat-stop-classify.sh` with `--canary` and `--cred-reach`; `--stop-class` in `seat-liveness.sh`; `run-time-binding=` and `NARROWS` in
   `risk-tier-and-fix-rounds.md`; `resumes` and `unclosed_phases` in `run-health-emit.sh`;
   `run_health_resumed_after_seal` in `triage-session.sh`; `unmerged-index` in `affected-tests.sh`; `FILING_DRYRUN` in
   `filing-dry-run.sh`; `**fix round**:`,
   `**run-time plan binding**:`, `**Seat**:`, `**runner-changed (degrade)**:` in the glossary; `## Recurrence — 2026-12-09`
   in both learnings; `## Amendment — 2026-12-10` in the 2026-12-08 learning.
2. Each new or extended suite was seen RED on the unfixed code before the fix (recorded per phase in the commit
   message), then GREEN; each Guard Contract mutation row was applied once and drove its named row red.
3. `python3 scripts/lint-skill-body-budget.py` exits 0; review SKILL.md net byte delta ≤ 0 against the merge base; every
   SKILL.md the diff grows keeps at least 50 bytes under its ceiling (merge-queue headroom).
4. `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-10-chore-ja-retro-proposals-bundle-plan.md` exits 0.
5. `git diff --name-only "$(git merge-base origin/main HEAD)" HEAD` contains none of `scripts/test-all.sh`,
   `scripts/lib/test-affected-paths.sh`, `scripts/pre-push-ratchet-lane.sh`, `tests/scripts/lib/jump-holder-gate.sh`,
   `AGENTS.rules.md`, and no SKILL.md `description:` line changed
   (`git diff origin/main...HEAD -- 'plugins/soleur/skills/*/SKILL.md' | grep -c '^[-+]description:'` prints 0).
6. The affected gate ran once via `gate-or-skip.sh` and its `AFFECTED_GATE` line is quoted in the PR body; the ratchet
   lane's `RATCHET_LANE verdict=` line on the final head is quoted too.
7. PR #13883 stays draft; its body says `Ref #12867` and contains no closing keyword for #12867.
8. The four Phase 12 tracking issues exist (`gh issue view <N> --json state` reads `OPEN`) and are cited in the PR body.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings F2, F5 and T1-T5 (T1-T3 and T5 supersede F1, F3, F4 and F6) recorded in `specs/feat-one-shot-ja-retro-proposals-bundle/decision-challenges.md`.
Internal workflow tooling (hooks, review/work/plan skills, run ledger, glossary). No product, marketing, legal, finance,
sales, operations or support surface: no UI file, no user-facing copy, no new vendor, no regulated data.

GDPR gate (Phase 2.7): not triggered — no schema, migration, auth or API surface; the classifier reads the operator's
local harness transcripts and emits one metadata line (class, agent id, tool name; no command text) to the local session, with no LLM or external call.
Infrastructure (Phase 2.8): no new infrastructure. Encryption posture (Phase 2.11): no new store or connection.

## Sharp Edges

- review SKILL.md has 5 bytes of budget: measure every edit; the ceiling cannot be raised in this PR. Named fallback if
  the pointer swaps do not free enough: move the "A long-running seat…" bullet's remaining prose wholly into the
  §Briefing reference and keep a one-line pointer.
- The dry-run's own Bash text must not contain `gh issue create` (it takes `issue create …` and prepends `gh`), or
  the filing hooks gate the pre-check itself.
- The canary probe seat is the only check that sees the session's LOADED hooks; the preflight reads files. Do not
  let a review proceed on preflight ACTIVE alone.
- A deny reason is read at the moment of a real attempted write: it must never explain another spelling of the
  command (that is a bypass recipe). Fixture advice lives in the brief only.
- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will
  fail `deepen-plan` Phase 4.6.
- `ship-battery-owed.test.sh` T21 pins exactly one backticked token line in operator-constraints item 5.
- New suites go only in `SUITE_GLOBS` directories, so no `scripts/test-all.sh` registration edit is needed; run
  `bash scripts/lint-orphan-test-suites.sh` to confirm.
- The canary must never run in a fix-agent brief or a `guard-scope: no` seat: outside the guard's scope it would
  always print and abort a healthy review. Inside the scope, brief item 2 states the canary is the one unprefixed call;
  a seat that prefixes the canary prints it while the guard works.
- The connector branch may later edit `tests/scripts/test-jump-holder-gate.sh`; re-check its file list before Phase 11's commit.
