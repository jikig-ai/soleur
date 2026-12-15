---
title: "Runbook: re-mint the old-login Cloudflare read tokens on the Soleur account (#12931 Phase 5 token slice)"
category: infrastructure
tags: [cloudflare, doppler, tokens, rotation, migration]
date: 2026-11-27
triggers:
  - cloudflare-readonly.sh pagerules-ssl answers token-lacks-scope on the new zone
  - a cloudflare-readonly.sh GET read answers account-owned-unsupported (code 1011)
  - cloudflare-readonly.sh change-history answers token-lacks-scope on the new account
  - cloudflare-readonly.sh analytics-health answers api-error on the new zone
  - token-drift DEAD credential for CF_API_TOKEN_AUDIT, CF_API_TOKEN_ANALYTICS_READ or CF_API_TOKEN_PAGERULES_READ
  - rotate the Soleur-account read tokens before the ~2027-02-20 expiry (#13085)
---

# Runbook: re-mint the old-login Cloudflare read tokens on the Soleur account

Epic: #12931 (Ref only; this runbook never closes it). Plan: the file matching
`knowledge-base/project/plans/**/*2026-11-27-chore-cf-phase5-old-login-token-remint-plan.md`. Rulings: the
`decision-challenges.md` beside the bootstrap (section 1 resolves its directory; archive-kb moves both under
`archive/`, so match by glob, never by a fixed path). A single-letter CTO ruling (CTO A to T) is in the
`decision-challenges.md` of `knowledge-base/project/specs/**/*feat-one-shot-13137-cf-token-1011/`.

This is the token slice of `## Phase 5 — cleanup PR (after Phase 3 verification)` in
`cloudflare-account-migration.md` (the migration runbook). It replaced three read tokens of the old-account-owner
login on 2026-11-28 (section 11 has their successors) and rotates them. It also records where the other three old-login tokens live and when each one goes. The rest of
Phase 5 waits for the rest of Phase 3 (its step 5 share-revoke `200` and its step 6). Exception: the section 9 Origin CA
revoke waits for neither (CTO ruling 2026-11-29).

The bootstrap the migration runbook's Phase 5 deletes is the archived cf-account-migration bootstrap; this runbook's
`bootstrap.sh` is the standing rotation tool (CTO F18) and is never deleted by that cleanup (CTO D4).

This runbook uses the migration runbook's `## Conventions` unchanged: the owner markers, no SSH, no secret on screen,
the stdin pipe form and the one-newline strip `LC_ALL=C awk 'NR>1{printf "\n"} {printf "%s",$0}'`.
`Operator-authorizes:` marks a production act; it runs only on a typed go that names the exact command
(`hr-menu-option-ack-not-prod-write-auth`). `Agent:` marks a read-only step the agent runs unprompted.

Residuals (CTO ruling, fix round 4). A rollback, a revoke and its `P5-REVOKED` post, and a retire and its
`P5-RETIRED` post each run start to finish in one sitting; a session that ends inside one stops that key until a
CTO ruling (section 12 "Interrupted states"). A mint body interrupted before it returns (browser closed) can leave a
token with no `P5-MINTED`: a same-day re-mint refuses `name-exists`, a mint on another day does not see it. A
`.tok` left in an earlier session's scratchpad is outside the closing check. The author filter proves a record came
from an operator-login session, not that a person typed it. A rollback START edited after its read-back, in a
session that ends after step 1, routes the next session to `holder-copies`, which copies the bad token back; its
`verify` then fails again into section 12, and nothing is revoked.

## 1. Orient

Start here in a fresh session.

1. `Agent:` resolve the bootstrap from the repo root of a `main` checkout. archive-kb moves the spec directory, so
   match by glob. Exactly one match, else stop:

   ```bash
   B="$(git ls-files --full-name ':(top)*feat-one-shot-12931-phase5-token-remint/bootstrap.sh')"; if [[ $(printf '%s\n' "$B" | grep -c .) -eq 1 ]]; then B="$(git rev-parse --show-toplevel)/$B"; printf 'SOLEUR_P5_BOOTSTRAP path=%s\n' "$B"; else printf 'SOLEUR_P5_BOOTSTRAP verdict=stop matches=%s\n' "$(printf '%s\n' "$B" | grep -c .)"; false; fi
   ```

   On `verdict=stop`, stop. A shell variable does not survive between agent tool calls. Write the printed absolute
   path literally wherever a later line says `<B>`.
2. `Agent:` run `bash <B> --list`, then `bash <B> --stage inventory`. Read an inventory row only after the run
   printed `SOLEUR_BOOTSTRAP_STAGE_OK stage=inventory`; a run that ends without it decided nothing, and a key with no
   row is not `none`. Run each write stage per the `soleur:operator-bootstrap` protocol: the plan run (`bash <B>
   --stage <stage>`) prints `SOLEUR_BOOTSTRAP_PLAN stage=<s> operations=<n> digest=<D>`, the
   `SOLEUR_BOOTSTRAP_IMPACT` and `SOLEUR_BOOTSTRAP_ROLLBACK` lines, and the exact apply command on the line after
   `SOLEUR_BOOTSTRAP_APPLY_COMMAND`. Relay the impact and rollback lines verbatim, and issue that printed command
   verbatim at the hold; `<D>` is its `--plan-digest` value. A plan that says `operations=0` is already done.
   `PRECONDITION_FAILED need=<stage>` means run that stage first. Exception: after
   `SOLEUR_P5_STAGED_READ verdict=refuse` or `none`, follow section 12, not `need=`. An apply needs the permission mode
   `default`, `acceptEdits` or `plan`: `operator-stage-approval.sh` denies any other, and this repo's settings start a
   session in `auto`. The agent cannot change its own mode: ask the operator to switch it (or to start Claude Code with
   `--permission-mode default`) before the plan run. A denial that reads `permission mode '<mode>'` changed nothing: ask,
   then issue the same printed command again. In an accepted mode the hook also raises one harness prompt; it is not a
   second go. A headless session is deferred: the operator resumes it and answers there.
3. A rotation starts at section 11: its pin PR is merged before this table is read (CTO Q). `Agent:` map the
   inventory rows to the next step, per key. Read rows only from a run that printed
   `SOLEUR_BOOTSTRAP_STAGE_OK stage=inventory`. Re-run inventory once in the same sitting when a run printed
   `SOLEUR_BOOTSTRAP_STAGE_FAILED` (a `source=unknown`, `SOLEUR_P5_UNREADABLE`, `SOLEUR_P5_CENSUS_BLIND` or
   `SOLEUR_P5_FLOOR_MISSING` line ends a run that way), or when a `STAGE_OK` run printed
   `SOLEUR_P5_PREV key=<KEY> state=unreadable`; the same again: stop and post its marker lines on #12931 (section 12).
   Then take the **first** row whose conditions all hold; the last row catches every other state.

   Terms:
   - The pin: the key's pinned id on its `# P5-MANIFEST` line in `<B>`. Section 2 and the section 6 hold lines
     mirror it; a disagreement is a row 1 stop.
   - KEY rows: the `SOLEUR_P5_HOLDER ... key=<KEY>` rows. The table never reads the `key=<KEY>_PREV` row; `_PREV` is
     read only through `SOLEUR_P5_PREV`. TF: the prd_terraform KEY row. Manifest rows: the KEY rows of the configs
     on the key's manifest line.
   - Records: the section 7 lookup's `P5-MINTED`, `P5-REFUSED`, `P5-UNHELD`, `P5-ROLLBACK-START`, `P5-RETIRED` and `P5-REVOKED`
     comments, keeping only `key=<KEY> pin=<the pin>` (`P5-REVOKED`: `old_id=<the pin>`); one of these six without
     `pin=` (`P5-REVOKED`: `old_id=`) is not a record. `P5-SCOPE` and the other types keep their own format (section 7).
   - Open rollback: the newest `P5-ROLLBACK-START` with no `P5-RETIRED` whose `id8` is its `bad_id8`.
   - Unheld mint: the newest `P5-MINTED` with no `P5-RETIRED` carrying its `id8`.

   | # | Inventory shows (per key) | Next step |
   |---|---|---|
   | 1 | a manifest row `value=other` or `value=absent`; `SOLEUR_P5_PREV state=malformed`; a non-manifest KEY row `value=old` other than the two AUDIT rows of row 3; or the pin in `<B>` differs from section 2 | stop; see section 12 |
   | 2 | an open rollback | stop; section 12 "Interrupted states" |
   | 3 | `CF_API_TOKEN_AUDIT` row `SOLEUR_P5_HOLDER project=soleur config=dev_personal` or `config=dev_scheduled` `value=old` | the two AUDIT delete holds |
   | 4 | `source=PREV` and `SOLEUR_P5_STAGED next=present` (an interrupted swap) | `swap` again: it finishes the copy or only deletes `_NEXT`, unless a staged token is refused (section 12) |
   | 5 | `SOLEUR_P5_STAGED next=absent`, TF `value=old`, and an unheld mint | section 12 "Unheld mint" |
   | 6 | `source=KEY` and `SOLEUR_P5_PREV state=` anything but `absent`, unless it is `denied` and a `P5-REVOKED` comment for that key has `new_id=` the pin (an earlier rotation's revoked token, which `swap` overwrites, CTO D6; this one match reads the section 7 lookup without the pin filter) | stop; see section 12 |
   | 7 | `source=KEY` and `SOLEUR_P5_STAGED next=present` | `swap` |
   | 8 | `source=KEY` | Section 4 scope, then the section 5 mint |
   | 9 | `source=PREV`, TF `value=old`, and the newest `P5-ROLLBACK-START` has a `P5-RETIRED` with its `bad_id8` | Section 5 mint for that key, then `swap` |
   | 10 | `source=PREV` and TF `value=old` | stop; section 12 "Interrupted states" (a lost or edited START) |
   | 11 | `source=PREV` and a manifest row other than TF `value=old` | `holder-copies` |
   | 12 | `source=PREV` and `verify` printed `SOLEUR_P5_REVOKE_READY key=<KEY>` in this sitting | section 7 revoke |
   | 13 | `source=PREV` | `verify` |
   | 14 | `source=none` and `SOLEUR_P5_STAGED next=present` | stop: a staged token no manifest pin tracks; post it on #12931 |
   | 15 | `source=none`, `SOLEUR_P5_PREV state=denied`, and a `P5-REVOKED` record | that key's `_PREV` delete hold (section 7 step 6). The prd_terraform `<KEY>_PREV` row then reads `value=revoked` and `verify` prints `verdict=revoked`: both expected (CTO D6) |
   | 16 | `source=none`, `SOLEUR_P5_STAGED next=absent prev=absent`, and a `P5-REVOKED` record | done; run the section 7 closing check |
   | 17 | anything else, for example `source=none` with `state=denied` and no `P5-REVOKED` (a revoke this runbook ran whose record was never posted, or an outside revocation; inventory cannot tell them apart) | stop; section 12 "Interrupted states" |

   A row that names a step only routes to it: re-read that step's own precondition in the same sitting before
   acting on it.

4. Logins, in three sittings. A person signs in because each login needs its own password and second factor, which
   the agent never holds. Owning-login rule: a read, mint or delete of a user-owned token runs as the login that owns
   the key's current token. An account-owned token needs a login that can list and mint account tokens on the Soleur
   account.
   1. The owning login: the section 4 read of the old tokens' policies.
   2. The minting login: the section 4 permission-group read, the section 5 mints and the policy read-back.
   3. The owning login again: the section 7 revokes.

   The agent asks for the right login at each sitting. It never switches logins itself.

## 2. Facts

Six user tokens remained on the old-account-owner login when measured; the first three were revoked on 2026-11-28
(section 11). Since that measurement, `9e4ce00e` and `34acd675` were revoked on 2026-11-29 and their `_PREV` Doppler keys
were deleted; `bb4a334a` is the only row still live on that login. Sources: #12931 comment 7205049710 (a fresh
`/profile/api-tokens` load, 2026-11-26) and the plan's reads of 2026-11-27. Each holder was matched by verify id. No
value was printed. Ids here are non-secret 8-character prefixes.

| Id prefix | Dashboard name | Holder(s) (project/config) | Measured on the new zone or account | Disposition |
|---|---|---|---|---|
| `dd6d1427` | soleur-security-audit | `CF_API_TOKEN_AUDIT` in `soleur/dev`, `soleur/dev_personal`, `soleur/dev_scheduled`, `soleur/prd_terraform` | `change-history` -> `unverified - token-lacks-scope` | Re-mint. After it, held only in prd_terraform and dev; the dev_personal and dev_scheduled copies are deleted (CTO F20). |
| `5993721f` | soleur-analytics-read-p90 | `CF_API_TOKEN_ANALYTICS_READ` in `soleur/prd_terraform` | `analytics-health 1` -> `unverified - api-error` | Re-mint (owner mint). |
| `86aa993e` | soleur-pagerules-read | `CF_API_TOKEN_PAGERULES_READ` in `soleur/prd_terraform` | `pagerules-ssl` -> `unverified - token-lacks-scope` (reads as unknown, not as "no page rules") | Re-mint, then the post-swap fate read (`P5-PAGERULES-FATE`). |
| `9e4ce00e` | soleur-purge-shared-tokens | `CF_API_TOKEN_PURGE_PREV` in `soleur/prd_terraform` | Not read in this slice. The 0b `CF_API_TOKEN_PURGE` replaced it; v0.415.1 and later load the new value (inferred until a share revoke answers `200`). | Revoked 2026-11-29 after the share-revoke proof; `_PREV` key deleted. Historical procedure: section 8. |
| `34acd675` | soleur-origin-ca | `CF_API_TOKEN_ORIGIN_CA_PREV` in `soleur-infra-privileged/prd` (user token, `status=active expires=none`, read 2026-11-29) | `GET /zones/<new zone>` is refused (9109) and `GET /certificates/<id>` is refused (1101) for the old and the new certificate; the certificate list is not a scope instrument. | Revoked 2026-11-29 after the section 9 census and `OCA-REVOKED` record; `_PREV` key deleted. Superseded 2026-11-28 by the account-owned `433ca7e7` (expires 2027-02-20, #12931 comment 7254443759), not re-scoped (comment 7247665496). Historical procedure: section 9. |
| `bb4a334a` | soleur-workspaces-luks-header-r2 | `CF_API_TOKEN_R2` in `soleur-r2-account-tokens/prd` (a user token, `status=active expires=none`); the copy in `soleur-infra-privileged/prd` (digest-equal at R2-O3, 2026-12-08) was deleted at R2-O4 on 2026-12-10 (#13623) | Not applicable: R2 stays on the old account (ADR-329). | Keep. |

Holder search scope (read 2026-11-28): a names-only census of all nine Doppler projects the agent's identity then
listed. `CF_API_TOKEN*` names existed only in `soleur` (16 configs) and in `soleur-infra-privileged/prd`
(`CF_API_TOKEN_ORIGIN_CA`, `CF_API_TOKEN_R2`, and since 2026-11-28 `CF_API_TOKEN_ORIGIN_CA_PREV`). Changes since:
`CF_API_TOKEN_ORIGIN_CA_PREV` was deleted 2026-11-29; `CF_API_TOKEN_R2_SOLEUR` joined `soleur-infra-privileged/prd`
with #13416 (2026-12-04); and since R2-O3 (2026-12-08, #13623) the project `soleur-r2-account-tokens` holds both R2
names in `prd`.
A copy of a value under some other key name was not searched for (CTO F2').

Ids (from the migration runbook's `### Ids (not secrets)` table): new account `66d4f93f7397f196544e9fe84c3557c2`, new
zone `951ce525552201ec6c696b24251abed7`. The old zone and account are never a target.

## 3. Constraints

From the migration runbook's `## Phase 5 — cleanup PR (after Phase 3 verification)`, quoted:

> - Stage the old value as `<KEY>_PREV` before overwriting `<KEY>`, so the revoke recipe reads the old id.
> - Check by digest or verify id, never by key name, that no config's `<KEY>` still holds the old value.
> - Treat `CF_API_TOKEN_ANALYTICS_READ` as an owner mint (`origin-tls-strict-flip.md`).
> - Run `cloudflare-readonly.sh pagerules-ssl` on the new zone before deciding the fate of
>   `CF_API_TOKEN_PAGERULES_READ`. That read is pinned in `components.test.ts`. If the token is scoped to the
>   old zone, the read fails with a scope or zone-access error; that means "unknown", not "no page rules".

Also:

- Never print a token value. Ids print at most 8 characters. Digests are compared, never printed.
- No SSH, anywhere (`hr-no-ssh-fallback-in-runbooks`).
- The old zone stays read-only. Nothing here writes to it.
- No gh-pages cert reissue with `probeOnly:false` before migration runbook Phase 3 step 5.
- One token per key.
- Expiry equal to the 0a/0b expiry, read at the mint sitting (about 2027-02-20, CTO F18), so one sitting rotates all.

## 4. Scope table

| Key | Consumer | Endpoints read | Candidate permission groups |
|---|---|---|---|
| `CF_API_TOKEN_AUDIT` | `cloudflare-readonly.sh change-history`; the infra-security agent | Account: `GET /accounts/<acct>/logs/audit`, `/accounts/<acct>/audit_logs`, `/accounts/<acct>`, `/accounts/<acct>/alerting/v3/policies`. Zone: `settings`, `dns_records`, `ssl/certificate_packs`, `firewall/rules` | Account: Account Settings Read (the audit-log endpoints accept it), Notifications Read. Zone: Zone Settings Read, DNS Read, SSL and Certificates Read, Firewall Services Read |
| `CF_API_TOKEN_ANALYTICS_READ` | `cloudflare-readonly.sh analytics-*` | `POST /graphql` (`httpRequestsAdaptiveGroups` on the zone) | Zone: Analytics Read, plus Zone Read when the old token's policies carry it (`origin-tls-strict-flip.md` records the original grant as Analytics Read and Zone Read). Owner mint. |
| `CF_API_TOKEN_PAGERULES_READ` | `cloudflare-readonly.sh pagerules-ssl` | `GET /zones/<zone>/pagerules?status=active` | Zone: Page Rules Read |

Reconcile rule, at the mint sitting, before any mint:

1. `Agent:` in the signed-in dashboard session, run `p5-read.js` (section 5) with
   `{"what":"groups","scope":"account","acct":"66d4f93f7397f196544e9fe84c3557c2"}`, or `{"what":"groups","scope":"user"}`
   for a key its hold mints user-owned. It returns group names, scopes
   and 8-character id prefixes only. Never type a group name from memory. The mint body (`p5-mint.js`) resolves each
   name to its full id itself and refuses a name that matches no selectable group or more than one, so the prefixes
   are for the record only.
2. `Agent:` for each key whose old token is user-owned, signed in as the owning login (section 1 step 4), run
   `p5-read.js` with `{"what":"policies","scope":"user","pin":"<pin>"}`. It returns each policy's effect, group names
   and resource counts by kind, never an id or a value. Before a user-owned mint this read must return `success:true`
   in the login that will mint; `{matches:0}` there is the wrong login (CTO K). For an account-owned old token the
   newest `P5-SCOPE` with that key's line, of any rotation, is the source.
3. Re-scope to the new account and zone. Trim to the endpoints in this table.
4. Post the final groups on #12931 as one comment of exactly three lines, one per key (a re-post inside a
   rotation carries only the affected key's line), each in this form (the
   arrays are JSON, exact group names; `account_groups` is `[]` for the two zone-only keys):

   ```text
   P5-SCOPE CF_API_TOKEN_AUDIT zone_groups=["<name>",...] account_groups=["<name>",...]
   ```

   The mint hold copies both arrays into its argument object as written. Each mint go cites that comment.

A consumer endpoint that refuses account-owned tokens (HTTP 400, `errors[0].code` 1011; Page Rules, measured
2026-11-28) is a user-owned trigger. The section 6 hold of `CF_API_TOKEN_PAGERULES_READ` is user-owned for that reason;
for another key see "Account-owned limits" in section 5.

The `P5-SCOPE` set is an allowlist built from this table. It is never the old token's policies with groups trimmed
off. The old policies are read only to surface a consumer this table missed. Every group is a Read group.

## 5. Mint

Each mint is a hold in section 6. These are the rules every mint follows. Before any mint: a `P5-REFUSED` record
(any such record, not only the newest) for this key and pin whose `owner` equals the hold's owner: stop, unless the go
cites a later CTO ruling (CTO L to O). A `P5-UNHELD` for this key and pin, any owner: stop, unless the go cites a CTO
ruling later than the newest one and, if that ruling names an `id8`, its retire's `success:true` posted on #12931.

**Committed bodies (CTO D1, D7).** The dashboard steps run committed code, never code written at the hold. Beside
`<B>`: `p5-read.js` (the two section 4 reads), `p5-mint.js` (permission-group resolve, token POST, policy read-back,
sink hand-off), `p5-revoke.js` (the guarded delete, section 7, and the `retire` delete, section 12) and `p5-sink.py`
(the 127.0.0.1 receiver), pinned by `p5-browser.sha256` and by these values, which each hold quotes:

```text
p5-read.js sha256=fbcab106aec79f28883a04d2dbf00dd0d933ff832001b09aecd17b7ed2ded5ad
p5-mint.js sha256=41e4d678d15314e3742d2b4ddd20c29cd07d4f54e6c3c0660b200b8aeb0d4b40
p5-revoke.js sha256=4efecd91d34aa30f2fd626950a3074c098d7c6cf5b087a2019201c689889b8ce
p5-sink.py sha256=67d960eb4bbfe73165019f89fbdf0c4ca39b89dcca7333821954fa28d9cbe94a
```

Each JS file is one expression `(args) => async (page) => {...}` that takes a single JSON argument object. The
agent never edits it. Before it runs any of them, and before it starts the sink, it checks each file against the
committed blob and the hold's quoted value (`p5-browser.sha256` sits in the same directory, so it is not enough on its
own):

```bash
D="$(dirname <B>)"; ok=1; [ '<sha256>' = '<section 5 sha256>' ] || { echo "SOLEUR_P5_BODY verdict=stop file=<body> reason=not-section5"; ok=0; }; for f in p5-read.js p5-mint.js p5-revoke.js p5-sink.py; do h="$(git -C "$D" hash-object --no-filters -- "$f")" && r="$(git -C "$D" rev-parse "HEAD:./$f")" && [ -n "$h" ] && [ "$h" = "$r" ] || { echo "SOLEUR_P5_BODY verdict=stop file=$f reason=not-committed"; ok=0; }; done; [ "$ok" = 1 ] && printf '%s  %s\n' '<sha256>' '<body>' | (cd "$D" && sha256sum -c --quiet -) && echo "SOLEUR_P5_BODY verdict=ok file=<body>" || echo "SOLEUR_P5_BODY verdict=stop file=<body>"
```

`<body>` (`p5-<x>.js`, or `p5-sink.py` for the sink) and `<sha256>` are the pair the hold or the section 5 table
quotes, and `<section 5 sha256>` is that body's value in the section 5 block above. The command stops
(`reason=not-section5`) when the two differ, for example on a go copied from an archived plan, whose shas a later
re-pin supersedes; take a new go quoting the section 6 hold.
Only `verdict=ok` lets the step
go on. Then it builds the run file. The argument is passed as a JSON string that the body parses, so it can only ever
be data (CTO D9):

```bash
set -o pipefail; D="$(dirname <B>)"; A="$(jq -sce 'if length==1 and (.[0]|type)=="object" then .[0] else error("not one object") end' <<<'<ARGS-JSON>' | jq -Rs .)" && mkdir -p "<repo>/.playwright-mcp" && { printf '('; cat "$D/<body>"; printf ')(JSON.parse(%s))\n' "$A"; } > "<repo>/.playwright-mcp/p5-<x>.run.js"
```

Each shell call is separate, so each line sets `D` itself. It runs the run file with Playwright MCP `browser_run_code_unsafe` (`filename:` the run file). `<repo>` is the
checkout root; `.playwright-mcp/` is gitignored. The tool echoes the code it ran, so an argument object carries only
ids, names, dates and the sink URL, never a secret. Placeholders: `<YYYYMMDD>` is the mint date
(UTC); `<scratchpad>` is the absolute path of this session's scratchpad directory.

**Before the sitting.** `Agent:` use the repo `playwright` MCP server (`.mcp.json`), restarted by the operator (a full Claude Code
restart, not `/mcp` reconnect, in the permission mode section 1 step 2 asks for) from a checkout that carries this runbook's section 5 shas, so the redact proxy that
launched it refuses, at start, every setting that could proxy, record or MITM the `page.request` hand-off:
`--proxy-server`, `--proxy-bypass`, `--save-trace`, `--save-session`, `--save-video` (0.0.78 has only
`--save-session`; the proxy refuses the other names anyway), their `PLAYWRIGHT_MCP_*` env twins, `NODE_OPTIONS`,
`NODE_EXTRA_CA_CERTS`, `NODE_TLS_REJECT_UNAUTHORIZED`, an `.ini` config, and config `proxy`, `recordHar`,
`extraHTTPHeaders`, `ignoreHTTPSErrors` under `contextOptions` or `launchOptions` (CTO S1, R1). Then confirm it:
`claude mcp get playwright` (read the args; they must contain `--chromium-fallback` and must not contain
`--allow-proxy-and-node-env`, which turns the proxy and `NODE_*` refusals off and belongs to the plugin
`plugin:soleur:playwright` server only, CTO U1 and U3), `env | grep -iE '^(PLAYWRIGHT_MCP_|PLAYWRIGHT_BROWSERS_PATH|npm_(package_)?config_playwright_browsers_path|NODE_OPTIONS|NODE_EXTRA_CA_CERTS|NODE_TLS_REJECT_UNAUTHORIZED)='`
(expect only `PLAYWRIGHT_MCP_PING_TIMEOUT_MS`), `npm config get playwright_browsers_path` run from the repo root, which is npx's working directory, so the project
`.npmrc` is read too (expect `undefined`: the
proxy cannot see a value set in an `.npmrc`, because npx applies it after the proxy's check, so this read is the only
check for it, CTO U4) and the `--config` file it names. The restart also gives a fresh
browser, so no earlier `browser_run_code_unsafe` call left a trace running or `page.request` patched (CTO R2; the
mint and revoke bodies also stop a trace and refuse `tampered`). A `.mcp.json` change takes effect only after a full Claude Code
restart, never a `/mcp` reconnect (it reuses the cached command). On a host with no Google Chrome the repo server
runs Playwright's Chrome for Testing build with its sandbox on (`--chromium-fallback`, CTO U3); if the first browser
call reports a sandbox failure or "Executable doesn't exist", stop and install Google Chrome, never pass
`--no-sandbox` and never switch servers. The
repo server uses its own browser profile, not the plugin server's, so the operator signs in to the Cloudflare
dashboard again in that browser before the first body runs. Run every body through the repo server's
`mcp__playwright__browser_run_code_unsafe`, never `mcp__plugin_soleur_playwright__*`: the plugin server passes
`--allow-proxy-and-node-env`, so it starts under a proxy or `NODE_*` setting the repo server refuses (CTO U1). During
the sitting, call no `browser_run_code_unsafe` other than the composed run files, and no `browser_network_request`, `browser_network_requests`, `browser_console_messages`,
snapshot or screenshot.

**Owner and name.** The owner is the hold's `"owner"`: `account` (on the Soleur account) for AUDIT and ANALYTICS, `user`
for PAGERULES. Name `<key>-soleur-<YYYYMMDD>`, with `<key>` the lowercase key
name (for example `cf_api_token_audit-soleur-20261204`). `expires_on` equal to the 0a/0b expiry, read with:

```bash
set -o pipefail; doppler run -p soleur -c prd_terraform --no-fallback --only-secrets CF_API_TOKEN_PURGE -- bash -c '(LC_ALL=C; case "$CF_API_TOKEN_PURGE" in ""|*[!A-Za-z0-9._~+/=-]*) exit 1;; esac) || { echo "refused: bad shape" >&2; exit 1; }; printf "header = \"Authorization: Bearer %s\"\n" "$CF_API_TOKEN_PURGE" | curl --disable --noproxy "*" -sS --max-time 30 --config - https://api.cloudflare.com/client/v4/user/tokens/verify' | jq -er '"success=\(.success) expires_on=\(.result.expires_on // "none")"' || echo verdict=no-read
```

It prints only `success=` and `expires_on=` for the 0b `CF_API_TOKEN_PURGE` (a user token today, so the user
endpoint). `verdict=no-read`, or no `success=true` line: stop; the read decided nothing. `p5-mint.js` refuses an
`expires_on` less than 30 days away, so a sitting close to the 0a/0b expiry rotates 0a/0b first (section 11).

**Form.** Per key, in the mint sitting:

1. `Agent:` once the operator is ready to type the mint go, start the sink as a background task:
   `python3 -I "$(dirname <B>)/p5-sink.py" --out "<scratchpad>/<key>.tok"`, and read the `url=` from that task's
   output. The sink lives 15 minutes and takes one request; a sink that timed out or answered once needs a new sink,
   a new URL and a new go. It prints
   `SOLEUR_P5_SINK url=http://127.0.0.1:<port>/<nonce>#<answer>` (that whole value is the hold's `<sink>`), then
   exactly one result line: `result=written` (exit 0), `result=refused reason=<r>` (exit 1 or 2) or
   `result=timeout` (exit 3). It accepts one POST from 127.0.0.1 with no `Origin` header, writes the value to a new
   mode-0600 file, never prints it, and answers with exactly `<answer>`, a fresh 32-character value the mint body
   requires (the fragment is never sent), so a process that rebound the port cannot fake the reply (CTO R3).
2. The mint hold (section 6) runs `p5-mint.js` with the argument object the hold names. The body reads the permission
   groups, refuses an existing token of the same name, POSTs the token with the session `x-atok`, reads the stored
   policy back, and only then hands the value to the sink by a Node-side `page.request.post` (no redirect followed; the
   `browser_run_code_unsafe` context has no global `fetch`, measured 2026-11-28; the redact proxy refuses every
   recording or proxy setting at start, CTO N2 and S1). Any failure after the POST deletes every token of
   that name in the same body. It returns only the shapes in the browser returns table below: never the value, the
   atok or a full id.
3. `Agent:` on `success:true` with an `id8`, and the sink's `result=written`, post on #12931 one comment whose first
   line is `P5-MINTED key=<KEY> pin=<the pin> id8=<id8> name=<name> owner=<account|user>` (CTO D9), before the
   `_NEXT` write. The swap go and the revoke
   argument read the id and name from that record, not from memory.

**Account-owned limits.** Since Cloudflare's 2026-10-01 change, API Token Provisioning members can create account
tokens, and can grant only permissions they hold. The docs do not say whether zone groups are selectable on an
account token, or whether GraphQL accepts one. The permission-group read and the staged zone-tag query settle both.
Cloudflare's [compatibility matrix](https://developers.cloudflare.com/fundamentals/api/get-started/account-owned-tokens/)
lists Page Rules as not supported. The matrix is a pointer; the measured read (section 4) decides. On AUDIT,
ANALYTICS or an account-owned PAGERULES, a 1011 (`SOLEUR_P5_STAGED_READ verdict=refuse ... code=1011`, or `account-owned-unsupported` from the wrapper), a group the
account list lacks, or a GraphQL refusal (`SOLEUR_P5_STAGED_READ verdict=refuse` on ANALYTICS with `errors=` other than `0`, or `verify`
`reason=consumer-read` with `SOLEUR_P5_GRAPHQL ... errors=` non-zero) is an owner change: stop and spawn the CTO agent
for a ruling (CTO O). A 1011 on a user-owned token: stop, CTO ruling (CTO D). After a swap and before the revoke,
the section 12 bad-token rollback runs through step 4 first; after the revoke: stop, CTO ruling, no START.

A user-owned mint is the same `p5-mint.js` with `"owner":"user"` and `refuse_ids`, the tokens still live on the
old-account-owner login: it lists the signed-in login's own tokens first and refuses `old-owner-login` if any starts
with one (CTO C, amending D7). `refuse_ids` never holds a user-owned manifest pin: the minting login owns the current
token, and the mint would refuse it. Section 11 says how to re-derive the list.

**One mint per call.** Each mint runs in its own call, then that key's post, inventory, `_NEXT` write and staging
checks; the next mint starts only after they printed `digest=equal` and `status=active`. Never batch a mint with the
previous key's staging step. Any other result cancels the rest of a batched go. A batched go covers one login and
quotes every `<sink>`, so it must finish inside the first sink's 15 minutes; else take one go per mint (CTO G).

**Policy read-back** (CTO F9'), checked inside `p5-mint.js`. It passes only if all of these hold:

- every resource key is exactly `com.cloudflare.api.account.zone.951ce525552201ec6c696b24251abed7` (zone groups) or
  `com.cloudflare.api.account.66d4f93f7397f196544e9fe84c3557c2` (account groups, AUDIT only);
- every resource value is `"*"`, and no key contains `*`;
- every policy has `effect=allow`;
- the group set equals the `P5-SCOPE` set for that key, and the name, expiry and status read back as sent.

An account-scope resource that carries zone groups fails: it grants every zone in the account, including future ones.
On any failure the body deletes the new token and returns `refused:"readback"`; re-mint. Nothing reaches Doppler first.

**After the mint.** The `_NEXT` write is the hold's own command. Then, `Agent:`

1. Compare digests, printing only the verdict. Both reads must succeed and be non-empty:

   ```bash
   set -o pipefail; e="$(printf '' | sha256sum)"; a="$(doppler secrets get <KEY>_NEXT -p soleur -c prd_terraform --plain | LC_ALL=C awk 'NR>1{printf "\n"} {printf "%s",$0}' | sha256sum)" || a=fail; b="$(LC_ALL=C awk 'NR>1{printf "\n"} {printf "%s",$0}' < "<scratchpad>/<key>.tok" | sha256sum)" || b=fail; if [[ "$a" == fail || "$b" == fail || "$a" == "$e" || "$b" == "$e" ]]; then echo digest=unreadable; elif [[ "$a" == "$b" ]]; then echo digest=equal; else echo digest=differ; fi; unset a b e
   ```

   Expected: `digest=equal`. `unreadable` or `differ`: stop. Never print the `sha256sum` output.
2. Verify the token at its owner's endpoint. The line below is the account form; for a user-owned token (PAGERULES)
   replace `accounts/66d4f93f7397f196544e9fe84c3557c2/tokens/verify` with `user/tokens/verify`. The value is
   shape-checked before it reaches a header:

   ```bash
   set -o pipefail; doppler run -p soleur -c prd_terraform --no-fallback --only-secrets <KEY>_NEXT -- bash -c 'v="$<KEY>_NEXT"; (LC_ALL=C; case "$v" in ""|*[!A-Za-z0-9._~+/=-]*) exit 1;; esac) || { echo "refused: bad shape" >&2; exit 1; }; printf "header = \"Authorization: Bearer %s\"\n" "$v" | curl --disable --noproxy "*" -sS --max-time 30 --config - https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/tokens/verify' | jq -er '"success=\(.success) status=\(.result.status // "none")"' || echo verdict=no-read
   ```

   Expected: `success=true status=active`. `verdict=no-read` or no `success=` line: stop. An account-owned token is unknown to `/user/tokens/verify`; never read that
   alone as dead.
3. Delete the `.tok` file on EVERY path, the stop paths included (a refused digest, a failed verify, a refused
   read-back): `shred -u "<scratchpad>/<key>.tok" 2>/dev/null || rm -P "<scratchpad>/<key>.tok" 2>/dev/null || rm -f "<scratchpad>/<key>.tok"`
   (stock macOS has no `shred`).
4. Closing check of the sitting. List every directory that could hold a `.tok` (the scratchpad, the main checkout,
   and the worktree when there is one); `find` fails on a path that does not exist, so a wrong path cannot pass:

   ```bash
   set -o pipefail; n="$(find "<scratchpad>" "<repo>" -name '*.tok' -not -path '*/.git/*' | wc -l)" && echo "tok_files=${n// /}" || echo tok_check=unreadable
   ```

   Expected: `tok_files=0`. Anything else: delete the listed files with the step 3 command and re-run.

There is no paste fallback (CTO D7). A failed hand-off has already deleted the token: start a new sink and re-mint.

**Browser returns.** Every result the bodies can give, what it means and what to do. A row that says a token may
exist means a live token nothing holds. Right after such a return, or a mint call that ends with no return, post
`P5-UNHELD key=<KEY> pin=<the pin> owner=<account|user> name=<name>` on #12931, then stop: CTO ruling (it names the
`id8` to retire, or says none exists). On `name-exists`, skip the post only when `matches` is 1 and a `P5-MINTED` of any
pin carries that name with no `P5-RETIRED` for its `id8`. Any
retire (`p5-revoke.js` `mode:"retire"`, section 12) waits for that ruling and its own hold.

<!-- p5-browser-returns:start -->
`p5-mint.js`, before the POST (no token exists from this run):

| Return | Meaning | Next |
|---|---|---|
| `{atok:false}` | the session is signed out, or the dashboard set no atok within the body's 15 s wait | sign in (or reload the dashboard tab), then a new sink and a new go |
| `{refused:"args:<field>"}` | an argument is wrong; no request was sent | fix the argument object, new go |
| `{refused:"origin"}` | the page is not on dash.cloudflare.com | open the dashboard, new go |
| `{refused:"tampered"}` | an earlier `browser_run_code_unsafe` call left `page.request` patched or replaced; nothing was sent | restart Claude Code (a fresh Playwright MCP server and browser), then a new sink and a new go |
| `{refused:"groups",matches:<n>}` | only n of the asked names resolved to exactly one selectable group | re-read the groups (section 4) at the mint's owner scope; a group that list still lacks: stop, CTO ruling (CTO O) |
| `{refused:"listing"}` | the token list did not end within 20 pages, or (user) it is empty or has a row without an id | reload the dashboard as the owning login, then a new sink and a new go; again: stop, post it on #12931 |
| `{refused:"old-owner-login",matches:<n>}` | a user mint run under the old-account-owner login | sign in as the owning login (section 1 step 4) |
| `{refused:"name-exists",matches:<n>}` | a token with this exact name exists | stop, CTO ruling (it names the `id8`); then the section 12 "Unheld mint" retire |
| `{status,contentType,success:false}` (no `id8`, no `refused`) | the groups read or the list failed | re-run with a new sink |
| `{error:<name>}` | a throw before the POST | re-run with a new sink |

`p5-mint.js`, after the POST:

| Return | Meaning | Next |
|---|---|---|
| `{status,contentType,success:true,id8}` | minted, read-back passed, the sink answered its printed `<answer>` | post `P5-MINTED`, then the `_NEXT` write |
| `{refused:"mint",status:403,contentType:"text/html",success:true,matches:0}` | the dashboard edge refused the write. Up to sha `6a8a8999` the body sent the token POST in-page, and the edge refused that in-page write (measured 2026-11-28, twice); this body sends it Node-side, as the cleanup DELETE always was, so an HTML 403 here means the edge refused that too. The cleanup proved nothing stored | stop the mint: post `status`, `contentType` and the cleanup verdict on #12931; no re-mint in this sitting |
| `{refused:"mint",status:403,contentType:"application/json",...}` | the API refused the signed-in login (role or permission) | stop the mint; sign in as a login that can create this owner's tokens, under a fresh go |
| `{refused:"mint"\|"mint-shape"\|"readback"\|"sink",...,success:true,matches:0}` (any other `status`) | the POST failed, gave no id or value, the stored policy differs, or the hand-off failed; the cleanup deleted every token of that name and id | new sink, re-mint |
| `{refused:"sink",...,success:true}` while the sink printed `result=written` | the sink wrote the file but its answer did not reach the body as the printed `<answer>` (a mismatch or a read error); the cleanup deleted the token, so the `.tok` holds a dead value | never stage it: shred the `.tok` (`shred -u`), then a new sink and a new go |
| the same with `success:false` | the cleanup could not prove the token gone: a token MAY exist that nothing holds | stop the mint: CTO ruling (it names the `id8`); no re-mint before its retire (section 12) |
| `{error:<name>,...,success:true}` / `success:false` | a throw after the POST, cleanup as above | as the two rows above |

`p5-revoke.js`:

| Return | Meaning | Next |
|---|---|---|
| `{atok:false}`, `{refused:"args:<field>"}`, `{refused:"origin"}` | nothing was sent | fix and take a new go |
| `{refused:"tampered"}` | an earlier call left `page.request` patched or replaced; nothing was sent | restart Claude Code; then a revoke: `verify` again for a new `REVOKE_READY`, then a new go; a retire in a rollback: "Interrupted states"; any other retire: re-check its precondition, then a new go |
| `{refused:"pin"\|"same-id"}` | the ids in the argument object disagree; no request was sent | re-copy them: a revoke from the `REVOKE_READY` line and the `P5-MINTED` record, a retire from its record and the key's `# P5-MANIFEST` line |
| `{refused:"old-pin"}` | nothing deleted: the retire names the old token, or this list lacks it as one active, same-key, no-later token | re-copy; if it is correct, stop, CTO ruling |
| `{refused:"listing"}` | the list did not end within 20 pages; nothing was deleted | re-run |
| `{matches:<n>}` | not exactly one token carries the pin under this login | `0`: wrong login or already gone (a revoke: read `SOLEUR_P5_PREV`; a retire: section 12 decides); more: stop |
| `{refused:"new-token"}` | the replacement is not listed as exactly one `active` token with that name in this list: wrong login, an owner change, or a list without `status` | stop; post it on #12931; CTO ruling unless it was the wrong login |
| `{refused:"name"\|"old-name"\|"retire-name"}` | the target has the new token's name; or it is not the same key's older `<key>-soleur-<YYYYMMDD>` token; or the retire name differs | stop; post it on #12931 |
| `{status,contentType,success:true}` | deleted | a revoke: the section 7 read-back; a retire: post `P5-RETIRED` where its hold says so |
| `{status,contentType,success:false}` or `{error:<name>}` | from the list or the delete, the shape is the same: the token may still exist | a revoke: the section 7 read-back decides; never re-run it blind. A retire: stop, "Interrupted states"; section 7 step 3 does not apply |

`p5-read.js` only reads: `{success:true,groups:[...]}` or `{success:true,policies:[...]}` is the answer; any
`refused`, `matches` or `success:false` decided nothing; re-run after fixing the argument or the login.
<!-- p5-browser-returns:end -->

## 6. Stages and holds

The bootstrap's stages are `inventory` (read), `swap` (write), `holder-copies` (write) and `verify` (read). `swap`
copies `<KEY>` to `<KEY>_PREV`, reads it back by digest, then copies `<KEY>_NEXT` to `<KEY>`, reads it back, and only
then deletes `<KEY>_NEXT`. `holder-copies` writes prd_terraform `<KEY>` to each manifest holder that still holds the
old value. `verify` prints `SOLEUR_P5_VERIFY key=<KEY> verdict=ok|fail reason=<r>` and, on `ok`,
`SOLEUR_P5_REVOKE_READY key=<KEY> old_id=<pinned> new_id=<8> owner=<account|user>`. No stage calls the dashboard,
deletes a token, or writes `soleur-infra-privileged`. The bootstrap runs only committed helper bytes (a working-tree
edit to a tool it runs is `SOLEUR_P5_UNTRUSTED_FILE`), and refuses a redirecting environment (any `GIT_*` variable other than the editor, pager, prompt and ceiling ones,
`BASH_ENV` or `ENV`, `DOPPLER_API_HOST`, or any exported function: `SOLEUR_P5_ENV_REFUSED`, exit 64).

### Markers

Names, 8-character ids, classes and exit codes only; never a value or a digest.

| Marker | Stage | Meaning |
|---|---|---|
| `SOLEUR_P5_REFERENCE key= source=KEY\|PREV\|none\|unknown` | inventory, verify | where the pinned old id was found; `unknown` = no verdict, re-run |
| `SOLEUR_P5_STAGED key= next= prev=` | inventory | whether `<KEY>_NEXT` and `<KEY>_PREV` exist (`present`/`absent`) |
| `SOLEUR_P5_PREV key= state=pinned\|denied\|other\|malformed\|unreadable\|unreachable\|absent [id=] [owner=]` | inventory, verify | the identity of prd_terraform `<KEY>_PREV` at both endpoints; `denied` = both refused it (revoked); `unreachable`/`unreadable`: re-run (CTO D6) |
| `SOLEUR_P5_HOLDER project= config= key= value=old\|new\|revoked\|other\|absent` | inventory, verify | one row per listed config for the key's name, plus prd_terraform `<KEY>_PREV`; `absent` = that config lacks the name; `revoked` = the `_PREV` row after the revoke |
| `SOLEUR_P5_CENSUS key= configs_read= old_hits=` | inventory, verify | census totals |
| `SOLEUR_P5_CENSUS_BLIND key= source=` | inventory | the reference could not be read, so the census decided nothing |
| `SOLEUR_P5_FLOOR_MISSING name=` / `SOLEUR_P5_CENSUS_FLOOR verdict=fail reason=floor-missing` | inventory, verify | the listing lacks a project or config of the committed floor (CTO D2) |
| `SOLEUR_P5_UNREADABLE project= config= [name=]` | inventory, verify | a listed config or name could not be read; never `absent` |
| `SOLEUR_P5_KEY key= id= status= owner=` | verify | the current `<KEY>` token's identity |
| `SOLEUR_P5_CONSUMER key= sub= gating= rc= line=` / `SOLEUR_P5_GRAPHQL key= zone_tag= errors=` | verify | the consumer read and the ANALYTICS zone-tag gate |
| `SOLEUR_P5_HOLDER_NOT_NEW key= holder= value=` | verify | a manifest holder does not hold the new value |
| `SOLEUR_P5_OLD_HOLDER key= holder=` | verify | a config other than prd_terraform `_PREV` still holds the old value |
| `SOLEUR_P5_VERIFY key= verdict=ok\|fail\|revoked reason=` | verify | per-key verdict (`revoked`: the old token is gone, the `_PREV` delete is next); a final `SOLEUR_P5_VERIFY verdict=` line covers all keys |
| `SOLEUR_P5_REVOKE_READY key= old_id= new_id= owner= old_owner=` | verify | the only line that admits a revoke of these three keys, in the same sitting; the revoke's `scope` is `old_owner` |
| `SOLEUR_P5_STAGED_READ key= new_id= verdict=pass\|refuse\|none http= code= [errors=]` | swap | the consumer endpoint read with the staged `<KEY>_NEXT`, before any write. Only `pass` goes on; `none` is a 408, 429, 5xx, transport or unreadable answer, or a 4xx that is not a JSON object: re-run after 10 minutes, and post a repeated one on #12931 and stop; `refuse` (`code=1011`: the endpoint refuses account-owned tokens): section 12 "Refused staged token". `verdict=refuse http=000`: no answer was read (no request is sent for a malformed value or an undefined key): stop, no `P5-REFUSED` |
| `SOLEUR_P5_SWAPPED key= staging=deleted verified=digest` | swap | the key holds the new token and `_NEXT` is gone |
| `SOLEUR_P5_PREV_NOT_PINNED`, `SOLEUR_P5_PREV_LIVE`, `SOLEUR_P5_KEY_UNEXPECTED`, `SOLEUR_P5_NEXT_NOT_DISTINCT`, `SOLEUR_P5_SWAP_MISMATCH`, `SOLEUR_P5_DELETE_NOT_CONFIRMED` | swap | refusals: `_PREV` not the old token; `_PREV` holds a live non-pinned token; `<KEY>` neither old nor staged; `_NEXT` equals another `CF_API_TOKEN*` key; a copy did not read back; a delete did not take |
| `SOLEUR_P5_COPIED` / `SOLEUR_P5_COPY_MISMATCH` / `SOLEUR_P5_HOLDER_COPY` / `SOLEUR_P5_HOLDER_REFUSED` | swap, holder-copies | a digest-verified copy, a failed one, a planned holder copy, a holder not written |
| `SOLEUR_P5_TOKEN_MALFORMED` / `SOLEUR_P5_TOKEN_UNREACHABLE` | any | a value that is not a token shape; a verify read with no verdict (429, 5xx, transport): re-run, never re-mint |
| `SOLEUR_P5_MANIFEST_INVALID line= reason=` / `SOLEUR_P5_MANIFEST_EMPTY` | any | the manifest block does not parse; fix it in a reviewed PR |
| `SOLEUR_P5_BODY verdict=ok\|stop file=` | section 5 check | a browser body or the sink is (or is not) the committed, pinned file |

`verify` `reason=` values, in the order it checks them: `unreachable` (re-run), `key-malformed`, `key-unreadable`,
`key-not-verified`, `key-not-active`, `key-is-old` (run `swap`), `next-staged` (run `swap`), `no-reference`,
`prev-not-active`, `target-ids-not-new`, `consumer-read`, `census-floor`, `census-unreadable`, `old-holder` (run
`holder-copies`, or decide that holder), `census-blind`, `holder-not-new` (run `holder-copies`). Every reason other
than `unreachable` and the four that name a stage to run is a stop: see section 12.

Each line below runs only after the operator's typed go naming that exact command in the session
(`hr-menu-option-ack-not-prod-write-auth`). One typed go may quote all three mint commands together, each named in
full, and they run by the section 5 "One mint per call" rules; every other line takes its own go. An apply needs the
permission mode of section 1 step 2. Bootstrap applies run from a `main` checkout after merge. `<B>` is the path
section 1 printed. A bootstrap apply is the command its plan run printed after `SOLEUR_BOOTSTRAP_APPLY_COMMAND` in
this sitting, issued verbatim, with the `SOLEUR_BOOTSTRAP_IMPACT` and `SOLEUR_BOOTSTRAP_ROLLBACK` lines relayed first.

Placeholders, each filled before the go and quoted in it:

- `<zone groups>` and `<account groups>`: the two JSON arrays on that key's `P5-SCOPE` line, copied as written.
- `<expiry>`: the `expires_on` read in section 5. `<sink>`: the `url=` the sink printed for that key.
- `<new_id>`, `<new_name>`: the `id8=` and `name=` on that key's `P5-MINTED` record (section 7 lookup).
- Where a `scope` fills to `account`, the object also gets `"account_id":"66d4f93f7397f196544e9fe84c3557c2"` (CTO Q).
- `<old_id>`, `<old_owner>`, `<owner>`: from that key's same-sitting `SOLEUR_P5_REVOKE_READY` line (`owner=` is the
  new token's owner, `old_owner=` the old token's).
- A revoke hold's `pin` is the key's pinned id in the bootstrap's `# P5-MANIFEST` block (today `86aa993e`,
  `dd6d1427`, `5993721f`).

Each `_NEXT` write runs only after that key's mint returned `success:true` with an `id8` and its sink printed
`result=written` (never on a `refused:"sink"`, even when the sink wrote the file), after its `P5-MINTED` record is posted (section 5 step 3), and after a same-sitting inventory printed `SOLEUR_P5_STAGED key=<KEY> next=absent` (so it never
overwrites the only copy of an earlier minted token); the `[ -s ... ]` test refuses a missing or empty `.tok`. Each mint go cites the #12931 `P5-SCOPE`
comment. The swap go quotes, per key, the `new_id=` and `owner=` on the plan's `copy-staged-token` operation line,
which must equal that key's `P5-MINTED` `id8=` and `owner=` (CTO D5, D9); a key whose plan has no
`copy-staged-token` line (an interrupted swap that only deletes `_NEXT`) has nothing to quote. In order:

- Hold: Operator-authorizes: user-owned mint of `CF_API_TOKEN_PAGERULES_READ`, signed in as the owning login: `p5-mint.js` (sha256=41e4d678d15314e3742d2b4ddd20c29cd07d4f54e6c3c0660b200b8aeb0d4b40) with `{"owner":"user","account_id":"66d4f93f7397f196544e9fe84c3557c2","zone_id":"951ce525552201ec6c696b24251abed7","name":"cf_api_token_pagerules_read-soleur-<YYYYMMDD>","zone_groups":<zone groups>,"account_groups":[],"expires_on":"<expiry>","refuse_ids":["bb4a334a"],"sink_url":"<sink>"}`, then `[ -s "<scratchpad>/cf_api_token_pagerules_read.tok" ] && LC_ALL=C awk 'NR>1{printf "\n"} {printf "%s",$0}' < "<scratchpad>/cf_api_token_pagerules_read.tok" | doppler secrets set CF_API_TOKEN_PAGERULES_READ_NEXT -p soleur -c prd_terraform --silent > /dev/null`
- Hold: Operator-authorizes: account-owned mint of `CF_API_TOKEN_AUDIT`: `p5-mint.js` (same sha256) with `{"owner":"account","account_id":"66d4f93f7397f196544e9fe84c3557c2","zone_id":"951ce525552201ec6c696b24251abed7","name":"cf_api_token_audit-soleur-<YYYYMMDD>","zone_groups":<zone groups>,"account_groups":<account groups>,"expires_on":"<expiry>","sink_url":"<sink>"}`, then `[ -s "<scratchpad>/cf_api_token_audit.tok" ] && LC_ALL=C awk 'NR>1{printf "\n"} {printf "%s",$0}' < "<scratchpad>/cf_api_token_audit.tok" | doppler secrets set CF_API_TOKEN_AUDIT_NEXT -p soleur -c prd_terraform --silent > /dev/null`
- Hold: Operator-authorizes: owner mint of `CF_API_TOKEN_ANALYTICS_READ` (account-owned): `p5-mint.js` (same sha256) with `{"owner":"account","account_id":"66d4f93f7397f196544e9fe84c3557c2","zone_id":"951ce525552201ec6c696b24251abed7","name":"cf_api_token_analytics_read-soleur-<YYYYMMDD>","zone_groups":<zone groups>,"account_groups":[],"expires_on":"<expiry>","sink_url":"<sink>"}`, then `[ -s "<scratchpad>/cf_api_token_analytics_read.tok" ] && LC_ALL=C awk 'NR>1{printf "\n"} {printf "%s",$0}' < "<scratchpad>/cf_api_token_analytics_read.tok" | doppler secrets set CF_API_TOKEN_ANALYTICS_READ_NEXT -p soleur -c prd_terraform --silent > /dev/null`
- Hold: Operator-authorizes: `doppler secrets delete CF_API_TOKEN_AUDIT -p soleur -c dev_personal --yes > /dev/null` (CTO F20), only after a `bash <B> --stage inventory` run in this sitting printed `SOLEUR_P5_HOLDER project=soleur config=dev_personal key=CF_API_TOKEN_AUDIT value=old`. Rollback (that row proved the deleted value is the old token), with `<src>` = `CF_API_TOKEN_AUDIT_PREV` when that inventory printed `SOLEUR_P5_REFERENCE key=CF_API_TOKEN_AUDIT source=PREV`, else `CF_API_TOKEN_AUDIT`: `set -o pipefail; doppler secrets get <src> -p soleur -c prd_terraform --plain | LC_ALL=C awk 'NR>1{printf "\n"} {printf "%s",$0}' | doppler secrets set CF_API_TOKEN_AUDIT -p soleur -c dev_personal --silent > /dev/null`, then a same-sitting inventory that must print that config's row `value=old`
- Hold: Operator-authorizes: `doppler secrets delete CF_API_TOKEN_AUDIT -p soleur -c dev_scheduled --yes > /dev/null`, only after a same-sitting row `SOLEUR_P5_HOLDER project=soleur config=dev_scheduled key=CF_API_TOKEN_AUDIT value=old`; rollback as above with `-c dev_scheduled`
- Hold: Operator-authorizes: `bash <B> --stage swap --apply --plan-digest <D>` (the printed apply command)
- Hold: Operator-authorizes: `bash <B> --stage holder-copies --apply --plan-digest <D>` (the printed apply command)
- Hold: Operator-authorizes: revoke `CF_API_TOKEN_PAGERULES_READ` old id `86aa993e`: `p5-revoke.js` (sha256=4efecd91d34aa30f2fd626950a3074c098d7c6cf5b087a2019201c689889b8ce) with `{"pin":"86aa993e","old_id":"<old_id>","new_id":"<new_id>","new_name":"<new_name>","scope":"<old_owner>"}`, signed in as the login that owns the old token, only after `bash <B> --stage verify` printed `SOLEUR_P5_REVOKE_READY key=CF_API_TOKEN_PAGERULES_READ old_id=86aa993e` in the same sitting
- Hold: Operator-authorizes: revoke `CF_API_TOKEN_AUDIT` old id `dd6d1427`: `p5-revoke.js` (same sha256) with `{"pin":"dd6d1427","old_id":"<old_id>","new_id":"<new_id>","new_name":"<new_name>","scope":"<old_owner>"}`, signed in as the login that owns the old token, only after a same-sitting `SOLEUR_P5_REVOKE_READY key=CF_API_TOKEN_AUDIT old_id=dd6d1427`
- Hold: Operator-authorizes: revoke `CF_API_TOKEN_ANALYTICS_READ` old id `5993721f`: `p5-revoke.js` (same sha256) with `{"pin":"5993721f","old_id":"<old_id>","new_id":"<new_id>","new_name":"<new_name>","scope":"<old_owner>"}`, signed in as the login that owns the old token, only after a same-sitting `SOLEUR_P5_REVOKE_READY key=CF_API_TOKEN_ANALYTICS_READ old_id=5993721f`
- Hold: Operator-authorizes: `doppler secrets delete CF_API_TOKEN_PAGERULES_READ_PREV -p soleur -c prd_terraform --yes > /dev/null`, only after a same-sitting inventory printed `SOLEUR_P5_PREV key=CF_API_TOKEN_PAGERULES_READ state=denied` and that key's `P5-REVOKED` record is posted (section 7)
- Hold: Operator-authorizes: `doppler secrets delete CF_API_TOKEN_AUDIT_PREV -p soleur -c prd_terraform --yes > /dev/null` (same condition, for that key)
- Hold: Operator-authorizes: `doppler secrets delete CF_API_TOKEN_ANALYTICS_READ_PREV -p soleur -c prd_terraform --yes > /dev/null` (same condition, for that key)
- Hold: Operator-authorizes: revoke `CF_API_TOKEN_PURGE_PREV` (`9e4ce00e`) with the migration runbook revoke recipe on prd_terraform `CF_API_TOKEN_PURGE_PREV`, at its Phase 3 step 5 only (after a share revoke through v0.415.4 or later answered `200` and that is posted on #12931), then `doppler secrets delete CF_API_TOKEN_PURGE_PREV -p soleur -c prd_terraform --yes > /dev/null` on a `success=false` read-back
- Hold: Operator-authorizes: revoke `CF_API_TOKEN_ORIGIN_CA_PREV` (`34acd675`) with the migration runbook revoke recipe step 3 and the section 9 pins, signed in as the old-account-owner login, only after a same-sitting section 9 census printed `SOLEUR_OCA_CENSUS verdict=ok` with `prev=34acd675:active`; then `doppler secrets delete CF_API_TOKEN_ORIGIN_CA_PREV -p soleur-infra-privileged -c prd --yes > /dev/null`, only after the operator's unedited `OCA-REVOKED id8=34acd675 status=200 success=true` line on #12931 and a same-sitting re-run census that printed `verdict=ok prev=denied`

Not holds (`Agent:`, read-only or GitHub record): every `inventory` and `verify` run, the plan run of each write
stage, the policy and permission-group reads in the signed-in session, the drift checks, and the #12931 and #12983
comments.

After `swap`, `verify` gates ANALYTICS on a minimal GraphQL query that must return the new zone tag with no `errors`
(`zone_tag=match errors=0`). It prints `analytics-health 1` as a non-gating line. The new zone is on the Free plan, so
an `api-error (graphql: ...)` there after a passing zone-tag query is a plan limit: record it on #12931; it does not
block the ANALYTICS revoke.

## 7. Revoke

This replaces the migration runbook's `## Revoke recipe` for these three keys. Its step 1 inventory is this
bootstrap's `verify` (CTO F13), its step 3 delete is `p5-revoke.js` (CTO D1), and its id read and read-back are the
bootstrap's own `SOLEUR_P5_PREV` line, which asks both the account and the user endpoint (CTO D6). The recipe's
user-endpoint read is not used here: it answers `success=false` for an account-owned token that is still live.

1. `Agent:` run `bash <B> --stage verify` in the revoke sitting. Go on only for a key with a line
   `SOLEUR_P5_REVOKE_READY key=<KEY> old_id=<8> new_id=<8> owner=<account|user> old_owner=<account|user>` printed in
   this sitting, with nothing written to that key since. Match the line by its leading
   `SOLEUR_P5_REVOKE_READY key=<KEY>` plus one space, and read the fields from it. `new_id` must equal that key's
   `P5-MINTED` `id8`; else stop.
2. The revoke hold. Copy `old_id` only from this sitting's `SOLEUR_P5_REVOKE_READY` line, never from an earlier
   record; the go quotes that line. Sign in as the login that owns the old token and reload `/profile/api-tokens` first (a page not
   reloaded since sign-in showed 0 tokens on 2026-11-26). Run `p5-revoke.js` with the hold's argument object. Before
   any request it checks the argument shapes and that `pin` equals `old_id` and differs from `new_id`. It lists every
   page of the scope's tokens and needs exactly one id starting with `old_id`, the replacement listed once as `active`
   with `new_name`, and a target named as the same key's token with an earlier date (CTO B, H, S). Its returns are in the section 5
   browser returns table.
3. Read-back: `Agent:` run `bash <B> --stage inventory`. Only `SOLEUR_P5_PREV key=<KEY> state=denied` confirms the
   revoke. `unreachable` or `unreadable`: re-run. `pinned`: the delete did not take; stop, post it on #12931.
4. `Agent:` straight away, post on #12931 one comment per key whose first line is
   `P5-REVOKED key=<KEY> old_id=<old_id> new_id=<new_id> new_name=<new_name> owner=<owner>`, then the revoke result and
   the `state=denied` line. This record is what routes the `_PREV` delete in a later session (section 1), and the next
   rotation reads `new_id` and `owner` from it. No later step for that key runs until this record is posted.
5. Between a key's revoke and its `_PREV` delete, `inventory` shows `source=none`, `SOLEUR_P5_PREV state=denied`,
   the prd_terraform `<KEY>_PREV` row `value=revoked`, and `verify` prints `verdict=revoked`: all expected, routed by
   the section 1 table.
6. The `_PREV` delete holds run once per key, after all three revokes (CTO F14). After each delete, `Agent:` re-run
   `bash <B> --stage inventory`. Expected: `source=none`, `SOLEUR_P5_STAGED key=<KEY> next=absent prev=absent`.

Closing check, `Agent:`

- Run the full drift check, with the personal Doppler token set for that one process only (CTO D3: this is the only
  drift run). Turn off tracing first (`set +x`), so the token cannot be echoed:
  `set +x; env -u DOPPLER_CONFIG -u DOPPLER_ENVIRONMENT DOPPLER_PROJECT=soleur DOPPLER_TOKEN="$(doppler configure get token --plain)" bash scripts/check-cloudflare-token-drift.sh`.
  Run it from the directory where `doppler login` was done (`configure get` resolves by directory scope; an empty
  token fails closed). Expected: no DEAD `CF_API_TOKEN*` value. A DEAD row names a copy to delete, never a rotation.
- The `CF_API_TOKEN_PAGERULES_READ` fate read, on the new token:
  `doppler run -p soleur -c prd_terraform -- plugins/soleur/scripts/cloudflare-readonly.sh pagerules-ssl`. Post its
  first line and rule counts on #12931, marker line `P5-PAGERULES-FATE`. Then:

  | Result | Fate |
  |---|---|
  | `cloudflare-readonly: pagerules-ssl ok` with one or more active page rules | keep the key: a consumer still reads them |
  | `ok` with zero active page rules | keep it for now; deleting the key and its consumer is a reviewed PR, not a step here |
  | `unverified - account-owned-unsupported` | stop: post it on #12931; CTO ruling (section 5 "Account-owned limits"); no START |
  | any other `unverified - ...` | stop: the new token cannot read page rules; post it on #12931 and re-check the `P5-SCOPE` group |

Finding the records from a fresh session (only unedited comments by the operator's own login, newest first; CTO D9):

```bash
set -o pipefail; me="$(gh api user --jq .login)" && gh api --paginate repos/jikig-ai/soleur/issues/12931/comments --jq ".[] | select(.user.login == \"$me\" and .created_at == .updated_at) | select(.body | test(\"^P5-(SCOPE|MINTED|REFUSED|UNHELD|REVOKED|ROLLBACK-START|RETIRED|PAGERULES-FATE|TOKEN-FACTS|BOOTSTRAP-POINTER)\"; \"m\")) | [.created_at, .html_url, (.body | split(\"\n\")[0])] | @tsv" | sort -r
```

Take the newest record per record type, key and pin. `P5-REFUSED` and `P5-UNHELD`: every record counts, not only
the newest.
`P5-SCOPE`: compare only that key's line, only in `P5-SCOPE` comments that carry it and are newer than its newest
`P5-REVOKED` (any pin); two that disagree: stop, unless the go cites a later CTO ruling that names the `P5-SCOPE`
comment to use. A mint needs one in that window. Read the whole comment (CTO K). A `P5-MINTED` whose `id8` differs from the swap plan's `new_id`, or no record where a step
needs one: stop.

## 8. `CF_API_TOKEN_PURGE_PREV`

**Completed 2026-11-29.** The token was revoked after the production share-revoke proof, the read-back returned
`success=false`, and `CF_API_TOKEN_PURGE_PREV` was deleted. The remainder of this section is the historical procedure,
not pending work.

Revoke `9e4ce00e` only at migration runbook Phase 3 step 5, after a share revoke through v0.415.4 or later answers `200`
and that is posted on #12931. Use that runbook's
`## Revoke recipe`. Its step 1 inventory is the archived #12931 bootstrap, which covers PURGE. This bootstrap does not
handle PURGE (CTO F15). v0.415.1 and later load the new purge token; that stays inferred until the share revoke
answers `200`. The hold is the PURGE line of section 6. After it, a PR removes the id from `refuse_ids`.

## 9. Origin CA and R2

**Completed 2026-11-29.** The token was revoked, `OCA-REVOKED id8=34acd675 status=200 success=true` was posted,
`CF_API_TOKEN_ORIGIN_CA_PREV` was deleted, and the final census printed `verdict=ok prev=absent origin_ca=433ca7e7:active
r2=bb4a334a:active`. The procedure below is the historical record, not pending work. The census block itself is
maintained: since 2026-12-10 (#13873) it reads the R2 token from `soleur-r2-account-tokens/prd` (the 2026-11-29 runs
read the broad copy). Run it unchanged before and after any later old-login revoke sitting.

- **Origin CA** (`34acd675`, named `soleur-origin-ca`): superseded on 2026-11-28 by the account-owned `433ca7e7`, which
  `CF_API_TOKEN_ORIGIN_CA` in `soleur-infra-privileged/prd` now holds. The old value is staged as
  `CF_API_TOKEN_ORIGIN_CA_PREV`. `p5-revoke.js` does not manage this key. The revoke (CTO ruling 2026-11-29), in one
  sitting, after section 5 "Before the sitting" (its restart and checks; `mcp__playwright__` only; no snapshot, console
  or network call). Section 5's committed-body and run-file rules do not apply: step 2's one body is the only permitted
  `browser_run_code_unsafe` call, and that body may be re-run, under the same go, only after `{atok: false}`, which sent
  no delete:
  1. `Agent:` run the census block below. Only `SOLEUR_OCA_CENSUS verdict=ok prev=34acd675:active` continues. Post its
     rows on #12931: they hold names and 8-character ids only. `denied` at both endpoints is recorded, not a stop.
  2. `Operator-authorizes:` the section 6 hold: the migration runbook's `## Revoke recipe` step 3 only, with prefix
     `34acd675`. The list must hold exactly one such token, named `soleur-origin-ca`; otherwise return
     `{matches: <n>, named: false}` and stop. Refuse any id that starts `bb4a334a` (R2, kept, a user token held in
     `soleur-r2-account-tokens/prd`; the copy in this config was deleted at R2-O4, 2026-12-10) or `433ca7e7`. The recipe's steps 1, 2 and 4 do not apply here: they name project `soleur`, and their
     inventory cannot see this project. Only on `{status: 200, success: true}`, post at once a #12931 comment whose first
     line is `OCA-REVOKED id8=34acd675 status=200 success=true`.
  3. `Agent:` re-run the census. Step 3, the section 6 key delete and any resume require that exact line, unedited, by
     the operator's login, posted before this census, plus a same-sitting `verdict=ok prev=denied` (a JSON refusal at
     both endpoints; a 429, a 5xx or no answer is `unreadable`); otherwise stop for a CTO ruling. Then
     `Operator-authorizes:` delete the key, as that hold spells it.
  4. `Agent:` re-run the census. Expected: `verdict=ok prev=absent origin_ca=433ca7e7:active r2=bb4a334a:active`.
     Anything else is a stop: post it. Post the results. `34acd675` stays in `refuse_ids` until a PR after this removes
     it. `Agent:` comment on #13085 that `433ca7e7` also expires 2027-02-20.

  ```bash
  ( set -uo pipefail; export LC_ALL=C
  api=https://api.cloudflare.com/client/v4
  acct="$api/accounts/66d4f93f7397f196544e9fe84c3557c2/tokens/verify"; user="$api/user/tokens/verify"
  inner='v="${!1-}"; v="${v%[[:space:]]}"; case "$v" in ""|*[!A-Za-z0-9._-]*) exit 9 ;; esac
    printf "Authorization: Bearer %s\n" "$v" | curl --disable --noproxy "*" -sS --max-time 30 --max-redirs 0 \
      --header @- -w "\n%{http_code}" "$2"'
  ask() { # <project> <config> <key> <url>: <id8>:<status>, denied or unreadable
    local out code body
    out="$(doppler run --no-fallback --only-secrets "$3" -p "$1" -c "$2" -- bash -c "$inner" _ "$3" "$4" </dev/null 2>/dev/null)" || { echo unreadable; return; }
    code="${out##*$'\n'}"; body="${out%$'\n'*}"
    case "$code" in
      200) jq -er 'if .success == true and (.result.id|test("^[0-9a-f]{32}$")) and (.result.status|test("^[a-z_]+$")) then "\(.result.id[0:8]):\(.result.status)" else error("no") end' <<<"$body" 2>/dev/null || echo unreadable ;;
      400|401|403|404) if jq -e '.success == false' >/dev/null 2>&1 <<<"$body"; then echo denied; else echo unreadable; fi ;;
      *) echo unreadable ;;
    esac
  }
  bad=0 keys=0 seen=" " prev=absent ca=absent r2=absent
  stop() { bad=1; echo "SOLEUR_OCA_STOP $*"; }
  cd "$(git rev-parse --show-toplevel)" || exit 1
  b="$(git ls-files '*feat-one-shot-12931-phase5-token-remint/bootstrap.sh')"; floor=""
  [ ! -f "$b" ] || floor="$(sed -n 's/^# P5-PROJECT-FLOOR //p' "$b")"
  inv="$(grep -E '^[a-z0-9_]+$' apps/web-platform/infra/doppler-config-inventory.txt)" || inv=""
  { [ -n "$floor" ] && [ -n "$inv" ]; } || stop "committed floor unreadable"
  projects="$(doppler projects --json </dev/null 2>/dev/null | jq -er '.[].name')" || { projects=""; stop "projects unreadable"; }
  for p in $projects; do
    configs="$(doppler configs -p "$p" --json </dev/null 2>/dev/null | jq -er '.[].name')" || { stop "configs unreadable $p"; continue; }
    for c in $configs; do
      names="$(doppler secrets --only-names --json -p "$p" -c "$c" </dev/null 2>/dev/null | jq -er 'if type == "object" and length > 0 then keys[] else error("no") end')" || { stop "names unreadable $p/$c"; continue; }
      seen="$seen$p/$c "
      for k in $(grep -E '^CF_API_TOKEN' <<<"$names"); do
        keys=$((keys + 1)); at="$p/$c/$k"; u="$(ask "$p" "$c" "$k" "$user")"; a="$(ask "$p" "$c" "$k" "$acct")"
        echo "SOLEUR_OCA_KEY $at user=$u account=$a"
        case "$u $a" in *unreadable*) stop "unreadable $at" ;; esac
        case "$at" in
          soleur-infra-privileged/prd/CF_API_TOKEN_ORIGIN_CA_PREV) prev="$u"; [ "$a" = denied ] || stop "PREV answers at the account endpoint" ;;
          *) case "$u $a" in *34acd675*) stop "34acd675 also at $at" ;; esac ;;
        esac
        case "$at" in
          soleur-infra-privileged/prd/CF_API_TOKEN_ORIGIN_CA) ca="$a" ;;
          soleur-r2-account-tokens/prd/CF_API_TOKEN_R2) r2="$u" ;;
        esac
        case "$k" in CF_API_TOKEN_R2) case "$u" in bb4a334a:active) ;; *) stop "$at is $u" ;; esac ;; esac
      done
    done
  done
  for p in $floor; do case "$seen" in *" $p/"*) ;; *) stop "project not listed $p" ;; esac; done
  case "$seen" in *" soleur-infra-privileged/prd "*) ;; *) stop "config not listed soleur-infra-privileged/prd" ;; esac
  case "$seen" in *" soleur-r2-account-tokens/prd "*) ;; *) stop "config not listed soleur-r2-account-tokens/prd" ;; esac
  for c in $inv; do case "$seen" in *" soleur/$c "*) ;; *) stop "config not listed soleur/$c" ;; esac; done
  [ "$ca" = 433ca7e7:active ] || stop "CF_API_TOKEN_ORIGIN_CA is $ca"
  [ "$r2" = bb4a334a:active ] || stop "soleur-r2-account-tokens/prd/CF_API_TOKEN_R2 is $r2"
  case "$prev" in 34acd675:active|denied|absent) ;; *) stop "PREV is $prev" ;; esac
  v=ok; [ "$bad" = 0 ] || v=stop
  echo "SOLEUR_OCA_CENSUS verdict=$v prev=$prev origin_ca=$ca r2=$r2 configs=$(wc -w <<<"$seen" | tr -d ' ') keys=$keys" )
  ```

  A copy of the value under another key name is not searched for (CTO F2').
- **R2** (`bb4a334a`): the census reads it as `CF_API_TOKEN_R2` in `soleur-r2-account-tokens/prd` (since #13873; that copy
  exists since R2-O3, 2026-12-08). The `CF_API_TOKEN_R2` in `soleur-infra-privileged/prd` was deleted at R2-O4 on 2026-12-10 (#13623).
  Before then the census listed it as a `SOLEUR_OCA_KEY` row and required it, like every key named
  `CF_API_TOKEN_R2`, to answer `bb4a334a:active` at the user endpoint, so a copy a rotation left stale, or a third holder
  of another token, stopped the census; a read failure and the `34acd675` scan also applied. Its absence after R2-O4 is
  not a stop. The token `bb4a334a` itself stays: the old account keeps R2 (ADR-329).

No stage writes `soleur-infra-privileged`.

## 10. GitHub repo secrets

The repo secrets `CF_API_TOKEN` and `CF_ACCOUNT_ID` exist. Both were last updated 2026-11-02, before the move, so they
hold pre-move values. GitHub does not let anyone read them back. Their only reader is
`scheduled-followthrough-sweeper.yml`, through `scripts/followthroughs/ga-lb-pool-soak-6027.sh`. That script exits NOT YET
before any network call unless `CF_ACCOUNT_ID` is the Soleur account (pinned in the script since #12983), so the old
account cannot be graded.

They stay as they are until the owner's go (CTO F3). Then repoint both: an account token on the new account with
`Load Balancing: Monitors and Pools: Read` and nothing else, never a copy of the infra token. The pin satisfies the
"before Load Balancing returns" condition by guard; the rotation itself must land before the soak can grade (marker
`P5-GH-SECRET` on #12983).

## 11. Rotation

The bootstrap stays as the rotation tool; the migration runbook's Phase 5 cleanup does not delete it (CTO D4). A
rotation starts with its pin PR, merged before any other step (CTO Q). The PR edits the `# P5-MANIFEST` block just below
the script's `# STAGES` banner (key, pinned old id, holders), this runbook's section 2 facts, the section 6 hold lines
(their `pin` values and names) and the bootstrap suite's literal pins. Then sections 4 to 7 run again.

Inputs of that PR:

- The new pins are the `new_id` values on the `P5-REVOKED` records, and those records win over this text (CTO F).
  From the 2026-11-28 sitting: `CF_API_TOKEN_PAGERULES_READ` `65c14d6c` (user-owned), `CF_API_TOKEN_AUDIT` `fa2b2a53`
  and `CF_API_TOKEN_ANALYTICS_READ` `0248314f` (account-owned).
- `refuse_ids` in the PAGERULES mint hold: every section 2 row still live on the old-account-owner login (re-read there;
  the sections 8 and 9 acts end a row's life). An empty list is a stop: CTO ruling (CTO C).

All three tokens share the 0a/0b expiry, so rotate 0a/0b first (migration runbook) and read the new expiry from
`CF_API_TOKEN_PURGE` at whichever verify endpoint answers for its owner; `p5-mint.js` refuses an expiry less than 30
days away. Reminder: #13085 (rotate before the ~2027-02-20 expiry). The drift-script expiry warning is #13086.
The Origin CA token `433ca7e7` (section 9) also expires 2027-02-20. Sections 4 to 7 do not cover it: rotating it needs its
own reviewed procedure.

A rotation mints each key with its current owner. `p5-revoke.js` needs the old and the new token in one list, so an
owner change in either direction refuses `new-token`: stop, CTO ruling (CTO B).

## 12. Halt

- Fix forward. Stop at the last verified step, fix in a reviewed PR, re-run.
- A copy that does not read back equal stops the stage. Later keys stay untouched and `<KEY>_NEXT` is kept.
- Never revoke without a `SOLEUR_P5_REVOKE_READY` line from the same sitting. Exempt: the section 8 act and the section 9
  `CF_API_TOKEN_ORIGIN_CA_PREV` act, which this bootstrap does not handle and which carry their own gates.
- A partial swap has no rollback: re-run `swap`, which resumes every partial state unless a staged token is refused;
  that stops the stage for every key (CTO D8; "Refused staged token" below).
- A completed swap whose new token is bad (for example `verify` `reason=consumer-read`), before the old token is
  revoked. It runs start to finish in one sitting. `Agent:` once this sitting's `verify` printed
  `SOLEUR_P5_KEY key=<KEY> id=<id8>` for the newest `P5-MINTED`'s `id8`, post on #12931 one comment whose first line
  is `P5-ROLLBACK-START key=<KEY> pin=<the pin> bad_id8=<id8> bad_name=<name> owner=<account|user>`, copied from that
  `P5-MINTED` (a rollback caused by a 1011 or a GraphQL refusal posts the `P5-REFUSED` line of "Refused staged token"
  first), and read it back through the section 7 lookup before step 1 (no START in the lookup: stop). Section
  1 rows 2 and 10 stop a later session until step 4's `P5-RETIRED` exists.
  1. Holder copies, before step 3 (CTO P). Never swap another key to enable a rollback.
     1a. Only when the rolled-back key is not `CF_API_TOKEN_AUDIT` and this sitting's `verify` printed
     `SOLEUR_P5_VERIFY key=CF_API_TOKEN_AUDIT verdict=fail reason=old-holder`: `Agent:` run the `holder-copies` plan;
     Operator-authorizes: apply it on its own go if the plan succeeds; skip it if the plan refuses (it requires every
     manifest key to be swapped, so it refuses once step 3 has run). These copies are AUDIT's good token; never undo
     them.
     1b. Only when the rolled-back key is `CF_API_TOKEN_AUDIT`: `Agent:` run inventory; only if it also printed
     `SOLEUR_P5_PREV key=CF_API_TOKEN_AUDIT state=pinned`, for each manifest holder other than prd_terraform with `value=new` (the bad token), Operator-authorizes, one go each: the section 6 AUDIT rollback
     form with `<src>` = `CF_API_TOKEN_AUDIT_PREV` and that config; then inventory must print `value=old`. Not `pinned`:
     re-run inventory once; still not `pinned`: stop, "Interrupted states".
  2. `Agent:` run `bash <B> --stage inventory` and `bash <B> --stage verify`. Go on only when this sitting shows
     `source=PREV`, `SOLEUR_P5_STAGED key=<KEY> next=absent`, `SOLEUR_P5_PREV key=<KEY> state=pinned` and
     `SOLEUR_P5_KEY key=<KEY> id=<the START's bad_id8>`.
  3. Operator-authorizes: `set -o pipefail; doppler secrets get <KEY>_PREV -p soleur -c prd_terraform --plain | LC_ALL=C awk 'NR>1{printf "\n"} {printf "%s",$0}' | doppler secrets set <KEY> -p soleur -c prd_terraform --silent > /dev/null`,
     then `Agent:` the section 5 digest compare with `<KEY>` and `<KEY>_PREV` as the two reads; it must print
     `digest=equal`.
  4. Only after this sitting printed step 3's `digest=equal` and, for `CF_API_TOKEN_AUDIT`, an inventory after step 3
     printed every manifest holder `value=old`. Operator-authorizes: retire the bad token with `p5-revoke.js` (sha256=4efecd91d34aa30f2fd626950a3074c098d7c6cf5b087a2019201c689889b8ce) and
     `{"mode":"retire","pin":"<bad_id8>","old_id":"<old_id>","retire_name":"<bad_name>","scope":"<owner>"}` from the
     START record (plus `"account_id"` for `account`). `<old_id>` is the pin on the key's `# P5-MANIFEST` line in `<B>`,
     quoted in the go. It deletes only the one token with that id prefix and that exact name, and
     refuses `<old_id>`; `<old_id>` must be listed as that key's live old token (CTO R). The value also stays in Doppler version history, which is why the token itself
     must go. Only on `{status:200,...,success:true}` from that delete, `Agent:` post on #12931 one comment whose
     first line is `P5-RETIRED key=<KEY> pin=<the pin> id8=<bad_id8>`. `{matches:0}` means the wrong login: sign in
     as the owning login (the minting login for `user`; a login that lists account tokens for `account`) and re-run;
     never close on `matches:0`; `{matches:0}` again under the owning login: "Interrupted states". `success:false`
     or an error: stop, "Interrupted states".
  5. Re-mint that key (section 5), then `swap`: it resumes from `source=PREV` with `<KEY>` back on the old token. When the
     fault was a 1011 or a GraphQL refusal on AUDIT, ANALYTICS or an account-owned PAGERULES, the re-mint is an owner change: stop for a CTO ruling
     first (section 5 "Account-owned limits").
  After the revoke the old token is dead: fix forward.
- A mint result whose row in the section 5 browser returns table says a token may exist: the section 5 `P5-UNHELD`
  post and stop; no re-mint before its ruling and any retire that ruling names. A same-day re-mint otherwise refuses `name-exists`.
- Unheld mint (section 1 row 5), in one sitting: Operator-authorizes: the `p5-revoke.js` (same sha256) retire
  `{"mode":"retire","pin":"<id8>","old_id":"<old_id>","retire_name":"<name>","scope":"<owner>"}` (plus `"account_id"`
  for `account`, and `<old_id>` as in step 4), with the newest `P5-MINTED`'s fields (a token with no `P5-MINTED`
  that a CTO ruling names: the ruling's `id8` and name, and no `P5-RETIRED` post). Only on `success:true`, `Agent:` post `P5-RETIRED key=<KEY> pin=<the pin> id8=<id8>`.
  `success:false` or an
  error: stop, "Interrupted states". On `{matches:0}`, the owning login re-runs it; never close; `{matches:0}` again under the owning login (a delete
  whose `P5-RETIRED` was never posted, or a token already gone): "Interrupted states". Then
  run the section 5 `.tok` closing check, re-run inventory and route again (section 1 row 8, 9 or 10).
- Interrupted states (section 1 rows 2, 10 and 17, a retire that answers `{matches:0}` under the owning login, a
  retire that answers `success:false` or an error, and a second failed inventory run): stop. Post on #12931 the key's
  inventory marker lines and the links to the relevant records. The next step is a reviewed change ruled by the CTO
  agent: it either posts the missing closing record with a link to its decision-challenges row, or changes this
  runbook. The operator is never asked which step ran; any act the ruling names still takes its typed go.
- `verify` `reason=census-blind`, `census-unreadable` or `census-floor`, or any `SOLEUR_P5_UNREADABLE`,
  `SOLEUR_P5_CENSUS_BLIND` or `SOLEUR_P5_FLOOR_MISSING` line: stop. The census cannot see everything; do not revoke.
  A `FLOOR_MISSING` usually means the Doppler identity lists less than the one that measured the floor (a narrowed
  role): sign in with the identity that lists every floor project, or update the floor in a reviewed PR when a
  project was really removed.
- A holder with `value=other`, or a non-manifest config with `value=old`: stop, post it on #12931, decide that holder
  first.
- A `soleur-infra-privileged` holder of an old value is a stop. No stage writes there. Post it on #12931 and decide it
  in a reviewed change.
- `SOLEUR_P5_UNTRUSTED_FILE` or `SOLEUR_P5_ENV_REFUSED`: run from a clean `main` checkout in a shell without the named
  variable or function. Never commit a local edit to make the check pass.
- `SOLEUR_P5_PREV_LIVE` (a `_PREV` that holds a live token other than the pinned one, a previous rotation's revoke
  skipped) or `SOLEUR_P5_KEY_UNEXPECTED`: stop and post it on #12931; never overwrite it.
- A `swap` refusal that names prd_terraform `<KEY>_PREV` or says a value "could not be read": re-run the stage. One
  that says `_PREV` holds a value that is not a well-formed token, or a token that is not the pinned old id: stop, post
  it on #12931 and decide it; never overwrite it.
- `SOLEUR_P5_NEXT_NOT_DISTINCT`: the staged value equals another `CF_API_TOKEN*` key; re-stage the right `.tok`.
- Refused staged token (`SOLEUR_P5_STAGED_READ verdict=refuse` with `http=` other than `000`, nothing written;
  `http=000`: stop, no `P5-REFUSED`). Re-run the plan once per sitting; if
  a `P5-REFUSED` with that `id8` exists, do not re-run: stop. Refused again: stop with `<KEY>_NEXT` in place, post
  `P5-REFUSED key=<KEY> pin=<the pin> id8=<new_id> owner=<owner>` on #12931 (owner from its `P5-MINTED`), then the
  marker line, and take a CTO ruling (CTO L to O). The old token is live, and `<KEY>_NEXT` routes a later session back
  to `swap`. No key swaps and `holder-copies` refuses until the ruling. A ruled retire deletes `<KEY>_NEXT` first
  (Operator-authorizes: `doppler secrets delete <KEY>_NEXT -p soleur -c prd_terraform --yes > /dev/null`; its go quotes a
  same-sitting plan run's `SOLEUR_P5_STAGED_READ new_id=` equal to the record's `id8`, with TF `value=old` from a
  same-sitting inventory; that one plan re-run is the exception to "do not re-run"; any other result, or no line for
  that key: stop; one key at a time, in manifest order), then retires, and posts `P5-RETIRED` on `success:true`. A session ending before that
  post routes to row 5; after it, `source=KEY` to row 8, and `source=PREV` to row 9 (the newest START is retired) or
  row 10. Never delete `<KEY>_NEXT` without that go.
- `429`, `5xx` or a transport failure on a verify read (`SOLEUR_P5_TOKEN_UNREACHABLE`, `reason=unreachable`) or a
  staged read (`SOLEUR_P5_STAGED_READ verdict=none`) is never a verdict. Re-run the read (a staged read: as its marker
  row in section 6 says); never re-mint on it alone.
- A refused policy read-back with `success:true` on its cleanup: `p5-mint.js` deleted the new token; re-mint before any
  Doppler write. With `success:false`, see the browser returns table.
- `SOLEUR_P5_BODY verdict=stop`: a browser body or the sink is not the committed, pinned file. Run from a clean `main`
  checkout; never edit a body or its pin at a hold.
- `SOLEUR_BOOTSTRAP_PLAN_DRIFT` at an apply: the state changed since the plan run (for example a re-staged `_NEXT`,
  which changes the swap op line's `new_id`, CTO D5). Re-run the plan run and take a new go.
