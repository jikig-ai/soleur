---
title: "ci: parity test binding required-checks.txt to wallclock bounds TSV"
type: feat
date: 2026-12-10
slug: ci-parity-test-required-checks-wallclock-bounds
branch: feat-one-shot-12885-wallclock-parity
issue: 12885
closes: 12885
priority: medium
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
lane: cross-domain
---

# ci: parity test binding required-checks.txt to wallclock bounds TSV

## Overview

Add synchronous pre-merge enforcement that the required-check population in
`scripts/required-checks.txt` and the bound-check population in
`scripts/required-check-wallclock-bounds.tsv` are the same set in both
directions. The guard belongs in the existing deterministic file-vs-file suite
`plugins/soleur/test/required-checks-canonical-parity.test.sh`, which is
already inside the required `test-scripts` → `test` CI chain. While touching
the weekly wall-clock watch, harden every check-name-bearing diagnostic/report
emit site against control, format, and Unicode line/paragraph separator log
injection.

## Problem Statement / Motivation

`watch-wallclock-p90-11774.sh` already treats a required check with no bound
row as an `unbound` ratchet finding, but the workflow that runs it is weekly
and default-branch-only. A missing row therefore reaches `main` first and is
only reported later on standing tracker #12755. This exact class happened when
`oracle-review-required` became required without a bound row; merged PR #12877
seeded the row after the fact, and issue #12885 is the deferred pre-merge
guard.

The inverse drift also matters: removing a required context can leave a stale
bound row behind. The weekly watch only warns about stale rows, so the parity
guard must compare both directions, not merely check that every required name
has a bound.

Current baseline, mechanically compared on this branch:

- `scripts/required-checks.txt`: 14 unique non-comment rows.
- `scripts/required-check-wallclock-bounds.tsv`: 14 unique non-comment
  `check_name` rows.
- `required_only=[]`, `bounds_only=[]`, no duplicates in either population.

That green baseline means the new guard is non-vacuous but should pass on the
committed tree; its mutation fixtures must prove the failure modes.

The secondary concern is log/annotation forgery. The watch interpolates
`check_name` values into workflow-command lines and prints report content to
stdout. Unicode line/paragraph separators, control characters, and format
characters can make one logical value render as multiple lines or visually
forged text in logs and downstream viewers. Exploitability is committer-only,
so this is defense in depth rather than a trust boundary, but the fix is small
because the watch already requires Python.

## Proposed Solution

1. Extend `plugins/soleur/test/required-checks-canonical-parity.test.sh` with
   a new committed-file parity block, tentatively `Test 13` because the suite
   currently ends at Test 12:

   - derive the required-check population with the same logical-name semantics
     the watch uses: trim leading/trailing whitespace, skip empty rows and
     rows whose first trimmed character is `#`, preserve inline `#` and
     interior spaces, strip the established simple surrounding-quote spelling
     aid, and include CLA rows. Implement this by factoring the suite's
     existing shell parser into a logical-population helper that
     `parse_ci_required` post-processes only for the CLA exclusions in
     canonical ruleset parity — do not create a fourth divergent
     required-checks parser copy;
   - derive the bounds population from the first tab-separated column of
     non-comment, nonblank rows after the same trim semantics;
   - validate that each candidate bounds row is structurally a row the watch
     can consume: exactly four tab-separated fields, numeric positive PR/MQ
     bounds, numeric `margin_frac < 2`, no empty key, no duplicate key;
   - compare the two populations as sets in both directions and report **all**
     offenders, not just the first;
   - fail closed on empty populations, unreadable/undecodable files, malformed
     rows, duplicate rows, or other unmodeled input.

   Implement the comparator as a small Python helper written to the suite's
   scratch directory and invoked from the shell suite. The shell side supplies
   a normalized required-name population produced by the existing parser; the
   Python side validates/parses the TSV and compares sets. Python is already
   used by the suite and gives precise field validation without turning the
   TSV shape checks into fragile shell arithmetic. Fixture rows may call a
   shell wrapper, but the real committed-file assertion must invoke `python3`
   with the bounds TSV path as a visible argv operand on that invocation line.
   The extractor-friendly shape is load-bearing and empirically pinned: assign
   `BOUNDS_FILE` as the simple repo-relative literal
   `scripts/required-check-wallclock-bounds.tsv`, run the terminal comparison
   with the repository root as cwd, and keep `cd "$REPO_ROOT"` off the
   `python3` line. A measured probe of the earlier nested `$REPO_ROOT/...` form
   did **not** mint the edge (selected bit `0`): variable resolution expanded
   the suite's command-substitution `SCRIPT_DIR` into an unresolved
   `${BASH_SOURCE[0]}` before argv tokenization. A repeated probe of the simple
   relative-operand shape mints the edge and selected bit `1`. Hiding the path
   behind a wrapper-local positional parameter, stdin, or an environment-only
   handoff would leave local `--affected` runs unaware of TSV edits.

2. Add behavioral mutation fixtures inside that same test block:

   - a required-only added name fails and is named;
   - a bounds-only stale name fails and is named;
   - two simultaneous offenders are both reported;
   - reordered rows, extra blank lines, leading-whitespace comments, interior
     spaces, inline `#` in matching names, and byte-constructed U+00A0 wrapping
     present on both sides pass as positive parser controls;
   - byte-constructed U+00A0 wrapping present on only one side fails, pinning
     POSIX `[[:space:]]` parity against Python's broader Unicode trim;
   - malformed column count, nonnumeric bound, nonpositive bound,
     `margin_frac >= 2`, duplicate bounds key, empty derived population,
     duplicate required names, and a tab-bearing required name fail closed;
   - update the existing `print_results` anti-vacuity floor from the measured
     green run rather than estimating it in advance.

3. Harden `scripts/watch-wallclock-p90-11774.sh` at emit boundaries:

   - add one Python/`unicodedata`-backed sanitizing helper that maps Unicode
     general categories `Cc`, `Cf`, `Zl`, and `Zp` to spaces;
   - use a workflow-command value form that flattens CR/LF with other control
     bytes and additionally percent-encodes `%` (so a literal `%0A`/`%0D`
     digraph cannot be decoded back into a forged line break by the runner),
     plus a stream form for multi-line report/comment/print-report output;
   - reject tab-bearing required-check names at ingestion as cannot-establish:
     the watch's internal samples/findings representation is tab-separated, so
     a raw tab is structural corruption rather than a display character. This
     input validation is what allows the stream sanitizer to preserve
     intentional output newlines and table/TSV tabs without preserving hostile
     ones;
   - keep raw names as associative-array keys and sentinel inputs — sanitize
     only display/output copies;
   - sweep every check-name-bearing emit site enumerated below, not just the
     malformed-bounds lines, including the malformed-empty-key diagnostic that
     echoes the whole raw bounds row.

4. Extend `scripts/watch-wallclock-p90-11774.test.sh` with hostile-byte
   fixtures. Construct U+2028, U+2029, bidi format characters, ESC, CR, and
   other control bytes from byte/character escapes or Python writers — never
   literal Unicode separators in the test source. Assert both absence of raw
   hostile bytes and preservation of ordinary visible text such as accented
   letters and spaces.

No workflow, ruleset, required-checks population, bounds row, shard table, or
new suite registration is planned.

## Technical Considerations

### Why the existing canonical-parity suite

`required-checks-canonical-parity.test.sh` already owns deterministic
file-vs-file drift around `scripts/required-checks.txt` and has established
positive-control, mutation, and anti-vacuity patterns. Extending it avoids:
a new suite registration in `scripts/test-all.sh`, generated shard-table
updates, a new CI context, and a fourth separately evolving parser copy. The
suite is auto-globbed through `plugins/soleur/test/*.test.sh`; CI's
`test-scripts` job runs `bash scripts/test-all.sh scripts`, and the aggregate
required `test` context depends on that job. The oracle-only lane cannot skip
this input class because neither `scripts/required-checks.txt` nor
`scripts/required-check-wallclock-bounds.tsv` is in
`scripts/ci-oracle-surface.txt`.

The suite is broad already, so the new block must be independently behavioral:
fixture copies drive the comparator, and the assertion floor is raised only
after a measured green run. A text grep that the block exists is not enough.

### Parser semantics are security-relevant

Do not reuse the existing `parse_ci_required` output unchanged. It correctly
serves canonical-ruleset parity, but it excludes CLA rows. Factor the shell
implementation into a logical-population helper, then let `parse_ci_required`
apply only its CLA post-processing for the canonical tests. The logical helper
is the comparator input, so the file still carries one required-checks parser
implementation and Test 6 continues to pin the same leading-`#` invariant
rather than a fourth divergent copy. The simple surrounding-quote form is not
name data: `scripts/lint-bot-synthetic-completeness.sh` and the bot synthetic
composite action both define it as an operator spelling aid and strip one
pair before using the check name. The watch and comparator must use that same
logical-name grammar. That helper must be semantics-compatible with the
watch's trim, comment, and quote rules:

- leading whitespace before `#` still makes a comment;
- inline `#` is data, not a comment introducer;
- multi-word names such as `skill-security-scan PR gate` remain intact;
- trailing whitespace is ignored;
- one simple surrounding double-quote pair is spelling syntax, not name data;
- CLA rows remain in the population;
- NUL bytes and an unterminated final row are rejected fail-closed because
  shell keys cannot represent the former and consumers otherwise disagree on
  the latter.

The watch pins `LC_ALL=C` before parsing so bash/awk `[[:space:]]` trimming
uses the same byte-oriented whitespace grammar in every caller locale. The
comparator implements that trim explicitly as the six ASCII whitespace bytes
(space, tab, LF, CR, VT, FF), never Python's broad Unicode `strip()`. Mutation
fixtures must include Unicode-whitespace-wrapped names so a Unicode-trimming
comparator cannot silently equate them with unwrapped names. Likewise, split
TSV rows on ASCII `\n` only, never Python `splitlines()`: `splitlines()` also
breaks on U+2028/U+2029 and would reinterpret hostile separators as row
structure rather than preserving them inside the field the guard validates.
The aggregation reader uses LF-only newline semantics for the same reason:
a carriage return inside an accepted key is data, not a record boundary.

### Malformed rows fail closed

The issue asks for parity, not a general TSV schema lint. Nevertheless, a
malformed row is not "a matching `check_name` row" in any useful sense: the
watch itself exits cannot-establish on wrong arity, nonnumeric fields,
nonpositive bounds, vacuous margins, empty keys, or duplicates. Silently
skipping such input would violate the fail-loud guard contract. The parity
comparator therefore treats the same minimal shape as invalid. This is an
intentional redundant guard, not shared production parsing logic.

### Attack Surface Enumeration (for the hardening)

All check-name-bearing emit paths in `scripts/watch-wallclock-p90-11774.sh`
are in scope:

| Surface | Current data path | Covered by fix? |
|---|---|---|
| malformed empty-key diagnostic | the whole raw `$line` in an `::error::` line in bounds parsing section `(0b)` | yes — sanitize the `$line` display copy before interpolation |
| malformed/duplicate/stale bounds diagnostics | `$bn` in `::error::` / `::warning::` lines in bounds parsing section `(0b)` | yes — sanitize `$bn` display copies before workflow-command interpolation |
| malformed margin diagnostic | raw `$f3` inside the same `::error::` line as `$bn` | yes — sanitize both display copies; adjacent raw fields in the same line are the same emit boundary |
| breach diagnostics | `$n` in the breach `::error::` line in the findings section | yes — sanitize `$n` display copies before interpolation |
| standing report body | `$n` in findings and the table composed into `body.md`, then printed and sent to `gh` | yes — sanitize the composed stream before writing `body.md` |
| drift comment | finding lines composed into `comment.md`, printed in dry-run and sent to `gh` | yes — sanitize the composed stream before writing `comment.md` |
| `--print-report` population | raw `REQNAMES` printed one per line | yes — pipe through the stream sanitizer |
| `--print-report` aggregate rows | raw `rows.tsv` printed | yes — pipe through the stream sanitizer |
| `--print-report` flagged set | raw findings printed | yes — pipe through the stream sanitizer |

Out of scope, with justification: `gh` CLI error text, issue titles, run IDs,
and API payloads are not check-name values flowing through the parser surface
named by the issue. The hardening does not attempt to make all committer-controlled
CI output trustworthy; a committer can modify scripts/workflows directly. It
removes injection through these data values at the existing emit boundaries.

### Sanitization policy

Use Python `unicodedata.category` and neutralize categories:

- `Cc` — control characters, including ESC, CR, LF, C1 controls, and U+0085;
- `Cf` — format characters, including bidi controls and zero-width formatters;
- `Zl` — U+2028 line separator;
- `Zp` — U+2029 paragraph separator.

Map them to spaces rather than deleting them, matching the repo's existing
scrubbing rationale that deletion can weld adjacent tokens. In multi-line
streams, the structural newline and tab bytes that separate intentional report
lines/fields are preserved; all other control/format/separator characters are
neutralized. Implement input and output as explicit UTF-8 byte streams
(`stdin.buffer` / `stdout.buffer`, decode with replacement) rather than relying
on locale-sensitive Python text streams or passing hostile values through argv.
The replacement behavior is load-bearing: invalid non-UTF-8 bytes must become
U+FFFD rather than round-trip through Python's `surrogateescape` stdin/stdout
handling. This is display sanitization only. Raw keys still drive exact matching
and the sentinel hash, preventing two distinct raw names from collapsing internally.

Workflow-command diagnostics need one more layer than ordinary display text:
GitHub workflow commands percent-decode data values, so `%0A` and `%0D` are
newline-injection digraphs even when the input carries no raw control byte.
After category sanitization, percent-encode `%` for `::error::` /
`::warning::` interpolation. CR and LF flatten to spaces rather than being
percent-encoded, because the runner decodes those escapes back into
control-rendered annotation structure. Ordinary report/comment/stdout display
leaves `%` visible as text.

Tab-bearing required-check names are rejected at ingestion. The watch carries
samples and findings through tab-separated files/fields; preserving output
tabs without that validation would also preserve an attacker-controlled field
separator. Once tabs are excluded from names, the stream sanitizer may safely
preserve intentional newline and tab structure while neutralizing every other
`Cc`/`Cf`/`Zl`/`Zp` character.

Use `\uXXXX`/byte-escape construction in tests. Do not type literal U+2028 or
U+2029 characters into source (`cq-regex-unicode-separators-escape-only`).

### NFR assessment

Relevant register entries:

- NFR-011 Automated Functional Testability — strengthened: drift becomes a
  deterministic pre-merge test rather than weekly detection.
- NFR-001 Logging — hardened: operator-facing log/report text no longer carries
  raw control/format separators from check names.
- NFR-024 Attack Prevention — marginally strengthened as defense in depth;
  committer-only exploitability remains the bounding assumption.

No user-facing latency, throughput, availability, encryption-at-rest, or data
retention NFR changes. No new autonomous task is created, so the Task Design
gate does not apply. No persistent store or new network connection is created,
so the Encryption Posture block is intentionally omitted.

## Research Insights

### Premise validation

Held after live verification on 2026-12-10:

- Issue #12885 is OPEN, labeled `type/chore`, `domain/engineering`,
  `meta/machinery`, and priority labels.
- PR #12877 is MERGED (`fix(ci): seed missing wallclock-p90 bound row for
  oracle-review-required`, merged 2026-11-17). Its archived decision record
  explicitly deferred this exact parity guard as follow-up #12885.
- Epic #11556 is OPEN; standing tracker #12755 is OPEN.
- `.github/workflows/wallclock-p90-watch.yml` is weekly/default-branch-only and
  is not a required pre-merge context, so moving enforcement into the existing
  required test chain is necessary.
- The two populations are currently at parity: 14 unique names on each side,
  no set difference, no duplicates.
- Existing suites pass at baseline: canonical-parity 152/152 and watch suite
  45/45.

### Property List

1. Adding a required check without adding a bounds row fails before merge.
2. Removing a required check without removing its bounds row fails before merge.
3. Reordering rows or adding comments/blank lines does not fail.
4. Malformed or vacuous input fails loudly rather than being skipped.
5. A hostile check name cannot carry raw control/format/separator bytes into
   watch stdout, stderr, tracker bodies, or comments.
6. Ordinary visible names, including spaces and non-ASCII letters, remain
   readable in sanitized output.

### Cut List

Cut because they buy no asked property:

- no new workflow job or required status context — the existing `test` chain
  already supplies synchronous enforcement;
- no new standalone suite registration — the canonical-parity suite is the
  exact file-vs-file drift home;
- no production parser refactor/shared library — more machinery than the small
  redundant guard warrants;
- no edits to the real `required-checks.txt` or bounds TSV — they are already
  at parity;
- no generalized sanitization of all GitHub/API error text — outside the
  check-name surface named by the issue.

### Repository patterns applied

- `plugins/soleur/test/required-checks-canonical-parity.test.sh`: established
  file-vs-file mutation style and `print_results` anti-vacuity floor.
- `plugins/soleur/test/test-helpers.sh`: strict fixture/cleanup helpers.
- `scripts/watch-wallclock-p90-11774.test.sh`: env seams `WATCH_REQUIRED` and
  `WATCH_BOUNDS`, mock-`gh` behavioral scenarios, and malformed-row matrix.
- `apps/web-platform/infra/inngest-registry-probe.sh` and its tests: existing
  control/Unicode separator scrubbing and the token-welding rationale.

### External research

- GitHub workflow commands are line-oriented stdout commands (`::error::`,
  `::warning::`, etc.), so newline-like injection can forge annotations or log
  structure.
- GitHub's security guidance treats untrusted input in workflow output as an
  injection surface.
- Public security writeups and the GitHub CLI escape-sequence advisory show
  that control bytes in CI logs can affect downstream viewers even when the
  original workflow command parser does not treat every Unicode separator as a
  newline.
- GitHub workflow-command escaping is not limited to raw control bytes: `%` is
  the escape introducer, so `%0A`/`%0D` text can decode into a newline inside
  an annotation. The workflow-command form must percent-encode `%` even though
  `%` is ordinary visible text in report/comment output; raw CR/LF are
  flattened instead of transported as decodable escapes.
- Community discovery found generic check-name-parity guidance, but no reusable
  artifact that understands this repo's two bespoke files, CLA split, parser
  semantics, shard machinery, or mutation-test requirements. A repo-local test
  is the smaller and stronger implementation.

### Institutional learnings applied

- Multi-word required checks are legal; never strip all whitespace.
- Drift guards must use mutation fixtures and positive controls, not only
  self-referential greps.
- A zero-match or empty population must fail loudly, never silently skip.
- Mutation matrices need both must-fail rows and must-pass controls.
- Unicode separator fixtures must be byte/escape constructed.

### Agent execution note

This nested planning process has no Agent/Task tool. Research, overlap checks,
domain assessment, and adversarial review were performed inline. Technical
rulings are recorded as cautious `pending - assumed` rows in
`knowledge-base/project/specs/feat-one-shot-12885-wallclock-parity/decision-challenges.md`
for the parent pipeline's batched CTO consult.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). There is
no brainstorm-produced `spec.md` in this one-shot spec directory, so the lane
default is deliberately broader than the engineering-only shape of the diff.

## Research Reconciliation — Spec vs. Codebase

The issue assumes no pre-merge parity test exists. Verified: the existing
canonical suites bind `required-checks.txt` to ruleset canonical JSONs and
workflow surfaces; `watch-wallclock-p90-11774.test.sh` tests fixture parity but
never compares the committed TSV against the committed required-checks file.
No current suite closes the committed-file edge in both directions.

The issue's optional hardening is narrower than the actual write surface once
`n` and report output are considered. The plan therefore widens the hardening
to every check-name-bearing emit site, per the write-boundary sweep rule, while
keeping the security scope explicitly display-only.

## User-Brand Impact

- **If this lands broken, the user experiences:** no direct user-facing artifact;
  engineers may see a false-red required `test` check or, worse, a false-green
  guard that allows CI latency bounds to drift.
- **If this leaks, the user's data / workflow / money is exposed via:** no user
  data path; the worst exposure is misleading internal CI/operator output.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the diff touches repository CI/test
  machinery only, not product UI, tenant data, credentials, billing, or public
  messaging, so even a broken outcome remains an internal engineering incident.

## Observability

The change repairs/enforces an observability chain, so this section is emitted
even though the deliverable is CI machinery rather than a production service.

```yaml
liveness_signal:
  what: required-checks ↔ wallclock-bounds parity assertion inside the required test context
  cadence: every pull_request and merge_group run of the test-scripts lane
  alert_target: GitHub required `test` check / merge queue rejection
  configured_in: plugins/soleur/test/required-checks-canonical-parity.test.sh plus .github/workflows/ci.yml `test-scripts` and aggregate `test` jobs

error_reporting:
  destination: GitHub Actions log for the failing shard leg and the aggregate `test` status
  fail_loud: named parity assertion failure listing every required-only or bounds-only offender

failure_modes:
  - mode: required check added without a bounds row
    detection: required-only offender appears in the parity assertion failure
    alert_route: test-scripts shard turns red, then aggregate `test` turns red
  - mode: stale bounds row remains after a required check is removed
    detection: bounds-only offender appears in the parity assertion failure
    alert_route: test-scripts shard turns red, then aggregate `test` turns red
  - mode: malformed or duplicate bounds row
    detection: comparator fails closed with the malformed row named
    alert_route: test-scripts shard turns red before merge
  - mode: hostile separator bytes in a wallclock check name
    detection: watch behavioral suite asserts no raw hostile bytes survive
    alert_route: test-scripts shard turns red before merge

logs:
  where: GitHub Actions logs for ci.yml test-scripts shards and wallclock-p90-watch runs
  retention: GitHub Actions retention window; standing tracker #12755 retains the weekly report history

discoverability_test:
  command: curl -sSf --max-time 10 'https://api.github.com/repos/jikig-ai/soleur/commits/main/check-runs?check_name=test&per_page=10' | python3 -c 'import json,sys; rs=json.load(sys.stdin).get("check_runs",[]); print(next((r.get("conclusion") for r in rs if r.get("conclusion") in {"success","failure"}), "absent"))'
  expected_output: success or failure
```

The probe is deliberately the required `test` check surface, not a static
source grep: the parity guard's operational signal is whether the required
pre-merge context is reporting a terminal verdict. It is unauthenticated,
finishes within preflight's 15-second cap through `--max-time 10`, and filters
`skipped` aggregate entries so draft-light/oracle-lane bookkeeping cannot
masquerade as the battery verdict. The weekly watch's existing failure path
remains covered by its tracker issue/comment surface above.

## Open Code-Review Overlap

Queried 102 open `code-review` issues on 2026-12-10. None names
`required-checks-canonical-parity.test.sh`, `watch-wallclock-p90-11774.sh`,
`watch-wallclock-p90-11774.test.sh`, `required-check-wallclock-bounds.tsv`,
`required-checks.txt`, or `test-affected-paths.sh`.

Open-PR scan found several unrelated PRs touching
`scripts/lib/test-affected-paths.sh`; this plan deliberately avoids editing
that collision-prone index. No open PR was found touching the two test files,
the watch script, `required-checks.txt`, or the bounds TSV.

## Functional Overlap

No existing repo mechanism compares the committed required-check population
with the committed wallclock-bounds population before merge. The weekly watch
derives and checks the same population after merge, so it is complementary
rather than duplicate enforcement. Community artifacts around generic CI check
name parity do not encode this repo's TSV schema, CLA split, parser semantics,
or guard-mutation requirements and are not worth a dependency.

## Guard Contract

### Guard 1 — committed required-checks ↔ wallclock-bounds parity

**Property.** Every non-comment required-check row has exactly one structurally
valid same-name wallclock-bounds row, and every structurally valid
wallclock-bounds `check_name` has exactly one same-name required-check row.

**Assembly.** The assembly is the complete committed contents of
`scripts/required-checks.txt` and
`scripts/required-check-wallclock-bounds.tsv`; both flow through the single
comparator in `plugins/soleur/test/required-checks-canonical-parity.test.sh`.
That suite flows through the `plugins/soleur/test/*.test.sh` registration glob,
the `test-scripts` CI job, and the aggregate required `test` context. There is
one chokepoint; no workflow-local second copy is introduced.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a fixture required-check row with no matching bounds row | RED, offender named |
| 2 | Add a fixture bounds row with no matching required-check row | RED, offender named |
| 3 | Add two simultaneous fixture offenders in either direction | RED, both offenders named |
| 4 | Make the derived required population empty | RED, non-vacuity/input error |
| 5 | Make a fixture bounds row malformed or duplicated but with a tempting matching first column | RED, malformed input named |
| 6 | Put a raw tab inside a fixture required-check name | RED, unrepresentable input named |
| 7 | Remove or neuter the new assertion block in the host suite | RED through the measured `print_results` floor |
| 8 | Reorder rows and add blank/comment rows without changing either set | GREEN positive control |

### Guard 2 — wallclock watch check-name emit sanitization

**Property.** No raw Unicode control (`Cc`), format (`Cf`), line-separator
(`Zl`), or paragraph-separator (`Zp`) character carried by a required or bounds
check name reaches wallclock-watch stdout, stderr, tracker body, or drift
comment output.

**Assembly.** The assembly is every check-name-bearing emit site in
`scripts/watch-wallclock-p90-11774.sh`: bounds-parser diagnostics, breach
diagnostics, report-body composition, comment composition, and the three
`--print-report` output sections. Raw associative-array keys and sentinel hash
inputs are internal comparison state, not emit sites.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Put U+2028/U+2029 bytes in a malformed or stale bounds `check_name` | RED if raw bytes survive stderr |
| 2 | Put ESC/CR or a bidi format character in a required name that reaches breach/report output | RED if raw bytes survive stdout/stderr/body output |
| 3 | Put `%0A`/`%0D` text in a name interpolated into a workflow command | RED if the unencoded digraph survives stderr |
| 4 | Put a raw tab in a required-checks row | RED as cannot-establish before tab-separated internal state is built |
| 5 | Put an invalid non-UTF-8 byte in a covered output fixture | RED if the raw byte survives rather than becoming replacement text |
| 6 | Bypass sanitization at any one enumerated emit site | RED in the site-specific behavioral row |
| 7 | Over-neutralize ordinary visible text | RED positive control; spaces, `%` in ordinary output, and accented letters must survive |
| 8 | Remove the sanitizer helper or make it identity | RED in every hostile-byte row |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Add a parity test (shell or CI gate) asserting every non-comment row of `scripts/required-checks.txt` has a matching `check_name` row in `scripts/required-check-wallclock-bounds.tsv`, and vice versa (no stale bounds)." | Proposed Solution 1; Implementation Phases 1–2; Guard 1 | mapped |
| 2 | "Fail pre-merge when a required check is added without a bound row." | Proposed Solution 1–2; required `test-scripts` → `test` wiring proof; Guard 1 mutation 1 | mapped |
| 3 | "If hardened, strip control/format chars from `bn` before echo." | Proposed Solution 3–4; Guard 2; explicit decision to include and widen the sweep to all check-name emit sites | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Extend the existing canonical parity suite | "shell or CI gate" | inferred — either form satisfies the ask; the existing suite is the smaller pre-merge shell implementation and avoids new registration metadata |
| Bidirectional comparator and mutation fixtures | "and vice versa (no stale bounds)" | asked |
| No new workflow job / reuse required `test` chain | "Fail pre-merge" | inferred — minimal implementation of pre-merge enforcement; avoids adding a new check that itself needs operational metadata |
| Malformed/duplicate/empty input fails closed | "matching `check_name` row" | inferred — a malformed row is not a consumable matching row, and silent skipping would make the guard vacuous |
| Bounds-parser hardening | "strip control/format chars from `bn` before echo" | asked |
| Sweep `n`, report bodies, comments, and print-report output too | "strip control/format chars from `bn` before echo" | inferred — same injection class at sibling check-name emit sites; required by the write-boundary sweep rule |
| Knowledge-base plan/decision artifacts | none | inferred — mandatory Soleur pipeline artifacts |

### Split Assessment

- Subsystems touched: 2 code roots — `plugins/soleur/test`, `scripts` (plus pipeline-only `knowledge-base/project` artifacts)
- Planned files: 5 total, 3 code/test files | Estimated changed lines: 250–350
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Implementation Phases

### Phase 1: Failing tests first

- Add the Test 13 fixture harness and expectations to
  `plugins/soleur/test/required-checks-canonical-parity.test.sh` before the
  comparator implementation, insofar as the suite structure permits.
- Add hostile-byte expectations to `scripts/watch-wallclock-p90-11774.test.sh`
  before editing the watch script.
- Run both targeted suites and record the expected new failures.
- Success criteria: new parity and sanitization rows fail for the intended
  reason; existing rows still pass.

### Phase 2: Implement the parity comparator

- Add `BOUNDS_FILE="scripts/required-check-wallclock-bounds.tsv"` as the simple
  repo-relative operand spelling and run the terminal comparison from the
  repository root; do not spell the real operand as `$REPO_ROOT/...`.
- Factor the suite parser into a logical-population helper while preserving
  `parse_ci_required`'s canonical CLA post-processing and Test 6's
  leading-comment invariant.
- Write the Python comparator once into the suite scratch directory. It reads
  a normalized required-name file plus the TSV, performs exact ASCII-LF/TSV
  parsing, structural validation, duplicate detection, bidirectional set
  comparison, all-offender diagnostics, and non-vacuous population checks.
- Add a small shell fixture wrapper that runs the logical required-population
  parser into a scratch file before invoking that comparator; do not duplicate
  the comparator logic for fixtures.
- Wire the real committed-file assertion without the wrapper hiding the edge:
  normalize `$CONFIG_FILE` to a scratch file, make the repository root the cwd
  on a line separate from the comparison, then invoke
  `python3 "$PARITY_COMPARATOR" "$REAL_REQUIRED_NORMALIZED" "$BOUNDS_FILE"`.
  The simple relative `$BOUNDS_FILE` operand is then both correct at runtime
  and derivation-visible.
- Success criteria: baseline real files pass; every mutation fixture fails with
  the named offender; positive controls pass.

### Phase 3: Implement output hardening

- Add the value/stream sanitizers to `scripts/watch-wallclock-p90-11774.sh`.
- Apply them at every emit site enumerated in the attack-surface table while
  preserving raw internal keys and sentinel inputs.
- Keep the existing exit vocabulary and tracker lifecycle unchanged.
- Success criteria: hostile fixture bytes do not survive any covered output;
  ordinary visible text survives; the existing 45-scenario behavior remains
  green apart from intentional sanitized rendering.

### Phase 4: Wiring, anti-vacuity, and targeted verification

- Verify the affected-test derivation selects the canonical parity suite for a
  `scripts/required-check-wallclock-bounds.tsv` diff with
  `TEST_GROUP=all bash scripts/test-all.sh --print-selection --paths=scripts/required-check-wallclock-bounds.tsv`;
  the suite receipt must carry selected bit `1`. The implementation must keep
  the TSV path as a visible `python3` argv operand; do not edit
  `scripts/lib/test-affected-paths.sh` unless that verification proves the
  derived edge impossible. If the index must be edited, re-open the collision
  assessment because several open PRs touch it.
- Update `print_results` in the canonical suite to the measured green-run
  assertion count; keep the watch suite floor at least at its current floor or
  raise it from measurement if appropriate.
- Run `bash -n` on edited shell files, both targeted suites, and the relevant
  derive/test-all print-mode verification.
- Success criteria: all targeted tests green; no fixture baseline or shard-table
  update is needed unless a separate mechanical guard proves otherwise.

## Files to Edit

- `plugins/soleur/test/required-checks-canonical-parity.test.sh`
- `scripts/watch-wallclock-p90-11774.sh`
- `scripts/watch-wallclock-p90-11774.test.sh`
- `knowledge-base/project/specs/feat-one-shot-12885-wallclock-parity/decision-challenges.md` (pipeline artifact)
- This plan file (pipeline artifact)

No planned edits: `.github/workflows/*`, `scripts/test-all.sh`,
`scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`,
`scripts/lib/test-affected-paths.sh`, `scripts/required-checks.txt`, or
`scripts/required-check-wallclock-bounds.tsv`.

## Acceptance Criteria

- [ ] The committed real files pass the new bidirectional parity assertion with
      non-empty populations on both sides.
- [ ] A fixture required-only offender fails pre-merge parity and is named; a
      fixture bounds-only offender also fails and is named.
- [ ] A fixture with two offenders reports both, proving the comparator does
      not stop at the first mismatch.
- [ ] Positive controls prove row order, blank lines, leading-whitespace
      comments, inline `#`, interior spaces, CLA inclusion, and U+00A0 wrapping
      present on both sides do not cause false failures; U+00A0 wrapping on
      only one side is a mismatch.
- [ ] Malformed arity, nonnumeric/nonpositive bounds, `margin_frac >= 2`,
      duplicate keys, and empty derived populations fail closed with useful
      diagnostics.
- [ ] The canonical parity suite remains in the existing auto-globbed required
      `test-scripts` chain; no new workflow job or required context is added.
- [ ] The canonical suite's `print_results` floor is updated to the measured
      green-run count and trips if the new block is removed or neutered.
- [ ] The watch script sanitizes every enumerated check-name-bearing emit site
      while preserving raw internal comparison keys.
- [ ] Hostile U+2028/U+2029, control-byte, invalid non-UTF-8, and bidi/format
      fixtures cannot be found in covered watch stdout/stderr/body/comment output;
      ordinary visible text remains readable.
- [ ] `%0A`/`%0D` text is percent-encoded in workflow-command diagnostics,
      raw CR/LF flatten there, and ordinary `%` remains readable in
      non-workflow-command report output.
- [ ] A tab-bearing required-check fixture exits cannot-establish before it can
      corrupt the watch's tab-separated samples/findings representation, and the
      diagnostic itself is sanitized.
- [ ] `bash plugins/soleur/test/required-checks-canonical-parity.test.sh` and
      `bash scripts/watch-wallclock-p90-11774.test.sh` both pass at the end.
- [ ] `bash -n` passes for both edited shell scripts.

## Test Scenarios

### Parity guard — unit-level deterministic shell/Python fixtures

- Given the committed files at their current 14-name parity baseline, when the
  comparator runs, then it exits green and reports a nonzero population count.
- Given a copied required-checks file with an added unbound name, when the
  comparator runs, then it exits red and the diagnostic names that name as
  required-only.
- Given a copied bounds TSV with an added stale name, when the comparator runs,
  then it exits red and the diagnostic names that name as bounds-only.
- Given two fixture offenders, when the comparator runs, then both appear in
  one diagnostic.
- Given the same set in different row order with comments and blank lines, when
  the comparator runs, then it exits green.
- Given byte-constructed U+00A0 wrapping on both sides, when the comparator
  runs, then it exits green; given wrapping on only one side, it exits red and
  proves Python Unicode trimming was not substituted for POSIX trimming.
- Given malformed/duplicate/empty input, when the comparator runs, then it
  exits red rather than skipping the row.

### Watch hardening — integration-level mock-`gh` fixtures

- Given a malformed bounds row whose key contains byte-constructed U+2028 or
  U+2029, when the parser emits `::error::`, then stderr contains the stable
  diagnostic but not the raw separator bytes.
- Given an empty-key malformed row or malformed margin field containing hostile
  bytes, when the raw-line/field diagnostic is emitted, then those bytes are
  neutralized there too.
- Given a covered output fixture containing an invalid non-UTF-8 byte, when the
  sanitizer processes it, then the raw byte cannot round-trip through
  `surrogateescape`; output carries replacement text instead.
- Given a stale bounds row containing bidi/format bytes, when the parser emits
  `::warning::`, then those bytes are neutralized.
- Given a required name containing hostile bytes that reaches an unbound,
  breach, report, or print-report surface, when output is captured, then raw
  hostile bytes are absent from every covered stream/file.
- Given a name containing `%0A` text in a workflow-command diagnostic, when
  stderr is captured, then the digraph does not survive unencoded.
- Given a required-checks fixture row containing a raw tab, when the watch
  starts, then it exits cannot-establish and never admits that name into the
  tab-separated internal representation.
- Given an ordinary name containing spaces, `%`, and accented letters, when
  non-workflow-command output is captured, then the visible name remains intact.
- Given no hostile bytes, when existing scenarios run, then exit codes and the
  tracker lifecycle remain unchanged.

No browser, production API, or external-service scenario applies.

## Success Metrics

- A one-line fixture addition in either input file turns the targeted parity
  suite red before merge.
- The committed baseline remains green without editing either population file.
- The weekly watch no longer emits raw control/format/separator bytes from
  check names in covered output.
- No new CI minute cost beyond a small addition to two existing suites; the
  parity comparator is millisecond-scale and the sanitizer runs only in the
  weekly/test path.

## Dependencies & Risks

- **Assertion-floor drift:** adding assertions without updating the measured
  floor weakens anti-vacuity. Mitigation: measure the green run and update the
  floor in the same change.
- **Parser drift:** the parity comparator deliberately duplicates some watch
  parsing policy. Mitigation: exact fixture controls and comments naming the
  paired semantics; future parser changes must update both.
- **Affected-selection miss:** hiding the TSV path behind stdin/env could leave
  local affected runs unaware. Mitigation: visible `python3` argv operand and
  explicit print-mode verification.
- **Collision risk:** `scripts/lib/test-affected-paths.sh` has several open-PR
  collisions. Mitigation: avoid editing it unless derivation verification proves
  it unavoidable.
- **Sanitizer precedent diff:** the closest repo precedent is `_pf_sanitize` /
  `_pf_scrub` in `apps/web-platform/infra/inngest-registry-probe.sh`: byte-wise
  `tr`/`sed` handling C0/DEL plus U+0085/U+2028/U+2029, with `_pf_scrub`
  translating rather than deleting to avoid token welding. This plan diverges
  deliberately in four ways: Python `unicodedata` covers all `Cc`/`Cf`/`Zl`/`Zp`
  members rather than three named separators; stream mode preserves intentional
  LF/TAB structure; workflow-command mode additionally escapes `%`; and no
  credential/DSN redaction is copied because check names are not credentials.
  Mitigation: hostile-byte fixtures cover the widened classes and ordinary-text
  positive controls catch overreach.
- **Committer-only residual:** hardening does not make malicious workflow/script
  edits safe in general. Mitigation: document the boundary and keep exploitability
  framing accurate.

## References & Research

- Issue: #12885
- Merged precursor PR: #12877
- Standing tracker: #12755; epic: #11556; original ratchet issue: #11774
- Existing parity suite: `plugins/soleur/test/required-checks-canonical-parity.test.sh`
- Watch implementation and tests: `scripts/watch-wallclock-p90-11774.sh`,
  `scripts/watch-wallclock-p90-11774.test.sh`
- Weekly workflow: `.github/workflows/wallclock-p90-watch.yml`
- CI chain: `.github/workflows/ci.yml` jobs `test-scripts` and aggregate `test`
- Parser/inputs: `scripts/required-checks.txt`,
  `scripts/required-check-wallclock-bounds.tsv`
- Prior archived decision record:
  `knowledge-base/project/specs/archive/20261117-181758-feat-one-shot-oracle-bound-row/decision-challenges.md`
- GitHub workflow-command documentation:
  <https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-commands>
- GitHub Actions security guidance:
  <https://docs.github.com/en/actions/reference/security/secure-use>
- GitHub CLI log escape-sequence advisory:
  <https://github.com/advisories/GHSA-CRC3-H8V6-QH57>

## Enhancement Summary

Deepen pass completed inline on 2026-12-10 (this harness has no agent-spawn
primitive; the panel lenses were applied as an inline review rather than
claimed as independent subagent runs).

### Verification performed in this pass

- `python3 scripts/lint-guard-contract.py` on this plan: PASS — 1 plan file,
  1 Guard Contract section, 2 guard entries.
- Scope Check halt: PASS — all three verbatim issue asks are mapped; every
  inferred row carries a justification; split assessment recommends one PR.
- PAT-shaped variable sweep: PASS — no matches.
- Markdownlint over the plan, decision record, and tasks artifact: PASS after
  fixing one MD012 blank-line violation. The repo's default ignore file excludes
  `knowledge-base/project/`; this validation was run with
  `--ignore-path /dev/null` so it was not vacuous.
- `technical-ruling-gate.sh --branch`: currently RED by design in this harness —
  eight technical rows remain explicit `pending - assumed` placeholders because
  no `soleur:engineering:cto` subagent primitive is available here. They are not
  planner-authored pseudo-rulings; the parent pipeline's batched CTO consult must
  replace them before PR-ready.
- Live citation checks: issue #12885 OPEN; PR #12877 MERGED; tracker #12755
  OPEN; epic #11556 OPEN; issue #11774 CLOSED.
- Fresh `origin/main` check (`370e4cfd1b`): 14 unique required rows, 14 unique
  bound rows, no set difference — the committed baseline remains green.
- Stack detection for plan review: `rails=no typescript=no source=plan`, so
  the applicable engineering lenses are correctness/architecture and code
  simplicity; no UI or brand-survival escalation applies.
- Executed the declared discoverability probe once after replacing the weaker
  static-source grep: `rc=0`, sub-second elapsed time, stdout `success`.
- Verified the pre-merge chain mechanically: `plugins/soleur/test/*.test.sh` is
  in `SUITE_GLOBS`, `test-scripts` runs `bash scripts/test-all.sh scripts`,
  aggregate `test` needs `test-scripts`, and neither population file appears in
  `scripts/ci-oracle-surface.txt`.
- Ran the print-selection probe against an intermediate implementation shape:
  the canonical suite receipt was selected bit `0` with no bounds-TSV edge even
  though `$BOUNDS_FILE` appeared in the real invocation, exposing the nested
  `$REPO_ROOT` extraction failure. Re-ran the same probe after moving to the
  simple repo-relative operand and repo-root cwd: `rc=0`, canonical suite
  selected bit `1`, and the bounds-TSV edge present.

### Key improvements applied by the deepen/review pass

- Added workflow-command percent-escape handling: `%0A`/`%0D` are injection
  digraphs even when the input contains no raw control byte, so `::error::` /
  `::warning::` interpolation must percent-encode `%` after Unicode-category
  sanitization. CR/LF themselves flatten to spaces rather than being carried
  as runner-decodable escapes.
- Closed a structural representation gap: tab-bearing required names are now
  rejected at ingestion because the watch carries samples/findings through
  tab-separated state. This lets output sanitization preserve intentional
  newline/tab structure without admitting attacker-controlled field separators.
- Expanded the emit sweep explicitly to the malformed-empty-key diagnostic
  that echoes the whole raw bounds row, not only diagnostics that interpolate
  the extracted `bn` key.
- Tightened parser parity beyond ordinary fixture rows: Python must use the
  same six-byte POSIX whitespace set as bash/awk and split records only on
  ASCII LF, with byte-constructed U+00A0 positive/negative controls proving
  the distinction.
- Made the affected-test edge structural rather than incidental: the real
  committed-file assertion must invoke `python3` with the bounds TSV visible as
  an argv operand, because derivation does not follow wrapper-local positional
  parameters. A live print-selection probe then falsified the naive nested
  `$REPO_ROOT/...` shape; a second probe validated the simple repo-relative
  `$BOUNDS_FILE` operand with the repository root as cwd.
- Replaced the static discoverability grep with a fast unauthenticated probe
  of the required `test` check's terminal verdict surface.
- Closed a byte-level sanitizer escape: Python's default text streams can
  round-trip invalid non-UTF-8 bytes through `surrogateescape`; explicit binary
  UTF-8 decode-with-replacement is now required and fixture-covered.

### New considerations discovered

- The parity comparator and watch intentionally duplicate a small amount of
  parsing policy; this redundancy is the guard. Any future parser semantic
  change must update both sides and their mutation fixtures together.
- Sanitization is display/output hardening only. It does not create a trust
  boundary against a committer who can edit the workflow or script itself.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform)

Loaded because repository stack detection matched them. This plan does not
modify the Next.js/TypeScript application; shell/CI machinery is the actual
implementation surface, so their app-specific verification guidance is not
applicable beyond the repository-wide test/lint discipline.
