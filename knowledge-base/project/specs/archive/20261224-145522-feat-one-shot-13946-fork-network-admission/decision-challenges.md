# Decisions: fork-network admission at the broker token mint (#13946 item 4, PR 1 of 3)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| OP-SCOPE-PRIVATE (c) check instead of measurement | operator (scope) | Settled by the founder, 2026-12-24, in session: build the admission check instead of the FR-S2 private-pair measurement. No private test repositories, no organization fork-policy change, no App install change. Private repositories that allow forking are refused as currently set; the founder accepted that. |
| CTO-MAIN admission check | technical | Ruled by CTO agent, 2026-12-24: ship the admission check, do not build the private pair; it discharges FR-S2 for State B only (Jikigai's own workspaces). Supersedes CTO-F3 of 2026-12-17 ("private measurement REQUIRED"). Residuals: objects of a deleted private fork stay readable and `forks_count` does not show them (accepted for State B, ruled on again before State C); whether `forks_count` includes private forks the App cannot see is unverified, so `allow_forking === false` is also required; at State C, customers with forkable private repositories would be refused (CPO question then). Checking SHA reachability at the hop is rejected: the core has no GitHub read, and `rest-read` accepts any tail and query. |
| T1 missing `allow_forking` | technical | Ruled by CTO agent, 2026-12-24: refuse, with no GET fallback - the mint reply and the GET carried the same four values, so a fallback would probably lack the field too, and a wrong inference shows at the first dev flag-on. Dissent: a dev session on a private repository must happen before any prd flag-on. |
| T2 refusal reasons | technical | Ruled by CTO agent, 2026-12-24: two reasons, `repository-fork-network` and `repository-fork-fields-missing`, and no new log field - "missing" covers an absent or wrong-typed value, `private` included, and wins when both occur, because it is the one that pages. |
| T3 chain stage | technical | Ruled by CTO agent, 2026-12-24: one new non-paging stage `repository-fork-network` with its own notice; the missing-field reason stays on `mint-failed` and pages - a stable policy refusal must not page per session. Dissent: a notice-only marker is smaller, but it pages every time. |
| T4 checked once per mint | technical | Ruled by CTO agent, 2026-12-24: accept and record for State B - the chain mints once and revokes at dispose, so exposure ends within about 1 hour. Dissent: reopen before any state beyond B. |
| T5 schema and position | technical | Ruled by CTO agent, 2026-12-24: optional unknown fields with strict compares, and the check runs last, after `permission-excess` - a non-paging refusal must not hide a permission excess. |
| T6 prompt section | technical | Ruled by CTO agent, 2026-12-24: for the new stage only, the prompt's "GitHub access unavailable" section uses the notice text - an agent told not to run the commands never triggers the notice. Dissent: the agent may read the text twice, which is harmless. |
| T7 comment in `issue-alerts.tf` | technical | Ruled by CTO agent, 2026-12-24: leave the file untouched - its comment stays true, and an edit starts a production apply of the whole Sentry root. Dissent: the comment's stage list is incomplete until the next real edit. |
| CLO-Q1 trigger paths | technical | Ruled by CLO agent, 2026-12-24: `server/github-app.ts` is outside the pr3b2 and pr3c trigger lists. |
| CLO-Q2 attestations | operator (legal-risk) | Ruled by CLO agent, 2026-12-24: neither attestation re-opens, because the change refuses more, injects nothing new and emits no unlisted field. A diff-level confirmation on the reviewed head is due before the PR is marked ready; see below. No operator decision is open (CLO Q5). |
| CLO-Q3 legal documents | operator (legal-risk) | Ruled by CLO agent, 2026-12-24: no legal document changes and no notice version bump; every line stays true. Add the condition to DPIA memo section 15 item 10 at its next amendment, tracked on #13946. **Superseded 2026-12-24:** the B-11 notice (s.1.1, s.1.4) needs correcting, and DPIA memo section 15 item 10 needs amending, both before any flag-on; see the CLO result below. |
| CLO-L9b | operator (legal-risk) | Ruled by CLO agent, 2026-12-24: "CLO L9b screened the private-pair measurement only (PASS WITH CONDITIONS); the founder decided on 2026-12-24 not to run it, so that screen lapses unused, does not cover the fork-network admission check, and must be redone before any private-pair run; FR-S2 for private repositories is closed by decision and control, not by measurement." No committed copy of the L9b result was found; the source is the 2026-12-24 session. |
| CPO sign-off | operator (brand) | Ruled by CPO agent, 2026-12-24: signed off at plan time for State B only, and rules again before State C. Conditions: state the threshold and failure in the plan; a missing or malformed field refuses and revokes; record the deleted-fork residual and never claim fork content is unreachable; #13946 item 4 stays open until the CLO confirms on the diff. |
| CPO-TEXT `refusedForkNetwork` | taste | Ruled by CPO agent, 2026-12-24: the text in the plan's Design section, byte for byte, for both uses. "Fork" stays undefined; the copywriter had suggested defining it. |
| REVIEW-1 merge the missing-field reason into `malformed-reply` (simplicity review) | technical | Ruled by CTO agent, 2026-12-24: keep `repository-fork-fields-missing` as its own reason, do not merge it into `malformed-reply` - both page as `mint-failed`, and the `reason` in the "Scoped installation token readback refused" warn line is the only signal that tells an operator GitHub's fork fields changed rather than the reply being broken. Dissent: merging is smaller and equally safe, since both refuse and revoke. |
| REVIEW-2 measure a private repository before the code; carry the repository and condition in the refusal (advisor consult) | technical | Ruled by CTO agent, 2026-12-24: ship without a private measurement, keep the blocking #13946 line (tightened), and keep the repository and failing condition out of the refusal - a wrong inference about `allow_forking` can only refuse, never admit, and the flag is off, so a pre-ship measurement protects nobody. Tightened line: the dev session uses an App installation that already exists, on a repository confirmed private, not a fork, with zero forks and forking off, evidenced by the "Minted scoped installation token" log line; if dev has no such installation (unverified), the line stays unmet, the prd flag stays off, and it returns to the CTO. Dissent: an operator must check three repository settings by hand to learn which condition refused. |
| REVIEW-3 "only in a new conversation" was false | taste | Ruled by CPO agent, 2026-12-24: the sentence ends "and not in this session; a new conversation picks up the change", because an idle conversation starts a new session and mints again. |
| REVIEW-4 sessions without the broker (architecture review) | technical | Ruled by CTO agent, 2026-12-24: the sixth ADR residual plus the runbook warning is enough, and this PR must not change the fallback - with the flag off, `cc-dispatcher.ts` mints today's unscoped token for every session, so changing that would alter live behaviour for all users, and an unreadable flag already refuses once the environment mirror is 1. Dissent: flag-off stays a real bypass that only a document guards, so rule again before State C. |
| REVIEW-5 notice text (review UI-1, AN-3, AN-4, AN-5) | taste | Ruled by CPO agent, 2026-12-24: CPO-TEXT amended on all four dissents (read tools dropped, missing push tool disclosed before work starts, "from this conversation right now", who can change the setting and the personal-account caveat); REVIEW-3 stands. Dissent against my own ruling: the notice no longer shares the siblings' platform-tools sentence, so it can drift from them, and an early "can't be pushed" may put a user off work that is still useful unpushed. |

**Planner dispositions the CTO rulings replaced** (restored from `8aebf89d77`; the rulings above stand):

- REVIEW-1: "Not adopted: T2 ruled two reasons, and the `reason` value is the only signal that separates a changed fork field from any other bad reply."
- REVIEW-2: "Not adopted. The founder ruled out private test repositories and any install change, so the check happens in the first dev flag-on session, a blocking line on #13946. The CPO and CLO rulings keep the repository out of the text, the log and Sentry."
- REVIEW-4: "Adopted as a sixth ADR residual: with the flag off, or unreadable while its mirror is 0, a session gets today's unscoped token without this check. That fallback is an earlier CTO ruling (R1) and does not change here. The runbook will say not to use flag-off as a remedy for a fork refusal."

## CLO diff-level confirmation, due before the PR is marked ready

1. Every existing readback refusal is unchanged. The new check covers every repository in the reply. Missing visibility counts as not public, and missing fork fields refuse.
2. Each new refusal revokes the token and never falls back to an unscoped one.
3. The mint log carries only `{installationId, reason}`. The Sentry event carries only tag `stage` and `extra: {conversationId}`.
4. The notice is constant and names no repository or person. It does not say that forks exist, because the check also refuses when forking is only allowed.
5. `b1-seam.ts` changes in comments only. `issue-alerts.tf` is untouched and the alert filter stays `mint-failed,spawn-failed`.
6. `resolveBrokerPosture`, the permission map, migration 202, `B11_NOTICE_VERSION`, `docs/legal/` and `knowledge-base/legal/` are untouched. The flag reads 0 in dev and prd.

**Notes for the confirmation (review, 2026-12-24).** On point 1: a public repository passes even when its fork fields are missing, so "missing fork fields refuse" holds for every repository that is not explicitly public. On point 6: Flagsmith decides whether the broker is on; `FLAG_CREDENTIAL_BROKER` is only its mirror, so both are read.

**Result (CLO, 2026-12-24, at `945490be51`): confirmed with conditions.** Internal sign-off, not external counsel.

1. Confirmed with a correction: read "every repository not explicitly public". A public repository that passes without its fork fields is acceptable, because only a literal `private: false` passes and the token exposes nothing there that is not already public.
2. Confirmed with a correction: the revoke is tried once and not waited for. There is no fallback to an unscoped token.
3. Confirmed with a correction: the Sentry event also carries constant `feature`, `op` and fingerprint. No unlisted data field.
4. Confirmed.
5. Confirmed.
6. Confirmed by diff. The lead read the flag: `credential-broker` is off in Flagsmith and the mirror reads 0 in dev and prd.

Neither attestation re-opens, and no legal document changes in this PR. **The CLO corrects their earlier ruling that every line of the legal documents stays true:** the B-11 internal notice (s.1.1, s.1.4) says allowlisted private repositories can be read with the token, which will be false for those this check refuses.

Conditions:

- Before ready: this result is recorded, with the correction above.
- Before the merge: the #13946 text says FR-S2 closes only once the check is live in production, and carries the notice correction as a line that blocks any flag-on.
- Before any flag-on, dev included: the notice is corrected before anyone receives `b11-v1` (if someone already has, the CLO rules on a new version), DPIA memo section 15 item 10 is amended, and the check is live. Before prd: one admitted private dev session.

These record edits need no new confirmation. A further server change does.

**Second confirmation (CLO, 2026-12-24, at `577a8e7812`).** The one server change after `945490be51` moves an expression in `cc-dispatcher.ts` into the call that uses it: confirmed, no behaviour or text changes. The #13946 text meets the merge condition. The CLO asked for the two record corrections made above: the CLO-Q3 row, and "legal documents" where this section said "attestations".
