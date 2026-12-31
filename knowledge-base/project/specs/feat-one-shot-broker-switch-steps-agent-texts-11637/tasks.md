# Tasks: broker switch steps and agent texts

Ref #11637, Ref #13946. Lane: cross-domain. Exact texts: `knowledge-base/project/plans/2026-12-31-docs-broker-switch-steps-agent-texts-plan.md`.
Limits: no flip, no listing, no release, no write to production; nothing under `apps/web-platform/infra/**`; Ref, never Closes.

## 0. Before the texts

- [x] 0.1 Trial merges with #15033, #15082, #14987 on the current heads

## 1. Runbook and records (phases 1 and 2)

- [x] 1.1 New section "Switching the broker on" before "Before the flag is ever turned on"; the flip line is written by the main session (plan 1.1a)
- [x] 1.2 "The commands that turn it off": order and goes on top, list and delist commands, "Why no release"
- [x] 1.3 "New pin": the undo with the flag off
- [x] 1.4 ADR-325: two dated markers inside the amendment of 2026-12-29 (#13946), nothing at the end of the file
- [x] 1.5 `credential-broker-alerts.md`: `#14893` and the not-listed exception
- [x] 1.6 Run every read-only command of the new texts once; compare every other command with its script, function or workflow

## 2. Prompt and notice texts (phase 3), tests first

- [x] 2.1 Red: `cc-dispatcher-real-factory`, `kb-sync-held-agent-line`, `egress-chain`, `egress-chain-notice-hook`, `b1-seam`, `a1-env-parity`; every one-argument call of the push line in three test files gets `"off"`
- [x] 2.2 `cc-dispatcher.ts`: cause `web-off`; pass the posture to the push line; `chainCap` and `flagRetryMayHelp` to hook and section
- [x] 2.3 `kb-sync-held-agent-line.ts`: posture argument
- [x] 2.4 `egress-chain.ts`: `chainCap` marker, only at `spawn-failed`; `b1-seam.ts` returns it
- [x] 2.5 `egress-chain-notice-hook.ts`: three notices, two prompt sections

## 3. Vend texts and inbox tool (phase 4), tests first

- [x] 3.1 Red: `vend-agent-text`, `inbox-tools`
- [x] 3.2 `vend-agent-text.ts`: inserts in `cap` and `denied-recently`, new `pending` texts
- [x] 3.3 `inbox-tools.ts`: three sentences
- [x] 3.4 Copy deck: rows, marks, two prompt blocks, sign-off paragraph

## 4. Comments and skill wording (phase 6)

- [x] 4.1 `flag.ts`, `lib/feature-flags/server.ts`, `egress-chain.ts`, `approval/canonical.ts`
- [x] 4.2 `flag-set-role/SKILL.md`: three texts, no `description:` change

## 5. Checks (phase 7)

- [x] 5.1 Affected vitest files, `tsc --noEmit`, `operator-ack-guard.test.sh`, `lint-infra-no-human-steps.py`, `markdown-lint.sh`
- [x] 5.2 Trial merges with #15033, #15082, #14987 on the final head
- [x] 5.3 No change under `apps/web-platform/infra`; no workspace data, names or email in diff and pull request
- [ ] 5.4 Owed items recorded on #11637 and #13946 (the alert for the final switch included)
- [ ] 5.5 CI's required `test` check is green on the run started by marking the pull request ready
