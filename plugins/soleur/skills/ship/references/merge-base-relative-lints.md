# Merge-base-relative lints

Rationale for the `### Merge-Base-Relative Lints (mandatory)` gate in `ship` Phase 5.5, moved here
verbatim to keep the ship skill under its byte ceiling (ADR-229).

In the Soleur repository, from its root, run [scripts/lint-rule-bodies.py](../../../../../scripts/lint-rule-bodies.py)
with `--check --base "$(git merge-base origin/main HEAD)"` and
[scripts/lint-skill-body-budget.py](../../../../../scripts/lint-skill-body-budget.py) with
`--base` set to the same merge base, both under `python3`.

**Run every merge-base-relative lint the way its CI job does, and `rule-body-lint` is the one to get wrong.** [scripts/lint-rule-bodies.py](../../../../../scripts/lint-rule-bodies.py) with `--check --base HEAD` compares the tree to itself, so its merge-base ack arm is vacuous — only the manifest-hash arm can still fire, which is why a `lint-rule-bodies-live` PASS in the [scripts/test-all.sh](../../../../../scripts/test-all.sh) battery is calibration, not the gate. CI passes `--base "$(git merge-base origin/main HEAD)"` (`ci.yml` `guards-ruleset` member); run that form, and [scripts/lint-skill-body-budget.py](../../../../../scripts/lint-skill-body-budget.py) `--base <merge-base>` from the same member block. A base that cannot see the change is not a check of the change. **Why:** PR #8297 — the local run said OK, CI named two un-acked rule-body amendments, one cycle lost.
