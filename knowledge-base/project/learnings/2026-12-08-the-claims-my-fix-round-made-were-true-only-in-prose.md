---
title: The claims my fix round made were true only in prose
date: 2026-12-08
category: workflow-issues
module: infra-credentials
tags: [review, fix-round, prose-claims, runner-image, issue-dependencies, harness-dispatch]
issues: [13627, 13623, 13696, 13202]
---

# Learning: the claims my fix round made were true only in prose

## Problem

PR #13690 hardened the `infra-credentials` loader shell (#13627) and declared the isolated
`soleur-r2-account-tokens` Doppler project (#13623). The first fix round closed the panel's
findings. The second fix round then found four sentences from the first that were false:

- **"`pred_call` wraps every by-name predicate dispatch."**
  - `r2_mutant` and `r2_row` still dispatched `"$4"` and `"$1"` directly.
  - An undefined name returned rc 127, which `r2_mutant` scored as "caught".
  - So a misspelled predicate produced `[ok] ... caught by p_r2_1x`, and the suite stayed at 335/0, rc 0.
- **"The smoke job proves the string on the same runner image."**
  - The smoke job was pinned to `ubuntu-24.04`.
  - Seven loader jobs run on `ubuntu-latest`, which was already `ubuntu-26.04`. They include the release deploy and the Inngest watchdog.
- **"#13696 now gates the #13199 cutover in #13627's place."** #13199's `blocked_by` list held
  13623, 13627 and 13626, but not 13696.
- **The `action.yml` TMOUT comment described a leak** ("every value still exported, exits 0"). The
  measured pre-fix effect was a fail-closed `privileged_empty`.

## Solution

- **Dispatch:** `r2_row` and `r2_mutant` now refuse an undefined predicate with `declare -F`. A new row (HX.r2-dispatch) drives that refusal. Harness failures are no longer labelled `LOADER-LEAK`.
- **Runner images:** `shell-launch-smoke.yml` runs a matrix over `[ubuntu-24.04, ubuntu-latest]`. Row S.4 derives the label set from every workflow job that uses the loader, and requires the matrix to cover it (mutant S4.runner-labels).
- **Cutover gate:** #13696 was added to #13199's `blocked_by` list, and AC15 records the `gh api` read that checks it.
- **Trap and comment:** the EXIT trap now names the `mktemp` result (`loader_home`), never `$HOME`. The TMOUT comment now states the measured effect.

## Key Insight

A fix commit's subject is a claim about a whole class of defect, and a plan's mitigation sentence is a claim about the system. Once written, both read as settled. For each one, name the command that would disprove it and run it before pushing:

- grep every dispatch form (`"$1"`, `"$4"`), not only the variable you happened to use (`"$pred"`);
- derive the set the sentence talks about, such as the `runs-on` of every job that consumes the change;
- back a "gates" sentence with the actual link.

## Session Errors

1. **Carried over from the plan phase.** The plan was written before it was read; a Python quoting error; `lint-encryption-posture.py` sweeps the whole repo only; the Scope Check section had to be rewritten.
   - Recovery: re-read the files and re-ran the commands.
   - **Prevention:** the existing rule `hr-always-read-a-file-before-editing-it`.
2. **The loader suite hit its 900 s timeout (RC=124) while the host's load average was around 56.**
   - Recovery: re-ran with a 2400 s timeout; 335/0.
   - **Prevention:** give this suite a 2400 s budget on a shared host.
3. **The first EXIT trap removed `$HOME`.** If the HOME move were dropped, that would be the runner's own HOME. The glob guard added next still matched paths containing `/`.
   - Recovery: the trap now names the `mktemp` result (`loader_home`).
   - **Prevention:** a cleanup trap names the path it created, never an inherited variable.
4. **The census heredoc mutant changed 5 diff lines, not the 7 expected.**
   - Recovery: corrected the expectation.
   - **Prevention:** measure a mutant against a pristine copy before writing its expected line count.
5. **Hooks blocked `gh issue create` (missing milestone and label) and a full-command-line process search.**
   - Recovery: added `--milestone "Post-MVP / Later"` and the label; used `proc.sh` helpers instead.
   - **Prevention:** none needed; the hooks worked as intended.
6. **`/tmp` ran out of disk quota.**
   - Recovery: removed the downloaded artifacts.
   - **Prevention:** download CI artifacts into the scratchpad and remove them after reading.
7. **A Python heredoc with nested triple quotes failed to parse.**
   - Recovery: wrote the script to a scratch file and ran that.
   - **Prevention:** put multi-line edit scripts in a file, not an inline heredoc.
8. **The fix commit claimed `pred_call` covered every by-name dispatch, but `r2_mutant` and `r2_row` were missed.**
   - Recovery: guarded both, and added HX.r2-dispatch.
   - **Prevention:** already in the review skill ("fix the class, not the instance"). Grep every positional dispatch form, not just the variable name you used.
9. **The plan claimed the smoke job ran on the loader jobs' runner image, but `ubuntu-latest` was already 26.04.**
   - Recovery: added the matrix and a derived-label check in S.4.
   - **Prevention:** added to `plan-sharp-edges.md`: derive the image set from `runs-on`.
10. **The TMOUT comment described a leak, but the measured effect was fail-closed.**
    - Recovery: reworded the comment to the measured effect.
    - **Prevention:** a comment that states a mechanism cites the test row that measured it.
11. **ADR-241 and the plan named #13696 as the cutover gate, but the `blocked_by` link did not exist.**
    - Recovery: added the link and AC15.
    - **Prevention:** added to `plan-sharp-edges.md`: a "gates" sentence needs the link and an AC that reads it.
12. **`completion-floor.sh --phase review` reported `missing=attestation-trailers` because HEAD was the fix-round attestation commit.**
    - Recovery: checked that the full-panel trailer is at HEAD~1, and commented on #13202.
    - **Prevention:** tracked in #13202.

## Tags
category: workflow-issues
module: infra-credentials
