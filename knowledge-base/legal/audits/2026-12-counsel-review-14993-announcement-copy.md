---
title: "Counsel review audit - PR #14993 announcement copy (Mistral Vibe + DSH dev-channel announcement): CLO copy sign-off ruling under gate #14821 / roadmap L47"
type: counsel-review
date: 2026-12-30
issue: 14821
pr: 14993
related: [14959, 14816, 14815, 14491]
head_read: "b985f6967d436d0a53ce7f84c091ad0f1fa4b0a4"
status: "CLEARED at head 453ea653e8 by CLO re-review 2026-12-30 (re-evaluation trigger 1; all prior FAIL findings cured, R1 edit clean); copy unchanged since that head; scheduling BLOCKED pending operator ready+merge of PR #14993 and a publish_date; R5 standing for the publish date"
disposition: "CLEARED for the copy at head 453ea653e8 (CLO re-review 2026-12-30, ruling posted on PR #14993 and issue #14821; second addendum below). Operator written acceptances R1/R3/R4 recorded 2026-12-30. Scheduling remains BLOCKED pending: operator ready+merge of PR #14993 and a publish_date (operator: 'now' = earliest feasible; the follow-up PR flipping status draft->scheduled pins the exact date). R2 discharged by Edit 4; R5 standing re-verification on the publish date. Internal CLO-agent attestation on draft material, not external legal advice; the operator retains an optional veto."
brand_survival_threshold: single-user incident
re_evaluation_triggers: "1. Any commit after this head read that changes the announcement copy, the tagged handles, or the disclosed defaults (this audit and a mechanical merge of main are excepted). OR 2. Upstream drift before the publish date: DSH (Developer Preview) or Mistral Vibe v3.2.9+ changing default privacy/telemetry settings or the documented capability gaps — re-verify against upstream SAFETY.md and plugins/soleur/vibe/INSTRUCTIONS.md on the publish date. OR 3. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel)."
---

# Counsel review audit - PR #14993 announcement copy: CLO copy sign-off ruling under gate #14821

**Disclaimer.** Internal CLO-agent attestation on draft material. It is not legal advice, and no outside counsel has reviewed it. The operator retains an optional veto.

**Scope.** Read-only review of the exact draft copy in `knowledge-base/marketing/distribution-content/mistral-vibe-dsh-support.md` at head `b985f6967d` (PR #14993, status: draft — inert until the operator sets `publish_date` and flips to `scheduled`). Gate: open issue #14821 and roadmap row L47 require `soleur:legal:clo` sign-off on the exact public copy before any developer-channel announcement (French *Code de la consommation* Art. L.121-2; zero "EU-sovereign", "GDPR-certified", or "zero telemetry" phrasing; default-on telemetry opt-out and measured capability gaps disclosed). PR #14959 (merged 2026-12-30) shipped the public install docs and deferred this review here. No files were written by the reviewing agent; this audit records its ruling.

## (a) Verdict

**NOT CLEARED as written** at head `b985f6967d`. Prohibited phrasing is absent and most required disclosures are present, but the draft failed on three points: (1) a material omission about DSH's default-on data egress (Art. L.121-2 misleading-omission exposure), (2) the X thread never disclosing the telemetry opt-out mechanism the L47 gate requires, and (3) no non-affiliation disclaimer travelling with the copy while third-party handles are tagged. All three were curable with the minimal exact edits in (c), which the operator directed be applied; with Edits 1-5 applied and the written acceptances in (d) recorded, the copy is clearable.

## (b) Per-check findings at head b985f6967d

1. **Prohibited phrasing — PASS.** Zero matches for `EU-sovereign`, `GDPR-certified`, `zero telemetry` and close variants (`sovereign`, `certified`, `no telemetry`, `privacy-first`, `GDPR compliant`) across the full draft.
2. **Required disclosures — MIXED.**
   - Telemetry default-on + opt-out: Discord PASS ("telemetry is on by default (set enable_telemetry = false in ~/.vibe/config.toml to opt out)"); X thread FAIL — Tweet 2 said only "telemetry on by default" with no opt-out mechanism anywhere in the three tweets.
   - Measured capability gaps (Vibe): PASS — depth-1 subagents, advisory session_end hooks, matching ADR-359 and the published getting-started page verbatim.
   - DSH Developer Preview status: PASS.
   - BSL 1.1 source-available (never "open-source"): PASS — LICENSE verified (Licensor: Jikigai; Change License: Apache-2.0).
   - "You pay your own model usage": PASS — consistent with #14491 D10 (Jikigai-keyed Mistral runs remain PROHIBITED; zero Jikigai-billed credentials).
   - DSH privacy default: FAIL — see check 5.
3. **Substantiation of factual claims — PASS (one minor caveat).** "70 agents, 114 skills" verified exactly against origin/main (70 agent .md files; 114 skill directories with SKILL.md); "eight harnesses" verified against the published getting-started list; versions (v3.2.9+, Agent Plugins 1.0, mistral-vibe==3.2.9) and both install commands byte-identical to the published docs; all URLs returned HTTP 200; tweet char labels accurate (276/267/262 raw; Discord 1173/2000). Caveat (non-blocking): Discord "two new harnesses" could read as both newly shipped — DSH has been publicly documented since v3.476.0/#14816.
4. **Third-party implication risk — FAIL as written.** The copy tags @MistralVibe, @deepseek_ai and @MistralAI under the title "Soleur now runs on Mistral Vibe and DSH" with zero non-affiliation language; the README/getting-started disclaimer does not travel with a Discord post or X thread. Additional findings: (i) no official source for the three handles is recorded in the repo — handle correctness was operator-attested only, not independently verified (X serves 200 behind an auth wall); (ii) internal inconsistency — Discord attributes the Vibe docs URL to "@MistralVibe on X" while Tweet 3 attributes the same URL to "@MistralAI".
5. **Art. L.121-2 / GDPR exposure — FAIL (one material omission; otherwise clean).** The copy said "DSH is an upstream developer preview -- review its privacy settings before pointing it at proprietary repos", but the canonical disclosures (plugins/soleur/dsh/INSTRUCTIONS.md, README, getting-started) state DSH ships with "Upload session log when using the official model API" enabled by default, plus OpenTelemetry telemetry, plus auxiliary tasks that may send repository/session context to DeepSeek endpoints even on third-party or local models. "Review its privacy settings" implies the risk is dormant until configured; the documented reality is default-on egress. Recommending DSH in a public announcement while omitting a default-on data-upload behavior is a misleading omission under Art. L.121-2 and creates GDPR transparency exposure for EU readers. This had to be fixed in copy, not accepted as residual risk. No other exposure found: no prohibited phrasing, no unsubstantiated superiority claims, costs disclosed adjacent to "Free", Vibe gaps disclosed, and the draft touches no docs/legal/*, pricing, or index surfaces (ADR-291 Segment B discipline).

## (c) Minimal exact edits (applied by the operator's direction in the commit following this head read)

- **Edit 1 (Discord, required):** DSH sentence now reads "DSH is an upstream developer preview that enables session-log upload and telemetry by default and may send session context to DeepSeek endpoints even on local models -- review and disable those settings before pointing it at proprietary or EU repos."
- **Edit 2 (Discord, required):** non-affiliation line appended after "Try it and tell us what breaks.": "Soleur is an independent project and is not affiliated with or endorsed by Mistral AI or DeepSeek; Mistral Vibe and DeepSeek Harness are trademarks of their respective owners."
- **Edit 3 (Tweet 2, required):** final sentence now "Then /soleur:go. Gaps: depth-1 subagents, advisory session_end hooks. Telemetry on by default; opt out: enable_telemetry=false." (279/280 chars; install commands unchanged).
- **Edit 4 (X thread, applied in place of written risk acceptance R2):** 4th reply tweet added: "Soleur is an independent project, not affiliated with or endorsed by Mistral AI or DeepSeek. Mistral Vibe and DeepSeek Harness are trademarks of their respective owners." (169 chars; Tweet 3 at 262/280 could not fit it in-thread).
- **Edit 5 (Discord, optional accuracy):** "two new harnesses" -> "two newly announced harnesses".

Post-edit validation: `scripts/lint-distribution-content.sh` exit 0; `plugins/soleur/test/distribution-content-format.test.ts` 16 pass / 0 fail (labeled tweets within the 280-char limit, URLs counted as 23); `scripts/lib/validate-tweet-draft.test.sh` 17 passed / 0 failed. Tweet labels updated to raw counts 276/279/262/169.

## (d) Residual-risk items requiring written operator acceptance before scheduling

- **R1 — Handle verification (OPEN).** @MistralVibe / @deepseek_ai / @MistralAI correctness is operator-attested only; no official handle source is recorded in the repo. The operator must attest in writing that each handle was verified against an official source (Mistral docs/site; the deepseek-ai GitHub org) per the mandatory handle-sweep rule now in social-distribute/discord-content/feature-tweet, and reconcile the Discord "@MistralVibe" vs Tweet-3 "@MistralAI" attribution of the same docs URL.
- **R2 — X disclaimer (DISCHARGED by Edit 4).** Had Edit 4 not been applied, written acceptance of the endorsement-implication risk on X would have been required.
- **R3 — "Free" claim (OPEN).** Written acknowledgment that BSL 1.1's Additional Use Grant excludes competing hosted/managed offerings (commercial license required in that narrow case) and that "Free" is accurate only for the self-hosted, non-competing audience targeted — mitigated by the adjacent "you pay your own model usage" / "your model bill".
- **R4 — #14491 D10 lane at publish time (OPEN).** Written confirmation that scheduling will not coincide with any Jikigai-keyed Mistral credential or run; the copy's "you pay your own model usage" is consistent with D10 and must remain so.
- **R5 — Upstream drift re-verification on the publish date (STANDING).** DSH is an upstream Developer Preview and Vibe is pinned at v3.2.9+; if upstream changes default privacy settings or the documented gaps before the cron fires, the Developer Preview claim, the Edit-1 disclosure, and the Tweet-2 gaps must be re-verified against upstream SAFETY.md and plugins/soleur/vibe/INSTRUCTIONS.md on the publish date.

**Disposition: BLOCKED pending the operator's written acceptances R1, R3 and R4 (R2 discharged by Edit 4; R5 standing for the publish date).** This ruling is the v1 internal CLO sign-off attempt under the #14821 gate; it is draft material for professional legal review, not legal advice, and the external counsel re-review triggers recorded in the compliance posture (first arms-length user, EEA-out, regulated industry) remain unchanged.

## Addendum 2026-12-30 — operator written acceptances recorded (supersedes the disposition above)

Recorded in the resuming operator session and posted as comments on PR #14993 and issue #14821:

- **R1 — accepted with directed edit.** The operator attests the tagged handles in the final copy were verified against official sources, and directs the Vibe docs-URL attribution unified on **@MistralAI** (Discord read "@MistralVibe on X"; Tweet 3 already read "@MistralAI"). Session evidence noted for the record: @deepseek_ai confirmed official via DeepSeek's own pinned post ("sole official account"); @MistralAI confirmed official; no official @MistralVibe could be independently verified (X serves 200 behind an auth wall; web search found no official source). Tweet 1's "(@MistralVibe)" product tag is unchanged and remains covered by the operator's attestation. The Discord edit ships in the commit adding this addendum; per re-evaluation trigger 1 the new head requires CLO re-review before scheduling.
- **R3 — acknowledged in writing.** "Free" is accurate only for the self-hosted, non-competing audience under BSL 1.1; competing hosted/managed offerings require a commercial license.
- **R4 — confirmed in writing.** No Jikigai-keyed Mistral credential or run will exist at publish time (per #14491 D10).

Scheduling remains blocked pending: (a) CLO re-review of the post-edit head, (b) operator ready+merge of PR #14993, (c) a publish_date — the operator answered "now" (earliest feasible date); the follow-up PR that flips status draft->scheduled will pin the exact date. R5 re-verification of upstream DSH/Vibe defaults is due on the publish date.

## Addendum 2026-12-30 (second) — CLO re-review ruling: CLEARED at head 453ea653e8

Re-review spawned on re-evaluation trigger 1 (the R1 copy edit). Ruling (posted as comments on PR #14993 and issue #14821): **CLEARED at head `453ea653e8`** for the copy itself. Independently verified by the reviewing agent: the incremental diff `0321ef2999..453ea653e8` contains exactly one copy change (Discord docs-URL attribution unified on @MistralAI); all prior FAIL findings cured (Edit 1 DSH default-on egress disclosure, Edit 3 Tweet-2 opt-out mechanism, Edits 2+4 non-affiliation disclaimers, Edit 5 "newly announced" wording, R1 attribution consistency); gate #14821 sweep clean (zero prohibited phrasing; BSL 1.1 described as source-available only); char limits verified (Discord 1504/2000; tweets 276/279/262/169 raw, all within the 280 weighted limit); copy consistent with the recorded acceptances R1/R3/R4. Residual risks recorded, non-blocking: (1) Tweet 1's @MistralVibe product tag rests on operator attestation only; (2) Tweet 2 at 279/280 raw chars — any future edit must re-verify count and label; (3) R5 standing re-verification on the publish date (upstream drift fires trigger 2); (4) diff-basis note — the full diff from b985f6967d also includes Edits 1-5 (commit 0321ef2999). Scheduling remains blocked on non-copy items: operator ready+merge of PR #14993 and a pinned publish_date. The commit adding this addendum touches only this audit file, which re-evaluation trigger 1 excepts; the announcement copy is unchanged since the cleared head.
