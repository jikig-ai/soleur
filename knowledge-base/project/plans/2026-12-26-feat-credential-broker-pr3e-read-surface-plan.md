---
title: "feat(web): credential broker PR-3e - reads that work today keep working with the broker on"
type: feat
date: 2026-12-26
slug: feat-credential-broker-pr3e-read-surface
branch: feat-one-shot-11637-pr3e-broker-read-surface
issue: 11637
related_issues: [13871, 13618, 13946, 14436, 9842]
pr: 14745
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(web): credential broker PR-3e - reads that work today keep working with the broker on

## Overview

With the credential broker on, some GitHub reads that a Soleur conversation makes successfully today would be refused. This change closes that gap before the flag can go on, together with the copy sign-off, the CLO re-screen and two legal corrections. The flag stays off everywhere.

The broker gets a third answer. Today its hook either attaches the session's token or refuses. Now it can also **forward** a read to GitHub with every credential removed. The way the token attaches changes with it: the hook writes a random stand-in into `Authorization` only when it decides to attach, and iron-proxy swaps that stand-in for the token. Path-scoped rules are a second bound on the same decision.

Spec lacks valid `lane:` (this branch has no spec.md), so it defaulted to `cross-domain`.

**Rulings.** Every fork is ruled. The index is `knowledge-base/project/specs/feat-one-shot-11637-pr3e-broker-read-surface/decision-challenges.md`; the full text is beside it in `rulings/cto-plan-ruling.md` (E1 to E17, M1 to M4), `rulings/clo-plan-ruling.md` (L1 to L14) and `rulings/cpo-plan-ruling.md` (P1 to P6, C1 to C10). This plan cites ruling ids instead of repeating them. **The implementer reads all three files before Phase 1.** Where they differ, the "reconciled" rows of the index win.

**Dependency.** #14436 moves iron-proxy off v0.56.0 in another session. On 2026-12-26 it had no branch or PR. Building starts now; merging waits for it (Phase 9).

## Research Insights

### Premise validation

- All cited issues are open. `collision-precheck.sh` found no open PR on the same work. #14744 (session-rows hang) and #14747 (vend-card write body) are empty drafts today and may later touch `session-rows.ts` and `server/approval/`.
- The archived spec's FR5 and CTO-6 to CTO-9 were checked against main. CTO-6, CTO-7 and CTO-8 no longer fit and are replaced; CTO-9 stands.
- **One premise of #13871 is wrong.** It says every read it lists works today. Git LFS, `releases/download` and `/archive/` do not: the image has no `git-lfs`, and the hosts that serve the bytes are outside the sandbox's domain list. The operator named LFS downloads, so this PR delivers them; they are new, not preserved.
- **A second premise is wrong.** CTO-8 opened public clones only for a session with no connected repository. That session has no GitHub network today either. The sessions that lose something are the ones refused for other reasons.
- iron-proxy's path matching is byte-identical in v0.56.0 and v0.65.0, and its `replace` code is unchanged between them. Both were read in source. Neither counts as proof for the shipped binary.

### What works today (flag off) and after this PR (flag on)

| Read | Today | Broker on, main | Broker on, this PR |
|---|---|---|---|
| Clone or fetch another public repository | yes | refused | forwarded |
| API read of another public repository, `/search/repositories`, `/rate_limit` | yes | refused | forwarded |
| `/user`, `/search/code` | only with web access off | refused | GitHub answers 401 |
| `gh api --paginate`, page 2 onward (`/repositories/<id>/...`) | yes | refused | token attached |
| `_method` inside a query value | yes | refused | works |
| Own public repository's web pages | yes | refused | forwarded |
| npm registry | yes | denied by the sandbox | works |
| Actions logs | web access off only | denied by the sandbox | works |
| `/archive/`, `releases/download` of a public repository | no | refused | works |
| Git LFS download of the own repository | no | refused | works, by an explicit command |
| Public clone in a session whose chain was refused | yes | denied by the sandbox | works, except stages `web-off` and `scope-empty` |

### Findings that shaped the design

- The core reads raw request bytes; iron-proxy matches the percent-decoded path, case-sensitively. `/repos/own/rep%6F/compare/other:main` names no repository to the core and matches a path rule at the carrier. Path rules alone would have attached the token to a request the core judged uncredentialed (E7).
- An empty `paths` list means "all paths" in iron-proxy (E5).
- GitHub answers 401 to a public read that carries the stand-in, so a forward must drop `Authorization` (measured).
- After one judged GET, a WebSocket upgrade lets later bytes through unjudged on v0.56.0 (M1).
- `mintScopedInstallationToken` already returns `{ id, fullName }[]`; its one caller in `egress-chain.ts` drops the ids.
- The real client sends `application/vnd.git-lfs+json; charset=utf-8`, which G2's pre-rule would have refused.

### Properties and cuts

Properties: (P1) a read that works with the flag off works with it on; (P2) the token never reaches a request the hook did not judge `inject`; (P3) no agent text says something false; (P4) every widened refusal is listed, ruled and tested; (P5) no internal or legal text is false at first flag-on.

| Cut | Property it would buy | Why cut |
|---|---|---|
| A repository-id lookup at GitHub | P1 | The mint reply has the ids |
| A core predicate that models iron-proxy's path matching | P2 | `replace` mode makes it unnecessary; it stays the fallback if a probe row fails |
| A new file `secrets-paths.ts` | none | The renderer already holds carrier syntax |
| A forward counter or log field | none | It would fire DPIA trigger r3 |
| LFS filters in the image's git config | P1, on checkout | `filter.*` is a code-execution carrier; an explicit command delivers the file |
| A `b11-v2` notice | P5 | Nobody has received `b11-v1` |

### Learnings applied

- `knowledge-base/project/learnings/2026-11-10-the-hook-judged-a-cleaned-path-and-my-brief-stated-a-source-fact-i-had-not-read.md`: judge the bytes the carrier sends, and measure vendor behaviour.
- `knowledge-base/project/learnings/2026-12-10-a-census-over-the-server-tree-stayed-red-through-every-review-round-because-no-local-gate-selected-it.md`: run the server-tree census by hand; both new hosts are banned strings there.
- `knowledge-base/project/learnings/2026-10-19-a-fail-closed-gates-tests-asserted-the-safe-verdict-which-two-causes-produce.md`: assert the cause of a refusal, not only the refusal.
- `knowledge-base/project/learnings/2026-11-10-a-copy-sentence-that-promises-enforcement-must-be-checked-on-every-runner-and-flag-state.md`: check each text in each session population.
- `knowledge-base/project/learnings/2026-05-23-legal-disclosure-prose-must-be-grep-validated-against-actual-migration.md`: check legal sentences against code.
- `knowledge-base/project/learnings/2026-12-11-token-sweep-preflight-selected-zero-while-two-sweeps-went-red.md`: "0 selected" is no evidence.

### Conventions and skipped steps

- Stack detected: Next.js and TypeScript. Load `soleur:typescript-node` before writing server code.
- Skipped: community and functional-overlap search. This is a change to a private security component, and the search would send its description to outside registries. External research was iron-proxy's and git-lfs's source.

## Research Reconciliation: Spec vs. Codebase

| Spec claim (FR5, 2026-12-16) | Reality on main | Plan response |
|---|---|---|
| FR5.1: path-scoped `secrets` rules are the control for uncredentialed forwards | They read a different form of the path than the core | `replace` mode is the control; path rules are the second bound (E5, E7) |
| FR5.2: enable credentialed `/archive/` | Not known whether github.com accepts the App token there; private `/archive/` does not work today | Forward it; the private route stays `gh api .../tarball/<ref>` (E3) |
| FR5.2: LFS batch rule | A batch rule alone delivers no file | Batch rule, blob host and client together (E9) |
| FR5.4: npm and Actions-log hosts | Still right | As ruled, plus two file hosts (E10, E12) |
| CTO-8: open `scope-empty` | Nothing works there today | Open five other stages; `scope-empty` stays closed (E11, L7) |
| TR5: no iron-proxy literal in `server/credential-broker/` | Still enforced | Kept |
| TR6: no public legal edits | Still enforced | Kept, plus L11's list |
| Notice s.1.1 says "including private ones" (#13946) | Only s.1.4 says it; s.1.1 is wrong because it says every allowlisted repository gets the token | Both corrected with the CLO's text (L9) |

## Design

### Verdicts

`classifyRequest` keeps steps 1 to 4 of `decide()` as they are, so host binding, framing, request-target, method override, the stand-in scan and the flag and web-access gate all run before a forward. Then, in order (E1, E2, E3, E8):

1. Bad target or GraphQL: refused as today.
2. The session's own repository, by allowlisted name or by an id from the mint reply: today's rules. Two exceptions forward instead: a compare that names another repository, and a github.com GET or HEAD that no rule matches.
3. Anything else: push discovery is refused. A byte-exact GET or HEAD on `github.com`, `api.github.com` or `codeload.github.com` forwards. A repository-less request on `codeload` is refused. `git-upload-pack` POST forwards after the same content-type, encoding and gzip checks as for an own repository. Everything else keeps today's reason and subreason.

A forward needs identity encoding (upload-pack may be gzip), and its decoded bytes pass the stand-in scan. A forward writes no audit line. Any exception refuses.

### Token attachment on iron-proxy

| Verdict | What the adapter sends back |
|---|---|
| `inject` | `modified_request` always: client `Authorization` and `stripHeaders` dropped; exactly one `Authorization` set (`Basic base64("x-access-token:" + standIn)` on github.com, `token <standIn>` elsewhere); target through `repositoryCaseTarget`; body as `body()` returned it |
| `forward` | `modified_request` always: the five E4 headers dropped, no `Authorization`, same body bytes, target unchanged |
| `deny`, `pending`, anything else | REJECT |

- `renderInjectorConfig` writes one `secrets` entry with `replace: { proxy_value: <stand-in>, match_headers: ["Authorization"] }` and the rules of `secretsPathRules(repositories, repositoryIds)`. It throws on an empty path list, an empty repository list, or a stand-in that is missing or not printable ASCII.
- `guardRequestReply` rejects a non-CONNECT CONTINUE that has no `modified_request` or no header value (fault `reply-guard`).
- If stripping leaves no header value on a forward, the adapter rejects with the existing fault `header-strip-empty`.
- `repositoryIds` travels mint reply -> config render and handshake -> `InterceptSession`. The core drops an entry whose name is not on the allowlist. Ids are never logged.

The Cloudflare adapter gets the same `forward` arm (headers stripped, `redirect: "manual"`). Both adapter switches get a `satisfies never` default, so a later verdict cannot compile unhandled.

### Hosts for sandboxed commands

| Session | GitHub reach from the sandbox |
|---|---|
| Flag off | Unchanged, byte for byte |
| Live chain | The 4 inject hosts through the hook, plus `BROKER_LIVE_UNCREDENTIALED_DOMAINS` (npm, 99 log accounts, two file hosts) through the gateway, never decrypted |
| Refused, open | `ENTITLED_EGRESS_DOMAINS`, no token, no stand-in, not decrypted |
| Refused, closed | None, as today |

"Refused, open" holds only when all of these are true: a plain forwarder is live (`webEgress` set), web access was read as on, an installation is known, no chain was ever live in this dispatch, and the stage is one of `b1-refused`, `mint-failed`, `spawn-failed`, `repository-fork-network`, `flag-unreadable`. A new stage is closed until someone adds it. A live chain that is disposed because its session files failed stays closed, because its forwarder is in chain mode (C1).

### Git LFS

- **Rule (E9, L4):** `POST github.com/<own>{.git}/info/lfs/objects/batch`, `download` only, parsed as E9 states. It injects as class `read`. Upload, locks and other repositories stay refused.
- **Client:** `git-lfs` from Debian in the `runner` stage. The same build step removes any `filter.*` the package adds and fails if one remains, or if its licence file is missing (L12).
- **Use:** one explicit command, given in the live prompt. No filter is ever persisted. If the command leaves the work tree dirty, or a later commit would store file content in place of pointers, the prompt sentence and the command are not shipped (C5) and the E9 fallback, `git lfs fetch` with `git lfs smudge`, is measured instead.

### Encryption of the new paths

See `## Encryption Posture`.

## User-Brand Impact

- **If this lands broken, the user experiences:** an agent in a Soleur conversation that says a public repository, a second page of issues or an npm package cannot be reached, though it could before the broker went on; or an agent that tells them their own private repository does not exist.
- **If this leaks, the user's repository is exposed via:** the session's GitHub App token attached to a request the hook judged uncredentialed, or a pre-signed LFS link leaving the sandbox.
- **Brand-survival threshold:** single-user incident
- **Threshold decision (challengeable):** one token on one wrong request exposes one customer's private code, so this is not an aggregate risk. Carried forward from the PR-3d/PR-3e brainstorm.

Artifacts and vectors for `soleur:engineering:review:user-impact-reviewer`:

- Conversation reads of other repositories: token attached on forward (Guard 1); false "can't be reached" texts (Phase 7).
- Paginated own-repository reads: another repository's id treated as own (E8 tests).
- The workspace repository after an LFS download: file content committed in place of pointers (C5).
- Refused sessions: GitHub reach opened for a stage that must stay closed (Phase 6 matrix).

CPO sign-off: given with conditions C1 to C10 on 2026-12-26. `soleur:engineering:review:user-impact-reviewer` runs at review.

## Implementation Phases

Tests come first in every phase (`cq-write-failing-tests-before`). One commit series, in this order (E16).

### Phase 0: preconditions

- Merge `origin/main`. Re-check #14436, #14744 and #14747 for file overlap.
- Read the three ruling files and ADR-325's amendments of 2026-12-11, 2026-12-15 and 2026-12-24.
- Record the green state of the suites this plan edits. Run no full battery.

### Phase 1: close the upgrade gap (M1)

- `framingFault` in `intercept.ts` refuses an `Upgrade` header, or `upgrade` as a `Connection` token, as `invalid-action`/`framing`.
- Core and conformance rows; a probe row with a pipelined second request and zero upstream calls.

### Phase 2: token by stand-in, bounded by path (E5, E6, E7)

- `egress-chain.ts`: `secretsPathRules`, the single `replace` entry, `credentialStandIn` and `repositoryIds` in `InjectorConfigInput`, the render-time throws; keep `minted.repositories`.
- `egress-policy.ts`: `repositoryCaseTarget(host, requestTarget)`, exported through `intercept.ts`.
- `handler.ts`, `hook-service.ts`, `main.ts`: the table above. The stand-in reaches the handler from hook state, never from a request.
- `intercept-contract.ts`: obligation text for the case exception.
- `harness-iron-proxy.ts` models `replace` mode, matching on the decoded path, and keep-original on an empty header map (M4). Without this, green conformance rows prove nothing.

### Phase 3: forward (E1 to E4) and own id (E8)

- `Classification` and `BrokerVerdict` gain `forward`. `FORWARD_HOSTS` and `FORWARD_STRIPPED_HEADERS` are constants in the core. Both adapters get the arm.
- `matchPolicy` returns `repository-id` for `/repositories/<id>`. `InterceptSession.repositoryIds`, the handshake schema and `createInterceptor`'s filter follow.
- `cases.ts` rows; `verdict-freeze.test.ts` gains an exact `PR3E_CHANGES` map (Guard 3). The frozen table is not edited.
- `infra/cf-sandbox-trial` is not touched; it answers `invalid_verdict` for an unknown outcome.

### Phase 4: `_method` in a value (E13, L2)

- `isMethodOverrideQuery(query, method)`. For GET and HEAD, `_method` refuses when it is in a key under decode-then-split, or under split on raw `&`, `;` and first `=` then decode, in each existing reading. Every other method keeps the whole-text rule byte for byte. `decodePercentRunsLegacy` is not edited.
- The differential test changes to: every query the `e3e5bfe310` copy refuses is still refused unless `_method` is only in values under every reading.

### Phase 5: LFS, release files, npm and logs (E9, E10, E12)

- `lfs-batch` route and body parser in the core.
- `BROKER_LIVE_BLOB_DOMAINS` and `BROKER_LIVE_UNCREDENTIALED_DOMAINS` in `agent-runner-sandbox-config.ts`. The comment above `ENTITLED_EGRESS_DOMAINS` gets the security review it asks for, by reference to E9, E10 and L6. The `SandboxNetworkAccess` arm stays at four hosts.
- `infra/cron-egress-firewall.test.sh`: its single permit becomes a table of (file, literal) pairs (Guard 4). No server comment may spell either host.
- `Dockerfile`: `git-lfs` and the two build checks. `test/dockerfile-git-version-floor.test.ts` stays green: the agent git config is still identity only.

### Phase 6: refused sessions (E11, L7, C1, C4)

- `cc-dispatcher.ts` computes `uncredentialedGithubReads` from the conditions above and passes it through `agent-runner-query-options.ts` to `buildAgentSandboxConfig`, which throws when it is combined with broker-live hosts or a token, or when web access is absent.
- `NO_PROXY` stays today's. No token, askpass, stand-in or CA enters the session. `reportEgressChainRefused` is unchanged, and so is the refusal order in `resolveBrokerPosture`.
- One test row per stage, with the exact domain list and no credential in the environment. A new stage added to `CHAIN_REFUSED_STAGES` must red until it is classified.

### Phase 7: agent texts and copywriter sign-off (P2 to P4, C1, C2, C3, C6 to C9; #13618 part 1)

- Rewrite the texts to the meanings in CPO P2, apart from the reconciled rows of the index. `GH_UNAVAILABLE` and `GH_NO_NETWORK` are not edited; refused-open sessions get a new constant, placed as the last GitHub section.
- The notice hook takes a `publicReads` input, so an open and a closed session get different text.
- A sentence that says something works ships only with a passing in-sandbox row. The private release asset gets no sentence.
- The copy deck gains an "Agent prompt" surface with `BROKER_LIVE_PROMPT_ADDENDUM` and the new section, and the missing rows of CPO P4. Replaced rows are marked `Superseded`.
- `soleur:marketing:copywriter` signs every non-superseded row, dated. Code equals deck byte for byte. A changed Owner-facing string is a copy-only edit.

### Phase 8: legal text and records (L9 to L11, E17)

- B-11 notice, memo section 15 markers, memo section 17, memo frontmatter key and the compliance-posture comment: the CLO's wording from `rulings/clo-plan-ruling.md`, dated the day it lands. Compare every sentence with the final code; a difference goes back to the CLO, not into a silent edit.
- ADR-325 amendment and C4 edges (see `## Architecture Decision (ADR/C4)`).
- Update `credential-broker-alerts.md` where it describes refused reads.

### Phase 9: prove on the new iron-proxy, attest, merge

1. #14436's pin is on main and merged into this branch.
2. `premise-probe.mjs`: one row per path pattern and per Guard 1 case, the empty-`paths` behaviour, and the upgrade case. `session-rows.ts` and `sdk-sandbox-driver.mts`: public clone, own clone, mixed case, page 2, LFS (real client, stub storage), release download, npm, own web page, foreign API read, and a public clone in a refused-open session. These may be written and run on the old pin earlier. Only the run on the new pin counts.
3. `egress-chain-measure.yml` is green on the final head. The workflow gains path triggers for `server/github-app.ts`, `server/cc-dispatcher.ts` and `server/egress-chain-notice-hook.ts`, which it lacks today.
4. The CLO runs the full re-screen on that head and commits `knowledge-base/legal/audits/<YYYY-MM>-counsel-review-11637-pr3e.md` with its three `later_review` pointers (L13). It answers pr3b1 trigger 2, pr3b2 trigger 1 and pr3c trigger 1.
5. Ready, review, merge. The PR body uses `Ref` for #11637, #13946 and #13618, and `Closes #13871`.

If a Guard 1 probe row fails on the new binary, keep `inject` mode and add the adapter check named in E7's flip condition. That is a CTO fallback already ruled, not a new decision; the CLO re-reads L5.

## Guard Contract

### Guard 1 - no token without an `inject` verdict

**Property.** The session token reaches an upstream request only when the hook's verdict for that request was `inject`.

**Assembly.** Three chokepoints, all needed: the adapter arm that writes the stand-in (`handleTransformRequest`, one per adapter); the reply guard every hook answer passes (`guardRequestReply`); and the rendered `secrets` block, the only place that names the token file. The property covers every method, host, path spelling and header spelling, not a list of known paths.

**Mutation matrix.**

| # | Mutation | Must go red |
|---|---|---|
| 1 | The `forward` arm keeps the client's `Authorization` | probe row: a forward carrying the stand-in |
| 2 | The `secrets` entry goes back to `inject` mode | probe row: `/repos/own/rep%6F/compare/other:main` |
| 3 | A second `secrets` entry is added with a different `proxy_value` or no `replace` | render test: exactly one entry, `replace` only |
| 4 | `guardRequestReply` passes a CONTINUE with no `modified_request` | hook-service test |
| 5 | The adapter reads the stand-in from the request in place of hook state | handler test with a forged stand-in |
| 6 | The path rules are removed | the token still does not leave on a forward (L5.3), and the render test reds |
| 7 | The probe's row list is emptied | the suite reds on its row-id floor and set |

**Harness rows.** Making `harness-iron-proxy.ts` ignore `replace` must red its own self-test. Must pass: an inject whose client sent no `Authorization`, in both formats.

**Anchor.** The shipped binary, pinned by digest outside this diff, decides. The harness is a model.

### Guard 2 - path rules cover exactly the credentialed routes

**Property.** Every route the core can inject matches a rendered path rule, and every rendered rule names the session's own repository or id.

**Assembly.** One pure function, `secretsPathRules`, feeds the renderer. Routes are derived from `READ_RULES`, `RECEIVE_PACK_RULES`, the LFS rule and `VEND_REST_ENDPOINTS`, not from a list in the test.

**Mutation matrix.**

| # | Mutation | Must go red |
|---|---|---|
| 1 | Add a read rule on github.com with no path rule | drift test |
| 2 | Add a rule for `/*` or a second owner | ownership check |
| 3 | Render an empty `paths` list | throw test, and the probe row for empty paths |
| 4 | Two repositories, rules built for the first only | two-repository case |
| 5 | The derived route set is empty | the test's own floor |

**Harness rows.** The Go `MatchPath` model must red when it matches the raw path. Must pass: a mixed-case own path after `repositoryCaseTarget`.

### Guard 3 - every changed verdict is listed

**Property.** No conformance verdict differs from commit `87db69acd1` unless its row id is listed with its old and new verdict.

**Assembly.** `verdict-freeze.test.ts` compares every frozen row with `cases.ts`. `PR3E_CHANGES` and `SUBREASON_SPLITS` are the only allowances. `10e` moves from the second to the first.

**Mutation matrix.**

| # | Mutation | Must go red |
|---|---|---|
| 1 | Change an unlisted row to `forward` | drift |
| 2 | List a row whose verdict did not change | unused-allowance check |
| 3 | List the right row with a different new verdict | tuple equality |
| 4 | A row has two observations and only the first is listed | per-observation compare |
| 5 | Drop a frozen row | missing-row check |

**Harness rows.** The control test must red on `inject` for `11g`. Must pass: the listed rows as built.

**Anchor.** `verdicts-87db69acd1.ts` has no diff against the merge base. The CLO reads the map row by row in the attestation (L13).

### Guard 4 - the hosts sandboxed commands can reach

**Property.** Each session population reaches exactly its declared host set, and no uncredentialed host is an inject host.

**Assembly.** `buildAgentSandboxConfig` is the chokepoint for `allowedDomains`; `sandbox-network-access.ts` is the second consumer and keeps four hosts; the server-tree census in `cron-egress-firewall.test.sh` covers every file under `server/`.

**Mutation matrix.**

| # | Mutation | Must go red |
|---|---|---|
| 1 | Add a third file host or a wildcard | exact-set tests in both suites |
| 2 | Use a permitted literal a second time in the permitted file | census, first occurrence only |
| 3 | Name either host in another server file, a comment included | census |
| 4 | Put a file host into `GITHUB_INJECT_HOSTS` | disjointness test, four-host lock |
| 5 | Open `scope-empty`, `web-off`, or a stage with web access off | Phase 6 matrix |
| 6 | The census scans zero files | its read floor |

**Harness rows.** A synthetic tree with one offending comment must red. Must pass: the real tree, and a refused-open session with exactly today's list.

### Guard 5 - `_method` refuses in every key

**Property.** On GET and HEAD, a query with `_method` in any parameter name, under any existing reading, is refused; on every other method the old rule holds unchanged.

**Assembly.** `isMethodOverrideQuery` is the one reader; `structuralRefusal` is its one caller and runs before both inject and forward.

**Mutation matrix.**

| # | Mutation | Must go red |
|---|---|---|
| 1 | Drop the invisible-character reading | `_meth%EF%BB%BFod=x`, `_meth%E2%80%8Bod=x` |
| 2 | Decode then split only | `a%3D_method=DELETE` |
| 3 | Split then decode only | `q=1%26_method=DELETE` |
| 4 | Check the first parameter only | `a=1&_method=x` |
| 5 | Apply the narrowed rule to POST | the write rows, including `_method` in a value |

**Harness rows.** The differential corpus must red when its generator yields no refused query. Must pass: `q=payment_method`, `ref=fix/request_method`, `path=app/models/payment_method.rb`.

## Files to Edit

Paths are under `apps/web-platform/` unless they start at the repository root.

- `server/credential-broker/classify.ts`, `egress-policy.ts`, `intercept.ts`, `intercept-contract.ts`: verdict, routes, `_method`, upgrade, LFS, case target [asks 1, 2, 3, 5]
- `server/credential-broker/vend-agent-text.ts`: texts [asks 6, 7]
- `server/egress-adapters/iron-proxy/handler.ts`, `hook-service.ts`, `main.ts`: adapter [ask 1]
- `server/egress-adapters/cloudflare/handler.ts`, `types.ts`: the same verdict [inferred: a shared contract with an unhandled verdict refuses at runtime]
- `server/egress-chain.ts`, `server/egress-chain/protocol.ts`: renderer, ids [asks 1, 2]
- `server/agent-runner-sandbox-config.ts`, `server/agent-runner-query-options.ts`, `server/cc-dispatcher.ts`: hosts, refused sessions [asks 1, 2]
- `server/egress-chain-notice-hook.ts`: open and closed notices [asks 6, 7]
- `Dockerfile`: `git-lfs` [ask 2]
- `infra/cron-egress-firewall.test.sh`: permit table [inferred: the census forbids the two hosts]
- `.github/workflows/egress-chain-measure.yml` (repository root): triggers [ask 10]
- Tests, `test/credential-broker/`: `classify`, `egress-policy`, `intercept`, `intercept-contract`, `vend-agent-text`, `inject-hosts-consistency`, `inject-host-census`, `b1-seam`, `a1-env-parity` (each `.test.ts`); `conformance/{cases,world,harness-core,harness-iron-proxy,harness-cloudflare,row-ids.test,verdict-freeze.test,run.test}.ts`
- Tests, `test/`: `egress-chain.test.ts`, `agent-runner-sandbox-config-broker.test.ts`, `sandbox-network-access.test.ts`, `cc-dispatcher-real-factory.test.ts`, `egress-chain-notice-hook.test.ts`, `egress-adapters/iron-proxy/{handler,hook-service}.test.ts`, `egress-adapters/cloudflare/handler.test.ts`, `infra/egress-chain/{premise-probe.mjs,session-rows.ts,sdk-sandbox-driver.mts,measure.test.sh}`
- `knowledge-base/product/design/approvals/credential-vend-copy-deck.md` [ask 6]
- `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md` [ask 8]
- `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md` [asks 7, 9]
- `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b1.md`, `-pr3b2.md`, `-pr3c.md`: `later_review` only [ask 7]
- `knowledge-base/legal/compliance-posture.md`: one comment and the date [ask 7]
- `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`; `knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `model.likec4.json` [inferred: an architectural change is recorded in the PR that makes it]
- `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md` [inferred: it describes the refused reads]

**Must not change (L11, TR6):** `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, `legal-doc-shas.ts`, `TC_VERSION`, `web-egress-disclosure.ts`, DPA Schedule 4 item 18, `article-30-register.md`, the PA-43 LIA, `b1-notice-version.ts`, migrations 202 and 203, memo sections 1 to 14 and 16, `inject-hosts.ts`, `verdicts-87db69acd1.ts`, `infra/cf-sandbox-trial/**`, and every iron-proxy pin file (they belong to #14436).

## Files to Create

- `knowledge-base/legal/audits/<sign-off YYYY-MM>-counsel-review-11637-pr3e.md` [ask 7]
- `apps/web-platform/test/dockerfile-git-lfs.test.ts`: the build step removes and checks `filter.*`, and checks the licence file [ask 2]

No new server module is needed, so the closure list (28) and the iron-proxy file allowlist (8) stay as they are.

## Open Code-Review Overlap

2 open scope-outs name `cc-dispatcher.ts`: #3243 (split the file) and #3242 (raw tool name on a WebSocket event). **Acknowledge** both: they are different concerns, and this PR adds one derived boolean there. Matches on the bare name `handler.ts` are other files. No other planned file is named.

## Scope Check

### Ask Mapping

| # | Ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "forward reads outside the allowlist without a credential, with path-scoped rules" [brief] | Phases 2, 3; Guards 1, 2 | mapped |
| 2 | "Git LFS downloads and the conversation's own-repo reads" [brief] | Phases 3, 5 | mapped |
| 3 | "reads refused only because a query value contains _method" [brief] | Phase 4; Guard 5 | mapped |
| 4 | "with the credential broker on, the GitHub reads that work today must keep working" [brief] | Phases 3 to 6 | mapped, with one stated exception: web access off (operator row in the index) |
| 5 | "Covers #13871, part 1 of #13618, and items 2, 3 and 5 of #13946" [brief] | Phases 3, 5, 6, 7 | mapped |
| 6 | "copywriter sign-off" [brief] | Phase 7 | mapped |
| 7 | "the full CLO re-screen" [brief] | Phases 8, 9 | mapped |
| 8 | "the B-11 internal notice (s.1.1, s.1.4)" [brief] | Phase 8 | mapped |
| 9 | "DPIA memo section 15 item 10 (fork-network condition)" [brief] | Phase 8 | mapped |
| 10 | "Prove the path rules on the new version, and do not merge before that update is on main" [brief] | Phase 9 | mapped |
| 11 | "The broker flag stays off everywhere" [brief] | AC 18 | mapped |
| 12 | "Use Ref, not Closes, for #11637, #13946 and #13618" [brief] | Phase 9 step 5 | mapped |
| 13 | "decide whether those hosts join the brokerLive allow set" [issue #13946 comment] | Phase 5 | mapped |

### Plan-Item Provenance

Each file entry above cites its ask or says why it is inferred. Mechanisms no ask names: Phase 1 (the upgrade refusal) is `inferred`, because without it a forwarded GET opens a connection the hook no longer judges. The `replace` mode is `inferred`, because path rules alone fail on a percent-encoded path.

### Split Assessment

- Subsystems touched: 5: `apps/web-platform/server`, `apps/web-platform/infra` with the Dockerfile, `apps/web-platform/test`, `knowledge-base/legal`, `knowledge-base/engineering`
- Planned files: about 60 | Estimated changed lines: above 800
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR, against the thresholds. The operator asked for one PR, and the CLO re-screens one surface (E16). If #14436 stalls, Phases 1 and 4 can ship alone.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-325 with a dated section; no new ADR, so no ordinal is claimed. It records: the `forward` verdict; stand-in replacement as the primary control and path rules as the second; the owner and repository lowercasing on `inject`; the two file hosts; the reach of refused sessions; the refusal of upgrades. Its alternatives table gains: path rules as the only control (decoded against raw path), a core predicate that models the carrier, two spellings per path, and a mint-time id lookup. The 2026-12-11 amendment's item 6 ("sandbox GitHub egress closed") gets a dated marker.

### C4 views

All three model files were checked for this feature's actors, systems and edges. GitHub, the npm registry, the egress gateway, the forwarder, the injector and the hook are modelled. The two file hosts are GitHub's and are reached through the gateway. Edits:

- `model.c4`: `egressInjector` description (it says "by host and method only"); the `egressInjector -> egressForwarder` edge ("each credentialed request" becomes credentialed and uncredentialed); the gateway edge that names GitHub's file hosts.
- `views.c4`: the `egressChainFlagOn` steps "Verdict: CONTINUE (inject) or REJECT" and "Token attached by host and method".
- Regenerate `model.likec4.json` and run the C4 tests. No new element, so no `include` line.
- The version text "iron-proxy v0.56.0" in `model.c4` belongs to #14436.

### Sequencing

The amendment describes the state at merge and says production holds it only from the first flag-on. ADR-325's status stays `adopting`.

## Infrastructure (IaC)

No Terraform, host, secret, vendor or DNS change. The one infrastructure edit is a package in the application image, built and deployed by the existing release workflow. `cron-egress-allowlist.txt` does not change, because sandboxed traffic to the two hosts leaves through the gateway. #14436 owns the iron-proxy image.

## Observability

```yaml
liveness_signal:
  what: "Egress chain measure workflow: session and probe rows on the reviewed head; in production the chain's existing alive and end markers once the flag is on"
  cadence: "every pull request that touches the chain's files; per session in production"
  alert_target: "pull request check; Sentry issue alerts egress-chain-refused and credential-vend-refused"
  configured_in: ".github/workflows/egress-chain-measure.yml; apps/web-platform/infra/sentry/issue-alerts.tf"
error_reporting:
  destination: "Sentry web-platform project (SENTRY_DSN), feature egress-chain"
  fail_loud: "op hook-fault with reply-guard, header-strip-empty or handler-catch; op chain-refused with its stage tag; the agent receives a refusal text"
failure_modes:
  - mode: "the hook answers CONTINUE without a modified request"
    detection: "in-surface: guardRequestReply in the hook refuses it and sends the fault reply-guard over the channel"
    alert_route: "Sentry, feature egress-chain"
  - mode: "a path rule misses an injected route, so GitHub receives the stand-in"
    detection: "in-surface: GitHub answers 401 on an own-repository read; the scrubbed child line carries host, method and status 401"
    alert_route: "Better Stack log query in credential-broker-alerts.md; the drift test reds before merge"
  - mode: "a refused session has the wrong network reach"
    detection: "in-surface: chain-refused carries the stage, the notice hook states open or closed inside the session, and the in-sandbox session row clones a public repository"
    alert_route: "Sentry chain-refused for paging stages; the workflow check before merge"
  - mode: "forwarded reads hit GitHub's shared anonymous limit"
    detection: "in-surface: the scrubbed child line shows status 403 or 429 on api.github.com, and the agent text names the limit"
    alert_route: "Better Stack log query in credential-broker-alerts.md; recorded on #13946 before flag-on"
logs:
  where: "container stdout to Better Stack through the existing log shipper; no new field (DPIA trigger r3)"
  retention: "90 days"
discoverability_test:
  command: "curl -s -o /dev/null -w '%{http_code}' https://app.soleur.ai/health"
  expected_output: "200"
```

The command shows that the deployed app serves. The broker itself is dark, so production has no broker signal to read until the flag is on; the workflow run is the evidence until then. No soak or timed close criterion exists.

## Encryption Posture

```yaml
at_rest: []
in_transit:
  - connection: "sandboxed command -> github-cloud.githubusercontent.com, release-assets.githubusercontent.com, registry.npmjs.org, Actions-log hosts"
    enforced_at: "apps/web-platform/server/agent-runner-sandbox-config.ts (BROKER_LIVE_UNCREDENTIALED_DOMAINS), through server/egress-forwarder.ts and the gateway"
    tls: "HTTPS from the client to the host, end to end; the gateway sees the CONNECT host only"
    cert_verification: "on"
    does_not_defend: "content an agent puts into an upload address made elsewhere (memo residual R8); a signed LFS link passed on (R7)"
    disclosed_as: "knowledge-base/legal/notices/credential-broker-b11-internal-notice.md section 1.1"
  - connection: "injector -> github.com, api.github.com, codeload.github.com, uncredentialed forward"
    enforced_at: "apps/web-platform/server/egress-chain.ts (renderInjectorConfig)"
    tls: "a new TLS 1.2 or later connection made by iron-proxy after decrypting the client's"
    cert_verification: "on"
    does_not_defend: "Soleur's injector reads the request in memory; GitHub receives any search terms in the address"
    disclosed_as: "knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md section 17"
```

## Test Scenarios

Given a live chain for the repository `acme/widgets`:

1. When the agent clones a public repository that is not on the allowlist, then the clone succeeds and upstream sees no `Authorization`.
2. When it requests page 2 through `/repositories/<own id>/issues?page=2`, then the token is attached. With another id, or with `0<own id>`, it is not.
3. When it reads `/repos/Acme/WIDGETS/issues`, then upstream sees the lowercase path with the token.
4. When it reads `/repos/acme/widge%74s/compare/other:main`, then upstream sees no token.
5. When it sends a forward whose own `Authorization` holds the stand-in or a personal token, then neither leaves.
6. When it searches `q=payment_method`, then the request is sent; `q=1%26_method=DELETE` is refused.
7. When it runs the LFS command, then the file arrives, `git status --porcelain` is empty, and `git add -A` with a commit keeps pointers.
8. When it sends an LFS batch with `upload`, a repeated `operation` key or an escaped key, then it is refused.
9. When it writes to or pushes to another repository, then it is refused as today.
10. When a request asks for a WebSocket upgrade, then it is refused and no later byte reaches GitHub.

Given a refused session with web access on, for each stage: public clone works for the five open stages and fails for `scope-empty`; no GitHub credential is in the environment; the prompt's last GitHub section matches. Given web access off, everything stays closed. Given the flag off, prompt, environment and domains are byte-identical to main.

CI runs the full battery. During work, run the edited suites plus, by hand, `infra/cron-egress-firewall.test.sh`, `test/egress-adapters/iron-proxy/hook-closure.test.ts`, `test/infra/iron-proxy-image-pin.test.ts`, `test/legal-doc-consistency.test.ts` and `scripts/lint-legal-registers.sh`. Neither the path-based selection nor a name search picks these up. The pre-ready checks, the ratchet lane and its selected workflow-consumer suites still run.

## Risks

| Risk | Mitigation |
|---|---|
| `replace` mode behaves differently in the shipped binary | Probe rows on the new pin before merge; ruled fallback in E7 |
| #14436 changes `egress-chain.ts`, the probe or the workflow | Merge main in Phase 0 and again in Phase 9; do not edit pin files |
| #14436 stalls | Phases 1 and 4 can ship alone (E16) |
| The LFS command damages a work tree | C5 row; the sentence is withheld if it fails |
| A green harness that models the old behaviour | M4 comes in Phase 2, before any forward row |
| The CLO attestation goes stale | It is the last commit; L13 lists what re-opens it |

## Non-Goals

- Turning the flag on, any Flagsmith or Doppler write, PA-43 rows, notice delivery.
- LFS uploads, locks and LFS files of other repositories; a credentialed `/archive/`; private release assets.
- Cards-per-task (#13618 part 2) and every other open item of #13946.
- GitHub access with web access off (operator row in the index).

**To record on #13946 when the PR ships, not before:** the anonymous rate limit and the one-hour end of public reads (P6); the `web-egress-disclosure.ts` text that becomes false at flag-on (P5); the CPO's suspended acceptance of `flag-unreadable` for web-off workspaces (P1); the LFS link measurement with a Jikigai test repository (L4.4); the "No broker built" row of `public-security-claim-ledger.md` (L11); gate B-9 re-run on the new mechanism (L5.6).

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO, 2026-12-26: E1 to E17 and M1 to M4. The main change to the brief is that path rules are the second control, not the first.

### Legal

**Status:** reviewed
**Assessment:** CLO, 2026-12-26: L1 to L14. Every design point is permitted for the dark merge and State B. No re-open trigger of the memo fires; three earlier attestations re-open and are answered in this PR's attestation. The GDPR gate's questions (lawful basis, Article 30, special categories, new recipients) are answered there: no new store, field, sub-processor or data subject.

### Product/UX Gate

**Tier:** none
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

CPO, 2026-12-26: approved with C1 to C10; no Owner-facing string changes. The copywriter's pass over the deck is a deliverable of Phase 7.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or without a threshold fails `deepen-plan` Phase 4.6. This one is filled.
- Neither file host may be spelled in any file under `server/` except once each in `agent-runner-sandbox-config.ts`. Comments count.
- An unknown verdict compiled in both adapters until now and was refused at runtime. Add the `satisfies never` default before the new outcome.
- An empty `paths` list opens every path. Throw; never render it.
- The B-11 version test compares only the token, so a changed notice body passes silently. Check the body by reading it.
- `sdk-redirect-and-npm` and `sdk-prompt-addendum-matrix` expect today's refusals and must flip with their reasons.

## Acceptance Criteria

### Pre-merge (PR)

1. [ ] Conformance rows show `forward` for off-allowlist and repository-less GET and HEAD on the three hosts and for upload-pack POST (identity and gzip), in all three harnesses. Writes, pushes, GraphQL and off-allowlist LFS keep today's reason and subreason.
2. [ ] On the new iron-proxy binary, probe rows show no token upstream for every Guard 1 forward case and the token present for both `inject` formats.
3. [ ] Every guard row above was seen red once, and the red output is recorded in the PR.
4. [ ] `git diff origin/main --exit-code -- apps/web-platform/test/credential-broker/conformance/verdicts-87db69acd1.ts apps/web-platform/server/credential-broker/inject-hosts.ts` exits 0.
5. [ ] `gh api --paginate` over an own-repository list returns every page in a session row; foreign, leading-zero and non-GET id requests do not get the token.
6. [ ] The `_method` lists of L2.3 and L2.4 pass, and the differential test holds with its one stated exception.
7. [ ] An LFS file downloads through the chain with the real client; `git status --porcelain` is then empty, and a commit keeps the pointer. No signed URL appears in any log.
8. [ ] The built `runner` image has `git-lfs`, its licence file, and no `filter.*` in system or global git config.
9. [ ] A release download, `npm install` and an Actions log read each complete in a live session row.
10. [ ] One factory test per refusal stage shows its exact domains and no credential. A new stage reds until classified.
11. [ ] At flag 0, prompt text, environment and `allowedDomains` equal main's, byte for byte.
12. [ ] No text says a read works without a passing in-sandbox row. No text says GitHub cannot be read where it can. Code equals deck for every row, and every non-superseded row has a dated copywriter sign-off.
13. [ ] The B-11 notice still says `notice_version: "b11-v1"` and carries the CLO's s.1.1, s.1.2 and s.1.4 text; the memo has the three markers and section 17; item 10's marker states the fork-network condition.
14. [ ] `git diff --name-only origin/main` lists no file from the "Must not change" list.
15. [ ] ADR-325's amendment and the C4 edits are in the PR, and the C4 tests pass.
16. [ ] #14436's pin is in this branch's history from main, and this exits 0: `! grep -qE 'mirror_tag \| .v0\.56\.0' apps/web-platform/infra/iron-proxy-image.provenance.md`
17. [ ] `egress-chain-measure.yml` concluded `success` on the reviewed head, and the PR body cites the run.
18. [ ] The CLO attestation is signed on the final head, with its three `later_review` pointers. It re-reads that the flag is off in Flagsmith and Doppler (dev and prd) and that the PA-43 tables are empty.
19. [ ] The PR body uses `Ref` for #11637, #13946 and #13618 and names the web-access-off exception.

### Post-merge

20. [ ] `soleur:postmerge` confirms the deploy and that `FLAG_CREDENTIAL_BROKER` still reads 0 in dev and prd. No other production write is made.
21. [ ] The six lines under Non-Goals are recorded on #13946, and part 1 of #13618 is ticked with a link to the deck.
