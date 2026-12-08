# Tasks: feat-one-shot-13134-remove-v0415-shim

Plan: `knowledge-base/project/plans/2026-12-08-chore-remove-v0415-zot-recovery-shim-plan.md` · Issue: #13134 ·
Draft PR: #13708 · Lane: cross-domain (no spec.md; default) · Threshold: none

## Phase 1 - RED

- [x] 1.1 Replace T7 in `tests/scripts/test-host-image-coherence-preflight.sh` with T7 (whole-line `#` strip; exact
  collapsed definition followed by `}`; templatefile arg followed by `tunnel_token =`; absent identifiers; cloud-init
  checks), T8 (real preflight, strict PATH-stub terraform with hash and log paths baked in, exits 64 on any other
  argv/stdin, logs `$PWD`; run under `env -u HOST_SCRIPTS_WANT_HASH -u TF_VAR_image_name`), T9 (`:(glob)` sweep over
  .github/apps/scripts after joining continued lines; per job exactly one `<<<` console line and exactly one non-echo
  console line; job-key regex `^  [A-Za-z0-9_-]+:`) and the case-count floor (9)
  Superseded by the plan's "Review amendment" sections (T7 line-exact, T9 per-job wiring, no sweep).
- [x] 1.2 Run the suite on the unedited tree; record T7/T8/T9 RED with each failure's detail (T8 on stub exit 64, T9 on
  content), T1-T6 green

## Phase 2 - GREEN (hand revert)

- [x] 2.1 Assert no live input carries `bc3e411c3c3a` beyond the lines being removed
- [x] 2.2 `server.tf`: delete lines 381-407 (blank line, shim comment block, three locals); templatefile arg back to
  `local.host_scripts_content_hash`
- [x] 2.3 `host-image-coherence-preflight.sh`: header, doc, step-2 comment, console call (drop `-var`), messages
- [x] 2.4 `apply-web-platform-infra.yml`: `image_tag` description, crane hint (`:<vX.Y.Z>`, ruling F1), :795 hint,
  :4867/:5284 hints, both preflight steps (comments, console, empty-WANT error); keep plan/apply `-var image_name`
- [x] 2.5 Runbook `cloudflare-account-migration.md`: step-4 dispatch `-f image_tag=<vX.Y.Z>`, dated history note,
  step-5 bullets marked done (ruling F2)
- [ ] 2.6 (affected gate rc 6, budget-deferred; CI authoritative) Suite 9/9; shellcheck, actionlint,
  terraform fmt/validate, lint-orphan-test-suites,
  lint-infra-no-human-steps `--changed --base origin/main`, test-all `--affected`
- [x] 2.7 Run mutation rows 1, 2, 2b, 2c, 2d, 3-7 and harness rows H1-H6 by hand; record results

## Phase 3 - Merge gates

- [x] 3.1 Value check on scratch copies under `$HOME/.cache/soleur-tfval-13134`: main `local.host_scripts_boot_hash`
  (default image) == branch `local.host_scripts_content_hash`; branch with the v0.415.0 digest gives the same value
- [x] 3.2 No diff basename appears in the literal `host_script_files` list (`server.tf:214`)
- [ ] 3.3 `infra-validation.yml` plan comment: no change on `hcloud_server.web[*]`, `deploy_pipeline_fix`,
  `deploy_pipeline_fix_web2`
- [ ] 3.4 PR body: production-effect first line, convergence citations, `Closes #13134`
- [ ] 3.5 Post-merge: push-triggered applies on the merge sha show no change on those four addresses
