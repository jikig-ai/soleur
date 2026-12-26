# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/archive/20261226-185219-2026-12-26-feat-credential-broker-vend-card-write-body-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13872-vend-card-write-body-20261226T140820Z
- cto_spawns=0 after planning (54 rulings recorded during planning, none pending)

### Errors

- None blocking. Wireframe committed in the spec folder; Phase 5 moves it to knowledge-base/product/design/approvals/.
- Deepen pass ran four review seats and one advisor consult, not every available agent (shared host).

### Decisions

- The exact request text joins the hashed action and is refused unless its sha256 matches the forwarded bytes; anything the card cannot show whole is refused with no card.
- CLO ruled storage in approval_request.canonical_action and delivery to dispatcher and browser permitted, on conditions L1-L13.
- No migration, flag change or production write other than the merge and its normal web deploy.
- Shared fixes reach live tool-call cards: more invisible characters marked (T25), per-row catch on reattach (T28).
- Existing strings stay byte-identical; new ones are listed on #13618; flag-on items go to #13946.

### Components Invoked

- soleur:plan, soleur:deepen-plan, clo, cto, cpo, spec-flow-analyzer, ux-design-lead, plan-review and deepen seats

## Operator Constraints

- constraint: The body is agent-written and untrusted. render it safely as text, handle long and non-text bodies, and make sure what is shown is exactly what the approval binds.
- constraint: If the body would have to be stored or sent somewhere new, get a CLO ruling first.
- constraint: Another session is changing this card wording, PR-3e, 13618. Do not rewrite existing strings, coordinate any new ones with it.
- constraint: The broker flag stays off everywhere. Ask me before any production write other than the merge itself.
- constraint: CI is the gate for the full battery only, the pre-ready checks, the ratchet lane and its selected workflow-consumer suites still run. The host has 16 cores and is shared with other sessions.
- ci-is-the-gate: CI is the gate for the full battery only, the pre-ready checks, the ratchet lane and its selected workflow-consumer suites still run.

## Work Phase

- cto_spawns=0. Plan Phases 0 to 5 done in commits `02fed24ccb` (binding), `a0f10fb930` (card), `e2702c30f0` (no-leak and retention tests) and the records commit after them.
- **Red-drive, 2026-12-26 (each mutation alone, then restored):** Guard 1 rows 1 to 11 all RED (row 6 as two mutants); Guard 2 rows 1 to 5 all RED (row 1 on both report paths). Rule mutants RED: title length, title control characters, empty title, branch pattern, required members, template without a table, storable keys, unpaired surrogates, wrong flag type, classifier cap, reattach cause. Two rows were GREEN first and gained a test: a create that throws an error quoting the row, and the `cause: render` field. One mutant is equivalent: dropping the array check changes nothing, because an array never has the required members.
- **Inbox cost (T22):** 100 REST rows at the cap: 1107, 1443 and 3193 ms on a loaded host (load 40 to 90). Over 250 ms, so an item is on #13946.
- **Browser check (Chromium, compiled CSS, 390 px and 1280 px, chat and landing):** box 288 px high for 5503 to 12009 px of text, End reaches the last line, no sideways overflow in the box or the page, tab order box, Deny, Approve; no network request from the content; a short text is 43 px high.
- **Conformance row 7b** moved to an address that is not a REST write, within L10; the frozen verdict file has no diff. `test/infra/egress-chain/session-rows.ts` needs no change.
- The live-database file keeps 38 cases: the new sweep and erasure row extends the AC-A18 case, so the floor in `rls-authz-fuzz.yml` stays exact without a workflow edit.
- #13946 has the pre-flag-on items: https://github.com/jikig-ai/soleur/issues/13946#issuecomment-8097074492. #13618 has the string list: https://github.com/jikig-ai/soleur/issues/13618#issuecomment-8096017681
- `b11-v1` sweep: the GDPR Policy and DPD pointers stay as L11 says (#13946); the other `docs/legal` hits are "such as" examples; test files use it as a fixture value.

## Review Phase

- **Panel (16 seats, single-user-incident tier) on `280640b278`:** 0 P1; every P2 fixed or ruled.
- **Fix round 1 (`b5af5fb01e`):** 15 seats returned, P3 only. **Verification pass (`72637f3ecc`):** 0 P1, 0 P2, 3 P3, all wording. **Escalated round (`d388d47a1c`, merged with main as `c096e6ed01`):** 9 of 9 seats, no finding.
- **Tests on the reviewed code:** 91 files, 4230 tests, type check and eslint clean. The last fix changed comments and records only; its two suites pass (198).
- **Guard battery subset** (`--only '^G1-((CV|VC)[0-9]+|F6|D4|KU2|WR20)-'`, 2026-12-26): 26 of 26 killed, 560 of 560 checks, `verdicts-87db69acd1.ts` without a diff. The earlier run stopped at its control because of host load and counts for nothing.
- **Scan gate:** ok on the panel range (3 findings, test-only or escaped) and on each fix range. Anti-slop: one advisory note on rounded corners, the card's existing style. GDPR path gate: no match. AI chat screen check: no match.
- **Flag (6.4):** `FLAG_CREDENTIAL_BROKER` is 0 in dev and prd; Flagsmith default false, zero overrides.
- **CLO attestation (6.3):** `knowledge-base/legal/audits/2026-12-counsel-review-13872.md`.
- **#13946 additions:** comments 8097074492 and 8098930244. **#13618:** comments 8096017681 and 8098929782.
