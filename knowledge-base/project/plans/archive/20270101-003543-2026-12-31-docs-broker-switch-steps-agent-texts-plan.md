---
title: "docs(broker): switch-on and switch-off steps as commands, and the agent texts owed before the first flag-on"
type: docs
date: 2026-12-31
slug: docs-broker-switch-steps-agent-texts
branch: feat-one-shot-broker-switch-steps-agent-texts-11637
issue: 11637
refs: [11637, 13946]
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# docs(broker): switch-on and switch-off steps as commands, and the agent texts owed before the first flag-on

## Enhancement Summary

**Deepened on:** 2026-12-31. **Second round:** security, test design, observability, a second walk through the runbook, agent-native. All gates of
`soleur:deepen-plan` pass. Not run: reviewers for Rails, migrations, performance, marketing and design, and outside research, because the change has
nothing for them.

1. The runbook now proves that the workspace can be admitted, that web access is on, and that a first conversation uses the broker.
2. Every way to stop between flip and proof has a time limit and an exit; the cancel window before `migrate` is stated.
3. The texts say what to do when GitHub rejected a request or cannot be read, and suggest a new conversation only where it helps.
4. Planned tests that would have been green without the change were replaced.

New: while the flag is on, a later deploy could lose the mirror without an alert. The daily check covers the trial; an alert is owed before the final switch.

## Overview

Preparation before the credential broker is turned on for the first workspace. The runbook gets the switch-on and
switch-off orders of ADR-325 as numbered steps with commands, and the agent texts that are wrong or silent with the
broker on are corrected.

Refs: Ref #11637, Ref #13946. Never `Closes`. Draft PR #15092. Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

The flag stays off, so every changed text except two is dark at merge. The two that are live with the flag off are the `inbox_list` description and
the wording of `flag-set-role`.

## Research Insights

**Premise validation (2026-12-31).** #11637 and #13946 are open. PR #15051 is merged; its texts were read on this branch. Drafts #15033, #15082 and
#14987 are open. `collision-precheck.sh` reports those drafts and this PR only. `server/credential-broker/canonical.ts` does not exist: the file meant
is `server/approval/canonical.ts`. The handover note ("a release right after switch-off") is wrong, ADR-325 is right (ruling Q1).

**Commands checked on 2026-12-31, read-only or dry run:**

| Command | Result |
|---|---|
| The block of `migration-rollback.md`, "Credential-broker list check (216)", in production | six rows, all `\|0`; `content_sha` equals `git hash-object` of 216's file; the md5 is the one verify/216 names |
| The read block of step 1 below, with a made-up id | `workspace\|0`, `repositories\|t`, no `entry` line; 0 workspaces listed; runs as the table's owner |
| The flip script with `--dry-run`: `prd on --org`, `prd off --org`, `prd off` | exit 0 each; members `(empty)`; plan mirrors 1, then 0; both Doppler configs read 0 |
| `soleur:flag-list` as JSON | `doppler_dev` and `doppler_prd` `0`, `segments` empty; no member field exists |
| The log query of step 7 | one line from each host per deploy, now `flag_credential_broker=0 flagsmith_key_present=1` |
| The jobs query of step 7, on the last release | `deploy` and `verify-peer-deploy` with result and start time |
| `ci.yml` run list for `main` | newest commit first, with `headSha`, `status`, `conclusion` |
| The first-session read and the web access column, READ ONLY, made-up id | `approvals\|0`, `workspace\|0\|f` |
| The admission function in a READ ONLY transaction, made-up id | `{"admit": false, "condition": "workspace-not-listed"}`; no member lines |
| The notice version read with `sed` | `b11-v4` |
| Release by dispatch | inputs `bump_type` (required), `skip_deploy`, `allow_unmirrored_reason`; `deploy-channel` accepts `main` only and has no reviewer; a dispatch does not wait for CI |

Not run, because they write: the two list functions of migration 202 (their signatures and errors were read), the flip, a release dispatch.

**Findings that shape the plan:**

- A definitive "off" read ignores the mirror. At mirror 1 an unreadable read asks the store; only `workspace-not-listed` gives today's session. Nothing
  there can admit a session (`resolveBrokerPosture` in `b1-seam.ts`).
- The broker works from the flip on, also on hosts with mirror 0, because a definitive "on" read does not look at the mirror.
- Admission needs every member on the tester list with a record of the current notice. No runbook step checked that, so a flip could refuse every session
  while both hosts log mirror 1.
- `web-off` has one producer, the posture. The chain never returns it, so B1 has no second hole.
- The cap refusal is recorded as `spawn-failed`; only the log knows `chain-cap`. The paging alert matches the stage, so a new stage would silence it.
- `cap`, `denied-recently` and `pending` cannot know whether an approval was used: AP429, AP430 and AP431 are raised before `used_before` is computed.
- An `inbox_list` row about an approval has the fixed title "An action needs your approval" and an approval id. No agent tool gives the action.
- The hash key's rotation also makes the store forget used approvals (migration 214 compares hashes of consumed rows). `canonical.ts` speaks of live rows only.
- `PUSH_TOOL_MISSING["web-access-off"]` stands in the same prompt as `refusedWebOff` and advises against what that section recommends.
- `test/cc-github-read.test.ts` has the precedent for a text that follows the broker posture ("the web-access-off remedy follows the broker posture").
- `operator-ack-guard.test.sh` AC15 needs three phrases to stay in "Incident rollback": "own terminal", "Not through Claude Code's `!` prefix",
  "Flagsmith dashboard".

**Learnings applied:** every runbook sentence is a claim to run (`2026-09-20-every-defect-in-my-fix-was-a-sentence-i-could-have-run.md`); a prompt
assert reads the section's own body, not the whole prompt (`2026-11-19-a-prompt-line-is-a-claim-about-the-tool-list…`); no second copy of a guarded
command, so the 216 check is referenced, not copied (`2026-07-20-adding-a-second-copy-of-a-guarded-literal…`); a correction stands at the line a reader
acts on (`2026-11-18-a-supersession-note-on-top…`).

**Property List.** P1: an agent can switch on or off from the runbook alone and knows at each point whether the broker counts as on. P2: no production
write happens without the owner's typed go. P3: runbook and ADR say the same about a release after switch-off. P4: no prompt tells a user to try a new
conversation where that cannot help, or hides that it may. P5: the agent never spends a second attempt on a used approval without being told.
P6: comments and skill text state the rule the code has.

**Cut List.** A migration or extra read for used approvals (P5 is met by conditional wording, ruling Q5). A new refusal stage for `chain-cap` (P4 is met
by a marker, ruling Q4). A copy of the 216 command in the runbook (P1 is met by the reference). A script that runs the switch (the flip script and the
release workflow exist).

**Community and overlap check:** no registry skill covers this. No uncovered stack.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform)

No component or page changes; the second applies only through the existing vitest setup.

## Rulings

All in `knowledge-base/project/specs/feat-one-shot-broker-switch-steps-agent-texts-11637/decision-challenges.md`. Nothing is open for the owner.

## Implementation Phases

Order: a trial merge with the three drafts first and again at the end; tests first in each code phase (`cq-write-failing-tests-before`). Phases 1, 2 and 6 touch different files from 3 to 5 and can go in parallel.

### Phase 1 — Runbook `knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`

Three edits. **Do not edit** the bullet "the switch-on order of ADR-325 … is written here as steps with commands": #15033 inserts text directly above it
and a trial merge conflicted. The new section says that it fulfils the bullet. Marking the bullet done is owed after #15033 merges.

**1.1 New section, directly before `### Before the flag is ever turned on`.**

````markdown
### Switching the broker on

These are the steps of ADR-325 (amendment of 2026-12-29, #13946). They fulfil the item about the switch-on order in the list below. Every other
item of that list must hold before step 1. Rulings of the CTO agent of 2026-12-31 (PR #15092).

- **A go** is what the owner types for the exact command shown, after the agent has shown it. A click in a menu is not a go. Steps 2, 5 and 6
  always need one. So do the two writes named in step 3 and taking a workspace off the list. One go covers one run of one command; the go for
  step 6 also covers cancelling that run. Everything else only reads, and the agent runs it without asking.
- **The owner stays reachable until step 7 is done:** usually about 20 minutes, 40 with a repeat; a
  scheduled job that is running can add up to 70 minutes. Switching off needs their `yes` too. The agent has the
  commands of "The commands that turn it off" ready before step 5.
- If a go before step 5 is refused after the workspace was listed, take the workspace off the list again, with its own go.
- The trial and the final switch are two runs of these steps, each with its own goes. The trial ends with the full switch-off, and the final switch
  starts at step 1. A go for the trial never covers the final switch.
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

- **The log query of step 7 works.** Run it now with `L0` set to a time before the last deploy. Expect one line from each host with `status=ok`,
  `flag_credential_broker=0` and `flagsmith_key_present=1`. Otherwise stop: step 7 could not prove anything.
- **The workspace exists and the repository names are valid.** Expect `workspace|1|t` and `repositories|t`. The `t` after the 1 means that
  Agent web access is on (Settings > Scope Grants); with it off, the broker refuses every session, and no log says so. No `entry` line means that the
  workspace is not listed yet; if there is one, note its repositories, because step 2 replaces them.

  ```bash
  doppler run -p soleur -c prd --only-secrets DATABASE_URL_POOLER -- bash -s -- "${W:?}" "${R:?}" "${N:?}" <<'SH'
  set -euo pipefail
  psql -X "${DATABASE_URL_POOLER:?DATABASE_URL_POOLER is not set}" -v ON_ERROR_STOP=1 -v ws="$1" -v repos="$2" -v notice="$3" -tA --single-transaction <<'SQL'
  SET TRANSACTION READ ONLY;
  SELECT 'workspace', count(*), coalesce(bool_and(web_egress), false) FROM public.workspaces WHERE id = :'ws'::uuid;
  SELECT 'repositories', public.credential_broker_repos_valid(:'repos'::text[]);
  SELECT 'entry', workspace_id = :'ws'::uuid, allowed_repositories = :'repos'::text[], allowed_repositories
    FROM public.credential_broker_b1_workspaces WHERE workspace_id = :'ws'::uuid;
  SELECT 'admission', public.check_credential_broker_b1_admission(:'ws'::uuid, m.user_id, :'repos'::text[], :'notice')
    FROM public.workspace_members m WHERE m.workspace_id = :'ws'::uuid;
  SQL
  SH
  ```

  Before step 2 the `admission` lines say `workspace-not-listed`. That is correct.

**2. List the workspace. Production write: the owner's typed go.** The function replaces the workspace's repository list with `R`:

```bash
doppler run -p soleur -c prd --only-secrets DATABASE_URL_POOLER -- bash -s -- "${W:?}" "${R:?}" <<'SH'
set -euo pipefail
psql -X "${DATABASE_URL_POOLER:?DATABASE_URL_POOLER is not set}" -v ON_ERROR_STOP=1 -v ws="$1" -v repos="$2" -tA <<'SQL'
SELECT public.upsert_credential_broker_b1_workspace(:'ws'::uuid, :'repos'::text[]);
SQL
SH
```

**3. Read the entry back.** Run the last command of step 1 again. It must again print `workspace|1|t`, and now a line that starts
with `entry|t|t` (the id is the one that step 5 gives to the script, the repositories are the ones you listed) and at least one `admission` line, each
with `"admit": true`. Otherwise do not flip:

- `non-personnel-member` or `notice-missing`: a member is not on the list of internal testers, or has no record of the current notice. The entries
  are written with `add_credential_broker_b1_personnel` and `record_credential_broker_b11_notice` (migration 202), each a production write with its
  own go, and the notice only after that person was really given it; the CLO agent rules on whether that is so. Then this step again.
- `repo-not-allowlisted`, or `entry|t|f`: correct `R`, then step 2 again with a new go.
- `no-members`, or no `admission` line: check the id.

What cannot be put right in this session: take the workspace off the list, with its own go.

**4. Last checks, directly before the flip.** Any one that fails: do not flip.

- **The check of the internal-test list.** Run the command in `apps/web-platform/docs/migration-rollback.md`, section "Credential-broker list check
  (216)", and read its rows as described there. Every check row must end in `|0`. The exit code does not show a bad row.
- Step 3 again, and the two CI commands of step 1 again.
- No release is running or waiting, because yours would queue behind it with the flag on. Otherwise wait until it has ended:

  ```bash
  gh run list --workflow web-platform-release.yml -L 10 --json status,event,headSha
  ```

- The owner has given the go for step 6 and stays reachable.

**5. Flip. Production write: the owner types `yes` in their own terminal.** The agent prints the line and does not run it. The script sets the mirror
in Doppler first, then the flag. The line prints the exit code and the time at its end:

```bash
<the write line, see 1.1a of the plan>
```

Go on only at exit code 0; for anything else see "When the script ends with another code". From this moment new conversations of the workspace can use
the broker, also on a host that still has the old mirror. Set `T0` to the printed time and record it on #13946.

**6. Start the release at once. Production write: the go from step 4.** Do not wait for a merge that is due:

```bash
D0=$(date -u +%FT%TZ); echo "D0=$D0"
gh workflow run web-platform-release.yml --ref main -f bump_type=patch
gh run list --workflow web-platform-release.yml --event workflow_dispatch -L 1 --json databaseId,headSha,createdAt,status
```

If `createdAt` is earlier than `D0`, the new run is not listed yet: run only the last line again, for 5 minutes at most. Then compare `headSha` with the
commit of step 4. If `main` has moved, read the CI run of `headSha` at once and every minute. If it is red, or not finished 6 minutes after the release
started, cancel the release (`gh run cancel <run-id>`) and switch off. Its job `migrate` changes the production database: once that has started, never
cancel, but switch off at once and let the run end. A red commit that went live that way is a normal broken `main`: fix it forward.

The release comes after the flip because it also ends the sessions that started with the flag off, which keep their unscoped token until they end;
until then the workspace has at worst the access it has today.

**7. Prove it.** First the two jobs. Both must read `success`, and `deploy` must have started after `T0`:

```bash
gh api 'repos/{owner}/{repo}/actions/runs/<run-id>/jobs?per_page=100' \
  --jq '.jobs[] | select(.name=="deploy" or .name=="verify-peer-deploy") | [.name,.conclusion,.started_at] | @tsv'
```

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

While the flag is on, run this query once a day and at the start of every session that works on the broker, with `L0` set to the time of the last check.
If the newest line of a host is not `status=ok flag_credential_broker=1`, switch off every workspace: on that host a failed flag read gives the unscoped
token. This is enough for the trial only. Before the final switch, an alert must report such a line by itself (#13946).

#### The first session

Step 7 proves the hosts, not that a conversation uses the broker. The owner starts a new conversation in the workspace and asks for a push of a new
branch. The approval card is enough: the owner may deny it, the row stays. Within 15 minutes this read shows at least one row:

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

`approvals|0`: ask what the agent said, and look for the cause; what each signal means is in [credential-broker-alerts.md](../credential-broker-alerts.md).

| Cause | Where it shows |
|---|---|
| Refused, with a condition or a step | Better Stack, `scripts/betterstack-query.sh --grep chain-refused` |
| The limit of simultaneous conversations | Better Stack, `--grep spawn-step-failed`, `step` is `chain-cap` |
| The flag could not be read | Sentry, `op:flag-unreadable`, `mirror:1` |
| Web access off, or no usable repository | Not in Better Stack or Sentry: an empty search does not rule them out. Check both settings |

A cause that the owner can correct (web access, the repository connection, the limit): correct it and try once more in a new conversation. Any other
cause, none, or a second failure: switch off this workspace.

#### When the release does not prove it

One repeat of step 6 in total, only where the table says so, and with a new go; no go within 10 minutes: switch off. The flag stays on only while the
release or its one repeat runs, plus at most 5 minutes until a run is listed, 10 for the go to a repeat and 15 for the logs. **Switch off** means all of "The commands that turn it off", the list included.

| What you see | Do |
|---|---|
| A host logs `flag_credential_broker=0` or `=unset` | Switch off, then find out why the host did not get the value |
| A host logs `flag_credential_broker=other`, or `status=misconfigured` | Switch off at once. Either the value in Doppler is neither `0` nor `1`, or the host has no Flagsmith key, so its flag reads fail |
| No line from a host | Query again every 5 minutes, until 15 minutes after `verify-peer-deploy` ended. Still none: switch off. No second release for a missing line |
| `deploy` or `verify-peer-deploy` is red | Repeat once if the log names a cause that has passed. Otherwise switch off |
| The run is not listed after 5 minutes | Switch off. Do not repeat: the first run can still appear. If it does, leave it alone |
| The run has ended and `deploy` was skipped | An earlier job failed. Repeat once if the log names a cause that has passed. Otherwise switch off |
| `deploy` is green and `verify-peer-deploy` skipped, or `deploy` or the whole run was cancelled while it waited | A newer release may have taken over; skipped is not green. If the `deploy` of a newer release started after the flip, judge that release instead, by the same two jobs and two lines (for the release of a merge, read its `workflow_run` run, not its `push` run). Otherwise repeat once |

#### When the script ends with another code

Any code but 0, or none seen: treat the flag as on and start no release. Read the state: the dry run of step 1, twice if it says `(empty)`, and
`soleur:flag-list --json` for the role and both Doppler values. If the workspace is not a member and both values are as they were before step 5,
nothing changed for production: correct the cause. In either case the owner runs the same line once more, with a new `yes`. If that fails too, switch
off.

#### If you lose your place

Read the state and go on from there; ask again for every go that was not used yet. The last command of step 1 shows whether the workspace is listed. The
dry run and `soleur:flag-list --json` show the flag and the mirror. The run list of step 6 shows a release that was started, and step 7 judges it. `T0` is
on #13946; if it is not there, the `createdAt` of the run of step 6 is late enough, because that run starts only after the flip.

#### A further workspace while the broker is on

All steps, the release included, because this workspace's open sessions keep their unscoped token. In step 1 the hosts log `=1`, both Doppler values
read `1`, and the dry run lists the other workspaces but not this one. If step 7 fails because a host logs `0`, `unset`, `other` or `misconfigured`,
switch off every workspace: that host is wrong for all of them. In any other case switch off only the new one: its `prd off --org`, the checks for one
workspace, then off the list. The mirror stays `1`.
````

**1.1a The write line of step 5.** It is the printed command of `plugins/soleur/skills/flag-set-role/SKILL.md` (the block under
`<!-- operator-write-command -->`), with `<ARGS>` replaced by `credential-broker prd on --org <workspace id>`, `<WORKTREE>` replaced by the words
"absolute path of the checkout" in angle brackets, and `; echo "exit=$? at $(date -u +%FT%TZ)"` at the end. It is named here by reference: the hook
`prod-write-defer-operator-ack-script` refused a planning command that contained it, and that command was not repeated. The lead decides who writes it
into the runbook.

**1.2 Section "The commands that turn it off".**

(a) Directly under the heading:

```markdown
In this order. The writes need the owner's typed go for the exact command, and no step uses SSH:

1. The agent runs the dry run with `--org 11111111-1111-4111-8111-111111111111` and notes the members. It only reads.
2. **Production write, the owner's typed `yes`:** `prd off`, then `prd off --org` once for each member. If only one workspace leaves, only its own
   `prd off --org`.
3. The agent makes the three checks below. If only one workspace leaves, the checks for one workspace.
4. The agent reads the list and notes the repositories.
5. **Production write, the owner's typed go:** take the workspace off the list, once for each one that leaves.
6. The agent reads the list again.
```

(b) In the paragraph "**Then take each workspace off the B-1 list**", replace the last two sentences ("No release is needed. To switch on again, follow
the whole switch-on order in ADR-325 (amendment of 2026-12-29, #13946), starting with the list.") by "No release is needed, see below. To switch on
again, follow "Switching the broker on" below from step 1." After that paragraph add:

````markdown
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

**Why no release** (CTO ruling of 2026-12-31): it would end every open session on both hosts. Without it, a running host can keep the mirror at `1`
until its next deploy. Once the flag is off and the workspace is off the list, that can only refuse GitHub access, and only when Flagsmith and the
database fail together. A conversation that was on the broker gets no more GitHub access about 35 seconds after the flag reads off, and its chain ends
at its next turn; a new conversation has today's access. One case does need a release first: before anyone reverses migration 216, 203 or 202, or
truncates or rewrites `credential_broker_b1_workspaces`. The conditions are in `apps/web-platform/docs/migration-rollback.md`, "Credential-broker list
check (216)": flag off without an override, the mirror `0` in Doppler, and both hosts on a release made after that. Taking a workspace off the list as
above is not such a rewrite. While another workspace stays on the broker, none of that may be done.

**Before the database is restored to an earlier time,** turn the flag off for every workspace; if it was already restored, do that at once. A listed
workspace can then read as not listed, and a failed flag read gives the unscoped token. No release is needed first, unless the restored time is before
migration 216 was applied: then the exception above holds. Afterwards read the list, because old entries can be back, and switch on again only with all
steps.
````

**1.3 "New pin" bullet (A5).** Replace the last sentence, "A scan that reads `fix_state_unknown` does not pass, with the flag on or off; only a written
CTO ruling on that finding lifts this.", by:

```markdown
With the flag off, an undo may go live without a passing scan, also when the scan reads `fix_state_unknown`; the flag then stays off until a digest
that passed is live. In every other case a scan that reads `fix_state_unknown` does not pass: for a new pin with the flag on or off, and for an undo with
the flag on. Only a written CTO ruling on that finding lifts this.
```

### Phase 2 — Records

**2.1 ADR-325**, "Amendment — 2026-12-29 (#13946, Ref #11637)". Two dated markers, original words kept. No new amendment section: #15033 and #14987 append
at the end of the file.

After the paragraph that ends "at most one hour after issue.":

```markdown
*[2026-12-31, #13946, PR #15092: the steps with their commands are in the runbook `iron-proxy-rebuild.md`, "Switching the broker on". Ruled by CTO agent, 2026-12-31: after exit code 0, start the release by hand at once instead of waiting for one that is due. A release started by hand does not wait for CI, so the commit is checked right before the flip; if `main` has moved, the newer commit counts only when its CI run is green, otherwise the run is cancelled before `migrate` starts and the broker switched off; once `migrate` has started, only switched off. One repeat at most, with its own go and only for a named cause; otherwise switch off in full, the list included. If a newer release took over, it is judged instead, by the same two jobs and the same two log lines, if its `deploy` started after the flip. Before the flip, the admission function must also answer `admit` for every member of the workspace. While the flag is on, the two log lines are checked daily; before the final switch an alert must do that.]*
```

After the paragraph "**Switch-off order.**":

```markdown
*[2026-12-31, #13946, PR #15092: confirmed. Ruled by CTO agent, 2026-12-31: no release after switch-off, because a stale mirror can then only refuse, and only when Flagsmith and the database fail together, while a release ends every open session on both hosts. Exception: before migration 216, 203 or 202 is reversed, or `credential_broker_b1_workspaces` is truncated or rewritten, the flag must be off without an override and both hosts must run a release made after the mirror went to 0 (`migration-rollback.md`, "Credential-broker list check (216)"). Before the database is restored to an earlier time, the flag goes off for every workspace.]*
```

**2.2 `credential-broker-alerts.md`.** In "Refused pushes": "ADR-325, amendment of 2026-12-29)" becomes "ADR-325, amendment of 2026-12-29, #14893)". In the
bullet on `chain-refused`: "`flag-unreadable` (the flag read failed or fell back while the `FLAG_CREDENTIAL_BROKER` mirror reads 1)" gets, before the
closing bracket, ", and the internal-test list did not answer that the workspace is not on it".

### Phase 3 — Prompt and notice texts (B1, B3, B2 `flag-unreadable`)

**3.1 `server/cc-dispatcher.ts` (B1).**

```ts
type NoGithubAccessCause = "support" | "refused" | "unconfirmed" | "no-installation" | "unparsed" | "web-off" | "passing";
// in NO_GITHUB_ACCESS_ENDING:
  // The section `refusedWebOff` always follows and gives the cause and the next step.
  "web-off": "",
// the last arm of noGithubAccessCause:
              ? "unparsed"
              : brokerPosture.kind === "refused" && brokerPosture.stage === "web-off"
                ? "web-off"
                : "passing";
```

`support`, `refused`, `unconfirmed`, `no-installation` and `unparsed` stay ahead: turning web access on does not fix them. A repository that is not
connected keeps the Set Up Project text.

**3.2 `server/kb-sync-held-agent-line.ts` (B1, same prompt; CPO W7).** `buildPushToolMissingAgentLine(route, posture)` with `posture: CcBrokerPostureKind` (`import type` from
`./cc-github-read`), required and without a default, because a default would hide a caller that forgets it. At posture `off` the text stays byte for byte. At any other posture the route `web-access-off` gives:

```text
Agent web access is off for this workspace, and pushing a branch needs it. Tell the user that the workspace Owner can turn on Agent web access in Settings > Scope Grants and approve the push from a new conversation. Turning it on also lets agents reach the public internet, so they could send workspace data to other sites.
```

The one caller, `cc-dispatcher.ts`, passes `brokerPosture.kind`.

**3.3 `server/egress-chain.ts` and `server/credential-broker/b1-seam.ts` (B3).** A marker on the tombstone beside `repoNotConnected`, never a new stage:

```ts
// egress-chain.ts: ChainRecord, and the return type of egressChainStatus
/** Only on a `spawn-failed` refusal at the chain cap (CPO `chain-cap`): notice and prompt only. Never reported. */
chainCap?: true;
// egressChainStatus
...(r.chainCap ? { chainCap: true as const } : {})
// refuseEgressChain
notice: { repoNotConnected?: boolean; chainCap?: boolean } = {},
const marker =
  stage === "scope-empty" && notice.repoNotConnected === true ? { repoNotConnected: true as const }
  : stage === "spawn-failed" && notice.chainCap === true ? { chainCap: true as const }
  : {};
// the cap branch of spawnEgressChain
refuseEgressChain(conversationId, "spawn-failed", {}, { chainCap: true });

// b1-seam.ts, startBrokerChain: the record it already reads for the generation also gives the marker
if (!outcome.ok) {
  const at = egressChainStatus(conversationId);
  return { kind: "refused", stage: outcome.stage, generation: at?.generation ?? 0, ...(at?.chainCap ? { chainCap: true as const } : {}) };
}
```

The refused member of `BrokerChainOutcome` gets `chainCap?: true`. The comment above `refuseEgressChain` names the second marker. No text and no new test
names the number of chains: #15033 changes it.

**3.4 `server/egress-chain-notice-hook.ts` and its two callers in `cc-dispatcher.ts` (B3, B2).** Three notices and two prompt sections, built from the
existing two by splitting off their last sentences, so that the shared part has one source:

| Key | Text | Prompt section |
|---|---|---|
| `refusedChainCap` | `refused` up to "After a push, the user opens the pull request for that branch on GitHub.", then ending C | none (`null`) |
| `refusedChainCapOpen` | the same part of `refusedOpen`, then ending C | yes |
| `refusedFlagUnreadableOpen` | the same part of `refusedOpen`, then ending U | yes |

Ending C (CPO, 2026-12-30, word for word):

```text
If the user's request needs something from GitHub that your tools can't do, tell the user that Soleur has reached its limit of conversations using GitHub access at the same time, so it can't be done from this conversation right now. Suggest starting a new conversation in about 15 minutes; it may get access then. Otherwise you do not need to mention this.
```

Ending U (CPO, 2026-12-31):

```text
If the user's request needs something from GitHub that your tools can't do, tell the user that Soleur could not read this workspace's GitHub access setting when this session started, so it can't be done from this conversation right now. Suggest starting a new conversation; it may get access then, because Soleur reads the setting again. Otherwise you do not need to mention this.
```

`refused` and `refusedOpen` stay byte for byte. The two new sections have the heading and the closing "This replaces any earlier statement…" sentence of
`refusedOpen`.

`flag-unreadable` is decided before the repository and web access are looked at. A new conversation helps only when the repository is connected and
readable, has an installation, and web access is on (CPO). `publicReads` already means web access, a live plain forwarder and an installation; the
dispatcher adds the rest. In every other case today's texts stay. In `refusedNotice` (its parameter gets `chainCap?: boolean` and
`flagRetryMayHelp?: boolean`), after the fork-network line and before `if (at.publicReads)`:

```ts
if (at.stage === "spawn-failed" && at.chainCap === true) return at.publicReads ? "refusedChainCapOpen" : "refusedChainCap";
if (at.stage === "flag-unreadable" && at.publicReads && at.flagRetryMayHelp === true) return "refusedFlagUnreadableOpen";
```

`egressChainNoticeFor(s, publicReads, flagRetryMayHelp = false)` passes `chainCap: s.chainCap`. `createEgressChainNoticeHook` and `egressChainPromptSection` take
`flagRetryMayHelp?: boolean`, the section also `chainCap?: boolean`; without them the general text stays (fails safe). In `cc-dispatcher.ts`:

```ts
let refusedAtChainCap = false;
// after refusedStage = started.stage
refusedAtChainCap = started.chainCap === true;
// beside uncredentialedGithubReads; `passing` alone is also the value when no repository is connected or its read was degraded (CTO F2)
const flagRetryMayHelp = Boolean(connectedOwner && connectedRepo) && noGithubAccessCause === "passing";
// both calls get flagRetryMayHelp; the section also gets chainCap: refusedAtChainCap
```

### Phase 4 — Vend texts and the inbox tool (B2)

**4.1 `server/credential-broker/vend-agent-text.ts`.** Two constants for `cap` and `denied-recently`; `pending` has its own sentences. Every other
sentence stays byte for byte.

Push insert:

```text
If you already tried this exact push in this conversation and GitHub rejected it, its approval is used up and does not cover another attempt. Do not suggest bypassing a GitHub protection rule or allowing a blocked secret. If the cause is not fixed, tell the user what GitHub said, and stop.
```

Request insert:

```text
An approval covers one attempt. If you already made this exact request in this conversation, and GitHub answered it, or it broke off without an answer, or Soleur said that its approval was already used once, first read what is on GitHub now: if the change is there, tell the user it is already done, and stop. If GitHub rejected it with an HTTP 4xx error and the cause is not fixed, tell the user what GitHub said, and stop. If you can't tell from that read whether the change is there, tell the user to check on GitHub, because the change may already be there, and stop.
```

Place: `cap` (both limits) after "The Owner's GitHub access was not used for this {push / request}."; `denied-recently` (with and without a time) before "Ask
the user what they want instead.".

`pending`, push:

```text
An approval for this exact request is still waiting for the workspace Owner. If you already tried this exact push in this conversation and GitHub rejected it, its approval is used up and does not cover another attempt. Do not suggest bypassing a GitHub protection rule or allowing a blocked secret. If the cause is not fixed, tell the user what GitHub said and that the Owner can leave the waiting card undecided until it is fixed, and stop. Otherwise tell the user the card is waiting for the Owner and stop; do not retry in a loop. Retry the same command unchanged only after they decide. Do not amend, rebase or add commits: a new commit changes the request and needs a new approval.
```

`pending`, request:

```text
An approval for this exact request is still waiting for the workspace Owner. An approval covers one attempt. If you already made this exact request in this conversation, and GitHub answered it, or it broke off without an answer, or Soleur said that its approval was already used once, first read what is on GitHub now: if the change is there, tell the user it is already done and that the Owner can deny the waiting card, and stop. If GitHub rejected it with an HTTP 4xx error and the cause is not fixed, tell the user what GitHub said and that the Owner can leave the waiting card undecided until it is fixed, and stop. If you can't tell from that read whether the change is there, tell the user that the change may already be there and that the Owner should check on GitHub before deciding the waiting card, and stop. Otherwise tell the user the card is waiting for the Owner and stop; do not retry in a loop. Retry the same command unchanged only after they decide. Do not change the request or any file it reads: any change needs a new approval.
```

`SETTINGS_READ_FAILED` stays (CPO). The comment on `afterUsedApproval` says why these three reasons use a condition instead.

**4.2 `server/inbox-tools.ts`,** description of `inbox_list`, before "Email-derived fields":

```text
Rows with source 'approval_required' come without the action, the expiry and the Owner's decision: never guess or state them. Unless the row is archived, tell the user to open that row in the Inbox, where the approval card shows the exact action; if there are several, name each by its `created_at` time. An archived row can't be opened from the Inbox.
```

**4.3 Copy deck** `knowledge-base/product/design/approvals/credential-vend-copy-deck.md`.

- Ten new Agent rows, each directly after the row it replaces, labels with `(#11637, 2026-12-31)`: `pending, push`; `pending, request`;
  `denied-recently, push`; `denied-recently, request`; `denied-recently, time not known, push`; `denied-recently, time not known, request`;
  `cap, workspace limit (AP430), push`; `cap, workspace limit (AP430), request`; `cap, conversation limit (AP429), push`;
  `cap, conversation limit (AP429), request`.
- Six old rows get a mark at the end of the text: the two `pending` rows " Superseded by #11637 (2026-12-31): see the next row."; `denied-recently`,
  `denied-recently, time not known (…)`, `cap` and `cap, conversation limit (AP429)` " Superseded by #11637 (2026-12-31): see the next two rows."
- Three new Agent notice rows, `(#11637, 2026-12-31)`: `refused, limit of simultaneous conversations reached`, the same with `, public reads still work`,
  and `refused, GitHub access setting unread when the session started, public reads still work`.
- Two new blocks after "refused, public reads still work": `### Agent prompt: refused, limit of simultaneous conversations reached, public reads still work`
  and `### Agent prompt: refused, GitHub access setting unread when the session started, public reads still work`.
- One sign-off paragraph at the end of the sign-off list:

```text
Copywriter sign-off, 2026-12-31 (#11637): the insert for a push and the insert for a request in the Agent rows `cap` and `denied-recently`, the rows `pending, push` and `pending, request`, the two endings of the three new notices (limit of simultaneous conversations; GitHub access setting unread when the session started), the three sentences on approval rows in the `inbox_list` tool description, and the prompt line for Agent web access off with the credential broker on (8 texts: 5 as written, 3 with an edit, none refused). The four texts for `cap`, `denied-recently` and `pending` and the `inbox_list` sentences are signed in the CPO's final wording of the same day, with the edits applied. In `pending, push`, "Otherwise tell the user the card is waiting for the Owner and stop" replaces "Tell the user and stop", which no longer said what to tell the user once the insert stood before it. In the insert for a request and in `pending, request`, "If you can't tell from that read" gained "whether the change is there", because the sentence about a rejection stands between it and the read it refers to. Meaning: the CPO's rulings of 2026-12-31.
```

### Phase 5 — Tests

| File (under `apps/web-platform/`) | Change |
|---|---|
| `test/cc-dispatcher-real-factory.test.ts` | (1) The row "refused at web-off with web access off: closed" also asserts `count(prompt(), NO_ENDING + "\n\n")` is 1 (the bare `NO_ENDING` is a prefix of the old text and proves nothing) and no "a new conversation may restore access". (2) Guards that hold before and after, proven by moving the new arm first: no installation, unreadable address. (3) The push line at `web-off`: `eligible({ entitled: false })`, `mockApprovalFlag` true, `brokerRow.posture` set and reset; exactly once the text of `buildPushToolMissingAgentLine("web-access-off", "refused")`, and no "`gh` in the shell stops working". (4) `textsFor` learns the U and cap texts; two rows that expect `refusedOpen` today change: "refused at flag-unreadable (posture), web access on, installation known" and "a workspace the store admits, web access on". The second also calls the notice hook of the built options and expects the U notice, so a dispatcher that forgets the argument is red. (5) Excluded cases with today's text: unreadable address, and a held line of another cause (`webOn()`, installation known, `mockGithubApiGet` rejecting with a 404 `GitHubApiError`, as in "D40(3)"), which alone fails if the `passing` check is dropped. (6) Seven one-argument calls of the push line, `flag0Head` included, get `"off"` |
| `test/kb-sync-held-agent-line.test.ts` | the four texts at posture `off` unchanged; the W7 text as a literal at `refused` and `admitted` |
| `test/cc-dispatcher-held-line.test.ts`, `test/cc-dispatcher-gh-403-directive.test.ts` | their one-argument calls get `"off"`; no text change |
| `test/egress-chain.test.ts` | the cap row's `egressChainStatus(cid(5))` becomes `toEqual` with `chainCap: true` (`toMatchObject` cannot see it); a `spawn-failed` of another step has no marker; a forced marker on another stage is dropped |
| `test/credential-broker/b1-seam.test.ts` | the mocked `egressChainStatus` gets `chainCap`, reset in `beforeEach`; the refused outcome carries it |
| `test/egress-chain-notice-hook.test.ts` | `Status` type gets `chainCap?: true`; stage rows, three deck rows, key sets, the "forced marker" row, `flag-unreadable` with `flagRetryMayHelp`, a hook row beside "the hook passes `publicReads` on", the platform-tool sentence for the new keys |
| `test/credential-broker/vend-agent-text.test.ts` | deck table with the ten rows; six old labels move to the not-produced list with their marks; two new sections in deck order (5 becomes 7); the new open notices and sections join `OPEN_AND_LIVE`, whose rules are listed by hand; the `pending` push literal; "every wait or repeat reason ends the loop" expects "Otherwise tell the user the card is waiting for the Owner and stop; do not retry in a loop." for `pending`. The count 78 stays |
| `test/credential-broker/a1-env-parity.test.ts` | only the `it.each` "broker flag on, %s": no "a new conversation may restore access" (the other unentitled row has no installation and would prove nothing); `systemPrompt` joins the type of `queryOptions()` |
| `test/inbox-tools.test.ts` | the three sentences in the `inbox_list` description |

### Phase 6 — Comments and skill wording (B4, B5)

**6.1 Comments.** Each states the rule the code has; no code changes.

- `server/credential-broker/flag.ts`, paragraph "The mirror can REFUSE, though": after "so no unscoped session-env token is minted while the flag may be
  on" add ", unless the internal-test list itself answers that the workspace is not on it (#13946; ADR-325, amendment of 2026-12-29): that session is
  today's". The last sentence stays.
- `lib/feature-flags/server.ts`, key `credential-broker`: "refuses the session's GitHub credential (CTO R1)." becomes "refuses the session's GitHub
  credential (CTO R1), unless the internal-test list answers that the workspace is not on it (#13946; ADR-325, amendment of 2026-12-29)."
- `server/egress-chain.ts`, above `CHAIN_REFUSED_STAGES`: "failed while the env mirror is 1;" becomes "failed while the env mirror is 1, and the
  internal-test list did not answer that the workspace is not on it;".
- `server/approval/canonical.ts`: "The pepper must be stable for the life of a live row (at most 48 h); a rotation makes live approvals fail closed as
  `hash_mismatch` ("needs a new approval")." becomes "The pepper must be stable for the life of a live row (at most 48 h; a vend row 1 h); a rotation
  makes live approvals fail closed as `hash_mismatch` ("needs a new approval"). A rotation also makes the store forget used vend approvals: `used_before`
  (migration 214) compares this hash with consumed rows, so the next answer no longer says that an approval was already used (ADR-309)."

**6.2 `plugins/soleur/skills/flag-set-role/SKILL.md`** (CPO W5). No `description:` change.

(a) "When to use", after the bullet "Removing an org":

```markdown
- `credential-broker` has an order of its own, also with `--org`: do not start with a command above. To switch on,
  list the workspace and read it back, then flip, then release both web hosts. To switch off, flip first and take the
  workspace off the list last. Follow "Switching the broker on" and "The commands that turn it off" in
  `knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`.
```

(b) "Verifying a flip", rung 0: "their read-back is `flip.sh`'s own eval re-verify plus the `<flag>-orgs` segment membership in `flag-list --json`." becomes:

```markdown
their read-back is `flip.sh`'s own eval re-verify. For every
   `--org` flip, `credential-broker` included, also read the members: run the same `--org` command with
   `--dry-run` and read "Current membership of <flag>-orgs". A failed read also prints `(empty)`, so
   repeat an unexpected `(empty)`. `flag-list --json` lists no members, and it shows an empty segment as enabled.
```

(c) "Incident rollback", first bullet after the command block:

```markdown
- **`credential-broker`: one command is not enough.** `prd off` leaves every workspace listed in
  `credential-broker-orgs` on. Give the operator `credential-broker prd off` at once. Meanwhile, read the
  members; any valid id works: run the same script with
  `credential-broker prd off --org 11111111-1111-4111-8111-111111111111 --dry-run` and read "Current membership".
  A failed read also prints `(empty)`: if `soleur:flag-list --json` still shows `1` for Doppler after `prd off`,
  run it again. Then give one `credential-broker prd off --org <orgId>` for each member.
  The broker is off only when the three checks hold in "The commands that turn it off"
  (`knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`). Only then take the workspaces
  off the list. No release is needed.
```

### Phase 7 — Checks and hand-off

- Trial merge with the three drafts, in the scratch directory: `git merge-tree --write-tree HEAD <head of draft>` for each; no conflict in a shared file.
- The affected tests, `tsc --noEmit`, `lint-infra-no-human-steps.py` and `markdown-lint.sh` on the changed documents, `operator-ack-guard.test.sh`.
- Owed items (below) as a comment on #11637, counts only, no workspace data.

## Owed, not in this change

| Item | Why | Where |
|---|---|---|
| The comment above `egress_chain_flag_unreadable` in `apps/web-platform/infra/sentry/issue-alerts.tf` still says every unreadable read at mirror 1 is reported | infrastructure pause (#12867) | #11637 |
| Commands for the tester list and the notice records (`add_credential_broker_b1_personnel`, `record_credential_broker_b11_notice`) | whether a notice was given is a legal question; the runbook names the functions and their goes | #13946 |
| Mark the bullet "the switch-on order of ADR-325 …" as done | conflicts with #15033 | #13946, after #15033 merges |
| An alert when the newest `broker_mirror_env_check` of a host is not `1` while the flag is on | infrastructure pause; CTO condition for the final switch, not for the trial | #13946 |
| "Do not suggest bypassing a GitHub protection rule or allowing a blocked secret" in the push text for a used approval | same gap, outside this change (CPO); before the first flag-on | #11637 |
| The `chain-dead` text | belongs to the memory-limit pull request | #11637 |

## Files to Edit

`knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`, `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md`,
`knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`,
`knowledge-base/product/design/approvals/credential-vend-copy-deck.md`, `plugins/soleur/skills/flag-set-role/SKILL.md`, and under `apps/web-platform/`:
`server/cc-dispatcher.ts`, `server/kb-sync-held-agent-line.ts`, `server/egress-chain.ts`, `server/egress-chain-notice-hook.ts`, `server/inbox-tools.ts`,
`server/credential-broker/b1-seam.ts`, `server/credential-broker/vend-agent-text.ts`, `server/credential-broker/flag.ts`, `server/approval/canonical.ts`,
`lib/feature-flags/server.ts`, and the ten test files of phase 5.

## Files to Create

None.

## Open Code-Review Overlap

Three open scope-outs name `cc-dispatcher.ts`: #14878 (a second message during an answer), #3243 (split the file into modules), #3242 (raw tool name in an
event). **Acknowledge** all three: each is another concern, and this change adds a few lines to that file. No other planned file matches.

## Architecture Decision (ADR/C4)

### ADR

ADR-325 gets the two dated markers of phase 2.1. No new ADR: the order is unchanged; the markers settle how the release starts, how often it repeats, and
why switch-off needs none.

### C4 views

No change. Read against `model.c4`, `views.c4` and `spec.c4`: the founder's write path to Flagsmith (`founder -> flagsmith`), `webapp -> flagsmith`,
Doppler, Supabase (the list and admission function), Better Stack, GitHub Actions as the release path, `egressInjector`, `egressHook` and the dynamic view
`egressChainFlagOn` are all there and stay true. No actor, system, store or access relationship is added.

### Sequencing

None. The steps describe a later action; ADR-325 keeps its status.

## Observability

```yaml
liveness_signal:
  what: "broker_mirror_env_check per deploy and host (Better Stack); Sentry chain-refused for b1-refused, mint-failed, spawn-failed and repository-fork-network. The stages web-off, scope-empty and flag-unreadable write an info line that stays on the host; flag-unreadable has its own Sentry event"
  cadence: "per deploy; per refused session"
  alert_target: "none new; spawn-failed (the cap included) keeps paging through egress-chain-refused"
  configured_in: "apps/web-platform/server/egress-chain.ts; apps/web-platform/infra/ci-deploy.sh (unchanged)"
error_reporting:
  destination: "Sentry, unchanged: no new error path, no changed stage, tag or fingerprint"
  fail_loud: "chain-refused at spawn-failed pages as before"
failure_modes:
  - mode: "a cap refusal loses its marker, so the agent gets the general text"
    detection: "no runtime signal shows a lost marker: the tests of AC8 catch it. That a cap refusal happened shows in the container's own warn line spawn-step-failed with step chain-cap (pino, shipped by Vector journald); a start that fails before the spawn has its step in chain-refused"
    alert_route: "egress-chain-refused (existing)"
  - mode: "a host does not get mirror 1 after the switch-on release, or loses it at a later deploy"
    detection: "broker_mirror_env_check per host (Vector journald, tag ci-deploy); the value and the Flagsmith key state tell the causes apart"
    alert_route: "the runbook reads it in step 7 and once a day; an alert is owed before the final switch (#13946)"
logs:
  where: "Better Stack: container lines from warn level up, and the hosts' tag ci-deploy"
  retention: "that of the Better Stack source; no change"
discoverability_test:
  command: grep -o "chainCap: refusedAtChainCap" apps/web-platform/server/cc-dispatcher.ts
  expected_output: "chainCap: refusedAtChainCap"
```

The probe checks the wiring in the code, not telemetry: the flag is off, so no live signal exists yet.

## User-Brand Impact

- **If this lands broken, the user experiences:** a conversation in which the agent tells them to start over although nothing changes, or repeats a change
  on GitHub that is already there; and, from a wrong runbook step, a broker that is thought to be on or off when it is not.
- **If this leaks, the user's workflow is exposed via:** a flag-on workspace whose session gets the unscoped GitHub token because the list, the flag and
  the release were done in the wrong order; or a workspace id or repository name posted on a public issue.
- **What covers it:** a needless new conversation: `newConversationMayHelp` and the `web-off` cause, both tested. A repeated change: the texts for used
  approvals. A broker thought to be on or off: steps 1, 3 and 7, the daily check and the first session. A wrong workspace or repository: steps 1, 3 and
  6. A step that stops half way: the table with its last row, and "If you lose your place". The unscoped token: the order list, flip, release. Private
  data on a public issue: the ground rules of the section.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** the first switch-on puts one Owner's GitHub access behind these steps, so one wrong step is one real person's
  repositories; the flag is off, so nothing reaches a user at merge except the inbox tool's description. Each switch-on
  release also ends every customer's open session on both hosts, not only those of the listed workspace.

`soleur:engineering:review:user-impact-reviewer` runs at review.

## Risks

- **A database password in the process list.** The connection string is an argument of `psql`, as in the 216 check. Accepted: it is visible only on the
  machine that runs the command. `--only-secrets` keeps the other production secrets out of these processes.
- **Precedents.** The posture argument follows `ccGithubReadUnavailableLine`, the marker follows `repoNotConnected`, the `psql` blocks follow the 216 check.
- **The runbook is not run end to end.** Its reads were run, its writes only compared with their code. The trial is the first full run; what it teaches
  goes into the runbook before the final switch.
- **Merge order.** #15033 changes `egress-chain.ts` near the cap and the alert runbook near the cap row. The trial merge of phase 7 is repeated on the
  final head.
- **Exact order in the deck.** The section test compares the order of the prompt blocks with the code list; both change together.
- **The dispatch bypasses CI.** Step 1 and step 6 compare the commit; without that, an unproven commit could go live.

## GDPR Gate

Run on 2026-12-31 (trigger: threshold `single-user incident`). No findings: no schema, migration, vendor, auth or API change. This is not legal review;
findings are heuristic. The read steps show a workspace id and repository names; the runbook keeps both out of public records. No legal text changes, so
no CLO ruling was needed.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "A1. Write the switch-on order and the switch-off order of ADR-325 … as numbered steps with exact commands" | 1.1, 1.2 | mapped |
| 2 | "A2. What to do when a release is green but a host does not log mirror 1, when the script ends with another code, and when a release is superseded." | 1.1, the table and the part for another exit code | mapped |
| 3 | "A3. … Settle it with a CTO agent ruling, record it, and make runbook and ADR agree." | 1.2, 2.1 | mapped |
| 4 | "A4. Every production write in the steps names the owner's typed go; trial and final switch are two separate goes. No SSH in any step. Verify every command" | 1.1, 1.2, Research Insights | mapped |
| 5 | "A5. The two sentences under \"New pin\" that read as a contradiction" | 1.3 | mapped |
| 6 | "B1. `noGithubAccessCause` … Give it its own cause or leave out that ending; it must agree with the web-access section of the same prompt." | 3.1, 3.2 | mapped |
| 7 | "B2. … a used approval on the pending, denied and cap answers; an unreadable flag says that a new conversation may work; `inbox_list` says that approval rows come without their action." | 3.4, 4.1, 4.2, 4.3 | mapped |
| 8 | "B3. The CPO text for `chain-cap` exactly as given in resume.md." | 3.3, 3.4 | mapped |
| 9 | "B4. The wording of the flag-set-role skill where it disagrees with the switch orders." | 6.2 | mapped |
| 10 | "B5. Comments that still say every unreadable flag refuses …; the header of `canonical.ts`; the ADR-325 reference in credential-broker-alerts.md. The same comment in `issue-alerts.tf` … leave it out and record it as owed." | 2.2, 6.1, Owed | mapped |
| 11 | "B6. Wording goes to the CPO agent, legal questions to the CLO agent, technical forks to the CTO agent; never to the owner." | Rulings | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phases 1, 2, 3.1, 3.4, 4, 6 | asks 1–10 | asked |
| 3.2 `kb-sync-held-agent-line.ts` | "it must agree with the web-access section of the same prompt" | asked |
| 3.3 marker in `egress-chain.ts` and `b1-seam.ts` | — | inferred — justification: without it the notice cannot tell a cap refusal from another failed start, so ask 8 has no place to act (ruling Q4) |
| 1.1 admission check, "The first session", "If you lose your place", "A further workspace" | — | inferred — justification: without them the numbered steps of ask 1 can end with the broker counted as on while it refuses every session, or stop without a way on (panel findings, rulings F5, F6 and G3) |
| 2.2 second edit (the `flag-unreadable` bullet) | — | inferred — justification: the same stale statement as ask 10, in a file that ask 10 names |
| Phase 5 tests | "with its test, a1-env-parity.test.ts" | asked |
| Phase 7 trial merges | "keep edits local to the sections named above so that they merge cleanly" | asked |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `knowledge-base`, `plugins/soleur`
- Planned files: 25 | Estimated changed lines: about 700
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Domain Review

**Domains relevant:** Engineering, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO agent, 2026-12-31: six rulings before the plan, two on the finished plan and eleven on the reviewers' forks (F1 to F7, G1 to G4), all adopted. No dissent.

### Product/UX Gate

**Tier:** none (no page or component; no UI path in Files to Edit)
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo, soleur:marketing:copywriter
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

CPO: seven rulings (W1 to W7), all adopted; W7 was a condition for W1. Sign-off on the finished plan, 2026-12-31: approved with changes, all written in
(what to do after a rejection or an unclear read; ending U only where a new conversation can help). Copywriter: the final eight texts signed, three with
an edit.

Panel: TypeScript, simplicity, architecture, spec flow, CPO, CTO, an advisor consult and a pass with the catalogue of plan traps. No P0. CMO and design
were not asked: no market text and no screen.

Not adopted: the release before the flip (advisor; CTO F1); deleting the closed cap notice and the ADR's "no release" sentence in the skill
(simplicity; the CPO text was asked for in both variants, and the sentence is a CPO text).

## Acceptance Criteria

Run from the worktree root. `R=knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`, `A=apps/web-platform`.

*After the review of 2026-12-31 some texts and names below changed: `flagRetryMayHelp` is `newConversationMayHelp` and guards the cap text too, the push line
takes `brokerWebOff`, and the used-approval texts have a bracket. The rows "After the review" in `decision-challenges.md` say what and why.*

- **AC1.** The runbook has "### Switching the broker on" before "### Before the flag is ever turned on", with steps 1 to 7, the first session, the table, and the parts for another exit code, a lost place and a further workspace; step 5 holds the written-out line of 1.1a.
- **AC2.** Each production write in both sections (list entry, tester and notice entries, flip, release and its cancel, flag off, delisting) stands under words that name the owner's typed go. A read of the two sections finds no other command that writes.
- **AC3.** `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` exits 0, and neither section has an `ssh` command.
- **AC4.** Runbook and ADR-325 both say that switch-off needs no release and name the same exception; `flag-set-role` does not contradict them.
- **AC5.** "New pin" says what an undo with the flag off may do; the sentence "with the flag on or off; only a written CTO ruling" is gone.
- **AC6.** With the broker on, web access off and a healthy repository, the prompt has the unavailable section with an empty ending once, `refusedWebOff` once, and no "a new conversation may restore access". With the approval queue on, the push line is the W7 text. Reverting the new arm, or passing `"off"` from the dispatcher, turns a test red.
- **AC7.** At posture `off`, `buildPushToolMissingAgentLine` gives the four texts of the existing inline snapshot, unchanged.
- **AC8.** A cap refusal gives ending C as notice, and as prompt section where public reads work; every other `spawn-failed` keeps today's text. Ending C in the code equals its deck row and the CPO text of 2026-12-30. Its report and log fields are those the existing cap tests pin.
- **AC9.** `flag-unreadable` gives ending U only with public reads, a readable connected repository and no other cause; the excluded cases of phase 5 have a test with today's text.
- **AC10.** `cap`, `denied-recently` and `pending` equal their deck rows for a push and for a request, and no text of the broker matches the outcome words.
- **AC11.** The `inbox_list` description has the three sentences of 4.2.
- **AC12.** The four comments and the alert bullet of 2.2 and 6.1 name the not-listed exception (`canonical.ts`: the forgotten used approvals).
- **AC13.** `bash plugins/soleur/test/operator-ack-guard.test.sh` is green, and the `description:` line of `flag-set-role` is unchanged.
- **AC14.** `git diff --name-only origin/main...HEAD -- apps/web-platform/infra` prints nothing.
- **AC15.** `git merge-tree --write-tree` of the final head with each of the three drafts reports no conflict in a file that this change edits, unless `origin/main` alone already causes it.
- **AC16.** The affected vitest files and `tsc --noEmit` are green; CI's required `test` check is green on the run started when the pull request is marked ready (a draft run is red by design).
- **AC17.** The pull request says `Ref #11637` and `Ref #13946` and no closing keyword; diff and pull request hold no workspace id, person's name or email of the owner.
- **AC18.** The owed items are recorded on #11637.

## Test Scenarios

1. Broker on, web access off, repository connected, installation known: the user is told that the Owner can check the web access setting, once, and nothing in the prompt advises against it.
2. The same with no installation: the Reconnect ending, then the web-access section.
3. A conversation refused at the cap with web access on: public repositories can still be read, and the user hears about the limit and the 15 minutes.
4. A failed flag read at the start for a listed workspace with web access and a healthy repository: the user hears that a new conversation may get access. With no installation they hear only about Reconnect.
5. An approval used by a request that broke off; the same request again while a card waits: the agent reads GitHub first.
6. A dry walk through the runbook: every read command runs as printed; every write stops for a go.
