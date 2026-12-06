# ADR-226: Component references in plugin docs are canonical `soleur:<name>`; harness forms are the adapter's to render

- **Date:** 2026-09-18

## Status

Accepted.

## Context

Soleur ships one component tree — 98 skills, 3 commands, 67 registry agents — to four harnesses
WITH ADAPTERS IN `harness.ts`, each invoking a component with its own syntax. (The repo carries
four harness trees — `.agents`, `.codex`, `.devin`, `.grok` (`.gemini` and `.openhands` retired 2026-09-23, ADR-245); this PR's own
learning file records that "ships to four harnesses" is false as an unqualified claim. Four is the
number `detectHarness` discriminates and `formatSkillInvocation` renders for, which is the set this
decision is about. The other two have no adapter branch, so this gate says nothing about them.)

| Harness | Skill form | Agent form |
| --- | --- | --- |
| Claude Code | Skill tool, `soleur:<name>` | Task tool, registry id |
| Grok Build | Read `plugins/soleur/skills/<name>/SKILL.md` in-process; `/<name>` names it | `spawn_subagent` with the hyphen stem `soleur-a-b` |
| Codex | `$soleur:<name>` via `skills.read` | `spawn_agent` with canonical instructions |
| Devin CLI | `/soleur:<name>` slash command | `run_subagent` with the registry id |

The adapter that knows those forms is `plugins/soleur/lib/harness.ts`
(`formatSkillInvocation`, `invokeSkill`, `spawnAgent`) and, since this decision,
`workflow-fidelity.ts` (`formatSkillRef`). Every harness already resolves the
canonical shape: `codex/INSTRUCTIONS.md` and `devin/INSTRUCTIONS.md` each carry
a `Skill soleur:<name> → form` row, `commands/go.md` Step 2.0 carries the routing
contract for `/go`-entered sessions, and Claude resolves it natively.

The docs did not. Measured on 2026-09-18 with the classifier this ADR introduces:
**1029 non-canonical sites in 62 of the 106 docs** an agent reads on every
harness (`skills/*/SKILL.md`, `commands/*.md`, the Codex and Devin skill
wrappers). 488 were bare agent leaves (`Task git-history-analyzer(…)`) — a
spawn that is dead on Grok because `agentIdToGrokSubagentType("cpo")` is `cpo`
and no `.grok/agents/cpo.md` exists; 339 were the Grok slash (`/plan`); 187
the Claude/Devin slash (`/soleur:plan`); the rest `@agent-` mentions, `$soleur:`
and a hyphen stem in prose. A self-hosted operator on a non-Claude harness
following that prose names a form their harness does not have, hits nothing,
and has no signal that anything was wrong (#8299).

Two designs were built and refuted before this one (plan v1, v2 in
`knowledge-base/project/plans/archive/20260918-185350-2026-09-18-feat-harness-parity-census-plan.md`).
v1 asserted a marker was *present* — it certified how an agent arrived, not what
the doc told it to invoke next. v2 asserted a *blocklist* of harness tokens was
absent — and omitted the Grok branch of `formatSkillInvocation`, defined eight
lines from a form it had captured. Both measured the instrument carefully and the
predicate wrongly. AP-025 names the shape: a state predicate is complete by
construction; a list of ways to reach it cannot be proven complete.

## Considered Options

- **Option A: marker-presence census (v1)** — assert every doc carries a
  `grok-harness-invoke` preamble. Pros: cheap; the 12 pipeline carriers already
  have one. Cons: proves arrival, not the next dispatch; the 86 non-carrier
  skills would need a template pin that certifies nothing about their prose.
- **Option B: harness-token blocklist (v2)** — forbid `/name`, `/soleur:name`,
  `$soleur:name`, `@agent-`. Pros: direct. Cons: the list is open — it missed a
  form defined in the adapter it was copied from; every new harness or sigil
  reopens it; a `/kb-search` shape the list did not name passed green.
- **Option C: allowlist over the derived name index (chosen)** — enumerate what
  a doc MAY do with a known name (canonical id at a prose boundary, bare skill
  name in prose, path component) and call anything else non-canonical. Pros:
  closed by construction — the index is `git ls-files` with `:(glob)` plus
  `discoverAgentPaths()`, never listed; a novel sigil (`%plan`) is caught without
  being named. Cons: two allowlists (the boundary set and the path class) become
  verdict-deciding constants that need permanent fixtures; bare agent leaves in
  prose (488 sites) are gated at the operator's decision, which doubled the
  remediation.
- **Option D: per-doc census vector with `--update`/`--check`** — pin per-doc
  counts and ratchet. Rejected by both review panels and the operator: the
  property is absolute (`NONCANONICAL == []`), so there is no number to pin, and
  a baseline is the compensation surface v2's scalar snapshot already showed.
- **Option E: strip fenced code and marker lines before classifying** — 16 fenced
  blocks are dispatch payloads an agent executes, and wildcard marker stripping
  is a laundering channel. Fences are classified like prose; one exempt region
  kind exists, under `commands/` only, with a strict marker grammar.

## Decision

Option C. `plugins/soleur/lib/harness-parity.ts` is the classifier;
`plugins/soleur/test/harness-parity-tree.test.ts` is the gate;
`plugins/soleur/scripts/harness-parity-census.ts --report | --fix` is the
author's loop.

1. **Canonical shapes and permitted contexts.** A skill or command is named
   `soleur:<name>`; an agent is named by its registry id
   (`soleur:engineering:review:security-sentinel`). A known name may appear as
   that canonical id at a prose boundary (R2), as a bare **skill** name in prose
   (R6 — skill names are English words), or as a path component (R7). Every
   other context is non-canonical: a sigil before a known name (R1, R8), the
   namespace inside a token (R4), a Grok hyphen stem (R5), a bare **agent** leaf
   (R6b — never a prose word, and dead on Grok), a sigil absorbed into a
   hyphenated token (R9). The boundary set and the path class are allowlists;
   an author who collides with one (a shell `$work`, a glob `"$d"/rclone-*`)
   braces or renames the identifier — the boundary set is never widened to admit
   a sigil.

   > **Amended 2026-11-27 (soleur:mastra).** The path class gains one member,
   > `opensPackageScope`: `@<name>/` whose `@` opens a token or a path segment
   > (line start, a boundary character, or `/` before it) is an npm scope or a
   > file mention, so `@mastra/core` and `node_modules/@mastra/` classify PATH.
   > Renaming was not available: a stack skill is named after its framework, and
   > the framework's packages carry that name as their scope. The discriminator is
   > the `/` after the token followed by a character that can start a package name
   > or a doc placeholder (`[a-z0-9]`, `*`, `<`, `{`, `.`); inside a path (`/`
   > before the `@`) any segment qualifies. So `@plan` with no slash, a
   > line-ending `@plan/`, and the first item of a slash-separated mention list
   > (`@agent-cpo/@agent-cto`) are still non-canonical, and `@` is still not a
   > boundary member. Fixture: `npm-scope.md`, both directions.
2. **Population and index are derived, never listed.** Population:
   `:(glob)plugins/soleur/{skills,codex/skills,devin/skills}/*/SKILL.md`,
   `:(glob)plugins/soleur/commands/*.md` and, since 2026-09-23 (ADR-245),
   `:(glob)plugins/soleur/skills/*/references/**/*.md` — each glob carrying its
   region policy. Read `POPULATION_GLOBS` for the live set; this sentence is a
   description of it, never the authority.
   Index: the skill directories, the command basenames, and
   `discoverAgentPaths()` mapped through `pathToAgentId` — the registry Grok's
   compat stubs are generated from, which excludes `README*` and `references/`.
   The two glob sets are separate constants so an empty population throws
   `0 docs examined` rather than failing the index invariant.

   > **Amended 2026-09-24 (#8317, agent half).** The population also carries
   > `:(glob)plugins/soleur/agents/**/*.md` under a third region policy, `agent`.
   > `agents/` now holds only agent definitions: Claude loads every `.md` under it
   > as a subagent, so the one non-registry file there
   > (`operations/references/service-deep-links.md`, a phantom subagent that
   > made the public count read 68) was inlined into its only consumer,
   > `service-automator`. The agent glob therefore equals the registry, and the
   > tree test pins it to `EXPECTED_SOLEUR_AGENT_COUNT` and requires every
   > tracked file under `agents/` to be a regular `.md` (an empty `.gitkeep`
   > aside). `discoverAgentPaths()` no longer filters `README*` / `references/`:
   > it returns exactly what Claude loads.
3. **One exempt region kind, commands only, strict grammar.**
   `<!-- harness-forms:start -->` … `<!-- harness-forms:end -->` is honoured
   where the region policy is `command`; its subject is the per-harness forms
   themselves (go.md Step 2.0's table, the Devin/Grok dispatch bullets, the
   "Grok entry is `/go`" sharp edge). A marker is a whole line matching the
   strict form byte-for-byte; a loose match (case, CRLF, inline text) is a RED
   malformed marker; markers with any other name are transparent content.
   `commands/help.md` is excluded by path with the reason stated: its subject is
   the typed forms, and wrapping 117 of its 155 lines would be a whole-file
   exemption wearing markers.

   > **Amended 2026-09-24 (#8317) — the agent self-name carve-out.** Under the
   > `agent` policy only, the first line of the doc matching `^name:` is the
   > self-name candidate. It is accepted when it sits inside a closed leading
   > frontmatter (line 1 is exactly `---`; it ends at the first later line that
   > starts with `---`, the registry loader's own rule) and reads byte-exactly
   > `name: <filename stem>`. The stem comes from the path, so a doc cannot
   > certify itself. The one own-stem token on an accepted line gets a new
   > verdict, `SELF-NAME`; every non-canonical site on a rejected candidate line
   > carries a dedicated message that says not to write a registry id there,
   > because `discoverAgentEntries` reads that value into the manifest and
   > Claude's loader keys on it. This is **not** an exempt region: `EXEMPT` stays
   > bounded to go.md, the rest of the frontmatter (descriptions included) stays
   > non-exempt, and the `agent` policy does not honour `harness-forms`. The tree
   > test asserts exactly one `SELF-NAME` per agent doc, which also reds a
   > non-agent `.md` dropped under `agents/`.
4. **Agent-read prose is canonical; human-typed entry points are enumerated per
   harness by design.** `README.md`, `docs/**`, `llms.txt`, `help.md` and the
   harness INSTRUCTIONS files are read by a person who types the form, so the
   slash form is right there. Operator-pasted prompts that a skill *emits* (a
   resume prompt after `/clear`, "dispatch the cron via …") stay canonical in the
   doc and render at emit time: the emitting step renders the entry as the
   active harness's operator-typed form per `formatSkillInvocation` before
   printing — `/soleur:plan #123` on Claude, `/plan #123` on Grok,
   `$soleur:plan #123` on Codex.
5. **`/go` is the Grok entry.** A skill entered directly on Grok has only its
   own preamble in context, so the 12 `grok-harness-invoke` carriers state the
   general rule — *any `soleur:<name>` in this document names a skill; on Grok
   Build, Read `plugins/soleur/skills/<name>/SKILL.md` in this process* — and
   Guard 1 in `workflow-fidelity.test.ts` pins it. The other 86 skills rely on
   `/go` having run (go.md's sharp edge already says so).
6. **Born blocking, no baseline.** The gated property is absolute. What can go
   quietly blind is the instrument, and each blindness has a permanent,
   independent check: an index invariant computed from the tree test's own
   literal pathspecs (`|AGENTS| === EXPECTED_SOLEUR_AGENT_COUNT`, leaves unique
   and disjoint from skill names); the `0 docs examined` throw; 32 synthesized
   fixtures pinning every rule, both allowlists, the token class, the trailing
   glue strip and the marker grammar; and a cross-file sentinel — the fixture
   suite asserts the tree file contains the literal
   `expect(noncanonical).toEqual([])`.

   > **Amended 2026-09-24 (#8317).** The self-name carve-out is pinned by
   > fixtures and an inline rejected-shape table in `harness-parity.test.ts`.

The adapter's own fidelity strings are part of the decision: `workflow-fidelity.ts`
used to emit `/postmerge`, `/ship`, `/work` on every harness, so
`invokeSkill("ship")` on Codex said "invoke /postmerge". Every fidelity string
now goes through `formatSkillRef(skill, harness)`.

> **Amended 2026-09-24 (#8317).** Agent descriptions now name siblings by
> registry id, and the `.grok/agents/*.md` stubs are adapter output, so
> `sync-grok-agent-compat.ts` renders each registry agent id in a stub
> description as its Grok spawn key (`soleur-marketing-copywriter`). The mapping
> is keyed on the registry's id set, so skill ids are untouched.
> `agents.manifest.json` keeps the canonical ids. Agent BODIES keep canonical
> ids; each generated stub body states the rule for them (a multi-segment id is
> an agent, spawned with its colons replaced by hyphens; a one-segment id is a
> skill), since an agent body carries no skill preamble.

## Consequences

Easier: a doc that names a component names it once, in the one shape every
adapter resolves; a new harness is an adapter branch, not a doc sweep; a novel
sigil is caught without being named; the gate's failure message names the site,
the harness form it found, the canonical id to write, and `--fix`.

Harder: slash forms keep entering this population — 124 commits touched it in the 30 days to
2026-09-18 (`git log --since=30.days --format=%H -- <population globs> | wc -l`), against the
plan's 113 a few days earlier. Roughly 81 of those lines carried a slash form when the plan
measured it; the point is the rate, not the digit, and the command is recorded here so the next
reader re-derives rather than inherits. So authors will feel the gate before
this decision, so authors will feel the gate — `--fix` repairs the mechanical
shapes (`/soleur:x`, `$soleur:x`, `@agent-soleur:x`, grok `/x`) and the
authoring surfaces (`skill-creator`, `compound-capture` Step 8, `heal-skill`)
teach the canonical form. Bare agent leaves are hand edits: the registry id is
longer and the sentence around it changes.

Declared gaps, each with an issue:

- **NG-M** (#8318): bare mechanism nouns (`Skill tool`, `Task tool`,
  `subagent_type`) that carry no name through a sigil. The three exemplars measure 62 lines in
  25 docs (`git grep -lE 'Skill tool|Task tool|subagent_type'` over the population); the class as
  worded is broader than those three nouns, so treat that as a floor, not a census. No
  canonical word exists to allowlist against; the adapters translate the noun
  themselves.
- **NG-P** (#8317, P1) — **half discharged 2026-09-23 (ADR-245, #8570); the
  measurements below stand as taken and are not edited.** The REFERENCES half is
  now in `POPULATION_GLOBS` and remediated: the three blockers this bullet names
  for it (no `**` in `globToRegex`, the two `regionPolicyForPath` fixtures pinning
  nested paths to `undefined`, the tree test's "no nested SKILL.md" assertion)
  were each fixed, and a nested `SKILL.md` is excluded by a carve-out scoped to
  that one glob. The AGENT-BODY half stays open on #8317, blocked on exactly the
  fourth prerequisite below — the `name:` frontmatter carve-out — and nothing
  else. Size #8317 from the agent-body figure alone now, not from the total.

  The measurement as taken: other agent-read docs — agent bodies (**289 sites / 68
  docs**) and `skills/*/references/**` (**84 / 19**), measured 2026-09-18 by
  running `classifyDoc` over each surface. The plan's `35 / 15` and `44 / 19`
  predate the operator's R6b decision to gate bare agent leaves, which is most
  of the residue: an agent body names its own leaf and its siblings' throughout.
  Size #8317 from these figures, not the plan's. Human-read surfaces stay out by
  design (§4). An
  earlier draft of this ADR called each surface "one glob line"; that is wrong
  and is corrected here, because #8317 will be picked up on the strength of it.
  `globToRegex` has no `**` support, two `regionPolicyForPath` fixtures and the
  tree test's "no nested SKILL.md" assertion currently PIN those paths out of
  the population, and — the blocker — every agent body opens with its own leaf
  as a `name:` frontmatter value (69 lines across the 67 registry agents). R6b
  classifies a bare leaf at a prose boundary NONCANONICAL, `frontmatter.md`
  pins "frontmatter is not exempt", and `discoverAgentEntries` reads that value
  into the committed manifest, so it cannot be rewritten to the registry id.
  NG-P needs a frontmatter-value carve-out whose absence is, today, an asserted
  property.

  > **Discharged 2026-09-24 (#8317).** The agent-body half is in the population
  > with the self-name carve-out (§3 amendment), and all 287 registry-agent sites
  > were remediated: 67 are self-names, 35 went through `--fix`, 183 bare leaves
  > became registry ids, and 2 non-references were reworded. The measurements
  > above stand as taken.
- The dual-voice `**Grok:** Read plugins/soleur/skills/<x>/SKILL.md in this
  process` lines (19 in 7 docs, `git grep -c '**Grok:** Read'` over the population) are PATH by
  design — a file path resolves on
  every harness, and `workflow-fidelity.test.ts` requires them.
- `soleur:<unknown>` is reported, not gated; a typo is a different defect. The
  set is diffed pre/post remediation so a hand rewrite cannot go quietly green.

  > **Amended 2026-09-24 (#8317).** Agent docs are the exception: they joined
  > the census with zero unknown ids, so the tree test holds them at zero.
- "Canonical resolves on every harness" is verified on Grok (`grok-fidelity`)
  and Claude. The gate's promise is "no harness-specific form in agent-read
  prose", not "resolves everywhere".

  > **Amended 2026-09-23 (ADR-245, #8390 bundle).** This clause previously read
  > "Codex and Devin are declared uncovered (#8306)". The citation was WRONG —
  > #8306 is the `.openhands`/`.gemini` mirror-completeness issue, not a
  > discovery gap — and the status is now stale. Codex and Devin DISCOVERY is
  > covered by the `harness-discovery` CI job, which installs the plugin
  > hermetically and asserts the vendor CLI registered the manifest's declared
  > skill set. The job is **advisory**: it becomes enforcing when #8574 closes,
  > so until then a red there blocks no merge — and, because the job carries
  > `continue-on-error: true`, it also does not red the CI run conclusion that
  > `web-platform-release.yml` gates production deploys on. What is covered is REGISTRATION
  > only — not invocability (ADR-236), not which copy was loaded, and not
  > cross-root uniqueness (ADR-224 decision 5 keeps that).

**`--fix` requires a clean tree.** It rewrites tracked files in place and is the
remedy the gate's failure message prescribes. A grok slash and a root-relative
path are lexically identical after a boundary character (`run /plan` vs
`POST /invoice`), so a rewrite can consume a real byte — and because the result
then classifies CANONICAL, the census reports clean and the loss is invisible to
the gate. No predicate separates the two cases, so the guard is reviewability
rather than detection: refusing a dirty tree keeps every rewrite visible in
`git diff` and revertible with `git checkout`. `--force` overrides.

**One live agent is outside the index by construction.** `discoverAgentPaths()`
excludes `references/`, so `soleur:operations:references:service-deep-links` —
a spawnable agent type — is one of 68 agent files and not one of the 67 registry
ids. A doc naming that leaf is invisible to the classifier. This is the right
boundary rather than a hole: the same exclusion governs `.grok/agents/` stub
generation, so that agent has no Grok spawn key and naming it in any form is
dead on Grok regardless of what this gate says.

> **Superseded 2026-09-24 (#8317).** That file was inlined into
> `service-automator` and deleted, so `agents/` holds exactly the 67 registry
> agents and no live agent is outside the index.

Honest limit: moving go.md's region markers to enclose a dispatch line is
visible only in diff review — one file, one region kind, markers in the diff.
No hash is claimed to catch it; a registry that carries its own hash certifies
itself.

## Cost Impacts

None. One more `bun test` file in the existing `plugin-component-test` and CI
`test-bun` runs (~1 s over 106 docs).

## NFR Impacts

None directly. The gate protects the same surface AP-025's other walkers do —
that a committed artifact carries the property, rather than an interceptor
enumerating the ways to violate it.

## Principle Alignment

- AP-025 (State predicates, not reach-lists): Aligned — the classifier is an
  allowlist over a closed index, gated at commit time by a walker over every
  member; this is the canonical instance for prose.
- AP-011 (ADRs for architecture decisions): Aligned — this ADR reverses two
  refuted designs, which is the rich-shape trigger.

No new principle row: AP-025 already states the rule; this ADR is its
application to doc prose.

## Verification

- `bun test plugins/soleur/test/harness-parity.test.ts plugins/soleur/test/harness-parity-tree.test.ts`
  — fixtures plus the tree census; the tree test prints
  `106 docs examined, 0 non-canonical, <n> canonical, <m> unknown-ns`.
- `bun plugins/soleur/scripts/harness-parity-census.ts --report` — `0 sites`
  on the remediated tree; on the pre-remediation tree it printed the 1029 / 62
  figure above (recorded in
  `knowledge-base/project/specs/archive/20260918-185350-feat-harness-parity-gate-8299/census-baseline.md`).
- Guard 3 mutation matrix N1–N13 and harness rows H1–H5 (plan v3 §Guard
  Contract), each run against a pristine copy and recorded in PR #8300.
