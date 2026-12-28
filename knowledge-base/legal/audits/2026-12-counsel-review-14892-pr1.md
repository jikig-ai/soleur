---
title: "Counsel review audit - #14892 PR 1 (gh 2.108.0, no gh usage data from hosted user sessions, one more refused address): CLO Counsel Review Attestation"
type: counsel-review
date: 2026-12-28
issue: 14892
pr: 14898
related: [11637, 13946, 14745]
head_read: "@HEAD@"
status: "PENDING - not signed until the CLO agent has read the final head"
disposition: "Proposed: DISCHARGED for the merge of PR #14898 once C1 to C3 are met (void if unmerged). It covers no flag-on. Internal CLO-agent attestation on draft material, not external legal advice."
brand_survival_threshold: single-user incident
in_pr_conditions:
  - "C1 - The marker under section 18 item 1 of the DPIA memo and the later_review pointer in the PR-3e audit are in the PR."
  - "C2 - The session row sdk-other-repositories passes on the final head: the request is refused and nothing of it goes upstream."
  - "C3 - FLAG_CREDENTIAL_BROKER reads 0 in dev and prd, with no Flagsmith override, at the merge."
re_evaluation_triggers: "1. A commit after the head read that forwards or gives a credential to more, adds a log field, or changes a legal statement. This file and the pointer are excepted. OR 2. FLAG_CREDENTIAL_BROKER set to anything but 0, or any Flagsmith override of credential-broker. OR 3. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel)."
---

# Counsel review audit - #14892 PR 1 (PR #14898): CLO Counsel Review Attestation

**Disclaimer.** Internal CLO-agent attestation on draft material. It is not legal advice, and no outside counsel has reviewed it. The operator retains an optional veto.

**What changes.** The image's gh goes from 2.96.0 to 2.108.0, from GitHub's release package, checked against a sha256. `buildAgentEnv` sets `GH_TELEMETRY=false`, with the broker on or off. With the broker on, the hook refuses a `GET` or `HEAD` to `/event-subscriptions` on `api.github.com`, which it forwarded without a credential before.

**In production today the broker flag is off, so that refusal does not run.** gh 2.108.0 then sends the request to GitHub itself, with the GitHub credential of the session or job if it has one. GitHub is already the recorded recipient of these sessions' gh requests.

**Text for agents.** Three commands in `server/credential-broker/vend-agent-text.ts` (broker on) and four sentences in `GH_AUTH_STATUS_GUIDANCE_DIRECTIVE` in `server/soleur-go-runner.ts` (broker on or off) say how to read output with terminal codes, and tell the agent not to run `gh event listen`. Nothing is refused less or logged more by them. A read that gh refused to print is sent once more, to the same recipient.

**Display.** The command output sent to the browser, the job output kept in Sentry and in audit issues, and the error line of the run log are now redacted with their terminal codes taken into account, so that a token behind a colour code is redacted too (`redactOutputForDisplay`). A line that cannot be judged safely is not shown, nor is the next line with text. Still shown, as before this change but for rare inputs: a secret, email address or id that a code splits, or takes the start of, and that a letter, digit or `_` touches; one behind the rest of a code whose start was cut away, or behind a name that a cut-off code broke; a value two lines or more than 256 characters below its name; and whatever the same text without codes shows. The codes themselves are dropped, so the same length limits can hold more lines of coloured output than before; recipients, limits and kinds of data are unchanged.

**Scheduled agent jobs.** gh 2.108.0 can upload an image or video with `--attach`. The command guard of the jobs that run in their own workspace refuses that flag (`argumentInjectionReason` in `server/inngest/cron-bash-allowlist-hook.mjs`). `cron-daily-triage.ts` and `cron-follow-through-monitor.ts` run without that guard, as before; their `gh issue comment` could already post a file with `--body-file`.

**Not touched:** lawful basis, consent, retention periods, the LIA, the notice `b11-v3`, register PA-43 and every published document. There is no new recipient, processor, transfer or category of data.

## 1. Trigger 2 of the PR-3e attestation

It fires on the merge of PR #14898, on "logs more" and on "changes a legal statement".

| Point | Checked against | Result |
|---|---|---|
| The address is refused, not forwarded | `neverForwards`, `forwardOr` | With the broker on, less goes to GitHub, and nothing gets the credential |
| A refusal writes a line; a forward writes none | `refuse` and `run` in `intercept.ts`; `reportVendRefusal` | One warn line per refused request, kept 90 days in Better Stack, and a debounced Sentry event |
| Fields | `VEND_AUDIT_KEYS`, `safeVendFields` | No new field. No path, repository name or user id |
| Memo section 9 | r3, r4 | Neither fires: no field is added, and the line records a refusal, not a read |
| Memo section 18 item 1 | its list of refused reads | Incomplete after the merge; the marker completes it |
| Memo section 18 item 2 | the same code | Still true: a forward writes no vend line |
| Notice sections 1.1 and 1.2 | "most other requests", "every other request", the vend audit lines | Still true; no new version |

The line serves the purpose already recorded for refusals. The non-monitoring covenant in notice section 1.3 covers it. The outcome of the PR-3e attestation is unchanged.

## 2. Other attestations

PR-3b1 trigger 2 and PR-3b2 trigger 1 do not fire: nothing is refused less or injected more, and no unlisted field is written. PR-3c trigger 1 does not fire: admission is not widened and no disclosure changes. PR-3e trigger 1 does not fire: the iron-proxy version is unchanged.

## 3. Not verified

- How often gh sends the request in a hosted session.
- Whether gh's usage data left the sandbox before this change.
- gh processes that do not take their environment from `buildAgentEnv`: the scheduled jobs under `server/inngest/functions/` (agent and script jobs), `event-ship-merge.ts` among them. They do not set `GH_TELEMETRY`, and this file claims nothing about them.

**Overall: PENDING.**
