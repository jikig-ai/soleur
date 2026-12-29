# ADR-099: Canonical git-surface topology — three layouts and the code paths they gate

**Status:** accepted
**Date:** 2026-07-07
**Deciders:** Engineering (CTO carry-forward from the #6184 non-bare worktree-identity-wedge fix)
**Related:** #6184 (the fix that surfaced the need for this canonical record), ADR-081 (chardevice `config.lock` substrate), ADR-068 (multi-host shared git-data), ADR-075 (agent-sandbox tenant read isolation), `knowledge-base/engineering/operations/post-mortems/concierge-worktree-creation-stale-lock-wedge-postmortem.md`

## Context

Six consecutive rounds of worktree-creation-wedge fixes (#5880 → #5907 → #5932 → #5934 → #6041 → #6071/#6108) kept mis-targeting the failing code path. The **root reason they recurred** was never a single bug — it was that Soleur runs git across **three structurally different repository layouts**, and this distinction was **tribal knowledge**: recorded only as an inline comment in `worktree-manager.sh` and re-derivable only by reading server provisioning code. Every round silently assumed one layout's polarity and hardened a path that does not execute on the layout that actually fails in production.

This ADR makes the three-surface model a **canonical, first-class fact** so future git-touching changes reason about *which* layout their code runs on before choosing an idiom.

## Decision

Soleur operates git over exactly three surfaces. Treat this table as authoritative:

| Surface | Layout | `.git` | Where it lives | Provisioned by |
|---|---|---|---|---|
| **Server-side git-data** | **BARE** (`git init --bare`) | git dir IS the repo root | `/mnt/git-data/repositories/<id>.git` | `apps/web-platform/infra/git-data-provision.sh` |
| **Agent workspace** (where `worktree-manager.sh` runs in production) | **NON-BARE** (`git clone --depth 1`, `core.bare=false`) | a `.git` **directory** | `/workspaces/<id>` | `apps/web-platform/server/ensure-workspace-repo.ts` |
| **Local CLI dev** | **BARE** root + linked worktrees | the **root's `.git` DIRECTORY** (a bare repo stored *inside* `.git`); a `.git` **file** in each worktree | operator's checkout | operator's own clone |

**`[[ -d <root>/.git ]]` cannot discriminate row 2 from row 3's root.** Both are a real `.git` directory. Row 3 is a BARE repo that happens to live in a subdirectory named `.git`, so it carries `core.bare = true` while presenting the same filesystem shape as a normal clone. The distinguishing fact is the **content** of the config, not the **shape** of the gitdir. Any guard that branches on the gitdir's shape silently covers row 3 along with row 2.

**The load-bearing consequence.** `worktree-manager.sh`'s `ensure_bare_config` carries a **NON-BARE GUARD** (`#6184`): on a repo whose shared config neither carries `core.bare = true` nor a retired-polarity `extensions.worktreeConfig`, it runs the lock sweep and then `return 0`s **before** reaching `atomic_git_config`/`_config_lock_wedged`. So on the production Concierge agent workspace — which is **non-bare** — `ensure_bare_config`'s `atomic_git_config` machinery **never executes**. That is precisely the surface every prior wedge round hardened, which is why the wedge survived them: the actual production failure (#6184) was in `ensure_worktree_identity`, a *different* code path that runs on *both* layouts and whose identity-authority polarity is inverted between them (see ADR-081 §Decision). (Exception: `ensure_worktree_identity`'s own set-when-absent fallback DOES call `atomic_git_config` and IS reachable on the non-bare workspace — but only in the degraded host-seed-missing case, and it refuses to write a bot-shaped `--global` rather than misattribute.)

**Round 6 implemented that guard as the shape test above, which made it a no-op on row 3 as well — the defect behind #7394.** Because row 3's root IS a `.git` directory, `ensure_bare_config` returned early on the operator's own clone and was dead code there: nothing ever removed `extensions.worktreeConfig`, so every linked worktree inherited `core.bare = true` from the shared config and git reported valid worktrees as bare. The guard now decides on `core.bare` read out of the shared config **file**, which preserves the round-6 mask protection (a masked read degrades to "absent" → the same SKIP branch) while no longer misclassifying row 3. See [ADR-173](./ADR-173-bare-config-polarity-for-linked-worktrees.md).

**Idiom rules that follow from the topology:**

- Do **not** assume `.git` is a directory. In a linked worktree it is a **file**; on a bare root it IS the git dir. Resolve the shared config with `git rev-parse --path-format=absolute --git-common-dir`, never `$GIT_ROOT/.git/config`.
- `git rev-parse --is-bare-repository` returns **false inside a worktree of a bare repo** — check the common-dir, not the worktree, to detect bareness.
- `git rev-parse --show-toplevel` is empty/fails on a bare root; prefer `--git-common-dir` for layout-agnostic path resolution.
- `git pull` / `git checkout` / `git stash` fail on a bare root; bare-only idioms (fetch-with-refspec, `update-ref`) are wrong on a non-bare clone. Gate on the actual detected layout, not an assumed one.
- Identity authority is inverted: on the non-bare Concierge workspace the **local** identity is the host-seeded owner (authoritative); on the bare CLI dev repo the operator's **global** is the human. Never blanket-force one over the other (the #6184 bug).
- A script that provably runs on **one** known layout (e.g. `git-data-provision.sh`, server-side on the bare data repo) may safely use that layout's idioms — but the single-layout assumption must be explicit, not accidental.
- A refname is **not** a path component, and **the lease key is the resolved directory basename** — never the branch name. Git refnames may contain `/`; worktree directories may not, because `cleanup_orphan_worktree_dirs` globs exactly one level and `_validate_worktree_name` rejects `/` outright. Derive the directory name from the branch once (`_safe_worktree_name`) and key the lease on that same string, so the producer and the reaper agree by construction. Passing a raw refname where a directory name is expected nests the worktree an extra level, leaves it unleased, and makes its unregistered intermediate a `rm -rf` target (#7408).
- **Two-root separation (`LOCAL_ROOT` vs. `SHARED_ROOT`), `soleur.mainworktree` pinning, and physical direct-child containment (#14419):** See [ADR-353](./ADR-353-worktree-root-resolution-and-physical-containment.md) — `worktree-manager.sh` resolves `LOCAL_ROOT` separately from `SHARED_ROOT` (using a validated `soleur.mainworktree` shared-config pin on linked non-bare worktrees and `--separate-git-dir` layouts instead of `*/.git` suffix stripping) and enforces physical direct-child containment before every mutation: under `<SHARED_ROOT>/.worktrees`, or for `adopt` and `copy-env` also under `<SHARED_ROOT>/.claude/worktrees` (ADR-353 addendum).
- **A session anchored at a row-3 bare root is detected at session start and redirected to a linked worktree** (#10383). `session-rules-loader.sh` runs `.claude/hooks/bare-root-cwd-guard.sh`, `git-repo-readiness-diag.sh` emits the sibling arm, and `plugins/soleur/hooks/bare-root-cwd-guard.sh` (#10392) arms every other repo on the machine via the plugin `""`-matcher SessionStart entry — all three under the three-term config-FILE predicate (`.git` real non-symlink dir + `core.bare=true` read from the config FILE + `--absolute-git-dir` identity — never `--is-bare-repository`, per ADR-173). The marker `SOLEUR_BARE_ROOT_CWD` + `[bare-root-cwd]` context is advisory: file-touching work belongs in a worktree (`--yes create <name>`) while repo maintenance (`cleanup-merged`, `sync_bare_files`, the `.mcp.json` restore) stays legitimate at the root. The row-3 tracked overlay is a **maintained `sync_bare_files` mirror**, not deletable scratch — the `.mcp.json` refresh and the ADR-179 `--plugin-dir` anchor both depend on it.

## Alternatives Considered

- **(i) Leave the topology as an inline comment in `worktree-manager.sh`** — rejected: that is exactly the state that let six rounds mis-target the wedge. A canonical ADR + always-loaded AGENTS pointer is the durable fix.
- **(ii) Collapse the layouts by making the agent workspace bare too** — rejected: the non-bare `git clone --depth 1` is the correct shallow-checkout shape for the agent sandbox; changing it to satisfy a script assumption inverts the dependency (fix the scripts, not the substrate).
- **(iii) #10383 enforcement shape** — marker+context redirect **(chosen)**: SessionStart can only emit `additionalContext`, so it fits the existing hook site with zero registration changes. PreToolUse hard-deny: deferred — that is #3206's scope (block-bare-repo-read), a different mechanism that refuses rather than advises. Auto-create-a-worktree on detection: rejected — a hook cannot `cd` the session and mints branches unasked. Plugin-level `hooks.json` `""`-matcher arm for cross-repo bare roots: **shipped (2026-10-20, #10392)** as `plugins/soleur/hooks/bare-root-cwd-guard.sh` — topology-generic `git worktree add` text, dedups against repos carrying their own arm, silent on genuinely bare customer repos. Do-nothing: rejected — the measured 16G overlay accumulation.

## C4 impact

**None.** All three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) were checked. The surfaces are already-modeled containers (server git-data volume per ADR-068, the `/workspaces` agent compute per ADR-075); this ADR documents their git layouts, adding no element, edge, or actor.

## Known latent surfaces (audited #6184, tracked follow-up)

A full audit of every git-touching script (#6184) against this table found **zero** bugs that break on a layout they actually run on — the identity-inversion (#6184) was the only load-bearing instance. Two **low-severity latent** items carried the same smell but cannot strand a user; both were tracked for defense-in-depth and are now **RESOLVED (2026-07-08, #6191)**:

- ~~`apps/web-platform/server/workspace.ts:236/246`~~ — **RESOLVED (2026-07-08, #6191).** The host-side raw `git config` write that seeds the OWNER as the local identity now routes through the lock-free TS `atomicGitConfig` (`apps/web-platform/server/git-config-atomic.ts`): `cp -p` current config → same-dir temp → `git config --file <tmp>` → atomic `renameSync`, never touching `.git/config.lock`. Runs host-side (no mask), single-writer, still wrapped in try/catch → `log.warn` (never a strand). A non-regular (masked) config target fires a captured `reportSilentFallback` event and aborts without renaming.
- ~~`.claude/hooks/prod-write-defer-gate.sh`~~ — **RESOLVED (2026-07-08, #6191): accepted-the-caveat.** `resolve_operator_email` still prefers `--global`, whose trust model is inverted on the non-bare Concierge surface (there `--global` = the bot). The path is reached only when both `SOLEUR_OPERATOR_EMAIL` and `GITHUB_ACTOR` are unset and feeds an audit log, not a git operation, so the inversion was **documented, not code-changed** (the resolver comment now states plainly that under a double-unset the bot may be recorded as the operator). An active bot-shape discriminator was the alternative; see decision-challenges.md D1 for why accept-the-caveat was the lower-risk close.

## Consequences

- Positive: git-touching changes now have a single citable source for which layout runs where; the recurring wedge class has a documented root cause; the #6184 script audit graded ~20 files against this table and confirmed no other load-bearing instance.
- Negative / watch: the table must be kept current if a future ADR-068 shared-git-data topology or a nested-workspace layout changes any surface's shape.

## Addendum — 2026-12-23 (#14551): the worktree admin directory is read-only inside the sandbox

From Claude Code 2.1.323 the sandbox mounts `<git-common-dir>/worktrees` read-only. This was measured on 2.1.354 against 2.1.321, with the hosted options and with a plain sandboxed clone; no setting restores the old behaviour. In a sandboxed Bash call `git worktree add` always fails, and so does a commit in a worktree that the session did not start in or enter. The built-in `EnterWorktree` tool works outside the sandbox: `{name}` creates `.claude/worktrees/<name>` on the branch `worktree-<name>`, and `{path}` enters an existing worktree and makes it writable.

**Decision** (Ruled by CTO agent, 2026-12-23):

- `worktree-manager.sh` probes the directory. It never compares versions, because the plugin also runs with older CLIs and outside a sandbox, where nothing changes. When the directory is read-only, `create`, `feature` and `switch` prepare the branch, print `SOLEUR_WORKTREE_ENTER_REQUIRED` with the next steps and exit 75. The new verb `adopt` then puts the entered worktree on the prepared branch. Commits already made on `worktree-<name>` move to the prepared branch by fast-forward; when that is not possible, `adopt` refuses and changes nothing. Cleanup is skipped before its first write in the repository.
- `EnterWorktree` refuses to make a second worktree in one session, so the first printed step is `ExitWorktree` with `keep`.
- The script hides `.claude/worktrees/` through `info/exclude` of the common directory. A changed `.gitignore` in the main checkout would block later pulls there.
- Two directories hold worktrees now: `.worktrees/` and `.claude/worktrees/`. Find a worktree through `git worktree list`, never by building its path; `list`, `switch`, `copy-env` and a repeated `create` or `feature` do. `cleanup-merged` removes worktrees in `.worktrees/` only and skips the others in `.claude/worktrees/` with a line that names the path.
- Hosted sessions allow `EnterWorktree` for a new name and for the path of a registered worktree in one of the two directories, and `ExitWorktree` only with `keep`. One function (`apps/web-platform/server/worktree-tools.ts`) gives the verdict in `canUseTool` and in a deny-only `PreToolUse` hook, because the CLI does not ask `canUseTool` for `{name}`.
- The verdict compares text and resolves nothing: the path must be its own real path, and `.git`, `gitdir` and `commondir` must hold exactly what `git worktree add` writes. An existing directory with the given name must pass the same check. Relative pointers (`worktree.useRelativePaths`) and names with a slash are refused. A new worktree is made only from the workspace root, because the tool works in the repository of the current directory. That rule is in the hook only: `canUseTool` does not get the directory.
- Accepted limit: a hook cannot hold files still until the tool reads them, so a change between the check and the use is not seen.
- A Bash call that fails on the read-only directory gets a hint that names the right call, so a session that resumes with unsaved work in an old worktree can commit it.

**Rejected:** a `WorktreeCreate` hook on the server that runs `git worktree add` on the host. A checkout there would run the repository's own `filter.*` commands outside the sandbox. It stays the fallback, with `--no-checkout`, should `git switch` stop working after entry.

**Not done here:** finished worktrees on hosted workspaces are no longer removed by `cleanup-merged`; that needs a mechanism outside the sandbox.
