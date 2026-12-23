---
title: Origin-TLS strict flip for app.soleur.ai (ordered acts, proof, rollback)
category: operations
tags: [tls, cloudflare, strict, origin-ca]
date: 2026-11-07
---

# Origin-TLS strict flip (ADR-321 decision 3 and item 10, #10479)

Makes Cloudflare validate the Origin CA certificate on EVERY request to `app.soleur.ai` (`strict`) instead of dialing it unvalidated over plain HTTP
(`flexible`). The flip was the owner's three ordered acts on 2026-11-07, through a strict rule that was always in the ruleset behind a Doppler switch
(`enable_origin_tls_strict`). **Since the cleanup (ADR-321 item 13, #10479, 2026-11-13) there is no switch:** the adopted rule itself (ref
`dcb85b75bc3c4f4aa2a8c13a080bf854`, "Strict SSL for app.soleur.ai (ADR-321, #10479)") is `strict` on `(http.host eq "app.soleur.ai")`, the two ORIGIN-TLS rules
and their variables are deleted, and `origin-tls-probe.sh --canary` is retired (exit 64, no request). The acts below are a dated record; what is live today is
in "Cleanup", "Rollback" and "Break-glass".

## Status (dated; all times UTC; verified 2026-11-08 unless a row says otherwise)

**Cleanup status (2026-11-13; ADR-321 item 13).** The cleanup change is written (the PR that closes #10479: 5 rules to 3, adopted rule `flexible` to `strict`,
both ORIGIN-TLS rules and both variables deleted). Merge apply: **pending** (record here the push-apply run id and its destroy-guard line, expected `nested_deletes` 2
acked by the merge message). Post-apply re-measure: **pending** (record here `cloudflare-readonly.sh config-entrypoint`, expected `rule_count` 3, `enabled_ssl_rules` 2,
ref dcb85b75 `ssl=strict`, a new `version` and `last_updated`; and 20 runs of `origin-tls-probe.sh --require-tls`, all `TLS-ON-ORIGIN-HOP`). Until both rows are filled,
the 2026-11-13 pre-merge readings (`knowledge-base/project/specs/archive/20261115-230930-feat-origin-tls-inngest-poll-10479-10538/decision-challenges.md`, "Pre-merge evidence readings (F3)") are the latest.

> **Superseded 2026-11-17 (#10479), as to "Merge apply: **pending**", "Post-apply re-measure: **pending**" and "the PR that closes #10479":** PR #12737 merged 2026-11-16T13:10:30Z as 233c690996. Merge apply run [43873266059](https://github.com/jikig-ai/soleur/actions/runs/43873266059): its `Terraform apply` step succeeded, and the run as a whole ended red on a later SSH step that this PR did not cause (#12823). The re-measure ran 2026-11-16 13:12-13:16Z and is recorded in #10479 comment 6917496007: `config-entrypoint` version 8, 3 rules, `dcb85b75` `ssl=strict`, and 20/20 `origin-tls-probe.sh --require-tls` runs over TLSv1.3. #12737's body used Ref, so #10479 stays OPEN until the owner closes it. The 2026-11-13 readings are no longer the latest.

| Act | State | Evidence |
|---|---|---|
| 0. Read-only preconditions | **DONE before act 3**, with three exceptions stated in "What was NOT run" below | the Act 0 table's expectations are the PRE-FLIP state (they are historical now; see "Act 0" for what holds today) |
| 1. `ORIGIN_TLS_REQUIRED=1` in Doppler `prd` | **DONE** about 20:55Z on 2026-11-07. Do NOT set it again | `doppler secrets --only-names -p soleur -c prd` lists `ORIGIN_TLS_REQUIRED` |
| 2. Restart both hosts on it | **DONE**: redeploy completed about 21:01Z (the 21:00:04Z / 21:01:04Z `soleur-web-platform` and 21:00:35Z / 21:01:32Z `soleur-web-2` `origin-tls: listening` pairs; web release v0.395.3 by publish order). It is NOT the last restart before the flip: see "Restarts before and after the flip" | `origin-tls-probe.sh --canary` (the mode retired on 2026-11-13) exit 0 `TLS-ON-ORIGIN-HOP` TLSv1.3 at 21:22Z |
| 3. The flip | **DONE** on 2026-11-07: ruleset written at 23:43:43.9Z (Cloudflare `last_updated`), apply job ended 23:44:26Z, first passing probe 23:44:39Z. Do NOT dispatch it again while strict is live | see "Act 3 record" below |

### Act 3 record (dated facts only)

- `ENABLE_ORIGIN_TLS_STRICT` was set in Doppler `prd_terraform` (lowercase `true`) on 2026-11-07. The Doppler activity log shows a `prd_terraform` write ("1 added") at 23:41:47Z, 7 s before the flip dispatch was created (23:41:54Z); the log names the account (`ops@jikigai.com`), not the secret, so that match is consistent with, not proof of, the switch write.
- Merge apply, run 42425987199 (23:36:03Z to 23:38:12Z): added the strict rule DISABLED, 4 to 5 rules, no edge behaviour change.
- Entrypoint audit (`apply_target=entrypoint-audit`), run 42426216807 (23:39:13Z to 23:40:49Z): no dashboard-added rules reported. The audit prints a live rule count only; "declared 5" is the author's count of `seo-config-rules.tf`, so the audit alone does not prove live == declared. The better evidence is the flip's own plan, which changed exactly one thing.
- Flip apply, run 42426416266: apply job 23:42:34Z to 23:44:26Z; plan 0 to add, 1 to change, 0 to destroy (the `ORIGIN-TLS STRICT` rule's `enabled` false to true); the Terraform log line "cloudflare_ruleset.seo_config_settings: Modifications complete" is stamped 23:43:44.97Z; Cloudflare reports the live ruleset (version 7) `last_updated` 23:43:43.865Z.
- `origin-tls-probe.sh --require-tls`: **passed on the first poll, at 23:44:39Z** (TLSv1.3), 13 s after the apply run ended and about 55 s after the ruleset write. **There was no earlier poll, so about 55 s is an UPPER BOUND on the flip's time-to-effect**, not a measurement of when it took effect. Before 23:44:39Z the flip was not proven effective.
- Live ruleset, read 2026-11-08: 5 rules, 4 enabled ssl rules (flexible app, apex `full`, canary `strict`, strict), version 7 (`cloudflare-readonly.sh config-entrypoint`). Per its header, `enabled_ssl_rules` is 2 plus one per ORIGIN-TLS switch that is on (both are), hence 4.
- **What the probe proves.** `TLS-ON-ORIGIN-HOP` shows the hop used TLS for a request through the edge to web-1 (the only weighted origin; web-2 has weight 0). It would also pass under `full`, which does not validate the certificate. The stronger evidence that the mode is `strict` is the live rule itself: enabled, and last in the list (last match wins). The canary rule is still enabled, so `--canary` no longer discriminates anything. (Both ORIGIN-TLS rules and the `--canary` mode were retired by the cleanup, ADR-321 item 13. Since 2026-11-08 web-2 serves at LB weight 1 (`variables.tf` `web2_lb_weight`, #12414), so a probe today is not attributed to either host.)

#### Restarts before and after the flip

The flip survived full redeploys under `strict` and `ORIGIN_TLS_REQUIRED=1`. Restart pairs (`origin-tls: listening` rows, Better Stack, web-1 then web-2; the web release version is inferred from publish order, not read from `/health` at that time):

| Restart pair (web-1 / web-2) | Relative to the flip | Release (by publish order) |
|---|---|---|
| 20:32:54Z / 20:34:03Z, 20:53:47Z / 20:55:00Z | before act 2 | earlier |
| 21:00:04Z / 21:00:35Z, 21:01:04Z / 21:01:32Z | act 2 | v0.395.3 |
| 21:46:45Z / 21:47:57Z, 22:10:27Z / 22:11:42Z, 22:55:45Z / 22:56:58Z | between act 2 and the flip (not recorded earlier) | v0.395.4, v0.395.5, v0.395.6 (v0.395.6 was live when the flip was applied) |
| **23:48:28Z / 23:49:43Z** | **after the flip** | v0.395.7 |
| 00:13:58Z / 00:15:11Z | after the flip | v0.395.8 |

Release run 42426213123 (Web Platform Release) deployed v0.395.7: `deploy` job 23:47:12Z to 23:48:34Z, `verify-peer-deploy` 23:48:45Z to 23:49:53Z, i.e. 3 to 6 minutes AFTER the flip. Both hosts restarted and logged `origin-tls: listening` (23:48:28Z, 23:49:43Z), so the flip survived a full redeploy under `strict` with `REQUIRED=1`. The 00:13:58Z / 00:15:11Z pair coincides with the +30 min recheck.

#### Latency and error samples (small, client-side `GET /health`; each figure names its sample)

| Sample | n | non-200 | p50 | p90 |
|---|---|---|---|---|
| Pre-flip baseline, taken by the session that ran the flip, about 23:40Z on 2026-11-07 (before the flip dispatch at 23:41Z) | 30 | 0 | 0.190 s | 0.239 s |
| An earlier pre-flip sample taken by the CTO agent's session, about 21:2xZ on 2026-11-07 | 30 | 0 | 0.194 s | 0.245 s |
| Post-flip, right after the flip (the flip-running session, about 23:45Z) | 30 | 0 | 0.194 s | 0.332 s |
| +30 min recheck, 2026-11-08 00:15Z (the flip-running session) | 30 | 0 | 0.212 s | 0.393 s |
| Later sample, 2026-11-08 07:37Z, taken by a review seat (unpaired) | 30 | not stated | 0.225 s | 0.368 s |

Both pre-flip samples agree within 4 ms at p50 and 6 ms at p90. The value 0.194 s appears twice: as the earlier pre-flip p50 (CTO agent's session, about 21:2xZ) and as the p50 right after the flip (flip-running session, about 23:45Z); they are different samples. The 0.190 s / 0.239 s sample taken minutes before the flip is used as the baseline. p50 is essentially unchanged (0.190 to 0.194 to 0.212 s); **p90 rose from about 0.24 s to 0.33 s right after the flip and 0.39 s at the 00:15Z recheck, and the rise is unexplained.** Candidates, none established: the full redeploys after the flip (23:48 to 23:50Z and 00:14 to 00:15Z, with new Cloudflare-to-origin TLS connections after each restart), TLS termination CPU in the Node process, a longer handshake on new origin connections, or small-sample noise. "Fine" is not a finding: the +30 min recheck (p50 0.212 s, p90 0.393 s, the highest p90 so far) is a rise, not a recovery.

#### /health p90 after the strict flip: evidence and isolation procedure

**Status: unexplained.** The p90 rise after the flip is not explained, and the effect of `strict` on user-facing latency is **unmeasured**. A flat p50 is not evidence that users are unaffected: do not read "fine" into it. Everything below is a procedure and a list of candidates, not a finding. Every claim not measured in the dated samples is marked UNVERIFIED.

##### Evidence (client-side unless a row says otherwise; 2026-11-08 unless stated; names, counts and timestamps only)

| Evidence | n | Measure | Result |
|---|---|---|---|
| Pre-flip baseline, 2026-11-07 about 23:40Z (table above) | 30 | `GET /health`, `time_starttransfer` | p50 0.190 s, p90 0.239 s |
| All post-flip samples in the table above, plus the two below | 30 each | same | p50 0.193 to 0.225 s, p90 0.318 to 0.393 s |
| Pair 1, about 16:35Z | 30 | same | p50 0.218 s, p90 0.359 s |
| Pair 2, about 16:35Z | 30 | same | p50 0.193 s, p90 0.318 s |
| Server wait (`time_starttransfer` minus `time_pretransfer`) for `app.soleur.ai/health`, about 16:37Z, interleaved with the apex | 30 | server wait | p50 0.154 s, p90 0.285 s |
| Server wait for the apex `soleur.ai/` (a different origin), about 16:37Z, interleaved with the row above | 30 | server wait | p50 0.082 s, p90 0.111 s |
| `origin-tls: listening` restart pairs, `soleur-web-platform` and `soleur-web-2` | 11 pairs | Better Stack rows between 01:05Z and 16:17Z (count and range only; the restart table above lists pairs only through 00:15Z, and no per-pair times are recorded here) | 11 |
| Better Stack handshake-failure (`a client failed the TLS handshake`) or unexpected-close lines | 00:20Z to 16:00Z on 2026-11-08 | line search | none found |
| Same line search, 2026-11-08 16:00Z to 23:46Z (read at the +24h re-check) | 17 warn lines (`code=ECONNRESET`) on web-1 only, between 21:41Z and 22:07Z; none on web-2; none outside that window | line search; the line is rate-limited to one per minute with a suppressed count | about 3,700 resets in about 26 minutes, peak 589 in one minute (21:55Z to 21:57Z), plus 2 `ERR_TLS_HANDSHAKE_TIMEOUT`; a container restart at 21:49:32Z did not stop it. The log carries no source address; whether any user saw a 525/526/502/520 in that window is **unknown** (needs the Cloudflare analytics reader, #12441). No alert covers this signal. |
| `origin-tls-probe.sh --require-tls`, about 16:35Z | 1 | exit and transport | passes, TLSv1.3 |

No pre-flip server-wait decomposition exists, so the 0.154 s cannot be split into before and after.

##### Reading the evidence honestly

- With n=30, p90 is roughly the third-slowest value, so run-to-run spread is large: the two 16:35Z samples, taken minutes apart, already differ by 0.04 s at p90 (0.359 versus 0.318).
- p50 moved little (0.190 s before; 0.193 to 0.225 s after). The movement is in the tail, which is exactly what n=30 measures worst.
- The apex control is a different origin. It shares only the client network with `app.soleur.ai`. It does not share the Node process, the Supabase leg or the Cloudflare-to-origin hop, so 0.154 s versus 0.082 s is **not a TLS number**.
- The p90 rise is therefore not attributed to the flip. The post-flip samples are consistently above the pre-flip baseline (five of five p90 values at or above 0.318 s, against 0.239 s and 0.245 s before), but they are small, were taken by several sessions, and the baseline pair is itself only two samples.

##### Candidates and what each predicts (all UNVERIFIED)

| # | Candidate | Predicts | Status |
|---|---|---|---|
| 1 | Redeploys: a cold Cloudflare-to-origin connection pool and a cold Supabase leg right after each restart (`/health` makes one Supabase round trip per request, so a cold connection right after a restart adds to the first requests; how long that lasts is UNVERIFIED) | The slow tail clusters in the minutes after an `origin-tls: listening` pair and recovers between restarts | UNVERIFIED |
| 2 | TLS termination CPU in the Node process | p50 and CPU move together. Judged unlikely at sub-millisecond per keep-alive request, but that figure is an estimate, not a measurement | UNVERIFIED |
| 3 | Handshakes on new Cloudflare-to-origin connections: under `flexible` a new origin connection costs a TCP handshake; under `strict` it adds a TLS 1.3 handshake and certificate validation (about one extra round trip between the Cloudflare colo and the origin) | A step at 23:43Z that is stable across restarts, present on every path to the same origin (including the Supabase-free control), and visible per Cloudflare colo | UNVERIFIED |
| 4 | `/health` awaits one PostgREST round trip on every request (`users?select=id&limit=1`, 2 s abort, `checkSupabase()` in `server/health.ts`), so its server wait contains a database call whose variance is independent of TLS. The original brief omitted this candidate | The tail follows Supabase latency, the same shape appears on any other path that also calls Supabase, and a Supabase-free same-origin path stays flat regardless of TLS | UNVERIFIED |

##### Isolation procedure (read-only, in order)

Steps A and B need no Cloudflare token. Step C is blocked until the token and subcommand below exist. Nothing here changes production, and no step may be answered by borrowing another token.

**Step A: interleaved A/B against a Supabase-free same-origin control (no token).** At least 100 requests per path over at least 10 minutes, alternating the two paths. The control candidate is `/robots.txt?cb=<rand>`; it is served through Next, so it also passes the Next middleware (an imperfect control), and it is UNVERIFIED that it makes no Supabase call. The control is valid only when `cf-cache-status` is not `HIT` (the random query string is meant to prevent that; check, do not assume). `%header{}` in `curl -w` needs curl 7.84 or newer. **Run time:** 100 requests at one per 6 s take about 11 minutes, longer than one foreground shell call: write the loop to a script, run it in the background and read the output file once it exits (the file, not stdout, is the artifact; do not delete it before the summary step has run).

```bash
OUT=$(mktemp)
FMT='%{http_code}|%{time_connect}|%{time_appconnect}|%{time_pretransfer}|%{time_starttransfer}|%header{cf-ray}|%header{cf-cache-status}\n'
for i in $(seq 1 100); do
  for p in health robots; do
    case $p in health) u="https://app.soleur.ai/health?l=$i-$RANDOM";; robots) u="https://app.soleur.ai/robots.txt?cb=$i-$RANDOM";; esac
    printf '%s|' "$p" >> "$OUT"
    curl --disable --noproxy "*" -s -o /dev/null --max-time 10 -w "$FMT" "$u" >> "$OUT"
  done
  sleep 6
done
# fields: 1 path, 2 status, 3 connect, 4 appconnect, 5 pretransfer, 6 starttransfer, 7 cf-ray, 8 cf-cache-status
for p in health robots; do
  awk -F'|' -v p="$p" '$1==p && $2==200 && $8!="HIT"{print $6-$5}' "$OUT" | sort -n | awk -v p="$p" '{a[NR]=$1} END{print p " server-wait n=" NR " p50=" a[int(NR*0.5)] "s p90=" a[int(NR*0.9)] "s p99=" a[int(NR*0.99)] "s"}'
  awk -F'|' -v p="$p" '$1==p{n=split($7,r,"-"); print r[n]}' "$OUT" | sort | uniq -c | sort -rn | head
done
awk -F'|' '$2!=200{b[$1]++} END{for(k in b) print k " non200=" b[k]}' "$OUT"
rm -f "$OUT"
```

Record `time_connect`, `time_appconnect`, `time_pretransfer`, `time_starttransfer`, the `cf-ray` colo suffix (the second command's counts) and the status; report p50, p90 and p99 per path and per colo. At n=100 the p99 is the second-slowest value, so it is a spread indicator, not a stable estimate.

**Step B: the Supabase leg alone, from a client, over the same hours (no Cloudflare token).** It uses the public anon key, never the service-role key, and the key and the URL go through curl's stdin config so neither appears in argv. The variable NAMES `SUPABASE_URL` (preferred by the server over the custom domain, see `serverUrl()`), `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_ANON_KEY` come from `apps/web-platform/.env.example` and the server code; that they exist in Doppler `soleur/prd` is UNVERIFIED (check with `doppler secrets --only-names -p soleur -c prd`, names only). It is also UNVERIFIED that `/rest/v1/` answers 200 for the anon key; if it does not, record the status and stop, do not escalate to another key. This measures the client-to-Supabase path, not the origin-to-Supabase path that `/health` actually uses, so it bounds how variable the database leg can be; it does not measure the leg inside `/health`.

```bash
OUT_B=$(mktemp)
doppler run -p soleur -c prd -- bash -c 'for i in $(seq 1 100); do
  printf "url = \"%s/rest/v1/?l=%s\"\nheader = \"apikey: %s\"\n" "${SUPABASE_URL:-$NEXT_PUBLIC_SUPABASE_URL}" "$i" "$NEXT_PUBLIC_SUPABASE_ANON_KEY" \
    | curl --disable --noproxy "*" -s -o /dev/null --max-time 10 --config - -w "%{http_code} %{time_connect} %{time_appconnect} %{time_pretransfer} %{time_starttransfer}\n"
  sleep 6
done' > "$OUT_B"
# fields: 1 status, 2 connect, 3 appconnect, 4 pretransfer, 5 starttransfer
awk '$1!=200{b++} END{print "non200=" b+0}' "$OUT_B"
awk '$1==200{print $5-$4}' "$OUT_B" | sort -n | awk '{a[NR]=$1} END{print "supabase server-wait n=" NR " p50=" a[int(NR*0.5)] "s p90=" a[int(NR*0.9)] "s p99=" a[int(NR*0.99)] "s"}'
rm -f "$OUT_B"
```

**Step C: Cloudflare analytics by hour (needs the token below; blocked until it exists). The block below is the REQUEST SHAPE for the future subcommand, not a command to run: it wraps `bash -c` in `doppler run`, which the wrapper script's contract forbids, and the token and subcommand do not exist yet. It is an HTTP POST that only reads (an analytics query).** A GraphQL POST to `https://api.cloudflare.com/client/v4/graphql` with `Authorization: Bearer`, dataset `httpRequestsAdaptiveGroups`, filter `datetime_geq` and `datetime_lt`, `clientRequestHTTPHost: "app.soleur.ai"`, `clientRequestPath: "/health"`, `requestSource: "eyeball"`, `orderBy: [datetimeHour_ASC]`, dimension `datetimeHour`, and quantiles of the origin response duration. The dataset and those filter keys are documented; the **exact origin-duration quantile field names are UNVERIFIED**, and so is the **per-plan time-range cap** (slice requests to at most 24 h and treat even that as unverified). The `count` selection and the variable type names are likewise UNVERIFIED. First run a schema-discovery query and take the field names from its output, never from this page. The request shape below is what the future subcommand must send; until it exists, running it by hand is not the sanctioned path.

```bash
# 1. Schema discovery (no secret in the query). The jq filter prints type and field NAMES only.
QF=$(mktemp); BF=$(mktemp); export QF BF
echo '{ __schema { types { name fields { name } } } }' > "$QF"
jq -n --rawfile q "$QF" '{query:$q}' > "$BF"
doppler run -p soleur -c prd_terraform -- bash -c 'curl --disable --noproxy "*" -s --max-time 30 --config - < <(printf "url = \"https://api.cloudflare.com/client/v4/graphql\"\nheader = \"Content-Type: application/json\"\nheader = \"Authorization: Bearer %s\"\ndata-binary = \"@%s\"\n" "$CF_API_TOKEN_ANALYTICS_READ" "$BF") \
  | jq -c "{types:[.data.__schema.types[]? | select(.name|test(\"httpRequestsAdaptiveGroups\";\"i\")) | {type:.name, fields:[.fields[]?.name | select(test(\"origin|quantile|duration\";\"i\"))]}], err:(.errors // null)}"'

# 2. The hourly read, after replacing <FIELDS_FROM_DISCOVERY> with names printed above.
cat > "$QF" <<'EOF'
query ($zone: String!, $from: Time!, $to: Time!) {
  viewer { zones(filter: {zoneTag: $zone}) {
    httpRequestsAdaptiveGroups(limit: 100, orderBy: [datetimeHour_ASC],
      filter: {datetime_geq: $from, datetime_lt: $to, clientRequestHTTPHost: "app.soleur.ai", clientRequestPath: "/health", requestSource: "eyeball"}) {
      dimensions { datetimeHour }
      count
      <FIELDS_FROM_DISCOVERY>
    }
  } }
}
EOF
export FROM=2026-11-07T12:00:00Z TO=2026-11-07T23:43:00Z
doppler run -p soleur -c prd_terraform -- bash -c 'jq -n --rawfile q "$QF" --arg z "$CF_ZONE_ID" --arg f "$FROM" --arg t "$TO" "{query:\$q,variables:{zone:\$z,from:\$f,to:\$t}}" > "$BF"
  curl --disable --noproxy "*" -s --max-time 30 --config - < <(printf "url = \"https://api.cloudflare.com/client/v4/graphql\"\nheader = \"Content-Type: application/json\"\nheader = \"Authorization: Bearer %s\"\ndata-binary = \"@%s\"\n" "$CF_API_TOKEN_ANALYTICS_READ" "$BF") \
  | jq -c "(.errors // empty), (.data.viewer.zones[0].httpRequestsAdaptiveGroups[]? | {hour:.dimensions.datetimeHour, n:.count})"'
rm -f "$QF" "$BF"
```

The zone identifier is an identifier, not a credential, so passing it to `jq --arg` is acceptable; the bearer token only ever travels through curl's stdin config, response headers and the request config are never printed, and the discovery `jq` prints names only. Run the hourly read for the windows 2026-11-07T12:00Z to 23:43Z (pre-flip) and 23:44Z to now (post-flip), once for `/health` and once for a Supabase-free path (the Step A control), and compare the quantile fields hour by hour.

**Token prerequisite (a separate change, tracked in #12441).** Step C needs a new token, `CF_API_TOKEN_ANALYTICS_READ` (permissions Analytics:Read and Zone:Read), bound to a **new subcommand** of `plugins/soleur/scripts/cloudflare-readonly.sh`, with **no fallback to any other token** (CTO ruling). State this plainly: the wrapper is a closed, **GET-only** subcommand set, and GraphQL analytics is a **POST** endpoint, so the new subcommand needs a **documented read-only-POST exception** to the wrapper's GET-only contract. Neither the token nor the subcommand exists in this change; creating the token is a credential change that belongs to the owner. The commands above are the request shape the subcommand must reproduce, not a sanctioned manual path.

##### Interpretation (what each outcome would mean; none has been observed)

| Observation | Reads as | Supports |
|---|---|---|
| Step A: the control's p90 is also elevated against its own earlier sample, while `/health` is elevated too | An edge or connection effect shared by every path to this origin | Candidate 3 (or 1, if the tail clusters after restarts) |
| Step A: only `/health` is elevated and the control is flat | App-side or Supabase variance | Candidate 4 |
| Step A re-run now: neither path differs from the pre-flip baseline | Small-sample noise (n=30 spread) | None; close the item |
| Step A: the tail clusters in the minutes after an `origin-tls: listening` pair | Post-restart warm-up | Candidate 1 |
| Step B: the Supabase leg alone shows the same tail shape as `/health` | The database leg dominates the tail regardless of TLS | Candidate 4 |
| Step C: a step in origin duration at 23:43Z, stable across restarts and across colos | The flip itself | Candidate 3 (or 2 if it tracks CPU) |
| Step C: no step at 23:43Z, but the tail follows restarts | Redeploy warm-up | Candidate 1 |
| Step C: a `/health`-only step with a flat control path | App-side or Supabase variance | Candidate 4 |

Step A cannot prove the flip caused anything: no pre-flip control sample exists, so it localizes the effect (edge versus app) rather than attributing it. The only decisive test of the strict-mode effect would be a controlled flip-back, which is production-mutating, is the owner's decision, and is not proposed here.

##### Marker ruling: no in-app `SOLEUR_HEALTH_TIMING` marker now

Ruled by the CTO agent, 2026-11-08: the procedure above answers the question without a code change, so no timing marker is added in the follow-ups PR. Revive the marker if any one of these happens: (1) the Supabase-free control also regresses by more than 50 ms at p90; (2) Cloudflare origin duration shows a step change aligned with the flip; (3) a user-facing latency complaint arrives.

If revived, the shape is: a `warn`-level line (Vector drops INFO, so an info marker would never reach Better Stack) named `SOLEUR_HEALTH_TIMING` with the fields `total_ms`, `supabase_ms`, `tls` and `protocol`; emitted AFTER the response is written, inside try/catch; only when `total_ms > 500`, plus a 1-in-50 sample; at most 6 lines per minute; the response body and status unchanged (`health-keyword-monitor-contract.test.ts` pins the body the monitors read).

##### Still unverified (do NOT record as verified)

- The cause of the p90 rise after the flip; whether it is a regression at all rather than n=30 noise.
- That `strict` changes user-facing latency in either direction.
- Every candidate in the table: redeploy warm-up, TLS CPU in Node, new-connection handshakes under `strict`, and the per-request Supabase round trip in `/health`.
- That `/robots.txt` makes no Supabase call and is never served from the Cloudflare cache; that it is a fair Supabase-free control.
- That `/rest/v1/` answers 200 for the public anon key, and that the three variable names exist in Doppler `soleur/prd`.
- The exact origin-duration quantile field names, the `count` selection, the variable type names, and the per-plan time-range cap of the Cloudflare GraphQL analytics API; that schema introspection is permitted for the future token.
- That the sub-millisecond-per-request TLS CPU figure holds on these hosts.
- Per-colo behaviour: no per-colo data has been collected.
- Whether the 11 restart pairs between 01:05Z and 16:17Z coincide with any tail samples (no per-pair times are recorded here).
- That the token `CF_API_TOKEN_ANALYTICS_READ` and its wrapper subcommand will be accepted (the POST exception is a design change, not yet reviewed).

##### Addendum 2026-11-09: origin response time for /health (Cloudflare analytics)

Read this first: this addendum supersedes the "Token prerequisite" paragraph, the Step C text that says the token and subcommand do not exist, and the "Real 502/520 rate" row of the open-checks table below. Those rows are left as written (additions-only: this addendum is inserted in the p90 section ahead of "What was NOT run before the flip", and no earlier line of the file was edited); what changed is stated at the end of this addendum. It is conditioned on the merge of the change that adds the subcommands (Ref #12441, #10479, #10205). No cause is claimed for anything below.

Every figure in the first two lists is **owner-supplied, not re-derived by this wrapper**: the owner ran the first query live against Cloudflare GraphQL `httpRequestsAdaptiveGroups` (path filter `/health`, hourly groups) before this change; nothing here was re-read by an agent.

**Origin response time for `/health`, hourly rows (owner-supplied, not re-derived)**

- Window: 217 hourly rows, 2026-10-31T20Z to 2026-11-09T20Z.
- Before the flip (171 h): median hourly p50 332 ms, median hourly p90 477 ms.
- After the flip (45 h): median hourly p50 269 ms, median hourly p90 855 ms.
- Daily median hourly p90: 462 to 645 ms for each day from 11-01 to 11-07 (11-02 was the highest, 645 ms), then 851 ms on 11-08 and 859 ms on 11-09.
- The step coincides with the strict flip at 2026-11-07T23:43Z.
- p50 did not rise; only the tail did (about +385 ms).
- The tail clusters near 850 ms and 1390 ms.

**Figures that do not agree with each other (recorded, not fixed, not reconciled)**

- 171 h + 45 h is 216, against the 217 rows stated for the window. The hour 2026-11-07T23Z straddles the flip and the owner's split does not say where it went.
- The difference of the stated p90 medians is 855 - 477 = 378 ms, against "about +385 ms". The owner's figure was not re-derived, so which pairing gives +385 ms is not known.

**What the code on this branch says about keep-alive (read by this change, not measured)**

- The plain `:80` server (`apps/web-platform/server/index.ts`) and the `:443` TLS listener (`apps/web-platform/server/origin-tls.ts`) both assign `keepAliveTimeout = ORIGIN_TLS_KEEPALIVE_TIMEOUT_MS` (905000 ms, defined once in `origin-tls.ts`). A shorter keep-alive on `:443` than on `:80` is therefore ruled out as a configuration difference today. It was not always equal: the `:80` server ran Node's 5 s default until PR #12181 (merged 2026-11-06, commit `08a57c642a`) added the assignment, and this file does not record when that change deployed, so the pre-flip window of 171 h (from 2026-10-31T20Z) may span both `:80` settings.
- The remaining candidates are NOT separated by anything in this addendum: candidates 1, 2, 3 and 4 of the table above, in particular a new-connection TLS handshake on the Cloudflare-to-origin hop, redeploy restarts, TLS CPU and (candidate 4) the `/health` PostgREST round trip. The tail clusters above are a description of the data, not evidence for any one of them. A controlled flip-back is the owner's production decision and is not proposed here.

**5xx histogram (502, 520, 525, 526 and the other 5xx statuses)**

| Row | Status |
|---|---|
| Edge 5xx counts by hour and status, 216-hour window | `not yet read; first sanctioned read after merge` |

The exact command, run from a fresh checkout where `git diff origin/main -- plugins/soleur/scripts/cloudflare-readonly.sh` is empty:

```text
doppler run -p soleur -c prd_terraform -- plugins/soleur/scripts/cloudflare-readonly.sh analytics-edge-errors 216
```

The matching `/health` read is the same command with `analytics-health 216`. No wrapper run is recorded in this addendum; a result is recorded in a second dated addendum after the first sanctioned read, and the `not yet read` row above is then left as written. Both reads are `Unverified:` records, never `Checked:`, and `rows: 0` is never recorded as "no errors".

**Caveats that apply to any figure read with the new subcommands**

- Counts are sampled estimates (adaptive sampling); never compute an exact error rate from `count`.
- The dataset may under-report edge-generated blank 502/503/504 pages.
- The `/health` query is filtered by path only: it is not scoped to a host or to `requestSource`.
- Complete hours only, so the series lags by up to one hour.
- The window maximum is 216 hours, so it cannot reproduce the owner's 217-row window.
- The status dimension, the status range operators, `_DESC` ordering and the quantile field names for this dataset are not documented publicly; they are unverified until the first sanctioned read returns `ok`.

**Median of the hourly p90, to reproduce the owner's before/after comparison.** The input is the stored second output line of `analytics-health 216` (the evidence file `knowledge-base/engineering/operations/runbooks/evidence/<UTC date>-analytics-health-216h.json`, which is created by the post-merge follow-up and does not exist in this change). `--arg lo` is the first hour included, `--arg hi` the first hour excluded, both as `YYYY-MM-DDTHH:MM:SSZ` strings that sort as text. Run once for the hours before the flip and once for the hours after it (record the row count each median used: the 216-hour window ends before the read, so the earliest hours of the owner's range may fall outside it), and exclude the straddling 2026-11-07T23Z hour from both medians (state that in the record). Default pairs: before `--arg lo 2026-10-31T20:00:00Z --arg hi 2026-11-07T23:00:00Z`, after `--arg lo 2026-11-08T00:00:00Z --arg hi <the first hour after the last row>`:

```bash
jq --arg lo "<first hour included>" --arg hi "<first hour excluded>" \
  '[.series[] | select(.hour >= $lo and .hour < $hi and .p90_ms != null) | .p90_ms] | sort
   | length as $n | if $n == 0 then null elif $n % 2 == 1 then .[($n - 1) / 2] else (.[$n / 2 - 1] + .[$n / 2]) / 2 end' \
  <evidence file>
```

**Handoff for the post-merge read (ready to paste)**

Authority: the two reads are Class R and need no typed go from the owner; merging a wrapper fix PR (if the first read fails) is not Class R and does.

1. Preflight, from a checkout rebased onto the merged main: `git fetch origin main`, then `git diff origin/main -- plugins/soleur/scripts/cloudflare-readonly.sh` must print nothing. If it does, rebase onto `origin/main` and repeat; if it is still non-empty record `other: wrapper-drift` and stop.
2. Run both reads and keep an output only when the exit code is 0, line 1 is exactly `cloudflare-readonly: <subcommand> ok` and line 2 parses with `jq -e .`; never store stderr or an `unverified` line. The not-kept line is for the terminal only: record the reason token in the second addendum, never the parenthetical:

```bash
d=knowledge-base/engineering/operations/runbooks/evidence; mkdir -p "$d"
for sub in analytics-health analytics-edge-errors; do
  err=$(mktemp); out=$(doppler run -p soleur -c prd_terraform -- plugins/soleur/scripts/cloudflare-readonly.sh "$sub" 216 2>"$err"); rc=$?
  line1=$(printf '%s\n' "$out" | sed -n 1p); f="$d/$(date -u +%F)-$sub-216h.json"
  if [ "$rc" -eq 0 ] && [ "$line1" = "cloudflare-readonly: $sub ok" ] && printf '%s\n' "$out" | sed -n 2p | jq -e . >/dev/null 2>&1; then
    printf '%s\n' "$out" | sed -n 2p > "$f" && echo "kept $f"
  else
    echo "$sub: not kept, rc=$rc, stdout line 1: ${line1:-none}, stderr line 1: $(sed -n 1p "$err")"
  fi
  rm -f "$err"
done
```

3. Record each result as an `Unverified:` line in a second dated addendum (keys `Cloudflare analytics-health (F) #12441` and `Cloudflare analytics-edge-errors (G) #12441`), then act on the table below. At most two fix PRs in total across both queries.

| Wrapper output | Meaning | Next action |
|---|---|---|
| `unverified - api-error (graphql: unknown field ...)` | a field or filter name in a fixed query is wrong for this dataset | a fix PR to the wrapper (cap two in total across both queries); record `other: api-error` only, the parenthetical is data and is never copied |
| `unverified - api-error` (plain) | the vendor message did not pass the message gate | re-run once; if it repeats it counts as a fix PR (same cap) |
| `unverified - bad-response (shape)` or `(jq exit n)` | the vendor shape differs from the query's assumptions | a fix PR to the wrapper (same cap) |
| `unverified - upstream-error (...)` | 429, 5xx or a curl failure | one re-run after a pause, then record `other: upstream-error`; not a fix PR |
| `unverified - not-found` or plain `unverified - bad-response` | HTTP 404, or a non-numeric status | re-run once; if it repeats record `other: not-found` or `other: bad-response`; not a fix PR |
| `unverified - token-lacks-scope` | HTTP 403: the token lacks the zone scope | the owner's credential change; record `other: token-lacks-scope`; never answer with another token |
| `unverified - no-zone-access` | the zone is not visible to the token, or the zone id is wrong (not told apart) | check the zone id and the token's zone |
| `unverified - token-invalid` | the token is expired or revoked (it was rotated or passed the `expires_on` its verify answer reports) | rotation is the owner's credential change |
| `unverified - no-credential (<name>)` | the Doppler config lacks that variable | add it to the config; never borrow another token |
| `unverified - no-tool (jq or date)` | the host lacks the tool | record `no-tool` |
| no wrapper line on stdout | the wrapper wrote one fixed line to stderr only (exit 64 or 78), or doppler itself failed | read the printed `stderr line 1` and `rc`: rc 64 with a refused source or token shape is `other: refused-source` (a usage error records nothing, re-run correctly); rc 78 is `other: xtrace`; a doppler login or config error is `Unverified: no-credential` |

**Reconciliation with Step C and the token description above**

- Step C's request shape listed `clientRequestHTTPHost` and `requestSource: "eyeball"`. The owner-proven first query drops both and filters on the `/health` path only, so the `/health` series is not host- or `requestSource`-scoped.
- The "Token prerequisite" paragraph says Analytics:Read and Zone:Read. The owner-supplied description of the minted token is Analytics:Read on one zone, expiring 2027-02-07.

**Other results recorded 2026-11-09 (owner-supplied, not re-derived by this change)**

- Live-verify against production passed on 2026-11-09, as reported by the owner: `RESULT: PASS fresh conversation persisted and appeared in the rail via=reload elapsed=48s checks=33`. This change did not re-derive it: the CI log was searched and the line was not found. Search snapshot (the set of runs moves as new runs land): the 20 newest runs of `web-platform-release.yml`, by `gh run view <id> --log` limited to the first matching line per run. First pass on 2026-11-09 (newest run 42693428412): `RESULT: PASS` matched only the workflow's own script text in 8 of 20 runs, and `appeared in the rail via=` over those found no line. Re-run at about 2026-11-09T23:30Z (newest run 42717430338, created 23:04Z): script-text matches in 7 of 20 runs, no `appeared in the rail via=` line. This is not a failure of the check; it means the line was not located.
- WebSocket upgrade through the strict hop returned `101` (unauthenticated; not a signed-in check). The owner's brief puts it at 2026-11-08T14:49:20Z. The comment on #10479 (issuecomment-6725639019, an agent session, posted 2026-11-08T18:54:17Z) reports the same unauthenticated `101 Switching Protocols` result in its bake re-check at 16:35-16:37Z. The two times conflict and neither was re-derived; this change claims neither as the probe time. It shows an upgrade through the strict hop only: the signed-in WebSocket run is not done.

**What changed in the status tables above.** As of the merge of this change, the token `CF_API_TOKEN_ANALYTICS_READ` exists (per the owner; this change did not read Doppler) and `plugins/soleur/scripts/cloudflare-readonly.sh` has the subcommands `analytics-health` and `analytics-edge-errors` (fixed read-only GraphQL queries sent as a POST; see ADR-289 and `standing-delegation.md` section 9), so Step C is runnable through the wrapper after the merge, from a checkout that matches `origin/main`. Until a sanctioned read is recorded, the "Real 502/520 rate" row stays open and every analytics figure above is the owner's, not the wrapper's.

##### Addendum 2026-11-11: first sanctioned wrapper reads (Cloudflare analytics, Ref #12441)

Additions-only: the 2026-11-09 addendum above, including its `not yet read` row, is left as written; this addendum is the record that row pointed to, and the evidence files named in the median recipe above now exist. The owner authorised these reads in session on 2026-11-11 (they are Class R and need no typed go; this records the authorisation, not a gate). They ran at 2026-11-11T17:26:46Z (`analytics-health`) and 2026-11-11T17:26:47Z (`analytics-edge-errors`), from a detached checkout of `origin/main` at `408ad9c0e1` where `git diff origin/main -- plugins/soleur/scripts/cloudflare-readonly.sh` printed nothing, as `doppler run -p soleur -c prd_terraform -- plugins/soleur/scripts/cloudflare-readonly.sh <subcommand> 216`. Each exited 0, printed `cloudflare-readonly: <subcommand> ok` on line 1, wrote nothing to stderr, and its line 2 parsed with `jq -e .`. No wrapper fix PR was needed (0 of the 2 allowed). No cause is claimed for anything below. Every figure is a sampled estimate. The results are `Unverified:` lines because the wrapper's own header says the two analytics reads stay `Unverified:` records, never `Checked:`, even after the first sanctioned read.

Unverified: Cloudflare analytics-health (F) #12441 returned `ok`, 216 hourly rows, 2026-11-02T17Z to 2026-11-11T16Z (the 216-hour window cannot reach the owner's 2026-10-31T20Z start). Evidence file `knowledge-base/engineering/operations/runbooks/evidence/2026-11-11-analytics-health-216h.json`. Medians of the hourly values, 2026-11-07T23Z (the straddling hour) excluded from both sides, using the jq above:

| Period | Hours (rows) | Median hourly p50 | Median hourly p90 |
|---|---|---|---|
| Before the flip: 2026-11-02T17Z to 2026-11-07T22Z | 126 | 331 ms | 475 ms |
| After the flip: 2026-11-08T00Z to 2026-11-11T16Z | 89 | 277 ms | 859 ms |

Against the owner's figures (p50 332 and 269 ms, p90 477 and 855 ms): the before-flip medians (331 and 475 ms, on 126 h against the owner's 171 h) are within 2 ms; the after-flip medians (277 and 859 ms, on 89 h against the owner's 45 h, because this read runs about two days past the owner's window) differ by 8 ms (p50) and 4 ms (p90). The p90 step is present across the whole after-flip period (no hour below 778 ms). The p50 is not flat across it: the upper median of the hourly p50 by day is 258 ms (11-08), 279 ms (11-09), 416 ms (11-10) and 548 ms (11-11, 17 h), the last six hours read 547 to 675 ms, and the last three hourly p90 values are 1396 to 1465 ms. The owner's reading that p50 did not rise therefore holds for the first two days after the flip and not for the last two. This describes the series and claims no cause; the counts behind each hour are sampled estimates (32 to 48 requests per hour in the last six hours). This read is not host- or `requestSource`-scoped, and it separates none of the candidates in the table above.

Unverified: Cloudflare analytics-edge-errors (G) #12441 returned `ok`, 61 rows (hour and status), `truncated: false`, 216-hour window, rows spanning 2026-11-02T17Z to 2026-11-08T19Z. Evidence file `knowledge-base/engineering/operations/runbooks/evidence/2026-11-11-analytics-edge-errors-216h.json`. The 5xx histogram (sampled counts summed over the rows):

| Period | Rows | 500 | 503 | 520 | 521 | 522 | 524 | 525 / 526 |
|---|---|---|---|---|---|---|---|---|
| Window total | 61 | 163 | 5 | 39 | 143 | 8 | 2 | no rows |
| Before the flip (to 2026-11-07T22Z) | 56 | 163 | 5 | 22 | 120 | 8 | 2 | no rows |
| Straddling hour 2026-11-07T23Z | 1 | 0 | 0 | 0 | 3 | 0 | 0 | no rows |
| After the flip (2026-11-08T00Z on) | 4 | 0 | 0 | 17 | 20 | 0 | 0 | no rows |

The status dimension, its range operators, `orderBy datetimeHour_DESC` and the duration quantile names (p50 and p90 are present) were the unverified items in the caveats above; both queries were accepted and returned `ok`. With `truncated: false` the wrapper re-sorts the rows, so the ordering itself is not observable and only its acceptance is shown. The edge query is filtered to the host `app.soleur.ai` (all paths) while the health query is filtered to the `/health` path, so the two reads do not cover the same requests. All 163 of the 500 counts fall on 2026-11-06. The last row is 2026-11-08T19Z; no row was returned for 2026-11-08T20Z to 2026-11-11T16Z, which is recorded as no rows, never as no errors (sampling, and the dataset may under-report edge-generated blank 502/503/504 pages). No 525 or 526 row appears in the window, which is a description of this read and not evidence about certificate validation on the hop. No 502 or 504 row appears either. 520 and 521 rows exist on both sides of the flip (after it: three 521 rows and one 520 row of 17 at 2026-11-08T19Z, all within the first 20 hours), so as a description they do not mark it.

Not separated by these reads: candidates 1 to 4 of the table above, and any link between the p90 step and the edge 5xx rows. A controlled flip-back is the owner's production decision and is not proposed here.

##### Addendum 2026-11-16: second wrapper reads and the CTO ruling (Cloudflare analytics, Ref #12441)

Written 2026-11-17; records the 2026-11-16 reads, a 2026-11-17 laptop sample, and the CTO rulings of 2026-11-16 and 2026-11-17. Additions-only: the 2026-11-09 and 2026-11-11 addenda above are left as written, and this read supersedes nothing in them. The one exception is a reading note, not an edit: the line "**Status: unexplained.**" at the head of this p90 section stays as written, and is now read together with the CTO ruling of 2026-11-16 below. No cause is claimed beyond that ruling. Every figure is a sampled estimate, so the results are `Unverified:` lines, as in the 2026-11-11 addendum.

Source: `cloudflare-readonly.sh analytics-health 216` and `cloudflare-readonly.sh analytics-edge-errors 216`, read 2026-11-16 at about 17:00Z from `origin/main` (checkout SHA not recorded). The 8 hourly health rows dated 11-07 put the window start at 2026-11-07T16Z if the series had no gaps, which places the reads in the 16Z hour. The health read is Cloudflare-side origin response time for the `/health` path; it is path-filtered and not host-scoped. The edge read is filtered to the host `app.soleur.ai` (all paths). The two reads do not cover the same requests.

Unverified: Cloudflare analytics-health (F) #12441, read 2026-11-16 about 17:00Z. Daily medians of the hourly p50 and p90:

| Day (UTC) | Median hourly p50 | Median hourly p90 |
|---|---|---|
| 11-07: the 11-07 daily median, over the 8 hourly rows dated 2026-11-07 inside that read's window, recorded as given; the raw file is lost, so whether the straddling 23Z hour was among the 8 rows is not recorded, and the 2026-11-11 recipe excluded it | 233 ms | 468 ms |
| 11-08 | 258 ms | 852 ms (max hourly p90 1388 ms) |
| 11-09 | 279 ms | 859 ms |
| 11-10 | 416 ms | 869 ms |
| 11-11 | 545 ms | 883 ms |
| 11-12 | 546 ms | 1378 ms |
| 11-13 | 555 ms | 892 ms |
| 11-14 | 572 ms | 1388 ms |
| 11-15 | 556 ms | 902 ms |
| 11-16, 00Z to 07Z | 540 to 795 ms (hourly range) | 846 to 1477 ms (hourly range) |
| 11-16, 08Z to 15Z | 206 to 273 ms (hourly range) | 810 to 852 ms (hourly range) |

As a description only: the 11-08, 11-09 and 11-10 p50 figures equal the 2026-11-11 addendum's upper daily medians (258, 279 and 416 ms). That addendum's 11-11 figure (548 ms, 17 h) and this read's 545 ms (full day) differ by 3 ms.

Unverified: Cloudflare analytics-edge-errors (G) #12441, read 2026-11-16 about 17:00Z. The 5xx histogram by day (sampled counts):

| Day (UTC) | 500 | 503 | 520 | 521 | 525 / 526 |
|---|---|---|---|---|---|
| 11-07 (only the hours inside this read's window) | no rows | 1 | no rows | 20 | no rows |
| 11-08 | no rows | no rows | 17 | 20 | no rows |
| 11-09 | no rows | no rows | no rows | no rows | no rows |
| 11-10 | no rows | no rows | no rows | no rows | no rows |
| 11-11 | 46 | no rows | no rows | no rows | no rows |
| 11-12 | 206 | no rows | no rows | no rows | no rows |
| 11-13 | no rows | no rows | no rows | no rows | no rows |
| 11-14 | no rows | no rows | no rows | no rows | no rows |
| 11-15 | no rows | no rows | no rows | no rows | no rows |
| 11-16 | no rows | 2 | no rows | 1 | no rows |
| Total | 252 | 3 | 17 | 41 | no rows |

"No rows" means the read returned no row for that day and status. It is never a record of no errors (sampling, and the dataset may under-report edge-generated pages). No 525 or 526 row appears; that describes this read and is not evidence about certificate validation on the hop. The 2026-11-11 read returned no rows from 2026-11-08T20Z to 2026-11-11T16Z. The raw file of this read is lost, so the hours of its 11-11 rows are not recorded, and whether they fall after the 2026-11-11 read's last hour is not known.

Unverified: laptop corroboration, client-side `GET /health` x30 (n=30 each; a different measurement from the Cloudflare-side series). 2026-11-16 16:55Z: p50 0.325 s, p90 0.484 s. 2026-11-17 11:33Z: p50 0.247 s, p90 0.320 s.

**Limitation.** The raw hourly file from this read was lost to a session-scratchpad wipe, so no evidence file exists for it and the figures above cannot be re-derived. The wrapper's window ends at the current hour and starts 216 h before it (`gql_window`: `[floor(now to the hour) - 216 h, floor(now to the hour))`). By the window arithmetic, the last pre-flip hour (2026-11-07T22Z) is outside the window for every read from 2026-11-16T23:00Z on, and the straddling 23Z hour is outside it from 2026-11-17T00:00Z. So the daily medians above are the only surviving pre-flip comparison from the 2026-11-16 read. The committed `evidence/2026-11-11-analytics-health-216h.json` and `evidence/2026-11-11-analytics-edge-errors-216h.json` are the only surviving hourly pre-flip record (126 pre-flip hourly rows, 2026-11-02T17Z to 2026-11-07T22Z).

Provenance of the four 2026-11-16 CTO lines below: #10479 comment 6946870123 records the p90 "provisionally attributed" and p50 "unexplained" rulings and the need for a site-split, host-filtered query. The rest of the detail (the `coloCode`, host and end-time-offset shape, the restart and Supabase candidates, the 500s line and the evidence bar) was relayed from the same CTO ruling in the 2026-11-16 session brief. It is recorded in PR #12843's `decision-challenges.md` (`knowledge-base/project/specs/archive/20261117-140324-feat-one-shot-origin-tls-records-10479-12441/decision-challenges.md`) and is not in that comment.

Ruled by CTO agent, 2026-11-16 (#10479 comment 6946870123, detail per PR #12843): the p90 step at the 11-08 strict flip (about 470 ms to about 850 ms) is "provisionally attributed" to the strict TLS origin hop. Confirming it needs a site-split (`coloCode`), host-filtered (`app.soleur.ai`) query with an end-time offset, as a later wrapper change, tracked in #12846 (filed 2026-11-17).

Ruled by CTO agent, 2026-11-16 (#10479 comment 6946870123, candidates per PR #12843): the p50 rise from 11-10 to 11-16 08:00Z is "unexplained". It ended at the 08:55Z release, before the web-2 replaces at 11:51Z and 12:01Z, so the replace is ruled out. The candidates are process state cleared by a restart, or Supabase latency (candidate 4 in the table above).

Ruled by CTO agent, 2026-11-16 (per PR #12843; not in #10479 comment 6946870123): the 500s on 11-11 and 11-12 map to no known incident (unverified).

Ruled by CTO agent, 2026-11-16 (per PR #12843; not in #10479 comment 6946870123), evidence bar: "attributed" needs a change point within ±1 h, a matching mechanism read, and no alternative event in the window. "Noise" means the values stay within the pre-event hourly range. Anything else is "unexplained".

Ruled by CTO agent, 2026-11-17 (marker; per PR #12843 and #12845): trigger (2) of the 2026-11-08 marker ruling ("Cloudflare origin duration shows a step change aligned with the flip") was first met by the 2026-11-11 read, and was not acted on then. The marker is revived as #12845, in the shape the marker ruling gives. No code is added here.

Save every analytics read with the Handoff step 2 loop above and commit the file it writes; never leave a read in a session scratchpad.

##### Addendum 2026-11-19: the per-colo host-scoped read and its pre-registered test (Ref #12846)

Additions-only: the 2026-11-09, 2026-11-11 and 2026-11-16 addenda above are left as written. This addendum is conditioned on the merge of the change that adds `analytics-health-colo` to `plugins/soleur/scripts/cloudflare-readonly.sh` (Ref #12846). It was written before any `analytics-health-colo` data existed: it fixes the window and the test first, so the data cannot shape the rule. No cause is claimed for anything below.

**The read.** `cloudflare-readonly.sh analytics-health-colo <hours> <end-offset-hours>`, Records key `Cloudflare analytics-health-colo (H) #12846`, run as `doppler run -p soleur -c prd_terraform -- plugins/soleur/scripts/cloudflare-readonly.sh analytics-health-colo <H> <O>` from a checkout that matches `origin/main`. It sends one fixed, compiled-in, read-only GraphQL query (a POST, token `CF_API_TOKEN_ANALYTICS_READ`, zone from Doppler `CF_ZONE_ID`) for the complete UTC hours `[E - H h, E)`, where `E` is the current hour minus `O` hours. `H` is 1 to 216 and `O` is 0 to 527, so a window reaches back at most 743 hours. It covers Cloudflare-side origin response time (average, p50 and p90 of `originResponseDurationMs`) and the sampled request count, per hour and per colo (`coloCode`), for requests to the host `app.soleur.ai` on the path `/health`. It does not cover any other host or path, any client-side timing, or the origin's own view of a request. It has no `requestSource` filter, on purpose (CTO F5): the only differences from `analytics-health` (F) are the host filter and the colo split, so the 2026-11-11 path-only evidence file can check the new rows. The Step C query shape above included `requestSource: "eyeball"`; it was left out here on purpose. Line 2 prints `zone` (the zone the read describes), `window_end`, `window_hours`, `rows`, `truncated` (true at the 10000-row cap), a fixed `note` and `series`. A colo code is printed only as three capital letters, otherwise as `null`. Counts are sampled estimates. Three vendor behaviours are unverified until the first real read: that `coloCode` splits this dataset, that the host and path filters apply together, and how the 10000-row cap is reported. The read's results are always `Unverified:` lines, never `Checked:`, like F and G.

**The pre-registered window (R1)**, verbatim from the 2026-11-19 decision record (`knowledge-base/project/specs/archive/20261120-104525-feat-one-shot-12846-health-colo-split/decision-challenges.md`):

> Ruled by CTO agent, 2026-11-19: H=216, window end E=2026-11-12T12:00:00Z (start 2026-11-03T12:00:00Z), O = (floor_hour(now) - E)/3600 via `date -u`, refuse outside 0..528; record E, O and the read instant - fixing the target window makes the read reproducible whatever the read time; the flip sits at +107.7 h / -108.3 h.

CTO T6 later narrowed the offset bound to 0..527. The wrapper enforces it (`MAX_OFFSET`, exit 64, nothing sent); the handoff loop below checks the offset's shape only and leaves the range to the wrapper (CTO Q9, D5 amended).

**The rule as first ruled (R2, superseded the same day by T2)**, verbatim:

> Ruled by CTO agent, 2026-11-19: (superseded by T2 the same day) a colo-hour qualifies at sampled count >= 10; a colo is judged with >= 24 qualifying hours each side; baseline = qualifying hours stamped <= 2026-11-07T22Z (23Z is mixed, never baseline); change point = the first qualifying hour whose p90 exceeds the colo's baseline max, and it must be 2026-11-07T23Z or 2026-11-08T00Z; sustained = every qualifying hour in the next 24 h above the baseline max with >= 6 of those hours qualifying, else "not judged"; host-level "supported" only if >= 1 judged colo is positive, no judged colo shows a sustained exceedance starting outside +-1 h, and no other event is in the window; else "not supported" or "inconclusive" with the reason - deliberately strict against false attribution.

**The falsification rule that replaces it (T2)**, verbatim:

> Ruled by CTO agent, 2026-11-19: an "other event" is any origin-path change in `[2026-11-07T22:43Z, 2026-11-08T00:43Z]` (the 23:47-23:50Z release deploy, the 00:14-00:15Z restart pair, Doppler writes 22:54:34Z, 23:41:47Z, 00:13:25Z, any `git log origin/main` release deployed in that span); the read is a falsification test with outcomes `not supported` or `inconclusive` only, and the label stays "provisionally attributed" unless the outcome is `not supported`; the 23Z hour is never baseline and never counts toward either side's 24 hours but can be a change point; change point = first qualifying hour at or after 23Z whose p90 exceeds the colo's baseline max; a colo is positive when its change point is 23Z or 00Z and it is sustained (hours cp+1..cp+24 each above the baseline max, >= 6 of them qualifying); every qualifying hour from 01Z on is scanned as a possible start of a sustained run; verdict `not supported` if >= 1 colo is judged and none is positive, or if any non-positive judged colo has a sustained run starting at 01Z or later; otherwise `inconclusive` with the reason; the jq recipe goes into this PR's runbook addendum and is run against three synthetic fixtures before real data exists - a release deploy shares the flip's hour, so "supported" was never reachable (dissent: a pre-registered exclusion of that deploy by its diff was rejected as judgment-dependent).

**The null-colo rule (D2)**, verbatim:

> Ruled by CTO agent, 2026-11-19: `colo: null` rows are never judged; any null-colo row with count >= 10 makes the verdict `inconclusive: invalid-colo`; the verdict line and the handoff kept line print `null_colo_rows=<n> null_colo_qualifying=<m>` - a hidden colo can change the verdict only if it has qualifying hours, so rows under 10 cannot move it, and voiding on any null row could waste the only read before the old zone is deleted.

**The terms, as the recipe below implements them.** T2 defines four terms. It keeps three more from R2 without restating them.

- Kept from R2. "Qualifying": a colo-hour row with `count >= 10` and a non-null `p90_ms` (the non-null part is CTO Q1; the D2 count `null_colo_qualifying` still counts null-colo rows by `count >= 10` alone). "Baseline": the qualifying hours stamped 2026-11-07T22Z or earlier; the baseline max is the largest `p90_ms` among them. "Judged": a colo with at least 24 qualifying hours on each side, where the before side is the baseline and the after side is the qualifying hours stamped 2026-11-08T00Z or later. The 23Z hour counts toward neither side.
- T2 term 1, "other event": any origin-path change in `[2026-11-07T22:43Z, 2026-11-08T00:43Z]` (listed below).
- T2 term 2, "change point": the first qualifying hour at or after 2026-11-07T23Z whose `p90_ms` is above the colo's baseline max.
- T2 term 3, "sustained" from a start hour `s`: each of the 24 clock hours `s+1` to `s+24` has a row whose `p90_ms` is above the baseline max, and at least 6 of those 24 rows qualify. The recipe steps by clock hour, never by row position. Three readings are fixed here, before any data exists: a clock hour with no row is not above the baseline max, so it breaks the run; a row under count 10 must still be above the baseline max (it only does not count toward the 6); a value equal to the baseline max is not above it. A row whose `p90_ms` is null never qualifies, whatever its count, and is never above the baseline max, so inside a run it breaks the run (W1; CTO Q1).
- T2 term 4, "positive": a judged colo whose change point is 2026-11-07T23Z or 2026-11-08T00Z and is sustained from that hour.
- The scan: for each judged colo that is not positive, every qualifying hour from 2026-11-08T01Z on whose `p90_ms` is above the baseline max is tried as the start of a sustained run. A colo that is not judged is never positive and is never scanned.
- The verdict: `not supported` if at least one colo is judged and none is positive, or if any judged colo that is not positive has a sustained run starting at 01Z or later. Otherwise `inconclusive`, with one reason from the closed set below. `colo: null` rows are never judged (D2).

**The recipe.** Input: one kept `analytics-health-colo` evidence file. Output: line 1 is the verdict, `not supported` or `inconclusive: <reason>`, followed by `; null_colo_rows=<n> null_colo_qualifying=<m>`. Then comes one line per colo, sorted by colo code: whether it was judged, its before and after counts, its baseline max, its change point, whether it is positive, and the first hour from 01Z on that starts a sustained run (`late_run`). Run it from the repository root with this four-line block (the falsification suite pins it line for line):

```bash
/usr/bin/env -i /usr/bin/jq -e '.zone == "5af02a2f394e9ba6e0ea23c381a26b67" and .subcommand == "analytics-health-colo" and .window_end == "2026-11-12T12:00:00Z" and .window_hours == 216 and (.series | type == "array" and all(.hour | type == "string" and . >= "2026-11-03T12:00:00Z" and . < "2026-11-12T12:00:00Z"))' "$file" >/dev/null || { echo "refused: $file is not the pre-registered read (zone, subcommand or R1 window)"; false; } &&
R=$(awk '/^<!-- health-colo-r2-recipe:start -->$/ { f = 1; next } /^<!-- health-colo-r2-recipe:end -->$/ { f = 0 } f && /^```/ { g = !g; next } f && g { print }' knowledge-base/engineering/operations/runbooks/origin-tls-strict-flip.md) &&
{ [ "$(printf '%s\n' "$R" | sha256sum | cut -d' ' -f1)" = "e30242b23618c50cf7c0629bc16e55155d239d1117f08ffae6018086664a7641" ] || { echo "other: recipe-drift"; false; }; } &&
/usr/bin/env -i /usr/bin/jq -r -f <(printf '%s\n' "$R") "$file"
```

The first line refuses a file that is not the pre-registered read: another zone, another subcommand, or rows outside the R1 window (CTO Q7). The hash check refuses a recipe that differs from the one pre-registered here; the falsification suite pins the same hash, so the hash changes only with a CTO ruling row (CTO Q6).

If the main read was split into two H=108 files (see the keep rules below), join them first, the newer file first, and run the recipe on the joined file. If a half was split again into two H=54 reads, pass every kept file to the same command, newest first, in place of the pair (the windows are half-open, so a correct split has no duplicate rows, and any overlap fails closed as `bad-input`):

```bash
/usr/bin/env -i /usr/bin/jq -s 'if (try ((map(.zone) | unique | length) == 1 and all(.[]; .subcommand == "analytics-health-colo") and ([range(1; length) as $i | ((.[$i - 1].window_end | fromdateiso8601) - .[$i - 1].window_hours * 3600) == (.[$i].window_end | fromdateiso8601)] | all)) catch false) then .[0] + {window_hours: (map(.window_hours) | add), rows: (map(.rows) | add), truncated: (map(.truncated) | any), series: (map(.series) | add | sort_by(.hour, .colo))} else {subcommand: "join-refused"} end' "$newer" "$older" > "$joined"
```

A join of files from different zones, of another subcommand, or with a gap or overlap between windows yields an object the run block's first line refuses, so the run prints `refused: <file> is not the pre-registered read (zone, subcommand or R1 window)` and the recipe never runs (CTO Q5, Q7; fed to the recipe alone it is `inconclusive: bad-input`). Pass only the main read's kept files, never the archival one, newest window end first. Recording the two run-block refusals: a `refused:` line is recorded as `Unverified: Cloudflare analytics-health-colo (H) #12846, other: not-pre-registered` after a check of the join and file order, and `other: recipe-drift` as `Unverified: ... other: recipe-drift` (the recipe changed without a CTO ruling row; never run a different recipe).

The `inconclusive:` reasons are a closed set. The recipe prints no other:

| Reason | When |
|---|---|
| `bad-input` | The input is not a kept `analytics-health-colo` file: not an object, `subcommand` is not `analytics-health-colo`, `truncated` is not `false`, or a row has an hour that is not on the hour, a colo that is neither three capital letters nor `null`, a missing or negative count, a missing `p90_ms` key or a `p90_ms` that is neither a number nor null, or two rows with a non-null colo share an hour and that colo (CTO Q1, Q2). Line 1 is then `inconclusive: bad-input` alone. |
| `invalid-colo` | Any `colo: null` row has `count >= 10` (D2). It wins over every other outcome, `not supported` included. |
| `no-judged-colo` | No colo is judged. |
| `positive-colo` | At least one judged colo is positive, and no judged colo that is not positive has a sustained run from 01Z on. This is the outcome the flip predicts, and it is still not "supported" (see below). |

<!-- health-colo-r2-recipe:start -->

```jq
# health-colo R2 recipe: CTO T2 with the D2 null-colo rule, pre-registered 2026-11-19 (Ref #12846).
# Input: one kept analytics-health-colo evidence file. Output: line 1 is the verdict, then one line per colo.
# k is the clock-hour offset from the straddling hour 2026-11-07T23Z (k = 0); 00Z is k = 1, 01Z is k = 2.
def F: "2026-11-07T23:00:00Z" | fromdateiso8601;
def q: .count >= 10 and .p90_ms != null;
def okrow: type == "object"
  and (.hour | type == "string" and test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:00:00Z\\z"))
  and (.colo == null or (.colo | type == "string" and test("\\A[A-Z]{3}\\z")))
  and (.count | type == "number" and . >= 0)
  and has("p90_ms") and (.p90_ms == null or (.p90_ms | type == "number"));
def okinput: type == "object" and .subcommand == "analytics-health-colo" and .truncated == false
  and (.series | type == "array") and (.series | all(okrow))
  and (.series | map(select(.colo != null)) | (map([.hour, .colo]) | unique | length) == length);
def judge:
  (map(. + {k: (((.hour | fromdateiso8601) - F) / 3600)}) | sort_by(.k)) as $rows
  | ($rows | map(select(q))) as $qr
  | ($qr | map(select(.k <= -1))) as $base
  | ($qr | map(select(.k >= 1))) as $after
  | ($base | map(.p90_ms) | max) as $m
  | (reduce $rows[] as $r ({}; .[$r.k | tostring] = $r)) as $by
  | def sustained: . as $s | [range($s + 1; $s + 25) | $by[tostring]] as $w
      | ($w | all(. != null and .p90_ms > $m)) and ([$w[] | select(. != null and q)] | length >= 6);
    (($base | length) >= 24 and ($after | length) >= 24) as $judged
  | (if $judged then [$qr[] | select(.k >= 0 and .p90_ms > $m)] | .[0] else null end) as $cp
  | ($judged and $cp != null and ($cp.k == 0 or $cp.k == 1) and ($cp.k | sustained)) as $positive
  | (if $judged and ($positive | not)
     then [$qr[] | select(.k >= 2 and .p90_ms > $m) | .k | select(sustained)] | .[0]
     else null end) as $late
  | {judged: $judged, before: ($base | length), after: ($after | length), baseline_max: $m,
     change_point: (if $cp == null then null else $cp.hour end), positive: $positive,
     late_run: (if $late == null then null else $by[$late | tostring].hour end)};
if okinput | not then "inconclusive: bad-input"
else
  ([.series[] | select(.colo == null)] | length) as $n
  | ([.series[] | select(.colo == null and .count >= 10)] | length) as $nq
  | [.series | map(select(.colo != null)) | group_by(.colo)[] | {colo: .[0].colo} + judge] as $c
  | [$c[] | select(.judged)] as $j
  | (if $nq > 0 then "inconclusive: invalid-colo"
     elif ($j | length) == 0 then "inconclusive: no-judged-colo"
     elif ($j | all(.positive | not)) or ($j | any(.late_run != null)) then "not supported"
     else "inconclusive: positive-colo" end) as $v
  | "\($v); null_colo_rows=\($n) null_colo_qualifying=\($nq)",
    ($c[] | "colo=\(.colo) judged=\(.judged) before=\(.before) after=\(.after) baseline_max=\(.baseline_max) change_point=\(.change_point) positive=\(.positive) late_run=\(.late_run)")
end
```

<!-- health-colo-r2-recipe:end -->

**Recorded outputs**, 2026-11-19 (the cases after `bad-input-duplicate-row` were added in review, on 2026-11-19 and 2026-11-20, under the rulings in `decision-challenges.md`), before any real H data existed: the recipe above, run on the synthetic fixture `plugins/soleur/test/fixtures/health-colo-falsification/base.json` with each case's one-line patch. `plugins/soleur/test/health-colo-falsification.test.sh` checks that this block equals its case list, in order, that each of thirteen recipe mutations turns a named case RED, and that the recipe's sha256 equals the value in the run command above. In the base fixture, colo AAA steps from 400 ms to 900 ms p90 at 23Z and colo BBB stays at 400 ms (both at count 20, 26 hours before 23Z and 60 after it).

<!-- health-colo-r2-outputs:start -->

```text
base-positive-23Z: inconclusive: positive-colo; null_colo_rows=0 null_colo_qualifying=0
class-none-positive: not supported; null_colo_rows=0 null_colo_qualifying=0
class-no-judged-colo: inconclusive: no-judged-colo; null_colo_rows=0 null_colo_qualifying=0
i-cp-00Z-positive: inconclusive: positive-colo; null_colo_rows=0 null_colo_qualifying=0
i-cp-01Z-not-positive: not supported; null_colo_rows=0 null_colo_qualifying=0
ii-before-23-not-judged: inconclusive: no-judged-colo; null_colo_rows=0 null_colo_qualifying=0
ii-before-24-judged: not supported; null_colo_rows=0 null_colo_qualifying=0
ii-after-23-not-judged: inconclusive: no-judged-colo; null_colo_rows=0 null_colo_qualifying=0
ii-after-24-judged: not supported; null_colo_rows=0 null_colo_qualifying=0
iii-6-qualifying-positive: inconclusive: positive-colo; null_colo_rows=0 null_colo_qualifying=0
iii-5-qualifying-not-positive: not supported; null_colo_rows=0 null_colo_qualifying=0
iv-dip-at-cp24-breaks: not supported; null_colo_rows=0 null_colo_qualifying=0
iv-dip-at-cp25-holds: inconclusive: positive-colo; null_colo_rows=0 null_colo_qualifying=0
v-missing-hour-in-run: not supported; null_colo_rows=0 null_colo_qualifying=0
v-missing-hour-after-run: inconclusive: positive-colo; null_colo_rows=0 null_colo_qualifying=0
vi-count-9-in-run: not supported; null_colo_rows=0 null_colo_qualifying=0
vi-count-10-in-run: inconclusive: positive-colo; null_colo_rows=0 null_colo_qualifying=0
vi-p90-equal-baseline-max: not supported; null_colo_rows=0 null_colo_qualifying=0
vi-p90-above-baseline-max: inconclusive: positive-colo; null_colo_rows=0 null_colo_qualifying=0
vii-late-run-from-06Z: not supported; null_colo_rows=0 null_colo_qualifying=0
vii-exceedance-01Z-only: inconclusive: positive-colo; null_colo_rows=0 null_colo_qualifying=0
viii-late-run-from-01Z: not supported; null_colo_rows=0 null_colo_qualifying=0
viii-run-from-00Z-positive: inconclusive: positive-colo; null_colo_rows=0 null_colo_qualifying=0
ix-null-colo-under-10: inconclusive: positive-colo; null_colo_rows=3 null_colo_qualifying=0
ix-null-colo-at-10: inconclusive: invalid-colo; null_colo_rows=3 null_colo_qualifying=1
ix-null-colo-overrides-not-supported: inconclusive: invalid-colo; null_colo_rows=1 null_colo_qualifying=1
bad-input-truncated: inconclusive: bad-input
bad-input-other-subcommand: inconclusive: bad-input
bad-input-duplicate-row: inconclusive: bad-input
bad-input-truncated-absent: inconclusive: bad-input
bad-input-not-an-object: inconclusive: bad-input
bad-input-series-not-an-array: inconclusive: bad-input
bad-input-negative-count: inconclusive: bad-input
bad-input-hour-off-the-hour: inconclusive: bad-input
bad-input-colo-not-three-capitals: inconclusive: bad-input
order-unsorted-series: inconclusive: positive-colo; null_colo_rows=0 null_colo_qualifying=0
x-null-p90-unjudged-colo: inconclusive: positive-colo; null_colo_rows=0 null_colo_qualifying=0
x-null-p90-in-run-breaks: not supported; null_colo_rows=0 null_colo_qualifying=0
x-null-p90-baseline-not-counted: not supported; null_colo_rows=0 null_colo_qualifying=0
bad-input-p90-key-absent: inconclusive: bad-input
ix-null-colo-null-p90-at-10: inconclusive: invalid-colo; null_colo_rows=1 null_colo_qualifying=1
ix-two-null-colos-one-hour: inconclusive: positive-colo; null_colo_rows=2 null_colo_qualifying=0
```

<!-- health-colo-r2-outputs:end -->

**Other events in the window `[2026-11-07T22:43Z, 2026-11-08T00:43Z]`**, by pointer to this runbook's own records:

- the release run 42426213123 that deployed v0.395.7: `deploy` 23:47:12Z to 23:48:34Z, `verify-peer-deploy` to 23:49:53Z, restart pair 23:48:28Z / 23:49:43Z ("Restarts before and after the flip" above);
- the v0.395.8 restart pair 00:13:58Z / 00:15:11Z (same table);
- the v0.395.6 restart pair 22:55:45Z / 22:56:58Z (same table). It is not in T2's list, but it falls inside the window and is an origin-path change by T2's definition;
- the Doppler `prd_terraform` writes at 22:54:34Z, 23:41:47Z and 00:13:25Z (the Act 3 record above and "What was NOT run before the flip" below);
- any release in `git log origin/main` deployed in that span.

`cloudflare-readonly.sh change-history` cannot add to this list: it reads only the last 7 days, and its token sits under the dev config, so it cannot reach 2026-11-07.

**"Supported" is not a reachable outcome.** The v0.395.7 release deploy is an origin-side change in the flip's own hour, and a per-colo shape cannot tell the two apart: both act on the origin side. So the label on the p90 step stays "provisionally attributed" (the CTO ruling of 2026-11-16 above) unless the outcome is `not supported`. On `not supported` it becomes "unexplained" (the 2026-11-16 evidence bar's word for a step that is neither attributed nor noise), recorded as `p90 step at the 11-08 strict flip: unexplained - per-colo falsification test not supported (#12846)` (CTO Q3). Every `inconclusive:` outcome, `positive-colo` included, leaves "provisionally attributed" in place.

**Deadline.** Only the old zone holds the flip-window hours. It has been in status `moved` since 2026-11-18 and may be deleted from about 2026-11-25 (Cloudflare deletes a Free-plan zone 7 days after it enters `moved`, and says the timing for a paid plan such as this Pro zone "may not correspond": <https://developers.cloudflare.com/dns/zone-setups/reference/domain-status/>; check the zone's status before the read), and #12931 will change Doppler `CF_ZONE_ID` to the new zone. A read after the `CF_ZONE_ID` change prints the new zone in the `zone` field; a read after the deletion prints no line 2 at all and stops with `no-zone-access` (exit 14). Hard date for the capture: 2026-11-24 (CTO T3). Run it in the session that lands the change, from a fresh `origin/main`, push the kept evidence files alone on a branch at once, then post a comment on #12846 with a line starting `S1-HEALTHCOLO-CAPTURED: <read instant, YYYY-MM-DDTHH:MM:SSZ>` followed by the kept file names, the branch and the archival read's result (its kept file, or its not-kept line). Post it only when the main read is kept for the whole R1 window (the H=216 file, or every split file); otherwise record the fallback line below instead. The follow-through tracker for that line (#13003, CTO Q10) closed on PASS on 2026-12-01, and its probe is retired by #13586. The comment is a record marker, which standing-delegation §9 item 5 keeps outside Class R: the owner posts it, or the session posts it under the owner's typed go. Then record the verdict later: the verdict has no deadline, the capture does. The verdict goes into the change that closes #12846, as an `Unverified:` line carrying the recipe's line 1. If the capture cannot run in time, record `Unverified: Cloudflare analytics-health-colo (H) #12846, other: no-zone-access` (or `other: wrong-zone`); the label then stays "provisionally attributed", with the 2026-11-11 evidence file as the only wrapper-read pre-flip hourly record (the 2026-11-09 addendum also holds owner-supplied pre-flip figures).

**If the first H read fails.** Route by the wrapper header's "What to do next" table. `api-error (graphql: ...)`, a repeated plain `api-error`, or `bad-response (shape)`/`(jq exit n)` means one wrapper fix PR for H, at most one in total. It names the field as written in the compiled-in query, never the vendor text. Merging it is not Class R: it needs the owner's typed go, and it must merge before 2026-11-24 so the read can be re-run from a fresh `origin/main`. If it cannot land by then, record `Unverified: Cloudflare analytics-health-colo (H) #12846, other: api-error` (or `other: bad-response`), and the label stays "provisionally attributed" (CTO Q8).

**Handoff loop for the H read.** This copy is the one that runs. Paste it into a bash shell at the repository root.

```bash
d=knowledge-base/engineering/operations/runbooks/evidence; mkdir -p "$d"; sub=analytics-health-colo; fetched=yes
git fetch -q origin main || fetched=no
keep='.window_end == $e and .window_hours == $h and .zone == "5af02a2f394e9ba6e0ea23c381a26b67" and .rows > 0 and .truncated == false'
diag='"zone=\(.zone | tostring) rows=\(.rows) truncated=\(.truncated) window_end=\(.window_end) window_hours=\(.window_hours)"'
nulls='"null_colo_rows=\([.series[] | select(.colo == null)] | length) null_colo_qualifying=\([.series[] | select(.colo == null and .count >= 10)] | length)"'
h_read() { # $1 = H, $2 = window end E (YYYY-MM-DDTHH:00:00Z). 0 kept | 2 truncated only | 1 not kept
  [ "$fetched" != no ] || { echo "other: fetch-failed (git fetch origin main failed; nothing was read)"; return 1; }
  git diff --quiet origin/main -- plugins/soleur/scripts/cloudflare-readonly.sh || { echo "other: wrapper-drift"; return 1; }
  local H="$1" Es="$2" E now O err out rc line1 j f
  [[ "$Es" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:00:00Z$ ]] || { echo "refused: E is not an on-the-hour UTC stamp"; return 1; }
  E=$(date -u -d "$Es" +%s) || { echo "refused: date could not read E=$Es"; return 1; }
  now=$(date -u +%s); O=$(( (now - now % 3600 - E) / 3600 ))
  [[ "$O" =~ ^[0-9]+$ ]] || { echo "refused: H=$H O=$O is not a whole number of hours (E in the future?)"; return 1; }
  err=$(mktemp); out=$(doppler run -p soleur -c prd_terraform -- plugins/soleur/scripts/cloudflare-readonly.sh "$sub" "$H" "$O" 2>"$err"); rc=$?
  line1=$(printf '%s\n' "$out" | sed -n 1p); j=$(printf '%s\n' "$out" | sed -n 2p); f="$d/$sub-${H}h-end$(date -u -d "$Es" +%Y%m%dT%HZ).json"
  if [ "$rc" -eq 0 ] && [ "$line1" = "cloudflare-readonly: $sub ok" ] && printf '%s\n' "$j" | /usr/bin/env -i /usr/bin/jq -e --arg e "$Es" --argjson h "$H" "$keep" >/dev/null 2>&1; then
    rm -f "$err"
    if [ -L "$d" ] || [ -L "$f" ]; then echo "refused: $f or its directory is a symlink"; return 1; fi
    ( set -C; printf '%s\n' "$j" > "$f" ) || { echo "refused: $f already exists"; return 1; }
    echo "kept $f, read at $(date -u +%FT%TZ), $(printf '%s\n' "$j" | /usr/bin/env -i /usr/bin/jq -r "$nulls")"; return 0
  fi
  echo "$sub H=$H E=$Es: not kept, rc=$rc, stdout line 1: ${line1:-none}, stderr line 1: $(sed -n 1p "$err"), line 2: $(printf '%s\n' "$j" | /usr/bin/env -i /usr/bin/jq -r "$diag" 2>/dev/null || echo 'not JSON')"; rm -f "$err"
  if [ "$rc" -eq 0 ] && printf '%s\n' "$j" | /usr/bin/env -i /usr/bin/jq -e '.truncated == true' >/dev/null 2>&1; then return 2; fi
  return 1
}
h_read 216 2026-11-12T12:00:00Z; r=$?
if [ "$r" -eq 2 ]; then
  h_read 108 2026-11-12T12:00:00Z; r1=$?; h_read 108 2026-11-08T00:00:00Z; r2=$?
  q1=-; q2=-; q3=-; q4=-
  if [ "$r1" -eq 2 ]; then h_read 54 2026-11-12T12:00:00Z; q1=$?; h_read 54 2026-11-10T06:00:00Z; q2=$?; fi
  if [ "$r2" -eq 2 ]; then h_read 54 2026-11-08T00:00:00Z; q3=$?; h_read 54 2026-11-05T18:00:00Z; q4=$?; fi
  echo "split reads: H=108 $r1 $r2, H=54 $q1 $q2 $q3 $q4 (0 kept; 1 not kept: record that line, unless it refused because the file already exists, which means it was kept earlier; 2 truncated at H=54: record other: truncated; - not needed)"
fi
h_read 216 2026-11-18T17:00:00Z   # archival capture of the old zone's last full week; never a verdict input
```

Keep rules (CTO T3): rc 0, line 1 exactly `cloudflare-readonly: analytics-health-colo ok`, `.window_end == E`, `.window_hours == H`, `.zone` exactly `5af02a2f394e9ba6e0ea23c381a26b67` (the old zone named in #12931, compared in full so no prefix can collide; a read of any other zone is not the flip-window record; CTO Q7), `.rows > 0`, `.truncated == false`. A truncated main read falls back to two H=108 reads split exactly at 2026-11-08T00Z (a half that truncates again is split once more, at its midpoint, into two H=54 reads; the loop runs those itself). The `.window_end` check also makes a read whose offset was computed in a different hour from the wrapper's own clock fail closed; re-run it. The archival capture (H=216 ending 2026-11-18T17:00Z) is never a verdict input and has no fallback: if it is not kept, its not-kept line goes into the capture comment and nothing is re-read. The loop needs GNU `date` (`-d`), as the wrapper does. Hardening (CTO D5): the fetch and wrapper-drift checks run before every read and never `exit` (a pasted interactive shell would close), and a failed `git fetch` refuses the read rather than skipping the drift check; `E` and `O` are checked by shape, and the offset's range is left to the wrapper's own bound, which refuses with exit 64 and sends nothing (CTO Q9, D5 amended); evidence files are named by the read's window end, so a re-run in a later hour or on a later day refuses rather than writing a second file; the evidence write is one noclobber write, so an existing file or a dangling symlink refuses it; every jq in the loop runs under `env -i`, so a planted `~/.jq` cannot redefine a builtin. The kept line prints `null_colo_rows=<n> null_colo_qualifying=<m>` (CTO D2); a not-kept line prints the full zone id (it is public, and a wrong zone can share any prefix), `rows`, `truncated`, `window_end` and `window_hours`. The arithmetic, the keep predicate (old zone kept; new zone and `rows: 0` refused), the refusals, the split path and `bash -n` were run on 2026-11-19 and again on 2026-11-20 against a stub `doppler` and synthetic line-2 values; the real `doppler run` line is first exercised by the post-merge read.

**This session's premise read.**

Unverified: Cloudflare analytics-health (F) #12441, premise read for #12846, run 2026-11-19T10:03:19Z through `doppler run -p soleur -c prd_terraform -- plugins/soleur/scripts/cloudflare-readonly.sh analytics-health 216`: `ok`, 199 contiguous hourly rows, 2026-11-10T10Z to 2026-11-18T16Z, and no rows after them (inferred, not printed: F prints no zone, and the series ending at the 2026-11-18 move is taken to mean the configured zone was the old zone). Evidence file `knowledge-base/engineering/operations/runbooks/evidence/2026-11-19-analytics-health-216h.json`. The window starts 2026-11-10T10Z, so no pre-flip hour is in it and it adds nothing to the flip comparison. Every figure in it is a sampled estimate.

##### Addendum 2026-11-22: the H capture and the T2 outcome (Ref #12846)

Written 2026-11-23; records the 2026-11-22 reads. Additions-only: the addenda above, the recipe block and its sha256 are left as written. The durations and the request counts behind them are sampled estimates.

**The reads.** Both ran on 2026-11-22 through the H handoff loop in the 2026-11-19 addendum, from a fresh `origin/main` at `6e491a9fd4`. Both passed the loop's keep rules on zone `5af02a2f394e9ba6e0ea23c381a26b67`, each as one H=216 read, so no split was needed. The files are under `knowledge-base/engineering/operations/runbooks/evidence/`.

| Read | Read at | Evidence file | Window end E | Offset O | Hours | Rows | `truncated` |
|---|---|---|---|---|---|---|---|
| Main (the R1 window) | 2026-11-22T22:59:45Z | `analytics-health-colo-216h-end20261112T12Z.json` | 2026-11-12T12:00:00Z | 250 | 216 | 2264 | false |
| Archival (never a verdict input) | 2026-11-22T22:59:47Z | `analytics-health-colo-216h-end20261118T17Z.json` | 2026-11-18T17:00:00Z | 101 | 216 | 2198 | false |

R1 asks for E, O and the read instant. The read instants are copied from the loop's `kept <file>, read at <time>` lines, because the files do not carry them. The loop does not print O, so both values above are derived: the read instant's hour (2026-11-22T22:00:00Z) minus E. The main read printed `null_colo_rows=0 null_colo_qualifying=0`.

**The T2 outcome.** The pinned four-line block above ran on the main file only, and its hash check passed. The record, carrying the recipe's line 1 verbatim:

Unverified: Cloudflare analytics-health-colo (H) #12846, inconclusive: positive-colo; null_colo_rows=0 null_colo_qualifying=0

The file holds 36 colos: 2 judged and 34 not judged. The two judged colos:

| Colo | Qualifying hours before | Qualifying hours after | Baseline max (ms) | Change point | Positive | Late run |
|---|---|---|---|---|---|---|
| SEA | 29 | 27 | 514 | 2026-11-08T00:00:00Z | true | null (not scanned) |
| IAD | 49 | 45 | 342 | 2026-11-08T14:00:00Z | false | null |

**What this does and does not show.** SEA is positive. IAD is not, and has no sustained run from 01Z on, so the outcome is `positive-colo`. SEA's `null` means the recipe does not scan a positive colo, not that SEA has no late run. IAD is not flat: by a direct count from the file, not a recipe output, 25 of its 45 qualifying after-hours are above its baseline max, the first at 14Z. A per-colo shape cannot separate the flip from the v0.395.7 release deploy in the same hour, so this is still not "supported". The label on the p90 step stays "provisionally attributed", because every `inconclusive:` outcome leaves it in place. The evidence bar for "attributed" (CTO ruling, 2026-11-16) is not met: the window holds the other origin-path changes listed under "Other events in the window" in the 2026-11-19 addendum, and this runbook names no read as the matching mechanism read. No cause is claimed.

**Not run.** The 2026-11-19 addendum's "check the zone's status before the read" was not run, because the wrapper has no zone-status subcommand. The read's own `zone` field and the keep predicate are what showed the old zone was still readable at the read. They do not show the zone's Cloudflare status.

#### What was NOT run before the flip

- The local read-only plan (Act 0): not run. The flip plan itself (1 change) was read after the fact in the apply log.
- The Sentry `feature:origin_tls` read and the `pagerules-ssl` check: last read at about 19:58Z on 2026-11-07 (0 events; 0 active page rules; reported in PR #12341), not re-run immediately before the flip.
- Doppler activity log, `prd_terraform` writes in the window (account `ops@jikigai.com` for every entry, secret names not shown): 22:54:34Z (1 updated), 23:41:47Z (1 added, discussed above) and 00:13:25Z (1 updated). The 22:54:34Z and 00:13:25Z writes are **not attributed** here.

##### Verify `origin-tls-event` is live (read-only; run after the merge-triggered apply)

1. `gh run list --workflow apply-sentry-infra.yml --branch main --limit 3 --json databaseId,conclusion,headSha,createdAt`. Expected: a run whose `headSha` is the merge commit of PR #12434 or a later one on `main`. A `conclusion: success` alone is not enough: the kill switch (`[skip-sentry-apply]` on its own line of the merge commit message) skips the apply steps and the run can still end green.
2. `gh run view <databaseId> --json jobs --jq '.jobs[] | select(.name | test("apply"; "i")) | .steps[] | select(.name | test("Terraform apply|live fidelity")) | {name, conclusion}'`. Expected: both steps, `Terraform apply (cron + uptime monitors)` and `sentry_alert live fidelity (AC19/AC20)`, with `conclusion: success`. `skipped` on either, or no output at all (the kill switch skips the whole `apply` job), means nothing was applied or compared, so the rule is still **DECLARED**. The fidelity step compares every declared `sentry_alert` field by field against live Sentry and fails the run on a divergence; a pass is the evidence the rule exists live as declared.
3. After the next scheduled `Sentry Alert Drift Detection` run (`scheduled-sentry-alert-drift.yml`): `gh issue list --label ci/sentry-alert-drift --state open --json number,title`. Expected: no open issue. That probe compares live Sentry with the committed `alert-reference.json`, which this PR extends with `origin-tls-event`. Optionally read the org workflows endpoint (README section "Audit") and look for the rule named `origin-tls-event`; the fidelity step in 2 already checks its fields, so this read is a convenience, not a gate.

If step 1 shows no run for the merge commit, or step 2 shows `skipped`, `failure` or no output, the state stays **DECLARED**. Do not write "live" anywhere until steps 1 and 2 pass.

### Open checks (plainly)

| Check | Owner of the check | State |
|---|---|---|
| Signed-in WebSocket connects through the edge under `strict` (the upgrade path has never been exercised through the TLS hop by a probe) | **owner** (no probe exists) | open |
| +1 h and +24 h rechecks (the 30-request loop and the Sentry query), rollback kept armed for the whole window | whoever runs the soak | pending |
| Sentry `feature:origin_tls` | anyone with the read token | not re-read after the flip. The alert rule `origin-tls-event` (any `feature=origin_tls` event, `frequency_minutes` 47) is **DECLARED** in the follow-ups PR; it is live only after the merge-triggered `apply-sentry-infra.yml` run has been read (see "Verify the rule is live" below). Until then the pull-based query in "Sentry check" is the only check |
| Real 502/520 rate over a fixed window (Cloudflare analytics) | **owner** mints the token, then the **agent** runs it (no sanctioned reader until then) | open. A read-only reader needs the `CF_API_TOKEN_ANALYTICS_READ` token and a `cloudflare-readonly.sh` subcommand (with a documented read-only-POST exception), tracked in `#12441`; see "/health p90 after the strict flip" Step C |
| Port 80 | stays OPEN (CTO ruling 2026-11-13: closing it is a second destroy and a deploy, in its own PR with Authenticated Origin Pulls, #12743) | open |
| Rollback time-to-effect at the edge | | **unmeasured**: the apply run took 109 to 370 s on this workflow; the flip's own upper bound (about 55 s from the ruleset write to the first passing probe) is the only edge figure |

## Why this order

`ORIGIN_TLS_REQUIRED=1` makes absent or invalid certificate material FATAL at startup (ADR-321 decision 6). It is read only when a container starts. With it live
on both hosts BEFORE the edge flips, a deploy whose certificate material is bad fails its candidate (canary) container, the redeploy fails and the old container
keeps serving while the edge is still `flexible`: nobody sees anything.

**Scope of that guarantee (read this before calling the flip safe).** It covers certificate-MATERIAL failures caught at the candidate container. It does not cover:

- A **production-start failure** after the candidate passes (for example the `-p 0.0.0.0:443:3443` publish failing): ADR-321 decision 7 accepts that the previous
  image is not restored and the host is left down until a human intervenes. Under `strict` that is a user-visible outage on that host regardless of the order.
- An **older image** (before the TLS listener) deployed after the flip: it has nothing on :443, so every request is a 525/526 under `strict`.
- A **later Doppler change** to the certificate material (rotation, deletion) that takes effect at the next restart: REQUIRED makes that restart fail at the candidate
  (good), but a host that restarts for another reason (reboot, crash loop) with bad material and no candidate gate can come up unable to serve TLS.
- The **WebSocket upgrade path**, which has never crossed the edge-to-origin TLS hop under `strict` (the canary exercises `GET /health` only).

Until the release carrying PR #12388 is deployed, the startup line does not print whether `ORIGIN_TLS_REQUIRED` was in effect, so "REQUIRED is live" is proven by ORDERING (the Doppler write precedes a green redeploy,
which precedes fresh per-host lines), not read directly. From that release on, the `origin-tls: listening` line carries `required: true|false` (read it with the `required=` command below; production rows that predate it print `required=null`).

**Listener events after the bind (ADR-321 item 11, ruled 2026-11-08).** Before the bind, a listener `error` is fatal under REQUIRED (the candidate container fails). After it: an unexpected `close` of the https server is reported
(`tags.reason=unexpected-close`) and is fatal under REQUIRED, so `--restart unless-stopped` restarts the container; a server `error` is reported at most once a minute (`extra.suppressed` counts the rest) and the process keeps serving.
**A dead :443 that raises neither event** (a docker-proxy or iptables failure, a rejected certificate) is not detected in-process. The detectors are the Better Stack `app`/`app_health` monitors (a page after roughly 4 to 6 minutes) and the
https LB monitor (an "Unhealthy" email only; web-1 is never drained). **No Sentry alert rule for `feature:origin_tls` is live**: the rule `origin-tls-event` is DECLARED in the follow-ups PR and is live only after the merge-triggered `apply-sentry-infra.yml` run is read, so a Sentry event is a pull-based check until then. Recovery for a dead
:443 is a redeploy.

## Act 0 - read-only preconditions before act 3 (anyone; all runnable; the Expected column is the PRE-FLIP state)

**Historical (done 2026-11-07).** Since the cleanup the `--canary` row exits 64 (retired), the `ENABLE_ORIGIN_TLS_*` names are inert, and the live ruleset has 3 rules
(`rule_count` 3, `enabled_ssl_rules` 2, the adopted rule `strict`). Use "Rollback" for any change to the app host's SSL mode now.

| Check | Command | Expected |
|---|---|---|
| Doppler names only | `doppler secrets --only-names -p soleur -c prd \| grep ORIGIN_TLS` and `doppler secrets --only-names -p soleur -c prd_terraform \| grep ENABLE_ORIGIN_TLS` | `ORIGIN_TLS_CERT_B64`, `ORIGIN_TLS_KEY_B64`, `ORIGIN_TLS_REQUIRED`; and only `ENABLE_ORIGIN_TLS_CANARY_RULE` (strict absent). Never print values |
| Both hosts listening on the minted certificate, and `required` per host | `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 6h --grep 'origin-tls: listening' --limit 300 \| jq -r '.raw \| fromjson \| select(has("CONTAINER_NAME")) \| select(tostring \| contains("origin-tls: listening")) \| "\(.SYSLOG_TIMESTAMP) host=\(.host) required=\(.message.required)"' \| sort \| tail` (the pino fields are an OBJECT at `.message`, verified against production rows on 2026-11-08; rows from before PR #12388 print `required=null`) | fresh lines for `soleur-web-platform` AND `soleur-web-2` after the act 2 redeploy, and `required=true` on both once the release carrying PR #12388 is live; (the same rows carry `fingerprint256` 7B:E5:11:D0... and `daysLeft` about 5474 inside the pino message) |
| No origin-TLS errors in Sentry | see "Sentry check" below | 0 events (and the control query returns rows) |
| Canary still proves the strict handshake (retired 2026-11-13: `--canary` now exits 64) | `bash apps/web-platform/infra/origin-tls-probe.sh --canary` | exit 0, `mode=canary result=TLS-ON-ORIGIN-HOP`, TLSv1.3 |
| Normal traffic still plain | `bash apps/web-platform/infra/origin-tls-probe.sh` | `PLAIN-ORIGIN-HOP` (the pre-flip truth) |
| No page rule can override the Configuration Rule | `doppler run -p soleur -c prd_terraform -- plugins/soleur/scripts/cloudflare-readonly.sh pagerules-ssl` | `active_rule_count` 0 |
| Live ruleset matches the code | `... cloudflare-readonly.sh config-entrypoint` | `rule_count` 5, `enabled_ssl_rules` 2 plus one per ORIGIN-TLS switch that is on (3 before the flip: flexible app, apex `full`, canary `strict`; 4 after it); the app-host strict rule present with `enabled` false once the merge apply has run |
| Dashboard-added rules would be deleted by the whole-list update | `gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=entrypoint-audit -f reason="pre-flip entrypoint audit (ADR-321)"` then read the run and #6767 | no finding for `http_config_settings`. The audit prints a LIVE rule count only (it does not compare against the declared count), so also compare that count with the rule blocks in `seo-config-rules.tf`; the apply plan's single enabled change is the better evidence |
| The plan the flip will execute | local read-only plan, from `apps/web-platform/infra` with the init and variable set the apply job uses (`doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform plan -no-color -input=false -var="ssh_key_path=/tmp/ci_ssh_key.pub" -target=cloudflare_ruleset.seo_config_settings`), with `TF_VAR_enable_origin_tls_strict=true` set for that one command | exactly one in-place change to `cloudflare_ruleset.seo_config_settings`, `enabled` false to true on the `ORIGIN-TLS STRICT` rule, no `+`/`-` rule lines. **Not run by the author** (it needs the Tier-B loader's variables); the apply job AUTO-APPROVES its own plan, so this local plan is the only human look before the flip |
| Latency baseline | the 30-request loop below | record p50/p90 |
| Edge error baseline | the 30-request loop below (client-side) | 30 of 30 200 |

Latency and error loop (run before, right after, at +1 h and +24 h; the baseline measured minutes before the flip was non200=0, p50 0.190 s, p90 0.239 s):

```bash
for i in $(seq 1 30); do curl -s -o /dev/null -w '%{time_starttransfer} %{http_code}\n' --max-time 10 "https://app.soleur.ai/health?l=$i-$RANDOM"; sleep 1; done > /tmp/lat.$$
awk '$2!=200{b++} END{print "non200=" b+0}' /tmp/lat.$$; cut -d' ' -f1 /tmp/lat.$$ | sort -n | awk '{a[NR]=$1} END{print "n=" NR " p50=" a[int(NR*0.5)] "s p90=" a[int(NR*0.9)] "s max=" a[NR] "s"}'; rm -f /tmp/lat.$$
```

This is a client-side sample of `/health`, not the real 502/520 rate: no sanctioned reader of Cloudflare edge analytics exists in the repo tooling, so the true rate over a fixed
window is an **owner act** (Cloudflare dashboard, Analytics, status codes 502 and 520-526 for `app.soleur.ai`, same window before and after) until `#12441` lands, after which the agent reads it through the subcommand.

Sentry check (GET only; token NAME `SENTRY_ISSUE_RO_TOKEN`, Doppler `soleur/prd`; `scripts/sentry-issue.sh` has no feature-search mode, so this is the exact call):

```bash
doppler run -p soleur -c prd -- bash -c 'curl --disable --noproxy "*" -s --max-time 30 -G "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/" \
  --data-urlencode "field=timestamp" --data-urlencode "field=message" --data-urlencode "field=host_name" --data-urlencode "field=phase" --data-urlencode "query=feature:origin_tls" \
  --data-urlencode "statsPeriod=24h" --data-urlencode "dataset=errors" --data-urlencode "per_page=20" \
  --config - < <(printf "header = \"Authorization: Bearer %s\"\n" "$SENTRY_ISSUE_RO_TOKEN") | jq -c "{n:(.data|length), err:(.detail // null)}"'
# control (must return rows, or the zero above means nothing): swap the query for "has:feature"
```

Reading a Sentry event: `feature=origin_tls`, `op` is `load`, `create` or `listen`; `tags.reason` names the cause; `tags.phase` (listen events only) is `startup` (the bind failed: fatal under REQUIRED, the candidate container
fails) or `runtime` (after the bind). A `phase:runtime` event means the listener was up and then raised a server `error` (reported at most once a minute; the process continues) or closed unexpectedly (`reason=unexpected-close`; fatal under
REQUIRED, so the container restarts): look at the host's restart count and its `origin-tls: listening` rows. The query `feature:origin_tls phase:runtime` and `field=phase` were accepted by the API (HTTP 200) on 2026-11-08, but
**no event carrying `phase` exists yet, so the tag path is not verified against a real event** (a `has:phase` control returned 0).

Owner acts (no probe exists): the `web_lb_health` "Unhealthy" notification mail (inbox), pool health (the sanctioned Cloudflare reader has no pool-health subcommand; the
`ga-monitor-https` run summary is the existing instrument), and the signed-in WebSocket connect.

## Act 3 - the flip (owner's go)

**Historical record (done 2026-11-07). Do NOT run:** since the cleanup the `enable_origin_tls_strict` variable does not exist, so the Doppler secret below is inert
and the dispatch changes nothing at the edge.

```bash
doppler secrets set ENABLE_ORIGIN_TLS_STRICT=true -p soleur -c prd_terraform > /dev/null
gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=manual-rerun -f reason="ADR-321: strict flip for app.soleur.ai"
```

**The value must be the lowercase string `true`.** Terraform converts the env value to a bool; `True`, `1` or `yes` fail the conversion and abort the WHOLE root's plan,
not just this rule. After the apply, read the plan in the run log (`gh run view <id> --log | grep -E 'Plan:|will be updated'`): it must say one in-place change.

Proof after (and record the time-to-effect: poll the probe every 10 s from the moment the apply ends until it passes):

- `bash apps/web-platform/infra/origin-tls-probe.sh --require-tls` (`--canary` is retired) exits 0 with `result=TLS-ON-ORIGIN-HOP`, `transport=TLSv1.3`.
- The 30-request loop: still 30 of 30, p50/p90 compared with the baseline.
- Sentry `feature:origin_tls` quiet; no `origin-tls: a client failed the TLS handshake` burst in Better Stack; the pool still healthy; the signed-in WebSocket connects (owner act).
- Re-check at **+1 h and +24 h** with the loop and the Sentry query, and keep the rollback below armed for that whole window. Port 80 stays open until these pass (CLO condition 3).

## Rollback (a reviewed forward PR to `full`; `flexible` only as a last resort; never `git revert`)

*Ruled by CTO agent, 2026-11-13: no switch remains, by design; the rollback is a forward PR, the owner's dashboard edit is the break-glass.* *Ruled by CTO agent,
2026-11-15 (fix round): the rollback target is `full`, not `flexible`.* `full` keeps the Cloudflare-to-origin hop encrypted (without certificate validation) and keeps
working through `0.0.0.0:443:3443` after #12743 closes port 80. `flexible` is a last resort, only when the origin TLS listener itself is down: **plaintext to origin,
nothing pages, revert the same day** (port 80 is open to Cloudflare today, so a `flexible` origin serves 200 with no alert; after #12743 it returns 521). Never `git revert`
the cleanup: it would re-add the two ORIGIN-TLS rules and their switches. **Simulated once on 2026-11-13** in a scratch detached worktree with the adopted rule set back
to `flexible` (each suite run once); the file list below is what that run needed, not a guess. A `full` forward PR edits the same files with `full` in place of
`flexible`; it has not been separately simulated. Below, "the rollback mode" is `full` (or `flexible` in the last-resort case).

**What the forward PR edits (one diff):**

1. `apps/web-platform/infra/seo-config-rules.tf`: the adopted rule (ref `dcb85b75bc3c4f4aa2a8c13a080bf854`) `ssl = "<rollback mode>"`, its `description` (it must stop saying
   "Strict"), and its comment block. Keep its `ref`, its expression `(http.host eq "app.soleur.ai")` and its position. If the expression changes too, the three exclusion
   sites in `apps/web-platform/infra/ssl-full-mitigation.test.sh` change with it.
2. `apps/web-platform/test/seo-config-rules.test.ts`: the Guard 1 constants `ADOPTED_SSL_MODE` (to the rollback mode) and `ADOPTED_SSL_DESCRIPTION`. Measured: with only the `.tf`
   edited, two rows go RED ("the adopted rule is strict, enabled, ref-pinned, expression and description exact" and the exactly-one `ssl = <mode>` row); with the two
   constants edited the suite is 25 of 25 again. No other test row changes.
3. `plugins/soleur/scripts/cloudflare-readonly.sh`, header B only: `with ssl=<rollback mode>`, plus a dated snapshot note. Measured:
   `plugins/soleur/test/cloudflare-readonly.test.sh` derives the expected value from the `.tf` and is RED ("header states the adopted rule's ssl value") until the header says
   `flexible`; `rule_count` 3 and `enabled_ssl_rules` 2 do not change.
4. `scripts/encryption-posture-ledger.json`, connection row 7 (Cloudflare edge -> web hosts origin): `cert_verification` back to `off`, the `tls` and `enforced_at` text, and an
   `exception` block carrying `tracking_issue` and `expires_on`. `scripts/lint-encryption-posture.py` does not read the ruleset (in the simulation it gave the same result with the
   `.tf` at `flexible` and row 7 still `on`); the rollback-coupling rows in `apps/web-platform/test/seo-config-rules.test.ts` (added after the simulation) go RED until
   row 7 `cert_verification` is no longer `on`.
5. The published wording, the SAME DAY (CLO ruling 2026-11-13): `docs/legal/privacy-policy.md` Section 11 and its Last Updated line, `docs/legal/data-protection-disclosure.md`
   8.1(c), the two mirrors `plugins/soleur/docs/pages/legal/privacy-policy.md` and `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`, and
   `LEGAL_DOC_SHAS` in `apps/web-platform/lib/legal/legal-doc-shas.ts`. The internal records that carry the same claim: `knowledge-base/legal/article-30-register.md`,
   `knowledge-base/legal/data-processing-agreement-template.md`, `knowledge-base/operations/domains.md` (SSL Mode row) and
   `knowledge-base/engineering/architecture/nfr-register.md`. The legal lints were not part of the simulation. The rollback-coupling rows (same test file) now tie the
   Privacy Policy, DPD, DPA template and Article 30 register wording (canonical and mirror) to the adopted rule's mode: a certificate claim is RED under any
   non-`strict` mode, a TLS-to-origin claim under `flexible`, `off` or a dropped `ssl`. `domains.md` and the NFR register are still on the author.
6. **`sdk_url`, whether or not `inngest-host-replace` has run.** The declared value is public (`https://app.soleur.ai/...`, ADR-100), and any later replace or birth
   would boot it; once a host polls it, a `full` rollback sends that poll over an unverified hop and a `flexible` one in plaintext across the public internet and voids ledger row 6 (leg 2). The forward PR
   re-points `sdk_url` in `apps/web-platform/infra/inngest-host.tf` to a private URL (loopback or 10.0.1.0/24), and in the same diff updates Guard 4 in
   `apps/web-platform/test/server/inngest/exec-placement-forward.test.ts` (it pins `sdk_url` to the route's `SERVE_HOST` + `servePath`) and the route if needed. It
   also corrects the ADR-100 Decision 1 amendment and the A7 addendum
   (`knowledge-base/legal/audits/2026-11-13-a7-leg2-owner-extension-inngest-sdk-url-poll.md`). The rollback-coupling rows enforce the legal wording (Privacy Policy,
   DPD, DPA template and Article 30 register, canonical and mirror), ledger row 7 and `sdk_url` (any host other than loopback or 10.0.1.0/24, any scheme, or an interpolated value, with a
   non-`strict` mode is RED; a present-tense note such as the Last Updated line counts, a past-tense *(Corrected …)* note does not); there is no row-6 escape in the guard. The ADR and addendum corrections are on the author.

   *Added 2026-12-03 (#12742, PR #13479):* from the merge of PR #13479, ledger row 6 ('dedicated inngest host -> web-platform app sdk_url poll') is
   `cert_verification: on` with no exception, and the SDK POLL ROW guard in the same test file couples it to `sdk_url` in both directions: a row `on` with any `sdk_url` other than
   `https://app.soleur.ai/api/inngest` is RED, and so is a label whose `(…)` slot does not name the declared `sdk_url`. The forward PR therefore also sets row 6
   to `cert_verification: off`, puts the new private URL in its label's `(…)` slot, and adds the `exception` block the lint requires (`tracking_issue`,
   `expires_on`). No A7 acceptance is available for that block: the 2026-11-17 record's Addendum — 2026-12-03 (d) bars accepting any fallback of this leg to
   plain HTTP under A7, by any route, and a CLO ruling cannot supply one. A CLO ruling is still a precondition of the forward PR: it decides
   whether the rollback may ship as an unaccepted, disclosed regression (its exception block then cites that ruling, not an acceptance) or
   must not ship. Correct `knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md` by a new
   addendum, not only the 2026-11-13 record.

**No `[ack-destroy]`.** Measured offline on 2026-11-13 (Terraform 1.9.8, cloudflare 4.52.7 from the plugin cache, prior state = the cleanup's 3 rules): `Plan: 0 to add,
1 to change, 0 to destroy`, the only diff `ssl = "strict" -> "flexible"`; through the real filter `resource_deletes` 0, `nested_deletes` 0. `ssl-full-mitigation.test.sh` and
the T65 suite stay green unchanged.

**Queue rule.** The forward PR goes FIRST in the merge queue. After an owner dashboard break-glass (below), no other `apps/web-platform/infra` PR may merge until it lands:
every per-merge apply targets `cloudflare_ruleset.seo_config_settings` and would put the dashboard edit back to `strict`.

Time to effect: the push apply (109 to 370 s on this workflow) plus edge propagation (unmeasured for a rollback; about 55 s was the flip's upper bound). Proof after:
`cloudflare-readonly.sh config-entrypoint` shows ref dcb85b75 `ssl=<rollback mode>`, `rule_count` 3, `enabled_ssl_rules` 2; under the last-resort `flexible`,
`origin-tls-probe.sh` (without `--require-tls`) reports `PLAIN-ORIGIN-HOP`.

What users see if `strict` goes wrong: Cloudflare error pages on every page, API call and WebSocket of `app.soleur.ai`, 525 (SSL handshake failed) or 526 (invalid SSL
certificate). Browser-to-edge TLS is unaffected.

**After any 525/526 window (rollback or break-glass): redeliver failed GitHub webhook deliveries.** GitHub does not retry a failed delivery, so every webhook that hit
`app.soleur.ai` during the window is lost until it is redelivered (the App's Advanced tab, or `gh api` on the app hook's `deliveries` and `.../attempts` endpoints, for each
delivery with a non-2xx status inside the window). Those endpoints (`GET /app/hook/deliveries`, `POST /app/hook/deliveries/{id}/attempts`) accept only a GitHub App
JWT, not the CLI user token (a plain `gh api` gets 401): mint one with the inline Option B recipe in `github-app-provisioning.md` (no helper script exists yet),
then call both with `-H "Authorization: Bearer <jwt>"`. The dashboard Advanced tab is the fallback.
**Corrected 2026-12-23 (#12158): use the customer App's Advanced settings.** The list holds only the deliveries of one App, and there are two. Customer events,
repository pushes included, arrive on the customer App (`/api/webhooks/github-customer`). The ops App's route has only acknowledged and dropped events since
#14324, so its list shows no failure. Do not reuse Option B for the customer App: it reads the ops App's pair, decodes a base64 key while the customer key is
stored as a raw PEM, rewrites the live webhook secret, and deletes the key file only after that step. No JWT recipe for the customer App is written yet. GitHub
lists and redelivers only the deliveries of the past 3 days (GitHub docs, "Redelivering webhooks", read 2026-12-23); after that the event is lost.

## Break-glass (OWNER ONLY; not agent-runnable)

If users are seeing 525/526 and the merge path is too slow, the owner edits the adopted rule in the Cloudflare dashboard (Rules, Configuration Rules, the rule described
"Strict SSL for app.soleur.ai (ADR-321, #10479)", SSL to **Full**; Flexible only if the origin TLS listener itself is down, and then plaintext to origin, nothing
pages, revert the same day), then opens the forward PR above at once so the next apply does not undo the edit (see "Queue rule").
The same-day wording correction applies from the moment of the dashboard edit. No API recipe is given on purpose: the sanctioned reader returns a summary, not a PUT body,
and a whole-list entrypoint PUT can silently drop the apex `full` rule (HTTP 526 on the HSTS-preloaded apex). The scheduled drift plan will also show the edit as drift
until the forward PR lands.

- **The Inngest coupling (CTO fix-round F2).** A dashboard edit leaves the repo `strict`, so no guard sees it. If any Inngest host already polls the public `sdk_url`,
  the edit makes that poll unverified under Full and plaintext under Flexible at once, and voids ledger row 6 (A7 leg 2) from that moment: the forward PR carries Rollback item 6 (`sdk_url` re-pointed,
  Guard 4, the ADR-100 amendment and A7 addendum) the same day. Until the forward PR lands, do not dispatch `inngest-host-replace` or an `inngest-host` birth
  (both boot the public `sdk_url`; the dispatch-time re-read in `inngest-server.md` would show the edit).

  > *Superseded 2026-12-03 (#12742), as to "voids ledger row 6 (A7 leg 2)":* row 6 is verified TLS from the merge of PR #13479 and no A7 acceptance remains to void. The edit
  > downgrades it, and the forward PR's Rollback item 6 now also covers row 6 (see the note under item 6).

## Cleanup (ADR-321 item 13, #10479, 2026-11-13)

The cleanup PR made the adopted rule `strict` on `app.soleur.ai` only (lb-staging dropped: no DNS record, and the certificate does not name it), deleted both ORIGIN-TLS
rules, both variables and the `--canary` probe mode, and left port 80 open (#12743). The two Doppler switches (`ENABLE_ORIGIN_TLS_CANARY_RULE`, `ENABLE_ORIGIN_TLS_STRICT`)
are now inert; deleting them is the owner's act (#12743). The change REMOVES two rules (`nested_deletes` 2, replayed in T65 against a regenerated offline real plan), so its
commit carries a line containing exactly `[ack-destroy]`, which reaches the squash merge message the push apply reads.

**Enqueue-time checks (CTO ruling D5, 2026-11-13).** The ack covers every destroy in the merge apply's plan, so: (1) immediately before enqueue, GraphQL
`mergeQueue(branch: "main")` lists no PR touching `apps/web-platform/infra/`; (2) after the merge, the push's commits contain only this squash commit; (3) the apply's
destroy list equals T65's (2 nested deletes on `cloudflare_ruleset.seo_config_settings`, nothing else). If (3) differs, stop and read the plan before anything else merges.

**A logs-alert count refusal at the merge apply is not a ruleset failure.** If the apply refuses on a Better Stack logs-alert count, that is a forward-PR fix to the
alert declarations; it does not mean the ruleset write failed. Read the ruleset state with `cloudflare-readonly.sh config-entrypoint` (expected `rule_count` 3, ref
dcb85b75 `ssl=strict`) before concluding either way.

**Recovery if the acked push apply is superseded, cancelled or fails before the ruleset write.** A `workflow_dispatch` cannot ack the deletes (its head message is empty,
so the guard refuses), and every later push apply also targets the ruleset, so EVERY later `apps/web-platform/infra` merge would be refused on the same two deletes. The
recovery is a re-merge: the next merge to main whose squash message carries an `[ack-destroy]` line on its own (a small follow-up PR is enough) plans the same 5 to 3
change and applies it. Read that plan's destroys first: the ack covers every destroy in it.

## Act 2 reference (done 2026-11-07; for a repeat)

web-1 swaps first (candidate container, drain, swap), then fans out to web-2. The deploy-webhook credentials are read from the Tier-B project (they also still exist in
`prd_terraform`, which is Tier-A readable until #9294 closes; do not use that copy):

```bash
WEB_HOST_PRIVATE_IPS=10.0.1.10,10.0.1.11 REDEPLOY_TIMEOUT_S=4800 \
 doppler run -p soleur-infra-privileged -c prd --only-secrets WEBHOOK_DEPLOY_SECRET,CF_ACCESS_CLIENT_ID,CF_ACCESS_CLIENT_SECRET \
 -- bash .github/actions/dispatch-web-redeploy/track.sh
```

An agent session can run this only if its Doppler login can read `soleur-infra-privileged/prd` (the author's could); the act is production-mutating and needs the owner's own go.
Proof: exit 0 with a terminal frame `reason=ok`, fresh per-host `origin-tls: listening` lines, no `feature:origin_tls` Sentry events, `--require-tls` probe exit 0 (the
`--canary` probe used on 2026-11-07 is retired).
web-2 (weight 0) is covered only by the https LB monitor with certificate validation and its own listening line; the edge canary reaches web-1 only.
