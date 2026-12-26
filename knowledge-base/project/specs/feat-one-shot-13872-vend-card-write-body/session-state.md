# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-26-feat-credential-broker-vend-card-write-body-plan.md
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
