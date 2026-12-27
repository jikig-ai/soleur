---
title: A static read of a shell command can report evidence, never a clearance
date: 2026-12-10
category: security-issues
module: plugins/soleur/skills/review/scripts/seat-stop-classify.sh (--cred-reach)
tags: [review, seat-guard, ADR-339, credential-reach, static-analysis, fix-round, "#12867"]
issue: "#12867"
pr: "#13883"
---

# Learning: a static read of a shell command can report evidence, never a clearance

## Problem

When a review aborts because the ADR-339 credential-strip guard was not loaded, some seats may already have
run Bash commands while `GH_TOKEN` and `DOPPLER_TOKEN` were set in their environment. CTO ruling D3 had the lead
classify those transcripts with `seat-stop-classify.sh --cred-reach`, which reads only the tool_use inputs and
prints ids and verbs. In the first design it could also print `CRED_REACH none`, a clearance.

Each review round then found more command spellings that reached a credential while the classifier said `none`:
- **Round 1:** pipes, `bash -c` and wrappers.
- **Round 2:** interpreters and stdin shells.
- **Round 3:** a read-only allowlist was added. Round 4 defeated it with 17 shapes, among them sed `e`,
  `sort --compress-program`, `GIT_EXTERNAL_DIFF`, `core.fsmonitor` through `GIT_CONFIG_PARAMETERS`, and
  arithmetic expansion.
- **Round 5:** `printenv`, a bare `env`, `/proc/self/environ` and jq `$ENV`.

This is the same treadmill as [the 2026-12-08 sweep learning](2026-12-08-a-sweep-that-grows-one-pattern-per-finding-never-closes.md),
this time on the security side.

## Solution

Change the contract instead of adding patterns (CTO D3 amendment, `decision-challenges.md`):
- **No clearance line.** The classifier prints evidence (`CRED_REACH ids=… verbs=… paths=…`, including the
  `envtoken` class), `CRED_REACH not-observed bash-calls=<n>`, or `CRED_REACH unknown reason=…`.
- **Evidence** goes to the credential-reach incident procedure.
- **`not-observed` with bash-calls above 0, or `unknown`**, means reach cannot be excluded. The lead records it
  in run-health and asks the operator one rotation question. The question names only the credential variables
  that were set (names, never values) and recommends rotating, Doppler first.
- **bash-calls=0** means only Read, Grep or Glob ran. They execute no code and their paths are checked, so the
  operator is told and asked nothing.

Pattern work still matters, but only as precision: a better pattern turns "cannot exclude" into "evidence".
No pattern can ever turn a command into "safe".

## Key Insight

A static reader can prove that a command did something. It can never prove that a command did nothing,
because any command that runs code (an interpreter, a sed `e`, a git hook variable, a compression program)
can do anything. When a gate's verdict includes "clean", ask whether "clean" can be proven at all. If it
cannot, remove that verdict and send "nothing observed" down the same path as "cannot tell".

The question to ask in round 2, not round 5: "Name a command that runs arbitrary code. Can this classifier
see what that code does?" If the answer is no, the clearance output has to go.

## Session Errors

1. **proposal-queue `--queue-dir` placement, and `show` does not print `decision_rationale`.** Recovery: put the
   flag after the verb and read the rationale from frontmatter. **Prevention:** none needed (the usage line
   already says so; one-off).
2. **The technical-ruling gate rejected a row with a bracketed note after the date.** Recovery: reworded.
   **Prevention:** already enforced by `technical-ruling-gate.sh`.
3. **MD038 lint.** Recovery: fixed. **Prevention:** one-off.
4. **The seat guard was inactive at the first canary.** The plugin root loaded at session start predated #13391,
   so the canary printed and the review aborted. Recovery: `/reload-plugins`, after which the canary was denied.
   **Prevention:** this PR's preflight and canary, which run before any seat spawns.
5. **The first panel left out agent-native-reviewer**, part of the code-class baseline. Recovery: it ran over the
   whole branch in round 3, and the trailer recorded `degraded 12/13`. **Prevention:** already covered by the
   `--agents-expected` count in the trailer, which cannot read `full`.
6. **A sed edit garbled a header comment in seat-stop-classify.sh.** Recovery: fixed with Edit.
   **Prevention:** make multi-line or quoted edits with Edit, not sed (one-off).
7. **guardrails.test.sh hit its 300 s cap (rc=124) on the busy host.** Recovery: re-ran in the background,
   369/369. **Prevention:** owner decision to rely on CI's full battery while the host is busy. A timeout is
   "not measured", never a pass.
8. **A test row passed whether or not the fix was present (R-esc).** Recovery: replaced with a behaviour test.
   **Prevention:** run each new row against the pre-fix tree and see it red (done for every later round).
9. **The cred-reach classifier treadmill across four rounds.** Recovery: the evidence-only contract above.
   **Prevention:** the Key Insight question, asked when a classifier first gains a "clean" verdict.
10. **The envtoken substring match flagged GIT_AUTHOR_NAME.** Recovery: match whole `_`-separated name parts;
    rows r17h and r17i. **Prevention:** pair every new positive row with a look-alike negative row.
11. **I wrote the D3 amendment row as "Lead ruling".** Recovery: the technical-ruling gate refused it, and a CTO
    agent ruled. **Prevention:** already enforced by `technical-ruling-gate.sh`. Any technical fork goes to the
    CTO agent (`hr-technical-fork-is-not-an-operator-question`).
12. **The LUKS watch reported `LUKS_CRON_SEEN` for a TLS handshake timeout.** The loop printed `gh`'s error text as
    if it were a run. Recovery: discard `gh` stderr and act only on lines that start with `RUN `.
    **Prevention:** a poll loop treats an event as valid only when it matches a positive pattern, never when any
    output appears.
13. **ship-unpushed-commits-gate refused the read-only Review-Evidence format check while the trailer commit was
    unpushed.** Recovery: scan and push first, which left HEAD unchanged. **Prevention:** tracked on #13456
    (issuecomment-7595318950).
14. **lint-skill-body-budget.py ran without its required `--base` (rc=2).** Recovery: re-ran with
    `--base origin/main`, OK. **Prevention:** take the invocation from `scripts/test-all.sh`, not memory.
15. **Commit 8f6ee450ee landed after the owner's 5-round review cap**, so no seat read it. Recovery: its rows were
    shown red against the prior commit, and the trailer and Review-Evidence comment disclose it.
    **Prevention:** none needed; owner-authorized.

## Tags

category: security-issues
module: review seat guard / cred-reach classifier
