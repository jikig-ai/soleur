---
category: operations
tags: [sentry, better-stack, credential-broker, egress-chain, approval-queue, issue-11637]
date: 2026-12-11
updated: 2026-12-29
---

# Credential broker alerts (#11637)

Five Sentry issue alerts cover the credential broker. This runbook has one section for each, plus a section for the
`egress-chain` Sentry issues that have no alert rule. All five rules are in
`apps/web-platform/infra/sentry/issue-alerts.tf` and `alert-reference.json`. The push to `main` applies them
(`apply-sentry-infra.yml`).

| Alert | Fires on | Observability layer | Emitter |
|---|---|---|---|
| `credential-vend-refused` | a vend refusal for an alerted reason | Sentry (issue alert) + Better Stack (the `credential-vend refused` warn line) | `reportVendRefusal`, `server/credential-broker/vend-audit.ts` |
| `approval-vend-unshown` | an Owner's approve refused with AP409 (the card did not show the current request) | Sentry (issue alert) + Better Stack (the op's warn line) | `APPROVAL_OPS.vendUnshown`, `server/approval/ops.ts` |
| `egress-chain-dead` | a live credential chain stopped | Sentry (issue alert) + Better Stack (`SOLEUR_EGRESS_CHAIN_DEAD`) | `markChainDead`, `server/egress-chain.ts` |
| `egress-chain-refused` | a B-1-admitted session got no chain (`mint-failed` or `spawn-failed`) | Sentry (issue alert) + Better Stack (`spawn-step-failed`) | `reportEgressChainRefused`, `server/egress-chain.ts` |
| `egress-chain-flag-unreadable` | the broker flag is unreadable while the env mirror reads 1, and the internal-test list did not answer that the workspace is not on it (or boot detects `FLAG_CREDENTIAL_BROKER=1` with no Flagsmith client) | Sentry (issue alert) | `reportBrokerFlagUnreadable` / `verifyBrokerMirrorBootPosture`, `server/credential-broker/b1-seam.ts` |

Each rule has an empty trigger group, so every matching event sends an email. The throttle is `frequency_minutes` per
Sentry issue (52, 53, 51, 54 and 55). Every emitter sets a fingerprint, so each discriminator gets its own issue:
`(reason, subreason)`, the approval row, the chain stage, or `(mirror, subreason)`. **Resolve an issue after triage. Never archive it:** an
archived issue stops paging.

The broker ships dark: the `credential-broker` flag is off in Flagsmith, so none of these alerts can fire until it is turned
on for a workspace. `FLAG_CREDENTIAL_BROKER` is only its environment mirror: reading 0 there does not prove the broker is off. A session's environment and chain are fixed when the session starts, so a flip to on
takes effect at each conversation's NEXT session. A flip to off also reaches a running session in two ways: the hook
re-reads the flag on every GitHub request, a read it would forward without a credential included, and refuses it (`flag-off`), and a warm re-resolve that reads the flag
as off disposes the live chain (cause `flag-off`), which sends one notice to the agent and no `egress-chain-dead`.

Every step below reads data. None needs a host shell.

## Reading the data

**Sentry layer.** The alert email links to the issue. Read its latest event:

```bash
doppler run -p soleur -c prd -- scripts/sentry-issue.sh --latest-event <issue-id>
```

`scripts/sentry-issue.sh` takes an issue id, not a query. To list the events behind a tag, use the org events endpoint
with the same read-only token (runbook `sentry-issue-read.md`):

```bash
doppler run -p soleur -c prd -- sh -c 'curl -sS -H "Authorization: Bearer $SENTRY_ISSUE_RO_TOKEN" \
  "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/?dataset=errors&query=op:egress-chain-dead&field=id&field=timestamp&field=stage&statsPeriod=24h"'
```

**Better Stack layer.** Only pino lines at warn or above reach Better Stack (`app_container_warn_filter` in
`apps/web-platform/infra/vector.toml`). An info line stays on the host and cannot be read without a host shell. Each
section below says which of its lines ship.

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 1h --grep '<marker or session id>'
```

The script returns the newest rows, 100 of them unless `--limit` says otherwise, and the limit counts every row, before `jq` picks
any. So if a query returns as many rows as its limit, older ones are missing: an empty list or a low count is then no proof.
Raise `--limit`, or keep `--since`, set `--until` to the time of the oldest row you got (the first line), rounded UP to the next
whole second (`YYYY-MM-DD HH:MM:SS`, UTC), and repeat until fewer rows than the limit come back. Rows of that second come twice:
count each once. If the oldest time does not change, raise `--limit`. A shorter `--since` does not help: it returns the same
newest rows. To check, run the command without its `jq` part and count the rows.

## credential-vend-refused

**Layer:** Sentry, the warning event `credential-vend refused`. It has two tags, `reason` and `subreason`, and no
feature or op tag (CLO B-4). Its `extra` holds only the B-4 keys: `session` (the conversation id), `request_id`,
`source` (`decision` or `intercept`), `host`, `method`, `class`, `outcome`, `approval_id` and `action_sha256` (12 hex).
**Better Stack:** the same fields in the warn line `credential-vend refused`, written on EVERY refusal. The Sentry
event is debounced to one per (reason, subreason) per 10 minutes per process, so count refusals in Better Stack, not
in Sentry:

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 6h --limit 1000 --grep 'credential-vend refused'
```

A client that repeats a refused request writes a line each time, so check the limit as "Reading the data" says.

The rule has five disjoint groups. Every other refusal is the broker working as designed and pages nobody (AC-A28).
That covers no-approval, pending, cap, denied-recently, a consume rejection such as expired, and flag `off`.
It also covers a REST write whose body the Owner's card cannot show whole (#13872): `body-too-large` / `body-over-card-cap`
(over 64 KiB) and `invalid-action` / `body-not-showable` (not a plain JSON object of the members the card knows). The agent is
told how to fix the request. The line never holds the text or its size.
It also covers the pushes the broker never makes ("Refused pushes" below), except the one of group (d).

These Sentry events tell why a REST card was not shown, or was shown without its content. None of them pages, except
`op:approval-key-unavailable`, and none holds the text:

- `op:approval-notify-failed` with `extra.channel` `ws-card`: the first send of the card failed. The inbox row is still there.
- `op:approval-landing-unverifiable`: the approval's own page could not verify or show the stored request.
- `op:approval-reattach-failed` (any approval card, not only REST): the server could not send a card again when a viewer
  reconnected. With `extra.cause`, one card failed and the others are still sent: `render` (the view could not be built),
  `hash-mismatch` (the stored action does not match its hash, or a row from a release before #13872 has no body) or
  `no-canonical-action` (the row's action is missing or malformed). Without `extra.cause`, the whole step failed and the
  remaining cards were not sent.
- `op:approval-card-content-missing` (browser): a pending REST card arrived without its content, so it has no Approve button.
  The usual cause is a web host on an older release than the tab. Compare the deployed release across hosts, then reload.
- `op:approval-vend-flag-read-failed` with `extra.stage` `reattach`: the broker flag could not be read when a viewer reconnected,
  so the card was not sent again.
- `op:approval-key-unavailable`: the hash key is unset, so the server sends no card again. Its own alert sends an email.

| Group | reason / subreason | Meaning | Action |
|---|---|---|---|
| (a) | `approval-unavailable` / `key-unavailable` | The approval hash key (`SENTRY_USERID_PEPPER`) is unset or empty in the container. Every gated action is denied. | Same cause as the `approval-key-unavailable` alert. Restore the secret in Doppler `prd` and redeploy the image. A host is never edited in place. |
| (a) | `approval-unavailable` / `list-failed[:code]`, `list-timeout`, `consume-timeout`, `create-timeout`, `rpc_error[:code]`, `bad_payload` | The approval store (Supabase RPC) failed, timed out or answered in a shape the broker could not parse. The request was refused before any approval was spent, except `consume-timeout`, where it may have been spent. | Read the code with the table below. Check the approval-queue Sentry issues from the same window (`feature:approval-queue`) and Supabase's status. |
| (a) | `approval-unavailable` / `create-mismatch`, `hash-divergence` | The vend create answered a row bound to another action, or an APPROVED row whose hash the hook's key does not reproduce (CTO R4). Both mean the hook and the dispatcher disagree on the key or the action builder. | A deploy skew or a pepper rotation in progress. Compare the deployed release with the previous one. If it repeats across sessions, turn the flag off for the workspace (`soleur:flag-set-role`) and open an issue with the `request_id`. |
| (a) | `approval-unavailable` / `web-read-failed` | The session's web-access setting could not be read. The request was denied and the session was not latched (F85). | Transient read failure. Check the Supabase status. It is a repeat only if many sessions show it. |
| (a) | `internal` / `body-shape`, `pending-no-id`, `create-outcome`, `exception`, `stand-in`, `none`, `unknown` | A defect in the broker core or the carrier: a body in the wrong shape, a pending row with no id, a create outcome no create produces, an exception inside the core (`exception`; since #14892 also a fault of the GraphQL rewriter, never a bad query), or a credential stand-in the byte scan cannot vouch for. | Not an operator fault. Open an issue with the subreason, `request_id`, `source` and `class`. Many events from one release mean a regression: turn the flag off for the affected workspaces with `soleur:flag-set-role`. |
| (b1) | `consume-failed` / `rpc_error`, `rpc_error:<code>` | The consume RPC failed. The approval may or may not have been spent. The agent was refused, and if the row was spent the Owner approves again. | Read the code with the table below. |
| (b2) | `consume-failed` / `unknown` | The consume answered a reason the broker does not know: the database function and `server/approval/service.ts` disagree. | A migration/deploy skew. Check that the latest migration reached prd and that the deployed release is the expected one. |
| (c) | `flag-off` / `read-failed` | The read of the `credential-broker` flag failed: the Flagsmith read threw, or the hook's flag re-read over the session channel did not answer within its deadline (a slow or stalled dispatcher). The broker treated the flag as off (fail closed). | Check the shared Flagsmith reader's own Sentry issue from the same window (it reports every flag read failure) and Flagsmith's status. With no Flagsmith issue, search Better Stack for `op:channel-dep-timeout` for the session: it is logged when the dispatcher took longer than the hook's own deadline for that request (`deadline_ms` 3000 for list and consume, 5000 for flag, web access and create; the first per type per chain, later ones counted in `dep_timeouts` on the chain's end line). The hook can refuse earlier, when the shared 4.5 s revocation budget runs out first. That refusal leaves no line; then read host_metrics for the window. `fell-back` (answered from the env mirror) is not paged. |
| (d) | `invalid-action` / `default-branch-unknown` | The repository's default branch could not be read or used when the session started, so the broker refuses every push of that session (#14893). Reads still work. | See "A default branch that was not read" below. |

RPC codes (`VEND_RPC_CODES`; any other code is dropped and the subreason is the bare token):

| Code | Meaning |
|---|---|
| `57014` | statement timeout |
| `57P01`, `57P03`, `08006` | the database shut the connection, cannot accept connections now, or the connection failed |
| `53300` | too many connections |
| `40001`, `40P01`, `55P03` | serialization failure, deadlock, lock not available (contention, usually transient) |
| `42501` | permission denied: a grant is missing (a migration or role change) |
| `42883`, `PGRST202` | the function does not exist in the database or in PostgREST's schema cache (a migration not applied, or a cache not reloaded) |
| `PGRST000`-`PGRST003` | PostgREST could not reach the database or its connection pool timed out |
| `PGRST301`, `PGRST303` | the JWT PostgREST received was rejected |
| `bad_payload` | the RPC answered a body the broker could not parse |

### A default branch that was not read

For group (d). First step: ask for a new conversation, which reads the branch again. The email needs a live chain, and the chain's own token
is minted after this read, so the App's key and its access to the repository worked then.

If the same workspace repeats it, read the report `op: broker-default-branch-resolve` (`readBrokerDefaultBranch` in
`server/cc-dispatcher.ts`). It is sent at the START of the session, which can be an hour or more before the email. Its `conversationId` equals
the email's `extra.session`; that is no Sentry tag, so search Better Stack:

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep '<extra.session>'
```

- `reason: unusable-answer`: GitHub answered with no name, or with one the broker does not accept (over 255 characters, with a space or control
  character, or starting with `refs/`). A new conversation does not help. Open an issue.
- `reason: read-failed` with a `status`: GitHub's answer to the read.
- `reason: read-failed` without a `status`: no usable answer in 3 s (none at all, or a 5xx each time), a network error, or a failure before
  the read. `errName` says which class of error it was. These log lines of the same time say more, if there are any: `GitHub API fetch
  failed — retrying` (with `status` or `err`), `401 on installation token` and `Failed to generate installation token` (with `status`). `Customer installation
  binding refused` (with `state`) is written once for each installation and process, so it can be older than the report.

### Refused pushes

An approval does not release any of these (`classifyRequest` in `server/credential-broker/classify.ts`, all but the last row
through `pushRefusal`; ADR-325, amendment of 2026-12-29, #14893). The line has `source: intercept` and never holds the ref's name. Only `default-branch-unknown` emails.

| reason / subreason | The push that gets it |
|---|---|
| `invalid-action` / `default-branch-unknown` | Every push of a session whose default branch could not be read or used. See group (d). |
| `invalid-action` / `too-many-updates` | A push of more than one ref, such as `--tags` or `--all`. |
| `invalid-action` / `delete` | A push that deletes a ref. |
| `invalid-action` / `ref-outside-heads` | A push of a tag or any other ref outside `refs/heads/`. |
| `invalid-action` / `default-branch` | A push to the default branch, `main` or `master`. |
| `invalid-action` / `push-option` | A push with a push option. |
| `invalid-action` / `receive-pack` | A push body the broker could not parse, one with no ref update, or one with a ref name git does not allow. |

### Refused reads

The broker refuses fewer reads since PR-3e. A read of another repository goes on to GitHub without a credential
(`classifyRequest` in `server/credential-broker/classify.ts`; ADR-325, amendment of 2026-12-26). Such a forwarded read
writes no `credential-vend` line, so its absence here says nothing about whether it was sent.

A read that is still refused writes the usual line, with `source: intercept`. None of the reasons below pages:

| reason / subreason | The read that gets it |
|---|---|
| `graphql-refused` / `graphql-write` | A GraphQL mutation or subscription. |
| `graphql-refused` / `graphql-search` | A GraphQL search. gh sends one for a filtered list, such as `gh pr list --label`. |
| `graphql-refused` / `graphql-repository` | A GraphQL query on another repository, or one that follows a link of an own item too far. |
| `graphql-refused` / `graphql-field` | A GraphQL query with a field, argument or id that `graphql-fields.ts` does not have. Many of these after a new gh version mean that its queries changed: run `test/infra/egress-chain/capture-gh-queries.sh`. |
| `graphql-refused` / `graphql-form` | A GraphQL request that does not parse, is over a limit, has a directive or two operations, or is not a JSON POST to exactly `/graphql`. |
| `graphql-refused` / `graphql-projects` | A GraphQL query with project cards. Expected: gh asks for them in some views, ignores the refusal and shows the rest. |
| `not-allowlisted` / `outside-allowlist` | On another repository: push discovery (`class: push-discovery`), a git address in an unusual spelling, a Git LFS request (a download or listing locks), or a GET or HEAD that carries a body. On `uploads.github.com`: every read. |
| `not-allowlisted` / `no-repository` | An address that names no repository the broker can read, when it is on `codeload.github.com` or `uploads.github.com`, is push discovery or a Git LFS address, or carries a body. Also `/event-subscriptions` on `api.github.com`: gh asks it by itself, so it needs no action. |
| `unclassified` | On the session's repository: a read on any host that carries a body, a Git LFS request that is not a plain download (listing locks included), a git address in an unusual spelling, or an address on `codeload.github.com` or `uploads.github.com` that has no rule. |
| `invalid-action` / `method-override` | A GET or HEAD with a method-override header, or with `_method` or the name of such a header in a parameter's name. In a value it no longer refuses. |
| `invalid-action` / `framing` | A request that asks for a protocol upgrade, or whose length headers disagree with its body. |
| `invalid-action` / `encoding`, `content-type` | A body encoding or type the broker does not read. |
| `invalid-action` / `request-target` | An address whose path has an escaped `/` or `%` (`%2F`, `%25`) or an empty segment (`//`), one with a `;` anywhere, or another form the broker does not read. A branch name with a slash in a path, such as `branches/feat%2Fx`, gets it. |
| `invalid-action` / `placeholder-position` | The session's stand-in somewhere other than the one `Authorization` header. |
| `body-too-large`, no subreason | A body over 3 MiB, also after unzipping: a `git fetch` that lists very many commits, or a GraphQL request. |

List them, newest last. A `git fetch` and a Git LFS download are POSTs, so the query leaves out what the broker classified as
a write (`rest`, `git-push`) and does not select on `method`. A request refused before classification, or a write with no rule,
has class `unknown` and is listed too. The limit counts refused writes as well: see "Reading the data".

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 6h --limit 1000 --grep 'credential-vend refused' \
  | jq -r '.raw | fromjson | .message | if type == "string" then (fromjson? // empty) else . end | objects
      | select(.msg == "credential-vend refused" and .class != "rest" and .class != "git-push")
      | "\(.session) \(.request_id) \(.host) \(.method) \(.class) \(.reason) \(.subreason // "-")"'
```

**Action.** None for a single line: the agent got the reason in its reply. The same reason in many sessions after a release
is a regression in the classifier: open an issue with the `request_id`, `reason` and `subreason`, never a path.

## approval-vend-unshown

**Layer:** Sentry, the warning event with `feature:approval-queue`, `op:approval-vend-unshown`, the tag `approval_id`
and the fingerprint `["approval-vend-unshown", <approval id>]`, so each approval row is its own issue. `extra` holds
`conversationId` and `userIdHash`. **Better Stack:** the warn line
`Approval gate: a credential vend approve was refused because the approver was not shown the current request`.

**Meaning.** An Owner pressed Approve on a credential vend card or landing page that did not show the current request:
a stale tab, or an old client that sends no request hash. Nothing was recorded. The row is still pending, and the card
shows its out-of-date state.

**Action.** One event is a user reloading a stale page and needs nothing. Many rows in a short window, or the same row
again and again, mean the client and server disagree on the request hash. Causes: a client bundle older than the server
after a deploy, or an action builder that drifted. List the rows:

```bash
doppler run -p soleur -c prd -- sh -c 'curl -sS -H "Authorization: Bearer $SENTRY_ISSUE_RO_TOKEN" \
  "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/?dataset=errors&query=op:approval-vend-unshown&field=approval_id&field=timestamp&statsPeriod=24h"'
```

Then compare the first timestamp with the latest web-platform deploy (`gh run list --workflow web-platform-release.yml --event workflow_run -L 5`).

## egress-chain-dead

**Layer:** Sentry, the error event with `feature:egress-chain`, `op:egress-chain-dead`, the tag `stage` and the
fingerprint `["egress-chain-dead", <stage>]`. `extra` holds `conversationId`, `last_ok_ms` (time since the last
answered probe), `pid_alive`, `exit_code`, `signal`, `uptime_ms` and `rss_kb_last`. **Better Stack:** the warn line
`SOLEUR_EGRESS_CHAIN_DEAD session=<conversationId> reason=<stage>`, and the chain's scrubbed child lines at warn (see "Child
lines" below):

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 2h --grep 'SOLEUR_EGRESS_CHAIN_DEAD'
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 2h --grep '<conversationId>'
```

**Meaning.** A chain that was live stopped. It fires only from the watchdog or an exit handler that finds the chain still
live (F3): a disposal (web access off, flag off, session end, the token's expiry) never fires it. The chain is then
disposed. Its process group is killed, its token revoked and its directory removed. The session loses broker GitHub
access: the agent gets a one-time notice, and while the session's forwarder still runs, its next GitHub request gets a
fixed 503. `git` and `gh` report that as a proxy error or HTTP 503 and do not show the reply body; the notice is what
explains the cause to the agent (after `forwarder-exit` there is no forwarder to answer, so the request fails to
connect). A new
conversation gets a new chain.

| Stage | What stopped | Read first |
|---|---|---|
| `probe-timeout` | The hook stopped answering: 3 probes missed, 5 s apart | `rss_kb_last` against the hook's 128 MiB heap cap; `pid_alive` |
| `hook-exit` | The hook process exited | `exit_code`, `signal` (`SIGKILL` with a high `rss_kb_last` points at memory). `SIGKILL` without a kernel line proves nothing by itself. A `hook-fault` event with `fault_op` `uncaught` at that time means that our own hook ended the group after an error; a protocol break ends it too and writes no line |
| `injector-exit` | The injector (the iron-proxy binary in the image) exited or failed to spawn, exit code 0 included | `exit_code`, `signal` (relayed by the hook; both null for a spawn failure), then the session's child lines just before the event. `SIGKILL` points at memory first, not at the image: the kernel is set to end a chain before the app (#14436). The chain that ends need not be the cause: an agent's command or a cron job that fills the container ends chains first too. The process named by `invoked oom-killer` asked for memory last, which is a hint and no proof. Query: `Killed process`, under "`attempts` and `reason`" |
| `forwarder-exit` | The session's egress forwarder exited | `exit_code`, `signal` |
| `route-latched` | The forwarder could not connect to the injector's tunnel listener and latched the inject route dead, though the injector may still be running | the forwarder's `inject-route-latched` warn line for the session in Better Stack; `pid_alive`. A latch after the arming chain already ended is logged at info with `chain: "ended"` and is not a chain death (expected after token expiry, flag-off or a superseded chain). |

**Action.** One event is one session. Nothing needs a restart, because the next session spawns a new chain. When
`signal` is `SIGKILL`, run the `Killed process` query under "`attempts` and `reason`" first, with a `--since` that covers that time:

- One kill for lack of memory is no reason to roll back. The same work, such as several large uploads at once, can end the next chain too.
- Repeated kills for lack of memory that began with a release are a regression: roll back.
- No kernel line at that time: that is no proof that memory was not the cause. Look for a high `rss_kb_last` and a `hook-fault` event with
  `fault_op` `uncaught` at the same time, then go on as for any other failure.

Any other failure: the same stage across several conversations after a release is a regression in the image. Compare the first event's time
with the latest deploy and roll back through the normal release path if they line up. If the token revoke failed during the
dispose, a separate `feature:github-app op:revoke-installation-token` issue appears. The token still expires within its one hour.

### Child lines

The injector writes one line per request, and the hook relays it. Soleur logs only the scrubbed form, `egress chain child line`
(`op:child-line` in `server/egress-chain.ts`, `scrubChildLine` in `server/egress-chain/line-scrub.ts`). Its fields:

| Field | Value |
|---|---|
| `feature`, `op` | `egress-chain`, `child-line` |
| `session` | the conversation id |
| `generation` | which chain of that conversation |
| `stream` | `stdout` or `stderr` |
| `child_level` | the injector's own level, such as `info` or `warn` |
| `host` | one of the four inject hosts, or `other` |
| `status`, `method` | the HTTP status and method, when the line has them |

There is never a path, query, header or body. Before PR-3e, real request lines carried no `host`, `status` or `method`: the
injector nests them in an `audit` object that the scrubber did not read.

A line reaches Better Stack in two cases only:

- `child_level` is `warn` or above.
- `status` is 401 and `host` is an inject host, at most once per chain, host and method in 5 minutes. `child_level` keeps the
  injector's value, so it can read `info` on such a line.

Every other line is logged at debug and does not ship. So a 403, 404 or 429 that GitHub gives a forwarded read cannot be seen
here, GitHub's shared limit for anonymous reads included (CTO N10).

## GitHub answered 401

**Layer:** Better Stack only, the `egress chain child line` with `status` 401 (see "Child lines" above). No alert rule reads
it. One chain (`session` and `generation`) sends at most one such line per host and method in 5 minutes, unless the injector itself
wrote the line at `warn`. So a count is no number of requests, and a window shorter than 5 minutes can be empty while requests
still fail. Look here when an agent reports that GitHub rejects its own repository, or after a release that changes the injector.

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 6h --limit 1000 --grep 'egress chain child line' \
  | jq -r '.raw | fromjson | .message | if type == "string" then (fromjson? // empty) else . end | objects
      | select(.feature == "egress-chain" and .op == "child-line" and .status == 401)
      | "\(.session) gen=\(.generation) \(.stream) \(.child_level) \(.host) \(.method) \(.status)"' \
  | sort | uniq -c
```

A refused request writes a child line too, and the limit counts it: see "Reading the data".

**Meaning.** The injector swaps the session's stand-in for the token. If that swap stops working, GitHub receives the
stand-in and rejects it. A 401 is a sign of that, not proof. GitHub also answers 401 to an anonymous read, and the broker now
forwards such reads. `/user` gives 401, and so does a `git clone` of a repository that is private or does not exist.

| What the lines show | Reading |
|---|---|
| The first 401 line came after a release that changed the injector, the hook or the path rules, in any number of sessions | Possibly the swap, or a path rule that misses a route (`secretsPathRules` in `server/egress-chain.ts`). Follow the Action, starting with step 2, before you close it. |
| Only `GET` or `HEAD`, no such release before the first line, and no agent reported its own repository as rejected | Probably forwarded reads. Nothing to do. |
| Any 401 line of a session whose agent reported that GitHub rejects its own repository | Treat it as the swap, even with one session and only `GET`: a clone stops at its first `GET`. Follow the Action, starting with step 2. |
| `POST`, `PUT`, `PATCH` or `DELETE` on `api.github.com` | Not a forwarded read: the broker never forwards these. GitHub rejected the credential of an approved write. |
| `POST` on `github.com` | Either: a `git fetch` can be forwarded, a push cannot. |

Do not judge by "few" or "most" sessions. Better Stack cannot tell how many sessions had the broker on: the line that would,
`op:chain-live`, is logged at info and does not ship. While few sessions use the broker, two sessions can be all of them.

GitHub also rejects a token that it revoked early, for example because the App installation was suspended. Check
`feature:github-app` Sentry issues from the same window.

**Action.** For rejected writes, for a session whose own repository is rejected, and for 401 lines that start after a release:

1. Compare the first 401 with the latest deploy:
   `gh run list --workflow web-platform-release.yml --event workflow_run -L 5`.
2. Read the latest measurement of the injector in the image, which includes the swap:
   `gh run list --workflow egress-chain-measure.yml -L 5`. To measure `main` again:
   `gh workflow run egress-chain-measure.yml --ref main`.
3. If the lines start with a release, roll back through the normal release path. Open an issue with the session ids, hosts and
   methods.

## egress-chain-refused

**Layer:** Sentry, the error event with `feature:egress-chain`, `op:chain-refused`, the tag `stage` (`mint-failed` or
`spawn-failed`), and the fingerprint `["egress-chain-refused", <stage>]` (one issue per stage, so non-paging `b1-refused`
cannot starve the throttle for `mint-failed` or `spawn-failed`). `extra` holds `conversationId`, plus `step` on pre-spawn
`spawn-failed` refusals (`posture`, `admission`, `no-channel-deps`, `channel-deps`, `hash-key`, `forwarder-spawn`).
**Better Stack:** for failures inside `spawnEgressChain`, search `op:spawn-step-failed` (warn level; carries `step` from
`chain-cap`, `root`, `tmpfs`, `certs`, `render`, `hook`, `handshake`, `readiness`, `probe`, `arm`, and, once a hook has started,
`attempts` and a `reason`, both explained below) and the session's scrubbed child lines (`egress chain child line`). `op:spawn-retry`
(warn level, no page) is a chain that went live on its second start:

```bash
doppler run -p soleur -c prd -- sh -c 'curl -sS -H "Authorization: Bearer $SENTRY_ISSUE_RO_TOKEN" \
  "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/?dataset=errors&query=feature:egress-chain+op:chain-refused&field=id&field=timestamp&field=stage&statsPeriod=24h"'
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 2h --grep 'spawn-step-failed'
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep 'spawn-retry'
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 2h --grep '<conversationId>'
```

**Meaning.** A cold-dispatched session had the `credential-broker` flag on and passed B-1/B-11 admission, but no credential
chain started. The session took the mint-failed posture (no GitHub token in the sandbox; platform tools and running sessions
are unaffected), and the agent received a one-time refusal notice. Non-paging `b1-refused` and
`repository-fork-network` events reach Sentry under their own `["egress-chain-refused", <stage>]` issues and are excluded from
this alert (see `## Egress-chain Sentry issues with no alert rule`); `scope-empty`, `web-off`, and
`flag-unreadable` are pino info lines only (`flag-unreadable` at `mirror:1` pages via `## egress-chain-flag-unreadable` below).

**What a refused session still reaches** (PR-3e; `OPEN` and `uncredentialedGithubReads` in `server/cc-dispatcher.ts`). No
refused session has a GitHub token in its sandbox. If web access was read as on, the plain forwarder started and a GitHub App
installation is known, its commands still reach `github.com`, `api.github.com`, `registry.npmjs.org` and the Actions log hosts,
without a credential from Soleur. So public repositories stay readable and the session's own private repository does not. This
is not read-only access: a command that brings its own GitHub credential can write with it. These requests bypass the injector,
so they write no `credential-vend` line and no child line. `op:refused-session-egress` records for each refused session whether these
reads were open (`uncredentialedGithubReads`), but at info: it stays on the host and does not reach Better Stack. The reach described here holds for every `chain-refused` stage except `web-off`; the log line is written for every stage. A
session whose start was ended by a teardown, or whose session files could not be written (`feature:cc-dispatcher op:broker-session-files`), reaches
none of these hosts.

| Stage | What failed | Read first / Action |
|---|---|---|
| `mint-failed` | The scoped GitHub App installation token could not be minted (or failed repository-scope readback). | Check GitHub's status and `feature:github-app` Sentry issues from the same window (private key, installation access, or GitHub API 5xx). If the GitHub App installation lost access to a listed repo, fix the installation; do not fall back to an unscoped token. For a readback refusal, search Better Stack for `Scoped installation token readback refused` in the event's time window and read `reason` (the line carries `installationId`, not the conversation id). For `repository-fork-fields-missing`, see the exception below the table. |
| `spawn-failed` (pre-spawn, `extra.step` set) | `startBrokerChain` refused before invoking `spawnEgressChain`: `hash-key` (`SENTRY_USERID_PEPPER` unset/empty), `channel-deps` / `no-channel-deps`, `forwarder-spawn`, `posture`, or `admission`. | For `hash-key`, restore `SENTRY_USERID_PEPPER` in Doppler `prd` and redeploy (same root cause as `approval-key-unavailable`). For `forwarder-spawn` or `channel-deps`, search Better Stack for `<conversationId>` and compare against the latest deploy (`gh run list --workflow web-platform-release.yml --event workflow_run -L 5`). |
| `spawn-failed` (in-spawn, `op:spawn-step-failed` in Better Stack) | `spawnEgressChain` failed at step `chain-cap`, `root`, `tmpfs`, `certs`, `render`, `hook`, `handshake`, `readiness`, `probe`, or `arm`, and tore down its group, token, and tmpfs dir cleanly. | Read the `step` field on `op:spawn-step-failed` and the session's `egress chain child line` entries in Better Stack. `chain-cap` means the server already holds the 2 chains it allows at once (`MAX_CONCURRENT_EGRESS_CHAINS`; 4 before #14436). It pages as `spawn-failed` like any other step, but a third conversation is expected to get it: it is not a fault or a regression. A slot frees when another conversation ends; an idle one is closed after about 10 to 15 minutes, one that waits for the owner keeps its slot until its token ends, about 1 hour at most. The conversation then recovers on its next cold dispatch. `render` means the session's repository names, ids or stand-in did not pass the checks before the injector's configuration was written, or, without `attempts`, that no four free ports were found or that a file could not be written, for example because `/dev/shm` was full. `tmpfs`/`root` points to `/dev/shm` mount or quota; `hook`/`handshake`/`readiness`/`probe` right after a release points to a broken hook bundle or `iron-proxy` binary in the image. |

**`attempts` and `reason` (#14436).** The chain starts a second time, on four new ports, only when the injector ended with code 0
before its first probe had passed. An end during the `arm` step gets no second start. The injector ends that way when one of its listeners cannot start, for example because the port is
taken. `attempts` (1 or 2) is the start that the line is about. `reason` is the first thing seen to end or fail in that start:

| `reason` | What was seen |
|---|---|
| `injector-exit-zero` | The injector ended with code 0. With `attempts: 1` at `readiness` or `probe`, no second start was made: under 3 seconds of the 10 were left, the first processes were still there after 1 second, no four free ports were found, or the hook had gone too. The line does not say which. At `arm` there never is a second start. |
| `injector-exit-error` | The injector ended with another code, or neither a code nor a signal is known. A config the injector refuses reads like this. |
| `injector-signal` | A signal ended the injector. Check for an out-of-memory kill first, with the query below the table. |
| `injector-spawn` | The injector's program did not start: missing file or no permission. |
| `hook-gone` | The hook ended, or its channel to the server broke. Check for an out-of-memory kill too. |
| `timeout` | Nothing ended, but the injector was not ready, or its first probe not answered, in time. |

The kernel's own lines should reach Better Stack (read from the log configuration; no real one has been seen yet) and name the process it killed. `egress-injector` is the injector. Every Node process has the
same name there, `MainThread` (measured in the image's Node 24.23.0): the hook, but also the app and the forwarders. Read the end of the
line: `oom_score_adj:1000` is the hook or a short-lived git, diagram or bash-check process of ours; the app has no such setting, so a
`MainThread` with another value is not a hook. What confirms the hook is a chain that ended at the same time: `SOLEUR_EGRESS_CHAIN_DEAD`, or
`spawn-step-failed` for a chain that was still starting.

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 2h --grep 'Killed process' --grep 'invoked oom-killer'
```

No `attempts` means that no hook had started. `attempts` without a `reason` means that nothing was seen to end. Then read the step:

- `arm`: the forwarder refused, or its inject route had latched.
- `render`: a file of the second start could not be written, for example because `/dev/shm` was full. The same failure of the first start has
  no `attempts`.
- `hook`: the hook's program did not start, or it gave no channel to the server.

A single `spawn-retry` needs no action. Several a day mean that a listener keeps failing to start; a process that takes ports between
20000 and 32767 is one possible cause. The log does not name a port's owner: open an issue with the times and the number of sessions. Leave the conversation ids out: this repository is public, and each id leads to a person.

**Action.** For `spawn-failed`, first read `step`. For `chain-cap` do nothing: no rollback and no flag change. A new conversation is
refused too until a slot frees. For everything else, one event is one session, and a new conversation retries cold dispatch cleanly.
For `reason` `injector-signal` or `hook-gone`, run the `Killed process` query first and judge it as in the Action of `egress-chain-dead`.
Repeated `mint-failed` or `spawn-failed` events of another step, across sessions after a release, indicate a deploy regression or broken dependency: compare the first
event's timestamp with the latest `web-platform-release.yml` deploy, turn off `credential-broker` for the affected
workspace if needed (all steps of "The commands that turn it off" in `iron-proxy-rebuild.md`), and roll back through the normal release path. Resolve the Sentry issue
after triage; never archive it.

**Exception: `reason: repository-fork-fields-missing`.** The parsed reply for a repository that is not explicitly public lacks
`private`, `fork`, `forks_count` or `allow_forking`, or holds one in another type. There are three possible causes: the reply
changed, GitHub never sent the field for that repository (ADR-325, amendment of 2026-12-24, residual 5), or a change to our own
reply schema (`ScopedTokenReplySchema` in `server/github-app.ts`) dropped, renamed or converted it. (A stricter type in the
schema reports `malformed-reply` instead.) The missing field is not logged. To find the repository and its current settings, use
the lookup under `chain-refused` (`stage: repository-fork-network`) below with this issue's id. Every `mint-failed` cause shares
this issue, so use only an event whose time matches the page and a Better Stack `Scoped installation token readback refused` line
with this reason. The lookup's `gh api` call reads another endpoint with your own login, so it shows the settings, not which
field the App's reply lacked. The refusal repeats in every new conversation on such a repository, and every restart of an idle one. The Action
above does not apply, except its last sentence: resolve the Sentry issue after triage; never archive it. Leave the check, the
`credential-broker` flag and the release as they are: changing any of them can give the session a token that never passed the
fork-network check. Whatever the lookup finds, add the refusal to #13946, without the repository's name, and get a CTO ruling.
Until then, turn the flag on for no further workspace.

## egress-chain-flag-unreadable

**Layer:** Sentry issue alert (`frequency_minutes = 55`, `trigger_conditions = []`), matching `feature:egress-chain`,
`op:flag-unreadable`, and tag `mirror:1`, at error level (`fingerprint: ["egress-chain-flag-unreadable", "mirror-1", <subreason>]`).
It is reported at most once per 5 minutes per process per subreason on the cold dispatch of a refused session (`resolveBrokerPosture`) and once at
container boot (`verifyBrokerMirrorBootPosture` when `FLAG_CREDENTIAL_BROKER=1` and no Flagsmith client is configured).
`extra.flagsmith_configured` says whether the process has a Flagsmith client. `mirror:0` warnings are excluded from this
alert. The per-session `chain-refused` lines at stage `flag-unreadable` are info only.

```bash
doppler run -p soleur -c prd -- sh -c 'curl -sS -H "Authorization: Bearer $SENTRY_ISSUE_RO_TOKEN" \
  "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/?dataset=errors&query=feature:egress-chain+op:flag-unreadable&field=id&field=timestamp&field=mirror&field=subreason&statsPeriod=24h"'
```

**User effect** (CPO, 2026-12-31; replaces the text of 2026-12-26). There are two cases:

- **The internal-test list can be read (the usual case).** Only workspaces on that list are affected: their new repository sessions get no GitHub access, and requests in their running sessions may be refused. Every other workspace keeps today's access. Post nothing on the support channel.
- **The internal-test list cannot be read either,** for example because the production database does not answer. New repository sessions of every workspace are affected. This is the text for the support channel:

> New repository sessions can't use `git` or `gh` on their own private repositories. With Agent web access on, they can still read public repositories, but the GitHub push tool may be missing. With it off, they can't reach GitHub at all: the push and read tools are missing too. In running sessions that use the Owner's GitHub access, `git` and `gh` requests to GitHub may be refused until the flag can be read again. Other running sessions keep their GitHub access.

This alert does not say which case applies. Treat it as the second case only if the production database fails or is slow in the same window (the list check gives up after 3 seconds), or if a workspace that is not on the list is confirmed to be refused for this reason. If you can't tell, post nothing and keep checking.

**Fix.** Restore Flagsmith reads: check Flagsmith's status and the shared reader's own Sentry issue from the same
window. With `flagsmith_configured: false`, the process has no Flagsmith client, so every read falls back. Restore
the client configuration (`FLAGSMITH_ENVIRONMENT_KEY` in Doppler `prd`) and redeploy. Setting the mirror
`FLAG_CREDENTIAL_BROKER` to 0 is not an outage fix while any production workspace has the flag on: it hands every
session today's unscoped token (CTO R1). Resolve the Sentry issue after triage; never archive it.

**If the window passes 30 minutes** and the internal-test list cannot be read either, the incident owner posts the quoted text above on the support channel in force. If the list can be read, nothing is posted.

## Egress-chain Sentry issues with no alert rule

These events reach Sentry under `feature:egress-chain` but page nobody. Read them with the events endpoint above
(`query=feature:egress-chain op:<op>`).

- **`chain-refused` (`stage: b1-refused`)** (fingerprint `["egress-chain-refused", "b1-refused"]`). The broker flag is on
  for the workspace, but B-1/B-11 admission refused the session before chain spawn; the session took the mint-failed
  posture. `extra.workspaceId` and `extra.condition` carry the closed-set reason (`store-absent`, `store-unreadable`,
  `workspace-not-listed`, `no-members`, `non-personnel-member`, `notice-missing`, or `repo-not-allowlisted` — never a
  user id or repository name). `store-absent` means migration 202 has not reached the database; `store-unreadable` means
  the admission RPC errored or timed out (3 s). Policy conditions (`workspace-not-listed`, `no-members`,
  `non-personnel-member`, `notice-missing`, `repo-not-allowlisted`) mean a workspace with the flag on does not meet all
  State-B B-1/B-11 preconditions. Alerted stages (`mint-failed` and `spawn-failed`) are covered under
  `## egress-chain-refused` above. `scope-empty`, `web-off` (the flag is on but the session's web access is off or its
  read failed), and `flag-unreadable` (the flag read failed or fell back while the `FLAG_CREDENTIAL_BROKER` mirror reads
  1, and the internal-test list did not answer that the workspace is not on it) are per-session info lines only: the session took the no-token posture by design (CTO review R1). While the mirror
  reads 0, a read that fails or falls back resolves off and the session gets today's token. An unreadable flag is also
  reported, with no workspace or conversation id, as `feature:egress-chain op:flag-unreadable` (tags `mirror` and
  `subreason`; `extra.flagsmith_configured`), once per process per mirror value per subreason per 5-minute window: error
  level while the mirror reads 1 (paged by `egress-chain-flag-unreadable`, above), a non-paging warning for a failed read
  while it reads 0, nothing for a fallen-back read at mirror 0 (CTO fix-round R2, fix-round-2 R2, CTO-4). Only `mirror:1`
  is an outage. `flagsmith_configured: false` means the process has no Flagsmith client, so every read falls back.
- **`chain-refused` (`stage: repository-fork-network`)** (fingerprint `["egress-chain-refused", "repository-fork-network"]`).
  The scoped mint refused the session's token, and tried once to revoke it, because a repository that is not public is a
  fork, has forks or allows forking (ADR-325, amendment of 2026-12-24). A failed revoke reports on its own as
  `feature:github-app op:revoke-installation-token`. This is a policy refusal, not an outage. Every new conversation on that
  repository, and every restart of an idle one, is refused again until the repository changes, so events outnumber
  conversations. The agent gets the reason in its prompt and tells the user when their request needs GitHub. The matching
  Better Stack line is `Scoped installation token readback refused` with `reason: repository-fork-network` and
  `installationId`; neither names the repository or the failing condition.
  To find both for a production refusal, add `field=issue.id` to the events query, then read `conversationId` from the newest
  event, the repository, and its settings (keep the name out of issues and pull requests). The first command reads the
  newest event only. If its time is not the time of the refusal you are looking at, a later one replaced it: take the
  `conversationId` at the right time from the second command, which lists the issue's events between two UTC times. Set
  them a minute before and after the refusal, because Sentry returns at most ten:

  ```bash
  doppler run -p soleur -c prd -- scripts/sentry-issue.sh --latest-event --redact <issue-id>
  doppler run -p soleur -c prd -- bash -c 'curl -sS -H "Authorization: Bearer $SENTRY_ISSUE_RO_TOKEN" \
    "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/issues/$0/events/?start=$1&end=$2&full=true" \
    | jq -r ".[] | [.dateCreated, .context.conversationId] | @tsv"' <issue-id> <YYYY-MM-DDTHH:MM:SS> <YYYY-MM-DDTHH:MM:SS>
  doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -At -v ON_ERROR_STOP=1 -c "BEGIN TRANSACTION READ ONLY" -c "$0" -c "ROLLBACK"' \
    "SELECT w.repo_url, c.repo_url FROM public.conversations c JOIN public.workspaces w ON w.id = c.workspace_id WHERE c.id = '<conversationId>'"
  gh api "repos/<owner>/<repo>" --jq '{private, fork, forks_count, allow_forking}'
  ```

  The first URL is the repository that the conversation's workspace has now; the second is the one the conversation was created
  with. The refused session used the repository of the user's active workspace, which can be another one after a switch. An
  `allow_forking` of `null` means this reply did not carry it, not that forking is off. For this stage the lookup only explains
  the refusal: if it finds nothing, or settings that would have passed, no on-call step is missing, because the refusal needs none.
  Turning forking off helps only if the repository is not a fork and has no forks. Deleting a fork is not a fix: its objects
  may stay readable. Do not turn `credential-broker` off to clear it: with the flag off, the session gets today's unscoped
  token without this check.
- **`channel-dep-failed`** (tags `request` and `code` from closed sets; fingerprint
  `["egress-chain-channel-dep-failed", <request>, <code>]`; `extra.conversationId`). A failure inside one of the
  dispatcher-side socketpair channel dependencies (`readFlag`, `readWebAccess`, `listLive`, `consume`, `createVend`),
  debounced per `(conversationId, request)` (`MIRROR_DEBOUNCE_MS`). `createVend` RPC timeouts (`create-timeout`) also
  report here (`code: "create-timeout"`); other dep timeouts are not reported here because `egress-chain.ts` logs
  `op:channel-dep-timeout` at warn level (visible in Better Stack) and counts repeats in `dep_timeouts` on the chain end
  line. Concurrent hook requests beyond `MAX_CHANNEL_IN_FLIGHT_REQUESTS` (64) are rejected immediately with
  `too_many_requests`, logged once per chain at warn level as `op:channel-in-flight-cap` in Better Stack, and counted in
  `in_flight_cap_hits` on the chain end line.
- **`hook-fault`** (tag `fault_op`, one of `handler-catch`, `uncaught`, `reply-guard`, `header-strip-empty`,
  `connect-refused`, `server-bind`; fingerprint `["egress-chain-hook-fault", <fault_op>]`). A fault notice from the hook.
  It carries no message and no stack by design. `reply-guard`: the hook refused its own answer, because the action was unknown,
  an allowed request came without a rewritten request, or the verdict was one the hook cannot carry out (a passthrough, an
  unknown outcome, a token for a host outside the four, a GraphQL verdict whose body is empty, differs from the one sent on or belongs to
  another address, or a verdict without a body on GraphQL's address), or because the body it would send on is not, byte for byte, the one
  that came, or the one that came is over 3 MiB (#14436; both mean a defect in the hook, which refuses such a body earlier). `header-strip-empty`: a forwarded read had no header left once the
  identity headers were removed. The request was refused in both cases. Each chain reports a fault op at most once per 5 minutes; the rest are
  counted in `hook_faults_suppressed` on the chain's end line (`SOLEUR_EGRESS_CHAIN_DEAD`, `token-expiry` or
  `chain-ended`). Those end lines are warn level, so they reach Better Stack, whenever `hook_faults_suppressed` or
  `dep_timeouts` is non-empty, or `in_flight_cap_hits` is non-zero; a flood is visible there. Read the session's child lines in Better Stack around the event. The hook's `injector-spawn` and
  `injector-exit` faults are not `hook-fault` events: they end the chain as the `injector-exit` stage above.
- **`revoke-installation-token`** (`feature:github-app`). The token could not be revoked at dispose or reap. It expires
  within one hour. (`token-revoke-failed` under `feature:egress-chain` fires only for a revoke that throws, which the
  production revoke never does.)
- **`group-kill`, `dispose`, `dir-cleanup`, `reap-kill`, `reap-scan`, `reap-dirs`.** Cleanup steps that failed (`extra.code`
  is the errno name or null; `extra.error_class` is the thrown value's class from a closed set: `Error`, `TypeError`,
  `RangeError`, `SystemError` or `other`). Each is best effort. The reaper runs once at process start, so an orphan it misses waits for the
  next deploy or restart; its token still expires within one hour.

**Token expiry is not a fault.** A chain's installation token lasts one hour. The chain is disposed quietly 60 s before
expiry (cause `token-expiry`), and that sends the agent its own notice, with no Sentry event and no alert. The line
recording it is info level and does not reach Better Stack, unless it carries suppressed fault, dep-timeout, or
`in_flight_cap_hits` counts.

**Forwarder route events.** The forwarder's `sni-*` and `arm-refused` lines are logged at warn once per op per
forwarder; later ones are counted, and teardown writes one warn `route-events-suppressed` line with the counts
(`route_events_suppressed`).

## Release: the injector binary fetch failed

**Layer:** the release workflow's log line `::error::SOLEUR_IRON_PROXY_FETCH_FAILED stage=<stage> mode=release <detail>`, and the
`fetch_failed_stage` output that the release failure email and Slack message carry
(`apps/web-platform/infra/fetch-iron-proxy-binary.sh`). The release stops before the image build, so the running release
is unchanged and no session is affected. There is no fallback, and none may be added: a release that cannot verify the
binary must not ship it.

```bash
gh run list --workflow web-platform-release.yml --event push -L 5   # the build arm runs the fetch; the workflow_run arm deploys
gh run view <run-id> --log-failed | grep SOLEUR_IRON_PROXY_FETCH_FAILED
```

| Stage | Meaning | Action |
|---|---|---|
| `setup` | A tool the step needs (`crane`, `cosign`) did not resolve on the runner, the pinned inputs (`iron-proxy-cosign.env`, the digest pin) are missing or malformed, or the binary could not be written (`--out` in the message) | Read the setup step's log first. If a pinned input changed in the release commit, do not re-run: review that change as you would a `verify` failure. For `--out`, check the runner's free disk. Otherwise re-run the job; if it repeats, the runner image changed. |
| `login` | GHCR refused the workflow token | Check that the release job still has its `packages` permission and that the `jikig-ai/iron-proxy` package still grants this repository read access. Only an organisation owner's token can read that: see case 4 of "Lost copy or tamper?" in [iron-proxy-rebuild.md](./iron-proxy-rebuild.md). |
| `pull` | The pinned digest is not at the GHCR mirror | Run `iron-proxy-image-mirror.yml` in `verify` mode and compare its digest with the pin in `apps/web-platform/infra/iron-proxy-image.provenance.md`. If the copy is gone, follow "A lost copy of the pin" in [iron-proxy-rebuild.md](iron-proxy-rebuild.md). Do not run `mirror` mode: since #14436 it publishes the candidate, never the pin. |
| `verify` | The offline signature check failed: a possible tamper | Do not bypass, and do not re-run the release until `iron-proxy-image-mirror.yml` in `verify` mode has re-checked the pinned GHCR copy against `iron-proxy-cosign.env`. Only `reason=infra` means that cosign gave no verdict: if `verify` is green, re-run the release. For any other reason, for an `infra` that repeats, and when `verify` is not green, open a security issue with the run link. |
| `extract`, `sha256` | The binary is missing from the image or its sha256 differs from the committed constant | Do not bypass. Re-run the job only when the line says `could not export` and names a network or HTTP error. Treat anything else, a digest or checksum error included, as a supply-chain event: open a security issue with the run link. |

A line with `mode=test` comes from `egress-chain-measure.yml`, where the binary is rebuilt from the pin's recipe (#14436), never from
a release. With `stage=build` its cause is in the `IRON_PROXY_BUILD_FAIL` line above it. That job publishes nothing, so it can be
run again without a go:

```bash
gh run list --workflow egress-chain-measure.yml -L 5
gh run view <run-id> --log-failed | grep -E 'IRON_PROXY_BUILD_(FAIL|NOTE)|SOLEUR_IRON_PROXY_FETCH_FAILED'
```
