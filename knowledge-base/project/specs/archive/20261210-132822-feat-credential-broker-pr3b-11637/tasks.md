# Tasks: Credential broker PR-3b1 (#11637, epic #9842)

Plan: `knowledge-base/project/plans/2026-12-05-feat-credential-broker-pr3b-topology-plan.md` (scoped to PR-3b1;
the PR-3b2 and PR-3c sections are specified, not built here).
Rulings: `decision-challenges.md` in this directory (CTO F66-F99, CLO L-a..L-j); F1-F65 archived at
`knowledge-base/project/specs/archive/20261207-201555-feat-credential-broker-pr3-11637/decision-challenges.md`.
Threshold: single-user incident. Ref #11637 (no Closes). Draft PR #13848. Ships dark; no public or legal wording change.
Legend: [x] done · [~] partial · [ ] todo. TDD: every task lands its failing test first (`cq-write-failing-tests-before`).

## Gate 0 — before implementation

- [x] 0.1 DONE 2026-12-05 / 2026-12-09 — CLO plan re-screen (AC-L1..L12) and amendment re-screen (AC-L13..L15, L-f..L-j).
- [x] 0.2 DONE 2026-12-09 — CTO split and design rulings F66-F94 (split F74; placement revised by F74a, F87, F89, F93).
- [x] 0.3 CPO sign-off on the PR-3b1 scope recorded before `soleur:work` (plan User-Brand Impact).

## Phase P1 — key seam and reasons

- [x] 1.1 RED: record hex digests on main BEFORE the move for PR-3a's fixtures under `vi.stubEnv('SENTRY_USERID_PEPPER', <synthesized>)`; after the move both `computeActionHash` and `computeActionHashWithKey(x, deriveApprovalHashKey())` equal them; 31- and 33-byte keys throw `key_unavailable`.
- [x] 1.2 Create `server/approval/hash-key.ts` (`deriveApprovalHashKey`, env-default `hmacActionText`, `computeActionHash`); `canonical.ts` keeps canonical text + HMAC and adds `computeActionHashWithKey`; export `isVendRestEndpoint` (F81, F92).
- [x] 1.3 Repoint imports: `gate-flow.ts`, `reattach.ts`, `view-model.ts`, `vend-create.ts`, and the 14 test importers listed in the plan's Files to Edit (no `vi.mock` of `canonical.ts` exists today); re-anchor `test/approval-guard1-mutation.test.sh` mutations G1-K1..K4 on `hash-key.ts` / `computeActionHashWithKey`. Every existing test green with only its import changed.
- [x] 1.4 `VendDeps.actionHashKey()` read in its own try in `decideVend` (any throw is `approval-unavailable`/`key-unavailable`); add the dep to the one `VendDeps` builder, `vend-decision.test.ts`'s `deps()` (F76, F82).
- [x] 1.5 `VEND_REASONS` + `session-restart-required` with agent text (copy deck, `github_push_branch` fallback); `CLASSES` + `push-discovery`; `SUBREASONS` + `host-mismatch`, `host-spelling`, `method-override`, `content-type`, `encoding`, `outside-allowlist`, `flag-off`, `web-off`, `placeholder-position`, `framing`, `request-target`; audit `source` admits `"intercept"`; drop the "push-not-vended" comment. Cross-consumers: `vend-audit.ts`, `sentry-scrub.ts`, `vend-agent-text.test.ts` (length pin), `vend-sentry-scrub.test.ts`, `vend-audit.test.ts`.

## Phase P2 — contract and policy leaves

- [x] 2.1 `intercept-contract.ts` (CarrierCapabilities, InterceptedRequest with required `host` and lazy memoized `body()`, InterceptSession with optional `credentialStandIn`, BrokerVerdict without `notify`, InterceptDeps, Interceptor; the four adapter obligations as TSDoc) (F67, F84, F92, F95, F98).
- [x] 2.2 `egress-policy.ts` (REST rules generated from `VEND_REST_ENDPOINTS`; AC-B17 pin test).
- [x] 2.3 `classify.ts` (override headers and `_method` spellings, AC-B14 content type incl. comma refusal, GraphQL refusal, AC-L7 shapes, upload-pack and codeload reads, outside-allowlist refusal per L-j, `STRIPPED_HEADERS`).
- [x] 2.4 `fast-forward.ts` (walk parents inside the pack; `unknown` otherwise; no network; agent value never read) (F86).
- [x] 2.5 `session-scope.ts` (`sessionRepoScope` → `{ repositories }`, github.com only, lowercased; mixed-case and wrong-host tests) (F89, F94).

## Phase P3 — conformance table and core harness, red first (F99)

- [x] 3.1 `conformance/world.ts` (store with exactly-once consume, real `createVendApprovalRequest` with a synthesized pepper, controllable dep failures, barrier and clock, `HarnessObservation` incl. `credentialLocations`, `upstreamBodySha256`, `actionHash`, `fakeSecrets`, `fakeUpstream`).
- [x] 3.2 `conformance/cases.ts` (rows 1-46 per the plan, multi-variant rows split into sub-ids with per-sub-id `requires`; rows 1-7 ids pinned; full expected observations via `baseline()` + overrides; reason names pinned to `vend-audit-keys.ts`).
- [x] 3.3 `harness-core.ts` and `run.test.ts` (explicit `HARNESSES` = glob; runner passes only `row.input`; applicable-id equality counted after `toEqual`; no skip markers; seeded shuffle; constant-deny control fails >= 30 rows; how-to-add-a-harness header). Lands RED against a stubbed `intercept.ts`.

## Phase P4 — interceptor

- [x] 4.1 `intercept.ts`: order (passthrough with one shared host normalizer → host binding by declared capabilities → structural refusals via memoized `body()`: cap, overrides, framing, request-target, comma Content-Type, stand-in position → gate with latch first → classification with method exactness, positive templates and class-keyed encoding), latch re-checks after every await, reply rendering, createVend/pending, one audit per refusal, re-exports for the adapter (F70, F83-F85, F95-F98). Every applicable row green on the core.

## Phase P5 — iron-proxy adapter (in-process only)

- [x] 5.1 Vendor `transform.proto`; `types.ts` with a field-name test against the proto (F91).
- [x] 5.2 `translate.ts`, `route.ts`, `handler.ts` (passthrough at the injector and a rejected `decide()` → REJECT; capabilities `{connect, sni, duplicateHeaders}` all true) (F88).
- [x] 5.3 `harness-iron-proxy.ts` (proto encode-then-decode inputs); every applicable row green through the adapter; adapter unit tests.

## Phase P6 — guards

- [x] 6.1 `transport-boundary.test.ts` (Guard 8: deny scan, runtime closure walk with the closed allowlist and denied paths, adapter isolation; mutation rows 1-9 RED incl. the comment-stripping instrument control and the one-normalizer row; must-PASS rows green).
- [x] 6.2 `dark-boundary.test.ts`: directory-prefix SANCTIONED key `server/egress-adapters/iron-proxy/` → `@/server/credential-broker/intercept` (F83); rewrite the `found.sort()` equality to match the prefix.
- [x] 6.3 `inject-host-census.test.ts` (AC-B12a; whole-literal match via `stringLiteralSites`; allowlist `inject-hosts.ts`, `agent-runner-sandbox-config.ts`, `canonical.ts`, `_predicate-validator.ts`, `cron-oauth-probe.ts`; must-RED synthetic file).

## Phase P7 — ADR

- [x] 7.1 ADR-325 Decision 1 addendum: contract pointer, table pointer, "Does not carry to Cloudflare" list worded per AC-L14a.

## Ship (blocking items)

- [x] 8.1 CLO diff re-screen of PR-3b1 (AC-LD1, L-i). DISCHARGED: knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b1.md; in-PR condition C1 landed.
- [x] 8.2 Commit the PR-3b2 and PR-3c sections as `knowledge-base/project/plans/<date>-feat-credential-broker-pr3b2-chain-plan.md` on branch `feat-credential-broker-pr3b2-11637` cut from main; push with a draft PR saying `Ref #11637`; PR-3b1 does not ship before that draft PR exists (F93). — done: draft PR #13857
- [x] 8.3 PR body: `Ref #11637`; the "Does not carry to Cloudflare" list; the token half of constraint 4 ships in PR-3b2 (F89); no mirror, verify or flag dispatch ran.
- [x] 8.4 File the follow-up for a server-side `fast_forward` compare fallback behind a CLO re-screen (F86), if still wanted. Documented in place, no issue (wg-when-deferring-a-capability-create-a): the PR-3b2 plan records it as a follow-up behind a CLO re-screen, not PR-3b2 scope; CTO F86.
- [ ] 8.5 Operator Hold: merging PR-3b1 (no infrastructure apply; app release with the core uncalled).
