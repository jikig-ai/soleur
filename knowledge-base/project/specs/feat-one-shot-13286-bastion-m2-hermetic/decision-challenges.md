# Decision record: feat-one-shot-13286-bastion-m2-hermetic

Evidence: the plan's Research Insights, `knowledge-base/project/plans/2026-12-01-chore-bastion-rehearsal-m2-without-live-archive-plan.md`.

## Decision Classes

| Item | Class | Ruling |
| --- | --- | --- |
| 1. How M2 dies | technical | Ruled by CTO agent, 2026-12-01: `ip rule ... tcp dport 80 prohibit` inside `boot_once` for M2 and B2 only, a failed add is a HARNESS fail; the stub archive is rejected - only the rule isolates the mutation, since the unmutated template also dies against a stub. Dissent recorded: on the real host the mutation dies at `apt_path`, so one divergence row is added and no claim of mirroring production is made |
| 2. Attribution of M2's death | technical | Ruled by CTO agent, 2026-12-01: a separate fifth assertion on apt's EACCES line for archive.ubuntu.com:80, fatal stages narrowed to apt_update and apt_install - the stage alone cannot tell the rule from the old 404 |
| 3. M2's ADR-188 decline | technical | Ruled by CTO agent, 2026-12-01: removed, with one offline self-test - an M2 red can now only be a lost mutation or a harness fault; say "independent of the archive's answer", not "hermetic" |
| 4. Budgets | technical | Ruled by CTO agent, 2026-12-01: APT_BUDGET_S 270, BUILD_CAP_S 300, cap 90 s and the job timeout unchanged, the infra-validation comment updated - 64 + 900 + 45 = 1009 s, under 1080 s |
| 5. `Components: main` in the build | technical | Ruled by CTO agent, 2026-12-01: include, for both builds; APT_CONFIG exported inside the container shell, recipe files in the tag hash, CA bundle out of it and 0644. Narrowed the same day after plan review: static `https.sources` with trailing-slash URIs, and no image check, since `sources_https` compares the slashless URIs exactly |
| 6. `[skip-web-platform-apply]` | technical | Ruled by CTO agent, 2026-12-01: used, alone on a commit body line, merged only when no apply run is pending - no Terraform input, so an apply could only carry unrelated drift (precedent 13239). 13224 went without |
| 7. Residual | technical | Ruled by CTO agent, 2026-12-01: accepted - an archive outage still reds the build and the https rows; build reds are counted apart from M2 in the re-read |
| 8. Review findings (EACCES offline row, build check exit 94, B2 rule evidence) | technical | Ruled by CTO agent, 2026-12-01: adopt the `eacces80` offline row and B2's rule evidence as planned inside rulings 1 and 2; adopt the exit-94 build check amended to also refuse a missing `sourceparts "-"` and an `http:` URI in the recipe - as first written the check passed both, measured in a fixture image; B2's assertion is the AND of status_ok, rules rc 0 and the grep; matrix row 6 of Guard 1 is a real booted run |
| 9. Review dissents (M2 fatal stage, declinable control, job timeout, sources) | technical | Ruled by CTO agent, 2026-12-01: amend ruling 2 to `apt_update` only - under EACCES with empty lists `apt-get update` exits 100, so the update loop can only die there; accept a declined B2 as the Cut List does - the run ends SKIP, never PASS, and the probe runs outside the netns rule; add one static assertion tying the job's `timeout-minutes` to 70 + DEADLINE_S + 45 - nothing linked them; one sources stanza on archive.ubuntu.com - it removes one external host |
