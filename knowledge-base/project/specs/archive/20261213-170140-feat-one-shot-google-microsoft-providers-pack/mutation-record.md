# AC6 mutation record (2026-12-13)

Sandbox: `scripts/soleur-sandbox.sh new test-design` (copy of HEAD 36e32770fb). Each mutant restores pristine copies of `sync-providers.mjs`, `provider-skills.test.ts` and `probe-provider-skills.sh`, applies one edit, then runs `bun test plugins/soleur/test/provider-skills.test.ts`. Driver kept out of the tree.

- (a) RED before implementation: module link error (missing exports), then 30 fail / 60 pass against stub exports (`stripHeadingSections` returning unmodified, rule not allowlisted).
- (b) Verdict lines below: rc=1 with the named row(s) failing and the rest passing means the mutant parsed and was killed. Every mutant edit lands in `stripHeadingSections`, the new `scrubProviderFile` branch, the new verifier block, the new constants, the probe, or (H1/H2) the suite; `stripCloudflareFeedbackSections` is untouched.

```text
CONTROL rc=0 pass/fail=('90', '0') fails=[]
[OK] row1 write: delete scrub branch: rc=1 pass/fail=('86', '4') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > row4b: scrubProviderFile inserts the §4(b) header right after frontmatter on a modified file'
[OK] row1 stripper stops after first match: rc=1 pass/fail=('87', '3') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > strips: row1 adjacent sections'
[OK] row2 verifier guard wrong constant: rc=1 pass/fail=('85', '5') first-failing='Guard 1 (google-reporting-issues-sections) — hydrate/verify chokepoints > row2: a re-inserted section with a re-hashed manifest fails verify with the full message'
[OK] row3 revert CR strip: rc=1 pass/fail=('87', '3') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > strips: row3 CRLF heading'
[OK] row3 no indent allowed: rc=1 pass/fail=('89', '1') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > strips: row3 3-space indent'
[OK] row3 negative: indent widened to *: rc=1 pass/fail=('89', '1') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > keeps: row3 4-space indent is a code block'
[OK] row3 no closing-# handling: rc=1 pass/fail=('89', '1') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > strips: row3 closing hashes'
[OK] row3 H1 not recognised: rc=1 pass/fail=('88', '2') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > strips: row3 H1'
[OK] row3/6 literal-space title separator: rc=1 pass/fail=('88', '2') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > strips: row3 NBSP title separator'
[OK] row4a header on unmodified file: rc=1 pass/fail=('82', '8') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > row4a: scrubProviderFile leaves an unmodified file byte-identical (no §4(b) header)'
[OK] row4b skip header on modified file: rc=1 pass/fail=('86', '4') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > row4b: scrubProviderFile inserts the §4(b) header right after frontmatter on a modified file'
[OK] row5a consume to EOF: rc=1 pass/fail=('73', '17') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > strips: row3 CRLF heading'
[OK] row5b any heading terminates: rc=1 pass/fail=('89', '1') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > strips: row5b deeper heading does not terminate'
[OK] row5c same-level-only terminator: rc=1 pass/fail=('88', '2') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > strips: row5c H1 terminates an H3 section'
[OK] row5d EOF CR handling removed: rc=1 pass/fail=('89', '1') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > strips: row5d CRLF section to EOF leaves no stray CR'
[OK] row5e fences not tracked while dropping: rc=1 pass/fail=('89', '1') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > strips: row5e fences tracked inside a dropped section'
[OK] row6 prefix-match title regex: rc=1 pass/fail=('87', '3') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > keeps: row7 longer title is not the vendor section'
[OK] row6 g flag on title regex: rc=1 pass/fail=('84', '6') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > strips: row5d CRLF section to EOF leaves no stray CR'
[OK] row7a verifier as whole-text regex: rc=1 pass/fail=('86', '4') first-failing='Guard 1 (google-reporting-issues-sections) — hydrate/verify chokepoints > rows 7/12 must-PASS: row7 backtick fence'
[OK] row7b line-level issues-URL drop: rc=1 pass/fail=('84', '6') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > keeps: row7 bare kueue issues URL'
[OK] row8a scrub guard removed: rc=1 pass/fail=('89', '1') first-failing='Guard 1 (google-reporting-issues-sections) — hydrate/verify chokepoints > row8 must-PASS: a provider that does not declare the rule keeps the section and the URL'
[OK] row8b verify guard removed: rc=1 pass/fail=('89', '1') first-failing='Guard 1 (google-reporting-issues-sections) — hydrate/verify chokepoints > row8 must-PASS: a provider that does not declare the rule keeps the section and the URL'
[OK] row9a frontmatter lexed: rc=1 pass/fail=('89', '1') first-failing='Guard 1 (google-reporting-issues-sections) — stripper unit rows > keeps: row9a frontmatter block scalar is not lexed'
[OK] row10 rule dropped from ALLOWED_STRIP_RULES: rc=1 pass/fail=('86', '4') first-failing='Guard 1 — Provider lockfile validation & hydration integrity > symlinked CLI invocation runs main cleanly (realpathSync isMain)'
[OK] row11 tripwire removed: rc=1 pass/fail=('87', '3') first-failing='Guard 1 (google-reporting-issues-sections) — hydrate/verify chokepoints > row11 tripwire: URL under a non-matching heading fails closed'
[OK] row11 tripwire outside fences only: rc=1 pass/fail=('89', '1') first-failing='Guard 1 (google-reporting-issues-sections) — hydrate/verify chokepoints > row11 tripwire: URL inside a fence fails closed'
[OK] row11 case-sensitive org: rc=1 pass/fail=('89', '1') first-failing='Guard 1 (google-reporting-issues-sections) — hydrate/verify chokepoints > row11 tripwire: setext Reporting Issues section fails closed'
[OK] row12 tripwire widened to any org: rc=1 pass/fail=('88', '2') first-failing='Guard 1 (google-reporting-issues-sections) — hydrate/verify chokepoints > rows 7/12 must-PASS: row7 bare kueue issues URL'
[OK] G2 row1 probe drops google-cloud: rc=1 pass/fail=('89', '1') first-failing='Guard 2 — probe requires cloudflare, aws-core and google-cloud > row1: dropping google-cloud fails with the expected-IDs message'
[OK] G2 row3 probe checks only google-cloud: rc=1 pass/fail=('89', '1') first-failing='Guard 2 — probe requires cloudflare, aws-core and google-cloud > row3: keeping google-cloud but dropping aws-core still fails'
[OK] H1 row1 fixture made canonical-clean: rc=1 pass/fail=('89', '1') first-failing='Guard 1 (google-reporting-issues-sections) — hydrate/verify chokepoints > row1: hydrate strips adjacent sections in a second file, adds the header, and verifies'
[OK] H2 row2 re-hash removed: rc=1 pass/fail=('89', '1') first-failing='Guard 1 (google-reporting-issues-sections) — hydrate/verify chokepoints > row2: a re-inserted section with a re-hashed manifest fails verify with the full message'
CONTROL-END rc=0 pass/fail=('90', '0')
```
