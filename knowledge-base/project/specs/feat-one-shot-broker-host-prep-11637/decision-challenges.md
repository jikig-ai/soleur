# Decision record: broker host preparation (Ref #11637, Ref #13946)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| R1 Value of `kernel.core_pattern` | technical | Ruled by CTO agent, 2026-12-30: `/nonexistent/core`, and the script asserts that `/nonexistent` does not exist - it writes nothing at any core limit; `core` persists dumps of unlimited processes, an empty value reads `unknown`, `/dev/null` can be unlinked. Dissent: all host crash dumps are lost |
| R2 Mechanism | technical | Ruled by CTO agent, 2026-12-30: one script, delivered by an SSH twin pair and baked for fresh hosts, no re-assert unit; order is write, stop and mask apport, `systemd-sysctl --prefix`, read back - `sysctl -w` does not prove the next boot's value, and a unit would hide a new writer. Dissent: drift between deploys goes unseen |
| R3 Script failure on a fresh host | technical | Ruled by CTO agent, 2026-12-30: report only, and report the read-back on success too - a stopped boot is an outage for a control on a feature that is off. This flips before `FLAG_CREDENTIAL_BROKER` first reads 1: from then on a host without a current `status=ok` must not run brokered sessions (to be recorded on #13946) |
| R4 Socket patterns in the core-dump probe | technical | Ruled by CTO agent, 2026-12-30: a leading `@` also gives `core_pattern_piped=true`, same field name - today a socket handler would print a false `ok` |
| R5 Memory line: position, grammar, status | technical | Ruled by CTO agent, 2026-12-30: one reading of the outgoing container after the canary is removed and before `prepare_worktrees_gen_dir`; working set judged against 3,072 MiB and host available against 1,024 MiB, peak printed only, `oom_kills` must be 0; never fails a deploy. Dissent: one sample misses spikes |
| R6 Does the memory line satisfy R16(b)? | technical | Ruled by CTO agent, 2026-12-30: no, baseline only - R16(b) asks for the peak with chains on, and no chain runs today |
| R7 Ticking AC8 and AC17 of the archived plan | technical | Ruled by CTO agent, 2026-12-30: tick both with dated notes - AC8 cites the merged commit's real counts (555 rows, 549 killed); AC17 says `verify-migrations` was skipped, not passed (#9471), and replaced by the hand read. Dissent: the note must not become a precedent |
| R8 Where the decision is recorded | technical | Ruled by CTO agent, 2026-12-30: a dated amendment to ADR-325 with a marker at the older sentence - it completes that decision's own open condition |
| R9 Restart count in the memory line (amends R5) | technical | Ruled by CTO agent, 2026-12-30: add `restarts=N` after `oom_kills`, from the same `docker inspect`, and require 0 for `ok` - a restarted container gets a new cgroup, so an OOM restart would read as clean. Dissent: crashes unrelated to memory also warn |
| R10 How the memory probe is called | technical | Ruled by CTO agent, 2026-12-30: `( container_memory_probe ) \|\| true`, digits only, `10#` in arithmetic, and a test that injects `08` and an unset variable - both escapes were reproduced and could skip the swap. The core-dump probe stays as it is |
| R11 Undo | technical | Ruled by CTO agent, 2026-12-30: never revert first; a forward change removes the drop-in, unmasks and starts apport and reads back, and the resources go in a later pull request. The broker must be off first |
| Merging PR #14987, which applies to both web hosts by itself | operator (production-mutating) | Held. The owner is asked for a typed go for the exact merge command in the plan's Operator Holds section |
| One pull request although the scope check's threshold suggests a split | operator (scope) | Default kept: the owner's brief defines one pull request, and the split would trigger the same workflows |
