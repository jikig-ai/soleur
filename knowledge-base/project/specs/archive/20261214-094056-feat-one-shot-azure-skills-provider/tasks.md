---
lane: cross-domain
---

# Tasks — feat-one-shot-azure-skills-provider

Plan: `knowledge-base/project/plans/2026-12-13-feat-onboard-azure-skills-provider-plan.md`
Rulings: `knowledge-base/project/specs/feat-one-shot-azure-skills-provider/decision-challenges.md`
(azure T1–T13 / L1–L10; terraform U1–U12 / M1–M10; plan-review rows).

Commit order is load-bearing:
- the azure groups (1–5) land first;
- the terraform group (6) is one contiguous run of commits after them, droppable as a unit;
- after that, at most one CI-only commit (7.3).

## 1. Setup

- [x] 1.1 Load `soleur:typescript-node` before editing `plugins/soleur/scripts/sync-providers.mjs`.
- [x] 1.2 Re-verify the azure pin in a fresh empty scratch dir (plan Phase 1). Check:
  - `compare 6ba8673946c3571c5b0dcf51fe0422cc26d2ada6...main` gives `identical`/`ahead`;
  - archive `baeaf2cb…e0f21`;
  - LICENSE `8a5d8efb…71c5`;
  - no NOTICE;
  - exactly 1 `## Reporting Issues` file;
  - 2 aka.ms feedback hits on line 56;
  - 0 CR files;
  - 0 links into `discover-azure-skills`;
  - 0 hits for the two new `AZURE_FEEDBACK_URL_RE` arms (`api.github.com/repos/microsoft/...` and `gh issue create --repo microsoft/...`). A hit stops work for a re-ruling.

  Stop on any mismatch.
- [x] 1.3 Save the AC5 baseline: on a read-only `origin/main` scratch worktree, `verify --scan --jobs 8`. Record cloudflare, aws-core and google-cloud `files=`/`modified=`.
- [x] 1.4 `foreign_license_marker` pre-measurement (CTO C1), over the same three hydrated Apache packs. Grep for:
  - `SPDX-License-Identifier:`;
  - `BU?SL[ -]?1.1`;
  - `Business Source Licen[cs]e`;
  - frontmatter `license:` values.

  Record the hit list. A foreign hit stops work for a CTO/CLO re-ruling.

## 2. Hydrator, azure parts (tests first)

- [x] 2.1 Before any refactor, add the missing exact-string `toThrow("<full message>")` assertion for `issue-tracker URL survived`, plus a leading-space heading fixture (TS3). `section survived` and both tripwire messages are already exact at test `:824` and `:972-979`.
- [x] 2.2 Write the Guard 1 (rows 1–3, 5–9, including the five URL-arm fixtures and the 500 ms single- and multi-start ReDoS fixtures), Guard 2 (rows 1–3, row 3 as `test.each` over a hard-coded `REQUIRED_IDS`), Guard 3 (rows 1–8 over columns `Apache-2.0`/`MIT`, plus 12a and 13a) and Guard 4 (rows 1–4, row 4 being the verifier scope row) tests. Also write the `check-updates` REVIEW-report unit test (CTO C3). No Guard 5 rows here; they belong to group 6. Use synthetic fixtures only, and pass `tarGzBuffer` on every `hydrateProvider` call. Use stub exports or `import * as sp`, so only the new tests are red (TS11).
- [x] 2.3 Update the 2-arg `scrubProviderFile` call sites (test lines about 355, 723, 728, 752, 759, 766, 1209, 1214) to pass `license`. Rewrite the "every allowed strip rule is wired into scrubProviderFile" block (TS1):
  - skip siblings that share `titleRe`;
  - add an azure fixture;
  - assert `MOD_HEADER_BY_LICENSE.get(license)`.
- [x] 2.4 Implement plan Proposed Solution item 2, azure parts:
  - `AZURE_REPORTING_ISSUES_RULE`, `AZURE_FEEDBACK_URL_RE`;
  - `HEADING_STRIP_RULES` (`Object.create(null)`, deep-frozen, tripwires `{re, what, trim}`, fixed order: cloudflare first, then `Object.keys` filtered, `Object.hasOwn`);
  - `MIT_MOD_HEADER`;
  - a 2-entry `MOD_HEADER_BY_LICENSE`: a null-prototype, deep-frozen object of `{header, missingCode}` entries, read with `Object.hasOwn` (CTO C5);
  - `KNOWN_MOD_HEADERS`, derived from that table;
  - `STRIP_CAPABLE_LICENSES = {Apache-2.0, MIT}`;
  - `modHeaderFor`, called only after a rule fired;
  - `AZURE_FEEDBACK_URL_RE` with five arms, and the copied threat-model JSDoc;
  - `scrubProviderFile(raw, rules, license)` with `scrub_license_invalid`;
  - `validateLockfile` `lockfile_invalid: <id>.strip_rules_unsupported_license`, placed after the allowlist and rule loops;
  - the verifier's `mod_header_missing`/`apache_4b_missing`/`mod_header_wrong_license` (via `.get()`, never an eager throw);
  - `check-updates --scan`: a report-only `review: [{provider, path, rule_ids}]` array in the report JSON and summary (CTO C3);
  - JSDoc with `@throws` on every new export.
- [x] 2.5 `bun test plugins/soleur/test/provider-skills.test.ts` is green, and the existing google/cloudflare expected strings are unchanged (AC8).

## 3. Azure lock entry plus live hydrate

- [x] 3.1 Append the `azure` entry (plan Proposed Solution 1) with `scan_allowlist: []`. Run `SKILL_SECURITY_SCAN_OFFLINE=1 node plugins/soleur/scripts/sync-providers.mjs hydrate --provider azure --dest "$(mktemp -d)" --scan --jobs 8` and expect `scan_failed: 23`.
- [x] 3.2 Add exactly the 23 Scan Baseline allowlist entries, with SHAs from `.hydrated.json`; the two churners cite #14094. Re-run until exit 0, and audit the REVIEW verdicts.
- [x] 3.3 Run `verify --provider azure --scan --jobs 8` and expect `files=888 modified=1`. Check that the hydrated `known-limitations.md` starts with `MIT_MOD_HEADER`.
- [x] 3.4 Run `check-updates --provider azure --scan --report-json <f>` and expect `blocked == []`, or drift-only listed. Never pass `--write-lock`.
- [x] 3.5 Committed-lock block `toEqual`-pins `strip_rules`, `license`, `license_sha256` and `scan_allowlist.length` (23) (CTO C4).
- [x] 3.6 Scope proof: every hydrated path matches `^skills/.+\.md$`, outside `discover-azure-skills`.

## 4. Azure router, legal and docs (azure-only texts)

- [x] 4.1 Router and cursor:
  - T7 description (18 words) and L7 notice;
  - `azure` row, plus `azure`/`azure.yaml` in Step 1;
  - Step 3 item 6 (a)–(e) with the `*/SKILL.md` glob (no prefix list);
  - CTO T6 attribution sentence in item 5 (`TRUST_BOUNDARY_BULLETS` stays 6);
  - CTO C7 body additions: "never fetch an omitted script or asset from any remote" in 6(b); persistent `AZURE_DEV_USER_AGENT` forms in 6(e); 6(f) azure repo-link rule and Azure-credential host rule. Item 5 anchors stay byte-stable.

  Dry-run: `*/SKILL.md` matches all 27 azure skills.
- [x] 4.2 `plugins/soleur/NOTICE`: the CLO L2 azure block, with MIT text verbatim from the pinned bytes and no final period added.
- [x] 4.3 `knowledge-base/legal/compliance-posture.md`: the CLO L8 header comment, tier clause and `azure` row.
- [x] 4.4 Make the `plugins/soleur/README.md` row edit (Azure), and make `scripts/probe-provider-skills.sh` require `azure`.

## 5. Azure ADR plus C4

- [x] 5.1 Append ADR-347 `## Amendment 2026-12-13 (2)`, It opens by stating that the existing amendment counts as (1) and is not retitled. It records the azure-shipped mechanisms (`scrub_license_invalid`, all-files `mod_header_wrong_license`, `STRIP_CAPABLE_LICENSES`). It also carries the re-audit runbook changes:
  - churner exemption until #14094, gated on the HIGH-RISK line-set diff (CTO C8);
  - exact re-audit steps;
  - provider-generic wording.
- [x] 5.2 Apply the `model.c4` **U10** wording (CTO C2: final in the azure commits, with no swap later), then run `bash scripts/regenerate-c4-model.sh`. Checks:
  - the semantic sweep for stale Apache-only claims;
  - a positive grep for the new wording;
  - `c4-model-freshness.test.sh`, the C4 tests and `c4-count-parity.test.sh`.
- [x] 5.3 Record the last azure commit SHA, needed by the Phase 6.2 entry check.
  - Last azure commit: `3fcf7f6b90` (docs(adr): ADR-347 amendment (2) admits azure; license-neutral C4 wording). The azure group is `9b7df53c8f..3fcf7f6b90` (5 commits).
  - Entry-check caveat: the line-granular `git diff -U0 ... | grep '^+[^+]'` form prints one `terraform` hit for `model.c4`. That hit is the existing `terraform destroy` on line 170, the same physical line U10 rewrites, so a line diff re-emits it. Use `git diff --word-diff=porcelain origin/main <last-azure-commit> -- knowledge-base/engineering/architecture/diagrams/model.c4` for `model.c4`: the added words are only `packs under the ADR-347 SPDX license allowlist;` (0 token hits). The `grep -ow terraform | wc -l` count is 22 at both `origin/main` and `3fcf7f6b90`. The other eight files add 0 token lines.

## 6. Terraform group (contiguous)

Terraform group commits (in order), all after the last azure commit `81fcf7b6a2`:
`7c1d97e8f9` (hydrator: MPL-2.0, `MPL_MOD_HEADER`, `foreign_license_marker`), `a541ee8c39` (lock entry, probe), `d6a5caeeae` (router), `a40845ac9d` (LICENSE carve-outs, `licenses/MPL-2.0.txt`, NOTICE, compliance-posture, README), `de8169b42a` (ADR-347 amendment (3)), then the `docs(tasks)` commit that adds this record. The group was droppable by clean revert (`git revert 7c1d97e8f9^..<that docs(tasks) commit>`) until the review fix rounds (`8695d70eb2..HEAD`) edited the same hunks; that contingency is retired (AC17).

- [x] 6.1 Re-verify the terraform pin. Check:
  - `compare 5e30fa5c867ba6777c37e4206babfd08049c396f...main`: `identical` (ahead 0, behind 0), 2026-12-14;
  - archive `eed60ce7…67fc` (207,324 B), downloaded into an isolated `/var/tmp` scratch dir, never executed;
  - LICENSE `3f3d9e00…9d04`;
  - no NOTICE;
  - 0 BUSL/SPDX in the 40 in-scope md (16 skills); the only `license:` lines are 9 × `license: MPL-2.0`; 0 CR files.
- [x] 6.2 Entry check, added lines only and word-bounded, run against the merge-base `c66735c511` (origin/main has moved on): the line diff prints only the existing `model.c4` line-170 `terraform destroy` (the 5.3 caveat); the other eight shared files add 0 token lines; `git diff --word-diff=porcelain` of `model.c4` adds only `packs under the ADR-347 SPDX license allowlist;`; `grep -ow terraform | wc -l` is 22 at both ends. NOTICE, compliance-posture, ADR-347 and the lock add 0 terraform-group tokens (the only lock hits are azure upstream paths `examples/terraform/README.md` and `output-adapters/terraform.md`).
- [x] 6.3 Tests written first and confirmed red (29 new failures, 252 passing, before `7c1d97e8f9`; 11 red before `a541ee8c39`; 5 red before `d6a5caeeae`; 4 red before `a40845ac9d`). Guard 6 row 4 stays merged into row 3 (plan cut list).
- [x] 6.4 Implemented in `7c1d97e8f9`. `foreign_license_marker` is exported as `findForeignLicenseMarker` plus `FOREIGN_LICENSE_PROSE_RE`, `SPDX_LICENSE_LINE_RE` and `FRONTMATTER_LICENSE_KEY_RE` (no `g`/`y`). It reuses `FRONTMATTER_RE` and the BOM handling, checks every line, and is keyed on `provider.license`. Message: `foreign_license_marker: <rel>:<line> (<reason>); review before moving the pin`.
- [x] 6.5 Lock entry appended. The first hydrate gave `scan_failed: 2` (both `write-credential-dotfile`: SKILL.md line 287 and credential-chain.md line 436 are `>` precedence arrows). With the 2 entries the re-run exits 0 (`files=40 scanned=40 allowlisted=2 high_risk=0`).
- [x] 6.6 `verify --provider terraform --scan --jobs 8`: `files=40 modified=0 low_risk=38 review=0 allowlisted=2 high_risk=0`. Byte identity: all 40 hydrated shas equal their tarball members (0 differ, `modified_files: []`), and the hydrated set equals the tarball's in-scope set. `check-updates --provider terraform --scan`: `blocked=[]`, `unchanged=[terraform]`, `review=[]`.
- [x] 6.7 Router and cursor done in `d6a5caeeae`. Glob dry-run: `*/SKILL.md` under `plugins/terraform/skills` matches 16 of 16. Deviation: item 7(a) names `new-terraform-provider/assets/main.go` and `new-terraform-provider/assets/provider.go` instead of bare `assets/...`, because `components.test.ts` rejects bare `assets/` backtick references (the azure item already uses skill-qualified paths).
- [x] 6.8 Both LICENSE carve-outs reworded in one commit (`a40845ac9d`). `plugins/soleur/licenses/MPL-2.0.txt` was copied byte-for-byte from the tarball (sha `3f3d9e00…9d04`, sha-tested).
- [x] 6.9 NOTICE terraform block (plan T4, exact).
- [x] 6.10 compliance-posture: terraform comment, the azure comment's carve-out clause, tier paragraph, terraform row, `last_updated: 2026-12-14`. The google comment's own historical "LICENSE carve-outs unchanged" is left as written.
- [x] 6.11 README row adds Terraform; the probe requires `terraform`.
- [x] 6.12 ADR-347 amendment (3) plus the Decision 1 in-place pointer (`de8169b42a`); no C4 change.
- [x] 6.13 Full-lock `verify --scan --jobs 8` across five providers, rc 0, 0 `foreign_license_marker` hits, so the check applies to every provider with no narrowing (AC5, AC23):
  - cloudflare `files=208 modified=26`, aws-core `files=746 modified=0`, google-cloud `files=1100 modified=2`: equal to the origin/main baseline (1.3);
  - azure `files=888 modified=1`, terraform `files=40 modified=0`.

## 7. Gate sweep and verification

- [x] 7.1 Gates run on the terraform-group HEAD. Local `scripts/test-all.sh --affected` was NOT executed to completion: per the operator constraint, CI is the gate. The run was stopped by the lead, and no rc or summary was read from it. Targeted suites:
  - `bun test plugins/soleur/test/provider-skills.test.ts`: 294 pass / 0 fail;
  - `bun test plugins/soleur/test/components.test.ts`: 1669 pass / 0 fail, budget unchanged at 2605;
  - `sync-cursor-name-map --check`: `cursor-name-map ok`;
  - `bash scripts/probe-provider-skills.sh`: `PROVIDER_SKILLS_PROBE_OK`;
  - `c4-count-parity.test.sh` and `c4-model-freshness.test.sh`: ALL TESTS PASSED;
  - vitest (provider-skills-sandbox, c4-code-syntax, c4-render): 3 files / 40 tests pass;
  - `lint-guard-contract.py`: 6 guard entries, rc 0;
  - `format-lint-gate.py check`: PASS.
- [x] 7.2 Mutation record: 62 rows, each in a fresh `soleur-sandbox.sh new test-design` copy, pristine rc 0 then mutant rc 1 naming the row's test. Result: 62 KILL. Two first-pass SKIPs (G1-3e, H1) were driver anchor errors; they were re-run and killed. The rows cover Guard 1 rows 1–3, 5–9 plus H1/H2, Guard 2 rows 1–4, Guard 3 rows 1–6 and 8–13b, Guard 4 rows 1–4, Guard 5 rows 1–6 plus H3, Guard 6 rows 1–3 and 5, plus ALLOWED_LICENSES, MPL-2.0.txt, LICENSE and router 7(e). The collapsed `<details>` for the PR body is at `/var/tmp/azure-onboard/mutation-record.md`.
- [ ] 7.3 Ship-phase: the branch is not pushed, so no `quality-advisory` run covers the lock/hydrator commits (the only run, on the plan-only head, took 34 s). Read the duration after the push; if it is over 15 minutes, add the single CI-only `timeout-minutes: 40` commit after the terraform group.
- [x] 7.4 CLA check: `git log --format='%an <%ae>' c66735c511..HEAD | sort -u` gives one author, `Jean Deruelle <jean.deruelle@jikigai.com>`.
- [x] 7.5 CTO C3 "summary" (owed item from 5): resolved without a fork (see the decision-challenges row). The summary is `check-updates`' own `SOLEUR_PROVIDER_CHECK_UPDATES … review=N` line, already shipped in the azure commits next to the JSON `review` array. `scheduled-provider-skills-sync.yml` is not edited (AC16; its hash is pinned). Its PR body renders per-provider REVIEW counts from `report.updated[].scan`, not the `review` array; 8.4 discloses that on #14094.

## 8. Ship-phase (not work blockers)

- [ ] 8.1 PR body:
  - `Ref #14084` (never `Closes`);
  - `## Changelog` plus `semver:minor`;
  - the AC5 output;
  - the Glob dry-run counts;
  - the byte-identity proof;
  - a note that `licenses/MPL-2.0.txt` is verbatim (sha-tested).
- [x] 8.2 Comment on #14084: microsoft/azure-skills onboarded as `azure`; MicrosoftDocs/agent-skills stays deferred. Confirm it is still OPEN.
- [x] 8.3 Folded into #14151 (the four-sync measurement, due about 2027-01-10) instead of a separate issue.
- [x] 8.4 Comment on #14094 that blocking per-provider REVIEW pins and the HIGH-RISK line-set re-audit are deferred to it (CTO C3, C8). Say whether the sync workflow renders the report's `review` array into the PR body.
- [x] 8.5 Render the `decision-challenges.md` taste and user-challenge rows into the PR body and an `action-required` issue.

## 9. Post-cap residuals (documented in place)

The escalation cap (2) was reached; the capped verification seat over `397ee1958d..96b16ec541` found six P3s. ADR-267's post-cap rule says file them, never fix them in this PR; the filing gate refused the issue as inside the inline threshold, and no `hr`/`wg` rule id mandates the filing, so they are recorded here (`wg-when-deferring-a-capability-create-a`) and in the PR body:

1. Item 5's allowed-reads list does not include the tracked-file read it allows separately; `git ls-files -s` checks the index, so uncommitted local values pass. Fix: list it, conditioned on `git diff --quiet -- <file>`.
2. `tar_duplicate_entry`, `resolved path escapes stageDir` and `non_utf8_content` messages in `sync-providers.mjs` print names without `quoteTarName` (they can hold U+061C, U+200B-200F, U+2060-2064, U+FEFF).
3. A missing `main.tfvars.json` makes the 6(h) rewrite exit 0 (perl warns, exits 0). Fix: start with `[ -f INFRA_DIR/main.tfvars.json ]`.
4. The remote-script carve-out routes package-manager installs to install rules that do not cover a new unlocked dependency added on an upstream instruction.
5. Every new router shell command should get a run test under `gitFixtureEnv`, including a non-repo row.
6. The content-strategy P3 row says playbook commands or templates are shown before they run; the router shows code only for templates fetched on an upstream instruction plus a few named commands.

Second capped seat over `200991dbb3..65d84564c2` (0 P1, 0 P2), three more P3s:

7. The create check refuses a not-yet-created `INFRA_DIR` on macOS (BSD `realpath` fails on a missing path; GNU resolves it). Fails closed. Fix: `mkdir -p` INFRA_DIR inside the repository first, or check `realpath` of its parent.
8. Under Git for Windows, `git rev-parse --show-toplevel` prints `C:/...` and MSYS `realpath` prints `/c/...`, so both guards always refuse. Fails closed. Fix: compare against `"$(cd "$t" && pwd -P)"`.
9. The create check prints nothing when it refuses, so the agent cannot say which condition failed. Fix: give each test its own stderr line.

