# Tasks: web-host coherence gate gaps (#13737) + registry dispatch gate fail-closed arms (#11488)

Plan: knowledge-base/project/plans/2026-12-09-fix-web-host-coherence-gaps-and-registry-dispatch-fail-closed-plan.md
Rulings: knowledge-base/project/specs/feat-one-shot-13737-11488-coherence-and-dispatch-gates/decision-challenges.md (F1-F8, R1-R6)

Local tests: run ONLY the targeted suites named below. Ask the operator before starting any long local
battery (for example, scripts/test-all.sh).

## Phase 0 - Follow-up issues (before any `Closes #13737` is written)
- 0.1 File ONE follow-up issue that quotes #13737's items 6/7/8 and every T7/T9 contract limit VERBATIM. Owners: item 6 → plugins/soleur/test/cloud-init-user-data-size.test.ts; item 8 → plugins/soleur/test/web-host-escrow-preflight-census.test.ts (cross-ref #6712). Also record the R4 volume create/update residual, the S1 residuals (a TF_VAR_* value overridden by an earlier step under --preserve-env; ~/.terraformrc), and F7's ruled-out hard seam refusal. Milestone from knowledge-base/product/roadmap.md.
- 0.2 Comment on #6712 with the post-PR remainder (the break-glass chain for a fresh web-1) and link 0.1.
- 0.3 File the durable-watermark deferral issue. Include the rejected schedule-trigger option (R6) and the re-evaluation criterion. Ref #11488, #10205.

## Phase 1 - Part B: registry gate (RED first; its own commits)
- 1.1 Stub: the `run list` route runs the gate's own --jq through real jq over STUB_RUNLIST_JSON (the default is derived from STUB_WATERMARK) and refuses unmodelled argv. Add STUB_RUNLIST_RC, plus STUB_MAIN_STATUS with an exact `compare/<watermark>...refs/heads/main --jq .status` route, ordered before the generic compare case. Then re-run the verdict suite and registry-render-delta: both must stay green.
- 1.2 Add rows N1 (NONE→no-watermark), N1b/N3b (empty or null→watermark-unreadable), N2, N3, N4, A1-A9 (A1 asserts 6 blob reads; A5/A5b/A6/A7/A7b per R1), V17-V21 (each asserts its own text present), VS, and the diverged-without-files row. Every refusal row asserts rc=1, `unproven=` present and no `deliver=`. Run the verdict suite and record the RED count. Run mutants G1-G10 on a soleur-sandbox copy, after a pristine instrument control, and record the table for the PR body.
- 1.3 Gate: NONE-sentinel lookup; compare statuses validated to closed tokens (`^[a-z_]{1,32}$`, else malformed→ancestry); `|| rc=$?` form for every gh call; hoist INFRA/TF/VARS above the lookup; `blob_at` + `changed_by_blob <reason>` in the parent shell; behind = second compare against refs/heads/main; diverged = blob compare; unknown status = ancestry; cap text byte-identical; re-derive the timeout comment.
- 1.4 Verdict: arm on non-empty GATE_UNPROVEN, `case` on the reason, a reason-keyed REFIRE tail, per-input compare results for ancestry, the no-watermark text (safe-to-leave-red, exact re-fire line, plain-words risk), the owner-issue post for no-watermark/watermark-unreadable (R5), with SUMMARY_MD omitted for those two reasons; per-input tokens re-validated before printing. Keep the generic arm.
- 1.5 Run the verdict suite (raise `PASS -lt 64` to the measured count) and scripts/guard-vacuity-floor.test.sh, apps/web-platform/infra/registry-render-delta.test.sh, scripts/lint-workflow-issue-write-scope.test.sh, and actionlint.
- 1.6 Runbook registry-host-replace-dispatch.md and the ADR-169 dated note. Re-derive every sentence against the gate body.

## Phase 2 - Part A item 3: preflight (RED first)
- 2.1 Add T10-T16 (each asserting its own `die`/provenance text, not only rc; T16 = docker-path temp cleanup with TMPDIR and a stub-docker positive control). Narrow T9 to the exactly-one `-u HOST_SCRIPTS_SEED_DIR` anchor and add the EMPTY fixture-literal assertion; see the new rows RED. Raise the exact `expected=9` floor to the measured case count. Run mutants P1-P8 on a sandbox copy.
- 2.2 Script: record the INFRA_DIR source before the default; WANT/GOT provenance lines; e3b0 refusals (GOT check after temp cleanup); `printf '%q'` for paths; the final line states its sources (and TEST SEAM under SEED); header inputs block.
- 2.3 Workflow: the break-glass echo line, `(cd … && doppler run … tf-var -- env -u HOST_SCRIPTS_WANT_HASH -u INFRA_DIR -u HOST_SCRIPTS_SEED_DIR … bash scripts/host-image-coherence-preflight.sh)`.
- 2.4 Run tests/scripts/test-host-image-coherence-preflight.sh (T9 narrowed, green) and shellcheck.

## Phase 3 - Part A item 1: bridge apply guard
- 3.1 Workflow: put the runtime prelude first in the bridge step: refuse any exported TF_* name outside the allow-set (TF_VAR_* plus TF_IN_AUTOMATION), refuse Terraform's auto-loaded files in INFRA_DIR by glob, and require `git status --porcelain -- .` to be empty apart from tfplan. Add a one-line comment naming the new describe.
- 3.2 terraform-target-parity.test.ts: write one pure `bridgeApplyViolations(parsedWorkflow, tfTexts)`. The describe covers the apply census (split on separators; `if !` prefixes; destroy verb; an extractor-census row), the closed flag set, the runtime-prelude pin, and bounds (a)-(d). Mutation battery: M1-M12 and H1-H3, parsed once, deep-cloned per mutant, each asserting its own named violation; M11/M12 run the extracted prelude under bash with controls. Use plain `test(` calls, not test.each.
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
