# Decision Challenges — feat-one-shot-14023-jump-flip-preflight-kex

Decisions and taste notes recorded during planning and plan review for GitHub issue #14023 (Ref #12867, Ref #9421).

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 kex= token regex alphabet in _jump_up_read() (producer-strict jump-dial.sh:116 alphabet vs issue #14023 literal [^[:space:]]+) | technical | Ruled by CTO agent, 2026-12-12: Option A (producer-strict) — use local kex_opt='(kex=[A-Za-z0-9][A-Za-z0-9._-]*(@[A-Za-z0-9][A-Za-z0-9._-]*)? )?' on both scripts/jump-flip-preflight.sh:619 and :621 - sole emitter action.yml:406 / jump-dial.sh:116 enforces this closed ASCII alphabet, whereas [^[:space:]]+ would admit ANSI escape bytes from gh api --allow-escape-sequences (:315) and non-algorithm punctuation. Dissent: if OpenSSH and jump-dial.sh:116 ever widen the KEX alphabet (e.g. + or /), update kex_opt in lockstep |
| T2 base fixture format in scripts/jump-flip-preflight.test.sh (:355, :388, :606) and seen diagnostic (:625) | technical | Ruled by CTO agent, 2026-12-12: Option B — update base fixtures :355, :388, and :606 to live post-#13965 kex=sntrup761x25519-sha512@openssh.com, add explicit legacy no-kex= compatibility and adversarial/mutation rows, and leave seen (:625) unchanged - makes the existing suite exercise live action.yml:406 output across jb1-dispatch/post-flip/post-flip-after without risking 240-char evidence truncation (:257). Dissent: if lint-fixture-content.mjs ever expands to scan scripts/*.test.sh, @openssh.com will need an exemption or waiver |
| T3 Brand-survival threshold for #14023 plan | technical | Ruled by CTO agent, 2026-12-12: aggregate pattern - diff touches only read-only scripts/jump-flip-preflight*.sh outside SENSITIVE_PATH_RE with no user data/auth/deploy mutation (ruling out single-user incident), while _jump_up_read() gates J-b2's live production flip stop-rule window (ruling out none). Dissent: if scope ever expands to action.yml, jump-dial.sh, or apps/web-platform/infra/, escalate to single-user incident |
| T4 sed -E anchoring on scripts/jump-flip-preflight.sh:619 (explicit ${kex_opt}jump_up_stderr=$ vs existing trailing .*) | taste |  |
| T5 compact table loop for malformed kex= rows and explicit single-wrong-holder-with-kex= row in scripts/jump-flip-preflight.test.sh | taste |  |
| T6 keeping kex_opt unbounded * (no 64-char cap matching jump-dial.sh:116) in POSIX ERE | taste |  |
| overlap vehicle | technical | Ruled by CTO agent, 2026-12-12: Option A (PR #14028 is the shipping vehicle for #14023) - PR #14028 was opened first (2026-12-12T12:26:21Z vs #14029 at 12:26:25Z), has committed deepened plan/tasks/T1-T3 rulings at bed4165a9c, and live read-only check confirms #14029 remains at initial empty commit 06919a813c (files: [], updatedAt 12:26:25Z) with no pushed commits; PR #13944 is a standby revert and untouched. Dissent: if #14029 pushes a complete green implementation before #14028 starts implementation, re-run overlap preflight and re-evaluate; vehicle=this |

## Model Dissents / Taste Recommendations

- **T4 (`taste`):** `code-simplicity-reviewer` noted `sed -E 's/.* holder=([a-z0-9-]+) .*/\1/'` is behaviorally equivalent after `grep -aoE` truncates at `jump_up_stderr=`; plan keeps the explicit `${kex_opt}jump_up_stderr=$` anchor for defense-in-depth and explicit boundary clarity.
- **T5 (`taste`):** `code-simplicity-reviewer` and `architecture-strategist` recommended a compact loop for malformed `kex=` negative rows and an explicit single-wrong-holder row carrying `kex=... jump_up_stderr=x` (since pre-existing `m_jumpup_bastion` / `m_during_web1` omit `jump_up_stderr=`); both folded into Phase 2.
- **T6 (`taste`):** `test-design-reviewer` noted `jump-dial.sh:116` caps KEX at 64 chars while POSIX ERE `kex_opt` uses unbounded `*`; plan keeps unbounded `*` per T1 (linear-time DFA in GNU grep, `kex=` not echoed into 240-char evidence) and omits a 65-char negative test.
