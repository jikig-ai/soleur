# Tasks: Credential broker PR-3b1 (#11637, epic #9842)

Plan: `knowledge-base/project/plans/2026-12-05-feat-credential-broker-pr3b-topology-plan.md` (scoped to PR-3b1;
the PR-3b2 and PR-3c sections are specified, not built here).
Rulings: `decision-challenges.md` in this directory (CTO F66-F94, CLO L-a..L-j); F1-F65 archived at
`knowledge-base/project/specs/archive/20261207-201555-feat-credential-broker-pr3-11637/decision-challenges.md`.
Threshold: single-user incident. Ref #11637 (no Closes). Draft PR #13848. Ships dark; no public or legal wording change.
Legend: [x] done · [~] partial · [ ] todo. TDD: every task lands its failing test first (`cq-write-failing-tests-before`).

## Gate 0 — before implementation

- [x] 0.1 DONE 2026-12-05 / 2026-12-09 — CLO plan re-screen (AC-L1..L12) and amendment re-screen (AC-L13..L15, L-f..L-j).
- [x] 0.2 DONE 2026-12-09 — CTO split and design rulings F66-F94 (split F74; placement revised by F74a, F87, F89, F93).
- [ ] 0.3 CPO sign-off on the PR-3b1 scope recorded before `soleur:work` (plan User-Brand Impact).

## Phase P1 — key seam and reasons

- [ ] 1.1 RED: known-answer test `computeActionHash(x) === computeActionHashWithKey(x, deriveApprovalHashKey())` on PR-3a fixtures; `computeActionHashWithKey` throws `key_unavailable` on a key that is not 32 bytes.
- [ ] 1.2 Create `server/approval/hash-key.ts` (`deriveApprovalHashKey`, env-default `hmacActionText`, `computeActionHash`); `canonical.ts` keeps canonical text + HMAC and adds `computeActionHashWithKey`; export `isVendRestEndpoint` (F81, F92).
- [ ] 1.3 Repoint imports: `gate-flow.ts`, `reattach.ts`, `view-model.ts`, `vend-create.ts`, and the test importers listed in the plan's Files to Edit; grep `vi.mock` targets for the moved names. Every existing test green with only its import changed.
- [ ] 1.4 `VendDeps.actionHashKey()` read in its own try in `decideVend` (any throw is `approval-unavailable`/`key-unavailable`); add the dep to the three `VendDeps` builders (F76, F82).
- [ ] 1.5 `VEND_REASONS` + `session-restart-required` with agent text (copy deck, `github_push_branch` fallback); `CLASSES` + `push-discovery`; `SUBREASONS` + `host-mismatch`, `host-spelling`, `method-override`, `content-type`, `encoding`, `outside-allowlist`, `flag-off`, `web-off`; audit `source` admits `"intercept"`; drop the "push-not-vended" comment. Cross-consumers: `vend-audit.ts`, `sentry-scrub.ts`, `vend-agent-text.test.ts` (length pin), `vend-sentry-scrub.test.ts`, `vend-audit.test.ts`.

## Phase P2 — contract and policy leaves

- [ ] 2.1 `intercept-contract.ts` (CarrierCapabilities, InterceptedRequest with required `host` and lazy `body()`, BrokerVerdict without `notify`, InterceptDeps, Interceptor; adapter obligations as TSDoc) (F67, F84, F92).
- [ ] 2.2 `egress-policy.ts` (REST rules generated from `VEND_REST_ENDPOINTS`; AC-B17 pin test).
- [ ] 2.3 `classify.ts` (override headers and `_method` spellings, AC-B14 content type incl. comma refusal, GraphQL refusal, AC-L7 shapes, upload-pack and codeload reads, outside-allowlist refusal per L-j, `STRIPPED_HEADERS`).
- [ ] 2.4 `fast-forward.ts` (walk parents inside the pack; `unknown` otherwise; no network; agent value never read) (F86).
- [ ] 2.5 `session-scope.ts` (`sessionRepoScope` → `{ repositories }`, github.com only, lowercased; mixed-case and wrong-host tests) (F89, F94).

## Phase P3 — interceptor

- [ ] 3.1 `intercept.ts`: order (passthrough with host normalization → host binding by declared capabilities → structural refusals via `body()` → gate with latch first → classification), reply rendering, createVend/pending, one audit per refusal, re-exports for the adapter (F70, F83, F84, F85).

## Phase P4 — conformance table and core harness

- [ ] 4.1 `conformance/world.ts` (store with exactly-once consume, real `createVendApprovalRequest` with a synthesized pepper, controllable dep failures, `HarnessObservation`, `fakeSecrets`, `fakeUpstream`).
- [ ] 4.2 `conformance/cases.ts` (rows 1-38 per the plan; rows 1-7 ids pinned; `requires` per row; reason names pinned to `vend-audit-keys.ts`).
- [ ] 4.3 `harness-core.ts` and `run.test.ts` (explicit `HARNESSES` = glob; applicable-id equality; no skip markers; how-to-add-a-harness header). All applicable rows green on the core.

## Phase P5 — iron-proxy adapter (in-process only)

- [ ] 5.1 Vendor `transform.proto`; `types.ts` with a field-name test against the proto (F91).
- [ ] 5.2 `translate.ts`, `route.ts`, `handler.ts` (passthrough at the injector and a rejected `decide()` → REJECT; capabilities `{connect, sni, duplicateHeaders}` all true) (F88).
- [ ] 5.3 `harness-iron-proxy.ts` (proto encode-then-decode inputs); every applicable row green through the adapter; adapter unit tests.

## Phase P6 — guards

- [ ] 6.1 `transport-boundary.test.ts` (Guard 8: deny scan, runtime closure walk with the closed allowlist and denied paths, adapter isolation; mutation rows 1-7 RED, must-PASS rows green).
- [ ] 6.2 `dark-boundary.test.ts`: directory-prefix SANCTIONED key `server/egress-adapters/iron-proxy/` → `@/server/credential-broker/intercept` (F83).
- [ ] 6.3 `inject-host-census.test.ts` (AC-B12a; allowlist confirmed at work time; must-RED synthetic file).

## Phase P7 — ADR

- [ ] 7.1 ADR-325 Decision 1 addendum: contract pointer, table pointer, "Does not carry to Cloudflare" list worded per AC-L14a.

## Ship (blocking items)

- [ ] 8.1 CLO diff re-screen of PR-3b1 (AC-LD1, L-i).
- [ ] 8.2 Commit the PR-3b2 and PR-3c sections as `knowledge-base/project/plans/<date>-feat-credential-broker-pr3b2-chain-plan.md` on branch `feat-credential-broker-pr3b2-11637` cut from main; push with a draft PR saying `Ref #11637`; PR-3b1 does not ship before that draft PR exists (F93).
- [ ] 8.3 PR body: `Ref #11637`; the "Does not carry to Cloudflare" list; the token half of constraint 4 ships in PR-3b2 (F89); no mirror, verify or flag dispatch ran.
- [ ] 8.4 File the follow-up for a server-side `fast_forward` compare fallback behind a CLO re-screen (F86), if still wanted.
- [ ] 8.5 Operator Hold: merging PR-3b1 (no infrastructure apply; app release with the core uncalled).
