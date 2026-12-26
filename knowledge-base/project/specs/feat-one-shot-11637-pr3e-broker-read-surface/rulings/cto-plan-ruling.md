# CTO plan-time rulings, PR-3e (#11637), 2026-12-26

All 17 forks are ruled below. Line citations are to this worktree or to the iron-proxy tags. Anything marked `unverified` has a proof row that must pass before merge.

**What changes the shape of this PR**
- **Path rules cannot be the primary control.** The core reads raw bytes and iron-proxy matches the decoded path, so the token has to follow the hook's decision. E7 rules that.
- **The brief's scope-empty premise is wrong.** `allowGithubEgress` is `Boolean(args.ghToken)` (`agent-runner-query-options.ts:471`). With no installation, no token is minted and the sandbox domain list is empty, so clones fail there today too. CTO-8 allowed the one stage where nothing works today.
- **G2's LFS rule would refuse the real client.** git-lfs 3.6.1 sends `application/vnd.git-lfs+json; charset=utf-8` (`lfshttp/client.go:31`).
- **An empty `paths` list means "all paths" in iron-proxy.** It is only applied when `len(rc.Paths) > 0` (`hostmatch/rule.go`). An empty list must never be rendered.
- **v0.56.0 has a WebSocket hole.** See M1.

**Earlier rulings**

| Ruling | Status |
|---|---|
| CTO-6 | Replaced (E3, E9, E10) |
| CTO-7 | Replaced (E8) |
| CTO-8 | Replaced (E11) |
| CTO-9 | Confirmed (E12) |
| G1 | Replaced (E1, E2) |
| G2 | Amended (E9) |
| G3 | Amended (E13) |
| G16, F7, R13 | Replaced (E5, E6) |

## Rulings

**E1: Ruled by CTO agent, 2026-12-26: add `{ outcome: "forward"; stripHeaders: readonly string[] }` to `BrokerVerdict`, and `{ outcome: "forward"; decoded?: Uint8Array }` to `Classification` - an uncredentialed read needs its own verdict, because `passthrough` means "not ours" and is rejected.**

- Forward hosts: `FORWARD_HOSTS = [GITHUB_HOST, API_HOST, ARCHIVE_HOST]`. `uploads.github.com` is out: it has no read rule and is unreachable today.
- Steps 1-4 are unchanged, so the flag and web-access gate also runs before a forward. Order in `classifyRequest`:
  1. Bad target: refuse. GraphQL: refuse.
  2. Own repository (allowlisted name, or own id per E8): existing rules. Exceptions: a cross-repository compare, or an `unmatched` GET/HEAD on github.com, forwards.
  3. Any other request:
     - `receive-pack-advert`: refuse `outside-allowlist`.
     - GET or HEAD (byte-exact) on a forward host: forward.
     - `upload-pack` POST: run the same content-type, encoding and gzip checks as for an own repository, then forward with `decoded`.
     - Everything else: today's refusal, same reason and subreason.
- A GET/HEAD forward requires identity encoding, else `invalid-action`/`encoding`. The stand-in scan of `decoded` runs before a forward too.
- Cross-repository compare on an own repository is forwarded, not refused. It works anonymously today on public repositories, and E7 keeps the token off it.
- Iron adapter: a forward always sends `modified_request`, with the bytes `body()` returned.
- Cloudflare adapter: add `action: "forward"` with the headers stripped and `redirect: "manual"`. Both adapter switches get a `satisfies never` default.
- `infra/cf-sandbox-trial` stays as it is. It answers `invalid_verdict` for an unknown outcome.
- Flip: a proof row shows a forward carrying the token.
- Tests:
  - Conformance rows for all three hosts, both methods and upload-pack (identity and gzip).
  - Writes, receive-pack, GraphQL and off-allowlist LFS still refused.
  - `verdict-freeze.test.ts` gains an exact `PR3E_CHANGES` map of id to old and new tuple, holding 10a, 10e, 10f, 42k and any other row that moves. Row 10e leaves `SUBREASON_SPLITS`. An unlisted move stays red.

**E2: Ruled by CTO agent, 2026-12-26: forward repository-less GET/HEAD on `api.github.com` and `github.com`; on `codeload.github.com` keep `no-repository` - these work anonymously today in the population the broker replaces.**

- `/user` and `/search/code` then return GitHub's own 401. The live-session prompt must say that 401 or 404 on another repository means "not reachable from here", and never to run `gh auth login`.
- Residual: anonymous API calls share GitHub's per-IP limit, as they do today.
- Flip: 403 rate-limit replies become common on forwarded API reads.
- Test: rows 49a, 49b, 49c, 49e and 49f become `forward`; 49d stays refused.

**E3: Ruled by CTO agent, 2026-12-26: forward own-repository github.com GET/HEAD that match no rule, `/archive/` and `/releases/download` included; this drops CTO-6's credentialed archive rule - public repositories work as today, and it is unverified that github.com accepts the App token on `/archive/`.**

- A private archive keeps its credentialed route, `gh api repos/{o}/{r}/tarball/<ref>`. Private `/archive/` does not work today either. Tell the operator this in one line.
- Flip: a measurement that `/archive/` accepts Basic `x-access-token` for a private repository.
- Test: 49j and 49k become `forward`.

**E4: Ruled by CTO agent, 2026-12-26: `FORWARD_STRIPPED_HEADERS = ["authorization", "proxy-authorization", "cookie", "x-github-otp", "idempotency-key"]`, compared with `normalizeHeaderName` - these are the headers by which GitHub accepts an identity, plus the existing replay key.**

- A token the agent typed itself is dropped too.
- Q2 stays: if stripping leaves no header value, reject with fault `header-strip-empty`.
- Flip: GitHub documents another identity header.
- Test: each name in mixed case and underscore spelling is absent upstream, and a public repository read with the stand-in returns 200.

**E5: Ruled by CTO agent, 2026-12-26: keep path-scoped rules as the second control, from a pure exported `secretsPathRules(repositories, repositoryIds)` in `server/egress-chain.ts` beside `renderInjectorConfig` - the renderer already holds carrier syntax, so no new file, closure edge or Guard 3 entry is needed.**

`<o>/<r>` is lowercase.

| Host | Methods | Paths |
|---|---|---|
| api.github.com | GET HEAD POST PUT PATCH DELETE | `/repos/<o>/<r>/*` |
| api.github.com | GET HEAD | `/repositories/<id>/*` |
| codeload.github.com | GET HEAD | `/<o>/<r>/*` |
| github.com | GET POST | `/<o>/<r>` and `/<o>/<r>.git`, each followed by `/info/refs`, `/git-upload-pack`, `/git-receive-pack`, `/info/lfs/objects/batch` |
| uploads.github.com | none | no rule rendered (the core never injects there) |

- `renderInjectorConfig` throws on an empty path list or an empty repository list.
- The input is the same `repositories` value that goes into the handshake, not the mint readback, so core and carrier cannot disagree.
- `require_tls` belongs to #14436, not here.
- **OPERATOR SCOPE:** with E7 in place, path rules are defence in depth. You named them; I recommend keeping them.
- Flip: a new core inject route.
- Tests:
  - A drift test derives every inject route from `READ_RULES`, `RECEIVE_PACK_RULES`, the LFS rule and `VEND_REST_ENDPOINTS`, and requires a match under a Go model of `MatchPath`.
  - An empty list throws.

**E6: Ruled by CTO agent, 2026-12-26: option (a) - lowercase rules only, and every `inject` forwards a target with owner and repo lowercased; one spelling on both sides removes the casing 404s that revoked G16.**

- Export pure `repositoryCaseTarget(host, requestTarget)` from `egress-policy.ts` through `intercept.ts`. It changes only the owner and repo segments; the query and all other bytes stay exact.
- The iron adapter puts the result in `modified_request.url`. For writes this equals the path already hashed (CTO R5).
- Contract amendment: "the carrier forwards `requestTarget` exactly, except that on `inject` it may forward `repositoryCaseTarget` of it". Obligation 2 (the body) is unchanged.
- Flip: GitHub starts redirecting on case.
- Test: `/repos/Acme/WIDGETS/...` read, write, clone and archive all reach upstream lowercase with the token.

**E7: Ruled by CTO agent, 2026-12-26: switch the `secrets` transform from `inject` to `replace` mode, keyed on the session stand-in, as the primary control; do not add the core path predicate - the token then attaches only where the hook wrote the stand-in, whatever the path, casing or percent-encoding.**

- One `secrets` entry replaces today's two:
  - `source`: the same `type: file` token.
  - `replace`: `proxy_value: <stand-in>` and `match_headers: ["Authorization"]`, with no body, path or query matching and no `require`.
  - `rules`: from E5.
- On `inject`, the iron adapter always sends `modified_request`. It drops the client's `Authorization` and `stripHeaders`, then sets exactly one `Authorization`:
  - github.com: `Basic base64("x-access-token:" + standIn)`.
  - Other hosts: `token ` + standIn.
- On `forward`, no `Authorization` is set.
- `InjectorConfigInput` gains `credentialStandIn`. `handleTransformRequest` receives it from hook state. If it is missing or fails `/^[\x21-\x7e]+$/`, every inject is refused and `spawnEgressChain` fails at `render`.
- `guardRequestReply` also rejects any non-CONNECT CONTINUE that has no `modified_request` or no header value (fault `reply-guard`). This closes the Q1 residual.
- Evidence: the `replace` code is in `secrets.go` at both tags, and the diff between them does not touch it. It decodes Basic. On the real binary it is `unverified` until the probe rows pass.
- Flip: a probe row fails. Then keep `inject` mode, and the iron adapter rejects any forward whose decoded, lowercased path matches `secretsPathRules`.
- Tests on the real binary:
  - Forward for `/repos/own/rep%6F/compare/other:main` and own `/blob/...`: no token.
  - Forward with the stand-in in the client's `Authorization`: no token.
  - Inject with no client `Authorization`: token present, in both formats.
  - Update the Q2 session row: an inject with only `Idempotency-Key` now succeeds, and the refusal moves to a forward case.

**E8: Ruled by CTO agent, 2026-12-26: treat `/repositories/<own id>` GET/HEAD as the own repository and inject - page 2 of every paginated own-repository read uses this address, and the mint already returns the id.**

- Field: `InterceptSession.repositoryIds?: ReadonlyArray<{ id: number; repository: string }>`. Handshake schema: a strict object array, max 64, with a positive safe-integer id.
- `spawnEgressChain` fills it after the mint, from `minted.repositories`, for both the config render and the handshake. The mint already precedes both.
- `createInterceptor` drops entries whose `repository` is not in `repositories`.
- `matchPolicy` returns `{ route: "repository-id"; id; crossRepository }` for the API host when segment 0 is exactly `repositories` and segment 1 matches `/^[1-9][0-9]{0,15}$/`.
  - Own id, GET/HEAD: inject, unless `crossRepository`, which forwards.
  - Other id, GET/HEAD: forward.
  - Any other method: `no-repository`, as today.
- Flip: GitHub changes the Link header form.
- Test: page 2 of `gh api --paginate` through the real chain; own id, foreign id, compare, PATCH and leading-zero id.

**E9: Ruled by CTO agent, 2026-12-26: option (b) - batch rule, blob host and client together; with any one missing, no file arrives and the named item is not delivered.**

- **Batch rule (own repository only):** POST github.com, tail `info/lfs/objects/batch`, no `?`. It injects as class `read`.
  - Content type: one `Content-Type`, `application/vnd.git-lfs+json` with optional `; charset=utf-8`.
  - Encoding: identity.
  - Body: a UTF-8 JSON object with no backslash byte and exactly one occurrence of `"operation"`. This stops duplicate-key tricks.
  - Keys: within `operation, transfers, ref, objects, hash_algo`.
  - Values: `operation === "download"`; `objects` an array of 1 to 1000 `{oid: 64 lowercase hex, size: non-negative integer}`; `ref` null, absent or `{name}`.
  - Wrong content type or encoding: `invalid-action`. Any other failure: `unclassified`.
- Upload, locks and off-allowlist batch stay refused.
- **Blob host:** `github-cloud.githubusercontent.com` joins the list in E12, uncredentialed and through the gateway. No container-firewall or `cron-egress-allowlist.txt` change.
- **Client:** apt `git-lfs` in the runner stage (trixie ships 3.6.1). In the same step, remove any `filter.*` from system and global git config and fail the build if one remains. `agent.gitconfig` stays identity-only.
- **Usage:** `git lfs pull` skips checkout when `filter.lfs.clean` is unset (`commands/pull.go:22`). The prompt therefore gives a one-command form, `git -c filter.lfs.clean="git-lfs clean -- %f" -c filter.lfs.smudge="git-lfs smudge -- %f" lfs pull` (`unverified`; the session row proves it). Never persist it.
- `.lfsconfig` naming another host stays denied by the sandbox.
- Flip: the session row cannot fetch a file without persistent filter config. Then use `git lfs fetch` plus `git lfs smudge`.
- Tests: the real git-lfs client writes one file through the chain; duplicate, escaped and capitalised `operation` keys are refused; upload is refused; the built image has no `filter.*`.

**E10: Ruled by CTO agent, 2026-12-26: add `release-assets.githubusercontent.com` to the same list, replacing CTO-6's deferral - one exact host, no credential, and I confirmed today that a public release download redirects there.**

- `objects`, `raw` and any wildcard stay out. The private asset redirect to the same host is `unverified`.
- Flip: GitHub moves the redirect host.
- Test: a public `releases/download` and `gh release download` each complete through the chain.

**E11: Ruled by CTO agent, 2026-12-26: replace CTO-8 - every refused session with a live plain forwarder and an installation gets today's uncredentialed network, except `web-off`; the test is "would the flag-off session have had GitHub access", not a list of stages.**

- In `cc-dispatcher.ts`: `uncredentialedGithubReads = webEgress !== undefined && !brokerLiveOptions && effectiveInstallationId !== null && (posture is admitted || (posture is refused && stage !== "web-off"))`.
- This covers `b1-refused`, `mint-failed`, `spawn-failed`, `repository-fork-network` and `flag-unreadable`. `scope-empty` without an installation stays closed, as today.
- Pass it through `buildAgentQueryOptions` to `buildAgentSandboxConfig`. `allowedDomains` becomes `[...ENTITLED_EGRESS_DOMAINS]`. Throw if it is combined with `brokerLiveHosts` or `allowGithubEgress`, or if `allowWebEgress` is absent.
- `NO_PROXY` stays `WEB_EGRESS_NO_PROXY`. No `codeload`, no token, no askpass and no stand-in.
- A chain that dies mid-session stays refused for that session.
- **OPERATOR SCOPE:** with the flag on and web access off, GitHub reads that work today stop. That was already ruled and I do not reopen it. I recommend keeping it, but show the operator the consequence.
- Flip: the CLO rules that a B-1 refusal must also close anonymous reads.
- Tests: one row per stage with exact domains and no credential in the env; a real public clone in the plain-forwarder posture.

**E12: Ruled by CTO agent, 2026-12-26: CTO-9 confirmed and in this PR - npm installs work today, and the list is being edited here anyway.**

- `BROKER_LIVE_UNCREDENTIALED_DOMAINS = ["registry.npmjs.org", ...GITHUB_ACTIONS_LOG_ACCOUNTS, ...BROKER_LIVE_BLOB_DOMAINS]`, where `BROKER_LIVE_BLOB_DOMAINS` holds exactly the E9 and E10 hosts.
- Live `allowedDomains = [...brokerLiveHosts, ...BROKER_LIVE_UNCREDENTIALED_DOMAINS]`. The `SandboxNetworkAccess` arm and `injectHosts` stay at four hosts.
- `cron-egress-firewall.test.sh` fails on these names anywhere under `server/`, comments included. Answer it this way:
  - Turn its single permit into a table of (file, literal) pairs and add the two hosts for `agent-runner-sandbox-config.ts`, first occurrence only.
  - Assert `BROKER_LIVE_BLOB_DOMAINS` equals exactly those two.
  - Leave the `ENTITLED` check and the GHCR deny unchanged. The security decision it asks for is E9, E10 and this row.
- Flip: none expected.
- Test: exact-set equality, `npm install` through the live chain, and a second use of either literal still red.

**E13: Ruled by CTO agent, 2026-12-26: adopt the proposed cut - on GET/HEAD `_method` refuses only in a key; a value cannot override a method, and keeping all three readings keeps encoded keys caught.**

- `isMethodOverrideQuery(query, method)`. For byte-exact GET or HEAD, replace `form.includes("_method")` with "some `[&;]` part whose text before the first `=` includes `_method`". Every other method keeps the current test.
- The three readings, the invisible-character pass, the `method`-after-punctuation rule, the override-named keys and the override headers are unchanged. The rule applies before inject and forward alike.
- Flip: evidence that GitHub honours a query override on GET.
- Tests:
  - Pass: `q=payment_method`, `ref=fix/request_method`, `path=app/payment_method.rb`.
  - Refuse: `_method=`, `x[_method]=`, `%5Fmethod=`, `payment_method=1`, `q=a%26_method%3DDELETE`, `q=a%3B_method%3Dx`, a double-encoded form and a zero-width split key.
  - POST with `_method` in a value is still refused.

**E14: Ruled by CTO agent, 2026-12-26: add nothing - the scrubbed child line already carries level, host, status and method, and the core audits only refusals.**

- Flip: the CLO requires a forward count.
- Test: a forward calls no audit sink, and the line's key set is unchanged.

**E15: Ruled by CTO agent, 2026-12-26: build and unit-test everything now, but merge only after #14436's pin is on `main`, this branch is rebased, and the measure workflow is green on the final head - path matching and `replace` look the same in both versions, but only the shipped binary proves it.**

- `premise-probe.mjs`: one row per E5 pattern and E7 case, the empty-paths behaviour, and the M1 upgrade case.
- `session-rows.ts`: public clone, own clone, mixed case, page 2, LFS, release asset, npm, own-repository web GET and foreign API read.
- Merge gate, both must succeed:
  - `! grep -qE 'mirror_tag \| .v0\.56\.0' apps/web-platform/infra/iron-proxy-image.provenance.md`
  - `[ "$(gh run list --workflow egress-chain-measure.yml --commit "$(git rev-parse HEAD)" --limit 1 --json conclusion --jq '.[0].conclusion')" = success ]`
- If the last commit did not trigger the workflow, run `gh workflow run egress-chain-measure.yml --ref <branch>` first.
- Flip: the operator accepts proof on v0.56.0 only.

**E16: Ruled by CTO agent, 2026-12-26: one PR (#14745), in ordered commits - the operator asked for one, and the CLO re-screens one surface.**

- Order: M1; E7, E5 and E6; E1-E4; E8; E13; E9, E10 and E12; E11; texts; ADR and C4.
- Flip: #14436 stalls. M1 and E13 can then ship alone, if the CLO agrees on E13.

**E17: Ruled by CTO agent, 2026-12-26: append a dated amendment to ADR-325, no new ADR; update C4 only for the new edges - the decision stays "injection is a property of the hop".**

- The amendment records the forward verdict, stand-in replacement as the primary control, path rules returning as the second control (superseding R13's row), the target-case exception, the two blob hosts and the refused-session posture.
- `model.c4`: injector to GitHub "uncredentialed reads", and sandbox to the blob hosts through the gateway. Regenerate `model.likec4.json`.
- Flip: none expected.

## What the forks missed

- **M1. WebSocket upgrade bypass (must fix here).**
  - In v0.56.0, `handleWebSocket` relays raw bytes without waiting for a 101, and dials with its own dialer instead of `upstream_proxy`. After one judged GET, the client can send further requests that the classifier never sees.
  - v0.65.0 waits for the 101 but still dials with its own dialer.
  - Ruling: `framingFault` refuses any request with an `Upgrade` header, or `upgrade` in `Connection`, as `invalid-action`/`framing`. No normal git, gh, curl or npm HTTPS request needs one.
  - Test: a core row and a probe row with a pipelined second request, zero upstream calls.
- **M2. Stale agent texts** would tell the agent not to run commands that now work:
  - `BROKER_LIVE_PROMPT_ADDENDUM`: other repositories, release files, LFS and logs "can't be reached".
  - `unclassified` read text and `method-override` read text.
  - `not-allowlisted` texts, which now fire only for writes and pushes.
  - `EGRESS_CHAIN_NOTICES.refused` and `refusedForkNetwork`, `GH_UNAVAILABLE_PROMPT_ADDENDUM` and `GH_FORK_NETWORK_PROMPT_ADDENDUM`, for E11 sessions.
  - Wording belongs to the CPO and copywriter.
- **M3. Partial mint readback.** The mint does not check that every requested repository came back. A missing one is a GitHub refusal, not a leak, so nothing changes here.
- **M4. Conformance harness.** `harness-iron-proxy.ts` must model `replace` mode, path matching on the decoded path, and keep-original on empty headers. Otherwise green rows prove nothing.

## Questions for the CLO

1. Does forwarding agent-chosen reads to GitHub without a credential, and without a per-request record beyond the scrubbed line, pass the C1/C2 re-screen?
2. Does E13 satisfy counsel condition C1? It lets through values the legacy decoder refused, while still refusing every key.
3. May `/repositories/<own id>` reads and the LFS download batch inject, as "injecting more"?
4. Is the stand-in acceptable in the injector's config file as the replacement key? It is non-secret and is sent upstream only if a path rule misses. Memo items 8 and 11 also need `repositoryIds` added to the handshake list.
5. Does a B-1 refusal, or a fork-network refusal, permit anonymous GitHub reads in that session (E11)?
6. Do the two blob hosts, npm and the Actions-log hosts need a line in the DPIA or the user-facing notices?
7. Does shipping git-lfs in the image need a licence notice entry?
