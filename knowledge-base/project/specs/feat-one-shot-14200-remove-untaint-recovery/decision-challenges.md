# Decision Challenges — `feat-one-shot-14200-remove-untaint-recovery`

All technical governance for #14200 was settled by CTO Rulings T1–T3 on predecessor #14198 (PR #14199, archived at `knowledge-base/project/specs/archive/20261214-232102-feat-one-shot-14198-git-data-primary-ip-assignee-type/decision-challenges.md`). Zero new technical forks arose during #14200 planning.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 (carried from #14198) remove all six temporary pre-plan `terraform untaint` recovery artifacts post-convergence | technical | Ruled by CTO agent, 2026-12-14: thin pre-plan step calling `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh` + tracked follow-up issue (#14200) to remove all six temporary artifacts once `Apply web-platform infra` converges green on `main` (verified via run `49439442935`) - avoids permanent unattended Tier-B `untaint` state-mutation surface and pre-plan `state pull` latency inside the `apply` job's 39 s timeout slack. |
| T2 (carried from #14198) retain permanent Guard 7 invariants (`assignee_type` absence + exact 2-member `{assignee_id, assignee_type}` `ignore_changes` set) while removing only the temporary untaint-step pin | technical | Ruled by CTO agent, 2026-12-14: forbid `assignee_type =` in `resource "hcloud_primary_ip" "git_data_v4"`, enforce single `ignore_changes` assignment equal to exact 2-member set `{assignee_id, assignee_type}`, and retain all permanent GD7-2 mutation rows and must-PASS controls. |
| T3 (carried from #14198) `brand_survival_threshold` for `#14200` (`aggregate pattern`) | technical | Ruled by CTO agent, 2026-12-14: `aggregate pattern` - touches `.github/workflows/apply-web-platform-infra.yml` and `apps/web-platform/infra/` (`SENSITIVE_PATH_RE`), affecting platform-wide infra apply convergence without introducing any single-user PII, credential, or serving-host breach surface. |
