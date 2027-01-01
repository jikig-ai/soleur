---
category: infrastructure
tags: [iron-proxy, docker, digest, cve, signing, ghcr, zot, runbook]
date: 2026-12-27
---

# iron-proxy: rebuild, publish, restore

**Issue:** #14436 (our own build), #11637 and #13946 (the credential broker that uses it), #13322 (build attestations), #14829 (the old v0.56.0 copies)
**Decision:** ADR-325, amendment of 2026-12-27

We build the iron-proxy image ourselves from an unmodified upstream commit. Two rows of
`apps/web-platform/infra/iron-proxy-image.provenance.md` matter here:

| Row | Meaning |
|---|---|
| `digest`, `mirror_tag` | the **pin**: the image every web-platform release reads |
| `candidate` | a **recipe** that may be published, or `none`. Publishing never moves the pin |

A recipe is `apps/web-platform/infra/iron-proxy-build/<tag>.env`, with a tag like `v0.65.0-soleur.1`.

**Rules**

- A published recipe is never edited and a tag is never reused. New bytes get the next `-soleur.N`.
- `mode=mirror` writes to production registries. It needs the owner's typed go that names the digest, and the owner's own
  click on the waiting `approve` job. An agent never clicks it.
- If CI computes another digest than the recipe, find the cause. Never paste CI's value over the recipe's.
- This repository is public. For a finding that is still open in the pin, logs, pull requests, issue comments and commit messages carry counts,
  never advisory ids, module names or what a fix repairs.
- No Actions artifact, cache or release asset may hold the image or the binary: each is a public copy (CLO ruling L3).

## When to rebuild

The daily watcher (`.github/workflows/scheduled-egress-injector-watch.yml`) turns red. Read its log first:

```bash
gh run list --workflow scheduled-egress-injector-watch.yml --event schedule -L 3
gh run view <run-id> --log | grep EGRESS_INJECTOR_WATCH
```

The watcher checks in to two Sentry monitors, on scheduled runs only. A run started by hand reports to neither. Both routes to the
email alert `cron-monitor-failure` are declared (#14995); each works once its change is applied:

- `scheduled-egress-injector-watch` is red for any problem of the run.
- `scheduled-egress-injector-findings` is red for a critical finding with a fix, an open upstream advisory, or a day on which those two could
  not be measured.

The second one reads the last field of the log line: `findings=clear` is green, `finding` and `unmeasured` are red. `clear` says nothing
about the smaller problems in the table below.

**When to stop reading.** After a red on the watch monitor, read the line of every scheduled run until one of a later day reads `status=ok`. After a
red on the findings monitor, until one of a later day reads `findings=clear`. A re-run
does not count. That run's heartbeat jobs must also show `sentry-heartbeat: http_code=202`; without it the monitor is still red and a new finding emails nobody.

Do not count on another email: a monitor that stays red emails once, and a new red emails at most once in 1441 minutes per monitor. Never
archive the Sentry issue. After a long red, check that Sentry has not muted the monitor, because Sentry never unmutes it: read `isMuted` of the
monitor and of each of its environments (read-only; the API is described in [cloud-scheduled-tasks.md](cloud-scheduled-tasks.md)):

```bash
doppler run --no-fallback -p soleur -c prd --only-secrets SENTRY_API_TOKEN,SENTRY_ORG -- bash -c '
  curl -fsS --config - "https://sentry.io/api/0/organizations/$SENTRY_ORG/monitors/?per_page=100" \
    <<<"header = \"Authorization: Bearer $SENTRY_API_TOKEN\"" |
    jq -c ".[] | select(.slug | startswith(\"scheduled-egress-injector-\")) | {slug, status, isMuted, envs: [.environments[]? | {name, isMuted}]}"'
```

The likeliest long red is `status=fix_state_unknown`: it stays `unmeasured` even after a person has recorded the reading.

| The log says | Flag off (today) | Flag on |
|---|---|---|
| `cve_fixable_critical` above 0, or `ghsa_open_count` above 0 | rebuild pull request within 14 days | **flag off within 24 clock hours**, see below; new pin in 2 working days (target) |
| `cve_critical` above 0 with `cve_fixable_critical=0` | nothing turns red for this today. Read the finding by hand and ask the CTO agent | **flag off within 24 clock hours**. No new pin can fix it yet: ask the CTO agent what has to change before the flag goes on again |
| fixable high or unknown above 0 | rebuild pull request within 14 days | new pin live in 7 days |
| `upstream_review=overdue` | review upstream's releases, then raise `upstream_reviewed` in a pull request | the same |
| `reason=reviewed_not_a_release` | `upstream_reviewed` names a tag that upstream has not published: correct the row in a pull request | the same |
| `status=fix_state_unknown` | a finding has no fix state. Seen so far: an Alpine package that only NVD lists, with no fix. Read the finding by hand; the strict rule stays | the same; the day counts as scanned only once the reading is recorded, see "An image that was not scanned" |
| `status=ignored_findings` | something hid findings from the count. Read `appliedIgnoreRules` in a local scan report (section 1): remove a rule of ours; if the scanner excluded the finding by itself, read it by hand and ask the CTO agent | the same, and the day is unscanned: see "An image that was not scanned" |
| `status=system_alert` | the scanner has poor data for the image's system, for example past its end of life: rebuild on a supported base | the same, and the day is unscanned: see "An image that was not scanned" |
| `status=canary_...`, `scan_error`, `jq_error`, `unclassified_rows` | the scan proves nothing: fix the scanner first | the same, and the day is unscanned: see "An image that was not scanned" |
| `EGRESS_INJECTOR_WATCH_VISIBILITY` with `package=jikig-ai/iron-proxy` and `visibility=public` | see "The GHCR package reads public" | the same |
| the same line with `package=jikig-ai/iron-proxy` and any other visibility | delete nothing. `http_404`: run `mode=verify` and use "Lost copy or tamper?". Otherwise start the watcher again; if it repeats, ask the CTO agent | the same |
| the same line with **another package** | nothing in this runbook applies. Delete nothing; ask the CTO and CLO agents the same day | the same |
| any other error line with `EGRESS_INJECTOR_WATCH` that shows no counts, or **no line at all** | that check did not finish and proves nothing. Read `gh run view <run-id> --log-failed`, or `--log` if that prints nothing (a run stopped by its time limit), and fix it the same day | the same; if it was the scan or the advisory check, or there is no line at all, the day is unscanned: see "An image that was not scanned" |
| the findings monitor is red and the newest scheduled line reads `clear`, the watch monitor is red and that line reads `status=ok`, or there is no scheduled run for that day | the check-in was lost, or the schedule did not fire. Look for `sentry-heartbeat: http_code=202` in the monitor's own job: `heartbeat` for the watch monitor, `findings-heartbeat` for the findings monitor. If it is missing, the next scheduled run reports again: read that run's line and its 202. If it is missing there too, read what that job printed: the line `##[warning]Sentry Crons secrets not configured; skipping check-in.` means that a repository secret is gone (without `##[warning]` in front, that text is only the printed script and stands in every log), a `curl` error means that Sentry refused or did not answer. Fix it the same day, or ask the CTO agent. If the 202 is there and the monitor stays red, ask the CTO agent. With no run, start the watcher by hand | the same; with no run, the day is unscanned until the one started by hand completes |

An upstream release is reviewed within 30 days even when nothing is found. The check turns red when the oldest
unreviewed stable release is more than 21 days old. Reviewing means: read its notes and diff for a security fix or a
change in the transforms, tunnel or TLS code, check it against the start list of "What the next re-pin must carry", add a row to
that section's table for each new behaviour that our chain can see, note the result on the issue, then raise the row.

Limit: "unreviewed" means newer than both our base and `upstream_reviewed`. A patch to an older line is not seen, such as v0.65.1
after v0.67.0 was reviewed, even while the pin is built from v0.65.0. Upstream publishes none today; an
advisory or a scan finding still turns the check red.

### Flag on: turning the broker off

The 24 hours start at the first red watcher run that shows the finding, weekends included. They end early only if the new
pin is live, or the CTO rules in writing within those hours that the vulnerable path cannot be reached. No ruling means off.
The flag stays off until a clean pin is live.

The 24 hours are reaction time, not exposure. The scan is daily and often starts hours late, so allow about two days from
disclosure.

#### An image that was not scanned

On the first day without a completed scan, start the watcher by hand:

```bash
gh workflow run scheduled-egress-injector-watch.yml
```

**Once 72 hours have passed since the last completed scan of the live digest, the broker goes off.** It stays off until such a scan
has completed. The 24-hour rule for a finding stands beside this one, and the earlier deadline wins. (CTO ruling of 2026-12-29, #13946.)

- **Completed** means that the run's line `EGRESS_INJECTOR_WATCH status=…` shows `cve_canary=ok` and a number, not
  `error`, in every other `cve_*` field and in `ghsa_open_count`, and that the run has no `EGRESS_INJECTOR_WATCH_CVE status=` line. The
  next bullet is the only exception. A failed release, review or visibility check does not make the image unscanned. The 72 hours run
  from the start of that run (`gh run view <run-id> --json createdAt,headSha`).
- **`status=fix_state_unknown` alone** is the one exception. It applies when this is the run's only `EGRESS_INJECTOR_WATCH_CVE status=`
  line, `cve_canary=ok`, and `ghsa_open_count` is a number. The script then prints `error` in place of every `cve_*` count that is 0. That
  is expected here. The run counts as completed once a person has read the finding and recorded the reading on #13946. Until then the 72
  hours of the previous completed scan go on. After that they run from the start of this run, not from the reading. If the
  reading shows a critical finding with a fix, the 24 hours run from the start of the first run that showed it, not from the reading. If
  they are over, the broker goes off at once. The 7 days of a fixable high or unknown finding have the same start.
- **A finding starts the 24 hours** even in a run that is not completed.
- **Live digest:** the watcher prints no digest. Compare the digest in `apps/web-platform/infra/iron-proxy-image.provenance.md` at the run's
  `headSha` with the one at the deployed commit (`build_sha` from `https://app.soleur.ai/health`). They must be equal.
- **New pin:** while the flag is on, no pin goes live, an undo included, without a completed scan of its own digest from the day of the
  merge, run on the branch (section 4, step 2). Its 72 hours start at that scan, not at the deploy. The scan must be completed
  and read 0 fixable critical, high and unknown and 0 open advisories. If the previous digest does not pass, turn the flag off first,
  then undo.
  With the flag off, an undo may go live without a passing scan, also when the scan reads `fix_state_unknown`; the flag then stays off until a digest
  that passed is live (CTO ruling of 2026-12-31, PR #15092; before it, such a scan passed for no pin at all). In every other case a scan that reads `fix_state_unknown` does not pass: for a new pin with the flag on or off, and for an undo with
  the flag on. Only a written CTO ruling on that finding lifts this.

#### The commands that turn it off

In this order. The writes need the owner's typed go for the exact command, and no step uses SSH:

1. The agent runs the dry run below and notes the members. It only reads. In an incident, the owner starts with `prd off` and the agent reads
   the members meanwhile.
2. **Production write, the owner's typed `yes`:** `prd off`, then `prd off --org` once for each member. If only one workspace leaves, only its own
   `prd off --org`.
3. The agent makes the three checks below. If only one workspace leaves, the checks for one workspace.
4. The agent reads the list and notes the repositories.
5. **Production write, the owner's typed go:** take the workspace off the list, once for each one that leaves.
6. The agent reads the list again.

The agent runs the dry run. Any other valid id works. It prints "Current membership of credential-broker-orgs" and changes nothing. A failed read
also prints `(empty)`: when Doppler still reads `1`, run it again.

```bash
bash plugins/soleur/skills/flag-set-role/scripts/flip.sh credential-broker prd off --org 11111111-1111-4111-8111-111111111111 --dry-run
```

The two write lines are for the owner's own terminal, where the script asks for `yes`. The owner pastes the last line, `exit=...`, into the
conversation:

```bash
cd <absolute path of the checkout> && bash plugins/soleur/skills/flag-set-role/scripts/flip.sh credential-broker prd off; echo "exit=$?"
# then once for every member
cd <absolute path of the checkout> && bash plugins/soleur/skills/flag-set-role/scripts/flip.sh credential-broker prd off --org <orgId>; echo "exit=$?"
```

`prd off` alone is not enough. It clears the role; a workspace listed in the `credential-broker-orgs` segment stays on, and the
script then keeps the Doppler mirror at `1` (read from `flip.sh`, `compute_role_prd_off_mirror_value`, 2026-12-27).

`soleur:flag-list --json` does **not** list members, and it still shows the segment as enabled when the segment is empty. The flag is off
when all three hold: the dry run says `(empty)`, `soleur:flag-list --json` reads the role off, and both Doppler configs read `0`
there. The mirror value that a dry run prints is only a plan, not a reading.

If the script ends with **any exit code but 0, treat the flag as still on**. Exit 3 can mean that the development side changed and
production did not; exit 4 that Flagsmith and Doppler disagree. The agent reads the state with the dry run and `soleur:flag-list --json`, and prepares the
same command again for the owner. Only if it fails again: the owner turns the flag off in the Flagsmith dashboard, by removing every
workspace from the `credential-broker-orgs` segment and switching the `role-prd` override off. Switching that segment's own override
off is not enough: the script switches it on again. The agent records that on the issue, and the owner runs the same command once more
so that Doppler follows. With the flag off, sessions get today's
unscoped GitHub token again.

**Then take each workspace off the B-1 list**, but only after all three checks above hold. If only one workspace leaves: the role is off,
and the dry run lists the others but not this one; the mirror stays `1`. Delisting is `remove_credential_broker_b1_workspace` (migration
202), a production write that the owner authorizes. Note the repository list first, because delisting deletes it. It also marks the
workspace's notice records as ended; listing the workspace again clears that for its current members. While a workspace stays on the
list, a failed flag read can refuse GitHub access to its sessions although the flag is off. No release is needed, see below. To switch on
again, follow "Switching the broker on" below from step 1.

Read the list. This changes nothing and shows the repositories to note:

```bash
doppler run -p soleur -c prd --only-secrets DATABASE_URL_POOLER -- bash -s <<'SH'
set -euo pipefail
psql -X "${DATABASE_URL_POOLER:?DATABASE_URL_POOLER is not set}" -v ON_ERROR_STOP=1 -tA --single-transaction \
  -c 'SET TRANSACTION READ ONLY' \
  -c 'SELECT workspace_id, allowed_repositories FROM public.credential_broker_b1_workspaces ORDER BY added_at'
SH
```

After the owner's typed go, once for each workspace that leaves. It prints `t`; `f` means that this id was not on the list. Then read the list again:

```bash
W=<workspace id>
doppler run -p soleur -c prd --only-secrets DATABASE_URL_POOLER -- bash -s -- "${W:?}" <<'SH'
set -euo pipefail
psql -X "${DATABASE_URL_POOLER:?DATABASE_URL_POOLER is not set}" -v ON_ERROR_STOP=1 -v ws="$1" -tA <<'SQL'
SELECT public.remove_credential_broker_b1_workspace(:'ws'::uuid);
SQL
SH
```

**Why no release** (CTO ruling of 2026-12-31): it would end every open session on both hosts, and what an old mirror can still do is refuse. A
conversation that was on the broker gets no more GitHub access about 35 seconds after the flag reads off, and its chain ends at its next turn; a new
conversation has today's access. One case does need a release first: before anyone reverses migration 216, 203 or 202, or truncates or rewrites
`credential_broker_b1_workspaces`. The conditions are in `apps/web-platform/docs/migration-rollback.md`, "Credential-broker list check (216)": flag
off without an override, the mirror `0` in Doppler, and both hosts on a release made after that. Rewriting the list is planned work and can wait for
the release; while a host still has mirror `1`, a query that started earlier can see the list as empty, so a listed workspace reads as not listed.
Taking a workspace off the list as above is not such a rewrite. While another workspace stays on the broker, none of that may be done.

**Before the database is restored to an earlier time,** turn the flag off for every workspace; if it was already restored, do that at once. A restore
cannot wait for a release, and with the flag off the result is at most today's access. Afterwards:

1. If the restored time is before migration 216 was applied: one release, with the owner's go. Its job `migrate` applies 216 again, and both hosts
   start with the mirror `0`.
2. Run the check of the internal-test list (step 4 below). List no workspace before every check row ends in `|0`.
3. Read the list. Old entries can be back: take every one off, each with its own go.
4. The list of internal testers and the notice records can be old too. Switch on again only with all steps. Step 3 shows a missing tester or
   notice, but not a tester who was removed after the restored time: ask the owner.

### Switching the broker on

These are the steps of ADR-325 (amendment of 2026-12-29, #13946). They fulfil the item about the switch-on order in the list below. Every other
item of that list must hold before step 1.

- **A go** is what the owner types for the exact command shown, after the agent has shown it. A click in a menu is not a go. Steps 2, 5 and 6
  always need one. So do the two writes named in step 3 and taking a workspace off the list. One go covers one run of one command; the go for
  step 6 also covers cancelling that run. Everything else only reads, and the agent runs it without asking.
- **Switch off** means all of "The commands that turn it off", the list included. The agent has those commands ready before step 5.
- **The owner stays reachable until step 7 is done:** usually about 20 minutes, 40 with a repeat, and at worst about two and a half hours. Switching
  off needs their `yes` too. If they do not answer when a step says to switch off, the workspace has at most today's access meanwhile: start nothing
  new, keep asking, and switch off as the first act when they are back, also if a late result looks good. This does not extend the deadlines of a
  vulnerable image or an unscanned one.
- If a go is refused after the workspace was listed and nothing was flipped, take the workspace off the list again, with its own go.
- The trial and the final switch are two runs of these steps, each with its own goes. The trial ends with the full switch-off, and the final switch
  starts at step 1. A go for the trial never covers the final switch.
- An error message is not an empty answer. If a read of `gh`, the database or the logs ends with an error, run it again; if it keeps failing, the
  check has failed. The log script stops after 60 seconds: then try a later `L0`.
- No step uses SSH. Run every command from the root of a checkout of the newest `main`, in the main session. Never hand a write to a
  subagent: a hook stops only the flip there, not the list entry or the release.
- This repository is public. Keep workspace ids, repository names, member ids, notice records and the raw output of the dry run and the
  list queries out of issues, pull requests and commits.
- The release ends every customer's open session on both web hosts. Choose a quiet hour, and start only if you can finish.

Put these lines at the top of every block of steps 1 to 4; the agent's shell forgets them between calls. The id is the workspace's id. Write it and the
repositories (`owner/repo`, without `.git`) in lower case. `N` is the version of the internal notice, read from the code; stop if it is empty:

```bash
W=<workspace id>
R='{owner/repo-one,owner/repo-two}'
F=plugins/soleur/skills/flag-set-role/scripts/flip.sh
L0=$(date -u -d '7 days ago' +%FT%TZ)
N=$(sed -n 's/^export const B11_NOTICE_VERSION = "\([^"]*\)".*/\1/p' apps/web-platform/server/credential-broker/b1-notice-version.ts)
```

**1. Read production.** All of these must hold:

- **CI is green on the tip of `main`.** A release started by hand does not wait for CI, so this is the only check. Both commits must be the same,
  with `completed` and `success`. If the run is still going, wait:

  ```bash
  gh api 'repos/{owner}/{repo}/commits/main' --jq .sha
  gh run list --workflow ci.yml --branch main --event push -L 1 --json headSha,status,conclusion
  ```

- **The flag is off.** The dry run prints "Current membership of credential-broker-orgs" and changes nothing. A failed read also prints `(empty)`, so
  run it twice. Unless another workspace is on, it reads `(empty)`, and `soleur:flag-list --json` shows the role off and both Doppler values `0`:

  ```bash
  bash "$F" credential-broker prd on --org "${W:?}" --dry-run
  ```

- **The log query of step 7 works.** Run it now with the `L0` above, without the `L0=` line of step 7. The newest line of each host must have
  `status=ok` and `flagsmith_key_present=1`. It reads `flag_credential_broker=0`, or `=1` if the broker was on before and no release was made since.
  If a host has no line in 7 days, go back further. Still none: stop, because step 7 could not prove anything.
- **The workspace exists, its repository is connected, and the names are valid.** Run the read below. Expect:
  - `workspace|1|t`. The `t` means that Agent web access is on (Settings > Scope Grants);
  - `connected|t|t`. An installation of the Soleur app is stored for the workspace, and its connected repository is in `R`. With an `f`, stop: the
    owner connects the repository in Settings > Repository, or `R` is wrong and is corrected. Then this read again;
  - `repositories|t`. The names have the right form. This does not show that they exist.

  With web access off or no usable repository, the broker refuses every session, and no log says so. No `entry` line means that the workspace is not
  listed yet; if there is one, note its repositories, because step 2 replaces them. Before step 2 the `admission` lines say `workspace-not-listed`.
  That is correct.

**The read of steps 1, 3 and 4:**

```bash
doppler run -p soleur -c prd --only-secrets DATABASE_URL_POOLER -- bash -s -- "${W:?}" "${R:?}" "${N:?}" <<'SH'
set -euo pipefail
psql -X "${DATABASE_URL_POOLER:?DATABASE_URL_POOLER is not set}" -v ON_ERROR_STOP=1 -v ws="$1" -v repos="$2" -v notice="$3" -tA --single-transaction <<'SQL'
SET TRANSACTION READ ONLY;
SELECT 'workspace', count(*), coalesce(bool_and(web_egress), false) FROM public.workspaces WHERE id = :'ws'::uuid;
SELECT 'connected', coalesce(bool_and(github_installation_id IS NOT NULL), false),
       coalesce(bool_and(regexp_replace(lower(repo_url), '^https://github\.com/|(\.git)?/?$', '', 'g') = ANY (:'repos'::text[])), false)
  FROM public.workspaces WHERE id = :'ws'::uuid;
SELECT 'repositories', public.credential_broker_repos_valid(:'repos'::text[]);
SELECT 'entry', workspace_id, allowed_repositories = :'repos'::text[], allowed_repositories
  FROM public.credential_broker_b1_workspaces WHERE workspace_id = :'ws'::uuid;
SELECT 'admission', public.check_credential_broker_b1_admission(:'ws'::uuid, m.user_id, :'repos'::text[], :'notice')
  FROM public.workspace_members m WHERE m.workspace_id = :'ws'::uuid;
SQL
SH
```

**2. List the workspace. Production write: the owner's typed go.** The function replaces the workspace's repository list with `R`:

```bash
doppler run -p soleur -c prd --only-secrets DATABASE_URL_POOLER -- bash -s -- "${W:?}" "${R:?}" <<'SH'
set -euo pipefail
psql -X "${DATABASE_URL_POOLER:?DATABASE_URL_POOLER is not set}" -v ON_ERROR_STOP=1 -v ws="$1" -v repos="$2" -tA <<'SQL'
SELECT public.upsert_credential_broker_b1_workspace(:'ws'::uuid, :'repos'::text[]);
SQL
SH
```

It prints an empty line. Step 3 shows whether it worked.

**3. Read the entry back.** Run the read of step 1 again. It must again print `workspace|1|t` and `connected|t|t`, and now a line that starts with
`entry|<workspace id>|t` (`t`: the repositories are the ones in `R`) and at least one `admission` line, each with `"admit": true`. The `admission` lines
prove the members and their notices, not the repository. Otherwise do not flip:

- `non-personnel-member` or `notice-missing`: a member is not on the list of internal testers, or has no record of the current notice. The entries
  are written with `add_credential_broker_b1_personnel` and `record_credential_broker_b11_notice` (migration 202), each a production write with its
  own go, and the notice only after that person was really given it; the CLO agent rules on whether that is so. Then this step again.
- `repo-not-allowlisted`, or `entry|<workspace id>|f`: correct `R`, then step 2 again with a new go.
- `no-members`, or no `admission` line: check the id.

What cannot be put right in this session: take the workspace off the list, with its own go.

**4. Last checks, directly before the flip.** Any one that fails: do not flip.

- **The check of the internal-test list.** Run the command in `apps/web-platform/docs/migration-rollback.md`, section "Credential-broker list check
  (216)", and read its rows as described there. Every check row must end in `|0`. The exit code does not show a bad row. The release that carried 216
  is recorded on #13946 (2026-12-31, PR #15032). After a restore to a time before it, the release made for that restore counts instead.
- Step 3 again, and the two CI commands of step 1 again.
- **Nothing holds the deploy lock.** Your release would queue behind it with the flag on, for up to 120 minutes. This prints every run that has not
  ended; wait until it prints nothing but the names. A merge can start several of these by itself, so do not merge anything until step 7 is done:

  ```bash
  for w in web-platform-release apply-deploy-pipeline-fix apply-web-platform-infra git-data-cutover key-rotate web-worktree-flush workspaces-luks-cutover; do
    echo "== $w"
    gh run list --workflow "$w.yml" -L 20 --json status,event,createdAt --jq '.[] | select(.status != "completed") | [.status, .event, .createdAt] | @tsv'
  done
  ```

- **No web host pipes crash dumps** (#13946, gate B-3). First find the newest release, of a merge or started by hand, that deployed to both hosts.
  This prints when its deploy started; if it prints anything else or nothing, stop:

  ```bash
  for id in $(gh run list --workflow web-platform-release.yml --event workflow_run -L 20 --json databaseId --jq '.[].databaseId'
    gh run list --workflow web-platform-release.yml --event workflow_dispatch -L 5 --json databaseId --jq '.[].databaseId'); do
    gh api "repos/{owner}/{repo}/actions/runs/$id/jobs?per_page=100" --jq '[.jobs[]
      | select((.name=="deploy" or .name=="verify-peer-deploy") and .conclusion=="success") | .started_at] | select(length==2) | min' ||
      echo "could not read run $id"
  done | sort | tail -1
  ```

  Then read the crash-dump line of each host, with that time as `L0`:

  ```bash
  L0=<started_at of deploy>
  doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh "SELECT dt, JSONExtractString(raw,'host_name') AS host, JSONExtractString(raw,'message') AS msg FROM (SELECT dt, raw FROM remote(\$BS_TABLE) UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1) WHERE dt > parseDateTimeBestEffort('${L0:?}') AND JSONExtractString(raw,'SYSLOG_IDENTIFIER') = 'ci-deploy' AND startsWith(JSONExtractString(raw,'message'),'core_dump_posture_probe ') ORDER BY dt FORMAT JSONEachRow"
  ```

  The newest line of each host, `soleur-web-platform` and `soleur-web-2`, must be `core_dump_posture_probe status=ok`. Any other status, or no line from
  a host: stop. The line can still be from the host before this one, so also run check 2 under "While the flag is on" (step 7) with this `L0`. If it
  prints anything but a number of runs below 500 and `done`, stop as well. A printed job means a new host, which counts only after a later release.
  What cannot be put right in this session: take the workspace off the list, with its own go.

- The owner has given the go for step 6 and stays reachable.

**5. Flip. Production write: the owner types `yes` in their own terminal.** The agent prints the line and does not run it.
The line prints the exit code and the time at its end. The id in this line must be the id in the `entry` line of step 4: the script
accepts any valid id, listed or not.

```bash
cd <absolute path of the checkout> && bash <absolute path of the checkout>/plugins/soleur/skills/flag-set-role/scripts/flip.sh credential-broker prd on --org <workspace id>; echo "exit=$? at $(date -u +%FT%TZ)"
```

The owner pastes the last line, `exit=... at ...`, into the conversation. If the code is not 0, also the lines that say why, without the workspace id:
an error, or `SOLEUR_BOOTSTRAP_ABORTED stage=ack`, which means that no `yes` was given. Go on only at exit code 0; for anything else see "When the
script ends with another code". From this moment new conversations of the workspace can use the broker, also on a host that still has the old mirror.
Set `T0` to the printed time and record it on #13946.

**6. Check the workspace, then start the release at once. Production write: the go from step 4.** First run the dry run of step 1 again. The members
must be the earlier ones and exactly this workspace. If another id stands there, its sessions are refused: start no release, `prd off --org` for that
id at once, then switch off. If this workspace is missing, also after a second run, go to "When the script ends with another code". Otherwise do not
wait for a merge that is due:

```bash
runs() { gh run list --workflow web-platform-release.yml --event workflow_dispatch -L 1 --json databaseId,headSha,createdAt,status --jq '.[0] | [.databaseId, .headSha, .createdAt, .status] | @tsv'; }
echo "before: $(runs)"
gh workflow run web-platform-release.yml --ref main -f bump_type=patch
sleep 10; echo "after:  $(runs)"
```

If `after` shows the same run as `before`, the new run is not listed yet: run the first line and `runs` again, for 5 minutes at most. While the
release runs, compare `headSha` with the commit of step 4. If `main` has moved, read the CI run of `headSha` at once and every minute:

```bash
gh run list --workflow ci.yml --commit <headSha> --event push --json status,conclusion
```

If it is red, or not finished 6 minutes after the release started, the release must not go on. Read its job `migrate`, directly before any cancel:

```bash
gh api 'repos/{owner}/{repo}/actions/runs/<run-id>/jobs?per_page=100' --jq '.jobs[] | select(.name=="migrate") | [.name, .status, .started_at] | @tsv'
```

Only if it prints nothing, or the status is `queued`, `waiting` or `pending`: cancel the release (`gh run cancel <run-id>`) and switch off. With any other
status `migrate` has started and changes the production database: never cancel, but switch off at once and let the run end. A red commit that went live
that way is a normal broken `main`: fix it forward.

**7. Prove it.** First the two jobs. Both must read `success`, and `deploy` must have started after `T0`:

```bash
gh api 'repos/{owner}/{repo}/actions/runs/<run-id>/jobs?per_page=100' \
  --jq '.jobs[] | select(.name=="deploy" or .name=="verify-peer-deploy") | [.name,.status,.conclusion,.started_at] | @tsv'
```

A waiting job already has a `started_at`: `deploy` has started only when its status is `in_progress` or `completed`.

Then the line that each host logs when a deploy reads its settings. `L0` is the start time of this run's `deploy`, so that lines of an earlier run
do not count:

```bash
L0=<started_at of deploy>
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh "SELECT dt, JSONExtractString(raw,'host_name') AS host, JSONExtractString(raw,'message') AS msg FROM (SELECT dt, raw FROM remote(\$BS_TABLE) UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1) WHERE dt > parseDateTimeBestEffort('${L0:?}') AND JSONExtractString(raw,'SYSLOG_IDENTIFIER') = 'ci-deploy' AND startsWith(JSONExtractString(raw,'message'),'broker_mirror_env_check ') ORDER BY dt FORMAT JSONEachRow"
```

**The broker counts as on only when both jobs are green and both hosts,** `soleur-web-platform` and `soleur-web-2`, logged
`broker_mirror_env_check status=ok flag_credential_broker=1` after `deploy` started. `status=ok` alone proves nothing: it also stands beside `0`. A
token that a session got before the release can stay valid for up to one hour after it was issued. Record on #13946 the time, the run id and the two
lines, and nothing about the workspace.

The same release also prints the crash-dump line again. Run the crash-dump query of step 4 with the `L0` of this run. If a host reads anything but
`core_dump_posture_probe status=ok`, switch off (#13946, gate B-3). If a host has no line, do what the table below says for a missing line.
Record these lines on #13946 too.

**While the flag is on,** make two checks once a day and at the start of every session that works on the broker. Keep the `L0` of the release that proved
the broker, so that a day without a deploy still shows its line:

1. The `broker_mirror_env_check` query above and the crash-dump query of step 4, both with this `L0`. The newest lines of every web host must be
   `status=ok flag_credential_broker=1` and `core_dump_posture_probe status=ok`.
2. No web host was created or replaced since `L0`. Such a host does not log the line, and the line of the one before it can still be there. This
   must print only the number of runs and `done`. With an error message, or with 500 runs, the answer is not complete:

   ```bash
   L0=<started_at of the deploy that proved the broker>
   ids=$(gh run list --workflow apply-web-platform-infra.yml --event workflow_dispatch --created ">=$(date -u -d "${L0:?} - 1 day" +%F)" -L 500 --json databaseId --jq '.[].databaseId') &&
     echo "$(wc -w <<<"$ids") runs" && for id in $ids; do
       gh api "repos/{owner}/{repo}/actions/runs/$id/jobs?per_page=100" --paginate \
         --jq '.jobs[] | select((.name == "web_host_create" or .name == "web_host_replace") and .conclusion != "skipped" and .started_at >= "'"$L0"'") | [.name, .status, .started_at] | @tsv' || echo "could not read run $id"
     done && echo done
   ```

If a host has no line or another value, a host is new, or check 2 stays incomplete: switch off every workspace, because on such a host a failed flag
read can give the unscoped token, or a crash can write a credential to disk. A new host counts again once a later release proved it by step 7, with
its own `L0`. Two daily checks are enough for the trial only. Before the final switch, an alert must report a lost mirror by itself (#13946).

#### The first session

Step 7 proves the hosts, not that a conversation uses the broker. The owner starts a new conversation in the workspace and asks for a comment on an
existing issue or pull request of the connected repository, with a harmless text such as "Test, please ignore". Choose or create that issue before
step 5. The approval card is enough: the owner denies it, nothing is posted, and the row stays. Do not test with a push: the tool
`github_push_branch` does not go through the broker, so its card proves nothing either way. Within 15 minutes this read shows at least one row:

```bash
W=<workspace id>
T0=<the time of the flip>
doppler run -p soleur -c prd --only-secrets DATABASE_URL_POOLER -- bash -s -- "${W:?}" "${T0:?}" <<'SH'
set -euo pipefail
psql -X "${DATABASE_URL_POOLER:?DATABASE_URL_POOLER is not set}" -v ON_ERROR_STOP=1 -v ws="$1" -v t0="$2" -tA --single-transaction <<'SQL'
SET TRANSACTION READ ONLY;
SELECT 'approvals', count(*) FROM public.approval_request
  WHERE workspace_id = :'ws'::uuid AND tool_name = 'mcp__soleur_platform__credential_vend' AND created_at > :'t0'::timestamptz;
SQL
SH
```

`approvals|0`: ask what the agent said, and look for the cause; what each signal means is in [credential-broker-alerts.md](credential-broker-alerts.md).
For Better Stack, without `--since` the script reads only the last hour:

```bash
T0=<the time of the flip>
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since "${T0:?}" --grep chain-refused --grep spawn-step-failed
```

| Cause | Where it shows |
|---|---|
| Refused, with a condition or a step | Better Stack, `chain-refused` |
| The limit of simultaneous conversations | Better Stack, `spawn-step-failed`, `step` is `chain-cap` |
| The flag could not be read | Sentry, `op:flag-unreadable`, `mirror:1` |
| Web access off, or no usable repository | Not in Better Stack or Sentry: an empty search does not rule them out. Run the read of step 1 |

A refusal at the limit is expected and does not count as a failure: close another conversation that uses the broker, or wait until a slot frees (10 to
15 minutes, about 1 hour at most), then try again. Another cause that the owner can correct (web access, the repository connection): correct it and try
once more in a new conversation. Any other cause, none, or a second failure: switch off this workspace.

#### When the release does not prove it

One repeat of step 6 in total, only where the table says so, and with a new go; no go within 10 minutes: switch off. Two limits count for each run, from
its `createdAt`: `deploy` has started within 30 minutes, and `deploy` and `verify-peer-deploy` have ended within 60. Besides that, the flag stays on
unproven for at most 5 minutes until a run is listed, 10 for the go to a repeat and 15 for the logs.

| What you see | Do |
|---|---|
| A host logs `flag_credential_broker=0` or `=unset` | Switch off, then find out why the host did not get the value |
| A host logs `flag_credential_broker=other`, or `status=misconfigured` | Switch off at once. Either the value in Doppler is neither `0` nor `1`, or the host has no Flagsmith key, so its flag reads fail |
| A host logs a `core_dump_posture_probe` line that is not `status=ok` | Switch off at once, also when a job is red |
| No line from a host | Query again every 5 minutes, until 15 minutes after `verify-peer-deploy` ended. Still none: switch off. No second release for a missing line |
| `deploy` or `verify-peer-deploy` is red, or the run has ended and `deploy` was skipped because an earlier job failed | Repeat once if the log names a cause that has passed. Otherwise switch off |
| The run is not listed after 5 minutes | Switch off. Do not repeat: the first run can still appear. If it does, leave it alone |
| `deploy` is green and `verify-peer-deploy` skipped, or `deploy` or the whole run was cancelled while it waited | A newer release may have taken over; skipped is not green. If the `deploy` of a newer release started after the flip, judge that release instead, by step 7 (for the release of a merge, read its `workflow_run` run, not its `push` run). Otherwise repeat once |
| Anything else, or one of the two limits is over | Switch off. If `migrate` has started, let the run end; otherwise cancel it |

#### When the script ends with another code

Any code but 0, or none seen: treat the flag as on and start no release. Read the state: the dry run of step 1, twice if it says `(empty)`, and
`soleur:flag-list --json` for the role and both Doppler values.

- **Nothing changed:** the workspace is not a member, and both values are as they were before step 5. "Switch off" then means only: take the workspace
  off the list, with its own go. If the owner pasted `SOLEUR_BOOTSTRAP_ABORTED stage=ack`, they declined: do that now, without a second run.
- **Something changed, or the read is not clear:** "switch off" means all of it.

Unless the owner declined, the same line may run once more: correct the cause, run step 4 again in full, and ask for a new `yes`. All of that together has
10 minutes from the first exit code. At exit code 0 go on with step 6 and the new `T0`. If the time is over, step 4 fails or the script fails again:
switch off, as above.

#### If you lose your place

Read the state and go on from there; ask again for every go that was not used yet. The read of step 1 shows whether the workspace is listed. The
dry run and `soleur:flag-list --json` show the flag and the mirror. The run list of step 6 shows a release that was started, and step 7 judges it. `T0` is
on #13946; if it is not there, the `createdAt` of the run of step 6 is late enough, because that run starts only after the flip.

#### A further workspace while the broker is on

All steps, the release included, because this workspace's open sessions keep their unscoped token. In step 1 the hosts log `=1`, both Doppler values
read `1`, and the dry run lists the other workspaces but not this one. If step 1, 4 or 7 fails because of a host, switch off every workspace: that
host is wrong for all of them. That is so when its `broker_mirror_env_check` or crash-dump line is wrong or missing, and when check 2 prints anything
but a number of runs below 500 and `done`. In any other case switch off only the new one: its `prd off --org`, the checks for one workspace, then off
the list. The mirror stays `1`.

### Before the flag is ever turned on

All of these, tracked on #13946:

- critical findings and open advisories have their own routed monitor, because one that stays red emails only once: the
  route of `scheduled-egress-injector-findings` is declared by the second pull request of #14995. Still to hold: that change is applied;
- a standing red emails again: today a monitor that stays red emails once, so a red that nobody acts on goes quiet;
- together with that, a critical finding without a fix also turns the findings monitor red and falls under the 24-hour rule: the flag goes off, or
  the CTO rules in writing that the path cannot be reached;
- a person who can turn the flag off is reachable at weekends;
- done (2026-12-29): the CTO has ruled after how long without a scan the flag goes off: 72 hours, see "An image that was not scanned";
- done (2026-12-31), for the monitor `scheduled-egress-injector-watch` only: its alert route (#15034) is applied, and the daily check reads ok on the
  live pin. Read it again after each re-pin;
- a new pin is live, built from v0.66.0 or later, with everything in "What the next re-pin must carry". It comes before the legal re-check and
  the B-2 measurement, because both read the live pin;
- the legal re-check is done on the live pin;
- the B-2 measurement ran on the live digest;
- gate B-9 covers plain HTTP: the injector would dial a plain-HTTP upstream directly, past the forwarder, and only the hook refuses it;
- gate B-3 (#13946), crash dumps: every web host has a `core_dump_posture_probe status=ok` line from a deploy that started after the
  `apply-deploy-pipeline-fix.yml` run that delivered #14987 succeeded, and after that host was last created or replaced. An `ok` from an earlier
  deploy comes from the old probe and does not count. A missing line counts as not met. Step 4 of "Switching the broker on" has the read;
- the owner has decided about the old v0.56.0 copies (#14829);
- each chain has a hard memory limit, and a flood of held bodies ends that chain only (ADR-325, amendment of 2026-12-30 item 5; the pull
  request after the re-pin). Until then nothing limits how many large bodies a session holds open, and the app shares that memory.
  With it: the kill drill in the container is green (the kernel ends a chain, not the app), `memory.peak` was measured with two chains and
  their CLIs (CTO ruling), and the `chain-dead` text names several large uploads as a possible cause, says to send them one at a time and to
  check first whether an upload arrived, and no longer advises an unchanged retry (CPO ruling, both of 2026-12-30);
- the switch-on order of ADR-325 (amendment of 2026-12-29, #13946) is written here as steps with commands;
- the check of the internal-test list answers for a workspace that is not on it without reading that workspace's members, and the corrected
  public texts on the internal-test tables are live (CLO rulings of 2026-12-29 on PR #14924; LIA of PA-43, section 11). Both bind before the
  mirror reads `1` in production, so before the flip script runs.

### What the next re-pin must carry

State with PR #15033: the recipe `v0.67.0-soleur.1` is the candidate. That pull request strips `x-idempotency-key`, extends `UPSTREAM_DENY_CIDRS` and adds
some of the rows below. The pull request that moves the pin brings what is still missing and checks the whole table.

Ruled by CTO agent, 2026-12-30 (#14436), after reading upstream v0.66.0, v0.66.1 and v0.67.0. The pin stays for now: none of the three clears the
medium findings of the pin, and medium findings do not fail the check. The next recipe starts at the first of these:

- upstream publishes a release that clears them: a scan of a recipe built from it (section 1) prints `medium=0`. Take that release;
- a gating finding appears: the rebuild pull request is due by the deadline of "When to rebuild". Start at once and try in this order, each with
  the newest Go patch and base digest: the newest reviewed release, a later published release once reviewed, a reviewed later commit. Take the
  first whose scan passes (section 1) and whose `BASE_TAG` is at or above the fixed version of every published upstream advisory. Do not wait
  for a release that is not published; if one appears before the recipe merges, review it and move to it if it passes. As soon as all three fail,
  ask the CTO agent;
- a date for the first flag-on is set, dev and the B-2 measurement included. Take the newest reviewed release, even if it does not
  clear the medium findings.

In every case it is v0.66.0 or later, or a commit after it, with everything in the table below, even if a newer Go patch alone would clear the
present commit. Upstream changed behaviour that our chain can see. The re-pin pull request brings these along:

| Upstream change | What we need |
|---|---|
| #251: a CONNECT whose hook call fails gets 503 with `Retry-After`, not 403 | the probe rows `mtls-failure` and `transform-error-status` expect 503 on the CONNECT, still with no upstream request. Our own text for a dead chain explains a 503 as "does not come back in this session": add a session row in which one hook call fails while the chain stays alive. The agent gets no text that says the connection is down for the session, and the next request goes through |
| #307: bytes past `max_request_body_bytes` are sent on, no longer cut | in the probe, whose hook lets the request through, `body-cap-plus-one` expects every byte to arrive upstream. In the session, whose hook refuses, a body over the cap makes no upstream request: a REST write, GraphQL, a `git fetch` and a forwarded read, each with a declared length and chunked, and the hook's reason is `body-too-large`. The REST row proves only that nothing is sent, because its own 64 KiB cap gives the same reason; the other three prove the 3 MiB cap. Correct the texts that say the body is cut: the note of that probe row, `proto.ts`, `translate.ts`, and ADR-325 by a dated amendment |
| #333: small bodies are kept, so Go can send a request again. Over HTTP/1.1 it repeats a write only if it carries `Idempotency-Key` or `X-Idempotency-Key`; over HTTP/2 only a request the server did not process | `x-idempotency-key` joins `STRIPPED_HEADERS` with its tests (this can land earlier). A session row, because the probe's hook has its own list: a write that carries this header, to an upstream that offers only HTTP/1.1, on a connection already used once; upstream reads the whole request and closes before any reply byte: exactly one request arrives, and two when the strip is taken out. A second row, which records behaviour and has no fix to take out: upstream refuses the first HTTP/2 stream with `REFUSED_STREAM`; exactly two streams arrive, and only the second is processed |
| #333: up to 32 MiB of kept bodies in each injector | `injector-rss` also sends at least 11 writes of 3 MiB with a declared length at the same time, and upstream holds every reply until all have arrived, so that the 32 MiB limit is reached (ten fit); it and `rss-budget` are green |
| #348: a TLS server name outside the allowlist gets no certificate. The hook still sees the CONNECT, but not the request inside it | a row: the CONNECT to an allowed host gets 200, then the handshake with an outside server name fails, with no hook call for an inner request and no upstream request; the same client with an allowed name completes it. By upstream's source this refusal writes no refusal line and, at our log level, no injector line. So the CLO agent words the notice sentence of DPIA memo section 20 item 4 (d) again before the next notice version, and the pull request says whether the missing record needs a replacement |
| #348: more address ranges are denied by default | our `UPSTREAM_DENY_CIDRS` replaces that default, so nothing changes by itself: decide whether to add the new IPv6 ranges |

The whole re-pin pull request needs a CLO read before it merges, not only the server-name row: a new injector version fires trigger 1 of the PR-3e
audit and trigger 3 of the re-pin audit.

## 1. Write a recipe

1. Choose the upstream commit. It must be on upstream's `main` and come after the release tag in `BASE_TAG`. Prefer a release tag;
   take a later commit only when no release tag can reach zero gating findings. Read the diff since the current recipe's commit.
2. Copy the newest recipe to the next name and change what is needed:
   - `SOURCE_COMMIT`, `SOURCE_EPOCH` (the commit's time in seconds), `BASE_TAG`, `BASE_TAG_COMMIT`;
   - `GO_IMAGE`: the newest Go patch release, from `mirror.gcr.io/library/golang`. Resolve the digest as in
     [build-image-pin-rotation.md](build-image-pin-rotation.md);
   - `BASE_IMAGE`: `gcr.io/distroless/static-debian13:nonroot`, newest digest;
   - `BUILDKIT_IMAGE`: the BuildKit pin that the workflows use now. The publishing job refuses any other. Read it with
     `grep -m1 -o 'mirror.gcr.io/moby/buildkit[^ ]*' .github/workflows/iron-proxy-image-mirror.yml`.
3. Build it twice on your machine. Neither command needs a credential, and both refuse to run with one in the environment.
   Put the output on a disk with room, not in `/tmp`; the scanner's database alone takes about 4 GB.

   ```bash
   W="$HOME/.cache/iron-proxy-build"; mkdir -p "$W/tmp" "$W/grype-db"
   docker buildx rm ironproxy 2>/dev/null || true  # a builder left from an older recipe would switch the digest check off
   docker buildx create --name ironproxy --driver docker-container \
     --driver-opt "image=$(sed -n 's/^BUILDKIT_IMAGE=//p' apps/web-platform/infra/iron-proxy-build/<tag>.env)"
   run() { env -i PATH="$PATH" HOME="$HOME" TMPDIR="$W/tmp" GRYPE_DB_CACHE_DIR="$W/grype-db" BUILDX_BUILDER=ironproxy \
     bash scripts/iron-proxy-build.sh "$@"; }
   run --check-upstream <tag>
   run --recipe <tag> --out "$W/out"
   run --recipe <tag> --out "$W/out2" --rehearse  # other permissions and file times: the values must be the same
   run --scan <tag> --out "$W/out"
   ```

   Use the workflow's Grype version (`grep -m1 GRYPE_VERSION .github/workflows/iron-proxy-image-mirror.yml`); another one can count differently.

   For the first build, `BINARY_SHA256` and `INDEX_DIGEST` hold placeholders of the right shape. The build stops at the first value that
   differs and names the measured one, so it takes one round for the sha256 and one for the digest. Delete the output folder before
   each round. With both values in, run the plain and the `--rehearse` build again: both must succeed. A line
   `IRON_PROXY_BUILD_NOTE the running BuildKit is ...` means the digest was **not** checked: make the builder again.

   The scan needs a finished build in the same `--out` folder. It must read 0 fixable critical, 0 fixable high and 0 fixable
   unknown. If it refuses, the findings are in `$W/out/scan/report.json`; change the recipe (usually a newer commit, Go patch or base digest).
4. Set `candidate` to the new tag and open the pull request. `rehearse` in `iron-proxy-image-mirror.yml` must be green: it
   is not a required check, so read it. Merge. With no candidate, `rehearse` builds the pin's recipe instead. If it is then red at
   `stage=upstream`, read upstream's history; the pin itself is not affected.

If a build image is gone from its registry, releases are not affected, because they read the finished image. Make the
next `-soleur.N` with images that exist.

## 2. Prepare the re-pin

Open a second pull request that moves the pin, as a **draft**, before asking the owner. It changes:

- `apps/web-platform/infra/iron-proxy-image.provenance.md`: `digest`, `mirror_tag`, `binary_sha256`, and `candidate` to `none`. The old values
  go to "Previous pin". "Source" is written again, and so is the publishing record once the image is published;
- `apps/web-platform/infra/fetch-iron-proxy-binary.sh`: `IRON_PROXY_DIGEST`, `IRON_PROXY_BINARY_SHA256` and `IRON_PROXY_RECIPE`;
- `apps/web-platform/Dockerfile`: the sha256;
- `MEASURED` in `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts`, after a green measurement;
- `knowledge-base/legal/notices/injector-linked-modules-mit.md`, made again from the new binary;
- everything in the table of "What the next re-pin must carry";
- the vendored `transform.proto`: its header names the pin's commit. If upstream changed the text, its sha256 in `types.test.ts` too.

The image-pin test names every pin copy that disagrees, but it does not read the "Previous pin" rows: check those by hand, because a rollback
uses them. Read the licences again too: the source commit (`SOURCE_COMMIT`, not the tag), the base packages and the linked Go modules (dependency review, "Re-review
triggers"). The jobs `runner-build`, `premise-probe`
and `session-rows` of `egress-chain-measure.yml` must be green with no skipped row. Never arm auto-merge on it: a merge before the image is
published breaks every web-platform release.

No BuildKit rotation may merge between the publishing run and this pull request. If one must, start the next `-soleur.N`.

## 3. Publish

Naming a recipe as `candidate` lets the workflow publish it, and no job checks the following. Do not ask the owner for a go before all four hold
(rulings of the CTO and CLO agents of 2026-12-30 and 2026-12-31, #14436):

- upstream's release is at least three days old, and so is every module version that its `go.mod` changes. For `v0.67.0-soleur.1`: not before
  2027-01-02 06:31 UTC. A scan finds known faults, not a hostile release. The release's date:
  `gh release view <upstream tag> --repo paradigmxyz/iron-proxy --json publishedAt`. Upstream's `go.sum` fixes each module version's content, so
  it existed by the release (for an unreleased commit, the merge) that names it. That age covers the modules. If our recipe ever changes a
  module itself, ask the CTO agent first;
- the whole diff between the live pin's upstream release and the new one was read, and a comment on #14436 records it with both
  commits and the date. No such comment: not read. `upstream_reviewed` in the pin file is not that record;
- `rss-budget` and `injector-rss` are green in CI on the new binary, in the draft of section 2. Read `injector-rss` even when it is green:
  `liveHeapMb.whileHeld` over 120, or `collector.collections` over 500: ask the CTO agent before the go. `whileHeld` `null` or `collections` 0 means that nothing was measured: ask too. With `collectionsSinceAllArrived` 0 the
  first number is older than the full load, so a low value alone proves nothing;
- the CLO agent has read the licences of the new binary. The signature log entry is permanent, so this comes first.

**Exception, for the age only:** the flag was on when a critical or open advisory hit the live pin, and the new recipe fixes it. Take the first
upstream release or commit on `main` that carries the fix. The other three conditions stay. Record on the issue that the exception was used, with
the date and counts only; the finding's name goes in the summary to the owner. If a condition fails, the flag stays off and the target is missed.

**Unreleased commit:** its age counts from `merged_at` of the upstream pull request; without one, from when we first recorded seeing it on
`main`. Never use `SOURCE_EPOCH`.

Then check that the approval environment is protected: one reviewer, `can_admins_bypass` false, `main` only.

```bash
E=repos/jikig-ai/soleur/environments/iron-proxy-publish-approval
gh api --paginate "$E" --jq '{bypass: .can_admins_bypass, reviewers: [.protection_rules[]? | select(.type == "required_reviewers") | .reviewers[].reviewer.login]}'
gh api --paginate "$E/deployment-branch-policies" --jq '[.branch_policies[].name]'
```

Then do the deletion check, before you ask for a go and again before a re-run of `publish-ghcr`. Read the package with an organisation owner's
token (the command of case 4 in "Lost copy or tamper?"). `private`: go on. `public`: go to the last section. HTTP 404 with that token: the package
was deleted, and the engine would still push. Ask the owner why, and look on #14436 for the record. Any other answer: stop and ask the CTO agent.
A reason nobody knows counts as public (CLO ruling of 2026-12-27, #14828). A known reason other than "public" needs no ruling, but the pin's
copy is gone too: do "A lost copy of the pin" first, unless its step 5 sent you here. Record the reason, and any ruling, as in step 4 of the last section.

If the GHCR package was deleted because it was public, or nobody knows why it was deleted, a CLO ruling (L6 (b), R-L8) comes before the
go. Until then nothing is written to GHCR, by a run, a re-run or by hand.

Ask the owner with a plain summary: what is published, what can go wrong, how to undo it, the digest, the link to the green
`rehearse` run of this recipe, and the link to the measurement run of the draft with the two memory rows. The binary was started in
those runs and in local measurements, never in production. After the typed go:

```bash
gh workflow run iron-proxy-image-mirror.yml --ref main -f mode=mirror -f index_digest=sha256:<INDEX_DIGEST of the recipe>
```

The owner clicks the waiting `approve` job; the run's title shows the mode and the digest. Then `publish-ghcr`, `sign-ghcr` and
`mirror-zot` run. **The session that dispatched the run watches it to its end** and records the run id and result on #14436.

If something fails, read the line first. It starts with `IRON_PROXY_MIRROR_FAIL` or `IRON_PROXY_BUILD_FAIL` and has a `stage=` word:

```bash
gh run view <run-id> --log-failed
```

A line with `reason=identity_mismatch`, `reason=not_verified` or `already holds` always goes to "Possible tamper". For every other line,
`reason=incomplete` included, the line's own instruction wins over this table. "Re-run" means `gh run rerun <run-id> --failed`; the same go covers it,
unless the GHCR package was deleted after that go: then do not re-run, but dispatch a new `mode=mirror` run, with a new go, after the deletion check
at the start of this section. After such a deletion, also cancel every `mode=mirror` run that has not ended (`gh run cancel <run-id>`): the old go does not cover it.

| Job and stage | State at the registries | Do |
|---|---|---|
| Rejected, or no click in 48 hours | unchanged | a run still waiting: `gh run cancel <run-id>`. A new dispatch needs a new go |
| `stage=approval` with `could not be read` | unchanged | re-run |
| any other `stage=approval` | unchanged | the environment is not protected as the line says. Correct it in `apps/web-platform/infra/iron-proxy-publish-approval-environment.tf`, never by hand, and let the infra apply run. Then a new dispatch |
| `stage=candidate`: withdrawn or changed on main | unchanged, or an unsigned tag | do not re-run; a new dispatch needs a new go. A re-run of `mirror-zot` does not check this and still copies the signed image |
| `stage=upstream` with `could not read` | unchanged | re-run |
| any other `stage=upstream` | unchanged | the commit is not on upstream's `main`, or not after the base tag: do not publish; read upstream's history |
| `stage=sha256`, `stage=digest`, `stage=layout`: the build differs from the recipe | unchanged | do not re-run; find the cause. Correct the recipe, under the next tag if this one was published, and ask again |
| `stage=scan` with `status=gating` and no other word | unchanged, or an unsigned tag from an earlier attempt | do not re-run; a finding needs the next `-soleur.N` and a new go |
| `stage=scan` with any other `status=`, except those in the next row | the same | do not re-run: the scan proves nothing. Use the row of that word in "When to rebuild"; if it has none, ask the CTO agent |
| `stage=scan` with `status=scan_error` or `canary_...`; `stage=source`, `stage=build` or a download step with a network error | unchanged | re-run |
| `stage=tag ... already holds` | another image is at our tag, at the registry that the line names | nothing of ours writes other bytes there: follow "Possible tamper" |
| `stage=tag could not read`, `stage=push` | unchanged, or an unsigned tag; in `mirror-zot`, GHCR is complete | re-run |
| `sign-ghcr` at `stage=sign`, `reason=infra`, `reason=timeout` or `reason=incomplete` | GHCR holds an unsigned tag; releases refuse it | re-run |
| `mirror-zot` at `stage=bridge`, `stage=copy`, `reason=infra`, `reason=timeout` or `reason=incomplete` | GHCR is complete; zot may hold a signature without an image | re-run |
| any stage with `reason=identity_mismatch` or `reason=not_verified` | a signature that is not ours, or an old trusted root | do not re-run; follow "Possible tamper" |
| `stage=visibility` | read the line | `visibility is 'public'`: follow the last section, not the table. Any other text: follow the line, and delete nothing |
| anything else | read the line | do what it says; if it says nothing, ask the CTO agent before a re-run |

At least three hours after the run ends, check that zot kept both copies. This is read-only and needs no go:

```bash
gh workflow run iron-proxy-image-mirror.yml --ref main -f mode=verify-candidate
```

Green means `targets=2 signed=2`. Once both registries answer, a red run prints one line for each bad copy. On `stage=bridge`,
`stage=setup`, `reason=infra`, `reason=timeout` or `reason=incomplete`, dispatch it again. For any other line, use "Lost copy or tamper?".

If zot lost its copy of a published candidate, run that one job again. The run is green, so `--failed` has nothing to repeat:

```bash
job=$(gh run view <run-id> --json jobs --jq '.jobs[] | select(.name=="mirror-zot") | .databaseId')
gh run rerun --job "$job"
```

GitHub allows a re-run for 30 days after the run started. Then wait three hours and verify again.

**To withdraw a candidate**, cancel a running publish first (`gh run cancel <run-id>`), then set the row to `none` or to a newer tag in a
pull request. `publish-ghcr` and `sign-ghcr` refuse a withdrawn candidate; `mirror-zot` still copies an image that is already signed.

## 4. Move the pin

1. Rebase the re-pin pull request; every job green on the final head.
2. On the day of the merge, run the watcher on that branch: `gh workflow run scheduled-egress-injector-watch.yml --ref <branch>`.
   It must read 0 fixable critical, high and unknown. If a new CVE appeared, hold and start the next recipe the same day.
3. The owner merges by hand; an agent stops at green and reports. Watch the release, and check the injector sha256 line in its log. Then run the watcher on `main`; expect `status=ok`.

**Undo:** a pull request that goes back to the "Previous pin" rows. Nobody has tried it yet. It must meet these conditions:

- The broker flag is off. v0.56.0 has the findings that the re-pin removed, so its scan cannot pass the rule under "New pin" (in "An image
  that was not scanned"). For a later undo with the flag on, scan the previous digest on the branch first, as for any new pin (step 2).
  A pin from before upstream v0.66.0 is never live with the flag on: turn the flag off first.
- The pin and the code that came with it go back together, because v0.56.0 refuses the `require_tls` key: the pin rows, the fetch script, the
  Dockerfile, `server/egress-chain.ts`, the measure workflow, `premise-probe.mjs` and the other files under `test/infra/egress-chain/`, and the
  tests that name them. The old guard test also needs its old `upstream_repo` row, `docker.io/ironsh/iron-proxy`.
- What does not depend on the version stays: the newer checks of the guard test on the Dockerfile, the release and tracked files, and the
  BuildKit the workflows use now.
- `candidate` is `none`. Do not revert the whole pull request: that would name the image you are backing out of.
- The records stay, with a dated rollback note: the legal files, the licence notices, the publishing record, ADR-325 with the C4 model, and
  `scripts/followthroughs/injector-watch-routing-14436.sh` with its tracker.
- `release-fetch-preflight` and the three measurement jobs are green on it. The first shows that the previous image is still at GHCR; without
  it no release can be built.

After going back to v0.56.0 the watcher reads red again, because that image has the findings the re-pin removed.

## Lost copy or tamper?

Run `mode=verify` for the pin, or `mode=verify-candidate`, and read the lines of both registries. Case 1 needs a run that read the package: if no
line says `visibility=private` or `visibility is 'public'`, skip case 1. Take the **first** case that fits:

1. **A candidate that was never published:** only for `mode=verify-candidate`, and only if no `mode=mirror` run of that candidate was green and
   no line says `identity_mismatch`, `not_verified` or another digest and no line says `reads absent` (that is case 4). Nothing of this candidate is lost; this says nothing about the pin. If a line says `visibility is 'public'`, see the last
   section. Otherwise finish section 3; if `publish-ghcr` was green and GHCR reads `reason=absent`, a re-run cannot push the image
   again: dispatch a new `mode=mirror` run, with a new go, after the deletion check at the start of section 3.
2. **Possible tamper:** `reason=identity_mismatch` or `reason=not_verified` at either registry, another digest at a tag
   (`digest at ... is ...`), or `reason=unsigned` at GHCR. If the run also says `visibility is 'public'`, tell the owner, the CTO agent
   and the CLO agent both facts at once.
3. **Public:** `visibility is 'public'`. See the last section.
4. **The package cannot be read:** `stage=visibility ... reads absent`, whatever the other GHCR lines say. It is deleted, or this repository has no
   access to it. Only an organisation owner's token tells them apart, and read access to packages is enough: `gh api --paginate /orgs/jikig-ai/packages/container/iron-proxy --jq .visibility`.
   If it says `public`, go to the last section. If it says `private`, only the access is missing: do the last part of step 4 below. HTTP 404 **with that token** means that the package is
   deleted: cancel every `mode=mirror` run that has not ended (`gh run cancel <run-id>`), then go on to case 6 or 7 and read GHCR as `reason=absent`. With any other token, 404 proves nothing.
5. **No verdict yet:** `stage=bridge`, `stage=setup`, `reason=infra`, `reason=timeout`, `reason=incomplete`, or any other `stage=visibility` line.
   Run it again. `reason=incomplete` that repeats is a possible tamper; for another line that repeats, ask the CTO agent.
6. **Lost copy:** one registry has the right digest with a valid signature, and the other reads `reason=absent`; or the other is zot and
   reads `reason=unsigned` with the right digest. Zot's retention can drop a tag.
7. **Gone from both:** both read `reason=absent`. Try step 3 below first, then step 5.
8. **Any other line:** do what it says; if it says nothing, ask the CTO agent.

The steps below are written for the pin. For a published candidate, use its digest and tag instead; the pin does not move.

## A lost copy of the pin

`mode=mirror` publishes the candidate, never the pin, so no workflow run restores a lost copy of the pin. While it is missing at
GHCR, releases stop at `SOLEUR_IRON_PROXY_FETCH_FAILED stage=pull`; the running application is not affected.

1. Find out what is missing: `gh workflow run iron-proxy-image-mirror.yml --ref main -f mode=verify`, then its log.
2. **Missing at zot only:** no release and no host reads this image from zot. If the pin is one of our builds and its publishing run is
   less than 30 days old, run its `mirror-zot` job again (section 3); that job refuses a public package. Otherwise copy it from GHCR on the owner's go, with the
   bridge of step 4 and the write login that CI uses (`ZOT_PUSH_USER` and `ZOT_PUSH_TOKEN` in Doppler `soleur/prd`), the signature first:

   ```bash
   crane copy ghcr.io/jikig-ai/iron-proxy:sha256-<pin hex> 127.0.0.1:15000/jikig-ai/iron-proxy:sha256-<pin hex>
   crane copy ghcr.io/jikig-ai/iron-proxy@sha256:<pin hex> 127.0.0.1:15000/jikig-ai/iron-proxy:<mirror_tag>
   ```

3. **Deleted at GHCR within the last 30 days, but not because it was public:** GitHub can restore it.
   First find out why it was deleted: ask the owner, and look on #14436 for the record of the last section. If it was public, or nobody
   knows, go to step 4, or to step 5 if zot has no copy either. The digest and signature come back unchanged. The agent runs these on the owner's go, with a token of an organisation owner or package admin:

   ```bash
   gh api --paginate '/orgs/jikig-ai/packages/container/iron-proxy/versions?state=deleted' --jq '.[] | [.id, .name, .deleted_at] | @tsv'
   gh api -X POST /orgs/jikig-ai/packages/container/iron-proxy/versions/<id>/restore   # once for the image, once for the signature
   gh api -X POST /orgs/jikig-ai/packages/container/iron-proxy/restore                 # if the whole package was deleted
   ```

   Then read the visibility before anything else; it must be `private`. GitHub does not document which visibility a restored
   package gets. If it says `public`, go to the last section.
4. **Not restorable, or deleted because it was public or for a reason nobody knows:** copy it back from zot, on the owner's go. If it was
   public, or nobody knows why it was deleted, the CLO ruling of the last section comes first. Open the bridge on port 15000 as in
   [zot-registry-revert.md](zot-registry-revert.md), with a GHCR login that may write the package
   and a zot login that may read it (`ZOT_PULL_USER` and `ZOT_PULL_TOKEN`, same place). Copy the signature tag first:

   ```bash
   crane copy 127.0.0.1:15000/jikig-ai/iron-proxy:sha256-<pin hex> ghcr.io/jikig-ai/iron-proxy:sha256-<pin hex>
   ```

   If that created the package again, read its visibility now (the command of case 4 above). If it says `public`, copy nothing more and go to the last
   section. Only when it says `private`, copy the image:

   ```bash
   crane copy 127.0.0.1:15000/jikig-ai/iron-proxy@sha256:<pin hex> ghcr.io/jikig-ai/iron-proxy:<mirror_tag>
   ```

   Never sign by hand: only the mirror workflow's identity is accepted. For a package that was created again, the owner then gives the repository `jikig-ai/soleur` access to it (the package's
   settings, "Manage Actions access", role Write). Without that, releases and `mode=verify` cannot read it.
5. **Gone from both, and step 3 does not apply or fails:** publish the next `-soleur.N` and move the pin. If the package was public, or nobody knows why it was deleted, the CLO ruling of the last section comes first. Rebuilding the same recipe with its BuildKit gives the same digest, but its
   tag may not be reused.

After steps 2 to 4, `mode=verify` must be green. Steps 2 to 4 have not been tried on this package.

## Possible tamper

Signs: case 2 of "Lost copy or tamper?", `stage=tag ... already holds` in a publishing run, or a release that stops at
`stage=verify` or `stage=sha256`.

1. Do not re-run the release or publish anything, and delete nothing: both copies are evidence.
2. Open a security issue with the run links. Say which registry, which tag and which digest.
3. Read the line of the other registry in the same `mode=verify` run. Releases read by digest and check the signature and
   the sha256, so a moved tag alone does not change what we ship.
4. List who published: `gh api --paginate /orgs/jikig-ai/packages/container/iron-proxy/versions` gives times and digests; compare them with the
   workflow's runs. A branch's own copy of a workflow can push an **unsigned** image to our tag without the approval (ADR-325,
   amendment of 2026-12-27); nothing accepts it, but it blocks the tag.
   At zot, only a holder of the push login can write (`ZOT_PUSH_USER` in Doppler `soleur/prd`, which CI uses): list the runs that used it.
5. The CTO agent decides how to continue. If a binary that is live is in doubt, turn the broker flag off first (above).

## The GHCR package reads public

The engine stops with `stage=visibility` and the words `visibility is 'public'`, or the watcher's `VISIBILITY` line says `public` for
`package=jikig-ai/iron-proxy`, or the command of case 4 in "Lost copy or tamper?" answers `public`. This section is about that package only.
Any other `stage=visibility` line alone proves nothing about this:
follow the line, and delete nothing.

A public package cannot be made private again, so it has to be deleted. That is the owner's decision. It also removes the pin's copy, and
releases stop until that is back.

1. Run `mode=verify`, and `mode=verify-candidate` too if a candidate is published. They stay red, and still print `IRON_PROXY_MIRROR` and
   `IRON_PROXY_MIRROR_SIGNED` lines for each good copy. If one shows a possible tamper, ask the CTO agent before step 2: the copies are
   evidence, and step 2 can overwrite one.
2. For each of these images that reads `reason=absent` or `reason=unsigned` at zot, make a copy there first, on the owner's go: the two commands
   of step 2 of "A lost copy of the pin". Then run the check again. If GHCR has no good copy either, tell the owner that releases will
   stop until step 5 there is done.
3. Cancel every `mode=mirror` run that has not ended (`gh run cancel <run-id>`). Then the owner deletes the package. If GitHub refuses, for example because of its download count, ask GitHub's support.
4. Record on #14436 that the package was deleted because it was public, or that nobody knows why it was deleted, and the time from the push to the deletion, as far as it is known. Then get a CLO ruling under L6 (b) before anything is written to GHCR again, by a run, a re-run or
   by hand ([dependency review](../../audits/2026-12-01-iron-proxy-dependency-review.md), ruling R-L8). Record the ruling on #14436 too, before that write.
5. Restore the pin, and a published candidate, with step 4 of "A lost copy of the pin", never with step 3: that could bring the public package back.
