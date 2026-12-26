# Decision Challenges: credential broker PR-3e

Feature: `feat-one-shot-11637-pr3e-broker-read-surface` (#11637, #13871, #13618 part 1, #13946 items 2, 3 and 5, draft PR #14745).
Base verified: `003294080e`, 2026-12-26.

The full rulings are in `rulings/cto-plan-ruling.md` (E1 to E17, M1 to M4), `rulings/clo-plan-ruling.md` (L1 to L14, with final legal text) and `rulings/cpo-plan-ruling.md` (P1 to P6, C1 to C10). The second round came from the plan review: `rulings/cto-plan-ruling-round2.md` (N1 to N13), `rulings/clo-plan-ruling-round2.md` (K1 to K6), `rulings/clo-plan-ruling-round3.md` (K7, K8, final text) and `rulings/cpo-plan-ruling-round2.md` (Q1 to Q8, final text table). The third came from the deepen-plan review: `rulings/cto-plan-ruling-round3.md` (O1 to O6), `rulings/clo-plan-ruling-round4.md` (K9 to K13) and `rulings/cpo-plan-ruling-round3.md` (Q9 to Q12). A later round wins over an earlier one. This table shows the final state.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| E1 forward verdict | technical | Ruled by CTO agent, 2026-12-26: add a `forward` outcome with `stripHeaders` - `passthrough` means "not ours" and is rejected, so an uncredentialed read needs its own verdict. Replaces G1. |
| E2 reads that name no repository | technical | Ruled by CTO agent, 2026-12-26: forward GET and HEAD on `api.github.com` and `github.com`; `codeload` keeps `no-repository` - they work anonymously today. |
| E3 web pages, `/archive/`, `releases/download` | technical | Ruled by CTO agent, 2026-12-26: forward without the token - a private archive keeps `gh api .../tarball/<ref>`. Replaces CTO-6's credentialed `/archive/` rule. |
| E3 against L1.4: git endpoints in another spelling | technical | Ruled by CLO agent, 2026-12-26: receive-pack never forwards (L1 condition 4) - applied over E3's wider wording, so a GET or HEAD on `info/refs`, `git-upload-pack` or `git-receive-pack` without the exact fetch query keeps its refusal, and rows 45a to 45c and 45e do not move. |
| E4 stripped headers | technical | Ruled by CTO agent, 2026-12-26: `authorization`, `proxy-authorization`, `cookie`, `x-github-otp`, `idempotency-key` - the headers by which GitHub accepts an identity, plus the replay key. |
| E5 path-scoped rules | technical | Ruled by CTO agent, 2026-12-26: `secretsPathRules` in `server/egress-chain.ts`, as the second control - the operator named them, and they bound a hook mistake. Replaces R13 and F7. |
| E6, N9 letter case | technical | Ruled by CTO agent, 2026-12-26: an `inject` forwards owner and repository in lowercase; only those two segments may differ from what was sent - a wider comparison would hide a changed path. Replaces G16. |
| E7, N8 how the token attaches | technical | Ruled by CTO agent, 2026-12-26: iron-proxy replaces the session stand-in, which the hook writes only on `inject`; the stand-in is checked once, in the handshake schema - the token then follows the hook's decision whatever the path or encoding. |
| E8, N7 `/repositories/<own id>` | technical | Ruled by CTO agent, 2026-12-26: treat as the own repository; carry 1 to 64 ids without names - every second page uses that address, and the mint already refuses foreign names. Replaces CTO-7. |
| E9, N1, O1 to O3 Git LFS downloads | technical | Ruled by CTO agent, 2026-12-26: batch rule, storage host and client together; git-lfs sits off PATH and the agent runs a small image script with the pointer's id and size - `pull` damaged work trees, and git-lfs on PATH would change flag-off sessions (both measured). Replaces CTO-6. |
| Listing Git LFS locks | technical | Ruled by CTO agent, 2026-12-26: every GET or HEAD under `/info/lfs/` on github.com is refused with the LFS reply, for own and other repositories - without a credential GitHub answers 401 and git-lfs asked again without end (1,370 requests in 120 s against a stub); the image had no git-lfs before, so no working command is lost. Replaces that part of E1 and N2, and CPO Q11 point 7. |
| The refused lock listing, and the `flag-unreadable` user effect | taste | Ruled by CPO agent, 2026-12-26: the `unclassified` read text says that lock listing can't be done from here - no other address lists LFS locks. The runbook sentence now names the missing tools with web access off and the effect on running sessions - `gate()` reads the flag again before every request. |
| `lfs-get` with a rejected token | technical | Ruled by CTO agent, 2026-12-26: test it, and limit the time if it does not end - it did not (209 requests in 20 s). Built: the smudge runs without askpass, prompt or credential helper, so it ends after 1 request, and at most 120 s as the backstop. |
| Q9 LFS size | taste | Ruled by CPO agent, 2026-12-26: ask the user above 100 MB per conversation - downloads count against the repository owner's GitHub LFS allowance. An instruction, not an enforced cap; the cap is recorded on #13946 for State C. |
| O4 body on a forwarded read | technical | Ruled by CTO agent, 2026-12-26: a GET or HEAD with a body does not forward and keeps today's refusal - no real client sends one. |
| O5 Cloudflare adapter | technical | Ruled by CTO agent, 2026-12-26: reject `forward` by name - only tests import that adapter. Amends E1. |
| O6 chain directory in flag-off sessions | technical | Ruled by CTO agent, 2026-12-26: no fix needed; two checks added to `bwrap-chain-dir` - the sandbox mounts an empty `/dev/shm`. |
| K9, Q12 a credential brought by a command | technical | Ruled by CLO agent, 2026-12-26: (the CPO concurs) accepted for State B in residual R8, stated in the notice, and the open and live texts say never to use one - flag-off sessions with web access on have the same access. |
| K10 signed links | technical | Ruled by CLO agent, 2026-12-26: R7 and the notice cover every signed link, Actions logs and artifacts included. |
| K12 review before attestation | technical | Ruled by CLO agent, 2026-12-26: the full review and its fixes finish first - a later fix would re-open the attestation. |
| N2 LFS refusal text | technical | Ruled by CTO agent, 2026-12-26: answer in the LFS JSON type - with plain text the client hides our message. |
| N13 LFS proof | technical | Ruled by CTO agent, 2026-12-26: git-lfs 3.6.1 pinned in the session rows, plus a check in the built image; the prompt sentence ships now - no user can receive it before flag-on. |
| E10 release files | technical | Ruled by CTO agent, 2026-12-26: add `release-assets.githubusercontent.com`, no credential. Replaces CTO-6's deferral. |
| E11, N4 to N6, K1, K2, K7 refused sessions | technical | Ruled by CTO agent, 2026-12-26: (the CLO concurs) a refused session with web access on and a known installation gets today's network without a token, `scope-empty` included; `web-off`, `disposed` and a chain whose session files failed stay closed - no token and no decryption are involved. Replaces CTO-8. |
| E12, N3 npm and Actions-log hosts | technical | Ruled by CTO agent, 2026-12-26: open the hosts; put no npm text anywhere - plain `npm install` already fails with the flag off, so only reach to the host is preserved. |
| E13, L2 `_method` | technical | Ruled by CTO agent, 2026-12-26: (the CLO concurs) on GET and HEAD it refuses only in a key, found by decode-then-split and split-then-decode - a value cannot override a method. |
| Cross-repository compare on the own repository | technical | Ruled by CTO agent, 2026-12-26: (the CLO concurs) forward without a credential (E1, L3.3) - the CPO's separate text for it is then unreachable and is not written. |
| E14, N10, K6, K8 telemetry | technical | Ruled by CTO agent, 2026-12-26: (permitted by the CLO) add no field; read host, status and method from iron-proxy's nested `audit` object, and log a 401 on an inject host at warn - real lines carry none of the three today, so a broken token swap had no signal. DPIA trigger r3 does not fire. |
| E15, N12 order | technical | Ruled by CTO agent, 2026-12-26: #14744, then #14436, then merge main here, then a green measurement run on the final head - only the shipped binary proves the design. |
| E16 one PR | technical | Ruled by CTO agent, 2026-12-26: one PR (#14745) in ordered commits - the operator asked for one, and the CLO re-screens one surface. |
| E17 ADR and C4 | technical | Ruled by CTO agent, 2026-12-26: amend ADR-325; add only the changed C4 edges. |
| N11 workflow triggers | technical | Ruled by CTO agent, 2026-12-26: add none - no session row imports the four files. |
| M1 WebSocket upgrade | technical | Ruled by CTO agent, 2026-12-26: refuse any upgrade request as `framing` - after one judged GET, later bytes were not judged. Not in the brief; a condition for a safe forward. |
| L1 to L14 | technical | Ruled by CLO agent, 2026-12-26: all points permitted for the dark merge and State B, on the listed conditions - no operator legal decision is needed for the merge. |
| L9 B-11 notice version | technical | Ruled by CLO agent, 2026-12-26: correct in place, keep `b11-v1` - nobody has received it. |
| K3 web access turned off mid-session | technical | Ruled by CLO agent, 2026-12-26: accepted for State B as residual R9 and stated in the notice and memo - flag-off sessions behave the same. |
| P1 plan sign-off | taste | Ruled by CPO agent, 2026-12-26: approve with C1 to C10, amended by Q1 to Q8. |
| Q1 to Q8 agent texts | taste | Ruled by CPO agent, 2026-12-26: the final text table replaces P2; no text names `curl` or npm - the hosted Bash gate denies `curl`. |
| P5 UX gate | taste | Ruled by CPO agent, 2026-12-26: no Owner-facing string changes, so no wireframe. |
| Flag on with web access off | operator (scope) | Not blocking this PR. With the broker on and Agent web access off, sandboxed GitHub reads that work today stop, `gh pr view`, `gh issue view` and `gh repo clone` included, and so does reach to the npm registry host and Actions logs. That was ruled on 2026-12-11 and is unchanged here, but it is an exception to "the GitHub reads that work today must keep working". Default taken: keep it for Jikigai's own workspaces. The CPO accepts it for State B only; it needs a decision before any customer workspace. |
| Merge of #14745 | operator (production-mutating) | The merge deploys the web app with the flag off. The brief authorizes the merge itself and nothing else in production. |
