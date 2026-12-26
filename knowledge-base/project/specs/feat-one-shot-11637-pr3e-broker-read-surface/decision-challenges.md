# Decision Challenges: credential broker PR-3e

Feature: `feat-one-shot-11637-pr3e-broker-read-surface` (#11637, #13871, #13618 part 1, #13946 items 2, 3 and 5, draft PR #14745).
Base verified: `003294080e`, 2026-12-26.

The full rulings are in `rulings/cto-plan-ruling.md` (E1 to E17, M1 to M4), `rulings/clo-plan-ruling.md` (L1 to L14, with final legal text) and `rulings/cpo-plan-ruling.md` (P1 to P6, C1 to C10). The table is the index. Where a row and a ruling file differ, the row marked "reconciled" wins.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| E1 forward verdict | technical | Ruled by CTO agent, 2026-12-26: add `{ outcome: "forward"; stripHeaders }` - `passthrough` means "not ours" and is rejected, so an uncredentialed read needs its own verdict. Replaces G1. |
| E2 reads that name no repository | technical | Ruled by CTO agent, 2026-12-26: forward GET/HEAD on `api.github.com` and `github.com`; `codeload` keeps `no-repository` - they work anonymously today. |
| E3 own-repository web pages, `/archive/`, `releases/download` | technical | Ruled by CTO agent, 2026-12-26: forward without the token - public ones work as today; a private archive keeps `gh api .../tarball/<ref>`. Replaces CTO-6's credentialed `/archive/` rule. |
| E4 stripped headers | technical | Ruled by CTO agent, 2026-12-26: `authorization`, `proxy-authorization`, `cookie`, `x-github-otp`, `idempotency-key` - the headers by which GitHub accepts an identity, plus the replay key. |
| E5 path-scoped `secrets` rules | technical | Ruled by CTO agent, 2026-12-26: `secretsPathRules` in `server/egress-chain.ts`, as the second control - the operator named them and they bound a hook mistake. Replaces R13 and F7. |
| E6 letter case | technical | Ruled by CTO agent, 2026-12-26: lowercase rules, and an `inject` forwards the target with owner and repository lowercased - one spelling on both sides. Replaces G16. |
| E7 how the token attaches | technical | Ruled by CTO agent, 2026-12-26: `secrets` changes from `inject` to `replace` keyed on the session stand-in - the token follows the hook's decision whatever the path, case or encoding. |
| E8 `/repositories/<own id>` | technical | Ruled by CTO agent, 2026-12-26: treat as the own repository and inject on GET/HEAD - page 2 of every paginated read uses it, and the mint reply already holds the id. Replaces CTO-7. |
| E9 Git LFS downloads | technical | Ruled by CTO agent, 2026-12-26: batch rule, blob host and client together - with any one missing no file arrives. Replaces CTO-6; amends G2 (`; charset=utf-8` is what the client sends). |
| E10 release assets | technical | Ruled by CTO agent, 2026-12-26: add `release-assets.githubusercontent.com`, no credential. Replaces CTO-6's deferral. |
| E11 refused sessions | technical | Ruled by CTO agent, 2026-12-26: a refused session with a live plain forwarder and an installation gets today's network without a token. Replaces CTO-8. Reconciled below. |
| E11/L7/C1 which refused stages open | technical | Reconciled, 2026-12-26: a closed list of stages, `b1-refused`, `mint-failed`, `spawn-failed`, `repository-fork-network`, `flag-unreadable`, each only with web access read as on, an installation, and no chain that was ever live in this dispatch. `scope-empty` and `web-off` stay closed (CLO L7.1). The notice for "no connected repository" therefore keeps its closed meaning (this overrides CPO P2 for that one row). |
| E12 npm and Actions-log hosts | technical | Ruled by CTO agent, 2026-12-26: CTO-9 confirmed and in this PR - npm installs work today. |
| E13/L2 `_method` | technical | Ruled by CTO agent and CLO agent, 2026-12-26: on GET/HEAD it refuses only in a key; keys are found decode-then-split and split-then-decode; all existing readings stay. |
| Cross-repository compare on the own repository | technical | Reconciled, 2026-12-26: forwarded without a credential (CTO E1, CLO L3.3). The CPO's "read variant" text of `outside-allowlist` is then unreachable and is not written. |
| E14 telemetry | technical | Ruled by CTO agent, 2026-12-26: add nothing - a new field fires DPIA trigger r3. |
| E15 order against #14436 | technical | Ruled by CTO agent, 2026-12-26: build now; merge only after the new pin is on main, this branch contains it, and the measurement workflow is green on the final head. |
| E16 one PR | technical | Ruled by CTO agent, 2026-12-26: one PR (#14745) in ordered commits - the operator asked for one and the CLO re-screens one surface. |
| E17 ADR and C4 | technical | Ruled by CTO agent, 2026-12-26: amend ADR-325; add only the new C4 edges. |
| M1 WebSocket upgrade | technical | Ruled by CTO agent, 2026-12-26: refuse any upgrade request as `framing` - after one judged GET, later bytes were not judged. Not in the brief; a condition for a safe forward. |
| L1 to L14 | technical | Ruled by CLO agent, 2026-12-26: all points permitted for the dark merge and State B, on the listed conditions. No operator legal decision is needed for the merge. |
| L9 B-11 notice version | technical | Ruled by CLO agent, 2026-12-26: correct in place, keep `b11-v1` - nobody has received it. |
| P1 plan sign-off | technical | Ruled by CPO agent, 2026-12-26: approve with conditions C1 to C10. |
| P5 UX gate | technical | Ruled by CPO agent, 2026-12-26: no Owner-facing string changes, so no wireframe. |
| Flag on with web access off | operator (scope) | Not blocking this PR. With the broker on and Agent web access off, sandboxed GitHub reads that work today stop. That was ruled on 2026-12-11 and is unchanged here, but it is an exception to "the GitHub reads that work today must keep working". Default taken: keep it for Jikigai's own workspaces. CPO accepts it for State B only; it needs a decision before any customer workspace. |
| Merge of #14745 | operator (production-mutating) | The merge deploys the web app with the flag off. The brief authorizes the merge itself and nothing else in production. |
