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
| 3 | 1a, 2 to 16 of the plan's matrix | `egress-chain.test.ts`; no. 10 was green first, because the teardown had already removed the directory, so the test now counts the port draws too |
| 3 | the port is not really held | `port-taken-once` |
| 4, no. 6 | the probe's hook leaves the body out | `injector-rss`: "the hook handed back 0 bodies". The row trusted the mode's name before; it now counts the bytes of each reply |
| 5 | curl resolves the dot segment; the silent tunnel speaks after 1 s; no trailer; a `Content-Length` and no trailer; another refusal reason | `dot-segment-refused`, `silent-tunnel-closed`, `response-trailers`, `bodies-over-cap` |
| 5 | a row left out of the order | the suite stops before the first row |
| 5 | both cap checks of the core off | `bodies-over-cap`: other reasons. Nothing went upstream, because the reply guard refused |
| 6, no. 1 to 5 | no cap; no GraphQL comparison; no comparison of other bodies; an empty reply body passes; no guard | `hook-service.test.ts` |

Three changes stayed green, as they should: a comment in the deny file, 3 s instead of 2 s of silence in the control, and a `Content-Length` beside the trailer (the injector drops it). With only the size check off, `bodies-over-cap` stays green too: the injector marks a cut body as incomplete, and the core refuses that.

## Session rows new in this pull request, 2026-12-30, local

| Row | v0.65.0-soleur.1 | v0.67.0-soleur.1 |
|---|---|---|
| `port-taken-once`, `dot-segment-refused`, `response-trailers`, `bodies-over-cap` | pass | pass |
| `silent-tunnel-closed` | pass, closed after 5,058 ms | pass, closed after 5,037 ms |
| probe rows `deny-cidrs`, `require-tls-plain-http`, `listen-port-taken` | pass | pass |

`port-taken-once` ran into its deadline once at a load average of 78 and passed on every other run.

## "Before" numbers from CI, today's pin (AC4)

Run 52827836227 at head `249e70dc22`:

| Row | Measured | Limit |
|---|---|---|
| `rss-budget`, hook + injector | 211,524 + 119,248 = 330,772 kB (323 MiB) | 512 MiB |
| `injector-rss` | 119,696 kB (117 MiB); live heap 11 before, 47 while held, 81 highest | 256 MiB |
| `memory-peak-container`, two idle chains with the app's test process | 140.9 MiB | 1024 MiB |
| Session suite | 202 s | 480 s |
