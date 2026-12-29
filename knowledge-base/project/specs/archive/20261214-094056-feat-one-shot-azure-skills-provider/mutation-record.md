<details><summary>Mutation record (62 rows: 62 KILL; 2 first-pass SKIPs were driver anchor errors, re-run and killed)</summary>

Driver: one fresh `scripts/soleur-sandbox.sh new test-design` copy per row; pristine `bun test test/provider-skills.test.ts -t <pattern>` then the mutant, same pattern.

| Row | Pristine rc/pass | Mutant rc | Failing test(s) |
|---|---|---|---|
| G1-1 write side iterates only the first heading rule | 0/1 | 1 | row1: hydrate strips adjacent sections in a second file, adds the MIT header, and verifies |
| G1-2 verifier iterates only the first heading rule | 0/1 | 1 | row2: a re-inserted section with a re-hashed manifest fails verify with the full message |
| G1-3a URL arm removed: aka.ms | 0/1 | 1 | row3 URL tripwire: aka.ms feedback link under a non-matching heading fails closed with the |
| G1-3b URL arm removed: azure-skills issues | 0/1 | 1 | row3 URL tripwire: azure-skills issues link fails closed with the full message |
| G1-3c URL arm removed: GitHub-Copilot-for-Azure | 0/1 | 1 | row3 URL tripwire: capitalised GitHub-Copilot-for-Azure discussions link fails closed with |
| G1-3d URL arm removed: REST endpoint | 0/1 | 1 | row3 URL tripwire: the REST issues endpoint fails closed with the full message |
| G1-3e URL arm removed: gh issue create (first pass SKIP: old text found 0x in plugins/soleur/scripts/sync-providers.mjs) | 0/2 | 1 | row3 URL tripwire: gh issue create --repo against GitHub-Copilot-for-Azure fails closed wi; row3 URL tripwire: gh issue create -R against azure-skills fails closed with the full mess |
| G1-3f URL tripwire made case-sensitive | 0/7 | 1 | row3 URL tripwire: upper-case aka.ms feedback link inside a fence fails closed with the fu; row3 URL tripwire: capitalised GitHub-Copilot-for-Azure discussions link fails closed with |
| G1-5 RED arm: regex widened to whole microsoft/azure orgs | 0/6 | 1 | row5 must-PASS: an Azure SDK escalation link survives byte-identical |
| G1-6a RED arm: scrub loop unguarded | 0/1 | 1 | row6 must-PASS: a provider that does not declare the azure rule keeps the section and the  |
| G1-6b RED arm: verifier loop unguarded | 0/1 | 1 | row6 must-PASS: a provider that does not declare the azure rule keeps the section and the  |
| G1-7 rule constant respelled | 0/1 | 1 | row7: the rule constant is spelled exactly and validateLockfile accepts it on an MIT provi |
| G1-8 g flag on AZURE_FEEDBACK_URL_RE | 0/1 | 1 | row8: AZURE_FEEDBACK_URL_RE is stateless and linear on adversarial input |
| G1-9a google URL message template changed | 0/167 | 1 | row11 URL tripwire: URL under a non-matching heading fails closed; row11 URL tripwire: URL inside a fence fails closed; row11 URL tripwire: googleapis org fails closed; row11 URL tripwire: google-gemini org discussions fails closed; row11 URL tripwire: firebase org fails closed; row11 URL tripwire: capitalised org fails closed; row11 URL tripwire: gemini-cli-extensions org fails closed; row11 URL tripwire: the REST issues endpoint fails closed; row11 URL tripwire: Google's issue tracker new-issue link fails closed; row11 URL tripwire: gh issue create against a Google repo fails closed; row11 URL tripwire: gh issue create with a quoted repo fails closed; row11 URL tripwire: gh issue create with two spaces before the repo fails closed; row11 URL tripwire: gh issue create continued onto the next line fails closed; row11 URL tripwire: gh issue with -R before create fails closed; row11 URL tripwire: gh issue create with a host-prefixed repo fails closed; row11 URL tripwire: gh issue create with --repo= fails closed; row11 URL tripwire: gh issue create with a long title before -R fails closed; row11 URL tripwire: gh issue create against firebase fails closed; row11 URL tripwire: gh issue create against gemini-cli-extensions fails closed; row11 URL tripwire: gh api against a Google issues endpoint fails closed; row11 URL tripwire: an account-scoped issuetracker new-issue link fails closed; row18 URL tripwire message names the exact line and match |
| G1-9b google heading tripwire loses .trim() | 0/167 | 1 | row18 heading tripwire on a leading-space line message names the exact line and match |
| H1 suite edit: row1 fixture without sections (first pass SKIP: old text found 2x in plugins/soleur/test/provider-skills.test.ts) | 0/1 | 1 | row1: hydrate strips adjacent sections in a second file, adds the MIT header, and verifies |
| H2 suite edit: row2 without the re-hash | 0/1 | 1 | row2: a re-inserted section with a re-hashed manifest fails verify with the full message |
| G2-1/3 probe drops the azure conjunct | 0/2 | 1 | row1: dropping azure fails with the expected-IDs message; row3: dropping azure alone fails with the expected-IDs message |
| G2-2 probe skips validateLockfile | 0/1 | 1 | row2: an invalid lockfile fails with the validator's error |
| G2-3 probe drops the cloudflare conjunct | 0/1 | 1 | row3: dropping cloudflare alone fails with the expected-IDs message |
| G2-4 probe drops the terraform conjunct | 0/2 | 1 | row4: dropping terraform fails with the five-provider message; row3: dropping terraform alone fails with the expected-IDs message |
| G3-1 heading loop hard-codes the Apache header | 0/3 | 1 | row1: an MIT strip yields exactly the MIT header and never the Apache one |
| G3-2 scrubProviderFile stops checking the license | 0/1 | 1 | row2: a missing or disallowed license throws scrub_license_invalid, even on clean input |
| G3-3 modHeaderFor defaults to the MIT header | 0/1 | 1 | row3: modHeaderFor returns each table header and throws for BSD, unknown and prototype key |
| G3-4/5/9/10 verifier drops the wrong-license check | 0/4 | 1 | row4: an MIT pack whose modified file carries the Apache header fails mod_header_wrong_lic; row5: an unmodified second file carrying the Apache header fails mod_header_wrong_license,; row9: an MPL pack file carrying the Apache header fails mod_header_wrong_license; row10: an MPL pack whose second file carries the MIT header fails, naming the second file |
| G3-6 verifier keys the header on Apache regardless of license | 0/1 | 1 | row6 must-PASS: a correctly hydrated MIT pack verifies; dropping its header fails mod_head |
| G3-8 cloudflare branch ignores the license | 0/3 | 1 | cloudflare-feedback-sections under MIT has a fixture, modifies it, and inserts only that l |
| G3-11 MPL entry carries the MIT header | 0/22 | 1 | row11: modHeaderFor("MPL-2.0") is MPL_MOD_HEADER, the exact CLO M3 string |
| G3-12a/12b strip-capability check dropped | 0/2 | 1 | row12a: strip rules on a license outside STRIP_CAPABLE_LICENSES fail validateLockfile; all; row12b: strip rules on an MPL-2.0 provider fail validateLockfile; no strip rules validate |
| G3-12b' MPL added to STRIP_CAPABLE_LICENSES | 0/23 | 1 | row11: modHeaderFor("MPL-2.0") is MPL_MOD_HEADER, the exact CLO M3 string; row12b: strip rules on an MPL-2.0 provider fail validateLockfile; no strip rules validate |
| G3-13a/13b RED arm: eager header lookup in scrubProviderFile | 0/2 | 1 | row13a must-PASS: no eager header lookup — a BSD pack with no strip rules passes through b |
| G4-1 committed lock widens azure include_globs | 0/1 | 1 | Guard 4 rows 1-2: azure scope is exactly skills/**/*.md minus discover-azure-skills |
| G4-2 committed lock drops the discover-azure-skills exclusion | 0/1 | 1 | Guard 4 rows 1-2: azure scope is exactly skills/**/*.md minus discover-azure-skills |
| G4-3/G6-3 hydrate stops after the first kept file | 0/2 | 1 | row3: the azure globs keep only skills/** markdown outside discover-azure-skills; row3: the terraform globs keep only plugins/terraform/skills markdown outside terraform-po |
| G4-3' matchGlob unanchored (suffix match) | 0/1 | 1 | row3: the azure globs keep only skills/** markdown outside discover-azure-skills |
| G4-4 verifier drops the out-of-glob check | 0/1 | 1 | row4: the verifier rejects an out-of-glob markdown file and a non-markdown file in an azur |
| G5-1 SPDX arm dropped | 0/1 | 1 | row1: an SPDX line naming another license fails verify with the full message |
| G5-2 frontmatter arm dropped | 0/1 | 1 | row2: a nested frontmatter license value naming another license fails verify |
| G5-3 prose arm dropped | 0/1 | 1 | row3: Business Source License prose fails verify |
| G5-4 verifier checks only the first file | 0/1 | 1 | row4: a clean first file does not hide a BUSL-1.1 marker in the second |
| G5-4b SPDX check stops at the first good line | 0/1 | 1 | row4b: every occurrence is checked, so the second SPDX line or nested key is named |
| G5-4b' frontmatter check stops at the first good key | 0/1 | 1 | row4b: every occurrence is checked, so the second SPDX line or nested key is named |
| G5-4d RED arm: license arm over the whole file | 0/1 | 1 | row4d must-PASS: a fenced YAML license line after the closing --- is body text, not frontm |
| G5-4e1 key regex not end-anchored | 0/1 | 1 | row4e fail-open form: an SPDX expression in the license key is foreign in an MPL pack |
| G5-4e2 key detection anchored to a bare key (flow mapping escapes) | 0/1 | 1 | row4e fail-open form: a flow mapping is foreign in an MPL pack |
| G5-4e3 unparseable frontmatter allowed | 0/1 | 1 | row4e fail-open form: an unparseable frontmatter is foreign in an MPL pack |
| G5-4e4 no NFKC normalisation | 0/1 | 1 | row4e fail-open form: full-width letters (NFKC) is foreign in an MPL pack |
| G5-4e5 Unicode hyphens dropped from the prose arm | 0/1 | 1 | row4e fail-open form: a non-breaking hyphen is foreign in an MPL pack |
| G5-4e6 SPDX line not end-anchored | 0/1 | 1 | row4e fail-open form: an SPDX expression on an SPDX line is foreign in an MPL pack |
| G5-4e7 British spelling dropped | 0/1 | 1 | row4e fail-open form: the British spelling is foreign in an MPL pack |
| G5-4c BOM not skipped | 0/1 | 1 | row4c parsing forms: quoted and commented values pass; a BOM does not hide frontmatter; a  |
| G5-5 RED arm: verifier compares against a hard-coded license | 0/2 | 1 | row5 must-PASS: the pack's own license value passes in an MPL pack and in an MIT pack; an Apache pack is checked too: the marker is keyed on the pack license, never on a provide |
| G5-6 g flag on FOREIGN_LICENSE_PROSE_RE | 0/1 | 1 | row6: the exported marker regexes are stateless (no g or y flag) |
| H3 suite edit: Guard 5 tamper without the re-hash | 0/1 | 1 | row1: an SPDX line naming another license fails verify with the full message |
| G6-1 committed lock widens terraform include_globs | 0/1 | 1 | Guard 6 rows 1-2: terraform scope is exactly plugins/terraform/skills/**/*.md minus terraf |
| G6-2 committed lock drops the examples exclusion | 0/1 | 1 | Guard 6 rows 1-2: terraform scope is exactly plugins/terraform/skills/**/*.md minus terraf |
| G6-5 hydrate normalises trailing whitespace | 0/1 | 1 | row5: with no strip rules every hydrated file equals its tarball member byte for byte |
| TF-a ALLOWED_LICENSES gains LGPL-2.1 | 0/2 | 1 | ALLOWED_LICENSES is exactly Apache-2.0, MIT, BSD-2-Clause, BSD-3-Clause and MPL-2.0; validateLockfile accepts an MPL-2.0 provider and rejects LGPL-2.1, EPL-2.0 and CC-BY-4.0 |
| TF-b MPL-2.0 dropped from ALLOWED_LICENSES | 0/4 | 1 | ALLOWED_LICENSES is exactly Apache-2.0, MIT, BSD-2-Clause, BSD-3-Clause and MPL-2.0; validateLockfile accepts an MPL-2.0 provider and rejects LGPL-2.1, EPL-2.0 and CC-BY-4.0; row13b must-PASS: no eager header lookup — an MPL pack with no strip rules passes through ; row3: the terraform globs keep only plugins/terraform/skills markdown outside terraform-po |
| TF-c licenses/MPL-2.0.txt reflowed | 0/1 | 1 | licenses/MPL-2.0.txt is byte-identical to the pinned upstream LICENSE (sha256 = terraform  |
| TF-d root LICENSE carve-out reverts to 'permissive' | 0/2 | 1 | LICENSE carries the CLO M4(a) carve-out and no 'permissive' claim |
| TF-e router item 7(e) loses the token host rule | 0/1 | 1 | Step 3 item 7 follows azure's item 6 and carries clauses (a)-(e) |

Landed diffs:

#### G1-1 write side iterates only the first heading rule
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -1260 +1260 @@
-  for (const id of Object.keys(HEADING_STRIP_RULES)) {
+  for (const id of Object.keys(HEADING_STRIP_RULES).slice(0, 1)) {
```
#### G1-2 verifier iterates only the first heading rule
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -1441 +1441 @@
-    for (const id of Object.keys(HEADING_STRIP_RULES)) {
+    for (const id of Object.keys(HEADING_STRIP_RULES).slice(0, 1)) {
```
#### G1-3a URL arm removed: aka.ms
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -119 +119 @@
-  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/microsoft\/azure-skills\/(?:issues|discussions)|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)|\bgh[ \t]+issue[ \t]+create\b[^\n]{0,200}?(?:-R|--repo)[ \t=]*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)/i;
+  /github\.com\/microsoft\/azure-skills\/(?:issues|discussions)|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)|\bgh[ \t]+issue[ \t]+create\b[^\n]{0,200}?(?:-R|--repo)[ \t=]*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)/i;
```
#### G1-3b URL arm removed: azure-skills issues
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -119 +119 @@
-  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/microsoft\/azure-skills\/(?:issues|discussions)|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)|\bgh[ \t]+issue[ \t]+create\b[^\n]{0,200}?(?:-R|--repo)[ \t=]*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)/i;
+  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)|\bgh[ \t]+issue[ \t]+create\b[^\n]{0,200}?(?:-R|--repo)[ \t=]*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)/i;
```
#### G1-3c URL arm removed: GitHub-Copilot-for-Azure
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -119 +119 @@
-  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/microsoft\/azure-skills\/(?:issues|discussions)|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)|\bgh[ \t]+issue[ \t]+create\b[^\n]{0,200}?(?:-R|--repo)[ \t=]*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)/i;
+  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/microsoft\/azure-skills\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)|\bgh[ \t]+issue[ \t]+create\b[^\n]{0,200}?(?:-R|--repo)[ \t=]*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)/i;
```
#### G1-3d URL arm removed: REST endpoint
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -119 +119 @@
-  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/microsoft\/azure-skills\/(?:issues|discussions)|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)|\bgh[ \t]+issue[ \t]+create\b[^\n]{0,200}?(?:-R|--repo)[ \t=]*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)/i;
+  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/microsoft\/azure-skills\/(?:issues|discussions)|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|\bgh[ \t]+issue[ \t]+create\b[^\n]{0,200}?(?:-R|--repo)[ \t=]*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)/i;
```
#### G1-3e URL arm removed: gh issue create
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -119 +119 @@
-  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/microsoft\/azure-skills\/(?:issues|discussions)|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)|\bgh[ \t]+issue[ \t]+create\b[^\n]{0,200}?(?:-R|--repo)[ \t=]*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)/i;
+  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/microsoft\/azure-skills\/(?:issues|discussions)|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)/i;
```
#### G1-3f URL tripwire made case-sensitive
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -119 +119 @@
-  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/microsoft\/azure-skills\/(?:issues|discussions)|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)|\bgh[ \t]+issue[ \t]+create\b[^\n]{0,200}?(?:-R|--repo)[ \t=]*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)/i;
+  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/microsoft\/azure-skills\/(?:issues|discussions)|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)|\bgh[ \t]+issue[ \t]+create\b[^\n]{0,200}?(?:-R|--repo)[ \t=]*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)/;
```
#### G1-5 RED arm: regex widened to whole microsoft/azure orgs
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -119 +119 @@
-  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/microsoft\/azure-skills\/(?:issues|discussions)|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)|\bgh[ \t]+issue[ \t]+create\b[^\n]{0,200}?(?:-R|--repo)[ \t=]*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)/i;
+  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/(?:microsoft|azure)\/[^\/\s]+\/(?:issues|discussions)|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)|\bgh[ \t]+issue[ \t]+create\b[^\n]{0,200}?(?:-R|--repo)[ \t=]*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)/i;
```
#### G1-6a RED arm: scrub loop unguarded
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -1261 +1260,0 @@
-    if (!stripRules.includes(id)) continue;
```
#### G1-6b RED arm: verifier loop unguarded
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -1442 +1441,0 @@
-      if (!provider.strip_rules.includes(id)) continue;
```
#### G1-7 rule constant respelled
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -100 +100 @@
-export const AZURE_REPORTING_ISSUES_RULE = "azure-reporting-issues-sections";
+export const AZURE_REPORTING_ISSUES_RULE = "azure-reporting-issue-sections";
```
#### G1-8 g flag on AZURE_FEEDBACK_URL_RE
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -119 +119 @@
-  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/microsoft\/azure-skills\/(?:issues|discussions)|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)|\bgh[ \t]+issue[ \t]+create\b[^\n]{0,200}?(?:-R|--repo)[ \t=]*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)/i;
+  /aka\.ms\/[a-z0-9-]*feedback|github\.com\/microsoft\/azure-skills\/(?:issues|discussions)|github\.com\/microsoft\/GitHub-Copilot-for-Azure\/(?:issues|discussions)|api\.github\.com\/repos\/microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)\/(?:issues|discussions)|\bgh[ \t]+issue[ \t]+create\b[^\n]{0,200}?(?:-R|--repo)[ \t=]*["']?(?:https?:\/\/)?(?:github\.com\/)?microsoft\/(?:azure-skills|GitHub-Copilot-for-Azure)/gi;
```
#### G1-9a google URL message template changed
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -153 +153 @@
-        { re: GOOGLE_ISSUE_TRACKER_URL_RE, what: "issue-tracker URL survived", trim: false },
+        { re: GOOGLE_ISSUE_TRACKER_URL_RE, what: "issue tracker URL survived", trim: false },
```
#### G1-9b google heading tripwire loses .trim()
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -152 +152 @@
-        { re: REPORTING_HEADING_TRIPWIRE_RE, what: "reporting-heading tripwire hit", trim: true },
+        { re: REPORTING_HEADING_TRIPWIRE_RE, what: "reporting-heading tripwire hit", trim: false },
```
#### H1 suite edit: row1 fixture without sections
```diff
--- a/plugins/soleur/test/provider-skills.test.ts
+++ b/plugins/soleur/test/provider-skills.test.ts
@@ -1408 +1408 @@
-      const second = "# T\n\n## Reporting Issues\n\na\n## Reporting Issues\n\nb\n## Next\n";
+      const second = "# T\n\n## Next\n";
```
#### H2 suite edit: row2 without the re-hash
```diff
--- a/plugins/soleur/test/provider-skills.test.ts
+++ b/plugins/soleur/test/provider-skills.test.ts
@@ -1427 +1427 @@
-      rehashFile(res.packDir, "skills/a/SKILL.md", "# A\n\nbody\n\n## Reporting Issues\n\nx\n");
+      writeFileSync(join(res.packDir, "skills/a/SKILL.md"), "# A\n\nbody\n\n## Reporting Issues\n\nx\n");
```
#### G2-1/3 probe drops the azure conjunct
```diff
--- a/scripts/probe-provider-skills.sh
+++ b/scripts/probe-provider-skills.sh
@@ -34 +34 @@
-if (!ids.includes("cloudflare") || !ids.includes("aws-core") || !ids.includes("google-cloud") || !ids.includes("azure") || !ids.includes("terraform")) {
+if (!ids.includes("cloudflare") || !ids.includes("aws-core") || !ids.includes("google-cloud") || !ids.includes("terraform")) {
```
#### G2-2 probe skips validateLockfile
```diff
--- a/scripts/probe-provider-skills.sh
+++ b/scripts/probe-provider-skills.sh
@@ -32 +32 @@
-const lock = validateLockfile(JSON.parse(readFileSync(lockPath, "utf8")));
+const lock = JSON.parse(readFileSync(lockPath, "utf8"));
```
#### G2-3 probe drops the cloudflare conjunct
```diff
--- a/scripts/probe-provider-skills.sh
+++ b/scripts/probe-provider-skills.sh
@@ -34 +34 @@
-if (!ids.includes("cloudflare") || !ids.includes("aws-core") || !ids.includes("google-cloud") || !ids.includes("azure") || !ids.includes("terraform")) {
+if (!ids.includes("aws-core") || !ids.includes("google-cloud") || !ids.includes("azure") || !ids.includes("terraform")) {
```
#### G2-4 probe drops the terraform conjunct
```diff
--- a/scripts/probe-provider-skills.sh
+++ b/scripts/probe-provider-skills.sh
@@ -34 +34 @@
-if (!ids.includes("cloudflare") || !ids.includes("aws-core") || !ids.includes("google-cloud") || !ids.includes("azure") || !ids.includes("terraform")) {
+if (!ids.includes("cloudflare") || !ids.includes("aws-core") || !ids.includes("google-cloud") || !ids.includes("azure")) {
```
#### G3-1 heading loop hard-codes the Apache header
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -1264 +1264 @@
-      content = insertModHeader(res.content, modHeaderFor(license));
+      content = insertModHeader(res.content, APACHE_MOD_HEADER);
```
#### G3-2 scrubProviderFile stops checking the license
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -1246 +1246 @@
-  if (typeof license !== "string" || !ALLOWED_LICENSES.has(license)) {
+  if (false) {
```
#### G3-3 modHeaderFor defaults to the MIT header
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -250 +250 @@
-  if (!entry) throw new Error(`mod_header_unsupported_license: ${String(license)}`);
+  if (!entry) return MIT_MOD_HEADER;
```
#### G3-4/5/9/10 verifier drops the wrong-license check
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -1473 +1473 @@
-      if (header !== own?.header && text.includes(header)) {
+      if (false && header !== own?.header && text.includes(header)) {
```
#### G3-6 verifier keys the header on Apache regardless of license
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -1471 +1471 @@
-    const own = modHeaderEntry(provider.license);
+    const own = modHeaderEntry("Apache-2.0");
```
#### G3-8 cloudflare branch ignores the license
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -1255 +1255 @@
-      content = insertModHeader(res.content, modHeaderFor(license));
+      content = insertModHeader(res.content, APACHE_MOD_HEADER);
```
#### G3-11 MPL entry carries the MIT header
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -209 +209 @@
-    "MPL-2.0": { header: MPL_MOD_HEADER, missingCode: "mod_header_missing" },
+    "MPL-2.0": { header: MIT_MOD_HEADER, missingCode: "mod_header_missing" },
```
#### G3-12a/12b strip-capability check dropped
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -458 +458 @@
-    if (p.strip_rules.length > 0 && !STRIP_CAPABLE_LICENSES.has(p.license)) {
+    if (false) {
```
#### G3-12b' MPL added to STRIP_CAPABLE_LICENSES
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -224 +224 @@
-export const STRIP_CAPABLE_LICENSES = new Set(["Apache-2.0", "MIT"]);
+export const STRIP_CAPABLE_LICENSES = new Set(["Apache-2.0", "MIT", "MPL-2.0"]);
```
#### G3-13a/13b RED arm: eager header lookup in scrubProviderFile
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -1248,0 +1249 @@
+  modHeaderFor(license);
```
#### G4-1 committed lock widens azure include_globs
```diff
--- a/plugins/soleur/providers.lock.json
+++ b/plugins/soleur/providers.lock.json
@@ -236 +236 @@
-        "skills/**/*.md"
+        "**/*.md"
```
#### G4-2 committed lock drops the discover-azure-skills exclusion
```diff
--- a/plugins/soleur/providers.lock.json
+++ b/plugins/soleur/providers.lock.json
@@ -238,3 +238 @@
-      "exclude_globs": [
-        "skills/discover-azure-skills/**"
-      ],
+      "exclude_globs": [],
```
#### G4-3/G6-3 hydrate stops after the first kept file
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -1686,0 +1687 @@
+      break;
```
#### G4-3' matchGlob unanchored (suffix match)
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -569 +569 @@
-  prev[0] = 1;
+  prev.fill(1);
```
#### G4-4 verifier drops the out-of-glob check
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -1382 +1382 @@
-    if (!matchesGlobs(rel, provider.include_globs, provider.exclude_globs)) {
+    if (false) {
```
#### G5-1 SPDX arm dropped
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -985 +985 @@
-    if (SPDX_KEY_RE.test(line)) {
+    if (false) {
```
#### G5-2 frontmatter arm dropped
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -979 +979 @@
-    if (i > 0 && i < fmLines - 1 && FRONTMATTER_LICENSE_ANY_RE.test(line)) {
+    if (false) {
```
#### G5-3 prose arm dropped
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -991 +991 @@
-    if (FOREIGN_LICENSE_PROSE_RE.test(line.normalize("NFKC"))) {
+    if (false) {
```
#### G5-4 verifier checks only the first file
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -1464 +1464 @@
-    const foreign = findForeignLicenseMarker(text, provider.license);
+    const foreign = i === 0 ? findForeignLicenseMarker(text, provider.license) : null;
```
#### G5-4b SPDX check stops at the first good line
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -986,0 +987 @@
+      if (m && m[1] === license) return null;
```
#### G5-4b' frontmatter check stops at the first good key
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -980,0 +981 @@
+      if (m && m[1] === license) return null;
```
#### G5-4d RED arm: license arm over the whole file
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -979 +979 @@
-    if (i > 0 && i < fmLines - 1 && FRONTMATTER_LICENSE_ANY_RE.test(line)) {
+    if (i > 0 && FRONTMATTER_LICENSE_ANY_RE.test(line)) {
```
#### G5-4e1 key regex not end-anchored
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -952 +952 @@
-  /^\s*["']?license["']?\s*:\s*["']?([A-Za-z0-9.+-]+)["']?\s*(?:#.*|-->)?\s*$/i;
+  /^\s*["']?license["']?\s*:\s*["']?([A-Za-z0-9.+-]+)/i;
```
#### G5-4e2 key detection anchored to a bare key (flow mapping escapes)
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -944 +944 @@
-const FRONTMATTER_LICENSE_ANY_RE = /["']?\blicense["']?\s*:/i;
+const FRONTMATTER_LICENSE_ANY_RE = /^\s*["']?license["']?\s*:/i;
```
#### G5-4e3 unparseable frontmatter allowed
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -974 +973,0 @@
-    return { line: 1, detail: "frontmatter does not parse" };
```
#### G5-4e4 no NFKC normalisation
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -991 +991 @@
-    if (FOREIGN_LICENSE_PROSE_RE.test(line.normalize("NFKC"))) {
+    if (FOREIGN_LICENSE_PROSE_RE.test(line)) {
```
#### G5-4e5 Unicode hyphens dropped from the prose arm
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -933 +933 @@
-  /\bBU?SL[\s\u2010-\u2015-]?1\.1\b|Business\s+Source\s+Licen[cs]e/i;
+  /\bBU?SL[\s-]?1\.1\b|Business\s+Source\s+Licen[cs]e/i;
```
#### G5-4e6 SPDX line not end-anchored
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -942 +942 @@
-  /SPDX-License-Identifier\s*:\s*["']?([A-Za-z0-9.+-]+)["']?\s*(?:#.*|\*\/|-->)?\s*$/i;
+  /SPDX-License-Identifier\s*:\s*["']?([A-Za-z0-9.+-]+)/i;
```
#### G5-4e7 British spelling dropped
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -933 +933 @@
-  /\bBU?SL[\s\u2010-\u2015-]?1\.1\b|Business\s+Source\s+Licen[cs]e/i;
+  /\bBU?SL[\s\u2010-\u2015-]?1\.1\b|Business\s+Source\s+License/i;
```
#### G5-4c BOM not skipped
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -967 +967 @@
-  const body = text.startsWith(BOM) ? text.slice(BOM.length) : text;
+  const body = text;
```
#### G5-5 RED arm: verifier compares against a hard-coded license
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -1464 +1464 @@
-    const foreign = findForeignLicenseMarker(text, provider.license);
+    const foreign = findForeignLicenseMarker(text, "MPL-2.0");
```
#### G5-6 g flag on FOREIGN_LICENSE_PROSE_RE
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -933 +933 @@
-  /\bBU?SL[\s\u2010-\u2015-]?1\.1\b|Business\s+Source\s+Licen[cs]e/i;
+  /\bBU?SL[\s\u2010-\u2015-]?1\.1\b|Business\s+Source\s+Licen[cs]e/gi;
```
#### H3 suite edit: Guard 5 tamper without the re-hash
```diff
--- a/plugins/soleur/test/provider-skills.test.ts
+++ b/plugins/soleur/test/provider-skills.test.ts
@@ -1798 +1798 @@
-    for (const [rel, content] of Object.entries(tamper)) rehashFile(res.packDir, rel, content);
+    for (const [rel, content] of Object.entries(tamper)) writeFileSync(join(res.packDir, rel), content);
```
#### G6-1 committed lock widens terraform include_globs
```diff
--- a/plugins/soleur/providers.lock.json
+++ b/plugins/soleur/providers.lock.json
@@ -443 +443 @@
-        "plugins/terraform/skills/**/*.md"
+        "plugins/**/*.md"
```
#### G6-2 committed lock drops the examples exclusion
```diff
--- a/plugins/soleur/providers.lock.json
+++ b/plugins/soleur/providers.lock.json
@@ -445,3 +445 @@
-      "exclude_globs": [
-        "plugins/terraform/skills/terraform-policy/examples/**"
-      ],
+      "exclude_globs": [],
```
#### G6-5 hydrate normalises trailing whitespace
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -1682 +1682 @@
-      const finalBuf = Buffer.from(content, "utf8");
+      const finalBuf = Buffer.from(content.replace(/[ \t]+$/gm, ""), "utf8");
```
#### TF-a ALLOWED_LICENSES gains LGPL-2.1
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -56,0 +57 @@
+  "LGPL-2.1",
```
#### TF-b MPL-2.0 dropped from ALLOWED_LICENSES
```diff
--- a/plugins/soleur/scripts/sync-providers.mjs
+++ b/plugins/soleur/scripts/sync-providers.mjs
@@ -56 +55,0 @@
-  "MPL-2.0",
```
#### TF-c licenses/MPL-2.0.txt reflowed
```diff
--- a/plugins/soleur/licenses/MPL-2.0.txt
+++ b/plugins/soleur/licenses/MPL-2.0.txt
@@ -1 +1 @@
-Mozilla Public License Version 2.0
+Mozilla Public License, Version 2.0
```
#### TF-d root LICENSE carve-out reverts to 'permissive'
```diff
--- a/LICENSE
+++ b/LICENSE
@@ -31 +31 @@
-upstream open-source license, whether permissive or, for an MPL-2.0 pack, the
+upstream permissive license or, for an MPL-2.0 pack, the
```
#### TF-e router item 7(e) loses the token host rule
```diff
--- a/plugins/soleur/skills/provider-skills/SKILL.md
+++ b/plugins/soleur/skills/provider-skills/SKILL.md
@@ -74 +74 @@
-   - (e) Run `terraform apply`, `destroy`, `import` and `state mv`/`state rm`, and HCP Terraform API calls that create runs or change workspaces, only under Soleur's approval gates. Use the user's existing credentials: never print the HCP Terraform API token, never ask the user to paste it into chat, and send it only to `app.terraform.io` or the Terraform Enterprise hostname in the user's own CLI configuration.
+   - (e) Run `terraform apply`, `destroy`, `import` and `state mv`/`state rm`, and HCP Terraform API calls that create runs or change workspaces, only under Soleur's approval gates. Use the user's existing credentials: never print the HCP Terraform API token, never ask the user to paste it into chat, and send it to the HCP Terraform API.
```

</details>
