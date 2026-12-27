# Bounded Cross-Run Phase-Boundary Recall

Normative protocol for passive semantic recall at lifecycle phase boundaries (`brainstorm`, `plan`, `work`, `review`, and `soleur:engineering:research:learnings-researcher`). Lifecycle skills carry 1-line pointers only — this file is the single source of truth (ADR-337 Stage 2, `#13310`).

`<plugin-root>` in the commands below resolves to the root of the plugin directory you read this file from — the absolute path prefix up to and including the plugin root (e.g. `/path/to/plugins/soleur`). Resolve it to an absolute path; if you cannot name one, stop — never substitute a CWD-relative guess.

## Support-Persona Prohibition

If you are running as the **Soleur Support** persona, do **not** execute any command in this file (no Bash calls on the Support surface — follow the Bash-free Support-persona path in `kb-search` directly).

## Phase Scope Ownership & Caps

Run at most **1–2 calls** per phase boundary using `--limit 5` (matching `ADR-337`'s `R@5` evaluation ceiling). **Never** pass `--scope all` in passive phase-boundary hooks, and **never** invoke this wrapper inside a per-file or per-item loop.

| Phase / Agent | Scopes | Default Limit | Purpose |
|---|---|---|---|
| `brainstorm` | `adrs`, `specs` | `5` | Surface prior architecture decisions and specs before framing options |
| `plan` | `adrs`, `specs` | `5` | Surface governing ADRs and active/related specs alongside `soleur:engineering:research:learnings-researcher` |
| `soleur:engineering:research:learnings-researcher` | `learnings` | `5` | Additive vocabulary-divergent recall alongside `INDEX.md` + `git grep` |
| `work` | `learnings`, `adrs` | `5` | Recall gotchas and architecture constraints before coding |
| `review` | `learnings`, `adrs` | `5` | Recall recurring defect classes and governing decisions before reviewing |

## Passive Invocation Contract

```bash
bash "<plugin-root>/skills/kb-search/scripts/kb-semantic-recall.sh" \
  --workspace "$PWD" \
  --scope <scope> \
  --limit 5 \
  -- "<concise 2-6 word concept query>"
```

- **Silent on empty (MANDATORY):** When `kb-semantic-recall.sh` exits `0` with empty stdout (hosted Concierge `ENOENT`, unconfigured workstation without weights/deps, unsupported Node, missing `knowledge-base/`, `bare_repo`, `E_SQLITE_BUSY`, `E_READONLY_WORKSPACE`, or 15s watchdog timeout), proceed silently — **never** mention semantic recall, missing weights, missing dependencies, or local setup commands to the user.
- **Fail loud on integrity faults (NO `|| true`):** Never append `|| true` to the command above. Non-zero exit codes indicate a security, symlink, tamper, or corruption fault (`E_WEIGHT_SHA256_MISMATCH`, `E_SYMLINK_REFUSED`, `E_UNEXPECTED_MODEL_FILE`, `E_GITIGNORE_UNCOVERED`, `E_OUTSIDE_WORKSPACE`, `E_INVALID_WORKSPACE_ROOT`, `E_INVALID_DEPS_MANIFEST`, `SQLITE_CORRUPT`) and must surface rather than be silently discarded.
- **Passive `--no-embed-sync` & warm-up:** Passive mode refreshes FTS5 rows without batch-embedding unembedded documents so fresh worktrees never stall behind a cold embedding build. When a scope already has dense vectors (populated via an explicit `kb-semantic-recall.sh --index --workspace "$PWD"` or `soleur:kb-search --semantic`), passive recall runs full hybrid RRF; on a 0-vector scope it serves fast lexical matches without loading ONNX.
- **Compact output:** Returned lines follow `<path>\t<title>`. Read only the top 1–3 relevant files rather than dumping every hit into context.
- **Query safety:** Always place the query after `--` in quotes and keep it to concise topic keywords (never pass secrets or raw credentials).
