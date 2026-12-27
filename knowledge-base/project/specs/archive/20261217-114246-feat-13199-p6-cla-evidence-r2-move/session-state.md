# Session state — #13199 P6 review (PR #14284)

panel_sha: d7f5daa2bd574f006426ca4f00ea7bbd3ca004cf
tier: single-user incident; class: code; seats 13/13 returned (canary denied, guard active)

## Dedup ledger (round 1)

| Key | Sev | Seats | Disposition |
|---|---|---|---|
| runbook Step 2 unchained state rm | P2 | agent-native ANR-3, architecture A2 | fixed |
| runbook TF/live-test checkout + creds | P2 | ANR-2, A1 | fixed |
| runbook hold actor labels | P2 | ANR-1 | fixed |
| runbook prose-only steps | P2 | ANR-4 | fixed |
| Branch B legacy proof creds | P2 | ANR-5 | fixed (runbook precondition; READ pair validity) |
| rollback TF state restoration | P2 | A3 | fixed (state left as-is, documented) |
| rollback Lock Rule toggle before legal text published | P2 | user-impact UIR-1 | CLO ruled (b): legal-only exception PR must merge before H5; runbook + audit updated |
| nothing blocks merge before H9 | P2 | UIR-2, A6 | fixed (runbook: draft until H9; PR set to draft) |
| leak canary covers only Soleur creds | P2 | pattern PR1 | fixed |
| README token permission change undocumented | P2 | git-history GH-P2-01 | fixed |
| --cla-json overrides production ledger; prod path untested | P2 | simplicity SIM-1 | fixed |
| failed doppler activity lookup read as none | P2 | code-quality CQA-1 | fixed |
| key-set-differ untested | P2 | test-design TD-1 | fixed |
| sha256 compare masked by ETag | P2 | TD-2 | fixed |
| fake curl accepts unmodelled argv | P2 | TD-3 | fixed |
| P3 fixed inline | P3 | DIG-3, GH-P3-01, PERF-4/TD-6, F6, SIM-8, A4, ANR P3s | fixed |
| other P3 | P3 | see seat files | tracked in follow-up issue |

Fix round 1: suite 447/0; 7 mutation probes red.

## Fix round 1 verification (9 seats, range d7f5daa..30526ec) and round 2

| Key | Sev | Seats | Disposition |
|---|---|---|---|
| legal-only exception PR gate first checked at Step 5; untracked; no live check; conflict rule | P2 | UIR-5, ANR-FR1-1, arch F1 | fixed: Gate 0 / H0 before H1, #14330 filed, gh + curl checks, rebase rule |
| Branch B lacks revert of #14284 if merged | P2 | ANR-FR1-2 | fixed |
| strict-equal: last-sorted extra key / same-count swap untested | P2 | TDF-1 | fixed (CE20e, CE20f; both single-check mutants red) |
| P3s: post-write lookup message, signer_check in runbook, leak check in run_sut, refuse() positive control, guarded cp, admin-key prefix check, tfplan in /dev/shm, rc capture in TF blocks, Step 7.3/8.2/5.4 commands, audit front-matter | P3 | various | fixed |
| P3 not taken: FR1-SIM-A (kept with comment), FR1-SIM-B, FR1-SIM-C, FR1-PR2, ANR-FR1-3, GH-FR1-P3-01 | P3 | various | accepted residual |

Round 2: suite 605/0.

## Escalated rounds 2–4

- Round 2 (8 seats, 30526ec..61ec9e1): 2 P2 (draft gate ordering; Branch B revert restore) fixed in c0a074851c.
- Round 3 (6 seats, 61ec9e1..c0a0748): 0 P1/P2; P3s (Gate 0 fetch-failed, MERGED-gated branch deletes, endpoint-only keys_written) fixed in bacf70b277.
- Round 4 (5 seats, c0a0748..bacf70b): 0 P1/P2/P3 blocking. Accepted residual P3s: stale "Expected: MERGED" prose after the gated delete blocks (fails safe: reader stops); Gate 0 `git show origin/main | grep -c` self-check prints 0 on a git error (pre-merge self-check, live curl probe is the control); die line recomputes the flag sum (pinned by mutants).
- Suite: 639/0. Trailers: Reviewed-Coverage full 13/13 + 4 Reviewed-Fix-Round attestations.

## Status (2026-12-17)

status: review-complete; merge-held-at-H9
- PR #14284 is draft, auto-merge unarmed (runbook Draft gate). Merged origin/main at 0b4b2756bb (append-only compliance-posture conflict, both entries kept).
- Review-Evidence comment posted for 53002e0084; refresh it on the post-Gate-0 head before H9.
- Next: runbook `## P6:` Step 0 — Gate 0 / H0: open the legal-only exception PR (#14330), merge it via soleur:ship, confirm live; then the owner schedules the cutover window (H1–H8, several Operator-reserved holds); H9 = mark ready + soleur:ship arm; H10–H11b after merge.
