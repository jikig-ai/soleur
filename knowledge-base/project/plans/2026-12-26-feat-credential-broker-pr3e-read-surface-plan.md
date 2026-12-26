---
title: "feat(web): credential broker PR-3e - reads that work today keep working with the broker on"
type: feat
date: 2026-12-26
slug: feat-credential-broker-pr3e-read-surface
branch: feat-one-shot-11637-pr3e-broker-read-surface
issue: 11637
related_issues: [13871, 13618, 13946, 14436, 14571, 9842]
pr: 14745
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(web): credential broker PR-3e - reads that work today keep working with the broker on

## Overview

With the credential broker on, some GitHub reads that a Soleur conversation makes successfully today would be refused. This change closes that gap before the flag can go on, together with the copy sign-off, the CLO re-screen and two legal corrections. The flag stays off everywhere.

The broker gets a third answer. Today its hook either attaches the session's token or refuses. Now it can also **forward** a read to GitHub with every credential removed. The way the token attaches changes with it: the hook writes a random stand-in into `Authorization` only when it decides to attach, and iron-proxy swaps that stand-in for the token. Path-scoped rules are a second bound on the same decision.

**Rulings.** Every fork is ruled. The index is `knowledge-base/project/specs/feat-one-shot-11637-pr3e-broker-read-surface/decision-challenges.md`. The full text is beside it in `rulings/`: `cto-plan-ruling.md` (E1 to E17, M1 to M4) and `cto-plan-ruling-round2.md` (N1 to N13); `clo-plan-ruling.md` (L1 to L14), `clo-plan-ruling-round2.md` (K1 to K6) and `clo-plan-ruling-round3.md` (K7, K8); `cpo-plan-ruling.md` (P1 to P6, C1 to C10) and `cpo-plan-ruling-round2.md` (Q1 to Q8). A later round wins over an earlier one. This plan cites ruling ids and does not repeat them. **The implementer reads all seven files before Phase 1.**

**Dependencies.** Both are in another session. Building starts now; merging waits for both (Phase 9).

1. **#14744** (issue #14571) repairs the `session-rows` job of `egress-chain-measure.yml`. The workflow's last green run is of 2026-12-17: since #14324 the harness stub no longer matches the mint's signature, so no chain starts. This PR's live rows need the fix, and this PR does not edit the stub.
2. **#14436** moves iron-proxy off v0.56.0. On 2026-12-26 it had no branch or PR.

## Research Insights

### Premise validation

- All cited issues are open. `collision-precheck.sh` found no open PR on the same work. #14744 edits `session-rows.ts`, `measure.test.sh` and the measurement workflow, which this PR also edits. #14747 (vend-card write body) may touch `server/approval/`, which this PR avoids.
- The archived spec's FR5 and CTO-6 to CTO-9 were checked against main. CTO-6, CTO-7 and CTO-8 no longer fit and are replaced. CTO-9's host list stands, but its reason ("npm installs work today") does not.
- **One premise of #13871 is wrong.** It says every read it lists works today. Git LFS, `releases/download` and `/archive/` do not: the image has no `git-lfs`, and the hosts that serve the bytes are outside the sandbox's domain list. The operator named LFS downloads, so this PR delivers them; they are new, not preserved.
- **A second premise is wrong.** CTO-8 opened public clones only for a session with no connected repository. A session with no installation has no GitHub network today either. The sessions that lose something are all the others that are refused with web access on.
- **Plain `npm install` already fails in the sandbox with the flag off:** npm's cache directory is read-only there. Only reach to the registry host exists to be preserved (N3).
- **The scrubbed child line carries no host, status or method for a real request**, though the notice, the memo and the runbook say it does. iron-proxy nests them in an `audit` object and the scrubber reads only the top level. Its unit tests use an invented flat line (N10).
- iron-proxy's path matching is byte-identical in v0.56.0 and v0.65.0, and its `replace` code is unchanged between them. Both were read in source. Neither counts as proof for the shipped binary.

### What works today (flag off) and after this PR (flag on)

Hosted Bash denies `curl` and `wget` in every session, and `gh` sends nothing without a token. With web access on, `GH_TOKEN` is withheld from the sandbox. So "today" depends on the Agent web access setting.

| Read, by a sandboxed command | Today, web access on | Today, web access off | Broker on, main | Broker on, this PR (web access on) |
|---|---|---|---|---|
| Clone or fetch another public repository | yes | yes | refused | forwarded |
| `gh api` on another public repository, `/search/repositories`, `/rate_limit` | no (`gh` has no token) | yes | refused | forwarded |
| `/user`, `/search/code` | no | yes | refused | GitHub answers 401 |
| `gh api --paginate`, page 2 onward (`/repositories/<id>/...`) | no | yes | refused | token attached |
| `_method` inside a query value | no | yes | refused | works |
| Own public repository's web pages | yes | yes | refused | forwarded |
| npm registry host | reachable | no | denied by the sandbox | reachable |
| Actions logs | download host only | no | denied by the sandbox | works |
| `gh pr view`, `gh issue view`, `gh repo clone` (GraphQL) | no | yes | refused | refused (Q7) |
| `/archive/`, `releases/download` of a public repository | no | no | refused | works |
| Git LFS download of the own repository | no | no | refused | works, by an explicit command |
| Public clone in a session whose chain was refused | yes | yes | denied by the sandbox | works, if an installation is known |

With web access off and the broker on, no sandboxed command reaches GitHub. That was ruled on 2026-12-11, and it is the one population where the operator's goal is not met (operator row in the index).

### Findings that shaped the design

- The core reads raw request bytes; iron-proxy matches the percent-decoded path, case-sensitively. `/repos/own/rep%6F/compare/other:main` names no repository to the core and matches a path rule at the carrier. Path rules alone would have attached the token to a request the core judged uncredentialed (E7).
- An empty `paths` list means "all paths" in iron-proxy (E5).
- GitHub answers 401 to a public read that carries the stand-in, so a forward must drop `Authorization` (measured).
- After one judged GET, a WebSocket upgrade lets later bytes through unjudged on v0.56.0 (M1).
- `mintScopedInstallationToken` already returns `{ id, fullName }[]`; its one caller in `egress-chain.ts` drops the ids.
- The real client sends `application/vnd.git-lfs+json; charset=utf-8`, which G2's pre-rule would have refused.

### Properties and cuts

Properties: (P1) a read that works with the flag off works with it on, except with web access off; (P2) the token never reaches a request the hook did not judge `inject`; (P3) no agent text says something false; (P4) every widened refusal is listed, ruled and tested; (P5) no internal or legal text is false at first flag-on.

| Cut | Property it would buy | Why cut |
|---|---|---|
| A repository-id lookup at GitHub | P1 | The mint reply has the ids |
| A core predicate that models iron-proxy's path matching | P2 | `replace` mode makes it unnecessary; it stays the fallback if a probe row fails |
| A new file `secrets-paths.ts` | none | The renderer already holds carrier syntax |
| A forward counter or log field | none | It would fire DPIA trigger r3 |
| A new sandbox option for refused sessions | P1 | `allowGithubEgress` already sets exactly today's list (N5) |
| A name filter on ids, a second stand-in check, a second host constant, a second path matcher | P2 | The mint readback, the handshake schema, one list and one helper already hold (N7, N8) |
| Extra workflow triggers | none | No session row imports those files (N11) |
| LFS filters in the image's git config | P1, on checkout | `filter.*` is a code-execution carrier; an explicit command delivers the file |
| `git lfs pull` or `git lfs smudge` | P1 | Measured: `pull` leaves tracked files modified, and both install four git hooks (N1) |
| A `b11-v2` notice | P5 | Nobody has received `b11-v1` |

### Learnings applied

- `knowledge-base/project/learnings/2026-11-10-the-hook-judged-a-cleaned-path-and-my-brief-stated-a-source-fact-i-had-not-read.md`: judge the bytes the carrier sends, and measure vendor behaviour.
- `knowledge-base/project/learnings/2026-12-10-a-census-over-the-server-tree-stayed-red-through-every-review-round-because-no-local-gate-selected-it.md`: run the server-tree census by hand; both new hosts are banned strings there.
- `knowledge-base/project/learnings/2026-10-19-a-fail-closed-gates-tests-asserted-the-safe-verdict-which-two-causes-produce.md`: assert the cause of a refusal, not only the refusal.
- `knowledge-base/project/learnings/2026-11-10-a-copy-sentence-that-promises-enforcement-must-be-checked-on-every-runner-and-flag-state.md`: check each text in each session population.
- `knowledge-base/project/learnings/2026-05-23-legal-disclosure-prose-must-be-grep-validated-against-actual-migration.md`: check legal sentences against code.
- `knowledge-base/project/learnings/2026-12-11-token-sweep-preflight-selected-zero-while-two-sweeps-went-red.md`: "0 selected" is no evidence.

### Conventions and skipped steps

- Spec lacks valid `lane:` - defaulted to cross-domain (TR2 fail-closed).
- Stack detected: Next.js and TypeScript. Load `soleur:typescript-node` before writing server code.
- Skipped: community and functional-overlap search. This is a change to a private security component, and the search would send its description to outside registries. External research was iron-proxy's and git-lfs's source.

## Research Reconciliation: Spec vs. Codebase

| Spec claim (FR5, 2026-12-16) | Reality on main | Plan response |
|---|---|---|
| FR5.1: path-scoped `secrets` rules are the control for uncredentialed forwards | They read a different form of the path than the core | `replace` mode is the control; path rules are the second bound (E5, E7) |
| FR5.2: enable credentialed `/archive/` | Not known whether github.com accepts the App token there; private `/archive/` does not work today | Forward it; the private route stays `gh api .../tarball/<ref>` (E3) |
| FR5.2: LFS batch rule | A batch rule alone delivers no file | Batch rule, blob host and client together (E9) |
| FR5.4: npm and Actions-log hosts | Hosts still right; `npm install` itself fails today for another reason | As ruled, plus two file hosts (E10, E12) |
| CTO-8: open only a session with no connected repository | Every session refused with web access on loses reads that work today, except one with no installation | Open every refused stage but `web-off` and `disposed`, given an installation (N4, N5, K7) |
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
| `inject` | `modified_request` always: client `Authorization` and `stripHeaders` dropped; exactly one header set, its key spelled `Authorization` (iron-proxy looks the key up case-sensitively, so another spelling sends the stand-in to GitHub); value (`Basic base64("x-access-token:" + standIn)` on github.com, `token <standIn>` elsewhere); target through `repositoryCaseTarget`; body as `body()` returned it |
| `forward` | `modified_request` always: the five E4 headers dropped, no `Authorization`, same body bytes, target unchanged |
| `deny`, `pending`, anything else | REJECT |

- `renderInjectorConfig` writes one `secrets` entry with `replace: { proxy_value: <stand-in>, match_headers: ["Authorization"] }` and the rules of `secretsPathRules(repositories, repositoryIds)`. It throws on an empty path list, because iron-proxy reads one as "every path". The stand-in is checked once, in the handshake schema: required, printable ASCII, no spaces (N8).
- `withoutHeaders` loses its `always` parameter and its `null` result: both verdicts now always send `modified_request`.
- `guardRequestReply` rejects a non-CONNECT CONTINUE that has no `modified_request` or no header value (fault `reply-guard`).
- If stripping leaves no header value on a forward, the adapter rejects with the existing fault `header-strip-empty`.
- `repositoryCaseTarget` is built on `repositoryCasePath`, which lowercases by segment position. It returns `/repositories/<id>/...` and any target without an owner and repository unchanged.
- `repositoryIds` travels mint reply -> config render and handshake -> `InterceptSession`, as 1 to 64 unique positive safe integers without names. The mint already refuses a repository outside the allowlist (N7, K5). Ids are never logged.

The Cloudflare adapter gets the same `forward` arm: the five headers stripped, `redirect: "manual"`, and the same safety checks as its `inject` arm (https without userinfo, complete body, size cap, no body on GET or HEAD). Both adapter switches get a `satisfies never` default, so a later verdict cannot compile unhandled. In the iron-proxy handler `passthrough` falls into `default` today, so it first gets its own rejecting `case`. The default still rejects at runtime.

### Hosts for sandboxed commands

| Session | GitHub reach from the sandbox |
|---|---|
| Flag off | Unchanged, byte for byte |
| Live chain | The 4 inject hosts through the hook, plus `BROKER_LIVE_UNCREDENTIALED_DOMAINS` (the npm registry, 99 log accounts, two file hosts) through the gateway, never decrypted |
| Refused, open | `ENTITLED_EGRESS_DOMAINS`, no token, no stand-in, not decrypted |
| Refused, closed | None, as today |

A refused session is open only when all of these are true (N5, K7): `webEgress` is set (which happens only when web access was read as on), an installation is known, the dispatcher recorded a `refusedStage`, and `OPEN[refusedStage]` is true. `OPEN` is a constant checked with `satisfies Record<ChainRefusedStage | "disposed", boolean>`: `web-off` and `disposed` are false, all others true. A new stage does not compile until someone classifies it.

`scope-empty` therefore opens when an installation is known, with or without a connected repository. A chain that went live and was then disposed because its session files failed never sets `refusedStage`, so its domain list stays empty (N6). The empty list is what closes it: github.com is on that session's `NO_PROXY` and would bypass the forwarder.

Web access is read once, at session start. Turning it off later does not end a refused, open session's direct GitHub reads until the session closes. Flag-off sessions behave the same way today. This is residual R9 (K3).

### Git LFS

- **Rule (E9, L4):** `POST github.com/<own>{.git}/info/lfs/objects/batch`, `download` only, parsed as E9 states. It injects as class `read`. Uploads, lock writes and other repositories' batches stay refused. A GET of the lock list forwards without a credential, like any other unmatched GET.
- **Refusal text:** a refusal on a github.com path containing `/info/lfs/` answers 403 with `application/vnd.git-lfs+json` and `{"message": <deck text>}`. With `text/plain` the client hides our text behind "Authorization error" (N2).
- **Client:** `git-lfs` 3.6.1 from Debian in the `runner` stage. The same build step removes any `filter.*` the package adds and fails if one remains, or if its licence file is missing (L12).
- **Use:** one explicit command, given in the live prompt (N1):

  ```bash
  git lfs fetch --include="<path>" --exclude="" && mkdir -p .git/lfs-files && cp .git/lfs/objects/<aa>/<bb>/<oid> .git/lfs-files/<name>
  ```

  `<oid>` is in the pointer file; `<aa>` and `<bb>` are its first two character pairs. The copy sits inside `.git`, so `Read` can open it and `git add -A` never sees it. In a linked worktree the directory is the one that `git rev-parse --git-common-dir` prints. No filter or hook is installed. The command needs one approval and is not added to `safe-bash.ts`.
- **Real storage host:** three public repositories returned `github-cloud.githubusercontent.com` (measured 2026-12-26). A private one is measured before flag-on (L4.4, Q5).

## User-Brand Impact

- **If this lands broken, the user experiences:** an agent in a Soleur conversation that says a public repository, a second page of issues or an npm package cannot be reached, though it could before the broker went on; or an agent that tells them their own private repository does not exist.
- **If this leaks, the user's repository is exposed via:** the session's GitHub App token attached to a request the hook judged uncredentialed, or a pre-signed LFS link leaving the sandbox.
- **Brand-survival threshold:** single-user incident
- **Threshold decision (challengeable):** one token on one wrong request exposes one customer's private code, so this is not an aggregate risk. Carried forward from the PR-3d/PR-3e brainstorm.

Artifacts and vectors for `soleur:engineering:review:user-impact-reviewer`:

- Conversation reads of other repositories: token attached on forward (Guard 1); false "can't be reached" texts (Phase 7).
- Paginated own-repository reads: another repository's id treated as own (E8 tests).
- The workspace repository after an LFS download: file content committed in place of pointers, or a git hook left behind that stops a later push (C5).
- Refused sessions: GitHub reach opened for a stage that must stay closed, or an open session told that GitHub is unreachable (Phases 6 and 7).

CPO sign-off: given on 2026-12-26 with conditions C1 to C10, as amended by Q1 to Q8. `soleur:engineering:review:user-impact-reviewer` runs at review.

## Implementation Phases

Tests come first in every phase (`cq-write-failing-tests-before`). One commit series, in this order (E16).

### Phase 0: preconditions

- Merge `origin/main`. Re-check #14436, #14744 and #14747 for file overlap. Phase 2's live rows start once #14744 is on main.
- Read the seven ruling files and ADR-325's amendments of 2026-12-11, 2026-12-15 and 2026-12-24.
- Record the green state of the suites this plan edits. Run no full battery.

### Phase 1: close the upgrade gap (M1)

- `framingFault` in `intercept.ts` refuses an `Upgrade` header, or `upgrade` as a `Connection` token, as `invalid-action`/`framing`.
- Core and conformance rows; a probe row with a pipelined second request and zero upstream calls.

### Phase 2: token by stand-in, bounded by path (E5, E6, E7)

- `egress-chain.ts`: `secretsPathRules` and the single `replace` entry. `InjectorConfigInput` gains required `repositories`, `repositoryIds` and `credentialStandIn`; the empty-path throw; keep `minted.repositories`. The handshake sends `{ ...input.session, repositoryIds }`, asserted in `egress-chain.test.ts`; the caller's input type omits the ids.
- `egress-chain/protocol.ts`: the stand-in becomes required, printable ASCII, no spaces; `repositoryIds` as in N7.
- `egress-policy.ts`: `repositoryCaseTarget(host, requestTarget)`, exported through `intercept.ts`.
- `handler.ts`, `hook-service.ts`, `main.ts`: the table above. The stand-in reaches the handler from hook state, never from a request.
- `intercept-contract.ts`: obligation 4 ("remove `stripHeaders`") applies on `inject` and `forward`; obligation 3 names `forward`; the case exception is stated.
- The test models change first (M4), because green conformance rows prove nothing without them:
  - `world.ts`: `fakeSecrets` and `fakeUpstream` decode Basic, replace, re-encode, look the header key up case-sensitively, and apply the path rules on the decoded path. Today both look for the raw text and would miss a leaked Basic stand-in.
  - `harness-iron-proxy.ts`: keep-original on an empty header map; an uncredentialed CONTINUE reports `forward`, not `inject`.
  - One path-matching helper, with one self-test, serves this harness and the drift test of Guard 2.
- `upstreamTargetChanged` in `world.ts`: on `inject` the upstream target equals the sent target or `repositoryCaseTarget(host, target)`; on `forward` it equals the sent target. Without this, row `48a` cannot hold one expectation in three harnesses (N9). Correct the comments that say the target is forwarded as sent.
- `memory-peak-container.mjs` holds its own copy of the `inject`-mode config and of the handshake. Change both, or the measurement job keeps testing the retired design.
- Each path pattern is added in the commit that adds its route: names here, ids in Phase 3, LFS in Phase 5. The drift test derives its routes from the core.
- When the phase ends and #14436 has not landed, run the Guard 1 cases in a throwaway probe on an official newer release (K4: recorded sha256, scratch directory only, local stubs, random decoys, nothing committed). A failure here changes the adapter before later phases build on it. The result counts for no gate.

### Phase 3: forward (E1 to E4) and own id (E8)

- `Classification` and `BrokerVerdict` gain `forward`; the `Classification` variant carries `class: "read"`, and `run()` returns it after the decoded stand-in scan and before `write`. `FORWARD_HOSTS` and `FORWARD_STRIPPED_HEADERS` are constants in the core. Both adapters get the arm.
- `matchPolicy` returns `repository-id` for `/repositories/<id>`. The id stays a string and is compared with `String(own id)`, so a value above the safe-integer range cannot collide. `repositoryIds` is required in `InterceptSession`, in the handshake schema and as a parameter of `classifyRequest`: an optional field would compile when a caller forgets it, and page 2 would lose its token without an error. `CHANNEL_PROTOCOL_VERSION` stays 1, because both ends ship in one image.
- `harness-core.ts` and `harness-iron-proxy.ts` handle `forward` by name; both accept it silently today.
- `sdk-sandbox-driver.mts`: the row that expects a refusal for another repository flips to forwarded without a credential.
- `cases.ts` rows; `verdict-freeze.test.ts` gains an exact `PR3E_CHANGES` map (Guard 3). The frozen table is not edited.
- `infra/cf-sandbox-trial` is not touched; it answers `invalid_verdict` for an unknown outcome.

### Phase 4: `_method` in a value (E13, L2)

- `isMethodOverrideQuery(query, method)`; `structuralRefusal` takes `method` as a required input. For GET and HEAD, `_method` refuses when it is in a key under decode-then-split, or under split on raw `&`, `;` and first `=` then decode, in each existing reading. Every other method keeps the whole-text rule byte for byte. `decodePercentRunsLegacy` is not edited.
- The differential test changes to: every query the `e3e5bfe310` copy refuses is still refused unless `_method` is only in values under every reading. Its generator puts `_method` only in keys today; add the prefixes `a=`, `q=1%26` and `a%3D`, or the exception is never exercised.

### Phase 5: LFS, release files, npm and logs (E9, E10, E12)

- `lfs-batch` route and body parser in the core, and the LFS reply type in `intercept-contract.ts`, `renderReply` and `internalReply`.
- `BROKER_LIVE_UNCREDENTIALED_DOMAINS` in `agent-runner-sandbox-config.ts`. The comment above `ENTITLED_EGRESS_DOMAINS` gets the security review it asks for, by reference to E9, E10 and L6. The `SandboxNetworkAccess` arm stays at four hosts.
- `sdk-sandbox-driver.mts` passes today only if npm, the log host and the release host are denied. Flip those rows and keep one still-denied host as a control.
- `infra/cron-egress-firewall.test.sh`: its single permit becomes a table of (file, literal) pairs (Guard 4). No server comment may spell either host.
- `Dockerfile`: `git-lfs` and the two build checks. The measurement workflow's `runner-build` job checks in the built image: version 3.6.1, no `filter.*`, the licence file, and that `git lfs fetch` installs no hook. `session-rows.ts` uses upstream git-lfs 3.6.1, pinned by the sha256 in N13. `test/dockerfile-git-version-floor.test.ts` stays green: the agent git config is still identity only.

### Phase 6: refused sessions, and a scrubber that sees real lines (N4 to N6, N10, K6 to K8)

- `cc-dispatcher.ts`: one `refusedStage` variable, set from the refused posture or `started.stage`; it replaces `brokerRefusedForkNetwork`. `uncredentialedGithubReads` follows from the rule above.
- `agent-runner-query-options.ts`: `allowGithubEgress: Boolean(args.ghToken) || args.uncredentialedGithubReads === true`. Correct the comments that say this reach derives only from the token. The existing throw for a broker-live session stays.
- `NO_PROXY` stays today's. No token, askpass, stand-in or CA enters the session. `reportEgressChainRefused` and the refusal order in `resolveBrokerPosture` are unchanged.
- Factory rows, each with exact domains and no credential in the environment: every open stage with an installation, without one, and with a failed forwarder; `web-off`; `scope-empty` in the four cases of Q8; `disposed`; a live chain whose session files fail; a session with no repository and no installation that stops at `b1-refused`.
- `line-scrub.ts`: when the top-level key is absent, read host, status and method from a plain-object `audit`, by name. The output keeps its four fields. A 401 on one of the four inject hosts is logged at warn. `line-scrub.test.ts` uses the real nested shape, and `b3-real-output-scrub` must see one line with an inject host, a status and a method.

### Phase 7: agent texts and copywriter sign-off (Q1 to Q8, P3, P4; #13618 part 1)

- Write the rows of the **final agent-text table** in `rulings/cpo-plan-ruling-round2.md`. Two rows of it follow a later ruling: `scope-empty` opens as in its Q8 table, and a refused LFS request shows our own message, not an authorization error (N2).
- `GH_UNAVAILABLE` and `GH_NO_NETWORK` are not edited. The open section and the new `web-off` section come after them, as the last GitHub section. An open session never keeps the claim that GitHub cannot be reached (K7).
- `egress-chain-notice-hook.ts` takes a required `publicReads` input. `refusedNoRepository` is sent only to a closed session that carries the marker.
- No text names `curl`, `wget` or npm. Every command in a text passes `isBashCommandBlocked` as false, with a minimum count so that an empty list reds. The sandbox driver's own `canUseTool` calls that function: today it allows every Bash command, and so would have proved commands the product blocks.
- A sentence that says something works ships only with a passing in-sandbox row. A quoted error string comes from that row's output. The private release asset gets no sentence.
- The copy deck gains an "Agent prompt" surface with `BROKER_LIVE_PROMPT_ADDENDUM` and the new sections, and the missing rows of P4. Replaced rows are marked `Superseded`.
- `soleur:marketing:copywriter` signs every non-superseded row, dated. Code equals deck byte for byte. A changed Owner-facing string is a copy-only edit.

### Phase 8: legal text and records (L9 to L11, E17)

- B-11 notice, memo section 15 markers, memo section 17, memo frontmatter key and the compliance-posture comment: the CLO's wording, dated the day it lands. Take `clo-plan-ruling-round3.md` first, then round 2 for what it lists as unchanged, then the first ruling for the rest. The section 15 markers are items 4, 8, 10 and 11. Compare every sentence with the final code; a difference goes back to the CLO, not into a silent edit.
- ADR-325 amendment and C4 edges (see `## Architecture Decision (ADR/C4)`).
- Update `credential-broker-alerts.md` where it describes refused reads and child lines, with the 401 query.

### Phase 9: prove on the new iron-proxy, attest, merge

1. #14744 and #14436 are on main, and main is merged into this branch. The rendered rules then keep every field #14436 added.
2. `premise-probe.mjs`: one row per path pattern and per Guard 1 case, the empty-`paths` behaviour, and the upgrade case. `session-rows.ts` and `sdk-sandbox-driver.mts`:
   - live chain: public clone, own clone, mixed case, page 2, own web page, foreign API read, source archive, release download, an Actions log, the registry host (`npm install --cache`), and `npm install github:` without a promise in any text;
   - LFS with the real client and stub storage: every measured point of N1, a refused upload and a foreign batch that show our message, and a later push;
   - refused, open: `git clone` and `git fetch` of a public repository, a private one with the quoted error, and web access turned off mid-session (GitHub still answers, npm does not).

   Rows may be written and run on the old pin earlier. Only the run on the new pin counts.
3. `egress-chain-measure.yml` finishes `success` on the final head with every expected row run. A cancelled, skipped or partial run does not count.
4. The CLO runs the full re-screen on that head and commits `knowledge-base/legal/audits/<YYYY-MM>-counsel-review-11637-pr3e.md` with its three `later_review` pointers (L13). It answers pr3b1 trigger 2, pr3b2 trigger 1 and pr3c trigger 1. That commit makes a new head, and the workflow runs again on it, because the PR as a whole touches its paths. The attestation names the head it read; the new head may differ from it only under `knowledge-base/`, and its run must also be green.
5. Ready, review, merge. The PR body uses `Ref` for #11637, #13946 and #13618, and `Closes #13871`.

If a Guard 1 probe row fails on the new binary, keep `inject` mode and add the adapter check named in E7's flip condition. That is a CTO fallback already ruled, not a new decision; the CLO re-reads L5.

## Guard Contract

### Guard 1 - no token without an `inject` verdict

**Property.** The session token reaches an upstream request only when the hook's verdict for that request was `inject`.

**Assembly.** Three chokepoints, all needed: the adapter arm that writes the stand-in (`handleTransformRequest`, one per adapter); the reply guard every hook answer passes (`guardRequestReply`); and the rendered `secrets` block, the only place that names the token file. The property covers every method, host, path spelling and header spelling, not a list of known paths.

**Mutation matrix.**

| # | Mutation | Must go red |
|---|---|---|
| 1 | The `forward` arm keeps the client's `Authorization` | `handler.test.ts`, and a session row: a forward carrying the stand-in |
| 2 | The `secrets` entry goes back to `inject` mode | the render test in `egress-chain.test.ts`, and a session row: `/repos/own/rep%6F/compare/other:main` |
| 3 | A second `secrets` entry is added with a different `proxy_value` or no `replace`, or `match_headers` is empty or wider (iron-proxy reads empty as "all headers") | render test: exactly one entry, `replace` only, `match_headers` exactly `["Authorization"]` |
| 4 | `guardRequestReply` passes a CONTINUE with no `modified_request` | hook-service test |
| 5 | The adapter reads the stand-in from the request in place of hook state | handler test with a forged stand-in |
| 6 | The path rules are removed | the token still does not leave on a forward (L5.3), and the render test reds |
| 7 | The adapter writes the header key in lowercase | conformance rows, through the case-sensitive `world.ts` model |
| 8 | The session-row list is emptied | the suite reds on its row-id floor and set |

**Harness rows.** Making `harness-iron-proxy.ts` ignore `replace` must red its own self-test. Must pass: an inject whose client sent no `Authorization`, in both formats. That row lives in `handler.test.ts` and `session-rows.ts`, not in `cases.ts`: the other two harnesses attach only by swapping what the client sent.

**Anchor.** The shipped binary, pinned by digest outside this diff, decides. `premise-probe.mjs` shows what the binary does, but runs none of this PR's code: it uses its own config and a stub hook. Only `session-rows.ts` runs the production renderer, hook and adapter against the binary.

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
| 6 | A rule loses a field #14436 added (`require_tls`) | render test, written after that merge |

**Harness rows.** The Go `MatchPath` model must red when it matches the raw path. Must pass: a mixed-case own path after `repositoryCaseTarget`.

### Guard 3 - every changed verdict is listed

**Property.** No conformance verdict differs from commit `87db69acd1` unless its row id is listed with its old and new verdict.

**Assembly.** `verdict-freeze.test.ts` compares every frozen row with `cases.ts`. The frozen table has 178 rows and ends at `48b`, so rows `49a` to `49l` of main are not covered, and they hold most of the widened reads. A second frozen table therefore holds main's verdicts for them, and the comparison runs over both. Every id in `CASES` is frozen or in an explicit new-row list. `PR3E_CHANGES` is the only allowance: `10e`, the one entry of `SUBREASON_SPLITS`, moves into it, and that map, its branch and its test are deleted.

**Mutation matrix.**

| # | Mutation | Must go red |
|---|---|---|
| 1 | Change an unlisted row to `forward`, `49d` and `49i` included | drift |
| 2 | List a row whose verdict did not change | unused-allowance check |
| 3 | List the right row with a different new verdict | tuple equality |
| 4 | A row has two observations and only the first is listed | per-observation compare |
| 5 | Drop a frozen row, or add a row that is in no list | missing-row check; unlisted-row check |

**Harness rows.** The control test must red on `inject` for `11g`. Must pass: the listed rows as built.

**Anchor.** `verdicts-87db69acd1.ts` has no diff against the merge base. The CLO reads the map row by row in the attestation (L13).

### Guard 4 - the hosts sandboxed commands can reach

**Property.** Each session population reaches exactly its declared host set, and no uncredentialed host is an inject host.

**Assembly.** `buildAgentSandboxConfig` is the chokepoint for `allowedDomains`; `sandbox-network-access.ts` is the second consumer and keeps four hosts; the server-tree census in `cron-egress-firewall.test.sh` covers every file under `server/`.

**Mutation matrix.**

| # | Mutation | Must go red |
|---|---|---|
| 1 | Add a third file host or a wildcard | exact-set tests in both suites |
| 2 | Add a stage to `CHAIN_REFUSED_STAGES` without classifying it | `tsc`, through `satisfies` |
| 3 | Use a permitted literal a second time in the permitted file | census, first occurrence only |
| 4 | Name either host in another server file, a comment included | census |
| 5 | Put a file host into `GITHUB_INJECT_HOSTS` | disjointness test, four-host lock |
| 6 | Open `web-off`, `disposed`, a session with no installation, or one whose session files failed | Phase 6 rows |
| 7 | The census scans zero files | its read floor |

**Harness rows.** A synthetic tree with one offending comment must red. Must pass: the real tree, and a refused-open session with exactly today's list.

### Guard 5 - `_method` refuses in every key

**Property.** On GET and HEAD, a query with `_method` in any parameter name, under any existing reading, is refused; on every other method the old rule holds unchanged.

**Assembly.** `isMethodOverrideQuery` is the one reader; `structuralRefusal` is its one caller and runs before both inject and forward.

**Mutation matrix.**

| # | Mutation | Must go red |
|---|---|---|
| 1 | Drop the invisible-character reading | `_meth%E2%80%8Bod=x` (the byte-order-mark form is still caught by the legacy reading, so it proves nothing here) |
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
- `server/egress-chain/line-scrub.ts`: the nested `audit` fields and the 401 level [inferred: without it a broken token swap has no signal in production, and the notice this PR corrects stays false]
- `server/agent-runner-sandbox-config.ts`, `server/agent-runner-query-options.ts`, `server/cc-dispatcher.ts`: hosts, refused sessions [asks 1, 2]
- `server/egress-chain-notice-hook.ts`: open and closed notices [asks 6, 7]
- `Dockerfile`: `git-lfs` [ask 2]
- `infra/cron-egress-firewall.test.sh`: permit table [inferred: the census forbids the two hosts]
- `.github/workflows/egress-chain-measure.yml` (repository root): the image check in `runner-build` [ask 2]
- Tests, `test/credential-broker/`: `classify`, `egress-policy`, `intercept`, `intercept-contract`, `vend-agent-text`, `inject-hosts-consistency`, `inject-host-census`, `b1-seam` (the addendum literal) (each `.test.ts`); `conformance/{cases,world,harness-core,harness-iron-proxy,harness-cloudflare,row-ids.test,verdict-freeze.test,run.test}.ts`
- Tests, `test/`: `egress-chain.test.ts`, `agent-runner-sandbox-config-broker.test.ts`, `sandbox-network-access.test.ts`, `cc-dispatcher-real-factory.test.ts`, `egress-chain-notice-hook.test.ts`, `egress-adapters/iron-proxy/{handler,hook-service}.test.ts`, `egress-adapters/cloudflare/handler.test.ts`, `egress-chain/protocol.test.ts` (ids: valid, 0, negative, fraction, unsafe, duplicate, 65 entries, empty, missing; stand-ins: missing, empty, spaced, non-ASCII), `egress-chain/line-scrub.test.ts`, `untrusted-content-wiring.test.ts` (it builds the notice hook), `agent-runner-query-options.test.ts` (it pins `allowedDomains`), `infra/egress-chain/{premise-probe.mjs,session-rows.ts,sdk-sandbox-driver.mts,memory-peak-container.mjs,measure.test.sh}` (the last for the new stub host names)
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

2 open scope-outs name `cc-dispatcher.ts`: #3243 (split the file) and #3242 (raw tool name on a WebSocket event). **Acknowledge** both: they are different concerns, and this PR adds one stage variable and one derived boolean there. Matches on the bare name `handler.ts` are other files. No other planned file is named.

## Scope Check

### Ask Mapping

| # | Ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "forward reads outside the allowlist without a credential, with path-scoped rules" [brief] | Phases 2, 3; Guards 1, 2 | mapped |
| 2 | "Git LFS downloads and the conversation's own-repo reads" [brief] | Phases 3, 5 | mapped |
| 3 | "reads refused only because a query value contains _method" [brief] | Phase 4; Guard 5 | mapped |
| 4 | "with the credential broker on, the GitHub reads that work today must keep working" [brief] | Phases 3 to 6 | mapped, with one stated exception: web access off, GraphQL commands included (operator row in the index) |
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

Each file entry above cites its ask or says why it is inferred. Mechanisms no ask names: the scrubber change (Phase 6) is `inferred`, for the reason given at its file entry. Phase 1 (the upgrade refusal) is `inferred`, because without it a forwarded GET opens a connection the hook no longer judges. The `replace` mode is `inferred`, because path rules alone fail on a percent-encoded path.

### Split Assessment

- Subsystems touched: 5: `apps/web-platform/server`, `apps/web-platform/infra` with the Dockerfile, `apps/web-platform/test`, `knowledge-base/legal`, `knowledge-base/engineering`
- Planned files: about 60 | Estimated changed lines: above 800
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR, against the thresholds. The operator asked for one PR, and the CLO re-screens one surface (E16). If #14436 stalls, Phases 1 and 4 can ship alone.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-325 with a dated section; no new ADR, so no ordinal is claimed. It records: the `forward` verdict; stand-in replacement as the primary control and path rules as the second; the owner and repository lowercasing on `inject`; the two file hosts; the reach of refused sessions; the refusal of upgrades; the scrubber's nested fields. Its alternatives table gains: path rules as the only control (decoded against raw path), a core predicate that models the carrier, two spellings per path, and a mint-time id lookup. The 2026-12-11 amendment's item 6 ("sandbox GitHub egress closed") gets a dated marker.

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
    detection: "in-surface: the injector's own audit line, read by the scrubber, is logged at warn with host, method and status 401. An indicator, not proof: an anonymous read of /user also gives 401. The drift test and the session rows red before merge"
    alert_route: "Better Stack log query for op child-line and status 401, in credential-broker-alerts.md"
  - mode: "a refused session has the wrong network reach"
    detection: "in-surface: chain-refused carries the stage, the notice hook states open or closed inside the session, and the in-sandbox session row clones a public repository"
    alert_route: "Sentry chain-refused for paging stages; the workflow check before merge"
  - mode: "forwarded reads hit GitHub's shared anonymous limit"
    detection: "in-surface, to the agent only: GitHub's own 403 or 429 text reaches the command and the prompt explains it. Production logs do not keep that line, because it stays at debug"
    alert_route: "none, stated on purpose (N10); recorded on #13946 for a decision before flag-on"
logs:
  where: "container stdout to Better Stack through the existing log shipper; no new field (DPIA trigger r3; K8)"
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
4. When it reads `/repos/acme/widget%73/compare/other:main`, then upstream sees no token.
5. When it sends a forward whose own `Authorization` holds the stand-in or a personal token, then neither leaves.
6. When it searches `q=payment_method`, then the request is sent; `q=1%26_method=DELETE` is refused.
7. When it runs the LFS command, then the bytes are identical, `git status --porcelain` is empty, no git hook exists, and `touch`, `git add -A` and a commit keep the pointer. That holds with `fetchexclude=*` in `.lfsconfig` too.
8. When it sends an LFS batch with `upload`, a repeated `operation` key or an escaped key, then it is refused.
9. When it writes to or pushes to another repository, then it is refused as today.
10. When a request asks for a WebSocket upgrade, then it is refused and no later byte reaches GitHub.

Given a refused session with web access on and an installation: a public clone works for every open stage; a private one fails with the quoted git error and the text says not to ask for a login; no GitHub credential is in the environment; the last GitHub section of the prompt matches. Given no installation, or web access off: closed, and with web access off the prompt says why. Given the flag off: prompt, environment and domains are byte-identical to main; only the `git-lfs` binary is new in the image.

CI runs the full battery. During work, run the edited suites plus, by hand, `infra/cron-egress-firewall.test.sh`, `test/egress-adapters/iron-proxy/hook-closure.test.ts`, `test/infra/iron-proxy-image-pin.test.ts`, `test/legal-doc-consistency.test.ts` and `scripts/lint-legal-registers.sh`. Neither the path-based selection nor a name search picks these up. The pre-ready checks, the ratchet lane and its selected workflow-consumer suites still run.

## Risks

| Risk | Mitigation |
|---|---|
| `replace` mode behaves differently in the shipped binary | Early throwaway probe after Phase 2; probe and session rows on the new pin before merge; ruled fallback in E7 |
| #14744 or #14436 stalls | Everything but the live rows can be built; Phases 1 and 4 can ship alone (E16) |
| #14436 changes `egress-chain.ts`, the probe or the workflow | Merge main in Phase 0 and again in Phase 9; do not edit pin files |
| `.git` is not writable for the copy in the real sandbox (not measured) | The LFS row; the sentence is withheld and the CTO re-rules N1 |
| A green harness that models the old behaviour | M4 comes in Phase 2, before any forward row |
| The CLO attestation goes stale | It is the last commit; L13 lists what re-opens it |

## Non-Goals

- Turning the flag on, any Flagsmith or Doppler write, PA-43 rows, notice delivery.
- LFS uploads, locks and LFS files of other repositories; a credentialed `/archive/`; private release assets.
- Cards-per-task (#13618 part 2) and every other open item of #13946.
- GitHub access with web access off (operator row in the index).
- The read-only npm cache in the sandbox. It exists with the flag off; file it as its own issue (N3).

**To record on #13946 when the PR ships, not before:**

1. The anonymous rate limit and the one-hour end of public reads (P6), and that a 403 or 429 has no production signal (N10).
2. The `web-egress-disclosure.ts` text that becomes false at flag-on (P5).
3. Web access off: the exception itself, the GraphQL commands with Q7's three statements, reading web access back at each flip, the suspended acceptance of `flag-unreadable`, and that the CPO's acceptance lapses at State C (P1, Q7).
4. The LFS measurement with a private Jikigai test repository: storage host, link lifetime, reply header names (L4.4, Q5).
5. The "No broker built" row of `public-security-claim-ledger.md` (L11), and gate B-9 re-run on the new mechanism (L5.6).
6. Freezing the notice at first delivery, with its blob hash (L9).
7. Residual R9: before State C, a running session ends when web access is turned off, or the published sentences are corrected (K3).

**New issues to file:** the npm cache defect, and the accuracy of the published sentences on turning web access off, which flag-off sessions raise today (K3). Search for an existing one first.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO, 2026-12-26: E1 to E17 and M1 to M4, then N1 to N13 after the plan review. The main change to the brief is that path rules are the second control, not the first.

### Legal

**Status:** reviewed
**Assessment:** CLO, 2026-12-26: L1 to L14, then K1 to K8 after the plan review. Every design point is permitted for the dark merge and State B. No re-open trigger of the memo fires; three earlier attestations re-open and are answered in this PR's attestation. The GDPR gate's questions (lawful basis, Article 30, special categories, new recipients) are answered there: no new store, field, sub-processor or data subject.

### Product/UX Gate

**Tier:** none
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

CPO, 2026-12-26: approved with C1 to C10, amended by Q1 to Q8; no Owner-facing string changes. The copywriter's pass over the deck is a deliverable of Phase 7.

## Sharp Edges

- Neither file host may be spelled in any file under `server/` except once each in `agent-runner-sandbox-config.ts`. Comments count.
- Four places accept a new verdict without an error today: both conformance harnesses, `summarize` in `world.ts`, and the iron-proxy handler's `default`. Add the `satisfies never` defaults before the new outcome.
- An empty `paths` list opens every path. Throw; never render it.
- The B-11 version test compares only the token, so a changed notice body passes silently. Check the body by reading it.
- `sdk-redirect-and-npm` and `sdk-prompt-addendum-matrix` expect today's refusals and must flip with their reasons.

## Acceptance Criteria

### Pre-merge (PR)

1. [ ] Conformance rows show `forward` for off-allowlist and repository-less GET and HEAD on the three hosts and for upload-pack POST (identity and gzip), in all three harnesses. Writes, pushes, GraphQL and off-allowlist LFS keep today's reason and subreason.
2. [ ] On the new iron-proxy binary, probe rows show no token upstream for every Guard 1 forward case and the token present for both `inject` formats.
3. [ ] Every guard row above was seen red once. The PR lists each row with the test that went red.
4. [ ] A handler test, a session row and the conformance rows each show no token and no stand-in upstream on a forward.
5. [ ] `gh api --paginate` over an own-repository list returns every page in a session row; foreign, leading-zero and non-GET id requests do not get the token.
6. [ ] The `_method` lists of L2.3 and L2.4 pass, and the differential test holds with its one stated exception.
7. [ ] An LFS file downloads through the chain with git-lfs 3.6.1; the work tree stays clean, no hook is installed, a commit keeps the pointer, and a later push works. A refused LFS request shows our text. No signed URL appears in any log.
8. [ ] The built `runner` image has `git-lfs` 3.6.1, its licence file, and no `filter.*` in system or global git config.
9. [ ] A release download, a source archive, an Actions log read and `npm install --cache` each complete in a live session row.
10. [ ] The factory rows of Phase 6 show exact domains and no credential for each case. A new stage does not compile until classified.
11. [ ] At flag 0, prompt text, environment and `allowedDomains` equal main's, byte for byte.
12. [ ] No text names a command that `isBashCommandBlocked` denies. No text says a read works without a passing in-sandbox row. No text says GitHub cannot be read where it can. Code equals deck for every row, and every non-superseded row has a dated copywriter sign-off.
13. [ ] The B-11 notice still says `notice_version: "b11-v1"` and carries the CLO's s.1.1, s.1.2 and s.1.4 text; the memo has the four markers and section 17; item 10's marker states the fork-network condition. A real nested audit line yields host, status and method, and nothing else.
14. [ ] `git diff --name-only origin/main` lists no file from the "Must not change" list.
15. [ ] ADR-325's amendment and the C4 edits are in the PR, and the C4 tests pass.
16. [ ] #14744 and #14436 are merged on main and contained in this branch, and this exits 0: `! grep -qE 'mirror_tag \| .v0\.56\.0' apps/web-platform/infra/iron-proxy-image.provenance.md`
17. [ ] `egress-chain-measure.yml` concluded `success` on the reviewed head, and the PR body cites the run.
18. [ ] The CLO attestation is signed on the final head, with its three `later_review` pointers. It re-reads that the flag is off in Flagsmith and Doppler (dev and prd) and that the PA-43 tables are empty.
19. [ ] The PR body uses `Ref` for #11637, #13946 and #13618 and names the web-access-off exception.

### Post-merge

20. [ ] `soleur:postmerge` confirms the deploy and that `FLAG_CREDENTIAL_BROKER` still reads 0 in dev and prd. No other production write is made.
21. [ ] The seven items under Non-Goals are recorded on #13946, the two new issues are filed or an existing one is linked, and part 1 of #13618 is ticked with a link to the deck.
