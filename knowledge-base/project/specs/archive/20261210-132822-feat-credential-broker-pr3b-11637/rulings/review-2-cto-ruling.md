# CTO rulings, batch 2, PR #13848 (2026-12-10)

Checked at HEAD e3521bb373 in the worktree. Constraints held: the PR ships dark, PR-3b2 (#13857, OPEN, checked with `gh issue view 13857`) does the iron-proxy wire measurement, and this fix round stays small. Five FIX-HERE, one REJECT with a comment, one filed issue. None of them changes a verdict's outcome, reason, hash or canonical text.

---

T1: Ruled by CTO agent, 2026-12-10: FIX-HERE, option (a). Every inject whose `body()` bytes are non-empty also carries `modified_request` - R6 made the stand-in guarantee on read bodies rest on "what is forwarded is what was scanned". R8 pinned that premise for writes only.

- **Change.** In `server/egress-adapters/iron-proxy/handler.ts`, case `"inject"`, replace `const write = verdict.class === "rest" || verdict.class === "git-push";` with
  `const always = verdict.class === "rest" || verdict.class === "git-push" || (await req.body()).bytes.length > 0;`
  and pass `always` to `withoutHeaders`. `body()` is memoized (F98), so this adds no second read. A GET with an empty body stays as it is today: no `modified_request` unless a stripped header is present.
- **Rows.** Add one handler row: an approved upload-pack POST (`class: "read"`) with a non-empty body carries `modified_request` whose `body` is byte-identical to `body()`. Keep a GET row with an empty body and no stripped header, which carries none.
- **Carry text.** In the plan's PR-3b2 carry list, change the "R8, the cap-sized round trip" bullet from "sent on every approved `rest` and `git-push` inject" to "sent on every approved `rest` and `git-push` inject and on every inject whose body is non-empty (upload-pack POSTs, T1)". Make the matching edit to the ADR-325 R8 sentence.
- **Rejected alternatives.**
  - (b) Measure only in PR-3b2. That leaves an unverified token-exfiltration premise open in code we already control, and the fix is one line.
  - Always send `modified_request` on every inject. That puts an empty-body rewrite on every GET, and iron-proxy's handling of that is unmeasured, for no security gain.
- **Dissent.** An upload-pack POST costs one more body copy. These bodies are usually a few KB of want/have lines and never exceed the 3 MiB cap. The ruling would flip only if PR-3b2 measured that iron-proxy forwards `modified_request.body` in some way other than byte for byte.

---

T2: Ruled by CTO agent, 2026-12-10: FIX-HERE. This amends the R1 constraint. With report-status and no side-band, send a plain report-status reply (no band byte). With side-band and no report-status, send the 403 text instead of band 3. The 403 is the only reply measured to leave the agent's tracking ref honest. With neither capability, keep the 403.

- **Evidence, run for this ruling** (real git 2.56.1, named remote `origin`, advertisement stripped of `report-status`/`report-status-v2`, scratch server `/tmp/claude-1000/s/778488425844/scratchpad/cto-t2/srv.py`):
  - Band-3 reply: `remote: needs approval` / `error: error in sideband demultiplexer` / `635d8a1..6236ce4  HEAD -> main`, exit 1. **The tracking ref advanced.**
  - 403 reply: `error: RPC failed; HTTP 403` / `Everything up-to-date`, exit 1. **The tracking ref was unchanged.**
  - The plain report-status shape is the agentnative seat's `srv2.py` measurement (`/var/tmp/review-13848-fr1-agentnative.md`, "srv2.py"). git printed `! [remote rejected] <sha> -> main (waiting for the workspace Owner's approval)`, exit 1.
  - An advanced tracking ref tells the agent that an unpushed commit is on the remote, and `git status` then shows no "ahead". An agent that cleans up a worktree it believes is pushed loses the user's work. That is user data, so the stricter option wins over showing the text.
- **Change.** `receivePackReply` in `server/credential-broker/git-reply.ts`. This also covers T4's ref-count bound, so the two land together:
  ```ts
  if (push === null || push.refs.length === 0) return fatal(PKT_MAX);          // unchanged: not parsed, git's defaults
  const caps = new Set(push.capabilities);
  const packetMax = caps.has("side-band-64k") ? PKT_MAX : caps.has("side-band") ? SIDE_BAND_MAX : 0;
  if (!(caps.has("report-status") || caps.has("report-status-v2"))) return null; // T2: 403; band 3 would advance the tracking ref
  const echo = push.refs.length <= VEND_PUSH_MAX_UPDATES && push.refs.every(isEchoableRef); // T4
  if (packetMax === 0 && !echo) return null;
  if (!echo) return fatal(packetMax);
  const status = /* unpack ok + ng lines + FLUSH, as today */;
  if (packetMax === 0) return reply(GIT_RECEIVE_PACK_RESULT, [status]);         // T2: plain report-status, no band byte
  return reply(GIT_RECEIVE_PACK_RESULT, [...bandFrames(2, textLine(text), packetMax), ...bandFrames(1, status, packetMax), FLUSH]);
  ```
  `VEND_PUSH_MAX_UPDATES` comes from `@/server/approval/canonical`, which the file already imports for `VEND_REF_MAX_BYTES`.
- **Header comment.** Rewrite the header's fallback sentences to match:
  - Report-status without side-band: a plain report-status reply. The deck text is not shown, only the short `ng` reason.
  - Side-band without report-status, or neither capability: null, so the 403 text. Any 200 reply there makes git assume success and advance the tracking ref, which was measured.
  - Not parsed: band 3, assuming git's defaults. Real git always asks for report-status, and the flag-off-mid-session real-git run left `origin/main` unchanged.
- **Rows** (`test/credential-broker/git-reply.test.ts`):
  - Report-status without side-band: the body is exactly `pkt("unpack ok\n") + pkt("ng <ref> <reason>\n")… + "0000"`, with no band byte.
  - Side-band without report-status: null.
  - Report-status-v2 without side-band: same as the first row.
  - Neither capability: null (already covered; keep it).
- **Rejected alternatives.**
  - The seat's proposal to keep band 3 for side-band without report-status. It shows the text, but the measured tracking-ref advance is a lie about where the user's work is.
  - Keeping R1's 403 for report-status without side-band. A 403 hides every word, and the plain reply was measured to show the reason.
- **Dissent.** Side-band without report-status now shows git's misleading `Everything up-to-date` line and no deck text. Real git never sends this capability set to GitHub. The unparsed path (`push === null`) still sends band 3, so a non-git client without report-status whose push could not be parsed would still see its tracking ref advance. That path assumes git's defaults by R1, and it stands.

---

T3: Ruled by CTO agent, 2026-12-10: FIX-HERE. `internalReply` takes the request's method and target and renders the git-protocol reply on the two git POST legs - a fault-path reply must not bring back the P1 symptom the core's own replies fixed.

- **Change** in `server/credential-broker/intercept.ts`:
  - Extract the leg test `run()` uses into one function so the two never disagree:
    `function gitLegOf(host: GithubInjectHost | null, method: string, requestTarget: string | null | undefined): GitLeg`. It returns `host === GITHUB_HOST && route ∈ {receive-pack, upload-pack} ? route : null`, using `parseRequestTarget` and `matchPolicy` as today.
  - `run()` sets `st.gitLeg = gitLegOf(host, st.method, req.requestTarget)`.
  - Change the signature to `export function internalReply(req: { host?: string | null; method?: string | null; requestTarget?: string | null }): BrokerReply`.
    - It computes `replyHost = injectHostOf(req.host)` and `gitLeg = typeof req.method === "string" ? gitLegOf(replyHost, req.method, req.requestTarget) : null`, with `push: null`.
    - A missing or unparseable field gives `gitLeg: null`, which is today's reply. This must hold because the catch branch can follow a `fromTransformRequest` throw.
  - In `handler.ts`, both call sites pass the raw wire fields of `msg.request` (host, method, request target, read defensively) rather than the translated request.
  - Update the handler's header comment, which mentions `internalReply(request.host)`.
- **Rows.** Add one handler row for each leg: a `decide()` rejection on `POST /<o>/<r>.git/git-receive-pack` replies `200 application/x-git-receive-pack-result` with the `internal` text on band 3. The upload-pack POST replies with `ERR`. Keep a GET info/refs row, which stays at 403 text/plain.
- **Rejected alternative.** Carrying this to PR-3b2. The function and its only caller are in this PR. The fix is about 8 lines, and PR-3b2's real-git run would only measure the bug again.
- **Dissent.** None. This path is unparsed, so it uses band 3, which is correct for real git (report-status is requested, and the measurement left the tracking ref unchanged).

---

T4: Ruled by CTO agent, 2026-12-10: FIX-HERE, all three parts. Set `FF_MAX_PACK_OBJECTS` to 10,000 and `FF_MAX_INFLATED_BYTES` to 16 MiB, and send a single band-3 message when a refused push has more than 100 updates. REJECT the parser early-stop - the bounds lose no correctness, because past a bound the result is `unknown`, which the card shows conservatively. The early-stop would add a parser error path to save at most about 0.46 s, which the 3 MiB cap already bounds.

- **Changes** in `server/credential-broker/fast-forward.ts`:
  - `FF_MAX_PACK_OBJECTS = 10_000`. At the measured 35 µs per object (fr1-perf P2-a) that is about 350 ms, against 1.7 s today.
  - `FF_MAX_INFLATED_BYTES = 16 * 1024 * 1024`, about 5× `VEND_BODY_CAP_BYTES`. One object can then allocate at most 16 MiB, against 64 MiB.
  - Update both doc comments: past either bound, every update is `unknown`.
- **Reply.** The over-100-update part is the `echo` condition in T2's code block: with side-band, more than `VEND_PUSH_MAX_UPDATES` refs gives `fatal(packetMax)` (one `remote:` line). Without side-band it gives null (403).
- **Rows** (deterministic only; never assert CPU time or wall time, because this host runs at load average ~88 and a timing row would be flaky):
  - `fast-forward.test.ts:250`: change `toBe(50_000)` to `toBe(10_000)`. Add a `FF_MAX_INFLATED_BYTES` pin at `16 * 1024 * 1024`.
  - A pack declaring `FF_MAX_PACK_OBJECTS + 1` empty blobs gives `indexPackCommits(...) === null` (the count check runs before any inflate). A pack of exactly `FF_MAX_PACK_OBJECTS` gives non-null.
  - A one-blob pack inflating to `FF_MAX_INFLATED_BYTES + 1` gives null. The constructed pack is small, because zeros compress.
  - `git-reply.test.ts`: a 101-ref push, with side-band and report-status, gives a body with no `ng ` line, one band-3 frame and a byte length under 1 KiB. A 100-ref push still lists 100 `ng` lines.
- **Rejected alternatives.**
  - Leaving 50,000 / 64 MiB. A repeatable 1.7 s of CPU per push stalls a serial per-session hook (P2-a).
  - Lowering to 5,000. That makes more ordinary imports show as possible force-pushes, for about 175 ms saved.
  - The parser early-stop (option b). It would add a new parser error and a mapping, and the `invalid-action` verdict is already correct and bounded.
- **Dissent.** A legitimate push of more than 10k objects, or more than 16 MiB inflated, in under 3 MiB (an initial import, a very compressible lockfile) shows on the card as a possible force-push. The ruling would flip if PR-3b2's or PR-4's dogfood saw ordinary agent pushes reach either bound.

---

T5: Ruled by CTO agent, 2026-12-10: REJECT eviction. Add a comment at `FF_CACHE_MAX` - the cache is bounded at 4,096 small entries (under about 2 MB per session), so it is not a leak. Evicting would make a retry's result depend on what was evicted. Of a push's updates, the ones that hit the cache skip their walks, so the misses walk with more of the shared `WalkBudget` (`pushFields` in `intercept.ts`, where all updates of one push spend one `budget`). A retry that partly hits could then compute `yes` where the first attempt computed `unknown`. The canonical hash changes, and an approved push meets a new card or `hash-divergence`. Without eviction, a push made after the cache is full misses on every key both times, so the retry is computed the same way as the first attempt.

- **Change.** Add one comment sentence on `FF_CACHE_MAX` in `intercept.ts`: "Never evicts by design: a partly evicted push would walk its misses with a larger shared budget on retry and could hash differently (T5); once full, new pushes are computed uncached on every attempt, identically."
- **No code change, no row.** "Accepted pushes refused `cap` still fill it" stays: it uses up cache slots, not correctness.
- **Rejected alternative.** Insertion-order eviction (the proposal), for the reason above.
- **Dissent.** A long session that made more than about 41 distinct 100-update pushes loses pinning for later pushes. Their `fast_forward` is still deterministic per attempt, but it is no longer pinned across a pack that git regenerates differently. The ruling would flip if dogfood showed sessions reaching 4,096 entries. The fix then would be a per-push all-or-nothing cache entry, not per-key eviction.

---

T6: Ruled by CTO agent, 2026-12-10: FIX-HERE. Re-check the latch on every path after `decideVend`'s await, and drop the dead `if (flagSeenOn)`. Keep R7's "audited exactly once" by handling `flag-off`/`off` first.

- **Why.** `write()` is reached only after `gate()` returned null, and the gate sets `flagSeenOn = true` on that path. So `if (flagSeenOn)` in `write()` is always true (simplicity is right). As written, a latch set during `decideVend` is not re-checked on the `pending` path or the `passOn` paths (quality is right), against the header's "After every await the latch is re-checked". Re-checking is the stricter option: a session that has died answers `session-restart-required`, not "still waiting".
- **Change** in `write()`, `intercept.ts`. Replace the block from `const d = await decideVend(...)` down to the `if (d.reason === "pending")` line with:
  ```ts
  const d = await decideVend({ ...deps, randomId: st.requestId }, session.binding, request);
  if (!d.allow && d.reason === "flag-off" && d.subreason === "off") {
    // CTO R7: decideVend audited flag-off / off; answered session-restart-required with no line of its own.
    latch ??= "flag-off";
    return passOn(st, "session-restart-required", latch, latch === "web-off" ? { webAccessSeenOn: webSeenOn } : undefined);
  }
  // F96, F21, T6: a latch set while decideVend ran refuses every other outcome; a consumed approval is named (it stays spent).
  if (latch) return latched(st, latch, d.allow ? d.approvalId : undefined);
  if (d.allow) return inject(c.class, d.approvalId);
  ```
  - The rest is unchanged. The existing `if (latch)` before `createVend` is now redundant but harmless: no await lies between the two checks. Remove it and point row 41d at the new check.
  - In the header comment, change "after `decideVend` (before `createVend`, row 41d, and before a write's `inject` …)" to "after `decideVend`, on every outcome (rows 41a, 41d, 41f)".
- **Row 41f.** The latch is set (flag observed off by a concurrent request) while `decideVend` resolves `pending`. Expect:
  - verdict `deny`, `session-restart-required`/`flag-off`, with no `approvalId`;
  - audits `[decideVend's pending line, the latched refusal line]`, the same two-line shape as row 41a.
- **Rejected alternatives.**
  - Doc-only: drop the condition and narrow the header to the points actually checked. That keeps a "pending, retry later" reply on a session that is already dead.
  - Hoisting the latch check above the `flag-off`/`off` branch. That would add a second audit line to row 16d's case and break R7's exactly-once.
- **Dissent.** Row 41f has two audit lines for one request (the vend decision and the refusal). That is the established 41a shape, not a new one.

---

T7: Ruled by CTO agent, 2026-12-10: KEEP the second walker in this PR and FILE a tracked issue. Do not carry it to PR-3b2 - the walkers are the guards' measuring instrument. Merging them changes edge semantics: `ts-import-graph` erases whole-clause type-only imports and fails closed through `GraphFs`, while `source-scan`'s `importClosure` takes `types` and `stopAt` over a `SourceReader`. The merge also touches three unrelated suites (`watchdog-dispatch-clock`, `execution-placement`, `dockerfile-vitest-version-pin`). That is not a small, correct fix-round change to a security PR. It is a test-infrastructure consolidation with its own regression risk, and it has nothing to do with the iron-proxy wire.

- **Instruction.** File one issue (no duplicate found: `gh issue list --search "import-graph walker"` returned `[]`):
  - **Title:** `test: consolidate import-graph walkers onto test/helpers/ts-import-graph.ts`
  - **Body:**
    - Add `followTypeEdges` and `stopAt` options to `walk`, with defaults that keep today's behaviour for the three existing consumers.
    - Port `test/approval/source-scan.ts` (`moduleEdges`, `resolveModuleFile`, `importClosure`) and `transport-boundary.test.ts` `runtimeClosure` onto it.
    - Plant the edge-form mutation rows (`import()`, `require`, `import type`, re-export, `import x = require`) once, beside the walker, and delete the copies in `run.test.ts` and transport-boundary rows 1 and 12.
    - Acceptance: every guard that used either walker still reds on each planted edge form. Cite fr1-simplicity S1. Label it as code-review debt; it does not block anything.
  - Then add a one-line `SOLEUR-DEBT:` marker that names the issue number at the top of the walker section of `source-scan.ts` (`export function importClosure`).
- **Rejected alternative.** Consolidating in this fix round (the proposal). It is about -85 lines, but it rewires the instrument the transport-boundary and census guards depend on, in the round meant to be small.
- **Dissent.** Two walkers coexist until the issue lands. A new edge form added to one walker would not reach the other. Mitigation: the issue's acceptance criterion, and the marker that points to it.

---

## Summary for the caller

| Item | Ruling | Files touched |
|---|---|---|
| T1 | FIX-HERE (a) | `server/egress-adapters/iron-proxy/handler.ts`, handler test, plan carry list R8 bullet, ADR-325 R8 sentence |
| T2 | FIX-HERE (amends R1) | `server/credential-broker/git-reply.ts` and its header, `git-reply.test.ts` |
| T3 | FIX-HERE | `intercept.ts` (`gitLegOf`, `internalReply` signature), `handler.ts` two call sites and header, handler tests |
| T4 | FIX-HERE (10k objects, 16 MiB, band 3 past 100 refs); parser early-stop REJECTED | `fast-forward.ts`, `fast-forward.test.ts`, `git-reply.ts` (with T2), `git-reply.test.ts` |
| T5 | REJECT eviction; comment only | `intercept.ts` `FF_CACHE_MAX` comment |
| T6 | FIX-HERE | `intercept.ts` `write()` and header, row 41f |
| T7 | KEEP and FILE an issue, plus a `SOLEUR-DEBT:` marker | new issue; `test/approval/source-scan.ts` marker |

Holds: none. technical: checked real git 2.56.1 against a 403 vs a band-3 receive-pack reply with report-status stripped, on a named remote: band 3 advanced `origin/main`, the 403 left it unchanged. ok, 2026-12-10.
