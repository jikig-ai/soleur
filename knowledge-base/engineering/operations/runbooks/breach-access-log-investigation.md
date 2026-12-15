---
category: security
tags: [breach, gdpr, art-33, access-logs, key-exposure, rls, supabase]
date: 2026-08-26
triggers:
  - anon key exposed
  - service_role key leaked
  - publishable key shipped in a client bundle
  - credential found in git history
  - RLS disabled on a public table
  - suspected unauthorized access
  - was the leaked key actually used
  - reachability confirmed but access unknown
  - access log investigation
  - jump path compromise
  - CI SSH key compromise
  - bastion compromise
---

# Runbook — breach access-log investigation (was the exposure actually used?)

**Status:** active
**Owner:** engineering / security, escalating to CLO
**Promoted from:** the `GATE G-ESCALATE` blockquote in
`knowledge-base/project/plans/archive/20261013-032858-2026-06-29-security-inngest-prd-enable-rls-lockdown-plan.md`
(§Escalation status at plan time). That plan ran the procedure once and the post-mortem called
it reusable; it lived nowhere durable until now.

## When to run this

Run it whenever *reachability* of personal data is confirmed but *actual access* is not — an
exposed key, an RLS gap on a public table, an over-broad grant. The distinction is the whole
point: **reachability alone does not start the GDPR Art. 33 72-hour clock.** Evidence that
personal data was actually accessed by an unauthorized party does. This procedure is what
turns "we don't know" into one of three defensible answers.

It is blocking: run it **before** remediation, because remediation can destroy the evidence
that would have answered the question.

## Step 1 — Key-exposure check (anon AND `service_role`)

Determine whether the project's **anon / publishable** key was ever published or embedded —
client bundles, git history, public docs, Doppler audit log. For a dedicated backing project
the anon key is expected to live only in the dashboard and Doppler and never to have shipped
in a client; confirm that rather than assuming it.

**Also check the `service_role` key.** `service_role` bypasses RLS entirely, so if it leaked
the breach surface is total and the RLS posture is irrelevant to the question. Same three
places: git history, CI logs, Doppler audit.

## Step 2 — Establish the actual log-retention horizon FIRST

Do this **before** looking for hits. A "zero hits" result over a window shorter than the
exposure window is *absence of evidence, not evidence of absence* — and once that zero has
been written into a record, it is very hard to un-write.

Run the helper over the candidate window and read the **verdict**, not the count
(runbook: [`supabase-log-query.md`](./supabase-log-query.md)):

```bash
doppler run -p soleur -c prd -- \
  scripts/supabase-logs-query.sh --ref <project-ref> --source postgres_logs \
    --since <candidate-window> --json
```

- Exit `0` / `COVERED` — the window is genuinely covered. This is your horizon so far; widen
  and repeat.
- Exit `3` / `INCONCLUSIVE` — the window is **not** covered. The boundary between the last
  `COVERED` window and the first `INCONCLUSIVE` one is the horizon you can actually assert.

Two rules that follow from measurement, not from the vendor's documentation:

1. **Never take the horizon from a tier page or a retention setting.** The published guard on
   this endpoint's window is not enforced, and the empirical cap is undocumented and moves.
2. **Never establish the horizon by comparing row counts across windows.** A *wider* window
   returning *fewer* rows is a measured behaviour of this endpoint, so a count comparison can
   be read backwards. The coverage verdict is the instrument; the count is not.

Measurements behind both rules:
[`supabase-management-api-log-contract.md`](../../../project/specs/feat-one-shot-supabase-analytics-logs-endpoint-migration/supabase-management-api-log-contract.md)
§Confirmed from the plan.

## Step 3 — Access-log analysis over the exposure window

Pull request logs over the exposure window, filtered to anon-authenticated requests against
`/rest/v1/*` and `/graphql/v1`.

**Justify the window's start** from the true exposure start — the project-creation or
first-public-table-served date from the provisioning config — not from a table's
`relfilenode` ctime. The end is the remediation date.

```bash
doppler run -p soleur -c prd -- \
  scripts/supabase-logs-query.sh --ref <project-ref> \
    --source postgrest_logs --source auth_logs \
    --since <exposure-start> --until <remediation-date> --json
```

**A source that has never emitted cannot exonerate anyone.** If the helper reports a source
`UNINSTRUMENTED`, its zero carries no information at all and must not be recorded as a clean
result — take the instrumented alternatives the helper names in the same block and re-run
against those. This is not hypothetical: `edge_logs` produced zero rows across an entire
30-day live period on prd (evidence file, §Confirmed from the plan, finding E), and a
2026-06-29 investigation reached for exactly that source.

## Step 4 — Branch on coverage (three ways, and only three)

| Finding | Verdict | Action |
|---|---|---|
| Evidence of actual unauthorized anon / `service_role` access | **BREACH** | **STOP.** Route to the CLO / legal-threshold path — Art. 33 72h clock, Art. 30 record. Capture timestamps and IPs. |
| Logs cover the FULL window and are clean | **CLEAN** | Proceed with remediation. Record the negative finding — window, queries, zero hits — plus an Art. 30 note reading "no breach — reachability only, remediated". |
| Logs do NOT cover the full window | **INCONCLUSIVE** | Not clean. Record the window *actually* covered, route the residual-window decision to the CLO, and state the coverage limitation explicitly in the Art. 30 note. |

**Never silently conclude "no breach" from a partial pull.** INCONCLUSIVE is a real verdict
with its own escalation path, not a softer way of saying clean. The helper's exit `3` exists
so that this branch cannot be taken by accident.

## Step 5 — On confirmed key exposure, rotate

If Step 1 confirmed exposure of either key, escalate **and rotate it**. Revoking grants
protects the locked tables, but rotation is the clean remediation and de-risks any window
before the lockdown applies.

## Recording the outcome

Whichever branch fires, the record must carry the window requested, the window actually
covered, the per-source instrumentation status, and the verdict — as one block. A count
separated from its verdict is how a partial pull becomes a clean bill of health three
documents downstream.

## Addendum — 2026-09-14 (#7945): qualified sub-states of INCONCLUSIVE

Append-only. Step 4 stays "three ways, and only three": BREACH, CLEAN, INCONCLUSIVE. This
addendum admits a **qualifier** on the third branch, not a fourth branch.

An INCONCLUSIVE verdict routes "the residual-window decision to the CLO" (Step 4). That
decision has its own outcomes, and a record that carries only `INCONCLUSIVE` cannot show
how it was closed. Determinations may therefore write the verdict as
`INCONCLUSIVE-<QUALIFIER>`, where the qualifier records how the CLO closed the residual
window — never a softer way of saying clean, and never a promotion out of the branch:

| Qualifier | Meaning |
|---|---|
| `INCONCLUSIVE-EXHAUSTED` | Every instrument available to the controller, including processor assistance under GDPR Art. 28(3)(f), was run and could not answer. Closed on Art. 32 reasonable-steps grounds. |
| `INCONCLUSIVE-BY-DECISION` | An instrument remained available and the controller declined to run it. Closed on a recorded decision with its reasons. Weaker than EXHAUSTED, and the record must say so. |

Either form is still the INCONCLUSIVE branch: the window actually covered is recorded as
not covered, the coverage limitation is stated, and any later evidence re-opens on the BREACH
path. In a §Recording-the-outcome block, write the branch first and the qualifier as a
sub-state — `INCONCLUSIVE (sub-state BY-DECISION, #7945)` — so the enum stays greppable.
First use: `knowledge-base/legal/audits/2026-09-07-clo-determination-7797-credential-exposure-art-4-12.md`,
2026-09-14 addendum.

## Addendum — 2026-12-07 (#13598, #12867 J-log): the jump path and a CI-key compromise

Append-only. A new trigger, and where its clock starts. Basis: the CLO's C4 answer for PR #13428
(`knowledge-base/project/specs/archive/20261206-103103-feat-one-shot-12867-host-edit-pr-b/c4-clo-answer.md`).

**Triggers.** Any of: the CI SSH key (the key `soleur-jump` accepts) may be exposed; the bastion may be
compromised; or a `soleur-jump` login nobody can tie to a workflow run.

**When the clock starts.** Reaching a web host or the git-data host through the jump path is a personal
data breach (Art. 4(12)): those hosts hold users' data and repositories, and the CI key is root on the web
hosts. Root on a data-holding host can erase what would show access, so once an onward intrusion is
confirmed, count the 72 hours (Art. 33) from becoming aware of the intrusion, not from finding evidence of
data access. A compromise of the bastion alone, with no onward access, is a security incident, not by
itself a breach: it holds no user data and relays SSH it cannot decrypt.

**The read.** From the replace that boots it, the bastion posts every `soleur-jump` login, failed login and
new jump connection to its own Better Stack source, normally within about a minute (ADR-327, 2026-12-07
addendum). A post that fails is retried, so a line can arrive late; the reader places every line by its own
time, not by when it arrived. Read the window, read-only:

```bash
doppler run -p soleur -c prd_terraform -- bash scripts/bastion-jump-log-read.sh --since '<UTC start>' [--until '<UTC end>']
```

Its last line is always `SOLEUR_JUMP_LOG_VERDICT outcome=<...> reason=<...> ...`. `reason=none` is the only
reason that means the log covered the window (a line at or before its start and one after its end, a line at
least every two hours, no `gap`, `refused` or new-host `start cursor=fresh`). Without `--until` the read covers up
to the newest line that proves the log was flowing; `until=` says how far that is (if that line is over two hours
old the reason is `stale`). Exit 0 `no-jump-use`, 4 `jump-use`, 2 not covered, 3 `outcome=no-verdict`. Map it
onto Step 4, first matching row wins:

| Reader result | Step 4 verdict for the jump path |
|---|---|
| any result, under the "bastion may be compromised" trigger, for the part of the window after the earliest possible compromise time | **INCONCLUSIVE**: root on the bastion holds the ingest token, can stop the emitter and can post lines that pass the grammar, so the log proves nothing after that time. Lines posted before it still stand (the token cannot delete). The legal reading of this INCONCLUSIVE is the CLO's. |
| exit 3 `reason=grammar` (a row the emitter never posts) | **INCONCLUSIVE**, and open the "bastion may be compromised" trigger: someone holding the ingest token posted it. |
| `jump-use` (exit 4 or 2) with a line not matched to a run (below) | **BREACH** path: route to the CLO now. Record each line (time, `src`, `key_fp`, `dst`). |
| `jump-use` exit 4 (`reason=none`), every line matched | **CLEAN** for the jump path, with the matched runs recorded. |
| `no-jump-use` exit 0 (`reason=none`), with `until=` at or after the window's end | **CLEAN** for the jump path. |
| anything else: exit 2 (`jump-use` or `not-flowing` with a reason other than none), `until=` short of the window's end, or exit 3 | **INCONCLUSIVE**: the window is not covered. Record the `reason=`. |

**Matching a line to a run.** The jump is used by the workflows that dial a host through the bastion (the bridge
callers; every deploy while `local.jump_holder = "bastion"`). For each `EVENT` line take the runs of those workflows whose jobs
were running at its time (`gh run list` around it, then `gh run view <id> --json jobs` for job start and end).
`failed` and `denied` lines are matched the same way; one that matches no run is unmatched. Under the "CI SSH key
may be exposed" trigger a match by time is not enough: the stolen key carries the same `key_fp`, and the key's
`from=` restriction makes every `src` the same. There, a run is matched only when its count of `accept` lines and
its set of `open dst` equal the dials its own log shows; an extra line, or a run whose dials cannot be read, is
unmatched. `open` lines are a lower bound: the nft log row's 30-a-minute allowance is shared by every destination,
so in a burst a dial can leave no `open` line. Count `accept` lines first; an `open` short of a run's dials is not
by itself unmatched, an `open dst` the run never dialled is.

**Rehearsal windows (#12867 J-b1).** While `local.jump_holder = "web-1"`, the one workflow that logs in to the bastion is
`jump-dial-probe.yml` dispatched with `arm=via-web-2`, from web-2's address. Each such run's
`[started_at, completed_at]` is recorded in `knowledge-base/engineering/operations/jump-flip-evidence.md`;
a line inside a recorded window is matched to that run when its `open dst` set is within web-1, web-2 and git-data
on port 22 and the window's count of `accept` lines does not exceed the run's own bastion dials (its
`SOLEUR_JUMP_REHEARSAL` stage lines show them: per target, one banner read and one host-key dial). Any other line
before the flip, and any accept beyond that count, is unmatched: the CI key from web-2's address inside a window is
otherwise indistinguishable from the run.

**After a replace.** The replace that boots the log posts `start cursor=fresh` at first boot, before the host is
ready. A window that holds it reads `reason=start` for good; read from the start line's time plus one second
(`--since` from the replace run in `gh run list --workflow bastion-host-replace.yml`) and expect `no-jump-use`
once the first `alive` line is posted, about an hour after boot.

Scope: this reads the bastion only. Whenever `local.jump_holder` in `apps/web-platform/infra/tunnel.tf` is `"web-1"`
(before J-b2 or after a J-c drain), web-1's sshd is not in this source, and the read says nothing about that path.
While `local.jump_holder` is `"bastion"`, every CI jump login crosses this source. A CLEAN here never clears another
path to the same hosts.
