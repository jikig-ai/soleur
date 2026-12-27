---
title: Cosign v3.1.1 emits CamelCase GithubWorkflowRepository on stderr, and dual-org helpers must stay zero-dependency leaves
date: 2026-12-03
category: infra-and-cutover
module: apps/web-platform/infra/ci-deploy.sh, apps/web-platform/server/github/soleur-repo-owner.ts
tags: [cosign, sigstore-go, org-migration, dual-accept, mock-fidelity, vitest-mocks, wave-1-cutover]
issues: [13469, 13470, 13471, 13478]
---

# Learning: empirical Cosign v3.1.1 probe caught a CamelCase stderr mismatch before Wave 1 cutover

## Problem

While building the Phase A dual-accept bridge (`#13471`, Epic `#13478`) to migrate `jikig-ai/soleur` to `soleur-ai/soleur`, two latent traps surfaced that mocked tests alone would have missed:

1. **Cosign v3.1.1 (`sigstore-go`) emits CamelCase `GithubWorkflowRepository`, not spaced `GitHub Workflow Repository`.**
   The existing mock in `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh` emitted `Error: expected GitHub Workflow Repository not found in certificate`. A live offline probe of our pinned container (`gcr.io/projectsigstore/cosign@sha256:57c0e93a829ae213ab4273b5bd31bc24812043183040882d7cc215a12b5a6870`, v3.1.1) against a real signed GHCR image with a mismatched `--certificate-github-workflow-repository` returned:
   `Error: no matching attestations: failed to verify certificate identity: no matching CertificateIdentity found, last error: expected GithubWorkflowRepository to be "soleur-ai/soleur", got "jikig-ai/soleur"`.
   Had `ci-deploy.sh` matched only the legacy spaced string, attempt 1 (`jikig-ai/soleur`) would have failed without falling through to attempt 2 (`soleur-ai/soleur`), causing a SEV-1 deploy outage during Wave 1 cutover (`#13473`). Additionally, Cosign v3's stderr prefix `no matching attestations` / `no matching signatures` would have been misclassified as `unsigned` instead of `wrong_identity` unless the `wrong_identity` check ran first.

2. **Cross-importing module-load constants from mocked server modules breaks sibling Vitest mocks.**
   During review fixes, refactoring `cron-oauth-probe.ts` and `oneshot-gdpr-gate-50d-eval.ts` to import `PROBE_ISSUE_OWNER` from `@/server/github/probe-octokit` broke both suites because their `vi.mock("@/server/github/probe-octokit", ...)` factories only return `createProbeOctokit`. Keeping `getSoleurRepoOwner()` in a zero-dependency leaf (`apps/web-platform/server/github/soleur-repo-owner.ts`) and evaluating it at module load in each consumer preserves both uniform module-load semantics and existing test mock boundaries.

## Solution

- **Empirical container probe before coding:** Always execute the exact pinned container digest (`docker run --rm ...`) against a real artifact when writing stderr-branching logic in deploy gates.
- **Match both legacy and Cosign v3.1.1 tokens:** `ci-deploy.sh` matches `expected (GitHub Workflow Repository|GithubWorkflowRepository)` on fallthrough and checks `expected (GitHub Workflow|GithubWorkflow)` before `no matching signatures` in the classifier; `ci-deploy-test-06` (`7.b5`) drives both stderr variants (`MOCK_COSIGN_V3_STDERR=0` and `1`), and `7.b6` executes the runtime `ALLOWED_IMAGE_ORGS` loop directly.
- **Closed allowlist in zero-dependency leaf:** `getSoleurRepoOwner()` enforces `new Set(["jikig-ai", "soleur-ai"])` and throws on unexpected non-empty values so a Doppler typo fails closed at boot/canary rather than misrouting installation tokens or raw URLs.

## Session Errors

1. **PR-A2 (`#13482`) exact-argv `curl` stub breakage in `plugins/soleur/test/version-banner-hook.test.sh`.**
   Widening `plugin-version.sh`'s `curl` flags (`-fsSL --proto-redir =https --max-redirs 5`) broke a sibling hook test that asserted the exact `curl` argv. Caught by multi-seat review.
   **Prevention:** Before committing any edit to a shared CLI helper script, run `git grep -l '<script-basename>' plugins/ scripts/ tests/` and execute every sibling test suite that exercises it.

2. **PR-A1 (`#13492`) bash `${VAR:-{...}}` brace parsing inside JSON stub defaults.**
   Putting raw JSON objects inside `${STUB_VAR:-{"k":"v"}}` caused Bash to terminate parameter expansion at the first `}`, producing invalid JSON (`jq` exit 5).
   **Prevention:** Assign JSON defaults on their own line (`val='{"k":"v"}'`) and override via `[[ -n "${STUB_VAR+x}" ]] && val="$STUB_VAR"`.

3. **PR-A1 (`#13492`) `guard-vacuity-floor.test.sh` mutant-construction failure (18 > ratchet 17).**
   Placing `MIN_CASES=68` above an intervening accounting `if` prevented `build_mutant()` from walking back to the threshold binding, and the stderr message lacked `classify_mutant()`'s sentinel vocabulary.
   **Prevention:** Always place `MIN_CASES=<N>` on the line immediately above `if (( CASES < MIN_CASES ))`, emit `[FATAL] anti-vacuity assertion floor: only %d cases ran, floor is %d` to stderr, and run `bash scripts/guard-vacuity-floor.test.sh` locally on every new `*.test.sh`.

4. **PR-A1 (`#13492`) `fixture-relative-assert.test.sh` and `fixture-dir-operand-assert.test.sh` failures.**
   Seven redirect/`rm -rf` operands in `scripts/gh-org-transfer-snapshot.sh` lacked `assert_fixture_dir`, and `scripts/gh-org-transfer-snapshot.test.sh` defined a custom `assert_fixture_dir()` instead of the byte-identical P1a copy from `plugins/soleur/test/test-helpers.sh`.
   **Prevention:** Copy `assert_fixture_dir()` byte-for-byte from `plugins/soleur/test/test-helpers.sh` whenever a new shell script performs `rm -rf` or output redirections on dynamic paths, and run both `fixture-relative-assert.test.sh` and `fixture-dir-operand-assert.test.sh` before pushing.

5. **PR-A3 (`#13468`) Vitest `vi.mock` failure when importing `PROBE_ISSUE_OWNER` from `probe-octokit.ts`.**
   Switching `cron-oauth-probe.ts` and `oneshot-gdpr-gate-50d-eval.ts` from `getSoleurRepoOwner()` to `PROBE_ISSUE_OWNER` broke both test files because their `vi.mock("@/server/github/probe-octokit")` stubs omit `PROBE_ISSUE_OWNER`.
   **Prevention:** Keep shared config resolvers in zero-dependency leaf modules (`server/github/soleur-repo-owner.ts`) and evaluate them at module load in each consumer rather than re-exporting through mocked service modules.

6. **PR-A3 (`#13468`) PCRE `(?:...)` in Bash `[[ =~ ]]` regex.**
   Drafted `github\.com(?::[0-9]+)?` in `scripts/followthroughs/soleur-repo-owner-13473.sh`; Bash `[[ =~ ]]` uses POSIX ERE where `(?:` is invalid. Caught before execution and replaced with capturing `(:[0-9]+)?` + `BASH_REMATCH[2]`.
   **Prevention:** Never use PCRE non-capturing groups `(?:...)` in Bash `[[ =~ ]]`; always use POSIX ERE and exercise the branch in the companion `.test.sh`.

## Recurring-vs-One-Off Triage

| # | Item | Recurring? | Disposition |
|---|---|---|---|
| 1 | Cosign v3.1.1 mock-vs-real stderr drift (`GithubWorkflowRepository`) | Recurring | **fix-now-inline** (added `MOCK_COSIGN_V3_STDERR=1` to `ci-deploy-test-01` and exercised both legacy + v3.1.1 in `ci-deploy-test-06` `7.b5`) |
| 2 | Exact-argv curl stub in sibling test (`version-banner-hook.test.sh`) | One-off | Fixed in PR-A2 (`#13482`) |
| 3 | Bash `${VAR:-{...}}` brace parsing | One-off | Fixed in PR-A1 (`#13492`) |
| 4 | `guard-vacuity-floor` / `fixture-relative-assert` / `fixture-dir-operand-assert` shape | Covered by existing CI ratchets | Fixed in PR-A1 (`#13492`); existing repo ratchets enforce mechanically |
| 5 | `probe-octokit` Vitest mock boundary | One-off | Fixed in PR-A3 (`#13468`) via module-load `getSoleurRepoOwner()` leaf |
| 6 | Bash POSIX ERE vs PCRE `(?:...)` | One-off | Fixed before commit in PR-A3 (`#13468`) |
