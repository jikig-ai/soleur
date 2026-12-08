# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-08-fix-ship-review-seven-retro-proposals-plan.md
- Status: complete (first subagent stalled once at the watchdog; resumed by the lead and finished plan, plan-review, deepen-plan)
- run_health_dir: .soleur/runs/feat-one-shot-retro-followup-seven-proposals-20261208T053706Z
- cto_spawns=2 (planning-phase CTO consults inside the planning subagent; rulings D1-D15, D2a-D2c, D14a, E1-E4, F1-F11, R1-R11 in decision-challenges.md, gate PASS 48 rows)

### Errors
- /tmp over quota (EDQUOT) in the subagent; output routed to /var/tmp.
- Planning subagent stalled (600 s watchdog) once; a second deepen subagent was started then stopped to keep one writer.
- Issue-filing hook refused gh issue create twice; fixed, #13718 filed (E1 residual).

### Decisions
- #13597 folded in (Closes #13597).
- R1: post-time Review-Evidence check is a format-only parse by comment id, not the full Arm check.
- Ratchet lane runs detached with a state file, no auto reruns; ADR-242 amended (lane gates ready, never merge).
- One PR kept per operator request, P4 in its own commit group.
- ship/SKILL.md has 11 bytes headroom on current main: Phase 0 must move the Required-set paragraph first.

### Components Invoked
soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:spec-templates, soleur:engineering:cto, review and research agents (see plan).

## Operator Constraints

- constraint: Standing limits: no prod apply, workflow dispatch or credential change without the owner's typed go; never read secrets; never open doppler.json.
- constraint: ship/SKILL.md is near its body byte ceiling; move content to references/ rather than raising the ceiling.
