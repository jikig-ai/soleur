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

- [ ] 1.1 Load `soleur:typescript-node` before editing `plugins/soleur/scripts/sync-providers.mjs`.
- [ ] 1.2 Re-verify the azure pin in a fresh empty scratch dir (plan Phase 1). Check:
  - `compare 6ba8673946c3571c5b0dcf51fe0422cc26d2ada6...main` gives `identical`/`ahead`;
  - archive `baeaf2cb…e0f21`;
  - LICENSE `8a5d8efb…71c5`;
  - no NOTICE;
  - exactly 1 `## Reporting Issues` file;
  - 2 aka.ms feedback hits on line 56;
  - 0 CR files;
  - 0 links into `discover-azure-skills`.

  Stop on any mismatch.
- [ ] 1.3 Save the AC5 baseline: on a read-only `origin/main` scratch worktree, `verify --scan --jobs 8`. Record cloudflare, aws-core and google-cloud `files=`/`modified=`.

## 2. Hydrator, azure parts (tests first)

- [ ] 2.1 Before any refactor, add exact-string `toThrow("<full message>")` assertions for every google message, using a leading-space heading fixture (TS3).
- [ ] 2.2 Write the Guard 1 (rows 1–3, 5–9), Guard 3 (rows 1–8, columns `Apache-2.0`/`MIT`), Guard 4 (rows 1–3) and azure Guard 5 rows (1–6, 4b, 4c). Use synthetic fixtures only, and pass `tarGzBuffer` on every `hydrateProvider` call. Use stub exports or `import * as sp`, so only the new tests are red (TS11).
- [ ] 2.3 Update the 2-arg `scrubProviderFile` call sites (test lines about 355, 723, 728, 752, 759, 766, 1209, 1214) to pass `license`. Rewrite the "every allowed strip rule is wired into scrubProviderFile" block (TS1):
  - skip siblings that share `titleRe`;
  - add an azure fixture;
  - assert `MOD_HEADER_BY_LICENSE.get(license)`.
- [ ] 2.4 Implement plan Proposed Solution item 2, azure parts:
  - `AZURE_REPORTING_ISSUES_RULE`, `AZURE_FEEDBACK_URL_RE`;
  - `HEADING_STRIP_RULES` (`Object.create(null)`, deep-frozen, tripwires `{re, what, trim}`, fixed order: cloudflare first, then `Object.keys` filtered, `Object.hasOwn`);
  - `MIT_MOD_HEADER`, a 2-entry `MOD_HEADER_BY_LICENSE`, `KNOWN_MOD_HEADERS`, `STRIP_CAPABLE_LICENSES = {Apache-2.0, MIT}`, `modHeaderFor` (called only after a rule fired);
  - `scrubProviderFile(raw, rules, license)` with `scrub_license_invalid`;
  - `validateLockfile` `lockfile_invalid: <id>.strip_rules_unsupported_license`, placed after the allowlist and rule loops;
  - the verifier's `mod_header_missing`/`apache_4b_missing`/`mod_header_wrong_license` (via `.get()`, never an eager throw);
  - `foreign_license_marker`, per line, with the TS10 parsing rules, for all providers;
  - JSDoc with `@throws` on every new export.
- [ ] 2.5 `bun test plugins/soleur/test/provider-skills.test.ts` is green, and the existing google/cloudflare expected strings are unchanged (AC8).

## 3. Azure lock entry plus live hydrate

- [ ] 3.1 Append the `azure` entry (plan Proposed Solution 1) with `scan_allowlist: []`. Run `SKILL_SECURITY_SCAN_OFFLINE=1 node plugins/soleur/scripts/sync-providers.mjs hydrate --provider azure --dest "$(mktemp -d)" --scan --jobs 8` and expect `scan_failed: 23`.
- [ ] 3.2 Add exactly the 23 Scan Baseline allowlist entries, with SHAs from `.hydrated.json`; the two churners cite #14094. Re-run until exit 0, and audit the REVIEW verdicts.
- [ ] 3.3 Run `verify --provider azure --scan --jobs 8` and expect `files=888 modified=1`. Check that the hydrated `known-limitations.md` starts with `MIT_MOD_HEADER`.
- [ ] 3.4 Run `check-updates --provider azure --scan --report-json <f>` and expect `blocked == []`, or drift-only listed. Never pass `--write-lock`.
- [ ] 3.5 Scope proof: every hydrated path matches `^skills/.+\.md$`, outside `discover-azure-skills`.

## 4. Azure router, legal and docs (azure-only texts)

- [ ] 4.1 Router and cursor:
  - T7 description (18 words) and L7 notice;
  - `azure` row, plus `azure`/`azure.yaml` in Step 1;
  - Step 3 item 6 (a)–(e) with the `*/SKILL.md` glob (no prefix list);
  - CTO T6 attribution sentence in item 5 (`TRUST_BOUNDARY_BULLETS` stays 6).

  Dry-run: `*/SKILL.md` matches all 27 azure skills.
- [ ] 4.2 `plugins/soleur/NOTICE`: the CLO L2 azure block, with MIT text verbatim from the pinned bytes and no final period added.
- [ ] 4.3 `knowledge-base/legal/compliance-posture.md`: the CLO L8 header comment, tier clause and `azure` row.
- [ ] 4.4 Make the `plugins/soleur/README.md` row edit (Azure), and make `scripts/probe-provider-skills.sh` require `azure`.

## 5. Azure ADR plus C4

- [ ] 5.1 Append ADR-347 `## Amendment 2026-12-13 (2)`, including the re-audit runbook changes (churner exemption until #14094, exact re-audit steps, provider-generic wording).
- [ ] 5.2 Apply the `model.c4` T11 wording, then run `bash scripts/regenerate-c4-model.sh`. Run the C4 tests and `c4-count-parity.test.sh`.
- [ ] 5.3 Record the last azure commit SHA, needed by the Phase 6.2 entry check.

## 6. Terraform group (contiguous; droppable)

- [ ] 6.1 Re-verify the terraform pin. Check:
  - `compare 5e30fa5c867ba6777c37e4206babfd08049c396f...main`;
  - archive `eed60ce7…67fc`;
  - LICENSE `3f3d9e00…9d04`;
  - no NOTICE;
  - 0 BUSL/SPDX in the 40 in-scope md.
- [ ] 6.2 Entry check: `git diff origin/main <last-azure-commit>` over the shared files shows no `Terraform|terraform|MPL|HashiCorp|IBM` tokens.
- [ ] 6.3 Write these tests first and confirm they are red:
  - Guard 3 rows 9–13;
  - terraform Guard 5 rows;
  - Guard 6 rows 1–3 and 5;
  - Guard 2 row 4, the five-provider message and the describe title;
  - the behavioural `ALLOWED_LICENSES` test (accepts `MPL-2.0`; rejects LGPL-2.1, EPL-2.0 and CC-BY-4.0);
  - the `licenses/MPL-2.0.txt` sha test;
  - the "committed lock activates every terraform guard" block.
- [ ] 6.4 Implement:
  - add `MPL-2.0` to `ALLOWED_LICENSES`;
  - add `MPL-2.0 → MPL_MOD_HEADER` (exact CLO M3 string) to the map;
  - keep `MPL-2.0` out of `STRIP_CAPABLE_LICENSES`.
- [ ] 6.5 Append the `terraform` lock entry (plan T1). Hydrate with `--scan` and expect `scan_failed: 2`. Add the 2 allowlist entries, then re-run to exit 0.
- [ ] 6.6 Run `verify --provider terraform --scan` and expect `files=40 modified=0`. Byte identity: all 40 hydrated shas equal their tarball members. `check-updates` gives `blocked == []`.
- [ ] 6.7 Router and cursor:
  - U7 description and M6 notice;
  - `terraform` row, Step 1 hints plus the both-packs sentence, and the `terraform-architect` distinction;
  - item 7 (a)–(e) with `*/SKILL.md` (16 matched).
- [ ] 6.8 Legal and docs: root `LICENSE` and `plugins/soleur/LICENSE` carve-outs (CLO M4(a)) in one commit, and the new `plugins/soleur/licenses/MPL-2.0.txt` copied byte-for-byte from the tarball.
- [ ] 6.9 NOTICE terraform block (plan T4).
- [ ] 6.10 compliance-posture:
  - the terraform header comment;
  - the azure comment's "LICENSE carve-outs reworded for MPL-2.0";
  - the tier paragraph;
  - the terraform row.
- [ ] 6.11 README row (adds Terraform), and the probe requires `terraform`.
- [ ] 6.12 Append ADR-347 `## Amendment 2026-12-13 (3)`, including the `foreign_license_marker` triage paragraph and the CLO M2(2) strip-capability condition, and make the Decision 1 in-place pointer edit. Apply the C4 U10 wording and regenerate.
- [ ] 6.13 Run the full-lock `verify --scan --jobs 8` across five providers with 0 `foreign_license_marker` hits (AC5). If anything hits, narrow the check to terraform and record the hit list (AC23).

## 7. Gate sweep and verification

- [ ] 7.1 Run plan Phase 7 in full:
  - `bun test` provider-skills and components;
  - `sync-cursor-name-map --check`;
  - the probe;
  - c4-count-parity;
  - the web-platform vitest set (provider-skills-sandbox, c4-code-syntax, c4-render);
  - `lint-guard-contract.py`.
- [ ] 7.2 Mutation record: one driver loops over every RED row and H1–H3, each in a fresh sandbox copy (`scripts/soleur-sandbox.sh new test-design`). Record a pristine exit 0, a mutant exit 1 naming the row's test, and the landed diff. A non-applying mutant counts as SKIP. Put it in a collapsed `<details>` in the PR body.
- [ ] 7.3 Read the `quality-advisory` duration. If it is over 15 minutes, set `timeout-minutes: 40` in one CI-only commit after the terraform group (AC17).
- [ ] 7.4 CLA check: `git log --format='%an <%ae>' origin/main..HEAD | sort -u`.

## 8. Ship-phase (not work blockers)

- [ ] 8.1 PR body:
  - `Ref #14084` (never `Closes`);
  - `## Changelog` plus `semver:minor`;
  - the AC5 output;
  - the Glob dry-run counts;
  - the byte-identity proof;
  - a note that `licenses/MPL-2.0.txt` is verbatim (sha-tested).
- [ ] 8.2 Comment on #14084: microsoft/azure-skills onboarded as `azure`; MicrosoftDocs/agent-skills stays deferred. Confirm it is still OPEN.
- [ ] 8.3 File a dated tracking issue, due about 2027-01-10, for the blocked rate and azure diff size over four weekly syncs.
- [ ] 8.4 Render the `decision-challenges.md` taste and user-challenge rows into the PR body and an `action-required` issue.
