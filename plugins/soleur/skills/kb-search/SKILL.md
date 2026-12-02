---
name: kb-search
description: "This skill should be used when searching the knowledge base for files matching keywords or YAML frontmatter facets (tag, category) across domains."
---

<!-- grok-harness-invoke:start -->
**Grok Build (`plugins/soleur/lib/harness.ts` `invokeSkill()`):** Read this SKILL.md in this process and run it to completion. A one-segment `soleur:<name>` in this document names a SKILL — on Grok Build, Read `plugins/soleur/skills/<name>/SKILL.md` in this process; it is not a nested tool_use. A multi-segment id such as `soleur:<domain>:<name>` names an AGENT: spawn it, never Read it, and on Grok Build spawn_subagent takes the id with its colons replaced by hyphens (`agentIdToGrokSubagentType`). **Claude Code:** Skill tool for a skill (`soleur:<name>`), Task tool with `subagent_type` for an agent. Forbidden is executing a subset, not the Read.
<!-- grok-harness-invoke:end -->

# KB Search

Search the knowledge base across all domains. Lexical mode returns learnings-scoped title matches first (tier 1, cap 8), then learnings-content matches (tier 2, cap 12), with optional `--tag` and `--category` YAML frontmatter filters. Hybrid semantic mode (`--semantic`) runs local zero-runtime-egress FTS5 + dense ONNX retrieval across `learnings`, `adrs`, `specs`, or `all` (ADR-337). For bounded passive phase-boundary recall in lifecycle skills, see [phase-boundary-recall.md](./references/phase-boundary-recall.md).

## Arguments

<search_query> #$ARGUMENTS </search_query>

Accepted forms:

- `soleur:kb-search <keyword>` — lexical search (existing behavior, unchanged).
- `soleur:kb-search --tag <value>` — filter learnings by frontmatter `tags:`.
- `soleur:kb-search --category <value>` — filter learnings by frontmatter `category:`.
- `soleur:kb-search --tag <value> --category <value> <keyword>` — combine facets + keyword (AND).
- `soleur:kb-search --semantic [--scope <learnings|adrs|specs|all>] [--limit <1..50>] <query>` — local hybrid FTS5 + dense semantic search (default `--scope all`, default `--limit 10`).

If `$ARGUMENTS` is empty, ask: "What would you like to search for in the knowledge base?"

### Flag Semantics

- Facet values (`--tag`, `--category`) are matched **case-insensitively** and **as literals** (fixed-string, not regex). `--tag n+1` matches the literal tag `n+1`.
- `--semantic` cannot be combined with `--tag` or `--category`.
- `--scope` and `--limit` are valid only with `--semantic`.
- `--scope` accepts `learnings`, `adrs`, `specs`, or `all` (default `all`).
- `--limit` accepts an integer `1..50` (default `10`).
- Duplicate flags (`--tag a --tag b`, `--scope adrs --scope specs`, `--limit 5 --limit 10`) error with usage hint.
- Unknown flags (`--taag`) or retired flags (`--no-paraphrase`, `--clear-cache`) error with usage hint listing supported flags.
- Faceted queries scope to `knowledge-base/project/learnings/` only; other KB subtrees are skipped for facet lookups.
- Tag-only or category-only queries emit `title + path` per file (no content snippet). Combined with a keyword, snippets come from the keyword match.

## Privacy & Cost

- Both lexical and `--semantic` queries run 100% locally with zero runtime network egress and `$0/mo` runtime spend (ADR-337). Derived SQLite indexes live at `.soleur/cache/kb-semantic/index.sqlite` (0700 dir / 0600 file, self-guarded by `.soleur/.gitignore`, storing zero query strings or user identifiers).
- Explicit one-time setup steps (`hydrate-kb-semantic-deps.sh` and `kb-semantic-recall.sh --download-weights`) are strictly user-initiated CLI actions contacting npm and Hugging Face Hub (`huggingface.co` / `*.hf.co`) respectively; see `docs/legal/privacy-policy.md`.
- Operator benchmark reruns MAY call Anthropic Haiku only via [scripts/learning-retrieval-bench.sh](../../../../scripts/learning-retrieval-bench.sh) when the operator passes `--confirm`.

## Execution

**Support-persona path (no Bash).** If you are running as the **Soleur
Support** persona — your system prompt identifies you as "Soleur Support"
and `kb-search` is your only loaded skill — do NOT execute any of the
`bash`/` ```bash ` blocks in the phases below, and do NOT read
`phase-boundary-recall.md`. On the support surface every non-safe-bash
Bash call is denied AND records a support escalation that renders a false
"Ask an agent" handoff at turn end. The corpus is already on disk under
the session cwd: `knowledge-base/INDEX.md`, `knowledge-base/kb-tags.txt`,
`knowledge-base/kb-categories.txt`, and
`knowledge-base/project/learnings/*.md` are committed inside the deployed
plugin root (all `knowledge-base/…` paths in the support section are
relative to the support session cwd = plugin root, i.e.
`plugins/soleur/knowledge-base/` at repo root — not the operator KB,
which `denyReadExtra` obscures) — there is no index generator to run
there (the `--soft` ensure call is for operator checkouts; skip it
silently). If a Bash call IS denied with a read-only app-help message, do
not retry Bash — switch to this path.

| Phase | Tool-path equivalent |
|---|---|
| 0 arg parse | unchanged — pure in-context |
| 1 facet validation | Read `knowledge-base/kb-tags.txt` and/or `kb-categories.txt`; match the flag value case-insensitively as a WHOLE LINE (fixed-string semantics — do not reproduce the `\b` regex, see #8473); on miss emit the same `No matches. Valid values: …` output |
| 2 facet filter | Glob `knowledge-base/project/learnings/*.md`, then Read each file's frontmatter (the corpus is ~a dozen files) or Grep `^tags:`/`^category:` lines; AND-combine flags as today |
| `--semantic` / `--scope` / `--limit` | lexical Read/Grep fallback with zero Bash calls (never invoke `kb-semantic-recall.sh` or read `phase-boundary-recall.md`): map `--scope` (`learnings` → `knowledge-base/project/learnings/`, `adrs` → `knowledge-base/engineering/architecture/decisions/`, `specs` → `knowledge-base/project/specs/`, `all` → `knowledge-base/`), Grep content under that subtree excluding `archive/`, and cap results to `--limit` (default 10) |
| 3 keyword search | Tier 1: Grep `knowledge-base/INDEX.md` for the keyword, keep only links rooted at `knowledge-base/project/learnings/` (cap 8); Tier 2: Grep content under `knowledge-base/project/learnings/` excluding `archive/` (cap 12). When facet flags were given, restrict BOTH tiers to the Phase-2 surviving file list (same AND semantics as the bash path). Same dedupe-by-path merge |
| 4 display | unchanged, EXCEPT the zero-result remediation: drop the scripts/ensure-kb-index.sh regenerate suggestion (a shell-out denies + escalates on this surface) — offer the spelling/keyword/tag-file suggestions only |

### Phase 0: Parse Arguments

Parse `$ARGUMENTS` into `$SEMANTIC`, `$SCOPE`, `$LIMIT`, `$TAG`, `$CATEGORY`, and `$KEYWORD`. Track whether each flag was already seen to detect duplicates. Validate before searching:

- Duplicate flag (`--tag`, `--category`, `--scope`, `--limit`, `--semantic`) → error with usage hint.
- Unknown flag (including retired `--no-paraphrase` or `--clear-cache`) → error with usage hint.
- `--semantic` combined with `--tag` or `--category` → error: `--semantic cannot be combined with --tag or --category`.
- `--scope` or `--limit` passed without `--semantic` → error: `--scope and --limit require --semantic`.
- `--semantic` with an empty or whitespace-only query → error: `--semantic requires a non-empty query`.
- Invalid `--scope` (not one of `learnings`, `adrs`, `specs`, `all`) or `--limit` outside integer `1..50` → error with usage hint.

Usage hint:

```text
Usage: soleur:kb-search [--tag VALUE] [--category VALUE] [KEYWORD]
       soleur:kb-search --semantic [--scope learnings|adrs|specs|all] [--limit 1..50] <QUERY>
```

On any validation error, emit the error + usage hint and exit without searching. If `$SEMANTIC` is set, jump directly to **Phase S: Hybrid Semantic Search**.

### Phase S: Hybrid Semantic Search (when `--semantic` supplied)

Invoke the explicit wrapper (never swallow non-zero exits with `|| true` — security and integrity faults such as `E_WEIGHT_SHA256_MISMATCH` or `E_SYMLINK_REFUSED` must fail loud):

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/kb-search/scripts/kb-semantic-recall.sh" \
  --explicit \
  --workspace "$PWD" \
  --scope "${SCOPE:-all}" \
  --limit "${LIMIT:-10}" \
  -- "$KEYWORD"
```

- When local dependencies or model weights are not yet set up, `--explicit` emits one deduped `kb-semantic: WARN` banner plus one ordered `kb-semantic: setup steps:` block alongside FTS5 lexical matches — display the banner, setup steps, and returned `<path>\t<score>\t<title>` rows verbatim and stop (do not fall through to Phases 1–4).
- When `kb-semantic-cli.mjs` is absent (`ENOENT`, e.g. hosted environments) or local Node is `< 22.13` (`E_NODE_UNSUPPORTED`), `--explicit` exits `0` with a `WARN` banner and zero result rows: run a scoped lexical Grep/Read fallback matching `--scope` (`learnings` → `knowledge-base/project/learnings/`, `adrs` → `knowledge-base/engineering/architecture/decisions/`, `specs` → `knowledge-base/project/specs/`, `all` → `knowledge-base/`, excluding `archive/`, capped to `--limit`). On `E_NODE_UNSUPPORTED`, show the `WARN` banner above the lexical results; on hosted `ENOENT`, omit the raw `ENOENT` developer-register string and present only the lexical results cleanly without printing unrunnable local setup commands.

**One-time local setup & per-worktree warm-up:**

```bash
# 1. Hydrate standalone runtime deps outside the plugin root (keyed on package-lock.json SHA256)
bash "${CLAUDE_PLUGIN_ROOT}/skills/kb-search/scripts/hydrate-kb-semantic-deps.sh"

# 2. Explicitly download pinned Xenova/all-MiniLM-L6-v2 weights from Hugging Face Hub (~23 MiB, SHA256-verified)
bash "${CLAUDE_PLUGIN_ROOT}/skills/kb-search/scripts/kb-semantic-recall.sh" --download-weights

# 3. Build or warm dense vectors for a workspace or fresh worktree (one-time per worktree; passive hooks reuse this index)
bash "${CLAUDE_PLUGIN_ROOT}/skills/kb-search/scripts/kb-semantic-recall.sh" --index --workspace "$PWD"
```

Set `SOLEUR_KB_SEMANTIC_DEBUG=1` to emit a single structured diagnostic line on stderr (omitting raw query text and paths). When `--explicit` returned `<path>\t<score>\t<title>` rows (hybrid or FTS5-degraded), display them cleanly (preserving any `WARN` banner and setup steps verbatim) and stop without falling through to Phases 1–4.

### Phase 1: Facet Validation (only if `--tag` or `--category` supplied)

**Regenerate first — the facet files are untracked caches (ADR-235), so they are routinely absent in a fresh clone and routinely stale on a branch that just added a learning.** This call is the fix for the #8177 class, where a search reported "no prior art" for a file written minutes earlier. It is silent and costs ~60 ms when the index is already fresh; it only regenerates (~3 s) when something eligible changed.

```bash
[ -f scripts/ensure-kb-index.sh ] && bash scripts/ensure-kb-index.sh --soft || true
```

Then validate. **A missing artifact is NOT an error here** — `--soft` cannot regenerate in a repo that has no generator, which is every self-hosted install, and exiting 1 there would make `--tag` unusable with a Soleur-only remediation the user cannot run. Fall back to reading the frontmatter directly:

The two arms below are ONE `if/else`, not two blocks (#8384 review). An earlier draft ended the
fallback with the comment "skip the artifact check" and then ran the artifact check
unconditionally anyway — so on a fresh checkout the fallback passed, the artifact grep failed
on the absent file, and the user was told `Valid values: knowledge-base/kb-tags.txt`, naming a
file that did not exist. That is the exact Soleur-only remediation ADR-235 says this change
removes. The earlier draft also grepped `^tags:` only, so a `--category`-only query (where
`$TAG` is empty) degenerated to "any line starting with `tags:`" and ALWAYS hit.

```bash
tag_lc=$(printf '%s' "${TAG:-}" | tr '[:upper:]' '[:lower:]')
cat_lc=$(printf '%s' "${CATEGORY:-}" | tr '[:upper:]' '[:lower:]')
if [ ! -f knowledge-base/kb-tags.txt ] || [ ! -f knowledge-base/kb-categories.txt ]; then
  # No facet cache and no way to build one: validate each supplied value against the corpus
  # itself. Whole-word, case-insensitive, over its OWN frontmatter line only -- one branch per
  # flag, each guarded on the flag being set, so an empty value can never degenerate the regex.
  if [ -n "$TAG" ] \
     && ! git grep -ilE "^tags:.*\\b${TAG}\\b" -- 'knowledge-base/**/*.md' >/dev/null 2>&1; then
    echo "No matches for --tag ${TAG}."
    exit 0
  fi
  if [ -n "$CATEGORY" ] \
     && ! git grep -ilE "^category:[[:space:]]*${CATEGORY}[[:space:]]*$" -- 'knowledge-base/**/*.md' >/dev/null 2>&1; then
    echo "No matches for --category ${CATEGORY}."
    exit 0
  fi
  # Every supplied value is real. Continue to Phase 2 -- the artifact checks in the else-arm
  # are NOT reached.
else
  # Facet caches present: validate each supplied value against its artifact (case-insensitive,
  # fixed-string, whole-line). On miss, emit and exit.
  if [ -n "$TAG" ] && ! grep -Fxq "$tag_lc" knowledge-base/kb-tags.txt; then
    echo "No matches. Valid values: knowledge-base/kb-tags.txt"
    exit 0
  fi
  if [ -n "$CATEGORY" ] && ! grep -Fxq "$cat_lc" knowledge-base/kb-categories.txt; then
    echo "No matches. Valid values: knowledge-base/kb-categories.txt"
    exit 0
  fi
fi
```

### Phase 2: Filter Learnings by Frontmatter (only if `--tag` or `--category` supplied)

Walk `knowledge-base/project/learnings/*.md`. For each file, parse YAML frontmatter with the same awk idiom the index generator uses:

```awk
/^---$/ { c++; next }
c != 1 { next }
# then match on ^tags: or ^category:
```

Accept both inline (`tags: [a, b]`) and block (`tags:\n  - a`) forms. Compare values case-insensitively. Collect the surviving file paths.

If both flags are supplied, a file must match BOTH to survive (AND).

### Phase 3: Keyword Search

- **Facet-only (no keyword):** Emit one line per surviving file in `- [Title](path)` form (title read from frontmatter or first `# heading`).
- **Keyword-only (no facets):** Run the two-tier search with per-tier caps so tier-1 noise titles cannot starve tier-2 content matches (see #4119):
  1. **Tier 1 (cap 8):** Run `[ -f scripts/ensure-kb-index.sh ] && bash scripts/ensure-kb-index.sh --soft || true` first (untracked cache — see Phase 1; the call is idempotent, so a second one after Phase 1 costs only the ~60 ms probe), then grep `knowledge-base/INDEX.md` for the keyword, then restrict to lines whose link target is rooted under `knowledge-base/project/learnings/`. Anchor the filter so future paths like `sessions/learnings-retrospective/` cannot leak.
  2. **Tier 2 (cap 12):** Grep `knowledge-base/project/learnings/**/*.md` content for the keyword. Exclude `archive/`.
- Output tier-1 first, then tier-2, deduped by path. Maximum 20 total; each tier self-caps.
- **Facets + keyword:** Apply keyword grep **only** to the facet-filtered file list (not the whole KB). Use `grep -F` (fixed-string).

Missing `INDEX.md` after the ensure call → the repo has no generator (a self-hosted install). Note it and continue with the Tier-2 content grep only; never exit non-zero on this, and never print a remediation naming a script the user does not have.

### Phase 4: Display Results

Title matches come first, then content matches. Cap total at 20; if truncated, append:

```text
Showing top 20 of N matches. Narrow the query for more specific results.
```

Zero results → suggest:

- Check spelling
- Try broader or alternative keywords, or retry with `soleur:kb-search --semantic <query>`
- For `--tag`/`--category` misses, inspect `knowledge-base/kb-tags.txt` or `kb-categories.txt`
- Run `bash scripts/ensure-kb-index.sh` to refresh the untracked caches (Soleur repo only; it is a no-op when they are already fresh)

## Examples

### Hybrid semantic search (scoped)

```text
soleur:kb-search --semantic --scope adrs --limit 5 local hybrid embeddings
```

Returns top 5 hybrid FTS5 + dense semantic matches from `knowledge-base/engineering/architecture/decisions/`.

### Tag filter with keyword

```text
soleur:kb-search --tag eager-loading rails
```

Returns learnings tagged `eager-loading` whose content matches `rails`.

### Category filter alone

```text
soleur:kb-search --category performance-issues
```

Returns all learnings with `category: performance-issues` as title+path.

### Combined facets

```text
soleur:kb-search --tag n+1 --category performance-issues
```

Returns learnings tagged `n+1` AND categorized as `performance-issues`.

### Miss with hint

```text
soleur:kb-search --tag nonexistent-tag
# Output:
# No matches. Valid values: knowledge-base/kb-tags.txt
```

The agent can read the artifact in a follow-up round-trip to self-correct.

## Output Format

```text
## Title Matches

1. [Title](knowledge-base/path) — title match
2. [Title](knowledge-base/path) — title match

## Content Matches

3. [Title](knowledge-base/path) — content match (line N: "...snippet...")
```

Tag-only or category-only output uses the `## Title Matches` block only, without snippets.
