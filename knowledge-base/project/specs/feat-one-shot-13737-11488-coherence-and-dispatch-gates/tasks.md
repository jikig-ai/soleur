# Tasks: web-host coherence gate gaps (#13737) + registry dispatch gate fail-closed arms (#11488)

Plan: knowledge-base/project/plans/2026-12-09-fix-web-host-coherence-gaps-and-registry-dispatch-fail-closed-plan.md
Rulings: knowledge-base/project/specs/feat-one-shot-13737-11488-coherence-and-dispatch-gates/decision-challenges.md (F1-F8, R1-R6)

Local tests: run ONLY the targeted suites named below. Ask the operator before starting any long local
battery (for example, scripts/test-all.sh).

## Phase 0 - Follow-up issues (before any `Closes #13737` is written)
- 0.1 File ONE follow-up issue that quotes #13737's items 6/7/8 and every T7/T9 contract limit VERBATIM. Owners: item 6 → plugins/soleur/test/cloud-init-user-data-size.test.ts; item 8 → plugins/soleur/test/web-host-escrow-preflight-census.test.ts (cross-ref #6712). Also record the R4 volume create/update residual and F7's ruled-out hard seam refusal. Milestone from knowledge-base/product/roadmap.md.
- 0.2 Comment on #6712 with the post-PR remainder (the break-glass chain for a fresh web-1) and link 0.1.
- 0.3 File the durable-watermark deferral issue. Include the rejected schedule-trigger option (R6) and the re-evaluation criterion. Ref #11488, #10205.

## Phase 1 - Part B: registry gate (RED first; its own commits)
- 1.1 Stub: add STUB_RUNLIST_RC, plus STUB_MAIN_STATUS with an exact `compare/<watermark>...main` route. STUB_WATERMARK covers NONE/empty/null/garbage. Then re-run the verdict suite, which must stay green.
- 1.2 Add rows N1/N1b/N2/N3/N3b/N4, A1-A9 (A5/A5b/A6/A7/A7b per R1), V17-V21, VS, and the diverged-without-files row. Every refusal row asserts rc=1, `unproven=` present and no `deliver=`. Run the verdict suite and record the RED count.
- 1.3 Gate: NONE-sentinel lookup; `|| rc=$?` form for every gh call; hoist INFRA/TF/VARS above the lookup; `blob_at` + `changed_by_blob <reason>` in the parent shell; behind = second compare; diverged = blob compare; unknown status = ancestry; cap text byte-identical; re-derive the timeout comment.
- 1.4 Verdict: arm on non-empty GATE_UNPROVEN, `case` on the reason, a reason-keyed REFIRE tail, per-input compare results for ancestry, the no-watermark text (safe-to-leave-red, exact re-fire line, plain-words risk), and the owner-issue post for no-watermark/watermark-unreadable (R5). Keep the generic arm.
- 1.5 Run the verdict suite (raise the floor to the measured count), apps/web-platform/infra/registry-render-delta.test.sh, scripts/lint-workflow-issue-write-scope.test.sh, and actionlint.
- 1.6 Runbook registry-host-replace-dispatch.md and the ADR-169 dated note. Re-derive every sentence against the gate body.

## Phase 2 - Part A item 3: preflight (RED first)
- 2.1 Add T10-T15, narrow T9 to the exactly-one `-u HOST_SCRIPTS_SEED_DIR` anchor, add the EMPTY fixture-literal assertion; see the new rows RED.
- 2.2 Script: record the INFRA_DIR source before the default; WANT/GOT provenance lines; e3b0 refusals (GOT check after temp cleanup); the final line states its sources (and TEST SEAM under SEED); header inputs block.
- 2.3 Workflow: the break-glass echo line, `(cd … && doppler run … tf-var -- env -u HOST_SCRIPTS_WANT_HASH -u INFRA_DIR -u HOST_SCRIPTS_SEED_DIR … bash scripts/host-image-coherence-preflight.sh)`.
- 2.4 Run tests/scripts/test-host-image-coherence-preflight.sh (T9 narrowed, green) and shellcheck.

## Phase 3 - Part A item 1: bridge apply guard
- 3.1 Workflow: the runtime `compgen -v TF_CLI_ARGS` refusal as the bridge step's first line, and a one-line comment naming the new describe.
- 3.2 terraform-target-parity.test.ts: a new describe covering the apply census (split on separators; `if !` prefixes; destroy verb), the closed flag set, the runtime-refusal pin, bounds (a)-(d), and a mutation battery M1-M10 with H1-H3.
- 3.3 Raise TEST_FLOOR to the measured `grep -cE '^\s*test\('` count. Run `bun test plugins/soleur/test/terraform-target-parity.test.ts`.

## Phase 4 - Part A items 2 and 4: docs and wording
- 4.1 fresh-host-bootstrap-recovery.md step 3 and the :latest-race paragraph (inside lint-infra-ignore; no SSH).
- 4.2 Workflow wording (web_host_key/image_tag comments and description, two error strings); rationale §web_host_key/§image_tag; web-host-birth.md header; web-host-replace.md image_tag paragraph.
- 4.3 Run `bun test plugins/soleur/test/workflow-file-size.test.ts` and lint-infra-no-human-steps on the touched runbooks. The AC-A4 git grep must print nothing.
- 4.4 Re-read model.c4/views.c4/spec.c4 and confirm no description claims the dispatcher delivers on every push.

## Phase 5 - Close-out
- 5.1 Re-point both `Tracked in #13737` header lines to the 0.1 issue number.
- 5.2 AC-B10 pre-merge check: a watermark exists, and the watermark...PR-head range touches no render input.
- 5.3 PR body: Closes #13737, Closes #11488, Ref #10205, "#13691 stays open by design", the item-1 wording statement, and a ## Changelog.
