# CTO rulings on the review of #14902, 2026-12-28

Ruled by CTO agent, 2026-12-28, on the panel findings at head deefa8b444. Verbatim. Summary rows: [decision-challenges.md](./decision-challenges.md).

CTO rulings, head deefa8b444. I ran `pure.sh`, one Sentry and one Cloudflare read (both read-only), and offline tests. No production act. Library = `bastion-host-replace-gate.sh`.

## PEND-1
**Decision:** (a), in the guard only.
**Rationale:** Cloudflare documents the state, and the wrong pass removes the only working connector. SEC-2 changes the same function, so do both together. Replace the counting in `_bhrg_cg_count` (after its `census_unavailable` return) with this filter, tested offline on 17 shapes:
```
def u: [.[] | (try .client_id catch null)];
def ok: type == "string" and test("\\A[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\\z");
[.result[] | select((.conns | type) == "array" and (.conns | length) > 0) | .conns] as $l
| [$l[] | select(any(.[]; (try .is_pending_reconnect catch null) != true))] as $s
| ([$s[] | u[] | select(ok)] | unique | length) as $k
| if $k >= 2 and ($s | length) >= 2 then "ok \($s | length)"
  elif any(.result[]; (.conns | type) != "array") then "conns_missing -1"
  elif ($s | length) >= 2 and any($s[]; any(u[]; ok | not)) then "ids_unreadable -1"
  elif ($s | length) == 0 and ($l | length) > 0 then "all_pending -1"
  else "ok \([($s | length), 1] | min)" end
```
A jq failure is `census_unavailable -1`.
- One serving, one pending: `ok 1`. The existing identity check judges the serving one. Build `ids` from serving entries only; keep `starts` on the full body (a later start is the refusing side).
- All pending: `all_pending`, refuses.
- `ids_unreadable` and `all_pending` follow the `conns_missing` path in guard and judge: a bastion target reads lock and state, and only `off` passes.
- Print `serving=<n> pending=<m>` on the target line.

Text: `CENSUS UNREADABLE: every listed connector is disconnected and Cloudflare still tracks it (is_pending_reconnect). That is not zero connectors. Wait 10 minutes, re-dispatch; if it repeats, take it to the owner.` No power-off advice here.
**Rejected:** (b), a named residual still removes the connector. Editing the shared census: out of scope.
**Unverified:** whether the live answer carries the field; the wrapper does not print it. After merge, a `plan_only` run must show `serving=2 pending=0`. `all_pending` in a healthy state would flip this. Add "print the field in `cloudflare-readonly.sh`" to #13918.

## SEC-2 / DI-2 / PAT-5
**Decision:** refuse when fewer than two distinct readable ids serve and one did not read (`ids_unreadable`). This replaces my Limit 2 ruling for the unreadable case.
**Rationale:** I reproduced the pass. "One or two?" is the same unknown as a missing `conns`, which already refuses. Today's read shows both ids readable, so the cost is theoretical.
Text: `CENSUS UNREADABLE: two or more live entries but fewer than two readable client_ids, so they may be one connector. Re-dispatch; if it repeats, take it to the owner.${wayout}`
**Rejected:** residual only. A census log of a healthy connector with no readable id would flip it.

## SEC-1 / DI-1
**Decision:** add a margin of **120 s**, not 60: `(( ra + 120 >= bt ))` refuses. No margin on `ra < created`.
**Rationale:** 17 s is not the bound. The sender's `--retry 1` obeys `Retry-After`, and `-m 8` does not cap that wait: in a local test, a 429 with `Retry-After: 12` took 12 s. The daily id service sets no timeout. A 60 s `Retry-After` gives about 77 s (that Sentry sends 60 is unverified). For `created`, a bastion connector starts only after its boot, so skew would have to exceed the boot.
Message: `it did not start more than 120 s before that send`. Residual: a `Retry-After` above about 100 s.
**Rejected:** 60 s; residual only.

## PAT-3
**Decision:** no separate code; the margin closes it.
**Rationale:** the wrong pick passes only if the live connector started before that second. An old id in flight across a restart arrives within the send delay, so `ra + 120 >= bt` refuses. For a web target a pass needs live id = sent id, which is sound.
Header clause: `two ids sent in one second are not told apart; the 120 s margin refuses either pick`.
**Rejected:** a new unread cause; it changes no verdict.

## UI-3
**Decision:** accepted false refusal, no code.
**Rationale:** the shape was never observed, the bastion's connector keeps serving, and the text already ends "take it to the owner". One observed census with such an entry flips it.
ADR and header: `Accepted false refusal: a web host replace refuses on an entry without conns even when the one readable live connector is the bastion's.`
**Rejected:** an extra id read in the judge for an unseen shape.

## STR-1
**Decision:** upheld as an accepted path; no guard form added.
**Compensating controls:** `bastion-boot-verify.sh:154` (the automated power-off still runs the guard first); `bastion-host.md:887-888` (owner's typed go), `:889-911` (proofs), `:913` (stop rule); plus the dial and pre-approved power-on below. No hook enforces this: `prod-write-defer-gate.sh:114` lists no Hetzner power action.
Header residual: `the hand power-off in bastion-host.md runs outside this guard, on written proofs, the owner's go and a deploy dial`.
**Rejected:** a guard form; it would refuse in exactly the states the section serves.

## AN-1 / UI-1 / OBS-1
**Decision:** replace the list with the one-id query plus control. The evidence is enough.
**Rationale:** I ran the block below: control 3 rows, web-2's id 0 rows, `SHOWN`. A lost send stays invisible, as it was in the list, so a proof is still required.

## AN-2
**Decision:** both commands in the runbook, one go for both, no script.
**Rationale:** the block reuses `_bbv_call`. Offline it passed on success, refused another server's name without sending, and failed on an action error. `poweron` was not run live.
**Rejected:** a script now; a new production-write path needs its own tests and review.

## UI-2 / AN-3
**Decision:** the proof is one successful `canary-status.yml` run dispatched after the power-off action reads `success`.
**Rationale:** the bastion is then off, so a success must come through another connector. A census listing proves nothing for several minutes (PEND-1). The last 12 runs took 28 to 50 s, and the environment has no reviewer rule.
**Rejected:** repeated census reads.

## ARCH-1
**Decision:** yes, an owner-accepted power-off trial.
**Rationale:** your disqualifier is not met. The dial shows a wrong one in about a minute. The undo goes through Hetzner's API, not the tunnel, and the connector unit is enabled at boot (`bastion-cloud-init.yml:550`, `:764`). Boot time after `poweron` is unmeasured; a full replace took 3 minutes.
**Rejected:** a reset (same outage risk, no proof of whose connector is live); waiting 24 h (proof 2 needs the bastion's id live, which it is not).

**Runbook text.** Replaces everything from "And all of these must hold:" to the section's end:

````
And all of these must hold:

- No `soleur-bastion` sent the live id in 90 days. This read-only check must print `SHOWN`; any other output is not an answer:

  ```bash
  doppler run --no-fallback --only-secrets SENTRY_ISSUE_RO_TOKEN -p soleur -c prd_terraform -- bash -c '
    source scripts/lib/bearer-curl.sh
    ev() { bc_curl bastion-sent-ids "Authorization:Bearer :SENTRY_ISSUE_RO_TOKEN" -- -sS --fail-with-body --max-time 20 \
      "https://de.sentry.io/api/0/organizations/jikigai-eu/events/?query=project%3Abastion-identity%20stage%3Atunnel_connector%20host_name%3Asoleur-bastion$1&statsPeriod=90d&dataset=errors&per_page=$2&sort=-timestamp&field=timestamp&field=stage&field=host_name&field=host_id&field=detail"; }
    live=$1; [[ "$live" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || { echo "not a full id"; exit 1; }
    known=$(ev "" 1 | jq -er ".data[0].detail | capture(\"connector_id=(?<i>[0-9a-f-]{36})\").i") || { echo "no known sent id: NOT SHOWN"; exit 1; }
    c=$(ev "%20detail%3A%22*$known*%22" 100 | jq -er ".data | length") && n=$(ev "%20detail%3A%22*$live*%22" 100 | jq -er ".data | length") || { echo "a read failed: NOT SHOWN"; exit 1; }
    echo "control rows=$c live rows=$n"
    if ((c > 0 && n == 0)); then echo SHOWN; else echo "NOT SHOWN"; exit 1; fi' _ <live client_id>
  ```
- Just before the power-off, `doppler run -p soleur -c prd_terraform -- plugins/soleur/scripts/cloudflare-readonly.sh tunnel-connections` still lists that id, and a `canary-status.yml` run on `main` concludes `success` with a line beginning `sandbox_canary={`.
- The jump is on web-1 ("The jump holder" above), and no deploy or registry run is in flight ("The drain" above).

**One go, before anything is sent.** The owner's typed go names the power-off, the power-on and the `canary-status.yml` dispatches before and after. The power-on then waits for nobody. The command, with `poweroff` or `poweron` and the server id:

```bash
doppler run --no-fallback --only-secrets HCLOUD_TOKEN -p soleur -c prd_terraform -- bash -c '
  source scripts/lib/bastion-boot-verify.sh || exit 1
  api() { _bbv_call "$1" "https://api.hetzner.cloud/v1/$2" | head -n -1; }
  [[ "$(api GET "servers/$2" | jq -r .server.name)" == soleur-bastion ]] || { echo "not soleur-bastion, or unread: nothing sent"; exit 1; }
  a=$(api POST "servers/$2/actions/$1" | jq -er .action.id) || { echo "$1: no action id, state unknown"; exit 1; }
  for _ in {1..20}; do s=$(api GET "actions/$a" | jq -r .action.status); [[ "$s" == success || "$s" == error ]] && break; sleep 3; done
  echo "$1 $2: $s"; [[ "$s" == success ]]' _ poweroff <server id>
```

**After it.** When it prints `success`, dispatch `canary-status.yml` at once. A `success` run with the `sandbox_canary={` line proves that another connector serves: go on to the replace. A listed id proves nothing, because Cloudflare lists a cut connector for several minutes. Power on at once if the power-off was sent but did not print `success`, if the id is gone from `tunnel-connections`, if that run ends any other way, or if there is no success 5 minutes after the power-off.

**When neither proof can hold** (web-2's connector restarted after the bastion died): the owner may accept a trial. Every condition in the list above still holds, and the live id is not the bastion's latest sent id. The go request says: "If this connector is the bastion's, `deploy.`, `ssh.` and `registry.` stop for about 5 minutes plus the bastion's boot." The steps are the same. If the trial ends in a power-on, do not repeat it: take it to the owner.

If any condition is missing, do not power the bastion off. Never restart it to get the evidence.
````

**ADR-327**, replace "The runbook's ... is the way out.": `The runbook's power-off opens it when the live id was seen beside the bastion's 24 h apart; otherwise only by an owner-accepted trial, judged by a deploy dial with the power-on approved beforehand.`
Also replace the dead-connector residual: `A dead connector counts as live only while Cloudflare lists it without is_pending_reconnect.`

## UI-4
**Decision:** add the sentence at the top of the replace steps; send PAT-1 and PAT-2 to #13918.
`Until #12868 PR 1 merges, ignore a run summary that says "Power it off in the Hetzner console now": follow "Powering the bastion off to pass the guard" below.`
**Rejected:** relying on "no replace before PR 1"; no gate enforces it.

## Rows (free numbers from F8-55 and G4-M25)
- **Margin:** sent = run_at+120 refuses; +121 passes. Mutants: margin dropped, `>=` to `>`, 121. Re-anchor G4-M9.
- **Unreadable ids:** F8-18 flips to refuse. Second id null, absent, uppercase, `conns:[null]`: refuse. Two readable plus one unreadable: pass. `off`: bastion passes, web refuses. Mutant: branch dropped.
- **Pending:**
  - Bastion serving, web-2 pending: bastion target is SOLE LIVE; web-2 target passes.
  - All pending refuses; with `off`, bastion passes, web refuses.
  - One of four conns pending is serving; field absent reads as today.
  - Mutants: field ignored; `any` to `all`; all pending read as 0; `ids` from the full body; `off` accepted for web.
- **Live form:** one serving plus one pending reads the identity; `all_pending` on a bastion target reads lock and state, never an id.

**Dissent:** none outstanding. These rulings amend my 2026-12-28 rows on Limits 2 and 5 and "Evidence before a bastion power-off".

## Addendum 2026-12-29: the final completeness check (V-4 to V-7)

The last check before the merge found no input that passes and should refuse. It found four gaps. The CTO agent ruled that
all four go to #12868 PR 1, must be on main before the bastion replace, and do not hold the guard PR.

**V-4, design.** State: two committed holders, the one live connector is the bastion's, web-2's is down, no bastion id in 72 h.
Both replaces refuse `IDENTITY UNKNOWN`, and each remedy names the other.

1. In `_bhrg_cg_judge`, only for a web target with one live connector, one full live id, no sent id in 72 h, two or more
   committed holders and one current `soleur-bastion`: query 90 days for that exact live id with the current `host_id`.
2. Filter stage, host_name, host_id and the full id again on the client side. One or more rows: pass, the live connector is the
   bastion's. No rows: `IDENTITY UNKNOWN`, as today. A failed read or a missing column: `BASTION ID UNREAD`.
3. Never use it for a bastion target, or when a different id was sent within 72 h.
4. Replace the circular remedy "a bastion replace" in the message, the table row and "Restoring web-2's connector".
5. Tests: match, no match, the old server's id, a failed read, a null column, a bastion target unchanged. Mutants: the host
   filter dropped, zero rows accepted.

It is safe because a match proves that the live connector runs on the bastion, so a web-2 replace cannot remove it. The CTO
agent ran the query shape read-only and got 10 rows for the previous server's id; the guard's own token was not tried on it.

**V-4, residual.** If the live id was never sent, or was last sent more than 90 days ago, every route refuses and the
connector keeps serving. The runbook must say so: replace nothing, take it to the owner.

**V-5, V-6, V-7.** The rulings are in the rows of `decision-challenges.md`.
