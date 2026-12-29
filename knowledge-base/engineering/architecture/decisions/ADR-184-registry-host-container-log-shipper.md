---
title: The registry host ships container logs with a self-contained journald shipper, not a Vector agent
status: accepted
date: 2026-08-11
amends: [ADR-172]
related_adrs: [ADR-062, ADR-096, ADR-130, ADR-143, ADR-151, ADR-172]
related: [7440, 7455]
related_plans:
  - knowledge-base/project/plans/archive/20260812-194844-2026-08-11-fix-registry-zot-log-shipping-plan.md
related_specs:
  - knowledge-base/project/specs/archive/20260812-194844-feat-one-shot-7440-zot-log-shipping/session-state.md
brand_survival_threshold: single-user incident
---

# The registry host ships container logs with a self-contained journald shipper, not a Vector agent

## Context

The `soleur-registry` host emitted exactly one telemetry channel off-box: a `SOLEUR_ZOT_DISK`
marker posted every five minutes by a cron reporter. The zot container's own log stream went
nowhere. Because the reporter samples `docker logs` once per interval and folds a truncated,
character-stripped excerpt into a single `zot_last_err` field, **every count derived from that
channel was a lower bound rather than a measurement**, and any zot log line appearing between two
samples was unobservable.

Measured 2026-08-11 over a 6-hour window, self-pulled per `hr-no-dashboard-eyeball-pull-data-yourself`:

| Query | Rows | Heartbeat echoes | Genuine zot rows |
|---|---|---|---|
| `--grep zotregistry.dev` | 53 | **53** | **0** |
| `--grep routes.go` | 0 | 0 | **0** |
| `--grep blobs/uploads` | 0 | 0 | **0** |
| `--grep 'garbage collected'` | 1 | **1** | **0** |

72 rows mentioned the host in that window; all 72 were heartbeats. For contrast the
`soleur-web-platform` host ships container logs normally — a 6h query on one container id returns
~400 rows of ordinary application output.

The consequence is that root-cause work on the registry terminated at the host boundary, which is
the one place `hr-no-ssh-fallback-in-runbooks` forbids a runbook to go. The host whose failure
caused the multi-day release blockage from 2026-08-04 through 2026-08-10 was the one host with no
log shipping. Observability layer: **5 — host/container journald shipped to Better Stack Logs
source 2457081** (`hr-observability-layer-citation`).

**This is a shipping problem, not an instrumentation problem** — the single most important scoping
fact. The container already runs `--log-driver journald` under the container name `zot`, so the
lines were already on the host as `CONTAINER_NAME=zot`. Nothing about zot's own configuration
changes here, which keeps this clear of ADR-172 §3's write-surface deadlock.

## Decision

### 1. A purpose-built journald→ingest shipper, not an agent

Container logs leave this host through a shipper that reuses the already-admitted
`BETTERSTACK_LOGS_TOKEN` and the existing per-line direct-POST transport the two reporters already
use. No new secret, no new vendor resource, no new Terraform resource, no zot config change.

### 2. The binding reason against the shared Vector config is PAYLOAD DESTRUCTION, not credentials

`vector.toml` deletes any top-level `message` key as an Art-9 user-content key, and zerolog's log
text **is** a top-level `message`. A Vector-shipped zot line would therefore arrive **with its
message text deleted** — nominally shipping, actually empty. That is disqualifying on its own.

Supporting reasons, each sufficient alone: `host_metrics` quota cost (~19.9k rows/day against a
25k/day threshold) on a shared source; a boot-time binary download on the sole container-image pull
path; a second config to hold in lockstep with the shared one; and the `user_data` budget.

**The pepper/isolation-guard argument an earlier draft gave is explicitly RETRACTED as false — do
not re-derive it.** Three ways it was wrong: the pepper lookup is nested inside `if raw_key != ""`
and needs a top-level `userId`/`user_id` key, which zot never emits (it logs `username:zot-pull`);
the degraded tag does not contain `structured`, so `pii_scrub_string` still runs the full string
scrub; and Vector needs only the already-admitted `BETTERSTACK_LOGS_TOKEN`, so the four-name
isolation guard never trips.

### 3. A direct host POST bypasses VRL redaction, so the shipper owns its own sanitizer

**[SCOPE MARKER added 2026-09-08 (#7500).** "The shipper" is literal. The sibling
`SOLEUR_ZOT_DISK` reporter POSTs to the same Better Stack source from a *different* host script
and was never covered by this sanitizer or by `redact()`. Read every redaction claim in this
section as scoped to `zot-log-shipper.sh`; the gap is closed by
[ADR-211](ADR-211-zot-last-err-redaction-at-the-producer-and-the-sink.md). Placed here, at the
claim, rather than only in the amendment at the end of this ADR — a reader arriving mid-file via
a cross-reference (the modal arrival for a redaction question) never reaches a remote
amendment.**]**

This is ADR-172 §1's reasoning applied to a host-side emitter. Two DIFFERENT jobs, deliberately
named apart because conflating them is how dead rules get restored later believing they were safety:

- **Payload integrity** (the `tr` pipeline): collapse whitespace, drop non-printable bytes, drop `"`
  and `\` so the value cannot corrupt the single-key JSON body. RFC 8259 §7 — an unescaped quote or
  a mid-sequence-sliced UTF-8 byte would make Better Stack reject the *whole* payload in exactly the
  crash case worth carrying.
- **Credential backstop** (one `Authorization` rule): anchored on the **raw quoted** shape.

**The log shape is measured, not inferred, and getting it wrong would have shipped two inert
mechanisms.** Running the pinned image (`ghcr.io/project-zot/zot-linux-amd64:v2.1.20@sha256:95a837a0afac…`,
the digest the live host reports) locally on 2026-08-11, zot emits quoted zerolog JSON:

```json
{"time":"…","level":"info","message":"HTTP API","path":"/v2/","statusCode":401,
 "headers":{"Accept":["*/*"],"Authorization":["******"],"User-Agent":["curl/8.18.0"]},
 "caller":"zotregistry.dev/zot/v2/pkg/api/session.go:92","func":"…","goroutine":156}
```

The colon-joined `{time:…,caller:zotregistry.dev/…}` form visible in `zot_last_err` is the
**sampler's rendering** — that field passes through `tr -d '"\\'`, which removes every double quote
and backslash. Two consequences:

1. A rule shaped like `vector.toml`'s `(?i)(authorization:\s*)bearer\s+\S+` cannot match
   `"Authorization":["…"]`. Anchoring on the stripped shape ships redaction that is nominally
   present and actually inert — precisely the failure mode invoked to reject Vector.
2. A probe discriminator anchored on `caller:zotregistry.dev` matches ONLY the echo, and would
   report zero genuine rows forever even after a fully successful delivery.

**Also measured: zot masks the Authorization header itself** (`["******"]`) — the literal credential
appeared 0 times across basic-auth, Bearer and Basic probes. So the backstop is **defence in depth**
against a future zot that stops masking, not the primary control. But a NON-Authorization header IS
logged verbatim (`"X-Custom":["plainvalue"]`), which is why the rule is anchored on the header-object
shape rather than trusting one header name's known masking. Four rules an earlier draft carried
cannot fire on this host at all (no email in zot's identity model; no `sync`/`extensions`/
`credentialsFile` in the config, so no credentialed upstream URL; htpasswd values are never echoed)
and were dropped rather than kept as decorative safety.

### 4. The shipper is a cron one-shot, not a daemon — because this host cannot be fixed in place

Every `.service` on this host is `Type=oneshot`, and the host keeps ZERO `Restart=always` units —
that is the load-bearing claim, and it is the one that is true. (An earlier draft said "every
recurring job is a 5-minute `cron.d` line", which the 60-second `zot-liveness-heartbeat.timer`
falsifies; that timer is deliberately a systemd timer and not `cron.d`, and one of its two stated
reasons is the very PATH trap §4 pins below.) Every recurring job that wraps `doppler run` is a
5-minute `cron.d` line
wrapped in `doppler run`. This change adds a third such line rather than the host's first
`Restart=always` unit.

The governing constraint is not efficiency, it is **reversibility**. `hcloud_server.registry` is
cloud-init-only (ADR-096) with no in-place execution path, so the repair cost of any defect shipped
here is an operator-authorized destructive replace of the fleet's sole image-pull path. The correct
question is therefore "which shape's failure modes are survivable without a replace?", not "which
shape is better in steady state." A daemon's are not: a bad `ExecStart`, a missing dependency, or a
fast-failing start all become permanent conditions. A one-shot's are: each is one failed tick, and
the next is five minutes away.

This is measured, not hypothesised. The first implementation of this change named
`ExecStart=/usr/bin/doppler` — a path this template never creates, since it installs to
`/usr/local/bin` and, unlike the inngest template, writes no symlink. That is `status=203/EXEC`, and
because `Restart=always` + `StartLimitIntervalSec=0` deliberately disable the start-limit latch, a
permanent 5-second restart loop shipping nothing, whose only fix is another destructive replace. The
local `systemd-analyze verify` gate passed it, because `verify` resolves `ExecStart` against the
**runner's** filesystem — which has `/usr/bin/doppler` and lacks `/usr/local/bin/doppler`, the exact
inverse of production.

Latency is what the daemon buys, and this channel has no consumer that can spend it. The disk
reporter runs at 5 minutes, the liveness feeder at 60 seconds against a 90-second deadline, and the
follow-through probe reads warehouse windows of 12 minutes and up. The consumer is post-hoc
root-cause work on a host blind for its entire existence; five-minute granularity is not
distinguishable from seconds there.

The resource governance offered in exchange was independently disproven, which is why it does not
appear as a counter-argument: `IOWeight=20` is a verified no-op (no BFQ; `io.cost.model`/`qos`
empty) and sat on the wrong cgroup for its stated goal, `RuntimeMaxUse=64M` **raised** the volatile
journal ceiling above journald's ~38 MB default rather than lowering it, the 1024 MB host reserve it
was sized against is mis-derived (the host reports 3,814 MB, so the true remainder is ~742 MB), and
every cap magnitude survived mutation — `MemoryMax` 128M→3000M and `CPUQuota` 20%→400% both passed a
green suite. Containment that cannot be asserted is not containment.

The cron line takes a **free minute offset** (`4-59/5`). `zot-disk-heartbeat` holds `*/5` and
`soleur-private-nic-guard` holds `2-59/5`, and that guard's own comment records why the offset
exists: the host budgets ~1024 MB for "cron+doppler+sshd+OS" and must not have these concurrently
resident. A third `doppler run` at `*/5` would reintroduce the daemon's RAM risk through the
schedule instead of the process table, on a host with an OOM restart-loop history (#6288). The
suite asserts this as a real disjointness check over the minutes each line actually fires, not a
string compare against a remembered literal.

`flock -n` — carried over from the daemon's `ExecStart`, where systemd's single-instance guarantee
already made it decorative — becomes load-bearing here as the tick-overrun guard, matching the NIC
guard's shape exactly.

The invocation also narrows its own secret scope, which the daemon could not usefully do: a
long-lived process held the **whole** `soleur-registry/prd` set (including `REGISTRY_LUKS_KEY`) in a
permanently-resident environment, and its `StateDirectory`-rooted `DOPPLER_CONFIG_DIR` made it the
first persistent doppler fallback-cache root on the estate. A tick's environment lives seconds, and
`--only-secrets BETTERSTACK_LOGS_TOKEN --no-fallback` (both verified against doppler v3.75.3)
narrows it explicitly rather than by inheritance.

### 5. The cursor means DELIVERED, not READ — and that is independent of the cadence

`journalctl --cursor-file` is **not** used, and the reason is semantic rather than incidental.

An earlier draft of this ADR rejected it because the file is written at clean exit only (SIGTERM
writes it, SIGKILL leaves it stale) and conceded, in the Alternatives table, that this rejection
"was corrected" once the shape became a sequential one-shot — the pattern the man page documents the
flag for. **That concession is withdrawn.** Measured on systemd 259: the flag writes the cursor of
the last entry **READ** (`man journalctl`: *"At the end, write the cursor of the last entry to
FILE"*), and journalctl has no channel by which to learn whether the consumer delivered anything.
Reading 5 entries lands the file on the 5th regardless of what the consumer did with them, and a
consumer exiting non-zero does not hold it back. Adopting it would make a transient sink outage a
permanent, silent, unaccounted loss — the defect, shipped as the design. Also measured: when the
consumer breaks the pipe early, journalctl takes SIGPIPE and the file is **never written at all**,
so the break-on-first-failure design below would replay the entire tick.

Instead the shipper persists the per-entry `__CURSOR` from the JSON it already parses, atomically,
**after each successful POST**. That is ~6 lines, is exact rather than tick-granular, and is the one
part of the original streaming design that is load-bearing independent of the scheduling shape.

A tick ends at its first undelivered row and exits non-zero. **Recovery is not the exit code** — it
is that the cursor was never advanced past the hole, so the next tick resumes exactly there. The
exit code is surfaced by piping the tick through `logger -t zot-log-shipper` on the cron line —
not by cron, which logs job start rather than exit status and has no MTA on this host to mail
output to. An earlier draft of this section claimed the exit code alone made a failing tick
visible without SSH; that was false, and the durable signal is `post_fail` in the state file,
carried off-box by the 5-minute reporter on its own egress path. This is also why the shipper posts
each row **once**: the disk reporter retries (`post || post || echo`) because its value is not
replayable, whereas every shipper row is replayable from the cursor, so an immediate second attempt
against a briefly-500ing ingest buys nothing the five-minute gap does not buy better — and
back-to-back attempts are the one retry shape guaranteed to fail both times against a transient
fault.

A cold start — a fresh host that has never persisted a cursor — still reads from the beginning of
the retained journal, because that host's journal is small and the boot backlog is exactly what the
persistence exists to preserve. Only a cursor **invalidation** (a journal rotated past the persisted
cursor during a sink outage) bounds the replay, with an explicit `--since`. Dropping `--no-tail` is
not a bound: measured, absent `--follow`/`-n` it is a strict no-op (702 vs 702 entries over a bounded
window) and only undoes an explicit `--lines=`.

### 6. Amendment to ADR-172 §8

ADR-172 §8 recorded that *"while the LUKS recut is unfired there is no safe provisioning event"*,
with the corollary that *"the read-only surface is currently the only instrumentable one"*. **Both
were true when written and are no longer.** The recut has fired: the live heartbeat reads `pcent=8`
(down from 100 across 2026-08-04 → 2026-08-10) on boot `bc135d5b-…`, and a step-6
`registry-host-replace` is the pending event this change rides.

> **[RETRACTED 2026-08-12 (#7455) — delivery did NOT ride step 6, and the boot cited above is
> superseded. See *Amendment 2026-08-12* at the end of this ADR.]**

§3's write-surface finding is **undisturbed**: this plan changes no `accessControl` and grants no
`delete`. ADR-096's cloud-init-only posture is restated here rather than amended separately — it
still holds, and it is why §7 below exists.

### 7. Ships inert until provisioned, and says so

`hcloud_server.registry` is cloud-init-only and every registry resource is an
`OPERATOR_APPLIED_EXCLUSION`, so **merging this applies nothing**. This is a deferral of delivery and
is named as one rather than hidden: the rider is recorded on the open zot-pin ordered path, and the
follow-through probe carries a 90-day escalation horizon so an indefinitely-undelivered change
escalates instead of reporting TRANSIENT forever.

> **[The "merging this applies nothing" finding STANDS and still governs the next change to this
> host. The RIDER clause is RETRACTED 2026-08-12 (#7455) — the ordered path's replace had already
> fired, so the rider had no vehicle left. Delivery came from a dedicated replace instead; see
> *Amendment 2026-08-12* at the end of this ADR. The 90-day horizon never elapsed.]**

**Scope pointer (added 2026-09-08, #7500).** The sanitizer and `redact()` described in this
ADR are the **shipper's**. They were never on the sibling `SOLEUR_ZOT_DISK` reporter's path,
which POSTs to the same warehouse source from a different host script. That gap is closed by
[ADR-211](ADR-211-zot-last-err-redaction-at-the-producer-and-the-sink.md); read any statement
here about redaction as scoped to `zot-log-shipper.sh`.

## Alternatives Considered

| Alternative | Verdict | Reason |
|---|---|---|
| **Install a Vector agent** (the issue's literal framing) | **Rejected** | §2 — the shared config deletes the top-level `message` key that IS zerolog's log text. Supporting: quota, boot-time download on the sole pull path, lockstep, `user_data` budget. The pepper argument is retracted as false. |
| A trimmed registry-specific Vector config | **Rejected** | Dodges the `message` deletion but keeps the boot-time download on the sole pull path and adds a second config to hold in lockstep |
| Widen the reporter's `zot_last_err` field | **Rejected** | Stays a 5-minute sampler — the defect itself. A wider field raises the lower bound without producing a count |
| REDACT the reporter's `zot_last_err` field | **Deferred to [ADR-211](ADR-211-zot-last-err-redaction-at-the-producer-and-the-sink.md)** | A different question from the row above, and not one this ADR asked. This ADR decided how the SHIPPER carries logs; whether the sibling `SOLEUR_ZOT_DISK` reporter redacts its diagnostic sample was raised by the counsel review on PR #7444 and settled in ADR-211 (#7500) |
| Ship from CI, extending ADR-172's inventory lever | **Rejected** | CI reaches only the read-only `/v2/` surface; container logs are unreachable from a runner |
| Grant `delete` / edit `/etc/zot/config.json` | **Rejected, out of scope** | The write-surface deadlock ADR-172 §3 declines to pretend around |
| **A `Restart=always` streaming daemon** (this change's first implementation) | **Rejected** | Buys seconds-latency no consumer of this channel can spend — the disk reporter is 5-min, the liveness feeder 60s against a 90s deadline, the probe reads warehouse windows of 12+ min — and pays with the host's first always-on unit on the fleet's sole image-pull path, a host with no in-place execution path and an OOM restart-loop history (#6288). The trade is not latency-vs-complexity but latency-vs-**reversibility**: every daemon failure mode is repairable only by an operator-authorized destructive replace. Measured, not hypothesised — one wrong `ExecStart` path (`/usr/bin/doppler`, which this template never creates) made it a permanent 5s restart loop shipping nothing, and the local `systemd-analyze verify` gate passed it because it resolved against the runner's filesystem. Under cron that same defect is one failed tick per five minutes. The `MemoryMax`/`CPUQuota`/`IOWeight` containment offered in exchange was independently disproven: `IOWeight` is a no-op without BFQ and sits on the wrong cgroup, `RuntimeMaxUse=64M` **raises** the volatile ceiling it was meant to lower, and every cap magnitude survives mutation |
| **`journalctl --cursor-file`, under the cron one-shot** | **Rejected — and the earlier "its rejection was corrected" note is itself WITHDRAWN** | The one-shot IS the sequential-invocation pattern the man page documents the flag for, so the invocation-shape objection was indeed wrong. The semantics remain disqualifying, for a simpler reason than the SIGKILL staleness earlier cited: measured on systemd 259, the flag writes **the cursor of the last entry READ** (`man journalctl`: *"At the end, write the cursor of the last entry to FILE"*), and journalctl has no channel by which to learn whether the consumer delivered anything. Adopting it makes the cursor mean READ — precisely the defect that turns a transient sink outage into permanent, silent, unaccounted loss. Also measured: when the consumer breaks the pipe early, journalctl takes SIGPIPE and the file is **never written at all**, so a break-on-first-failure design would replay the whole tick. Self-persisting the per-entry `__CURSOR` after each successful POST is ~6 lines, is exact rather than tick-granular, and is the one part of the original design load-bearing independent of scheduling shape |
| A timer- or cron-driven shipper keyed on `journalctl --since <window>` | **Rejected** | Boundary arithmetic double-ships or gaps, and no window value fixes it, because the boundary is between the wall clock and the journal's own ordering. The cadence was never the defect — the **positioning mechanism** was. The adopted design takes the cron cadence and keeps cursor positioning |
| A selectivity filter admitting named log classes | **Rejected** | Duplicates the rate cap, suppresses the free 60s positive control, needs lockstep with zot's log vocabulary across version bumps, and creates a "filter admits nothing" mode needing its own detector. Wholesale admission + a class-prioritised cap is simpler and admits `executing gc`, the denominator the downstream question needs |
| A dedicated `SOLEUR_ZOT_LOG_CANARY` | **Rejected** | `zot-liveness-heartbeat.timer` already GETs `/v2/` every 60s and zot logs every request at info, so a genuine zot line lands every minute BY CONSTRUCTION (~1,440/day). That control traverses the WHOLE path (zot → journald → match → sanitize → POST → warehouse); a shipper-emitted canary would skip journald ingestion and the field match — the two actual failure modes — so it would certify something other than what it claims |
| Batched JSON-array POSTs | **Rejected** | Flush-trigger ambiguity, partial-batch loss across restarts, an unbounded in-memory buffer under a sink outage, and a second JSON-escaping surface. Per-line POST is the proven transport |
| A negative discriminator ("`raw` does not begin with the heartbeat prefix") | **Rejected** | Fail-open: under any `raw`-encoding drift every echo row reclassifies as genuine and the probe auto-PASSes on the exact state it exists to reject. The same literal used positively fails visibly instead |
| Enroll the probe on #7440 | **Rejected — it would have been a silent no-op** | The sweeper lists `--state open`; on a closed issue both `rc=0` and `rc=2` take "no action, no comment", and the closed-lookback drops it entirely after two weeks. Even a real PASS would leave nothing to flip this ADR |
| Request a host replace in this PR | **Rejected** | A destructive replace of the sole pull path is separately authorized (`hr-menu-option-ack-not-prod-write-auth`), and the zot-pin ordered path owns it. **[The ownership clause is RETRACTED 2026-08-12 (#7455): the ordered path did NOT own it — its replace had already fired, and delivery came from a separately-authorized dedicated replace. The rejection itself stands. See *Amendment 2026-08-12*.]** |
| Assert liveness in a pre-merge AC | **Rejected** | Structurally impossible; any pre-merge "logs are queryable" claim is an inert-until-dispatched false green |

## Consequences

- The registry stops being the one blind host in the estate. `hr-no-ssh-fallback-in-runbooks`
  becomes satisfiable for it rather than merely declared.
- The downstream growth-attribution question becomes answerable from telemetry: the gc
  start/complete ratio and `PatchBlobUpload` counts are readable rather than sampled.

  **Refined 2026-08-13 against the live channel (#7456).** Measured once delivery landed, three
  corrections to the sentence above — each changes what a consumer can actually build:

  - **The pairing is available PER REPOSITORY, which is the signal that matters.** Both
    `executing gc of orphaned blobs for /var/lib/zot/<owner>/<repo>` and `gc successfully
    completed for /var/lib/zot/<owner>/<repo>` carry the repo path. That is the zot#4235
    signature — gc completing for one repository and never another — and a *global* ratio renders
    it as a healthy-looking ~50%.
  - **`garbage collected blobs` is emitted BARE**, with no repository. It cannot serve as a
    per-repo completion numerator; it is reclaim evidence only.
  - **The shipped payload is not JSON and must not be split on `:`.** `sanitize()` strips only
    `"` and `\`, so the inner payload is comma-separated `key:value` with unescaped colons inside
    values (`caller:zotregistry.dev/…/gc.go:109`). A consumer must anchor on the parsed `message`
    field — through `{time:…,level:<word>,message:` — never on the whole line, or a header value
    can mint a repository that never completes.

  Consumed by the attribution lead in `scripts/followthroughs/zot-fill-rate-probe.sh`'s `FAIL`
  arm, which reports counts and unmatched repositories as a **lead rather than a verdict**:
  shipper-side row loss (the four classes are cap-exempt against their own 17-per-tick ceiling),
  `--limit` truncation dropping the window's oldest rows first, and the trailing window edge each
  remove a completion while its start survives, so an unmatched start is not by itself a stall.
- New standing row volume on a shared source, bounded by an explicit 5,000/day cap with the four
  measured evidence classes cap-exempt so the diagnostic evidence is not dropped preferentially
  during exactly the flood that accompanies disk growth.
- No new permanently-resident process: a 5-minute cron tick on the sole image-pull path (§4).
- Journald moves to `Storage=persistent` with both media explicitly bounded, which takes the log
  buffer off a `/run` tmpfs on a RAM-constrained host.

## Status flip condition

`adopting → accepted` on the **first PASS** of `scripts/followthroughs/zot-log-channel-7440.sh` —
an envelope-stamped row read back OUT of the warehouse, which no exit code on the host can fake.
**(This condition FIRED 2026-08-12T21:03:51Z — see *Amendment 2026-08-12* at the end of this ADR.)**

The probe is enrolled on a **dedicated tracker (#7455)**, never on #7440. That is not a preference:
the sweeper lists `--state open`, and on the closed issue this PR's `Closes` produces, a correct
exit-2 probe is a permanent silent no-op with no artifact to flip this ADR.

> **Amendment 2026-10-15 (#10321):** enrollment on a tracker is lifetime-bounded — #7455 closed
> 2026-08-13 and `scripts/sweep-followthroughs.sh` reads only open issues plus closed ones inside
> `CLOSED_LOOKBACK_DAYS=14`, so the probe has been dormant since ~2026-08-27 while the "stays
> enrolled as a REGRESSION detector" claim this file and the probe header carried remained false.
> The credential-shape arm (unmasked Authorization, `dp.(pt|st|sa|ct).` prefix with substance,
> bcrypt `$2[aby]$`) is discharged by the standing `logtail_exploration_alert.
> registry_zot_log_credential_shape` (ADR-218); the probe file remains the manual deep-grader.

Deferred work from this change is consolidated on **#7456**: the root-filesystem LUKS exception
recorded below (expires 2027-02-11), the forward-looking growth-attribution discriminator, and any
rate-cap retune. The retune is tracked rather than implied to be free because changing the cap needs
another cloud-init edit and therefore another provisioning event.

## Ordinal derivation

`scripts/check-adr-ordinals.sh` contains no remote-ref logic, so the ordinal has to be re-derived
by hand — and re-derived **immediately before merge**, because the contended range moves.

This ADR is **184**, and it has been renumbered **twice**: 179 -> 182 -> 184. The second renumber
is the point. The 182 derivation was run at the start of this review round and was correct then;
by the end of the round `feat-one-shot-7471-plugin-delivery-path` had claimed 182
(`keyless-manifests-and-a-dedicated-marketplace-source`) and another branch had claimed 183. A
review round is long enough for the contended range to move underneath you, which is why the
discipline is re-deriving late rather than deriving carefully.

The derivation recorded here previously concluded "179 is the next free",
which was wrong twice over: `ADR-179` is claimed on `origin/main` by
`bare-plugin-root-anchor-for-customer-facing-executables`, and the two contenders that derivation
named as double-claimed (`guard-contract-as-plan-time-deliverable`,
`local-gate-declines-are-counted-verdicts`) have since settled at **180** and **181**. Preserving a
derivation that reached the wrong answer, in the ADR's own voice, teaches the method as sound.

The lesson the earlier note drew was also the wrong one. It concluded that the danger was
*local-only branches invisible to `origin`* — but the collision that actually occurred was **on
`origin`**, inside the narrow scope that note dismissed as too narrow. So the operative discipline
is not a wider sweep, it is re-deriving late:

```
git ls-remote origin 'refs/heads/*' >/dev/null   # refresh
git for-each-ref --format='%(refname)' | while read -r r; do
  git ls-tree -r --name-only "$r" -- knowledge-base/engineering/architecture/decisions/ 2>/dev/null
done | grep -oE 'ADR-[0-9]+' | sort -u | tail -5
```

Re-run it immediately before merge. An ordinal derived at plan time is stale by the time a review
round finishes; this one was.

## `user_data` budget

This shipper took the registry payload from 9,408 B to 13,136 B stored (base64gzip of the
stripped render), which surfaced a three-way contradiction between the gates governing that
number. **ADR-185** rules it: the policy is 8,000 B of preserved headroom, single-sourced from
`REGISTRY_GZIP_BUDGET`, and the `headroom >= 20000` arm that blocked this change was #7299's
one-shot fix-verification criterion, not a policy. The shipper ships at 19,632 B headroom — 2.45x
the written policy and ~32x the largest measure-to-apply divergence ever observed on this class.

The ratchet is real regardless: this feature consumed 3,728 compressed bytes, and the next
`user_data` feature on this host meets the budget one level up.

## Amendment 2026-08-12 — first PASS observed (status ACCEPTED)

**Status flip:** `adopting → accepted`. The condition recorded under *Status flip condition* above —
the first PASS of `scripts/followthroughs/zot-log-channel-7440.sh` — was met at
**2026-08-12T21:03:51Z**:

```text
PASS: envelope rows observed (envelope=37 control=7 gc_start=1 gc_done=1 gc_blobs=1
      patch_upload=0 dropped_rows=2)
      Window 30m; expectation ~30 rows, floor 7; delivery evidence: boot_marker(1).
      27 of 37 row(s) carry zotregistry.dev/zot/v2/pkg/api, the substring only zot's
      own output produces.
```

37 envelope rows against a floor of 7 (`FLOOR_ROWS` gates envelope rows only), read back OUT of the
warehouse through the ClickHouse path. `boot_marker(1)` is the one-shot `SOLEUR_ZOT_LOG_BOOT`.

Two things in that line are easy to conflate, and an earlier draft of this amendment did conflate
them. The **positive control** is `control=7` — the `SOLEUR_ZOT_DISK` rows proving the read path
answers at all; it is the 60s liveness beat the Alternatives table calls "the free 60s positive
control", **not** anything §4 predicts (§4 is about cron-vs-daemon and predicts no control). The
27-of-37 carrying `zotregistry.dev/zot/v2/pkg/api` is a separate **provenance** assertion. §3 warns
specifically that a discriminator anchored on `caller:zotregistry.dev` matches ONLY the echo, so
that token is emphatically not a control — the probe requires the full
`zotregistry.dev/zot/v2/pkg/api` substring for exactly that reason.

The gc start/complete ratio reads 1/1 — the Consequences section's growth-attribution claim
becoming true rather than projected.

Evidence is posted on **#7455** (comment `5277913318`) rather than living only in this file, so the
observation is checkable independently of the PR that cites it.

### What ORDERING falsified — preserved, not rewritten

Three sites carried the superseded rider claim, and each now carries its own inline retraction
marker at the point of the claim (this file's house style — §2, §4, §5, the Alternatives table and
the Ordinal derivation all retract in place): **§6**, **§7**, and the Alternatives row *"Request a
host replace in this PR"*. Enumerated here so this subsection is not read as a complete list of two.

§6 states that *"a step-6 `registry-host-replace` is the pending event this change rides"*, and §7
that *"the rider is recorded on the open zot-pin ordered path"*. **Delivery did not ride step 6.**

The ordered path's host replace had already fired — atomically, inside the `registry_luks_recut`
job of [run 31437037877](https://github.com/jikig-ai/soleur/actions/runs/31437037877), dispatched
**2026-08-10T22:08Z** and running to 22:19Z. This shipper merged **2026-08-12T19:38Z**, roughly
**45 hours later**, so it was inert on a host born before it existed. §7's "merging this applies
nothing" was exactly right; what it did not anticipate is that the remedy it named had already been
spent.

That run's OVERALL conclusion is `failure`, and this amendment states it rather than leaving a
reader to find a red X: the `registry_luks_recut` job — the part this claim rests on — succeeded,
while a later `registry_store_restore` job failed. #7287's closing comment discloses that in full.

Delivery therefore took a separate, dedicated `registry_host_replace` job —
[run 31639782781](https://github.com/jikig-ai/soleur/actions/runs/31639782781) — completing
**2026-08-12T20:54:12Z**. (Both are *jobs* of the same `Apply web-platform infra …` workflow, not
separate workflows.)

Boot id moved `bc135d5b-d509-41c4-8129-9181421e845c` → `93c52405-5fd2-462d-8051-fa68b8ab327f`,
superseding the boot §6 cites as current.

**Post-replace state was read back off the NEW host**, not inherited from the pre-replace readings
in #7287 (which were taken ~20:30Z, before this replace ran). `SOLEUR_ZOT_DISK` at 20:54:23Z and
20:55:01Z reports `boot_id=93c52405-…`, `zot_uptime_s=4→42`, `state_status=running`, `ping_rc=0`,
`zot_restarts=0`, `pcent=12`, `fs_size_gb=59`, `zot_image_digest=95a837a0afac`, and both htpasswd
matches true — so the OCI store and the pinned digest survived the replace, and web hosts pulled
200s off the new host. Full rows on #7455.

**The generalisable lesson: a rider is only valid while its vehicle is still pending.** The rider
was recorded correctly and read correctly; what moved underneath it was the vehicle, which departed
early and carried nothing. Nothing detected that gap, and nothing could have on this channel — the
probe reported `reason=not_delivered` accurately the whole time, because "not yet delivered" and
"the delivery mechanism has already come and gone" are the same reading here. Left alone it would
have reported that for the full 90-day horizon before escalating.

### First operational reading of the drop counter

`dropped_rows=2` of 37 on the first window — most likely startup backlog rather than rate-cap
pressure. Recorded because it is that counter's first real reading, not because it is alarming.

An earlier draft called this "comfortably clear of the floor of 7", which compares two unrelated
counters: `FLOOR_ROWS` is a MINIMUM for `n_envelope` and the probe never applies it to `n_drop`.
The meaningful comparison for a drop count is the shipper's per-tick rate cap, not the floor.

## Amendment 2026-10 — one-pass, newest-boot grading (#8278)

**The defect.** The probe's exit-1 arm graded credential-shaped leaks over an unscoped 30-minute
window, while its delivery evidence came from a *separate* `SOLEUR_ZOT_LOG_BOOT` marker query over
`--since 72h`. A window straddling a host replace mixed two host generations: delivery proven on
the newest boot, a leak graded on rows the dead boot emitted — a public FAIL (or a close) resting
on evidence about a host that no longer exists. Same defect class as #7960, which PR #8272 fixed
on the sibling channel by reading proof and grade from one boot-scoped pass; ADR-211's decision is
applied here to this channel, so no new ADR was written.

**The shape now.** One bounded span feeds every verdict-keyed value. Both channels
(`SOLEUR_ZOT_LOG`, `SOLEUR_ZOT_DISK`) decode to `(dt, tag, message)` TSVs — `dt` is the boundary
key because it is ingest-assigned, the one field the producer cannot set — merge, sort ascending,
and feed ONE awk pass. The pass derives `NEWEST_BOOT` from the newest **host-scoped stamped** row
(control rows read on the trusted head before ` zot_last_err=`; `SOLEUR_ZOT_LOG_BOOT` markers via <!-- markdownlint-disable-line MD038 -->
their own `host=`; `SOLEUR_ZOT_LOG_DROPPED` rows carry `boot_id` but no `host=`, so they
corroborate and count on a boot already derived but can never select one), takes `B0` as the
earliest stamped dt on that boot — an in-window marker tightens it to ~provision time — and emits
one summary line: boot scope, delivery fields, every count, and the leak grade over envelope rows
at `dt >= B0` only. Any `grep`/`tail` read of the raw sets outside the pass is the defect the
probe's Guard Contract forbids. The separate `boot_marker(1)` / `--since 72h` delivery arm is
retired; in-window markers arrive through the same `SOLEUR_ZOT_LOG` result set and now tighten the
boundary rather than stand as independent proof.

**Exit 3, CANNOT ESTABLISH.** Three fail-loud states were added and none may collapse into an
exit-2 wait or a false verdict: no usable `boot_id` on any host-scoped stamped row (the boot
cannot be derived); a missing or non-integer pass summary (a probe defect, never a vacuous
zero-count); and credential-shaped envelope rows *outside* the gradable span (`ungraded…rows=N`,
named — unattributed evidence is neither FAIL nor PASS). The row-count floor is computed over the
bounded span `min(WINDOW_MIN, B0→newest-dt minutes)`, removing the systematic false
`below_expected_floor` every replace used to post for ~30 minutes. Residual, recorded not hidden:
boundary precision is ±5 min (heartbeat cadence), so a row in the (replace, first-heartbeat) gap
without an in-window marker is conservatively ungraded rather than mis-graded.

**Why this landed now.** #8278 was labelled `blocked` with a "re-evaluate when the script is
re-enrolled" clause, and three dated triage re-checks (the issue's own comment thread) confirmed the defect latent
under deferral. The operator elected to fix it ahead of re-enrollment — which is the ordering the
issue itself prescribes ("must land in the same PR as, or before, any PR that adds a directive"),
since a probe enrolled while unscoped would grade the next real straddle over mixed generations.

**Review-round hardening (PR #9607 panel).** The ten-seat review found the classification
predicate triplicated — and already drifted: boot selection and boundary derivation admitted any
control-channel row, while counting required the offset-0 `SOLEUR_ZOT_DISK ` anchor. A row that <!-- markdownlint-disable-line MD038 -->
merely *mentions* the marker (the control grep is a substring LIKE) could therefore pick the
evidence base. The rewrite hoists classification into the main awk rule (`Rcls`/`Risctl`/`Rhost`/
`Rboot`), so selection, bounding, and counting read one computed classification. The same round
added: a producer-freshness gate (`producer_silent`, two missed */5 ticks — residue must never
satisfy the floor), a total jq decode filter (a malformed-JSON-shape row can never halt the
stream), a keyed `k=v` summary in place of a 21-field positional read, per-occurrence
`Authorization:` scanning (a decoy mask can no longer cancel a real value on the same row), a
substance check on the Doppler-shape run (dot padding cannot post a public FAIL), value clamping
on producer fields echoed to the public comment, and an `n_other` bucket so unclassifiable grep
hits are counted rather than invisible.

## Amendment 2026-10-10 — the upload error line is classified on `func`, through the upload sub-quota (#9373)

Append-only; the sections above are unchanged. Three statements above stop being literally true and
are corrected here rather than edited in place.

- **A consumer must anchor on the parsed `message` field** (Consequences, the "shipped payload is
  not JSON" bullet) remains the rule for the gc classes and the crash classes. It does not hold for the PatchBlobUpload
  error line: zot's real line carries `message:unexpected error, removing .uploads/ files` and names
  the handler only in the parsed top-level `func`. The earlier `PatchBlobUpload*` message-prefix arm
  (07cf8ebcb0, #7444) matched zero real rows, so the line was rate-capped while the suite stayed
  green over a dead arm. `is_cap_exempt` now takes the parsed `func` as a second argument and
  classifies on the suffix `(*RouteHandler).PatchBlobUpload`. `func` is set by zot on every line, so
  the arm matches its VALUE; request-derived bytes are JSON-escaped into string fields and journald
  fragments do not parse, so they cannot spell a top-level `func` (T21 S6, S7, S9).
- **"The four classes are cap-exempt against their own 17-per-tick ceiling"** and **"the four
  measured evidence classes cap-exempt"** (both Consequences) are now:
  the gc classes, the crash classes and the boot config dump use the shared 17-slot lane; the
  func-keyed upload error line is admitted through the 8-slot upload sub-quota (#7555) that already
  existed inside that lane, via a tri-state return (0 shared lane, 2 upload sub-quota, 1 ordinary).
  Message arms are tested first, so a crash-class message logged from inside the upload handler
  keeps the shared lane (T21 S10).
- **Cost, recorded because it was not before:** a failed upload emits two rows (the error line and
  the paired HTTP 5xx row) and both draw from the same 8 slots, so about 4 failed uploads in a tick
  exhaust the sub-quota; the overflow is accounted as `reason=exempt_cap`, never silent, and the
  #7556 probe reads any non-`rate_cap` drop as TRANSIENT, never PASS (T21 S3b pins the sharing). The
  caps were deliberately not retuned: each retune is another cloud-init edit and another host replace.

## Amendment 2026-10-14 (#7530): rate-cap sampling and zot's clientIP field order are a consumed contract

Append-only; the sections above are unchanged. The Better Stack alert `registry_clientip_not_rfc1918`
(ADR-218 amendment of the same date) consumes, from the merge's push apply that creates it, two properties of
this shipper and of zot that earlier amendments describe without depending on:

- **Rate-cap sampling.** The alert grades only rows that reach Better Stack. Ordinary rows are
  rate-capped to 17 per tick, so detection is sampled over SHIPPED rows; a topology change would
  produce many public rows, which is adequate, and a low-rate public prober inside the high-volume
  private stream can be sampled out for some time. Rows the shipper drops stay in the host-local
  journald log under its size bound. Retuning the caps (#7456 item c, ruled no-retune on 2026-10-14)
  therefore also changes this alert's sampling.
- **zot's `clientIP` field order and name.** zot writes its own `clientIP` BEFORE `method`, `path`
  and `headers` (verified live 2026-10-14 against zot v2.1.22,
  `sha256:46f688dc26315a35a247e1784368829e66a67bf91de94c7d8d1645044fac1d5b`). The alert extracts the
  first `clientIP` so a later client-controlled copy cannot hide a real address; a version that
  renames or reorders the field would read as healthy forever (`treat_as_zero`). The alert's drift
  guard pins that digest, so a zot bump forces a re-check. The envelope prefix
  `SOLEUR_ZOT_LOG shipper=zot-log-shipper host=soleur-registry` and the `SOLEUR_ZOT_DISK` marker (each
  followed by a space) are likewise consumed at offset 0 of the stored row: changing either prefix
  requires changing the alert.
