---
title: "docs(legal): apply the 2026-12-09 CLO ruling — Q-3 markers (#10538) and the zot owner confirmation in the A7 form (#13688)"
date: 2026-12-09
slug: docs-apply-clo-q3-and-zot-owner-confirmation-markers
branch: feat-one-shot-13688-10538-owner-confirmation-markers
issue: 13688
closes: 13688
type: docs
lane: cross-domain
brand_survival_threshold: none
---

# docs(legal): apply the 2026-12-09 CLO ruling — Q-3 markers and the zot owner confirmation

## Enhancement Summary

**Deepened on:** 2026-12-09. The pass was kept proportionate to a six-file verbatim application: no external
research, no fan-out of skill or review agents. There are no libraries, APIs or runtime code involved, so Context7
and web search have nothing to add.

**Agents used:** `soleur:engineering:cto` (3 technical rulings), `soleur:engineering:review:code-simplicity-reviewer`
(plan review).

### Key Improvements

1. A plan-time simulation of all 16 edits (A1–A3, B1–B4, C1, D1, E1–E4, F1–F3) in scratch copies confirmed the following. Every anchor matches exactly
   once. The YAML frontmatter of all five records parses. markdownlint 0.50.1 is clean. `lint-encryption-posture.py`
   passes on the patched ledger. The T1 fidelity script is green on the patched tree and red on an unpatched 10479
   record.
2. The Scope Check was rebuilt to the Ask Mapping / Plan-Item Provenance / Split Assessment schema (Phase 4.12). An
   `## Observability` section was added because Phase 4.7 counts the ledger JSON as a non-docs path. Its probe is
   allowlisted (`python3`), measured at 5.1 s, and expects the literal `PASS`.
3. The diff-scope AC was changed to two-dot `origin/main` against the working tree. The three-dot form passes
   vacuously before a commit. The base drift was checked: the six targets are unchanged from `2cd4506ee2` to
   `0d20dec30e`.
4. T5 now names the four registered suite commands instead of an unspecified `test-all.sh` run.

### New Considerations Discovered

- The ledger does not survive a JSON round-trip byte-for-byte (1-space indent), so edits must be raw substring
  replacements.
- The relay times in the ruling (08:11:15Z) come from the comments' own stamp lines. The API `created_at` is 1–3 s
  later. The CTO ruled that the text is applied unchanged.
- No test pins the content of any of the six files. The trio-baseline census lesson does not fire because no test is
  edited.

Gates run in this pass: 4.6 User-Brand Impact (pass: threshold `none` with scope-out; no sensitive path),
4.7 Observability (pass after adding the section), 4.8 PAT sweep (0 hits), 4.9 UI wireframe (no UI surface, skipped),
4.10 Encryption Posture (no `.tf`/migration/cloud-init/compose file, and no new store or connection, so skipped),
4.11 Guard Contract (no guard deliverable, skipped), 4.12 Scope Check (pass), 4.13 Task Design (no new autonomous
task, skipped). The one cited rule ID resolves in AGENTS.md. All issue and comment numbers cited were resolved live.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). No `spec.md` exists for this branch; the only
domain this touches is Legal, and the CLO agent has already ruled.

## Overview

The CLO agent ruled on 2026-12-09 (binding, internal v1 sign-off; committed on this branch at
`knowledge-base/project/specs/feat-one-shot-13688-10538-owner-confirmation-markers/clo-ruling.md`, commit
`735e92c23c`) that two agent relays posted on 2026-12-09 are valid records:

- **Item 1 (Q-3).** #10538 comment 7544706139 records Q-3, the owner's own words for the 2026-11-13 acceptance.
  Four legal audit records and ledger `connections[6]` still say Q-3 is owner-pending and get "Superseded 2026-12-09"
  markers. #10538 then closes **by hand** as "not planned, superseded by #12742". It never closes as "completed", and
  the PR carries no closing keyword for it.
- **Item 2 (zot).** #10136 comment 7544706876 meets the A7 standard. The zot accepted-risk record gets its
  `## Owner confirmation` section and a marker. The two zot ledger justifications cite the confirmation. #13688
  closes as completed (`Closes #13688` in the PR body).

This PR edits exactly six files. It is a verbatim application of ruled legal wording: every inserted string is
copied byte-for-byte from a fenced block (or inline code span) of `clo-ruling.md`. No code, workflow or
infrastructure changes. No paraphrase, no "improvement".

## Research Insights

### Premise Validation (Phase 0.6)

Checked 2026-12-09, live:

| Reference | Live state | Holds? |
|---|---|---|
| #13688 (zot owner signature) | OPEN | yes, this PR closes it |
| #10538 (Q-3 home) | OPEN | yes; it closes by hand after merge, as "not planned" |
| #10205 (epic) | OPEN; line 39 is the `#13688` box under "What keeps this epic open (2026-12-09)"; line 42 "Parked, not blocking" lists `#10538 (CLO-owned legal record)` | yes |
| #10136 | CLOSED (completed) 2026-11-06 | yes, matches the zot marker text ("The issue stays closed") |
| #12742, #10479 | CLOSED (completed) | yes, consistent with the ruling's "superseded by #12742" |
| comment 7544706139 | on #10538, by the owner's account, created 2026-12-09T08:11:16Z; body stamps `Q3-RELAYED: 2026-12-09T08:11:15Z` | yes. The ruling quotes the relay's own stamp line (08:11:15Z), not the API `created_at` |
| comment 7544706876 | on #10136, created 2026-12-09T08:11:18Z; body stamps `ZOT-ACCEPTED-RISK-RELAYED: 2026-12-09T08:11:15Z` | yes (same note) |
| comments 6846245981 / 6645392554 / 6680118696 / 6582099901 / 6946870123 | exist on #10538 / #10136 / #10136 / #10136 / #10479 with the dates the ruling cites | yes |
| The six target files | present on `origin/main` (`2cd4506ee2`), byte-identical to this branch's HEAD | yes |

Collision pre-check (`collision-precheck.sh 13688` and `10538`): the only PR hit is #13808, this branch's own draft
PR. The foreign PIDs are `test-all.sh` runs in unrelated worktrees (`feat-one-shot-13626-…`,
`feat-one-shot-9294-trio-redate`). None of them is a duplicate of this work.

### Property List (Phase 0.6b)

1. P1: no legal record in the Q-3 chain still asserts, unmarked, that Q-3 is owner-pending once the relay is ruled a
   record.
2. P2: the zot record carries the A7-form confirmation evidence and states what it does and does not evidence.
3. P3: the ledger cells that say "pending" or "for owner confirmation" match the record.
4. P4: issue state matches the record after merge: #13688 closed completed, #10538 closed not planned, and the
   epic lines updated.

### Cut List

- "Repost the relays" → P1/P2 → the existing comments 7544706139 / 7544706876 already are the records (ruling NB-1).
  Cut.
- "Write a minute of the session" → P2 → ruled out by NB-1. Cut.
- A new guard/test pinning the marker text → no property in the list. The ruling restricts review to mismatch with
  the ruling, broken JSON, or lint. Cut.

### Lints and tests that cover these files (found by repo search)

The searches: `git grep -l 'encryption-posture-ledger' -- scripts tests test plugins apps .github`,
`git grep -l '<audit filename>' -- scripts tests test plugins apps .github`,
`git grep -l 'legal/audits' -- scripts tests …`, plus a grep across code for every old string being replaced.

| Gate | Covers | Wiring | Plan-time result on a simulated patch |
|---|---|---|---|
| `scripts/lint-encryption-posture.py --repo-sweep` (+ schema `scripts/encryption-posture-ledger.schema.json`; unit suite `scripts/lint-encryption-posture.test.sh`) | the ledger: schema, exception block (`justification` minLength 8, `tracking_issue`, `expires_on` date), parity | CI job `encryption-posture` (`.github/workflows/ci.yml`); `test-all.sh` `run_suite "scripts/lint-encryption-posture"` | **PASS**: `--ledger <patched copy>` → `26 stores, 23 connections, 0 unledgered, 0 failing checks -> PASS` (same as main) |
| `scripts/markdown-lint.sh` (markdownlint 0.50.1, `.markdownlint.json`; `knowledge-base/legal/` is NOT in `.markdownlintignore`) | all five `.md` records | lefthook `markdown-lint` pre-commit; CI `pr-quality-guards.yml` member `markdown-lint` (`--repo-sweep`) | **PASS** (rc=0) on all five simulated records |
| `scripts/lint-legal-registers.sh` (assertion (c), `DETERMINATION_PATTERN` over `knowledge-base/legal/audits/**`) | the four audit records + zot record | `test-all.sh` | **unaffected**: the ruling text has 0 matches for the pattern; the only target already matching (2026-11-17 record, 1 hit) is unchanged in that respect |
| `tests/scripts/argv-bearer-sweep` | consumes `2026-12-counsel-review-12742.md` (declared edge in `scripts/test-affected-kb-consumers.baseline.txt:378`) | `test-all.sh` affected-gate | must stay green; the F-4 bracket adds no argv/bearer-shaped text |
| `apps/web-platform/test/seo-config-rules.test.ts`, `apps/web-platform/infra/inngest-replace-preflight.test.sh`, `tests/scripts/lib/inngest-replace-preflight.sh` | read ledger rows (`cert_verification`, `disclosed_as`, `does_not_defend`, `exception` presence) | vitest / `test-all.sh` | **unaffected**: none reads `in_transit.tls` or `exception.justification`; no field they read changes |
| `apps/web-platform/infra/inngest-link-flip-workflow.test.sh` | asserts the path string `2026-12-counsel-review-12742.md` in the flip script's LEGAL line | `test-all.sh` | unaffected (path unchanged) |
| `scripts/lib/inngest-probe-row.test.sh` | allowlists the ledger as "prose in a ledger entry" | `test-all.sh` | unaffected |

**No legal-audit frontmatter or marker test pins any of these files' content.** A grep for every replaced string
(`are still pending`, `for owner confirmation (the A7 mechanism)`, `record (owner-pending)`,
`This review does not discharge it`, `Q-3 stays on #12742`) outside `knowledge-base/` hits only the ledger itself.
So there is no frontmatter/marker test to update, and the lesson about re-running
`tests/scripts/test-trio-baseline-census.sh` after editing a test that pins credential-bearing lines does **not**
fire: this PR edits no test. The YAML frontmatter of all five records was parsed with `yaml.safe_load` after the
simulated patch: all parse; 10479 `addenda` 3→4, 13-11 `addenda` 2→3 and `status: record`, zot gains `addenda`
(1 entry).

### Relevant learnings

- `2026-10-04-a-supersede-note-must-enumerate-what-it-supersedes-and-what-stays-live.md`: the scope of a correction
  is itself a claim. Here the CLO ruling owns that scope. This plan's job is fidelity, not re-scoping.
- `2026-09-27-a-status-flip-sweep-must-include-the-legal-registers-that-state-the-mechanism.md`: grep for every
  sentence the flip makes false. That sweep was the CLO ruling's job. This plan re-greps only to confirm that no
  code consumer pins the old strings (none does).

### Conventions

The ledger file uses 1-space JSON indentation, and a `json.dumps` round-trip does NOT reproduce it byte-for-byte
(measured). The three ledger edits must therefore be **in-place substring replacements** on the raw text (Edit
tool or `str.replace` with a count-of-one assertion), never a parse-and-redump. A plan-time simulation shows the
three replacements change exactly 3 lines (`diff | wc -l` = 12, i.e. 3 hunks × 4 lines).

## Files to Edit

1. `knowledge-base/legal/audits/2026-11-counsel-review-10479.md`
2. `knowledge-base/legal/audits/2026-11-13-a7-leg2-owner-extension-inngest-sdk-url-poll.md`
3. `knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md`
4. `knowledge-base/legal/audits/2026-12-counsel-review-12742.md`
5. `knowledge-base/legal/audits/2026-11-05-zot-private-network-accepted-risk-10136.md`
6. `scripts/encryption-posture-ledger.json`

## Files to Create

None. (This plan, its `tasks.md` and `decision-challenges.md` are pipeline artifacts under
`knowledge-base/project/`, outside the six-file product diff.)

## Anchor table (each anchor checked to occur exactly once on `origin/main` `2cd4506ee2`; the six files are unchanged through `0d20dec30e`)

Line numbers are as on `origin/main`. Per `cq-cite-content-anchor-not-line-number`, the implementer anchors on the
**content** column. The line column is a record of what was measured, not an edit address: line numbers shift after
the first insertion in a file.

| # | File | Ruling item | Anchor (content, exact) | Count | Line |
|---|---|---|---|---|---|
| A1 | 10479 | Q-3 bracket, `open_follow_ups` | `Q-3 stays on #12742. See 2026-12-counsel-review-12742.md.]"` (end of the Q-3 string's 2026-12-04 bracket, before its closing quote) | 1 | 19 |
| A2 | 10479 | `addenda` entry | `the two 2026-12-04 blockquotes under Open conditions carried, and 2026-12-counsel-review-12742.md"]` (frontmatter; the body's backticked `addenda: [` at line 123 is a quotation, not the field) | 1 | 21 |
| A3 | 10479 | body, "Q-3 in particular" | bullet `- Q-3 in particular:` (line 148); its 2026-12-04 blockquote `  > **Superseded 2026-12-04 (#12742), as to "go on #12742":**` | 1 / 1 | 148 / 150 |
| B1 | 13-11 | status | `status: record (owner-pending)` | 1 | 3 |
| B2 | 13-11 | `addenda` | `ledger date fires on the merge of PR #12884)"]` | 1 | 6 |
| B3 | 13-11 | H1 marker | H1 `# A7 ledger: owner extension, leg-2 Inngest \`sdk_url\` poll` (line 9); its marker `> **Superseded 2026-11-15 (#12737): this is a new acceptance after a lapse` | 1 / 1 | 9 / 11 |
| B4 | 13-11 | "Owner's words" bullet | bullet `- **Owner's words.**` (line 70); its 2026-11-17 blockquote `  > **Superseded 2026-11-17 (#10479), as to "(#10538 closes on the merge of PR #12737)":**` | 1 / 1 | 70 / 72 |
| C1 | 17-11 | first bullet of "Owner items" | heading `## Owner items` (line 124); bullet `- The owner's own words for the 2026-11-13 acceptance (Q-3) stay owner-pending on #12742.` (126), wrapped to `  concern this renewal and do not supply them after the fact.` (127) | 1 / 1 / 1 | 124 / 126–127 |
| D1 | 12742 | F-4 string | `If PR #13531 closes unmerged, Q-3 stays on #12742. This review does not discharge it."` (end of the F-4 entry in `open_follow_ups`; `F-4` occurs once in the file) | 1 | 22 |
| E1 | zot | `related` | `related: [10136, 10538, 10479, 8624, 6897]` | 1 | 5 |
| E2 | zot | `addenda` | key absent (`addenda:` count 0); added after `related:` before the closing `---` | 0 | 5→6 |
| E3 | zot | `## Owner confirmation` | heading (57) through `Until the owner confirms, the ledger rows cite the ruling plus this posted-for-confirmation record.` (65). The ruling's as-filed lines are **byte-identical** to main's lines 57–65 (`diff` empty) | 1 / 1 | 57 / 65 |
| E4 | zot | last bullet of "What this does not do" | heading `## What this does not do` (67); bullet `- It does not close #10136; the issue closes when the owner confirmation lands and the ledger PR` (72) / `  merges.` (73, end of file, trailing `\n`) | 1 / 1 / 1 | 67 / 72–73 |
| F1 | ledger | `connections[6].in_transit.tls` | `(agent-filed; the owner's own words for it, Q-3, are still pending)` | 1 (raw text) | 698 |
| F2 | ledger | `connections[1].in_transit.exception.justification` | `The record is re-posted on #10136 as comment 6645392554 for owner confirmation (the A7 mechanism).` | 1 | 620 |
| F3 | ledger | `connections[4].in_transit.exception.justification` | `Re-posted on #10136 as comment 6645392554 for owner confirmation (the A7 mechanism).` (capital R; does not overlap F2's lowercase `re-posted`) | 1 | 665 |

Ledger row identities: `connections[1]` = `web hosts -> zot registry (10.0.1.30:5000)`, `connections[4]` =
`GitHub Actions runner -> zot registry over the CF Tunnel (registry.<base> -> tcp://10.0.1.30:5000)`,
`connections[6]` = `dedicated inngest host -> web-platform app sdk_url poll (…)`. `expires_on` is `2027-01-31` on
rows 1 and 4 before and after; row 6 has no exception block.

## Implementation Phases

**Source of every inserted string:** the fenced blocks of `clo-ruling.md`, in order:
`[0]` 10479 Q-3 bracket · `[1]` 10479 addenda entry · `[2]` 10479 body marker (starts with the `  >` joiner) ·
`[3]` 13-11 H1 marker · `[4]` 13-11 Owner's-words marker · `[5]` 17-11 Owner-items marker · `[6]` 12742 F-4 bracket ·
`[7]` #10538 closing comment (post-merge, not a file edit) · `[8]` zot `## Owner confirmation` section in full ·
`[9]` zot "What this does not do" marker. Inline-code strings in the ruling's bullets supply B1, B2, E1, E2 and
F1–F3. Copy them programmatically or by exact paste. Do not retype.

### Phase 1 — four Q-3 records

1. **10479 (A1–A3).**
   - A1: insert block `[0]` (it begins with a space: ` [Superseded 2026-12-09 …]`) immediately after
     `See 2026-12-counsel-review-12742.md.]` and before the closing `"` of the Q-3 entry.
   - A2: append `, ` + block `[1]` (the entry is already double-quoted in the ruling) before the final `]` of the
     frontmatter `addenda` array.
   - A3: insert block `[2]` (two lines: `  >` then `  > **Superseded 2026-12-09 (#10538), as to "are pending":** …`)
     directly after the 2026-12-04 blockquote line, with no blank line between. This is the ruled joiner. The existing
     blank line that follows, and the next bullet, stay as they are.
2. **13-11 (B1–B4).**
   - B1: `status: record (owner-pending)` → `status: record`.
   - B2: append `, "2026-12-09 Q-3 marker (#10538, comment 7544706139): see the 2026-12-09 markers under the H1 and the 'Owner's words' bullet"`
     inside the `addenda` array.
   - B3: after the H1's existing 2026-11-15 marker line, insert a blank line, then block `[3]` (top-level `> `).
   - B4: after the 2026-11-17 blockquote under "Owner's words", insert a blank line, then block `[4]` (`  > `,
     indented to the bullet). The existing blank line and next bullet follow.
3. **17-11 (C1).** After line `  concern this renewal and do not supply them after the fact.`, insert a blank line,
   block `[5]` (`  > `), and a blank line before the second bullet.
4. **12742 (D1).** Insert block `[6]` (begins with a space) after `This review does not discharge it.` and before the
   closing `"` of F-4.

Separator choice (B3, B4, C1, E3 marker, E4) — **Ruled by CTO agent, 2026-12-09: A - blank-line separation; a
separate blockquote is the house idiom for stacked markers (13-11 lines 69–73; MD028 disabled at
`.markdownlint.json`). Option B would merge the marker into the preceding blockquote paragraph and change how the
existing text renders. File 1 keeps the ruled `  >` joiner. Match the indent of the host bullet.** Recorded in
`decision-challenges.md`.

### Phase 2 — zot record (E1–E4)

1. E1: `related: [10136, 10538, 10479, 8624, 6897]` → `related: [10136, 10538, 10479, 8624, 6897, 13688, 10205]`.
2. E2: add the line
   `addenda: ["2026-12-09 owner confirmation in the A7 form (#13688; #10136 comment 7544706876; CLO agent ruling 2026-12-09): see 'Owner confirmation' and the marker under 'What this does not do'"]`
   directly after `related:` (before `---`).
3. E3: replace the section from `## Owner confirmation` up to (not including) `## What this does not do` with block
   `[8]` followed by one blank line. Lines 57–65 are kept byte-for-byte, since block `[8]` begins with them
   (verified). The net effect is pure addition after line 65.
4. E4: after `  merges.`, append a blank line and block `[9]` (`  > `), ending with a single trailing newline.

### Phase 3 — ledger (F1–F3)

Three raw-text replacements. Each asserts `count(old) == 1` before replacing, and every new string is copied from
the ruling:

- F1 old → new: `(agent-filed; the owner's own words for it, Q-3, are still pending)` →
  `(agent-filed; the owner's own words for it, Q-3, were given in session on 2026-12-09 and relayed in #10538 comment 7544706139; they do not move its time)`
- F2, F3: per ruling Item 2 §2 (each new string = old string with the final `.` replaced by
  `; the owner confirmed it in the A7 form, in their own words relayed on #10136 as comment 7544706876 (2026-12-09, #13688; comment 6680118696 of 2026-11-06 had recorded a confirmation without the owner's words).`).

`expires_on` stays unchanged. No other ledger byte changes.

### Phase 4 — verify

```bash
# 1. exactly six files changed vs origin/main (plus this branch's knowledge-base/project/ artifacts).
#    Two-dot form against the working tree: it sees uncommitted edits too, so it cannot pass vacuously pre-commit.
git fetch -q origin main && git diff --name-only origin/main -- ':!knowledge-base/project' | sort
# 2. ledger: valid JSON, lint green, expires_on unchanged, exactly 3 lines differ
python3 -c 'import json;json.load(open("scripts/encryption-posture-ledger.json"))'
python3 scripts/lint-encryption-posture.py --repo-sweep        # expect "... 0 failing checks -> PASS"
git diff origin/main -- scripts/encryption-posture-ledger.json | grep -c '^[-+] '   # expect 6 (3 removed + 3 added)
jq -r '.connections[1,4].in_transit.exception.expires_on' scripts/encryption-posture-ledger.json   # 2027-01-31 twice
# 3. markdown lint over the five records
bash scripts/markdown-lint.sh knowledge-base/legal/audits/2026-11-counsel-review-10479.md \
  knowledge-base/legal/audits/2026-11-13-a7-leg2-owner-extension-inngest-sdk-url-poll.md \
  knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md \
  knowledge-base/legal/audits/2026-12-counsel-review-12742.md \
  knowledge-base/legal/audits/2026-11-05-zot-private-network-accepted-risk-10136.md
# 4. legal registers lint
bash scripts/lint-legal-registers.sh
# 5. fidelity: every ruling block occurs verbatim in its target (see Test Scenarios T1)
```

Fidelity check (T1) as a script the implementer runs from the worktree root. It asserts each ruling fenced block
and inline string appears **exactly once** in its target, and each old string is gone (F1–F3, B1, E1):

```bash
python3 -I - <<'EOF'
import re
R=open("knowledge-base/project/specs/feat-one-shot-13688-10538-owner-confirmation-markers/clo-ruling.md").read()
B=[b.rstrip("\n") for b in re.findall(r"```(?:text|markdown)\n(.*?)```", R, re.S)]
assert len(B)==10, len(B)
A="knowledge-base/legal/audits/"
T={0:A+"2026-11-counsel-review-10479.md",1:A+"2026-11-counsel-review-10479.md",2:A+"2026-11-counsel-review-10479.md",
   3:A+"2026-11-13-a7-leg2-owner-extension-inngest-sdk-url-poll.md",4:A+"2026-11-13-a7-leg2-owner-extension-inngest-sdk-url-poll.md",
   5:A+"2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md",6:A+"2026-12-counsel-review-12742.md",
   8:A+"2026-11-05-zot-private-network-accepted-risk-10136.md",9:A+"2026-11-05-zot-private-network-accepted-risk-10136.md"}
for i,f in T.items():
    n=open(f).read().count(B[i]); assert n==1,(i,f,n)
L=open("scripts/encryption-posture-ledger.json").read()
for s in ["Q-3, were given in session on 2026-12-09 and relayed in #10538 comment 7544706139; they do not move its time)",
          "The record is re-posted on #10136 as comment 6645392554 for owner confirmation (the A7 mechanism); the owner confirmed it",
          "Re-posted on #10136 as comment 6645392554 for owner confirmation (the A7 mechanism); the owner confirmed it"]:
    assert L.count(s)==1, s
for s in ["Q-3, are still pending", "(the A7 mechanism)."]:   # the latter: 2 on main, 0 after F2+F3
    assert s not in L, s
z=open(T[8]).read(); assert "related: [10136, 10538, 10479, 8624, 6897, 13688, 10205]" in z
assert "status: record (owner-pending)" not in open(T[3]).read()
print("fidelity OK")
EOF
```

Then run the four affected suite commands listed under Test Scenarios T5. Before stopping a local battery to rely on
CI, read the verdicts of the suites that already finished.

## Post-merge (the parent pipeline runs these; not part of the six-file diff)

1. **Close #10538 as "not planned".** Use block `[7]` of the ruling (Item 1 §6), filled with the PR number and merge
   sha:
   `gh issue close 10538 --reason "not planned" --comment "<block [7] with #<N> and <merge sha> substituted>"`.
   Never "completed". Re-read `gh issue view 10538 --json state,stateReason` afterwards and expect
   `CLOSED NOT_PLANNED`.
2. **Comment on #13688** (GitHub closes it as completed via `Closes #13688` in the PR body). The comment cites the
   merge commit and #10136 comment 7544706876, and says "confirmed in the A7 form", never "signed". If the auto-close
   did not fire, close it with `--reason completed`.
3. **Epic #10205.** Re-read the live body (`gh issue view 10205 --json body`), then edit only two lines:
   (a) tick the `- [ ] #13688 — owner signature …` box under "## What keeps this epic open (2026-12-09)", citing the
   PR; (b) remove `#10538 (CLO-owned legal record)` from the "Parked, not blocking:" line, keeping its list
   punctuation well-formed. As of 2026-12-09 those are body lines 39 and 42. Change no other line. Write via
   `gh issue edit 10205 --body-file`, using a body produced by a 2-line substitution on the freshly read text,
   and diff it before writing.

## Open Code-Review Overlap

None. 101 open `code-review` issues were checked against all six paths; there were zero matches.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "the four records under knowledge-base/legal/audits/ (...) get the Q-3 markers" | Phase 1 (A1–A3, B1–B4, C1, D1) | mapped |
| 2 | "the zot accepted-risk record (2026-11-05) gets its Owner confirmation section and marker" | Phase 2 (E1–E4) | mapped |
| 3 | "scripts/encryption-posture-ledger.json gets three in-cell string replacements" | Phase 3 (F1–F3) | mapped |
| 4 | "Each old string must occur exactly once. expires_on is unchanged." | Anchor table F1–F3 + Phase 4 / AC3 | mapped |
| 5 | "Change exactly six files and nothing else" | Files to Edit + AC1 | mapped |
| 6 | "The plan must name the encryption-posture ledger lint and the legal-audit frontmatter/marker tests that cover these files" | Research Insights, lints-and-tests table | mapped |
| 7 | "check, for each target file, that the anchor each marker is placed under (...) exists exactly once on main, and record its line" | Anchor table | mapped |
| 8 | "After merge (record in the plan; the parent runs these, not you)" | Post-merge 1–3 | mapped |
| 9 | "Do not paraphrase or \"improve\" them." | Phase 4 T1 fidelity script + AC2 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phases 1–3 (the six-file edit) | "Apply, verbatim, the binding CLO agent ruling of 2026-12-09" | asked |
| Anchor table | "exists exactly once on main, and record its line" | asked |
| T1 fidelity script | "Reviewers may flag only a mismatch with the ruling file or a broken JSON or lint" | asked |
| Post-merge section | "record in the plan; the parent runs these" | asked |
| Blank-line separator for the markers outside file 1 | none: the ruling is silent | inferred — justification: without a separator the inserted line becomes a lazy continuation of the preceding blockquote paragraph and changes how the existing ruled text renders; the CTO ruled the house idiom (see decision-challenges.md) |
| `## Observability` section | none | inferred — justification: deepen-plan Phase 4.7 treats `scripts/encryption-posture-ledger.json` as a non-docs path, so the gate requires the section; it declares the existing lint as the signal and adds no mechanism |

### Split Assessment

- Subsystems touched: 2 — `knowledge-base/legal/`, `scripts/`
- Planned files: 6 | Estimated changed lines: about 50 (measured on the plan-time simulation: +45/-6 across the five records, 3 changed lines in the ledger)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR (the ruling binds all items to one PR)

## User-Brand Impact

**If this lands broken, the user experiences:** nothing user-facing changes. These are internal legal records and a
ledger read by a lint. A broken result would be a legal record that misquotes the CLO ruling, or a ledger that fails
`lint-encryption-posture.py`, which turns CI red.

**If this leaks, the user's data / workflow / money is exposed via:** no new exposure vector. The text adds issue
and comment ids and dates. It carries no credential, endpoint or personal data. The owner's words quoted are already
public in issue comments.

**Brand-survival threshold:** none

- threshold: none, reason: a verbatim docs and ledger-prose application of an already-binding CLO ruling, with no
  runtime, data-path or published-legal-document change.

## Observability

No runtime surface changes. The only machine consumer of an edited file is the posture lint, which already runs in
CI. This section declares that existing signal and adds nothing.

```yaml
liveness_signal:
  what: "lint-encryption-posture.py --repo-sweep prints its PASS summary line over the edited ledger"
  cadence: "every PR and every push to main (ci.yml job encryption-posture)"
  alert_target: "the PR's required CI checks (a red encryption-posture job)"
  configured_in: ".github/workflows/ci.yml (job encryption-posture)"
error_reporting:
  destination: "CI job log and PR check status; no runtime component emits anything"
  fail_loud: "yes: the lint exits non-zero on any failing check, which turns the job red"
failure_modes:
  - mode: "a replacement breaks JSON or the schema (e.g. an unescaped quote)"
    detection: "lint-encryption-posture.py load/schema stage, plus T2 json.load"
    alert_route: "red encryption-posture check on the PR"
  - mode: "a marker is paraphrased, duplicated or placed in the wrong file"
    detection: "Phase 4 T1 fidelity script (exact-once match of every ruling block)"
    alert_route: "work-phase verification fails before commit; review checks against the ruling"
  - mode: "markdown structure broken by an insertion"
    detection: "scripts/markdown-lint.sh (lefthook pre-commit and the pr-quality-guards markdown-lint member)"
    alert_route: "blocked commit or red guards check"
logs:
  where: "GitHub Actions run logs for ci.yml and pr-quality-guards.yml"
  retention: "GitHub Actions default log retention for the repository"
discoverability_test:
  command: "python3 scripts/lint-encryption-posture.py --repo-sweep"
  expected_output: "PASS"
```

Measured 2026-12-09: the command runs in 5.1 s locally (under preflight Check 10's 15 s cap) and prints
`encryption-posture: 26 stores, 23 connections, 0 unledgered, 0 failing checks -> PASS`, both on main and on the
simulated patched ledger.

## Domain Review

**Domains relevant:** Legal

### Legal

**Status:** reviewed
**Assessment:** carried forward from the binding CLO agent ruling of 2026-12-09 (`clo-ruling.md`). That ruling is
itself the legal review of every string this PR adds. A second CLO pass would review its own text. Review scope for
this PR is fixed by the brief: mismatch with the ruling file, broken JSON, or lint.

No Product/UX surface: no file under the UI-surface globs, so tier NONE. No regulated-data code surface, so the
GDPR gate is skipped. No infrastructure, so the IaC gate is skipped. No code under `apps/*/server|src|infra` or
`plugins/*/scripts`. The `## Observability` section exists only because deepen-plan Phase 4.7 counts the ledger
JSON as a non-docs path. There is no new store and no new
connection. The ledger edit is in-cell prose on existing rows, and the Encryption Posture detection globs do not
match, so that section is skipped. No guard is added, so there is no Guard Contract. No architectural decision,
so there is no ADR/C4 change.

## Acceptance Criteria

- [ ] AC1: after `git fetch origin main`, `git diff --name-only origin/main -- ':!knowledge-base/project'` (two-dot,
  working tree) lists exactly the six Files to Edit. Base: whatever `origin/main` is at run time. The six targets
  were re-checked unchanged between the anchor base `2cd4506ee2` and `0d20dec30e` (2026-12-09). If a later main
  touches any of them, re-run the Anchor-table counts before editing.
- [ ] AC2: the T1 fidelity script prints `fidelity OK`. Every ruling block `[0]–[6]`, `[8]`, `[9]` occurs exactly
  once in its target, and the F1–F3 new strings occur once with the old strings gone.
- [ ] AC3: `python3 scripts/lint-encryption-posture.py --repo-sweep` → `0 failing checks -> PASS`. The ledger parses
  as JSON. Exactly 3 ledger lines differ from `origin/main`. `expires_on` is `2027-01-31` on `connections[1]` and
  `connections[4]`.
- [ ] AC4: `scripts/markdown-lint.sh` passes on the five records, and `scripts/lint-legal-registers.sh` passes.
- [ ] AC5: the YAML frontmatter of all five records parses. 13-11 reads `status: record`. 10479 has 4 `addenda`,
  13-11 has 3, and zot has 1. zot `related` ends `13688, 10205]`.
- [ ] AC6: the zot record's original lines 57–65 are unchanged (diff shows only additions inside the Owner
  confirmation section).
- [ ] AC7: the PR body carries `Closes #13688` and `Ref #10538`, and no closing keyword for #10538.
- [ ] AC8 (post-merge, parent): #10538 is `CLOSED NOT_PLANNED` with the block `[7]` comment. #13688 is closed
  completed with the "confirmed in the A7 form" comment. Epic #10205 has only its two named lines changed.

## Test Scenarios

- T1 fidelity: the script in Phase 4. Red if any block is paraphrased, duplicated or misplaced into the wrong file.
- T2 ledger lint and JSON (AC3).
- T3 markdownlint and legal-registers lint (AC4).
- T4 frontmatter parse (AC5): `python3 -c 'import yaml,sys; [yaml.safe_load(open(f).read().split("---\n")[1]) for f in sys.argv[1:]]' <five files>`.
- T5 affected suites. Run each registration's own command directly, as registered in `scripts/test-all.sh`, rather
  than a full `test-all.sh` run:
  `bash scripts/lint-encryption-posture.test.sh` (`run_suite "scripts/lint-encryption-posture"`),
  `bash scripts/lint-legal-registers.test.sh` and `bash scripts/lint-legal-registers.sh`
  (`lint-legal-registers-unit` / `-live`), and `bash tests/scripts/test-argv-bearer-sweep.sh`
  (`tests/scripts/argv-bearer-sweep`, the declared consumer of the 12742 record). All must be green. CI's
  affected gate runs the full selection anyway. If any of these is stopped to rely on CI, first read the verdicts
  of the ones that finished.
  Baseline on the unchanged tree (2026-12-09): `lint-legal-registers.sh` passed in 1 s.
  `test-argv-bearer-sweep.sh` was still running at a 300 s `timeout` (rc=124, "the sweep ended before its
  verdict"), so it is slow, not red. Run it with no short timeout, or rely on CI for it after reading the
  other verdicts.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will
  fail `deepen-plan` Phase 4.6. Filled above.
- **Do not re-serialize the ledger.** `json.dump` changes the 1-space formatting of all 1163 lines. Use raw substring
  replacement.
- **F2/F3 overlap trap.** F3's old string `Re-posted on #10136 …` is a suffix-shape of F2's sentence but differs in
  case (`The record is re-posted` vs `Re-posted`). Each occurs exactly once (case-sensitive). Do not use a
  case-insensitive replace.
- **Leading space.** Blocks `[0]` and `[6]` begin with a space, which separates the new bracket from the previous
  `]`. Copy it.
- **10479 `addenda: [` occurs twice.** Line 123 is a backticked quotation in the body. Anchor A2 on the frontmatter
  tail string, not on `addenda: [`.
- **Owner's words.** The quoted guillemet text `«…»` and the em dash `—` are non-ASCII. Copy them as bytes and do
  not let an editor normalize them.
- **Timestamps.** The ruling's `08:11:15Z` is the relay's own stamp line (`Q3-RELAYED` / `ZOT-ACCEPTED-RISK-RELAYED`).
  The API `created_at` values are 08:11:16Z / 08:11:18Z. This is not a mismatch to "fix": reviewers may flag only a
  mismatch with the ruling file.
- **No closing keyword for #10538** anywhere in the PR title or body (`Closes`/`Fixes`/`Resolves #10538`). GitHub
  would close it as "completed", which the ruling forbids.
