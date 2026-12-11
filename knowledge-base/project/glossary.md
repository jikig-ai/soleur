---
last_reviewed: 2026-12-10
review_cadence: biannual
---

# Project Glossary

The words this repository's skills and agents hand to each other, and the file that settles each one.
An agent reads this before it commits a word that names a concept — in a brainstorm, a plan, a spec,
an ADR or a digest — so that two sessions a month apart mean the same thing by the same noun.

Every entry is a **pointer**. The body names the file that owns the meaning and gives its path; it
does not restate the definition, because a second copy of a definition is a second thing that can go
stale. Follow the pointer when the detail matters.

## What this file is not

- Not `plugins/soleur/docs/pages/glossary.njk`. That is the **public** marketing glossary: category
  terms, written for someone deciding whether to use Soleur, and a Nunjucks template rather than
  readable text. A rendered-page guard floors it at eight term definitions, which bounds it from
  BELOW only — nothing rejects an addition, so "don't put internal nouns there" is a discipline this
  file states, not a guarantee the guard provides.
- Not `knowledge-base/marketing/brand-guide.md`. Its `## Voice` section owns the **founder-facing** register — the words
  the founder reads, and the jargon those words replace.

This file is neither of those. It is machinery vocabulary for the agent that loads it at decision
time, and a word the founder should ever see belongs in the brand guide instead. The full contract —
entry shape, the pointer rule, and what to do when the word you need is missing — is
`plugins/soleur/skills/kb-glossary/references/glossary-format.md`.

## What earns an entry

All four, or it is a candidate rather than an entry:

1. The word appears in at least three skill or agent definitions an agent reads while deciding.
2. Some file already settles it, and that file is worth pointing at. If nothing does, write the
   definer first.
3. Two honest readings send an agent down different paths, and the difference reaches a committed
   file. Name that wrong commit, or the ambiguity is only aesthetic.
4. It is not founder-facing.

## Terms

**Register**:
Four senses here, and they do not share a file. Disambiguate before using the word bare.

- _Compliance artifact_ — a counsel-reviewed record with an inclusion predicate, one per obligation:
  the seven files matching `knowledge-base/legal/*-register.md`, plus
  `knowledge-base/engineering/architecture/nfr-register.md`. This is the dominant local sense and the
  reason the word is not available for anything new.
- _Domain-model record_ — the entity and business-rule tables in
  `knowledge-base/engineering/architecture/domain-model.md`, whose drift against the code is checked
  by `plugins/soleur/skills/preflight/SKILL.md` §Check 11: Domain-Model Register Drift.
- _Prose voice_ — how a message is pitched to its reader, defined once in
  `plugins/soleur/skills/operator-digest/SKILL.md` §Register (how to write) and reused by
  `plugins/soleur/skills/operator-rephrase/SKILL.md`.
- _The verb_ — to enter something into an existing register, or to declare a component to a manifest
  (a skill into the docs categories, a flag into the runtime map). Always say which one. This sense
  alone has **no definer to point at**, which by this file's own criterion 2 would make it a
  candidate rather than an entry. It is carried anyway, and deliberately: it is listed here to be
  ruled OUT when the bare word is encountered, and a sense that exists only to be excluded needs no
  definer. If the verb ever acquires a contract worth citing, that path replaces this note.

_Avoid_: "register" and "store" as names for the record of concepts that were considered and
declined — that artifact is **the no-list** in prose and the **rejected-concepts record** where a
formal noun is needed. Both banned synonyms collapse back into the compliance sense above, and the
shortened form of either is exactly the word this entry exists to protect.

**Lane**:
Two senses; say which one.

- _Domain lane_ — a pre-declared route through a fan-out, chosen from the request rather than
  negotiated: the domain rows and their matching signals in
  `plugins/soleur/skills/brainstorm/references/brainstorm-domain-config.md` §Lane Inference.
  Inference picks the lane; it does not invent one.
- _Ratchet lane_ — the fast pre-ready net of cheap repo-global ratchets: the header of
  `scripts/pre-push-ratchet-lane.sh`, consumed before `gh pr ready` in
  `plugins/soleur/skills/ship/references/ready-run-wait.md`. Not the merge gate (ADR-183).

_Avoid_: calling the ratchet lane "the battery". The battery is a `scripts/test-all.sh` run —
affected by default, full on a runner-changed degrade or `--full` (the runner's `--help`, Modes);
the lane is a different, much smaller thing.

**Shard**:
A registered slice of the test corpus that the runner can execute on its own — a `TEST_GROUP` whose
suite list is fixed, partitioned across CI legs by `SCRIPTS_SHARD=k/N`. Defined by the runner itself,
`scripts/test-all.sh` (§Shard partition), and consumed by
`plugins/soleur/skills/work/SKILL.md` §Touched-Shard Exit Gate, which is what makes "run your touched
shards" a bounded instruction.

_Avoid_: using it for a slice of implementation work handed to one agent. That reading turns "the
shards are green" into a claim about delegates finishing rather than suites passing, and the two are
independently false. Name the delegate and the files instead.

**Ratchet**:
A pinned number that may only move in the direction that reduces it, read from the merge base so a
diff cannot raise its own limit. `scripts/lint-skill-body-budget.py` carries the canonical statement
in its module docstring — the ceiling rows, why the base and not the working tree, and _one-sided by
design_. A guard that reds when a count falls is not a ratchet; it is a pin.

**Plugin root**:
Settled by the "Plugin root in this file" header of
`plugins/soleur/skills/ship/references/ready-run-wait.md` (in this repository it is the main checkout's
`plugins/soleur`), with the repository-suite sentence of that file's "Run the heavy guards by name"
bullet for what it does not govern; ADR-179 for why a checked-out tree never supplies it.
_Avoid_: calling `<worktree>/plugins/soleur` the plugin root, and repointing the root at the worktree
to run a repository suite — PR #13884 needed a corrective commit (`c7ab39d9c4` on its branch, squash
`cf166524f6` on main) after the plugin root's copy of a suite passed a tree it never read.

**Seat**:
One reviewer's slot in a review panel or fix round. A seat's registry leaf name and its spawnable
agent id are not interchangeable, and some seats have no agent id at all;
`plugins/soleur/skills/review/scripts/fix-round-seats.sh` (header, "LEAF→SPAWNABLE-ID MAPPING IS NOT
UNIFORM") settles which is which; the Review-Evidence `seats=` field is specified in
`plugins/soleur/skills/review/references/review-evidence-comment.md`.
_Avoid_: writing a seat list from the planned roster or from memory; derive it from the seats that
returned output.

**runner-changed (degrade)**:
The affected-tests fallback that turns a selected run of `scripts/test-all.sh --affected` into a full
run because the diff edits the runner or the edge index. Defined in `scripts/lib/test-affected-paths.sh`
(header, SELF-INCLUSION, with the registration-only exception, ADR-242 decision 20); the expected
duration is stated in the degrade banner (`scripts/test-all.sh --help`, RUNNER EDITS).
_Avoid_: "the battery failed" for a run killed after a full degrade; say the full gate did not finish
and name the suites that never started.

**WORM**:
Write-once-read-many, in two distinct local shapes:

- _Retention floor on object storage_ — bucket lock rules that forbid deletion for a stated minimum
  period, described in
  `knowledge-base/engineering/operations/runbooks/cla-signature-evidence-retrieval.md`.
- _Append-only rows in Postgres_ — tables whose update and delete paths are refused by triggers, with
  erasure handled by anonymising rather than deleting. See
  `knowledge-base/engineering/architecture/domain-model.md` §Business Rules; the flag and role skills
  mean this sense when they require an audit row appended **before** the mutation.

_Avoid_: calling an append-only markdown log WORM. Nothing enforces it there, and an instruction to
"write a WORM audit" is an instruction to call the audit path that refuses overwrites, not to add a
line to a file.

**Soak**:
An observation window after a deploy, during which a close criterion is not yet decidable — "still
zero after seven days" rather than "zero now". The gate that detects a declared soak and the
enrollment it requires are in `plugins/soleur/skills/ship/SKILL.md` §Soak-Gated Follow-Through
Enrollment Gate, over the convention in
`knowledge-base/engineering/operations/runbooks/followthrough-convention.md`. A soak that relies on
somebody remembering to look is not a soak.

**Rung**:
One ordered step of a named fallback ladder — and the entry is the instruction, not a definition:
**name the ladder**. The ladders differ, so a bare "rung 5" resolves to nothing:
`plugins/soleur/skills/reproduce-bug/SKILL.md` numbers ten ways to build a reproduction loop, from a
failing test to a scripted browser session; `plugins/soleur/skills/operator-bootstrap/SKILL.md` climbs credential sources
and ends at a prompt; `plugins/soleur/skills/compound/SKILL.md` steps a rule through trim, migrate
and retire. Write "rung 4 of the reproduction ladder", never "rung 4".

**Run**:
A black-box, trigger-to-finish execution — a GHA workflow run, an Inngest execution, or an
agent session — that never waits on a human mid-flight. Definer:
`knowledge-base/engineering/architecture/factory-map.md` §Vocabulary map. The re-entry
contract (an `action-required` issue, or `message_user` stalling the session as the defer)
is what makes "never waits" survivable.

_Avoid_: "session" when meaning the black-box execution — a session is one possible
runner-context, not the unit of work.

**Trigger**:
What fires a task — a cron tick, a `workflow_dispatch`, a label or event, an upstream run,
or an armed reminder check. Definer:
`knowledge-base/engineering/architecture/factory-map.md` §Vocabulary map.

**Runner**:
The disposable execution surface a run lands on — a GHA runner VM, a Devin cloud container,
a git worktree, or the agent bwrap sandbox. Definer:
`knowledge-base/engineering/architecture/factory-map.md` §Vocabulary map.

_Avoid_: "server", "host", "box" — those name infrastructure, not the disposable surface
the orchestrator allocates. "sandbox" names the bwrap surface specifically: A runner, not
THE runner.

**Task**:
A defined-once, run-many-times autonomous unit — a skill (`soleur:<skill>`), a
`scheduled-*.yml` workflow, or an Inngest `cron-*`/`oneshot-*` function. Definer:
`knowledge-base/engineering/architecture/factory-map.md` §Vocabulary map; Soleur splits the
peer single "task" across two substrates — GHA cron for pure-GH ops, Inngest for
secret/server-side work (`schedule` Step 0 routes). Every NEW task answers the six
task-design questions at design time (factory-map §The six task-design questions).

_Avoid_: "cron job" — name the substrate; the two creation paths carry different secret
access.

**ci-is-the-gate token**:
The one machine-read operator constraint that stands down the local test battery. Defined in
`plugins/soleur/skills/one-shot/references/operator-constraints.md` item 3 (writers: items 1 and 5);
read by `plugins/soleur/skills/ship/scripts/battery-owed.sh` (OPERATOR INTENT header).
_Avoid_: treating a typed "rely on CI" sentence as in force before `battery-owed.sh --token-only`
reads the written line (SKIPPABLE, or OWED naming `operator ci-is-the-gate set` on an infra diff).

**Paused: / Blocked: label**:
The closing sentence that marks a legitimate stop. Defined in
`plugins/soleur/hooks/unkept-promise-hook.sh` (header, VOCABULARY), whose block reason (`REASON=`,
item (a)) settles which waits are legitimate; used in one-shot, work, ship
(`plugins/soleur/skills/ship/references/operator-holds.md`) and brainstorm-techniques. The
seat-wait closing form is in `plugins/soleur/skills/review/SKILL.md` (the report-only seat rule).
_Avoid_: reading a wait on the session's own background agents or review seats as not a legitimate
stop (#13391).

**fix round**:
One report-only seat spawn over the fix diff since the panel snapshot, after the full panel. Defined in
`plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` §Fix-commit targeted round,
items 3-5 (a fix made after the verification pass is the next round, and the third escalates); counted
by `plugins/soleur/scripts/pipeline-tally.sh` (`fix_rounds`).
_Avoid_: counting the full panel or a verification pass as a fix round; quoting a `tally_show` sealed
before later rounds ran (a later round now shows as a `resumes` entry in `run_health.json`).

**run-time plan binding**:
The gate grades the saved plan by running the real tool on it and records a digest; a bound step
directly before the apply refuses unless the same file still has that digest. Defined in
`tests/scripts/lib/jump-holder-gate.sh` (header, `ci_key_rotation_gate … run-time binding` and
`ci_key_rotation_bound`); used as the default class fix for sibling shapes in
`plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` item 4 (the SIBLING bullet).
_Avoid_: "bound" meaning a time limit in the same document; "binding" for a static check that only
reads workflow text.
