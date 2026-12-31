---
title: "feat: move the iron-proxy pin to our own build of upstream v0.67.0"
date: 2026-12-30
slug: feat-iron-proxy-repin-v067
type: feature
priority: high
domain: engineering
lane: cross-domain
branch: feat-one-shot-iron-proxy-repin-v067
issue: 14436
related_issues: [14436, 11637, 13946, 14829, 14892, 14893]
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat: move the iron-proxy pin to our own build of upstream v0.67.0

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed). There is no spec.md for this branch.

## Enhancement Summary

**Deepened on:** 2026-12-30. **Read by:** CTO agent (three rounds), CLO agent (three rounds), CPO agent, advisor consult, and reviewers for simplicity, architecture, TypeScript, flow, sharp edges, security, test design and
observability; one agent checked the claims against upstream's source at both commits. Nothing was built or run.

### Key Improvements

1. **Memory is measured first on the new binary.** By source, v0.67.0 keeps three copies of a request body while the request is open; today's pin keeps one. That is about 63 MiB more under the planned load, and about 58 MiB are free. If it does not fit and no step below helps, there is no re-pin.
2. **Three days pass** between upstream's release and the owner's go: not before 2027-01-02 06:31 UTC.
3. **The hook gets a stricter reply check,** because the new version no longer stops a long body by itself.
4. **A chain start is ready only when all four ports listen,** and the second attempt has a fixed order and fixed log fields.
5. **PR 2's holds stand in PR 2's own plan,** because PR 1's archive step would take them along.

### New Considerations Discovered

- The number of large requests one session can hold open has no limit, on either binary. That is a separate point for the flag-on list.
- Three rows as first written could not have shown their defect: the DELETE never leaves the hook, the server name was told apart by the wrong sign, and eleven held bodies do not prove that the copies exist.
- A hold record already stands on PR 1's branch. It must move before PR 1 can merge (Phase 3).

## Overview

The credential broker's injector is our own build of iron-proxy, today `v0.65.0-soleur.1`. This plan covers two pull requests that move it to
`v0.67.0-soleur.1`, built from the unmodified upstream commit `8c03328e7be5884f43b12afd72e83c7114ba8100` (the commit of tag v0.67.0).

- **PR 1, the recipe** (this branch). It adds the recipe, names it as `candidate`, and brings everything that does not need the new binary.
  The pin does not move, and nothing is published.
- **PR 2, the pin move** (branch `feat-iron-proxy-pin-v067`, opened as a draft). It moves the pin, brings the rows that only the new binary
  can pass, and renews the licence and legal records. The owner merges it by hand, after the image is published.

`FLAG_CREDENTIAL_BROKER` stays off everywhere, before and after both. Neither pull request switches anything on for a user.

**Why now.** The runbook lists the reasons to start a recipe. The one that applies: the owner set the first flag-on as the goal on 2026-12-30, and
no pin from before upstream v0.66.0 may be live with the flag on. The merge of PR 2 clears **one** blocker of the flag-on. The other open boxes of #13946 stay open, so it does not mean "ready".

**References.** `Ref #14436`, `Ref #11637`, `Ref #13946`. Never `Closes`: all three stay open after PR 2.

## Waits of the second pull request

PR 1 has no hold, so its `## Operator Holds` section below is empty on purpose. A hold binds the pull request whose plan carries it, and these acts can only happen after PR 1 has merged (CTO ruling Q8).
They go into PR 2's own plan, `knowledge-base/project/plans/2026-12-30-chore-iron-proxy-pin-v067-plan.md`, which is the **first commit on PR 2's branch**. It must never be on PR 1's branch: the archive step
moves every plan a branch adds, so PR 1 would archive PR 2's holds. Its frontmatter: `branch: feat-iron-proxy-pin-v067`, `issue: 14436`, `lane: cross-domain`, `brand_survival_threshold: single-user incident`, `requires_cpo_signoff: true`.
Its text: a pointer to this plan (Phases 3 to 5 and AC9 to AC24), the User-Brand Impact section, and these lines, copied exactly, with the digest filled in from the merged recipe:

```text
## Operator Holds

- Hold: Operator-authorizes: gh workflow run iron-proxy-image-mirror.yml --ref main -f mode=mirror -f index_digest=sha256:<INDEX_DIGEST of the merged recipe>
- Hold: Operator-reserved: the owner clicks the waiting `approve` job of the publishing run; no agent approves it
- Hold: Operator-authorizes: gh pr ready <number of PR 2>
- Hold: Operator-reserved: the owner merges this pull request by hand; auto-merge is never armed on it
```

1. **Publishing** needs the owner's own typed go that names the digest. A go for anything else does not cover it.
2. **The `approve` job** is clicked by the owner, never by an agent, although the session's login could do it.
3. **"Ready for review"** needs a second go. The merge hook refuses `gh pr ready` on a branch with a hold record until the owner's latest message is that go.
4. **The merge of PR 2** is done by the owner by hand. `gh pr merge` is never run on it: on this repository that command arms auto-merge.

Rules for both pull requests, with no go that could lift them here:

- `FLAG_CREDENTIAL_BROKER` stays off in dev and prd, and `credential-broker` has no override in Flagsmith.
- Nothing is posted to the upstream iron-proxy project: no issue, comment, pull request or link that shows up there.
- This repository is public. For findings still open in the pin, write counts only. No advisory id, no module name with a finding.
- Worktrees and branches of #14987, #14988, #14895 and `feat-14436-iron-proxy-repin` are not touched.

## Operator Holds

## Research Reconciliation: brief against the code

| Brief or runbook says | What is true | What the plan does |
|---|---|---|
| main is at `5d392dd76b` | main has one commit more, `65de5f3e34` (a host key, an ADR, the C4 model) | merge main before the C4 edits of PR 2 |
| upstream main is 1 commit ahead of v0.67.0 | 2 commits ahead. Both touch code we do not configure | no change: v0.67.0 is still the newest release |
| silent tunnel, dot segment and trailers are new | today's pin already does all three (read in upstream's source at both commits) | the three rows go into PR 1 and must pass on both binaries |
| a body over the cap "arrives whole" | only when the hook lets the request through. The hook still sees 3 MiB and one byte at most | the corrected texts say exactly that |
| port race: draw new ports and try again when the injector is gone | a retry alone would hide a badly drawn port. Exit code 0 means "a listener failed to start": a bad listen address gives 0 too (measured in PR-3b2) | the retry is allowed only for code 0 and costs at most one extra attempt; the likely cause is removed too |
| the start is ready when the tunnel port listens | a taken http, https or metrics port can surface only after arming | readiness asks for all four ports |
| the server name "asks the hook" today | at both commits the hook is not asked. Today the handshake completes and the injector answers 400 with its own line; the new version refuses the handshake with a TLS alert | the row judges by the alert; the runbook's sentence is corrected in PR 2 |
| the new version keeps 32 MiB more | about 63 MiB more at 11 held bodies: it also keeps the original body until the request ends | measured first, see Phase 2 item 1 |
| `injector-rss` is the memory bound | the 256 MiB budget is for hook and injector together, so `rss-budget` decides. Today 203,216 of 262,144 kB are in use | both rows get the load |
| the memo says the deny list is "the full egress deny set" less loopback | the code lists six IPv4 ranges | PR 1 makes the list full, and the memo gets a marker |
| only `mtls-failure` and `transform-error-status` change to 503 | true for what was read | any other red row on the new binary is a finding: stop and read, do not paste the new value |
| the owner still has to decide about the v0.56.0 copies | decided on 2026-12-30 (#14829): delete them once the new pin is live and checked, with a go that names the copies | PR 2 corrects the register; the deletion is a later step |

## Research Insights

**Premise validation** (read 2026-12-30, to be read again at every sync with main). #14436, #11637 and #13946 are open; #14883 and #15010 are merged. #14988 (open draft) edits `article-30-register.md`, `model.c4` and
`model.likec4.json`; #13557 (open draft) edits the provenance file and the pin test. PR 2 edits all of them. Tag v0.67.0 resolves to `8c03328e…` and is on upstream's main. `transform.proto`, `LICENSE` and the audit logger are
byte-identical between the two commits, and there is no NOTICE file. No open code-review issue names a file of this plan.

**Properties wanted.**

1. The binary in production is built from a reviewed release with no fixable critical, high or unknown finding.
2. An approved write reaches GitHub once, never twice.
3. One failed decision costs one request, not the session.
4. Nothing over the cap leaves, and no text says otherwise.
5. The chain fits its memory budget under the worst load the new version allows.
6. A name outside the list gets no connection.
7. A port taken by another process does not cost a session, and a real fault is never hidden.
8. The injector does not dial private or reserved addresses, in IPv4 or IPv6, except IPv4 loopback, where our forwarder is. For HTTPS this covers only the hop to the forwarder; the gateway checks the destination. Plain HTTP is refused by the hook.
9. Every record (pin, licences, legal texts, architecture) names what is live.

**Cut list.**

| Not built | Property | What covers it already |
|---|---|---|
| a new allowlist check for server names | 6 | the new binary has it; we only measure it |
| a guard that compares "Previous pin" with a recipe | 9 | one command in AC15 |
| a line or alert for a refused handshake | 9 | CLO ruling L1: no replacement record |
| the strip in the Cloudflare trial adapter | 2 | the verdict's shared list reaches it (CTO ruling Q7) |
| a third attempt, a new monitor, a new workflow | 7 | one attempt, the existing Sentry event and log line |

**Learnings that shaped this plan.**

- `knowledge-base/project/learnings/2026-12-30-a-runbook-row-that-prescribes-a-test-is-a-guard-and-mine-could-pass-with-the-defect-live.md`: each row below names what makes it red and has a control.
- `knowledge-base/project/learnings/workflow-issues/2026-12-11-gh-pr-merge-on-a-merge-queue-base-arms-auto-merge.md`: why `gh pr merge` is never run on PR 2.
- `knowledge-base/project/learnings/2026-10-04-a-flag-from-one-probe-gated-rows-that-needed-another-and-a-sha-does-not-survive-a-rebase.md`: the last measurement runs on the final head.
- `knowledge-base/project/learnings/2026-10-12-a-conflicted-pr-runs-no-suites-merge-dont-rebase-and-stage-before-the-ratchet-runs.md`: after a conflict, merge main into PR 2.
- `knowledge-base/project/learnings/2026-11-03-base-image-cve-bump-is-a-pin-census-not-a-digest-edit.md`: the pin has several copies; see the census in Phase 4.

**Research decision.** No outside research beyond the upstream source: the behaviour was read there and in our own code. The search for community plugins was
left out, because a pin move has nothing to install and the search would send project details outside.

**Rulings, word for word:** `knowledge-base/project/specs/feat-one-shot-iron-proxy-repin-v067/rulings/`. The table of decisions:
`knowledge-base/project/specs/feat-one-shot-iron-proxy-repin-v067/decision-challenges.md`. Where this plan is shorter than a ruling, the ruling decides.

## Stack Skills

`soleur:typescript-node` for `server/egress-chain.ts` and the tests. `soleur:nextjs-react` was detected, but no React file changes. No AI chat screen, no Mastra.

## Hypotheses

The words "503", "timeout" and "handshake" trigger the network checklist. This is not an outage: they name behaviour that the new version changes, all of it on loopback inside one container.

- **L3 firewall:** not verified, and not needed. No host is unreachable, and no fix here rests on a firewall rule.
- **L3 DNS and route:** not verified, and not needed. The chain's own listeners are on `127.0.0.1`.
- **L7 TLS and proxy:** verified by reading upstream's source at both commits. The server-name check and the 503 on a CONNECT are in the new version only. The rows of Phase 4 measure them.
- **Application:** one open cause, the port race of run 52500399762. That another process took the port is likely, not proven. The row `listen-port-taken` and the new `reason` word will show it.

## What each pull request carries

"Could land in PR 1" means: does not need the new binary. Row names are ours to change; the literal list `PINNED_ROWS` must hold each one.

| # | Item | Source | Carried by | Could it land in PR 1? |
|---|---|---|---|---|
| 1 | Recipe `v0.67.0-soleur.1.env`, `candidate` | runbook 1 | PR 1 | yes, required there |
| 2 | `x-idempotency-key` in `STRIPPED_HEADERS`, with tests | table, #333 | PR 1 | yes |
| 3 | Deny list with IPv6 ranges, in both places that hold it; row `deny-cidrs` | table, #348 | PR 1 | yes, today's version reads IPv6 ranges |
| 4 | Port race: safer port choice, readiness on all four ports, one narrow retry; rows `listen-port-taken` and `port-taken-once` | #13946, 8183077986 | PR 1 | yes |
| 5 | Row for a tunnel silent over 5 seconds, and the symptom in the runbook | #13946, 8193532345 | PR 1 | yes, today's pin does it too |
| 6 | Row for a dot-segment path, next to `g8-host-mismatch` | same | PR 1 | yes, same |
| 7 | Row for a response with trailers | same | PR 1 | yes, same |
| 8 | Session rows for a body over the cap (4 kinds, each with declared length and chunked) | table, #307 | PR 1 | yes, the hook refuses on both binaries |
| 9 | Load of 11 writes of 3 MiB in `injector-rss` and `rss-budget` | table, #333 | PR 1 for the load, PR 2 for the number that counts | the load yes; the 32 MiB replay copies exist only in the new binary |
| 10 | `mtls-failure` and `transform-error-status` expect 503 with `Retry-After` | table, #251 | PR 2 | no, red on today's pin |
| 11 | Session row: one failed hook call, chain stays alive | table, #251 | PR 2 | no, today's pin answers 403 |
| 12 | `body-cap-plus-one` expects every byte upstream | table, #307 | PR 2 | no, today's pin cuts |
| 13 | Texts that say the body is cut, and that the hook handles a wrong server name; ADR-325 amendment | table, #307 | PR 2 | no, they are true until then |
| 14 | `X-Idempotency-Key` row and its probe control | table, #333 | PR 2 | no, today's pin never repeats, so the control cannot show two |
| 15 | `REFUSED_STREAM` row | table, #333 | PR 2 | no, it records the new behaviour |
| 16 | Server-name row | table, #348 | PR 2 | no, today's pin completes the handshake and answers 400 |
| 17 | CLO wording for the refusal without a record | table, #348; 8212157880 | PR 2 (memo), then the next notice version | no, false until then |
| 18 | Pin, fetch script, Dockerfile, `MEASURED`, "Previous pin", "Source" | runbook 2 | PR 2 | no |
| 19 | Licence notices, dependency review, proto header | runbook 2 | PR 2 | no, made from the new binary and the new pin |
| 21 | Stricter reply check in the hook (body equal to what the hook read) | security review, CTO ruling 4 | PR 1 | yes |
| 20 | Runbook: "Undo", the emptied table, the flag-on list | runbook 2 and 4 | PR 2 | no |

## Implementation Phases

### Phase 1 (PR 1): recipe

1. New `apps/web-platform/infra/iron-proxy-build/v0.67.0-soleur.1.env`, copied from the newest recipe: `SOURCE_COMMIT` and `BASE_TAG_COMMIT` =
   `8c03328e7be5884f43b12afd72e83c7114ba8100`, `SOURCE_EPOCH=1798610502`, `BASE_TAG=v0.67.0`, Go 1.27.5 and the distroless base at their newest digests,
   `BUILDKIT_IMAGE` as in the mirror workflow. The commit is the tag itself. The script's checks accept that: git counts a commit as its own ancestor.
2. The parent session builds and scans in parallel. Its values for `BINARY_SHA256` and `INDEX_DIGEST` go into the file only after the plain and the `--rehearse` build agree and
   the scan reads 0 fixable critical, high and unknown. A line `IRON_PROXY_BUILD_NOTE` means the digest was not checked: build again.
3. `candidate` in `iron-proxy-image.provenance.md` becomes `v0.67.0-soleur.1`. `digest`, `mirror_tag` and `binary_sha256` do not change.
4. This is the first commit. If a later item of PR 1 stays red for a reason that is not quick to fix, that item moves to its own pull request, and the recipe goes on. PR 2's memory run on the new binary is never moved out this way.
5. Stay on v0.67.0 when upstream publishes a newer release. Move only if v0.67.0 has a finding that blocks, or if the newer one removes the extra body copies and v0.67.0 fails the memory rows. A newer release needs its own review and its own three days.

### Phase 2 (PR 1): what does not need the new binary

Order: recipe, memory loads, then at once the pin change on PR 2's draft to read the two memory rows on the **new** binary (Phase 3 step 1), then the port observation, then the rest. The first two decide whether there is a re-pin at all. For each item, write the test first and see it red. Numbers and lists of red runs go into
`knowledge-base/project/specs/feat-one-shot-iron-proxy-repin-v067/measurements.md`; ship writes the pull request text anew, so a record only there would be lost.

1. **Memory.** `injector-rss` and `rss-budget` also send 11 writes of 3,050,402 bytes with declared length at once (11 of exactly 3 MiB would leave the last one outside the 32 MiB of kept copies). The upstream holds every reply until all have arrived; it releases after 25 seconds at the latest and
   then reports "held N of 11", so a slow runner does not read as over budget. Fewer than 11 held at once is a failure. In `injector-rss` the stub hook returns the body in its reply, as our hook does; without it one copy is missing. The session load is `POST https://github.com/other/pub.git/git-upload-pack` with
   git's request content type; the hook does not parse that body, and up to exactly 3 MiB passes. Each row reports the sha256 of the binary, bodies sent, size, the highest number held at once, statuses, `VmHWM` of each process (idle, before, after), the sum, the budget and the headroom.
   `injector-rss` also reports the live heap while all are held (`GODEBUG=gctrace=1` as a literal, in the probe only, never a pass condition). If it does not grow by the expected copies on the new binary, explain that before the row counts. If the headroom is smaller than the spread between recorded runs, treat it as over budget. `rss-budget` stays last in `MAIN_ROWS`.
   PR 1's run decides for the old binary. The run on the new binary decides for the re-pin. **If it is over budget** (CTO ruling 1, third round, which replaces the order in Q4):
   - `GOMEMLIMIT` in `INJECTOR_ENV` (`server/egress-adapters/iron-proxy/main.ts`), only if the live heap fits under it;
   - three chains at once instead of four, with the budget derived again (1024 / 3 = 341 MiB) and `GOMEMLIMIT` set from it. CPO ruling first;
   - a lower body cap. CPO ruling first;
   - none fits: **no re-pin.** Keep today's pin and the flag off, and tell the owner. (The CTO also named a report to upstream. The owner's rule "post nothing upstream" stands, so there is none.)

   **Replaced 2026-12-30 by the CTO agent's fourth ruling:** both binaries were over 256 MiB. PR 1 carries `GOMEMLIMIT` (64 MiB, since the fifth ruling 128 MiB), `GOGC=50`, `choom -n 1000` and two chains at once, so the budget is 512 MiB for the sum and 256 MiB for the injector alone. PR 3 brings a hard limit for each chain before the switch-on.

   Never raise the bound without a new derivation, send less, stagger, read `VmRSS` instead, or run again until green.
2. **`x-idempotency-key`** joins `STRIPPED_HEADERS` in `server/credential-broker/classify.ts`. `intercept.ts` uses the constant and needs no edit. The copies of the list follow:
   `test/credential-broker/classify.test.ts` (two exact lists), `intercept.test.ts`, `conformance/cases.ts` (two exact lists, and a row beside 23c in mixed case; rows 55j and 56h must also **send** the header, because only headers that were sent are listed),
   and `FORWARD_STRIPPED` in `test/infra/egress-chain/session-rows.ts`. The probe's own list in `premise-probe.mjs` stays as it is, on purpose: item 14 needs a hook that leaves the header in.
3. **Deny list.** `UPSTREAM_DENY_CIDRS` becomes every row of `infra/egress-deny-cidrs.txt` except `127.0.0.0/8` (the injector dials our forwarder there) and `::ffff:0:0/96` (it can never
   match, because the injector unmaps addresses first): 27 entries instead of 6. A unit test compares the constant with the whole file. The probe row `deny-cidrs` proves one IPv4, one IPv6 and one mapped address (`[::ffff:10.0.0.1]`)
   with the binary, with the control on `[::1]`; the probe reads the file instead of its own two entries. `test/infra/egress-chain/memory-peak-container.mjs` holds the same six ranges a second time: it reads
   `/opt/soleur/host-scripts/egress-deny-cidrs.txt` in the runner image and fails if the file is missing or empty. **Do not edit `egress-deny-cidrs.txt` itself,** not even a comment: Terraform hashes it for the hosts. The comment above the constant says that the forwarder is the only address dialled; correct it (plain HTTP would be dialled directly, and only the hook refuses it).
4. **Port race.** In `server/egress-chain.ts` (CTO rulings Q2 and A to G):
   - **First an observation, before any code:** the probe row `listen-port-taken` holds each of the four ports in turn and records exit code, signal and time, with the bind error for the held port in the injector's log and a control in which no port is held and the process stays up. If one port gives anything but a clean exit with code 0, the condition below is ruled again. PR 2 repeats the row on the new binary.
   - Ports are drawn at random from 20000 to 32767, below the range Linux hands out by itself, and test-bound; a taken port draws again, a bounded number of times. No shared set of ports.
   - Readiness asks that the injector owns the listening socket on **all four** ports, not only the tunnel's. After the probe answer and before the forwarder is armed, `injectorGone` is read once more.
   - A second attempt runs only if the injector ended with code 0 and no signal, before its first probe has passed, with the hook alive, the chain not disposed, and at least 3 seconds left. The 10-second deadline is set once; the first probe keeps its own 5 seconds.
   - One attempt is a function that takes the runtime object as a parameter. The object is never reassigned, because the exit handler of the old hook closes over it.
   - Order between the attempts: with the old runtime still registered, close the channel, clear the probe waiters without waking them, kill the group (`releaseRuntime` would revoke the token and delete the directory, so it is not used); wait up to 1 second for the group to be gone;
     check for a dispose; draw four ports that differ from the first four; check again; then in one tick swap the runtime, move token and expiry (the old token field becomes null), delete the config file and `hook.sock`, write the config, spawn. Directory, CA, certificates, token and credentials stay.
     If the old group is not gone after 1 second, there is no second attempt.
   - One warn line per case: `spawn-retry` when it worked, `spawn-step-failed` when it did not. Its fields:

     | Case | `attempts` | `reason` |
     |---|---|---|
     | first attempt, before a hook has started (`chain-cap`, `root`, `tmpfs`, `certs`, `mint`, `render`) | absent | absent |
     | a hook has started, or it is attempt 2 (any step) | 1 or 2 | the first cause seen, if there is one |
     | the attempt that failed decides the word; attempt 1's cause is never repeated for attempt 2 | | |
     | the injector ended | yes | `injector-exit-zero`, `injector-exit-error` (also when code and signal are both unknown) or `injector-signal`, at the arm step too |
     | the injector never started, the hook ended or its channel broke, time ran out | yes | `injector-spawn`, `hook-gone`, `timeout` |
     | arming refused, or the route latched, with the injector alive | yes | absent |

   - SIGTERM and SIGINT to the injector also give code 0; that is an accepted cause. An exit after the deadline reads `timeout`. All rows of Guard 3 are unit tests; the session row only proves that the real binary's exit starts the retry. The fake in `egress-chain.test.ts` needs four listeners, each missing or owned by another process, a delayed kill, a kill that never completes, a behaviour per attempt, and an exit notice with code and signal. Without them a start before the old group is gone stays green. Two tests are conditions of the CLO: the old group is gone before the second start, and the exact fields.
   - Session row `port-taken-once`, twice: the harness holds the tunnel port, then the metrics port. The chain must go live each time. It records the time to the exit and to the end of the old group; too little time left or a group that stays is reported as `error`, still red.
   - The header comment of `egress-chain.ts` and the test case "the injector exits 0 on a fatal start" say that an exit code decides nothing; both change. `credential-broker-alerts.md` gains `spawn-retry` with its Better Stack query, the two fields, and what each word means. It says that `injector-exit-zero` with `attempts: 1` before the arm step means that no second start was made (under 3 seconds left, or the old group was not gone after 1 second; the line does not say which), and that `hook-gone` covers a hook exit and a broken channel.
5. **Rows on both binaries.**
   - Silent tunnel: the clock starts before the CONNECT is sent; the CONNECT gets 200; the injector closes after 5 to 10 seconds; the chain stays live. The client's own limit is 20 seconds and is reported as `client-gave-up`. Control: the whole ClientHello at 2 seconds, and the request ends with 200.
   - Dot segment: `/repos/o/x/../r` and the same with `%2e%2e`, sent as typed, over HTTP/1.1 and HTTP/2, with the version that was really used checked: 400, no decision by the hook (`flagReads` is 0), no upstream request. Control: the cleaned path gets 200.
   - Trailers: `Trailer` announced, no `Content-Length`, whole body, the trailer's value arrives.
   - Bodies over the cap: REST write, GraphQL, `git fetch`, forwarded read, each with declared length and chunked over forced HTTP/1.1; no upstream request, reason `body-too-large`. REST (64 KiB) and GraphQL (16 KiB) have caps of their own with the same reason, so only the last two prove the 3 MiB cap.
   - `scrub` in `session-rows.ts` also covers the base64 forms of the credentials, and both error lines go through it.
   **And one check in the hook** (CTO ruling 4, third round): `guardRequestReply` in `server/egress-adapters/iron-proxy/hook-service.ts` refuses with `reply-guard` every CONTINUE, except an admitted CONNECT, when the incoming body is longer than `VEND_BODY_CAP_BYTES`, when today's equality check for GraphQL fails,
   or when, for any other request, the reply's body is not byte for byte the incoming one (missing counts as empty). Today's pin stops a long body by itself; the new one would send the unread rest if a reply carried no body.
6. **Legal records of PR 1,** in the CLO's words (`rulings/clo-2026-12-30.md`, second ruling, replaced in part by the fourth and fifth, and the third for the memo section 3 marker): markers in DPIA memo section 3 (deny list), section 15 item 4 (log fields) and section 18 item 1 (header), the frontmatter key, the addendum in the PR-3e audit, and pointers in six other audits. No notice edit: the next version adds the header, the line and the two fields, and #13946 gets those texts when PR 1 merges.
7. **Time.** The session suite took 198 seconds of 480. About 40 more are expected. Correct the comment in `egress-chain-measure.yml` with the measured numbers. Never raise the 480, and never run rows in parallel; if a run comes close, make rows faster or split them.

### Phase 3: publish, with PR 2 open as a draft

1. **Early, right after PR 1's recipe and memory loads are pushed:** create `feat-iron-proxy-pin-v067` from that head. First commit: PR 2's own plan with the holds. Open the draft, record the hold with `session-state.sh record_hold` (ruling Q8), then the pin copies (Phase 4 item 1). Read only `injector-rss` and `rss-budget` there; other red rows are expected.
   If they pass, go on with PR 1 and Phase 4. If not, follow Phase 2 item 1. The three measurement jobs rebuild the binary, so they can be green before publishing. `release-fetch-preflight` is **red until the image is published**; the PR text says so, so nobody "fixes" it.
2. PR 1 archives its plan, then gets its last measurement and the CLO's read, and merges by the normal route. Watch its release and `apply-web-platform-infra.yml` (any file under `infra/` starts it; the plan must show no change from this pull request). Put the CLO's texts for the next notice version on #13946, and the open point that one session can hold any number of large requests open.
3. **Once, right after PR 1 merges and before any review or CLO read of PR 2:** `git rebase --onto origin/main <the last PR 1 commit that this branch contains>`, push with `--force-with-lease`, and check that the diff holds only PR 2's files. PR 1 is squashed, so merging main would conflict in every
   line that both change, and a conflicted pull request runs no suites. From then on only merges of main. Only runs after this step count.
4. The CLO reads the licences of the new binary **before** the owner is asked, because the signature's public log entry is permanent.
   **Three days** (CTO ruling 2, third round): the go is asked for not before 2027-01-02 06:31 UTC, three days after upstream published v0.67.0 (`gh release view`: 2026-12-30T06:31:01Z), and the same age holds for every module version that `go.mod` changes. A scan finds known faults, not a hostile release. In that time the whole diff between the two commits is read
   (67 files, `go.mod` and `go.sum` included) and recorded with the names of new and changed modules; findings as counts only. The one exception is the CTO's sixth ruling: the flag was on, and it waives the age only.
5. Runbook section 3: check the approval environment, do the deletion check, then ask the owner in plain words with the digest and the link to the green `rehearse` run. After the typed go, dispatch `mode=mirror`; the owner clicks.
   If the run is not green, follow the table in runbook section 3; PR 2 stays a draft. A changed recipe or digest needs the next `-soleur.N`, a new go, and AC9 to AC13 again.
6. At least 3 hours later, `mode=verify-candidate` must read `targets=2 signed=2`. Run ids go to #14436 and the provenance file.
7. From the publishing run to the merge of PR 2, no BuildKit rotation may merge. An open one does not block; tell its author's session.
8. **A new finding that blocks, in this window:** the next recipe replaces `candidate`; licence read, go, publish and verify start again. "Previous pin" stays `v0.65.0-soleur.1`.

**The hold record today** (`read_hold`, 2026-12-30): the parent session has recorded the hold on PR 1's branch, with the text for publishing and the re-pin merge. The merge hook therefore also refuses to let an agent mark PR 1 as ready or merge it.
PR 1 is not what the owner reserved. Before PR 1 is marked as ready, the session that owns the record writes it for `feat-iron-proxy-pin-v067` and has the owner confirm that the one on PR 1's branch may be lifted. No agent lifts it on its own.

### Phase 4 (PR 2): the pin and its rows

1. **Pin census.** `iron-proxy-image.provenance.md` (`digest`, `mirror_tag`, `binary_sha256`, `candidate` to `none`, "Previous pin", "Source", publishing record), `fetch-iron-proxy-binary.sh` (three constants), `Dockerfile` (one sha256), `MEASURED`,
   the header of `transform.proto`, `model.c4`. "Previous pin" becomes `v0.65.0-soleur.1`, `sha256:cb10f1e952dfcf602a14f051fc3b49506d57eb05ba4395f5956e77851b099eec`, `bbb2bf42d865da33247276affc28f525f15060d61a1d1f195aa4f27b07257dc1`; the row `previous_upstream_image` goes, and the v0.56.0 rows stay as history below. Two sections speak of "the previous pin" and mean v0.56.0 ("A-5 record of the previous pin", "How the previous pin's sha256 was derived"): they get the literal values. The publishing record of v0.65.0-soleur.1 stays as history beside the new one.
   Digest, sha256, tag, recipe name and Dockerfile move in **one commit**; the pin test stays red until `MEASURED` and the notices follow.
2. **503 on CONNECT.** `mtls-failure` and `transform-error-status` expect 503 on the CONNECT with `Retry-After` and still no upstream request (`connectStatus` 503 and no inner status); the inner request of `transform-error-status` stays 502. The comment above them changes too.
3. **One failed hook call.** A small TCP relay in the harness stands between the forwarder and the tunnel listener. For one CONNECT it adds a header with the byte `0xFF`, which the injector cannot encode for the hook. Order: relay adds a valid header: 200. Poisoned: 503, `Retry-After: 1`, the injector's own body, nothing upstream. Next request: 200. Red if the
   answer is the dead-chain text, the chain is not live with the same generation, or the notice hook returns any text. That Go accepts the byte and protobuf refuses it was read in the source, not run; if either is wrong, the row reads 200 and is red. The relay stands after the forwarder, which writes a new CONNECT head, and writes the raw byte: a JavaScript string written as UTF-8 would be valid. It records counts and statuses, never a request head, because that holds the router credential. No product text changes.
4. **No approved write twice.** New stub `test/infra/egress-chain/replay-upstream.mjs`: TLS, HTTP/1.1 only, idle connections never closed by the stub; on each connection it answers request 1, reads request 2 whole and closes before any reply byte. It records connection and position. Session row, on its own chain, a new connection opened first for each case, with an HTTP/1.1 client:
   an approved POST with a body, and an empty `git-upload-pack` POST, both with the header. One arrives of each, and it was request 2 or later on its connection. (A DELETE never leaves our hook, so it would prove nothing.)
   Controls: a GET through the same session sequence: two arrive. Probe row `replay-key-passes`, same stub, a hook that leaves the header in: a POST and a DELETE, two of each arrive.
5. **`REFUSED_STREAM`:** a new path on the existing stub, with an approved POST with a body, counted when the stream opens: two streams, only the second processed, one hook decision, one approval used. Control with the same POST: `INTERNAL_ERROR`, one stream.
6. **Server name:** a probe row. One client function in which only the name changes, with certificate checks off on the client, so that only the server can refuse. A name outside all four hosts: CONNECT 200, then a TLS alert from the server, nothing upstream. An allowed name: completes and gets 200. Hook calls are reported, not judged. The runbook's sentence on today's behaviour is wrong and is corrected.
7. **`body-cap-plus-one`:** every byte arrives upstream. Then correct every text that says the injector cuts the body: its note, `proto.ts`, `translate.ts`, the header of `conformance/harness-iron-proxy.ts`, header and one title in `translate.test.ts`, and ADR-325, in these terms: the hook sees at most the cap and one byte; the rest is sent on only if the hook lets the request through **without returning a body**; ours refuses.
8. **Any other red row on the new binary is a finding.** Read upstream's source for it before changing an expectation.
9. **Licences.** Module list from the new binary (`go version -m`), each licence from the module at that version, base packages, the prebuilt files inside modules. The CLO's stop list is ruling L4. The notices file keeps the texts for both builds under the CLO's heading.
10. **Runbook.** "Undo" now goes back to `v0.65.0-soleur.1`: it takes back the pin copies, the proto header and the row expectations of PR 2; the strip, the deny list, the port fix and `require_tls` stay. That pin is older than upstream v0.66.0, so it may never be live with the flag on. The table "What the next re-pin must carry" is emptied, with a line saying which pull request carried it; the flag-on list marks the new pin and the owner's decision on the old copies. Section 4 says "Rebase"; it becomes the one rebase of Phase 3 step 3 and merges after it.
    "Undo" also names `MEASURED` and `types.test.ts`. Nobody has tried that section yet: rehearse it in a scratch worktree on PR 2's head, run the pin test and `types.test.ts` there, and write the section from that run.
11. **Architecture:** see "Architecture Decision (ADR/C4)".
12. **Legal records of PR 2,** in the CLO's words (rulings L1, L3, L5, L6; the third ruling replaces the texts of L1 and memo section 21): the marker on refusals that leave no record under memo section 20 item 4 (d), the new memo section 21 with its frontmatter key, PA-44 (c) and (f), the same marker at memo section 20 item 7, the new version in the French counsel pack, the PR-3e addendum
    and the pointers. The L1 sentence goes onto #13946 **before** the merge (condition N8).
13. New files and `session-rows.ts` never contain the word "iron-proxy", the digest or the sha256: Guard 3 of the pin test allows those only in listed files. Write "the injector".

### Phase 5 (PR 2): finish and hand over

In this order (CLO ruling L3):

1. Image published and verified; its run ids recorded. Review findings fixed. The hold evaluator read. PR 2's plan archived. Main merged in.
2. All jobs of `egress-chain-measure.yml` green on that head, no row skipped. `MEASURED.run` names this run.
3. The CLO reads the whole pull request at that head and writes the new audit file; the audit commit follows. The audit lists conditions N1 to N8.
4. The owner's second go, for `gh pr ready`. All required checks green.
5. On the merge day: a new measurement on the final head, a new watcher run on the branch, and the readings R1 to R5 in **one comment**, which also names the final run and says "valid for a merge on <UTC date> at head <sha>". This run id goes into the comment only, because writing it into a file would change the head again.
6. The agent stops. The owner merges. On another day or another head, step 5 is repeated. A merge of main that conflicts in a file named by R5 goes back to step 2.

### After the merge of PR 2

Watch the first release that contains the merge for the new sha256; run the watcher on `main` and expect `status=ok`; the CLO adds the dated line in the PR-3e audit. If the release stops: `stage=pull` goes to "A lost copy of the pin" in the runbook. `stage=verify`, `stage=sha256` and `stage=extract` follow their rows in `credential-broker-alerts.md` before any re-run, and "Possible tamper" if those do not clear them. `stage=setup` and `stage=login` follow their rows there and are not undone.
A failure after the fetch that this pin caused is undone by a pull request of the "Undo" section, merged by the owner. Then, each on its own:

- the next notice version (`b11-v5`) with the CLO's sentences. It must merge **after** PR 2, because the text is false on today's pin. Tracked on #13946, blocks any flag-on. If the pin is ever undone after that, the text must be corrected too;
- the deletion of the v0.56.0 copies, on the owner's go that names them, asked for within 30 days (#14829);
- the B-2 measurement, which must be made on the new digest (#13946).

## Files to Create

PR 1:

- `apps/web-platform/infra/iron-proxy-build/v0.67.0-soleur.1.env`
- `knowledge-base/project/specs/feat-one-shot-iron-proxy-repin-v067/` (`decision-challenges.md`, `tasks.md`, `measurements.md`, `rulings/`)

PR 2:

- `knowledge-base/project/plans/2026-12-30-chore-iron-proxy-pin-v067-plan.md` (first commit)
- `apps/web-platform/test/infra/egress-chain/replay-upstream.mjs`
- `knowledge-base/legal/audits/2026-12-counsel-review-14436-repin-v067.md` (the CLO writes it; the month is that of the read)

## Files to Edit

PR 1:

- `apps/web-platform/infra/iron-proxy-image.provenance.md` (`candidate` only)
- `apps/web-platform/server/credential-broker/classify.ts`
- `apps/web-platform/server/egress-chain.ts`
- `apps/web-platform/server/egress-adapters/iron-proxy/hook-service.ts`, `apps/web-platform/test/egress-adapters/iron-proxy/hook-service.test.ts`
- `apps/web-platform/server/egress-adapters/iron-proxy/main.ts` and `apps/web-platform/test/egress-adapters/iron-proxy/spawn-constants.test.ts` (only if the memory fallback is needed; the test pins `INJECTOR_ENV` to `PATH`)
- `apps/web-platform/test/credential-broker/classify.test.ts`, `apps/web-platform/test/credential-broker/intercept.test.ts`, `apps/web-platform/test/credential-broker/conformance/cases.ts`
- `apps/web-platform/test/egress-chain.test.ts`
- `apps/web-platform/test/infra/egress-chain/session-rows.ts`, `apps/web-platform/test/infra/egress-chain/premise-probe.mjs`, `apps/web-platform/test/infra/egress-chain/memory-peak-container.mjs`
- `.github/workflows/egress-chain-measure.yml` (comment; paths gain `apps/web-platform/infra/egress-deny-cidrs.txt`, which the probe now reads)
- `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md`
- `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`
- `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`, `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3e.md`, and the pointers in `2026-12-counsel-review-` + `11637-pr3b2.md`, `11637-pr3c.md`, `14436-repin.md`, `14892-pr1.md`, `14892-pr4.md`, `14893-phase1.md`

PR 2:

- `apps/web-platform/infra/iron-proxy-image.provenance.md`, `apps/web-platform/infra/fetch-iron-proxy-binary.sh`, `apps/web-platform/Dockerfile`
- `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts`, `apps/web-platform/test/egress-adapters/iron-proxy/types.test.ts` (sha256 of the vendored file, which changes with its header)
- `apps/web-platform/server/egress-adapters/iron-proxy/transform.proto`, `proto.ts`, `translate.ts`, and `main.ts` with `spawn-constants.test.ts` (only if the new binary needs the memory fallback)
- `apps/web-platform/test/credential-broker/conformance/harness-iron-proxy.ts`, `apps/web-platform/test/egress-adapters/iron-proxy/translate.test.ts` (the word "cut")
- `apps/web-platform/test/infra/egress-chain/premise-probe.mjs`, `session-rows.ts`, and `.github/workflows/egress-chain-measure.yml` (row counts in the comment; paths gain `apps/web-platform/server/egress-chain-notice-hook.ts`, which the failed-call row uses)
- `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md`, `knowledge-base/legal/notices/injector-linked-modules-mit.md`
- `knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`, `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md`
- `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`, `knowledge-base/engineering/architecture/diagrams/model.c4`, `knowledge-base/engineering/architecture/diagrams/model.likec4.json`
- `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`, `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3e.md`, `knowledge-base/legal/article-30-register.md` (PA-44), `knowledge-base/legal/audits/2026-12-26-d7-02b-french-counsel-retention-pack.md`, and the audits whose triggers the read finds

The pipeline itself also writes `knowledge-base/INDEX.md` and `session-state.md`. Not edited: `watcher` tests (they take the newest recipe by themselves) and `cf-sandbox-trial/`.

## Open Code-Review Overlap

None. The 200 newest open `code-review` issues were searched for 14 of the file names above on 2026-12-30.

## User-Brand Impact

- **If this lands broken, the user experiences:** a web-platform release that stops at "Fetch and verify the egress injector binary", so fixes stop reaching `app.soleur.ai`. Only PR 2 can cause that.
  Later, with the flag on: one approved comment, issue or pull request that GitHub creates twice; a session whose GitHub access is gone after one hiccup; GitHub access lost in every session on the
  server, when the memory budget is broken; or GitHub errors nobody explains, because the injector's own refusals (dot segment, silent tunnel, wrong server name, one failed hook call) give the agent no reason.
  Also (the first two are ruled in `decision-challenges.md`): every conversation on the server ends, when one session holds many large bodies open and the shared container runs out of memory (hard limit before the switch-on);
  a third conversation gets no GitHub access, while two others hold both chains, one of them perhaps only waiting for its owner (accepted for the first switch-on);
  a comment, issue or pull request appears twice, when GitHub accepted it, the answer was lost and a second approval repeats it. Each approval covers one request, so only a person who approves again can cause it.
- **If this leaks, the user's workflow is exposed via:** the injector binary in the production image. Once the flag is on, it reads the user's GitHub traffic, private code included, and adds the user's GitHub
  credential to requests. A tampered or wrongly built one could hand both to someone else.
- **Brand-survival threshold:** single-user incident
- **Why this threshold with the flag off:** the binary ships in the production image and is meant to handle a user's credential. One bad build is enough.

The CPO agent signed off with conditions on 2026-12-30 (see Domain Review). `soleur:engineering:review:user-impact-reviewer` runs on both pull requests.

## Infrastructure (IaC)

No Terraform change, no new secret, vendor, host or environment. The approval environment `iron-proxy-publish-approval` exists. Both pull requests touch `apps/web-platform/infra/**`, so each merge starts the
infra apply; it must show no change from the pull request. Both also start a web-platform release.

## Observability

```yaml
liveness_signal:
  what: "Sentry cron monitor scheduled-egress-injector-watch: ok only when scan, release poll, advisory poll, visibility and scanner canary all pass on the pinned digest"
  cadence: "daily, 06:17 UTC"
  alert_target: "the watcher's red run today; the Sentry alert email once the sibling change routes the monitor"
  configured_in: "apps/web-platform/infra/sentry/cron-monitors.tf, apps/web-platform/infra/sentry/cron-monitor-alerts.tf, .github/workflows/scheduled-egress-injector-watch.yml"
error_reporting:
  destination: "Better Stack (warn lines of the dispatcher), Sentry (egress chain refused), GitHub Actions run annotations"
  fail_loud: "op=spawn-step-failed with step, attempts and reason; op=spawn-retry; IRON_PROXY_BUILD_FAIL stage=<stage>; IRON_PROXY_MIRROR_FAIL stage=<stage>; SOLEUR_IRON_PROXY_FETCH_FAILED stage=<stage>"
failure_modes:
  - mode: "the injector ends before the chain is ready"
    detection: "in the dispatcher: spawn-step-failed with one reason word that tells a clean exit, an error exit, a signal, a failed spawn, a dead hook and a timeout apart"
    alert_route: "the existing Sentry event for a refused chain, once per session start"
  - mode: "a port was taken and the second attempt worked"
    detection: "spawn-retry, reason injector-exit-zero, attempts 2"
    alert_route: "Better Stack only, on purpose: the session works. A repeated line is read under credential-broker-alerts.md"
  - mode: "the injector refuses by itself (dot segment, one failed hook call)"
    detection: "warn line op=child-line. Dot segment: child_level warn, status 400, inject host. Failed hook call on a CONNECT: child_level error, status 503, method CONNECT, host other. 400 is shared by all malformed requests"
    alert_route: "Better Stack"
  - mode: "the injector drops a connection before a request exists (wrong server name, silent for 5 seconds)"
    detection: "none, on purpose (CLO ruling L1). The symptom stands in credential-broker-alerts.md, and a session row measures it"
    alert_route: "none"
  - mode: "the build, scan, publish or signature check of the new image fails"
    detection: "run log: ::error::IRON_PROXY_BUILD_FAIL or ::error::IRON_PROXY_MIRROR_FAIL, with stage=<stage>"
    alert_route: "red run of iron-proxy-image-mirror.yml, watched by the session that started it"
  - mode: "a release cannot fetch or verify the image"
    detection: "SOLEUR_IRON_PROXY_FETCH_FAILED in reusable-release.yml"
    alert_route: "release failure email and Slack message (existing)"
logs:
  where: "Better Stack, Sentry, GitHub Actions run logs"
  retention: "as configured today; no new sink"
discoverability_test:
  command: curl -fsS -m 10 https://api.github.com/repos/jikig-ai/soleur/actions/workflows/scheduled-egress-injector-watch.yml/runs?per_page=1
  expected_output: "scheduled-egress-injector-watch.yml"
```

With the flag off no chain starts in production, so the spawn lines can only be seen in tests until the first flag-on.

## Encryption Posture

No new store and no new connection. The CI build uses the connections that ADR-325 describes since #14436. The new version checks the client's server name before it makes a certificate; keys and TLS versions stay as they are.

```yaml
at_rest: []
in_transit: []
```

## Architecture Decision (ADR/C4)

### ADR

No new ADR. ADR-325 gets two dated amendments, appended; no dated text above them is edited.

- **PR 1:** the hook refuses any reply whose body differs from the one it read; the injector's deny list has one source; one more header is removed; a chain start may be tried twice. That supersedes two sentences of item 2 of the PR-3b2 amendment, "never respawned" and "no exit code decides anything", for the time **until the first probe has passed** only. The reason given there, a new CA that the started CLI does not trust, does not apply then: the CA stays and no CLI has started.
  Rejected: a retry on any exit, holding the port open (upstream takes no open socket), a second hand-written list, a shared set of ports.
- **PR 2:** the pin is `v0.67.0-soleur.1`; the statements "cuts bodies above the cap" (in the list of limits and in the measured outcome of the cap-sized round trip) are superseded; one failed hook call answers 503 and does not end the chain; a wrong server name ends in the handshake; the memory numbers.

### C4 views

`model.c4`, `views.c4` and `spec.c4` were searched for every element this touches: the owner as approver, GitHub, GHCR, zot, `mirror.gcr.io`, Google's build inputs, the forwarder, the injector, the hook. All exist, and no actor, system or access changes. Two texts in `model.c4` become false with PR 2: the version in the `technology` line of
`egressInjector`, and the edge `github -> ghcr`, which says the package "also holds the v0.56.0 copy" (it then holds two older images). PR 2 edits both, regenerates `model.likec4.json` and runs the C4 count and render suites. PR 1 changes no view.

### Sequencing

Each amendment "takes effect on the merge of" its pull request.

## Guard Contract

Existing guards (pin copies equal, recipe complete, no public copy, publishing order) are not changed. These are new or changed.

### Guard 1 — the deny list has one source

**Property.** The injector refuses to dial every range in `egress-deny-cidrs.txt` except the two named exceptions. For HTTPS that covers only the hop to the forwarder.

**Assembly.** The file; the constant `UPSTREAM_DENY_CIDRS`; `renderInjectorConfig`, the only place that writes the list in production; `memory-peak-container.mjs` and the probe row `deny-cidrs`, which both read the file. Comparison in `egress-chain.test.ts`.

**Threat model.** Accidental drift.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | drop one IPv6 entry from the constant | RED |
| 2 | add a row to the file only | RED |
| 3 | add `127.0.0.0/8` to the constant | RED |
| 4 | the render step writes another list than the constant | RED |
| 5 | the reader of the file returns no rows | RED |
| 6 | the probe injector runs without `::1/128` | the listener on `[::1]` gets the request (control) |
| 7 | `memory-peak-container.mjs` finds no file | RED, not an empty list |

**Harness rows.** A comment or an empty line added to the file must pass. The three probe addresses each name the range that refused them; a refusal for another reason is RED.

**Anchor.** The file is also read by the gateway's Squid list and the firewall, whose own suites hold it.

### Guard 2 — one approval, one write

**Property.** No request that the hook lets through carries a header that lets Go send it again.

**Assembly.** `STRIPPED_HEADERS`, from which `FORWARD_STRIPPED_HEADERS` is built; every verdict takes one of the two. Unit lists in three test files; on the wire, the session replay row.

**Threat model.** Accidental drift, for example a new version of Go with a third header. Accepted: Go's rule is read again at each re-pin.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | remove `x-idempotency-key` from the list | RED in the unit lists and in the session row (two arrive) |
| 2 | remove `idempotency-key` instead | RED |
| 3 | a verdict passes its own shorter list | RED |
| 4 | the stub closes after the first reply byte | RED: the GET control sees one |
| 5 | the stub offers HTTP/2 | RED: the row checks the protocol |
| 6 | the first request is left out, so the connection is new | RED: the write is request 1 on its connection |
| 7 | the probe hook also strips the header | RED: `replay-key-passes` sees one of each |

**Harness rows.** The header in mixed case, and next to `Idempotency-Key`, must pass. The probe control with a hook that leaves the header in must see exactly two.

**Anchor.** The control in the probe runs the pinned binary; it changes only if the binary does.

### Guard 3 — the second attempt hides nothing

**Property.** A chain start is tried a second time only after a clean exit of the injector before its first probe has passed, at most once, and every other failure is reported as it was seen.

**Assembly.** `spawnEgressChain`: the one place that starts a hook, the readiness check on four ports, its catch block, and the channel's exit notice. No other caller starts a hook.

**Threat model.** Accidental drift. Accepted: another cause that ends with code 0 (a bad listen address, SIGTERM) also gets one second attempt; a second clean exit fails with its word.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | retry on any exit code, or on a signal | RED |
| 2 | allow a third attempt | RED |
| 3 | use the first four ports again | RED |
| 4 | keep `hook.sock` | RED |
| 5 | share one runtime object between the attempts | RED: a late event of the old channel ends the new one |
| 6 | mint a second token | RED |
| 7 | start the 10 seconds again for attempt 2 | RED |
| 8 | drop `reason`, or map an unknown case to `injector-exit-zero` | RED |
| 9 | start attempt 2 before the old group is gone (reorder) | RED |
| 10 | dispose during the wait between the attempts, and start anyway | RED |
| 11 | the old group never goes away, and attempt 2 starts anyway | RED |
| 12 | readiness reads the tunnel port only | RED: a taken metrics port reads as ready |
| 13 | the injector's exit arrives before the probe answer and is not read | RED |
| 14 | the reaper meets a chain whose dispatcher was killed between the attempts, and skips it | RED: directory left, token not revoked |
| 16 | attempt 2 ends by a signal and the line says `injector-exit-zero` | RED |
| 15 | the runtime variable is reassigned instead of passed | RED: the old hook's late exit ends the live chain |

**Harness rows.** A first attempt that works logs neither line and must pass. The row `port-taken-once` is RED when the harness does not hold the port, or when the line does not say `attempts: 2`.

**Anchor.** `port-taken-once` runs the real binary, which decides the exit code.

### Guard 4 — the memory load is really at once

**Property.** With at least 11 bodies of 3,050,402 bytes held at the same time, hook and injector together stay under the budget of one chain (512 MiB since the fourth ruling of 2026-12-30; 256 MiB before).

**Assembly.** `rss-budget` (the sum, which decides) and `injector-rss` (the injector alone); one counter of held bodies in each stub.

**Threat model.** Accidental drift.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | send ten bodies | RED |
| 2 | send eleven one after the other | RED |
| 3 | the upstream answers before the last has arrived | RED |
| 4 | the peak of one process is not read | RED |
| 5 | bodies of 1 MiB | RED |
| 6 | the probe's hook replies without the body | RED: the row checks the reply mode |

**Harness rows.** Twelve bodies must pass. A missing `VmHWM` is a failure, not zero.

**Anchor.** The budget comes from the derivation in ADR-325, not from the row.

### Guard 5 — the rows of the new behaviour can fail

**Property.** Each new row is red when the behaviour it names is missing.

**Assembly.** `ROWS`, `ORDER` and `PINNED_ROWS` in both row files; `orderProblem` compares the three and stops the run.

**Threat model.** Accidental drift.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | drop a new row from `ROWS` and `ORDER` | RED |
| 2 | the relay adds a valid header instead of the byte `0xFF` | RED: 200 where 503 is asked |
| 3 | the forwarder latches on a 503 | RED: the next request fails |
| 4 | the server-name client trusts no CA | RED: a certificate error is not the server's alert |
| 5 | the allowed name is refused too | RED: control |
| 6 | the hook lets a body over the cap through | RED |
| 7 | the over-cap reason is `graphql-form` or another one | RED |
| 8 | the dot-segment client cleans the path before it sends | RED: no 400 |
| 9 | the stub answers the first stream instead of refusing it | RED: one stream where the row asks for two |
| 10 | the silent client sends its ClientHello at 1 second | RED: no close |
| 11 | the stub leaves the trailer out, or sends `Content-Length` | RED |

**Harness rows.** The silent-tunnel client that sends its first byte at 3 seconds must pass.

**Anchor.** `PINNED_ROWS` is a literal second copy; a review sees both change.

### Guard 6 — nothing leaves that the hook did not read

**Property.** A request that the hook lets through leaves with exactly the body the hook read, and never with one over the cap.

**Assembly.** `guardRequestReply`, through which every reply of the hook service passes. No other code answers a request.

**Threat model.** Accidental drift, for example a later handler that leaves the body out of its reply.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | drop the check for a body over the cap | RED |
| 2 | drop the equality check for GraphQL | RED |
| 3 | drop the equality check for other requests | RED |
| 4 | reply with an empty body to a request that has one | RED |
| 5 | a handler returns its reply without the guard | RED |

**Harness rows.** An admitted CONNECT, and an empty reply to an empty request, must pass.

**Anchor.** `body-cap-plus-one` in the probe shows what the binary itself does without such a hook.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "`candidate` set to that tag" [brief] | Phase 1 | mapped |
| 2 | "`x-idempotency-key` in STRIPPED_HEADERS" [brief] | Phase 2 item 2 | mapped |
| 3 | "The local double build and scan must read 0 fixable critical, high and unknown." [brief] | Phase 1 item 2 | mapped |
| 4 | "digest, mirror_tag, binary_sha256, previous pin rows, fetch script, Dockerfile, MEASURED, licence notices, dependency review, vendored transform.proto header" [brief] | Phase 4 items 1 and 9 | mapped |
| 5 | "EVERY row of the table \"What the next re-pin must carry\"" [brief] | items 2, 3 and 8 to 17 of "What each pull request carries" | mapped |
| 6 | "a tunnel silent for over 5 seconds, a dot-segment path next to g8-host-mismatch, a response with trailers" [brief] | Phase 2 item 5 | mapped |
| 7 | "on a readiness failure with the injector gone, draw new ports and try once more, reason as a fixed word" [brief] | Phase 2 item 4 | mapped |
| 8 | "say for each item which one carries it, and whether an item could also land in (1)" [brief] | "What each pull request carries" | mapped |
| 9 | "The whole pull request needs a CLO agent read before merge." [brief] | Phase 5 | mapped |
| 10 | "Holds, to be written in the plan's `## Operator Holds` section" [brief] | "Waits of the second pull request": the exact lines, for PR 2's own plan | mapped, bound to PR 2: see `decision-challenges.md` |
| 11 | "FLAG_CREDENTIAL_BROKER stays off everywhere. Post nothing to the upstream iron-proxy project." [brief] | "Waits of the second pull request" | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phases 1, 3, 4, 5 | asks 1 and 3 to 5, 9 | asked |
| Phase 2 items 1 to 5 | asks 2, 5, 6, 7 | asked |
| Rows and the port fix in PR 1 instead of PR 2 | ask 8 | asked; the split is CTO ruling Q5 |
| Deny list from the shared file, 27 entries | "the IPv6 deny decision" | asked; the size is CTO ruling Q1 |
| Ports drawn from 20000 to 32767 | — | inferred — justification: CTO ruling Q2; a retry alone covers the cause up |
| Load in `rss-budget` as well | — | inferred — justification: CTO ruling Q4; that row holds the budget |
| Legal markers in PR 1 | — | inferred — justification: CLO ruling L2; the header list in the memo becomes incomplete |
| Register, counsel pack, new audit file | — | inferred — justification: CLO rulings L3, L5, L6 |
| Reply check in the hook | — | inferred — justification: CTO ruling 4, third round; the new version no longer stops a long body by itself |
| Three days before the go | — | inferred — justification: CTO ruling 2, third round; a scan cannot see a hostile release |
| Readiness on four ports | — | inferred — justification: CTO ruling B; a taken port could otherwise read as ready |
| Runbook "Undo" | — | inferred — justification: the previous pin changes, and the steps there describe v0.56.0 |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `.github`, `knowledge-base`
- Planned files: about 45 (PR 1: about 21, PR 2: about 25) | Estimated changed lines: about 2,600
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR 1 (recipe and all that runs on today's pin), PR 2 (the pin move). A row of PR 1 that stays red goes to its own pull request

## Acceptance Criteria

Evidence for PR 1 stands in `measurements.md` of the spec folder; ship copies it into the PR text.

### PR 1

- [ ] AC1. Both local builds agree, and the local scan reads 0 fixable critical, 0 fixable high and 0 fixable unknown.
- [ ] AC2. `rehearse` in `iron-proxy-image-mirror.yml` is green on the final head (it is no required check: read it).
- [ ] AC3. `git diff origin/main...HEAD -- apps/web-platform/infra/iron-proxy-image.provenance.md` shows the `candidate` row only, and the diff of `apps/web-platform/infra/egress-deny-cidrs.txt` is empty.
- [ ] AC4. All jobs of `egress-chain-measure.yml` are green on the final head, on today's pin, with every row `verdict=pass` and none skipped. The logs show the new rows by name, and the memory numbers are recorded as "before".
- [ ] AC5. `listen-port-taken` shows code 0 and no signal for each of the four ports, or the condition for the second attempt was ruled again.
- [ ] AC6. Every row of Guards 1 to 6 that belongs to PR 1 was seen RED once; the list is recorded.
- [ ] AC7. The CLO's texts for PR 1 are in. The CLO agent has read the whole diff on the near-final head, after the code review; after that read only the head sha, dates and pull request numbers change.
- [ ] AC8. `FLAG_CREDENTIAL_BROKER` reads `0` in dev and prd, with no Flagsmith override. PR 1's diff holds no plan with a `Hold:` line outside a code fence.

### Before the owner is asked

- [ ] AC9. After the rebase of Phase 3 step 3, `runner-build`, `premise-probe` and `session-rows` are green on the new binary, no row skipped. `release-fetch-preflight` is red for the missing image; `CI / test` may be red with "draft: full battery owed at ready"; nothing else is red.
- [ ] AC10. `rss-budget` and `injector-rss` pass on the new binary under the full load. The numbers stand beside those of AC4, with the live heap while all are held. Read first of all, before the rest of Phase 4 is built.
- [ ] AC11. The CLO has read the licences of the new binary, and nothing on the stop list is found.
- [ ] AC12. It is 2027-01-02 06:31 UTC or later, every changed module version is at least three days old, and the reading of the whole diff is recorded. The approval environment has one reviewer, no bypass, `main` only; the package reads `private`; no BuildKit rotation is about to merge.

### PR 2

- [ ] AC13. The owner's typed go named the digest before the dispatch; `mode=mirror` is green; `mode=verify-candidate`, at least 3 hours later, reads `targets=2 signed=2`. Both run ids are in the provenance file.
- [ ] AC14. All four measurement jobs are green on the head the CLO read, and again on the final head, no row skipped and no fewer rows. `MEASURED` holds the new digest and the run the CLO read. Every guard row that belongs to PR 2 was seen RED once.
- [ ] AC15. The "Previous pin" rows equal the old recipe. This prints exactly 3 (today 0):
  `grep -cE '^\| previous_(digest|tag|binary_sha256) \| `(sha256:cb10f1e952dfcf602a14f051fc3b49506d57eb05ba4395f5956e77851b099eec|v0\.65\.0-soleur\.1|bbb2bf42d865da33247276affc28f525f15060d61a1d1f195aa4f27b07257dc1)`' apps/web-platform/infra/iron-proxy-image.provenance.md`
- [ ] AC16. Each row of the runbook table "What the next re-pin must carry" is matched in the PR text with its row names and a passing run. For the server name it says that no replacement record is needed (CLO ruling L1).
- [ ] AC17. `git grep -nwE "iron-proxy cuts|iron-proxy's cut|injector cuts?|cut copy|body cut at" -- apps/web-platform knowledge-base/engineering knowledge-base/legal` lists only dated records (ADR-325, the memo) and lines about what the hook receives. ADR-325, the memo and the register have their dated amendments.
- [ ] AC18. "Undo" was rehearsed in a scratch worktree, and the runbook table is emptied.
- [ ] AC19. The L1 sentence is on #13946. The CLO's audit file is in; it lists N1 to N8, and the merge-day comment shows each one met.
- [ ] AC20. The merge-day comment holds R1 to R5 with its date and head: 0 fixable critical, high and unknown, 0 open advisories.
- [ ] AC21. Before the merge, `gh api --paginate repos/jikig-ai/soleur/issues/<PR 2>/timeline --jq '.[].event'` lists events and none is `auto_merge_enabled`. `FLAG_CREDENTIAL_BROKER` reads `0` in dev and prd.

### After the merge of PR 2

- [ ] AC22. The owner merged by hand. The first finished release that contains the merge shows the new sha256 in its log.
- [ ] AC23. A watcher run on `main` reads `status=ok`; if it is red for another reason than this pin, its line is recorded and handled on its own.
- [ ] AC24. #14829 holds the note that the new pin is live, so the go for the deletion can be asked.

## Domain Review

**Domains relevant:** engineering, legal, product

### Engineering

**Status:** reviewed (CTO agent, 2026-12-30, nine rulings)
**Assessment:** go. The biggest technical risk is memory: about 58 MiB are free, and by source the new version needs about 63 MiB more under the load. The CTO notes that PR 1 is larger than the brief had it, and gives the way out in Phase 1 item 4. After the plan review the CTO confirmed or corrected thirteen points (A to M), and nine more after the deepening.

### Legal

**Status:** reviewed (CLO agent, 2026-12-30, six rulings and two follow-ups)
**Assessment:** go with the flag off and every copy private. PR 1 needs three markers, an addendum, pointers and a full read, because it adds log fields; PR 2 needs a new audit file, a licence read before publishing and a whole-pull-request read after it. Nothing here covers a flag-on.

### Product

**Status:** reviewed (CPO agent, 2026-12-30: signed off with conditions; the three conditions are in this text)
**Assessment:** the sign-off covers both pull requests, not a flag-on. No user interface changes, so there is no Product/UX gate. Three product questions come before the first customer flag-on and are in `decision-challenges.md`.

## GDPR / Compliance

No schema, migration, auth flow, API route or user data changes, and the flag is off. No personal data, purpose, recipient, store or retention period is added. The CLO agent ruled on the records.

## Test Scenarios

- Given another process holds the first drawn port, when a chain starts, then it goes live on the second attempt and one `spawn-retry` line is written.
- Given the injector ends with code 1, when a chain starts, then there is no second attempt and the line says `injector-exit-error`.
- Given the session is closed between the attempts, when the wait ends, then nothing is started and the token is revoked once.
- Given an approved write with `X-Idempotency-Key`, when GitHub's side closes the connection after reading it, then it has arrived once.
- Given one hook call fails, when the agent sends the next request, then it goes through, and the agent was not told that GitHub is gone for the session.
- Given a body of 3 MiB and one byte, chunked, when it is a `git fetch`, then nothing reaches GitHub and the reason is `body-too-large`.
- Given PR 2 is a draft and the image is not published, when CI runs, then `release-fetch-preflight` is red for the missing image, and `CI / test` may be red with "draft: full battery owed at ready".

## Risks and Sharp Edges

- **A merge of PR 2 before publishing breaks every web-platform release.** The draft state, the hold record and the plan of PR 2 stand against it. The hold record exists only in this clone.
- **A wrong expected value is a finding.** Never paste CI's value over the recipe's, or a new status over a row's.
- **Memory over budget is likely, and it can end the re-pin.** By source v0.67.0 needs about 63 MiB more and about 58 MiB are free. v0.66.0 and v0.66.1 have the same code, so an older release is no way out. Measured first; the steps are in Phase 2 item 1.
- **The byte `0xFF`** may be refused earlier than read. Then the row is red, and the CTO chooses another way; the row is not weakened.
- **PR 1 measures the old pin.** Its green rows prove nothing about v0.67.0. Only PR 2's do.
- **The retry opens a window.** Dispose, a late event and a killed dispatcher can fall into it; each has a row in Guard 3.
- **PR 1 archives this plan when it ships.** PR 2 reads it from `knowledge-base/project/plans/archive/`. PR 2's own plan, with the holds, is never in PR 1's diff.
- **A new finding between the scan and the merge:** hold PR 2 and start the next recipe the same day.
- **#14988 and #13557** edit files that PR 2 edits too (see Research Insights). Merge main, regenerate the JSON, never resolve it by hand.
- **C4 model and ADR text on main move often.** Do those edits last.
- A plan whose `## User-Brand Impact` section is empty or has no threshold fails `deepen-plan` Phase 4.6.

## References

- `knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`, sections 1 to 4 and "What the next re-pin must carry"
- Precedent: `knowledge-base/project/plans/archive/20261227-192300-2026-12-27-feat-iron-proxy-self-build-and-repin-plan.md`, PR #14883 (commit `5d1979f7b8`)
- `apps/web-platform/infra/iron-proxy-image.provenance.md`, `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md`
- Last green measurement on today's pin: run 52807787366 (memory numbers, 198 seconds)
- #13946 comments 8183077986, 8193532345, 8212157880; #14829 comment of 2026-12-30
