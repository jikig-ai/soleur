# Measurements: moving the injector pin to v0.67.0-soleur.1

## Recipe (AC1, AC2), 2026-12-30

- Two local builds of `v0.67.0-soleur.1`, one plain and one with `--rehearse`, gave the same binary sha256 (`6c3c20c99702fbcfdecf7972dca7b1ee7e0a1fbb5c647b7ff24a148b16b72dff`) and the same index digest (`sha256:1b36447abeabed5496f6e6766024bbfe48b919fb35d129680a6a3e4070f3e00a`).
- Scan: 88 Go modules, 6 system packages; 0 critical, 0 high, 0 fixable critical, high or unknown.
- CI `rehearse` is green on `1abd53d75b` (run 52821235754).

## Memory with 11 large bodies held at once, 2026-12-30

Load: 11 POSTs of 3,050,402 bytes, answered by the stub upstream only once all 11 are in. Peaks are `VmHWM`. Budget: 256 MiB for hook plus injector (R16). Local machine, load average 40 to 90 on 16 cores; the CI numbers follow.

Row `rss-budget` (the real hook and the production chain), in MiB:

| Injector | Go settings | Bodies | Hook, before and after | Injector, before and after | Sum |
|---|---|---|---|---|---|
| v0.65.0-soleur.1, live today | none | 11 x 3 MB | 125, 216 | 111, 214 | 431 |
| v0.67.0-soleur.1 | none | 11 x 3 MB | 134, 237 | 110, 274 | 511 |
| v0.67.0-soleur.1 | `GOMEMLIMIT=64MiB GOGC=50` | 11 x 3 MB | 101, 182 | 76, 218 | 401 |
| v0.67.0-soleur.1 | `GOMEMLIMIT=64MiB GOGC=50` | 11 x 1 MiB | 119, 160 | 76, 88 | 249 |
| v0.67.0-soleur.1 | `GOMEMLIMIT=64MiB GOGC=50` | 3 x 3 MB | 129, 159 | 76, 86 | 245 |
| v0.67.0-soleur.1 | none | 3 x 3 MB | 121, 144 | 109, 143 | 287 |

"Before" is after the 400 GraphQL queries at their limits.

Row `injector-rss` (the injector alone, a stub hook that hands the body back), in MiB:

| Injector | Go settings | Peak | Live heap before, while held, highest |
|---|---|---|---|
| v0.65.0-soleur.1 | none | 197 and 249 | 15, 78, 88 and 19, 93, 137 |
| v0.65.0-soleur.1 | `GOMEMLIMIT=98MiB` | 128 | 18, 57, 88 |
| v0.67.0-soleur.1 | none | 289 and 288 | 15, 114, 199 and 17, 107, 185 |
| v0.67.0-soleur.1 | `GOMEMLIMIT=98MiB` | 204 | 21, 99, 154 |
| v0.67.0-soleur.1 | `GOMEMLIMIT=64MiB GOGC=50` | 208 | 18, 99, 162 |
| v0.67.0-soleur.1 | `GOGC=25` | 239 | 14, 107, 157 |

What this shows:

- **The live pin is over the budget too.** The new one is about 80 MiB worse.
- The hook grows by 80 to 100 MiB as well. That is ours, not the injector's.
- On v0.67.0 the peak comes after the release: for each answer the injector sends the hook the whole request body again (`TransformResponse` with `send_request_body`), while it still holds the earlier copies. No setting turns that off for the response only.
- Nothing limits how many bodies a session can hold open, on either binary, so 11 is a load and not a worst case.

### After the CTO agent's fourth ruling, the same day

Two chains at once instead of four, so 512 MiB for one chain and 256 MiB for the injector alone; `GOMEMLIMIT=64MiB` and `GOGC=50` in the injector's environment. In MiB, local, load average about 50:

| Row | v0.65.0-soleur.1 | v0.67.0-soleur.1 | Limit |
|---|---|---|---|
| `rss-budget`, hook + injector | 220 + 122 = 342 | 204 + 225 = 429 | 512 |
| `injector-rss` | 119 | 201 | 256 |

Two more runs on the new binary with these settings gave 383 and 401, so the spread is 46 and the smallest headroom is 83.

### The memory setting, measured again

The review asked what a limit below the live heap costs. Row `injector-rss` with 20 small reads sent next to the burst, `GOGC=50` unless noted, three runs per line, local, load average about 6. The small reads were a local change that is not committed, so the row in the repository does not give the last column. "CPU" is the collector's, idle marking included: `cpuMs` plus `idleMs` in the row.

| Injector | `GOMEMLIMIT` | Peak, MiB | Collections | CPU, s | Burst, s | Small reads, median and 90th percentile, ms |
|---|---|---|---|---|---|---|
| v0.67.0-soleur.1 | 64 MiB | 197 to 205 | 926 to 1157 | 10.5 to 11.6 | 12.2 to 13.0 | 68 to 78, 101 to 353 |
| v0.67.0-soleur.1 | 98 MiB | 201 to 202 | 777 to 892 | 5.3 to 10.0 | 10.2 to 12.2 | 63 to 77, 96 to 226 |
| v0.67.0-soleur.1 | **128 MiB** | 196 to 206 | 189 to 221 | 1.2 to 3.3 | 6.9 to 7.3 | 55 to 67, 89 to 135 |
| v0.67.0-soleur.1 | none | 257 to 268, over the limit | 15 to 18 | 0.3 to 0.4 | 6.4 to 8.4 | 56 to 67, 71 to 110 |
| v0.67.0-soleur.1 | none, no `GOGC` | 284 to 291, over the limit | 7 to 8 | 0.2 to 0.3 | 5.9 to 9.5 | 60 to 64, 74 to 129 |
| v0.65.0-soleur.1 | 64 MiB | 131 to 132 | 478 to 519 | 3.9 to 7.0 | 7.6 to 11.7 | 99 to 101, 104 to 272 |
| v0.65.0-soleur.1 | 98 MiB | 123 to 129 | 24 to 26 | 0.5 to 1.1 | 8.2 to 10.7 | 92 to 105, 109 to 154 |
| v0.65.0-soleur.1 | **128 MiB** | 145 to 147 | 17 to 18 | 0.3 to 0.6 | 6.3 to 10.3 | 76 to 103, 105 to 235 |

After the release the live heap passes 128 MiB too (154 MB and more on v0.67.0), for a short time. On v0.65.0 the peak is about 15 MiB higher than with 64 MiB, and still far under the limit of 256.

Later local runs of the row as committed, with 128 MiB: on v0.67.0-soleur.1 four runs gave 197, 184, 292 and 228 collections and 100 to 105 MB live while held; on v0.65.0-soleur.1 15 to 17 and 76 to 79 MB. `collectionsSinceAllArrived` was 0 in each run that reports it: two on each build, and CI run 52861470154.

With 128 MiB in place, both rows on both builds, in MiB:

| Row | v0.65.0-soleur.1 | v0.67.0-soleur.1 | Limit |
|---|---|---|---|
| `rss-budget`, hook + injector | 214 + 150 = 365 | 198 + 197 = 395; 223 + 197 = 420 | 512 |
| `injector-rss` | 153 and 148 | 201 and 201 | 256 |

## Rows and tests seen red (AC6)

Each session row ran on a copy of the app with one text replaced, next to a row the change does not touch, which stayed green.

| Guard | Mutation | Seen red |
|---|---|---|
| 4, no. 1 | the row sends ten bodies | `rss-budget`: "sent 10 bodies, fewer than 11", "held 10 of 11", "released: time-limit" |
| 4, no. 1 to 5 | ten bodies, one after the other, early answers, an unread peak, 1 MiB bodies | `held-burst.test.ts` |
| CTO Q5 | the hook starts without `choom` | `oom-order`: 200 for hook and injector instead of 1000; `egress-chain.test.ts` and `spawn-constants.test.ts` before the change |
| CTO Q5 | `GOGC` missing | `process-env-argv`; `spawn-constants.test.ts` before the change |
| CTO Q5 | the cap is 4 | `egress-chain.test.ts` and `held-burst.test.ts` before the change |
| 1, no. 1 to 4 | one IPv6 range missing; a new range in the gateway's file only; `127.0.0.0/8` in the constant; another list rendered | the comparison in `egress-chain.test.ts` |
| 1, no. 5 and 7 | the reader gives no range; a short file passes | "the harness's reader skips comments and empty lines"; a comment line in the file stays green |
| 2, no. 1 and 2 | either replay header missing from the list | `classify.test.ts`, `intercept.test.ts`, conformance rows `23*`; session row `forward-foreign-api-read` |
| 2, no. 3 | the inject, GraphQL or forward verdict names its own shorter list | rows `23b` and `23e`; `56h`; "a forward naming the six headers to drop" |
| 2, no. 3 | an approved write alone drops only the cookie | rows `23f` (REST) and `23g` (push), in all three harnesses. They are new: before the review this change stayed green |
| 3 | 1a, 2 to 16 of the plan's matrix | `egress-chain.test.ts`; no. 10 was green first, because the teardown had already removed the directory, so the test now counts the port draws too |
| 3 | the port is not really held | `port-taken-once` |
| 4, no. 6 | the probe's hook leaves the body out | `injector-rss`: "the hook handed back 0 bodies". The row trusted the mode's name before; it now counts the bytes of each reply |
| 5 | curl resolves the dot segment; the silent tunnel speaks after 1 s; no trailer; a `Content-Length` and no trailer; another refusal reason | `dot-segment-refused`, `silent-tunnel-closed`, `response-trailers`, `bodies-over-cap` |
| 5 | a row left out of the order | the suite stops before the first row |
| 5 | both cap checks of the core off | `bodies-over-cap`: other reasons. Nothing went upstream, because the reply guard refused |
| Review | a hook that ended during the last readiness check is probed; a channel broken at the arm passes; each start has its own ten seconds; `attempts` is always 1 | `egress-chain.test.ts` |
| Review | a second place that starts a hook; the 64 MiB setting again, in production or in the probe only; a probe row that overrides it; another heap size in the container script | `spawn-constants.test.ts` |
| Review | an answer that does not go through the reply guard | `hook-service.test.ts` |
| Review | the budget differs from `ci-deploy.sh`; an inconclusive row passes; idle marking counted as cost | `held-burst.test.ts` |
| Review | a text cut before it is scrubbed; an entry of the deny file that is no range; the header list of the session rows differs from ours | `scrub.test.ts`; `egress-chain.test.ts`; the session suite does not start |
| Review | the workflow does not require every row to measure; a launcher file is no trigger | `iron-proxy-image-pin.test.ts` |
| Fix round 1 | the session step without its last `exit "$rc"`; an `if` on the job or the step; `\|\| true` after the probe; no `set -e`; `measure.test.sh` without either of its two `exit "$rc"` | `iron-proxy-image-pin.test.ts` |
| Fix round 1 | an approved write drops only the two replay headers; the GraphQL list without `proxy-authorization` | rows `23f`, `23g`, `56h`, in all three harnesses |
| Fix round 1 | a second hook start through `nodeSpawn`; a row's settings win over the memory settings; the container script's hook without `--core=0` | `spawn-constants.test.ts` |
| Fix round 1 | a second answer as `cb(undefined, ...)` | `hook-service.test.ts` |
| Fix round 1 | the container run compares with the whole cap, or not at all; its cap differs from the workflow's or `ci-deploy.sh`'s; the probe or the session suite drops the worst exit code; a port given twice or already taken; "all bodies in" is not reported | `held-burst.test.ts` |
| After the verification pass | the container step forgiven (`\|\| true`, `; true`, `continue-on-error`), without `pipefail`, with `set +e`; an `if` on `runner-build`; a forgiven end in the middle of a line, in `measure.test.sh` or the session step | `iron-proxy-image-pin.test.ts` |
| After the verification pass | the logger is not scrubbed, or only after the first credential; the scrubber passes text on, or copies the list of credentials | `scrub.test.ts` |
| Escalated round | a suite reports another suite's name, fewer rows than there are, or none; a failed, skipped or missing row counts as passed; a job without the check, or with it before the suite; the container step accepts `verdict=fail` | `iron-proxy-image-pin.test.ts` |
| Escalated round | `\|\| true \|\| rc=$?`; a pipe in a one-line step; `needs` on a job | `iron-proxy-image-pin.test.ts` |
| Escalated round | two callers at the same time get one port; an error in a callback is printed unscrubbed, or its handler is missing | `held-burst.test.ts`, `scrub.test.ts` |
| Second escalated round | an image row without its `exit 1`; a second row under an old id; an exit that does not wait for stdout | `iron-proxy-image-pin.test.ts` |
| Second escalated round | the token check knows one user name; a port is reserved after the wait | `scrub.test.ts`, `held-burst.test.ts` |
| 6, no. 1 to 5 | no cap; no GraphQL comparison; no comparison of other bodies; an empty reply body passes; no guard | `hook-service.test.ts` |

Three changes stayed green, as they should: a comment in the deny file, 3 s instead of 2 s of silence in the control, and a `Content-Length` beside the trailer (the injector drops it). With only the size check off, `bodies-over-cap` stays green too: our adapter (`translate.ts`) reports a body over the cap as incomplete, by its length, and the core refuses that. Both checks rest on the injector's cap being ours plus one byte.

## Session rows new in this pull request, 2026-12-30, local

| Row | v0.65.0-soleur.1 | v0.67.0-soleur.1 |
|---|---|---|
| `port-taken-once`, `dot-segment-refused`, `response-trailers`, `bodies-over-cap` | pass | pass |
| `silent-tunnel-closed` | pass, closed after 5,058 ms | pass, closed after 5,037 ms |
| probe rows `deny-cidrs`, `require-tls-plain-http`, `listen-port-taken` | pass | pass |

`port-taken-once` ran into its deadline once at a load average of 78 and passed on every other run.

## "Before" numbers from CI, today's pin (AC4)

Run 52861470154 at head `da884b0fa9`, with `GOMEMLIMIT=128MiB`: 54 session rows and 34 probe rows, all `pass`, none skipped. (With 64 MiB, run 52827836227: 330,772 kB, 119,696 kB and 140.9 MiB.)

| Row | Measured | Limit |
|---|---|---|
| `rss-budget`, hook + injector | 213,248 + 151,752 = 365,000 kB (356 MiB) | 512 MiB |
| `injector-rss` | 151,216 kB (148 MiB); live heap in MB: 11 before, 73 while held, 80 highest. No collection finished after the last body arrived, so 73 is older than the full load; 13 collections, 0.14 s CPU | 256 MiB |
| `memory-peak-container`, two chains under light traffic, their forwarders and the harness, without the app | 137.6 MiB | 1024 MiB, the chains' share |
| Session suite | 213 s | 480 s |

Again on the final code, run 52874960263 at head `23bfb4bae8`: `EGRESS_ROWS suite=session passed=54/54` and `suite=premise passed=34/34`.

| Row | Measured | Limit |
|---|---|---|
| `rss-budget`, hook + injector | 243,280 + 152,760 = 396,040 kB (387 MiB) | 512 MiB |
| `injector-rss` | 152,556 kB (149 MiB); live heap in MB: 11 before, 75 while held, 82 highest; 14 collections, 0.14 s CPU, none after the last body arrived | 256 MiB |
| `memory-peak-container`, as above | 141.7 MiB | 1024 MiB, the chains' share |
| Session suite | 201 s | 480 s |

After the last merge of main, run 52889518445 at head `1da4e8febc`: 54/54 and 34/34 again.

| Row | Measured | Limit |
|---|---|---|
| `rss-budget`, hook + injector | 214,012 + 152,752 = 366,764 kB (358 MiB) | 512 MiB |
| `injector-rss` | 152,352 kB (149 MiB); live heap in MB: 8 before, 67 while held, 76 highest; 15 collections, 0.09 s CPU, none after the last body arrived | 256 MiB |
| `memory-peak-container`, as above | 136.7 MiB | 1024 MiB, the chains' share |

The re-pin is compared with these three runs. The hook's part differs most from run to run: 213,248, 243,280 and 214,012 kB.
