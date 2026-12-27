# Tasks: Onboard `vercel/vercel-plugin` Provider Skill Pack (ADR-347)

Plan: `knowledge-base/project/plans/2026-12-14-feat-onboard-vercel-provider-skill-pack-plan.md`
Issue: `#14167` | PR: `#14166` | Branch: `feat-provider-skills-vercel`

## Phase 1: Failing Tests & Probe Contract (TDD Red)

- [x] 1.1 Update `plugins/soleur/test/provider-skills.test.ts`:
  - [x] 1.1.1 Add `"vercel"` to `REQUIRED_IDS`, `PROBE_EXPECTED_MSG`, `STEP1_ID_LIST`, and `"8. "` to `STEP3_SHAPE`.
  - [x] 1.1.2 Update `expectStep3Shape` tail-heading check, splice item-7 EOF negative clause before `\n8. `, shift negative row `8.` → `9.`, and mirror EOF clause check on `8. For \`vercel\``.
  - [x] 1.1.3 Update `const U7` to the exact 17-word third-person `description:` string.
  - [x] 1.1.4 Add assertions for `Vercel, Inc.` in Non-endorsement, 12-line Apache-2.0 grant + `Full licence text: licenses/Apache-2.0.txt` in `plugins/soleur/NOTICE`, Step 3 item 8 `(a)`–`(d)` guardrails, and an offline synthetic-tarball test verifying root `entry_skill: "vercel.md"` + `exclude_globs`.
- [x] 1.2 Add a root-level `/usr/local/share/soleur/providers/vercel@<sha>/vercel.md` read-only allowlist + `support` persona denial test case to `apps/web-platform/test/provider-skills-sandbox.test.ts`.
- [x] 1.3 Run `bun test plugins/soleur/test/provider-skills.test.ts` and confirm new `vercel` assertions fail before implementation.

## Phase 2: Lockfile Pin & Probe Script (TDD Green — Data)

- [x] 2.1 Add `vercel` provider entry to `plugins/soleur/providers.lock.json` (`display_name: "Vercel"`, `repo: "vercel/vercel-plugin"`, `license: "Apache-2.0"`, `commit_sha: "b9364208294e06cdc8097b7d042978205dc3415d"`, `archive_sha256`, `license_sha256`, `notice_sha256: null`, `include_globs: ["vercel.md", "skills/**/*.md"]`, 12 `exclude_globs` including `**/upstream/**` and `skills/offload-to-sandbox/**`, `strip_rules: []`, `entry_skill: "vercel.md"`, 6 audited `scan_allowlist` entries).
- [x] 2.2 Update `scripts/probe-provider-skills.sh` to require `ids.includes("vercel")` and update the error message.
- [x] 2.3 Run `SKILL_SECURITY_SCAN_OFFLINE=1 node plugins/soleur/scripts/sync-providers.mjs hydrate --provider vercel --scan --force --dest "$(mktemp -d)"` and verify `state=ok` across 91 `.md` files with 0 failures.

## Phase 3: Router, Cursor Mirror, Attribution, ADR & Compliance Docs (TDD Green — Docs/Config)

- [x] 3.1 Update `plugins/soleur/skills/provider-skills/SKILL.md`:
  - [x] 3.1.1 Update `description:` to `"This skill should be used for Cloudflare, AWS, Google Cloud, Azure, Vercel, and Terraform via read-only skills."` (17 words; headroom 22).
  - [x] 3.1.2 Add `Vercel, Inc.` to the Non-endorsement notice, add `vercel` row to Supported Providers table, add `vercel` + `vercel.json`/`vercel.ts`/`.vercel/project.json` to Step 1.
  - [x] 3.1.3 Add compact Step 3 item 8 `(a)`–`(d)` sub-bullets (leading with `item 5 applies throughout`, covering excluded `vercel.md` links, `.env.local`/`.env.custom.bak`/`auth.json`/`$XDG_DATA_HOME`/`VERCEL_TOKEN`/`VERCEL_OIDC_TOKEN`/`api.vercel.com`/no `--token` argv/`git check-ignore -q .env.local`, scoped `npx skills add`/`vercel install`/`vercel integration add`/`pnpm i -g vercel`/`vercel telemetry`/`mcp.vercel.com`, mutating-command approval gates, and `soleur:nextjs-react`/`soleur:ai-elements` precedence).
- [x] 3.2 Mirror exact `description:` in `plugins/soleur/cursor/skills/soleur-provider-skills/SKILL.md`.
- [x] 3.3 Update `plugins/soleur/NOTICE` with `vercel/vercel-plugin` attribution block, verbatim 12-line Apache-2.0 grant, `Full licence text: licenses/Apache-2.0.txt`, and Vercel non-endorsement notice (no skill counts).
- [x] 3.4 Update `plugins/soleur/README.md` (`provider-skills` row).
- [x] 3.5 Amend `knowledge-base/engineering/architecture/decisions/ADR-347-multi-provider-external-skill-packs.md` with Amendment `2026-12-14 (4)` (including the `env-vars` exception, `offload-to-sandbox` exclusion, 0 non-Vercel copyrights, and item 8 guardrails).
- [x] 3.6 Update `knowledge-base/legal/compliance-posture.md` with the `vercel` row and merge-conditioned CLO HTML comment citing `#14067`.

## Phase 4: Verification

- [x] 4.1 Run `SKILL_SECURITY_SCAN_OFFLINE=1 bash plugins/soleur/skills/skill-security-scan/scripts/run-scan.sh plugins/soleur/skills/provider-skills/SKILL.md` and confirm `LOW-RISK`.
- [x] 4.2 Run `bash scripts/probe-provider-skills.sh` and confirm `PROVIDER_SKILLS_PROBE_OK`.
- [x] 4.3 Run targeted suites:
  - [x] 4.3.1 `bun test plugins/soleur/test/provider-skills.test.ts`
  - [x] 4.3.2 `bun test plugins/soleur/test/components.test.ts`
  - [x] 4.3.3 `bun test plugins/soleur/test/cursor-name-map.test.ts`
  - [x] 4.3.4 `bun test apps/web-platform/test/server/compound-promote-create-dry-render.test.ts`
  - [x] 4.3.5 `bun test apps/web-platform/test/provider-skills-sandbox.test.ts`
- [x] 4.4 Run `bash scripts/markdown-lint.sh` on all edited markdown files, `bash scripts/sync-readme-counts.sh --check`, and confirm CI's required `test` check passes on the pushed head.
- [x] 4.5 Verify `git diff --name-only origin/main...HEAD` has zero edits to `Dockerfile`, `provider-path.ts`, `sync-providers.mjs`, `install-opencode-adapter.ts`, `scheduled-provider-skills-sync.yml`, and `docs/legal/*`.
