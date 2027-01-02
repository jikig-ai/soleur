# ADR-050: LikeC4 diagram re-render at runtime via out-of-process CLI spawn

- **Status:** Accepted
- **Date:** 2026-06-05
- **Deciders:** Jean (operator), CTO (architecture review)
- **Relates to:** PR #4963 (Layer 1 honesty), PR #4965 / #4964 (this change), ADR-033 (Inngest child-process-spawn precedent)

## Context

The LikeC4 C4-model visualizer renders from a **precomputed, layouted**
`model.likec4.json`. Until now that artifact was regenerated **only out-of-band**
via `/soleur:architecture render` (which runs `npx likec4 export json`). A
Code-tab Save (or the Concierge `edit_c4_diagram` tool) committed the `.c4`
source but left the rendered diagram stale.

The original posture, documented in `lib/c4-constants.ts` and
`app/api/kb/c4/project/route.ts`, was an explicit **"never render at runtime"**:
the `likec4`/`@likec4/language-services`/`@likec4/layouts` toolchain drags
vite/esbuild/bundle-require into prod deps and breaks the npm10/npm11
lockfile-sync parity that prod `npm ci` requires. Only `@likec4/core` +
`@likec4/diagram` (the client renderer) are installed.

PR #4963 (Layer 1) made the staleness honest (a banner). This change (Layer 2,
#4964) reverses the "never render at runtime" posture for the **write path
specifically**, so the diagram actually updates after a save.

## Decision

After `writeC4Diagram` commits a `.c4` source and syncs the workspace clone,
regenerate `model.likec4.json` by **spawning the `likec4` CLI out-of-process**
(`server/c4-render.ts`, modeled on `server/pdf-linearize.ts`), commit the
regenerated JSON via the same GitHub Contents API path, and re-sync. The
existing client `reload()` then surfaces the fresh `dump`.

Key constraints that make this NOT a reversal of the lockfile-parity rule:

1. **The CLI is spawned, never imported.** It is preinstalled as a Dockerfile
   global (`npm install -g likec4@1.50.0`, the `@anthropic-ai/claude-code`
   precedent), NOT a `package.json` dependency. vite/esbuild never enter prod
   deps; lockfile parity is untouched. The "never render at runtime" rule
   becomes, more precisely, "never *import* the toolchain into the bundle."
2. **The CLI lays out via bundled graphviz-wasm** — no native `dot` binary
   needed (verified: `likec4@1.50.0 export json` exits 0 with no `dot` on PATH).
3. **In-process, synchronous, failure-isolated.** `writeC4Diagram` runs in the
   Next/custom-server process (not the bwrap agent sandbox), where
   `child_process.spawn` is established precedent (`pdf-linearize.ts` → qpdf,
   `push-branch`/`git-auth` → git). The re-render is best-effort: a render /
   commit / sync failure is reported via `reportSilentFallback` and returns
   `rerendered:false`, degrading to the Layer-1 honest-stale banner. The `.c4`
   commit is load-bearing and is NEVER rolled back.

### Alternative rejected: Inngest out-of-process job (ADR-033 pattern)

The deferred fallback was an Inngest function shelling out to the CLI, with the
UI polling for the refreshed dump. Rejected because the synchronous in-request
path (bounded 25s, dev-cohort-gated, human-paced saves) delivers the
"Saved — diagram updated" UX directly, whereas the async job would force the
stale banner on every save (eventual consistency) for no benefit at this scale.
If a future constraint forbids spawning on the request path, the Inngest
function remains the template.

## Consequences

- **Positive:** the diagram visibly updates after a save with no manual
  `/soleur:architecture render`; both write surfaces (UI + Concierge) benefit
  from the single `writeC4Diagram` funnel.
- **Cost — double commit:** each save yields a paired `.c4` + `model.likec4.json`
  commit (acceptable; mirrors the manual render workflow). Could be folded into a
  single Git Trees write later (Non-Goal).
- **Cost — version dual-pin coupling:** the Dockerfile `likec4@X` pin must track
  the `package.json` `@likec4/core`/`@likec4/diagram` version so the exported
  schema matches `LikeC4Model.create`. Drift-guarded by
  `test/c4-likec4-version-pin.test.ts` (fails CI if the pins diverge).
- **Cost — latency on the save path:** multi-second worst case, bounded by
  `RENDER_TIMEOUT_MS=25s` + a concurrency gate (default 2, env
  `C4_RENDER_CONCURRENCY`). `maxDuration=60` on the PUT route is a forward-compat
  platform hint; the in-code timeout is the real bound under the custom server.

## Amendment — 2026-09-22 (#8542)

`renderC4Model` no longer returns the CLI's bytes verbatim. After the elements gate, it returns
them in the canonical format from `lib/c4-canonical.mjs`: one value per line, with view hashes
blanked. It does this so the app and the repo/plugin writers emit identical files (ADR-235
amendment of the same date). A canonicalize failure maps to `io_error`, and nothing is committed.

## Amendment — 2026-09-24 (#8623): the render input is the committed source set, fetched from GitHub; never the tenant workspace

**Invariant.** Tenant workspace content — the worktree **and** its `.git` — is untrusted input to
any server-side tool. A sandboxed agent can write it (`allowWrite: [workspacePath]`; the Agent SDK's
built-in deny list covers `.git/hooks` and `.git/config` but not `.git/objects`, refs or `HEAD`).
GitHub is trusted only for the **modes and bytes at a fixed commit sha**, never for the content
itself: the tenant can push anything.

**Correction.** The Decision's SECURITY framing ("no command-injection or scope-escape surface
here") held for the argv and was false for the input directory. likec4 1.50.0 executes a
`likec4.config.{js,cjs,mjs,ts,cts,mts}` anywhere under its cwd, honours `.likec4rc` /
`likec4.config.json` `include.paths`, and follows symlinks. Measured with the pinned binary and the
server's argv/env: a tracked config in the diagrams folder or a subfolder ran (sentinel written);
a symlinked directory's and an `include.paths` directory's elements reached the exported model.
The acceptance suite was RED on `renderC4Model(workspacePath)` as it stood at `main` `ca83c8edf0`.

**Decision.** `renderC4Model(stage)` takes no workspace path. It creates a `mkdtemp` directory
under a server-private staging root (`server/c4-staging-root.ts`, default
`~/.cache/soleur-c4-render`, never `os.tmpdir()`; the root must be a real directory owned by the
server's uid), lets `stage` fill `<dir>/src` **before** taking a render slot and under a 10 s
deadline that aborts in-flight requests, re-verifies after taking the slot that `<dir>/src` holds
exactly the staged files, then spawns likec4 with `cwd = <dir>/src`, `-o <dir>/model.likec4.json`
and `HOME = <dir>` (node's module fallback would otherwise execute `$HOME/.node_modules`
packages, measured). In production `stage` is
`stageCommittedC4Sources` (`server/c4-stage-sources.ts`): it lists the diagrams subtree of the
commit GitHub returned for the `.c4` write (Contents API for the folder's type and tree sha, then
the recursive Trees API for true modes), refuses likec4 configs (all nine names), symlinks,
submodules, a truncated listing, more than 50 sources or more than 4 MiB of sources as
`unsafe_source` **before any blob is fetched**, then fetches only regular-file
`.c4`/`.likec4`/`.like-c4` blobs (at most 8 in flight, each verified against its git blob sha and
cached by sha; the bytes just committed are not re-downloaded) and writes them `wx`/`0600`. The extension
allowlist is the security control; the refusals exist so the user is told (a warning-level Sentry
event and a class-specific `rerenderDiagnostic`) instead of getting a model that differs from what
the repo declares. The staging root is created and added to the agent sandbox's `denyRead`, so a
tenant's agent (every session built by `buildAgentSandboxConfig`) can neither write a config into a
stage between staging and spawn nor read another tenant's staged sources; the sandbox canary
placeholders it (ADR-079 amendment of the same date).

The model commit is conditioned on the SOURCE SET: before the PUT the writer re-reads HEAD's
diagrams listing and requires its source set (path + blob sha pairs) to equal the rendered one;
otherwise a newer source change is on HEAD and this render is superseded (`logger.warn
event=c4_rerender_superseded`, no Sentry, no diagnostic — a newer save through the editor or
Concierge renders its own; a change pushed from outside Soleur is picked up by the next save). The
PUT carries HEAD's model sha from that same listing, so a model committed in between fails it
(409/422) and the check runs once more. Comparing sources, not model bytes, is what stops an older
render landing after an undo: an undo restores the old model bytes, never the old source set.

**Alternatives rejected.** Rendering inside the bwrap agent sandbox (contains execution instead of
removing the config from the input; sandbox orchestration on a synchronous save path). Reading the
local object store with per-object hash verification (the agent can write `.git/objects`, refs,
`HEAD` and `objects/info/alternates`; correctness would need Merkle verification, git env
hardening and alternates/gitfile/promisor handling, against ~3 API calls). Staging from the
worktree with `lstat`/`O_NOFOLLOW` (includes untracked agent-written files; TOCTOU against a
writing agent). Silently skipping configs (commits a model different from the repo's).

**Residuals.** The likec4 child still runs as the app's uid; with no config it only parses DSL,
bounded by the spawn timeout. Wrapping it in bwrap is defence in depth, tracked as #8696. A `.c4`
with a relative `icon` path bakes the random staging path into the model (it already baked the
workspace path). A `file://` icon URI under the stage is rewritten to a stable `/c4-sources` root so the committed
model does not change on every save. The editor's staleness banner copy is tracked as #8695. `syncWorkspace`'s
`git pull` in the tenant workspace is a separate surface, measured separately.

> **Superseded 2026-09-24 (#8696, #8695):** the first two sentences of the Residuals paragraph above
> (the child runs as the app's uid unsandboxed; bwrap tracked as #8696) and the banner-copy sentence
> (#8695) are resolved by the amendment below: the child still runs as the same uid, but inside a
> sandbox that bounds what it can reach. The icon and `syncWorkspace` sentences still stand.

## Amendment — 2026-09-24 (#8696, #8695): render child sandboxed; wasm layout pinned

**Decision.** The likec4 child runs through one launch chain, every binary by absolute path
(`server/c4-render.ts`, `sandboxLaunch`, `buildLikeC4SandboxArgv`, `renderCommand`; one `spawn(`
site):

`/usr/bin/bash -c CLOSE_FDS_SCRIPT` → `/usr/bin/choom -n 1000` → `/usr/bin/nice -n 10` →
`/usr/bin/bwrap <argv>` → `/usr/bin/prlimit --nproc=64` → `/usr/bin/sh -c RENDER_SCRIPT node likec4`

- **bash** first closes every fd above 3 (fd 3 is bwrap's status pipe): bwrap and libuv close
  nothing, so an fd the server holds without close-on-exec would otherwise reach the child
  (measured: a secret file's fd was readable inside the sandbox; with the step, it is not). bash,
  not dash: dash redirections reach only fds 0-9.
- **choom** (needs `/proc`, so outside) makes the render the OOM killer's first choice over the
  server; **nice** keeps a layout from competing with the server's event loop at equal priority.
- **bwrap**: `--die-with-parent --new-session`; `--unshare-user/pid/net/ipc/uts` (user/pid/net are
  the set the deploy canary proves for the Agent SDK argv, ADR-079; ipc/uts are admitted by the same
  seccomp `CLONE_NEWUSER` rule and proved by the boot self-probe); `--json-status-fd 3`.
- An **allowlisted root**: `--ro-bind /usr /usr`, merged-usr symlinks for `/bin /lib /lib64 /sbin`,
  and `--ro-bind` of `/etc/ld.so.cache`, `/etc/passwd`, `/etc/group` (likec4 calls `os.userInfo()`
  at import). An allowlist rather than `--ro-bind / /` plus masks: the next mount added to the
  container is excluded by construction.
- **No `/proc`.** `--proc /proc` is EPERM in this Docker setup, and binding the parent's `/proc`
  (as the SDK argv does) would expose `/proc/<server-pid>/environ`.
- **No writable bind of the host.** `/dev`, then sized tmpfs for `/dev/shm`, `/tmp` and `/c4-home`
  (16 MiB each) and for `/c4-out` (24 MiB, just above the 20 MiB read cap); the staged sources
  `--ro-bind`ed at `/c4-sources` (the cwd); `--remount-ro /dev` and `--remount-ro /` after every
  mount. Worst-case RAM held in sandbox tmpfs: pool size (2) × 72 MiB = 144 MiB.
- `--clearenv` plus exactly `PATH`, `HOME=/c4-home`, `TMPDIR=/tmp`, `LANG=C.UTF-8` (bwrap adds
  `PWD`). bwrap's own environment is the existing allow-list, so it never sees a secret.
- **Output over stdout.** `RENDER_SCRIPT` exports to `/c4-out/model.likec4.json` and then
  `exec cat`s it; node and the likec4 entry reach the static script only as `$0`/`$1`. The host
  counts stdout bytes as they arrive and kills the sandbox past 20 MiB; an empty stdout is
  rejected. Stdout is the trust boundary: nothing the child writes lands on the host disk, which
  removes the planted-symlink / FIFO / disk-fill / `rm`-cost surface of a writable bind (measured:
  a 200 MB `dd` into `/c4-out` stops at the tmpfs size and the host stage stays untouched).
- **Status record.** bwrap writes `{"exit-code": N}` only after the child it set up has run and
  closes that fd in the child before exec. A non-zero exit with no such record is `sandbox_error`
  (setup failed); with one it is `non_zero_exit`. A child cannot forge the distinction.
- Outside production only, the install prefixes of node and likec4 are bound read-only (CI's node
  lives under `/opt/hostedtoolcache`); a prefix too shallow to bind (`/`) refuses the render in any
  environment. **Production pin:** with `NODE_ENV=production`, every launcher, node and the likec4
  entry must resolve under `/usr` and no extra bind may exist, else `sandbox_error` without
  spawning.

**Fail closed.** Every sandbox failure (a launcher missing, setup failure, binaries unresolvable or
outside `/usr`, a sandbox that does not exit) is `sandbox_error` → the internal diagnostic; the
`.c4` is still committed. `C4_RENDER_SANDBOX=off` selects a direct spawn (still `--no-use-dot`) only
when `NODE_ENV !== "production"`; there, likec4 writes to a host directory and the model is read
through one fd opened `O_RDONLY|O_NOFOLLOW|O_NONBLOCK`, `fstat`-checked as a regular file within
the cap (`readRenderOutput`). There is no other unsandboxed path.

**A sandbox that does not exit.** After a timeout the host waits up to 5 s for `close` (every
sandbox process gone). If it never comes, the stage and the render slot are both kept until that
late exit, and the stale-stage sweep skips the stage, so neither the pool nor the sweep treats a
live sandbox as gone.

**Wasm layout pinned; zero-view models refused.** likec4 1.50.0 defaults `--use-dot` to true when
it detects a container (`/.dockerenv`). The runner image has no graphviz, so every production
render since #4964 laid out with a missing binary: exit 0, all elements, **zero views**, which the
elements-only gate committed. `--no-use-dot` pins wasm layout (the same engine the plugin's
regenerator uses outside containers), and a views gate returns `layout_failed` (internal diagnostic,
previous model kept) for any export without a non-empty `views` object. A successful layout always
emits at least `index`, including for a source with no `views {}` block (tested against the real
binary), so this never blames the user's source. A read-only census on 2026-09-24 found one external
tenant repository with a committed zero-view model (#8740).

**Render pool.** This module is bundled twice into one process (the custom server via the
Concierge tool, the Next route), so the pool — its size included — lives on
`globalThis[Symbol.for("soleur.c4RenderPool")]`: one `POOL_SIZE` (default 2) per process. A render
waits at most 20 s for a slot (two concurrent layouts take ~12.5 s), then returns `timeout` with
class `slot-wait`, a Sentry warning (load, not a defect) and its own "renderer is busy, save again
in a moment" diagnostic. Render-phase worst case: stage 10 s + slot 20 s + spawn 25 s + kill grace
5 s + `rm` ≈ 61 s; the PUT adds the source commit, syncs, HEAD re-lists and the model commit. The
route's `maxDuration=60` is a hint the custom server does not enforce; the hard cutoff is the
proxy's 100 s origin timeout.

**Observability.** Failures reach Sentry via `reportSilentFallback(null, …)` (a real `Error` loses
its tags to the pino mirror, #8629). Sentry groups a `captureMessage` by its TEXT, not its tags, so
the message carries the class: `c4 re-render failed: <phase>/<reason>/<class>` (and
`c4 render sandbox self-probe failed: <reason>/<class>`), and each class opens its own issue and
fires the default first-seen alert; `reason`, `phase` and `detail_class` are also tags.
Failure classes: `bwrap-setup`, `launcher-enoent`, `outside-usr`, `not-resolvable`, `sandbox-no-exit`, `spawn-timeout`, `killed`, `output-rejected`, `zero-views`, `slot-wait`, `likec4-exit`, `other`.
**Boot self-probe:** `verifyC4RenderSandboxOnce()` runs inside the server's `listen` callback in
production, never awaited, and renders a 2-element fixture through the same launch chain — in the
real container, under the real seccomp and AppArmor profiles, on every start (best effort on the
short-lived canary container). Success emits a Sentry info event `event_type:c4-sandbox-probe`
(info pino lines never reach Better Stack); failure emits `op=sandbox-selfprobe`. It is report-only:
it never gates a deploy (learning 2026-06-04: dark-launch a new probe report-only first). It also
reports, by count and kind only, any fd ≥ 3 the server holds without close-on-exec: the render's
launch chain closes them, but other spawners (the Agent SDK's bwrap) do not.

**Banner (#8695).** The save's `rerenderDiagnostic` now reaches the staleness banner, whose second
line states it. With no reason (only a supersede by a newer source change) it says this save did not
update the diagram and to save again — nothing on the page refreshes by itself, and the newer change
may never render there. Save stays enabled for an unchanged file while the diagram is stale. The
Concierge's `RERENDER_OUTCOME_GUIDANCE` says the same. A resync failure after a committed model now
carries the retry diagnostic.

**Measurements** (replica of the runner stage: `node:22-slim@sha256:4f77a690…` + `likec4@1.50.0` +
apt `bubblewrap` **0.8.0**, `--security-opt seccomp=infra/seccomp-bwrap.json`, `--cpus 2 --memory
2g`, this repo's 82-view model; AppArmor not loaded on the measuring host — the boot probe closes
that gap in the real container). CI runs a newer bwrap from `ubuntu-latest`; every option used
exists in 0.8.0.

| Measurement | Result |
|---|---|
| tmpfs `/c4-out` + model over stdout, repo model | rc 0, 1.2 MB, 82 views, 4.5 s; host stage untouched |
| sandboxed vs unsandboxed output | byte-identical (bind-out variant, same argv otherwise) |
| peak scratch tmpfs use (`du -sb`) | `/tmp` 60 B, `/c4-home` 160 B, `/dev/shm` 40 B |
| unsandboxed, no flag (production before this change) | rc 0, **0 views**, ~20k stderr lines (`dot` not found) |
| two concurrent renders | 12.5 s wall, cgroup `memory.peak` 366 MiB |
| `--json-status-fd` | `child-pid` is written even when setup fails; `exit-code` only after the child ran; a payload printing `bwrap: forged` and exiting 7 records `exit-code: 7` |
| inherited non-CLOEXEC fd | readable inside without the bash step; gone with it |
| `prlimit --nproc=64` inside | a fork loop capped at 61; a concurrent host spawn succeeded; likec4 renders down to `--nproc=12` |
| `choom -n 1000` outside | sandboxed process `oom_score_adj=1000` |
| `setpriv -d` inside | `no_new_privs: 1` |
| writes | `/`, `/dev`, `/c4-sources` read-only; `/tmp`, `/c4-home`, `/dev/shm`, `/c4-out` writable (tmpfs); `/workspaces`, `/app`, `/proc` absent |
| `--disable-userns` | fails on 0.8.0 under the seccomp profile: `cannot open /proc/sys/user/max_user_namespaces: Read-only file system` |

**Alternatives rejected.** A writable host bind for `/c4-out`, even capped with `prlimit --fsize`
(file and inode count stay unbounded, and the host-side symlink/FIFO/`rm` surface remains);
deny-list root (`--ro-bind / /` + masks); `--proc /proc` (EPERM); the parent `/proc` (exposes
environ); a per-spawn fail-closed fd scan (one legitimately inherited fd would stop every render);
`--disable-userns` (fails here); `RLIMIT_AS` (V8/wasm reserve large virtual ranges); a container
`--pids-limit` (host-wide change for one render); a deploy-canary row as a gate (couples rollback to
an unproven probe; promote once the boot probe has a clean record); a dedicated IaC Sentry alert
(the class-bearing message plus the first-seen route covers it); falling back to an unsandboxed spawn
(a silent downgrade); installing graphviz instead of `--no-use-dot` (a second layout engine diverging
from the plugin regenerator's).

**Residuals.** The child can create nested user namespaces (seccomp allows `CLONE_NEWUSER`;
`--disable-userns` fails on 0.8.0, measured) and so reach namespace-scoped kernel surface such as
nf_tables. The agent sandbox on the same replica has the same exposure, so the fix is one shared
`bwrap --seccomp` filter for both, tracked with the agent sandbox's inherited-fd gap in #8752. Memory is bounded by the container `--memory`
cap and the sandbox tmpfs sizes, not per render. A Concierge `edit_c4_diagram` completing while the
editor is open does not reload it (#8739).

## Addendum — 2026-09-25 (#8740): zero-view models detected on read

> **Superseded in part 2026-09-26 (#8861):** the plugin writers named below now carry
> `--no-use-dot` and a views-nonempty gate, and the writer census in
> `plugins/soleur/test/c4-canonical.test.ts` pins both per writer. The read-side
> detection below remains load-bearing for zero-view models committed before the fix.

The 2026-09-24 "zero-view models refused" gate covers the server writer (`server/c4-render.ts`)
only. The plugin writers (`plugins/soleur/scripts/render-c4-model.sh`,
`generate-c4-from-components.ts`) still run `likec4 export json` without `--no-use-dot` or a views
gate, so run inside a container without graphviz they can still commit a zero-view model (#8861),
and models committed before the fix stay in tenant repositories. The 2026-09-25 census found one, in an external tenant repository.

`GET /api/kb/c4/project` therefore detects the state on read, from any writer: when the committed
model has a non-empty plain-object `elements` and no views, it returns one model-level diagnostic
(`line: 0`, `sourceFsPath: model.likec4.json`) in its `diagnostics` array and emits a debounced
warning (`feature=c4-project-read`, `op=zero-view-model`, keyed on workspace and model path). The
copy says the saved layout is incomplete and that this is not caused by the diagram source (the
source is not validated on this path), and names the fix: a Concierge re-render in the diagrams
folder, a re-run of the export elsewhere. The Concierge prompt addendum carries the same reading
and re-renders by appending one `//` comment line to the smallest `.c4` file in that folder. The
public share route (`app/api/shared/[token]/c4`) neither shows nor reports the state. No write goes
to the tenant repository. #8740 stays open until a read-only census re-run finds no zero-view model:
a quiet Sentry window is not accepted as repair evidence, because the viewer is flag-gated to
`role-dev` (`c4-visualizer`) and the affected tenant cannot reach it.

## Addendum — 2026-09-26 (#8966): staleness is derived on every read, not an event

Before this amendment the stale-diagram banner was a losable client `useState` fed by save
outcomes and `c4_diagram_saved` frames — a dropped frame, a remount, or an out-of-band source
push left a stale diagram unbannered. `GET /api/kb/c4/project` now DERIVES the verdict on
every read (`server/c4-staleness.ts`, wired into the project route): the dir listing AT the
newest `model.likec4.json` commit — one `contents/<dir>?ref=<commitSha>` call, the pattern
`listInner` already relies on — is content-diffed against the Contents listing the route
already fetched. Only likec4 sources (`LIKEC4_SOURCE_EXTENSIONS`) and subdirectory tree shas
participate at the top level; where a subdir's tree sha differs the compare recurses once
per side (`git/trees/{sha}?recursive=1`) and keys only `isSourceName`/`!underIgnoredDir`
paths — so a `.md`, a config file, or a nested node_modules inside a subdir cannot flag a
false stale, and ignored dirs apply at every depth exactly as likec4's crawl does. This is a
sha/set comparison, never date-ordered.

The writer's own two-commit window is the one race left: `c4-writer.ts` commits the `.c4`
source first and the model in a second commit, so a GET landing between them sees "new
source, old model" during a save that is SUCCEEDING. A diff whose dir tip is younger than
the render budget (`STALE_GRACE_MS` = 120 s, sized off `c4-render.ts`'s ~61 s worst-case
stage+slot+spawn window plus commit/propagation slack) suppresses the verdict — the saver's
own post-return reload re-reads once the model commit has landed, so the suppression
self-corrects. The trade, named: suppression also delays a genuine out-of-band push by up
to the window (its dir tip is equally young), and the probe keys on ANY dir-touching commit,
so a young `.md` or model commit can mask an older source diff — bounded to the window plus
time-to-next-read, both self-correcting. Every derivation failure — transport, a Contents
listing that is not a directory, a truncated recursive subdir tree, a dir with no model
commit — answers ABSENT and is reported (`feature=c4-project-read`, `op=stale-derivation`,
debounced per installation+dir); a soft deadline (`STALE_DEADLINE_MS` = 10 s) bounds the
whole leg since it shares the GET's Promise.all — overrun answers ABSENT too. Absent is
never normalized to `false`, which would let an underived read clear a banner a dropped
frame earned.

Client precedence is a union at render: `stale` present ⇒ authoritative (a `false` clears a
frame-set banner, a `true` resurrects it on remount or out-of-band push) AND retires the
outcome fallback, so a later ABSENT answer cannot resurrect a banner the verdict overrode;
absent ⇒ the frame/outcome state applies, EXCEPT the supersede shape (`rerendered:false`
with no diagnostic), which never self-sets — a superseding save's model commit is already
live.
`c4-workspace.tsx` and `c4-diagram.tsx` share `staleOutcomeVerdict`/`staleActionLine` in
`c4-diagnostics.tsx` so the two consumers cannot drift; the banner's line 2 is resolved by
the `c4-edit` flag and the folder, so flag-off users are pointed at the Concierge (or the
repo export for non-canonical dirs) instead of a dead Save affordance. No WS schema, PUT, or
share-route change; the public share route still omits `stale`. The emit site counts all
three outcomes (`feature=c4-save-outcome`, `outcome=rerendered|rerendered-false|emit-failed`)
so the silent-fallback incidence is readable as a rate.

## Addendum — 2026-10-04 (#9343): the release image carries the same frozen pair; the install stays global, not locked

The Dockerfile's `likec4` install now carries `--before=2026-09-28`, the same literal as every
CI site (#9300), as a sixth site in `c4-likec4-version-pin.test.ts`. Both global CLI installs moved into a
`cli-tools` stage that `runner` is built `FROM`, so CI can build exactly that stage on every pull request
(`web-platform-build`, no cache, about a minute). The stage move alone changes no layer; the install-line
edits re-key the likec4 layer and everything after it once.

- **Global install, not a lock.** `npm install -g` ignores lockfiles. This ADR chose a global install so that
  vite/esbuild stay out of production deps and `npm ci` lockfile parity is untouched (Key constraint 1). The
  lock-based alternative was measured in the #9300 plan
  (`knowledge-base/project/plans/archive/20261001-091701-2026-10-01-fix-ci-pin-likec4-transitive-deps-plan.md`,
  real binary, real bwrap, 2026-10-01): a lockfile in a tools package hoists likec4's dependencies into sibling
  `node_modules/*` directories, `server/c4-render.ts` binds only the likec4 package directory into the sandbox,
  and 5 of the 15 `c4-render-tenant-config` tests fail, where the global install layout passes 15 of 15. A lock
  also cannot be consumed by the `npx` call sites. So "or an equivalent lock" was considered and measured,
  not skipped.
- **`@anthropic-ai/claude-code` has no `--before`, on purpose.** Its tree is the package plus its exact-pinned
  platform packages and nothing floating (asserted offline against the lock in
  `claude-cli-pin-knows-models.test.ts`), and a date-only value is midnight-exclusive, so
  `--before=2026-09-28` fails ETARGET on a version published that afternoon.
- **`--ignore-scripts` on the likec4 install, at every site.** The only install script that runs on linux in its
  tree is esbuild's postinstall (`fsevents` has one too, darwin-only), which is not needed: the binary comes from the `@esbuild/<platform>` optional dependency, and a
  scripts-off `likec4 export json --no-use-dot` renders (verified for the #9343 ruling). The CI and monitor
  sites carry the same flag so the binary the tests exercise is the binary the image ships. The claude-code
  install keeps lifecycle scripts: its postinstall places the native binary.
- **`--before` bounds recency, not integrity.** A global install has no lock hashes, so the registry is trusted
  at install time, and the frozen likec4 tree is invisible to Dependabot; the owner of an advisory against it is
  whoever bumps likec4 or triages one.

## Addendum — 2026-10-06 (#8752): nested user namespaces denied; the shared filter covers both sandbox paths

The original **Residuals** row — "the child can create nested user namespaces (seccomp allows
`CLONE_NEWUSER`; `--disable-userns` fails on 0.8.0, measured) and so reach namespace-scoped kernel
surface such as nf_tables" — is **closed** by the shared artifact
`apps/web-platform/infra/bwrap-userns-clone3-deny.bpf` (generated by
`apps/web-platform/scripts/gen-bwrap-userns-seccomp.mjs`; a label-resolved mini-assembler, byte-parity
`--check` asserted in `test/bwrap-userns-seccomp.test.ts`):

- **C4 render path:** `CLOSE_FDS_SCRIPT` opens the artifact on fd 9 after the inherited-fd sweep
  (fail-closed `exit 65` when unreadable) and `buildLikeC4SandboxArgv` carries `--seccomp 9`.
- **Agent SDK path:** the SDK owns its bwrap argv (PATH-resolved spawn, `--args <fd>` transport), so a
  bash PATH shim at `infra/bwrap-shim/bwrap` → `/usr/local/bin/bwrap` closes fds not referenced by the
  argv, injects the same filter via `--add-seccomp-fd` (repeatable; stacks with a future SDK filter,
  loudly conflicts with a hypothetical SDK `--seccomp`), and execs the real `/usr/bin/bwrap`. This also
  closes the second residual — inherited non-CLOEXEC fds reaching the agent sandbox — for every
  non-argv-referenced fd.
- **Filter semantics:** `clone3` → `ENOSYS` (its flags live in a userspace struct seccomp cannot
  inspect; ENOSYS — not EPERM — preserves glibc `posix_spawn`'s `clone` fallback, the moby#42680
  failure shape). `clone`/`unshare` carrying `CLONE_NEWUSER` → `EPERM`; arch-gated; default ALLOW.
- **Deploy canary:** `sandbox-canary.mjs --replay` gains four derived probes — `unshare -U` inside
  must EPERM (`userns_filter_bypass`), a forked child must run (`userns_filter_overbroad`), the
  in-sandbox fd census — carrying a deliberately unreferenced fd the shim must sweep — stays at
  `4 + #(fd-valued argv options)` (`fd_hygiene_bypass`), and a real `--args <fd>` transport spawn
  must succeed (`args_fd_closed`); a `bwrap-shim:` refusal classifies as `bwrap_shim_refused`.
- **Probe note:** the plan's `unshare -m` control was measured unfit — the payload runs
  capability-free (bwrap zeroes the capset before exec), so a nested `CLONE_NEWNS`
  needs a `CAP_SYS_ADMIN` it never holds: EPERM on every kernel (kernel 7.2.5 / bwrap 0.12). The
  over-broad control is a real fork instead.

## Amendment — 2026-11-09 (#9600): the agent's own git invocation treats the workspace `.git` as untrusted too

The 2026-09-24 invariant above ("tenant workspace content — the worktree **and** its `.git` — is
untrusted input") was recorded for the server-side render path, and its parenthetical ("the built-in
deny list covers `.git/hooks` and `.git/config` …") must not be read as the whole control for the
agent's own git reads. Measured with real git on 2026-11-09 (`apps/web-platform/test/safe-bash-git-config-exec.test.ts`):
a repo-local config makes even the auto-approved `git status`, `git diff` and `git show` execute a
helper (`core.fsmonitor`, `diff.external`, textconv, `filter.*.clean`, `gpg.program`; with
`log.showSignature` also a bare `git log` of a signed commit), and a bare repository **committed** into
the connected repo is a working config carrier after a plain clone, reached by the already-approved
`cd <dir> && git diff`. A flag denylist therefore cannot close it. Three controls ship together, ranked
by what they cover:

1. **Env pin (primary).** `buildAgentEnv` sets, for every tenant Concierge session, git-auth or not,
   `safe.bareRepository=explicit` (protected configuration, so repo-local config cannot undo it; git
   then REFUSES such a directory with a fatal error rather than ignoring it), `GIT_CONFIG_NOSYSTEM=1`,
   and `GIT_CONFIG_GLOBAL` pointed at an image-owned, identity-only file
   (`/usr/local/share/soleur/agent.gitconfig`, bound read-only under `/usr`) instead of HOME's writable
   gitconfig. It is not `/dev/null`: that would strip the fallback commit identity from sessions with no
   git-auth and no seeded workspace identity (Start-Fresh workspaces, users with no email), and a
   workspace's own local identity still beats the file. The pin is a no-op below git 2.38, so the
   runner image asserts the floor at build time (`apps/web-platform/Dockerfile`). Scope: sessions built
   by `buildAgentEnv`; the cron/Inngest agents build their own env (ADR-277) and are not covered.
2. **File-tool guard (secondary).** `Write`, `Edit` and `NotebookEdit` are refused on any `.git` path
   component (case-insensitive, any depth) at both enforcement points, the PreToolUse sandbox hook and
   `canUseTool` (`server/git-carrier-guard.ts`). The path is resolved top-down the way the kernel
   resolves it, expanding symlinks from their `readlink` text, so a dangling link whose target names a
   `.git` member is refused; anything the walk cannot decide fails closed.
3. **Closed flag grammar (tertiary).** `git log|diff|show` accept only the flags in `GIT_READ_FLAG`
   (`server/safe-bash.ts`); every other flag falls to the review card, never a hard deny. A flag outside
   the list is "not yet measured", not "known dangerous"; the `safe-bash-git-flag-fallthrough` event
   names the rejected flag so the list is widened by evidence.

The honest claim is narrower than "the carrier is closed": no auto-approved `log|diff|show` carries an
exec-requesting flag, the agent's own git refuses a committed bare repository and reads no HOME or
system gitconfig, and file tools cannot write into `.git`. Bare `git diff` and `git status` still
execute a config that is present. `Ref #9600`, not `Closes`, until the built image's `git --version` is
measured at 2.38 or later with the real-git tests passing on it, and the in-sandbox delivery of the pin
(`printenv GIT_CONFIG_COUNT` inside the sandbox) is probed.

**Where the controls do not bind.** The grammar sits in `isBashCommandSafe`, which ADR-284 places
before the destroy-ask lane and the `bash_autonomous` bypass. Under that default-on bypass every
non-blocked Bash command is allowed and under a batch approval grant the approved `git <verb>` prefix is
allowed, so there only the env pin and the file-tool guard hold.

**Residuals (recorded, not closed by this change):**

- Bash-created `.git` members. The CLI sandbox's built-in deny-write names `.git/hooks` and
  `.git/config`; whether the sandbox can write `.git/commondir`, `.git/info/attributes`,
  `.git/modules/*/config` or `.git/config.worktree` is unmeasured. A `commondir` redirect to an
  attacker-authored directory was measured to run `core.fsmonitor` under the pin. `agent-runner-sandbox-config.ts`
  exposes no `denyWrite` expression, so closing this is a separate SDK-settings change.
- The pointee of a nested `sub/.git` gitdir file is not a `.git` component and is Write-authorable.
- Hardlinks to `.git` files. The CLI-side behaviour of the same file-tool write is unmeasured, so the
  guard is the sole barrier on that path.
- Host-side git in tenant workspaces, outside the sandbox and with the server's environment, is
  unchanged except `inflight-checkpoint`'s plumbing git (which runs on every session abort) now carries
  the shared hardening args: `session-sync` `runConnectedRepoGit` (add, commit, hooks),
  `ensure-workspace-repo` `realLocalGit`, `git-data-replication`, and the legacy `gitWithInstallationAuth`
  and its callers. Even the hardened call does not cover `filter.*` drivers, `.git/info/attributes` or a
  tracked `.gitattributes`. This exposure predates the change and reaches server secrets; the earlier
  "sandbox-contained, not cross-tenant" framing applies to the agent's own git only.
- > **Superseded in part, 2026-11-09 follow-on (Ref #9601), the host-side git bullet above:** the consumers it
  > lists, plus the git-data key-auth push and fetch, `workspace.ts` provisioning and the `context-queries-hook`
  > `ls-files`, now run through one leaf, `server/host-git.ts`: the shared hardening arguments,
  > `safe.bareRepository=explicit`, `protocol.ext.allow=never`, `core.alternateRefsCommand=`, signing off, and a scrubbed
  > environment with the image identity file as the global config. For a call with a workspace `cwd` it sets
  > `GIT_WORK_TREE`, `GIT_DIR` and `GIT_COMMON_DIR` to the workspace itself and REFUSES a `.git` that is a gitfile or a
  > symlink, any of whose first-level entries, any entry under `refs/` or `logs/` (walked recursively) or children of
  > `objects/` is a symlink, or that carries `commondir`,
  > `objects/info/alternates`, `http-alternates` or `info/grafts` (measured: each redirected a read or a write into another
  > repository). A preflight, not a structural control: a swap after the check is not covered (the `GIT_DIR` pin does not stop
  > `commondir` or a swapped symlink), and a live agent process defeats it quickly (measured: a swapped `refs/heads` symlink hit
  > within 87 ms), so it checks a pre-poisoned workspace, not a running agent. Not examined: symlinks below `objects/<xx>/` and
  > `modules/`. Structural options NOT done: freezing the sandbox around host git, or a server-private `GIT_DIR`. `GIT_ALLOW_PROTOCOL` is required on every
  > call: `https` (installation-auth), `ssh` (key-auth), `none` (every local-only consumer, which also stops a promisor
  > or `file` remote reached from a local verb). The git-data push goes to the explicit server-derived URL, and a
  > preflight guard (shared with the fetch) refuses any effective `url.*` rewrite and any `remote.<name>.*` key whose name is
  > URL-shaped (contains `/`, `:` or `@`; ordinary remotes such as `upstream` and `remote.pushDefault` are untouched) (git resolves a push or fetch argument as a remote NAME first, so a remote named by the
  > explicit URL defeated it; measured): the host-key pin limits which
  > host key is trusted, NOT which repository path on that host is written, so same-host cross-repo writes are limited by
  > the explicit URL plus that preflight, which is not a structural control (the receiving side checks fencing and
  > namespace per ref, not caller ownership, and there is one transport key). Correction of the premise above:
  > `inflight-checkpoint` spread `process.env`; it did not scrub it. Measured on git 2.56 and pinned by
  > `test/host-git-consumers-real-git.test.ts` and `test/host-git.test.ts`: closed are fsmonitor (in `.git/config`, in
  > `config.worktree`; through `commondir` it is refused), hooks, a signing program, a `core.worktree` redirect to another
  > directory, and the local-exec transports (`uploadpack` on a local-path or promisor remote, `ext::`,
  > `core.alternateRefsCommand`). The scrubbed environment hides server variables from a helper that reads ONLY ITS OWN
  > environment. It gives NO secrecy against a helper that reads the server's `/proc/<pid>/environ` (same uid; measured):
  > any carrier that still executes is a full same-uid compromise, including other tenants' workspace directories,
  > because the sandbox protects only the agent's own process tree. STILL OPEN, each a `RESIDUAL` row or a named
  > census item, not a control: `filter.*` drivers (through `.git/info/attributes`, `.git/config` or a tracked
  > `.gitattributes`), `merge.*.driver`, repo-config remote, proxy and TLS settings (`url.<x>.insteadOf` toward an https
  > host is followed on the legacy arm, and the askpass script answers for any host, so the installation token can be
  > sent to a rewritten host; the askpass body is shared with the operator-held isolated arm and is not edited here), and
  > the consumer's own auth variable (the installation token in the legacy arm; in the key-auth arm a helper that runs
  > can read the 0600 transport key file during the push). The foreign-gitdir refusal is measured for `session-sync`,
  > `ensureGitDataRemote`, `provisionWorkspace`, the worktree-config heal and the `context-queries-hook`; the other consumers
  > share the helper and the census, with no row naming a foreign store. Refusals are mirrored to Sentry (op `git-refused` from
  > `session-sync`, `workspace-provision` and `context-queries-hook`; `git_data_replication_refused` from replication). A
  > refused workspace stops syncing and provisioning git by design: no server code creates a gitfile, a symlink or `commondir`.
  > Sites that run host git on an agent-authored `.git` WITHOUT the shared hardening (census-only, not routed here):
  > `git-config-atomic.ts`, `git-worktree-validity.ts`, `push-branch.ts` (the file holds the
  > operator-held isolated push; its direct `cat-file` / `config user.*` calls run unhardened), and the cron helpers;
  > their writes follow a gitfile, symlink or `commondir` redirect (measured for `git-config-atomic` and the `push-branch` `config user.*` calls: each set the target repository's `user.name` through a symlinked `.git`). The implicit remotes the legacy arm resolves by name (`remote.origin.*`, `branch.<b>.remote`, e.g. through `include.path`) are not covered by the git-data guard (residual, same family as the askpass-for-any-host item). `--attr-source` was measured
  > and not adopted (partial; a new global option exits 129 on git 2.38/2.39). Structural options NOT done here: running
  > host git where the server's `/proc` entry is not visible (`bwrap --unshare-pid --proc`), a non-dumpable server
  > (`PR_SET_DUMPABLE=0`), and the isolated-`GIT_DIR` path (operator-held, unchanged).
- Scripts that assume a bare-root layout (`worktree-manager.sh` calls `git -C <bare common dir>
  rev-parse --is-bare-repository`) fail under `safe.bareRepository=explicit`; a normal-clone Concierge
  workspace is unaffected, and a legitimate bare repository needs `--git-dir` or `GIT_DIR`.
- Sessions that started before the deploy keep the old env until restart, and a workspace `.git/config`
  poisoned before the deploy is not scanned.
- In-session `git config --global ...` writes now fail (the pinned global file is read-only by design); a session that needs a global setting uses `--local` or a `-c` flag.
- Check-to-use gap: a symlink swapped between the guard's `lstat` walk and the CLI's `open(2)` by a concurrent Bash process (same class as the hardlink residual).
- Server-fixed writers that follow a committed symlink (`attachments/<convId>/`, `knowledge-base/overview/vision.md`) can land inside `.git/hooks` under names that are not hook names today; and the bundled CLI's own `git status`/`diff` subprocesses run outside the wrap with the agent env. Pager channels (`core.pager`, `pager.<verb>`) would run only under a PTY; safety rests on agent Bash stdout never being a TTY. The batch-approval prefix cache exists on the cc-dispatcher lineage only.
- `~/.gitconfig` is still bound read-write into every sandbox (`agent-outer-wrap.ts`) and HOME is shared across tenants; the agent's git no longer reads it, but host-side git that sets no `GIT_CONFIG_GLOBAL` and scripts that run `env -u GIT_CONFIG_GLOBAL` still do. In-session `gh auth setup-git`, `git lfs install` and `git config --global` writes fail by design.
- The in-sandbox delivery of the pin and the readability of the identity file are probed together by `printenv GIT_CONFIG_COUNT` and `git var GIT_AUTHOR_IDENT` inside a real sandbox (not yet run); an unreadable or missing global file is read as empty, which would only cost the fallback identity.

## Addendum — 2026-11-13 (#12600): `session-sync` no longer pushes through the legacy arm

Appended; no earlier text is edited. The host-side git consumer list in the 2026-11-09 amendment names
`session-sync` `runConnectedRepoGit` (add, commit, hooks) and "the legacy `gitWithInstallationAuth` and its callers".
For `session-sync`'s post-session push that is no longer so: its `ls-remote` and `push` run through the hardened arm
from a server-created isolated GIT_DIR (the push-side `--depth 1` side-branch fetch is removed, review round 1 ruling
D5d), and its hash checks, tree and commit builds run token-free there
(`server/git-isolated-local.ts`), never in the workspace. `runConnectedRepoGit` gained exactly two write verbs, each
behind an exact-argv guard: `unpack-objects -q` and `update-ref --no-deref` in two shapes (a CAS of
`refs/heads/<branch>` with a mandatory old value, and the tracking ref `refs/remotes/origin/<branch>`). `syncPull`
still uses the legacy arm (#12718). The reconcile self-heal in `syncWorkspace` (`server/workspace-sync.ts`) now runs
its local verbs (`rev-parse`, `status`, `rev-list`, `diff`, `branch`, `reset --hard`) through
`server/workspace-local-git.ts`. That runner is the shared host-git invocation with `GIT_ALLOW_PROTOCOL=none` and no
auth variable (ruling D6d). Before, they ran on the legacy arm and minted a token per call. Only `pull --ff-only`,
`fetch origin` and `symbolic-ref` stay on the legacy arm (X3). The `filter.*` residual of that amendment still holds
for those local verbs: a planted clean or smudge filter still runs, but without a token in its environment
(`test/workspace-sync-self-heal-real-git.test.ts`, known-positive first through the legacy arm). The exposure statement
of that amendment is otherwise unchanged.

## Addendum — 2026-12-13 (#13347): 0-byte SDK bwrap `objects/info/alternates` anchor and closed `HostGitRefusedError.detail`

Appended; no earlier text is edited. Ruled by the CTO agent on 2026-12-13 (persisted in `knowledge-base/project/specs/feat-one-shot-fix-13347-14085-git-dir-shape-overlay/decision-challenges.md`).

- **Narrow inert-anchor exception for `objects/info/alternates` only.** On Linux, vendored Claude CLI `2.1.321` (`@anthropic-ai/claude-agent-sdk@0.3.321`, `tengu_enchanted_kite`) pre-creates (measured again on 2026-12-25 on 2.1.354 / 0.3.354) a permanent 0-byte plain single-link `.git/objects/info/alternates` (`mode 0644`, `nlink=1`) as a `bwrap --ro-bind` mount anchor on every sandboxed turn. Real `git 2.56.1` treats a 0-byte regular `objects/info/alternates` as completely inert (cannot borrow foreign objects; `status`/`rev-parse`/`fsck` exit 0 with empty stderr). `apps/web-platform/server/host-git.ts` exports `isInertSandboxAlternatesAnchor(st)` (`!st.isSymbolicLink() && st.isFile() && st.size === 0 && st.nlink === 1`, requiring `lstatSync` input) and applies it strictly to `objects/info/alternates` inside `assertWorkspaceGitShape`. Non-empty (even 1-byte), symlinked, hardlinked (`nlink !== 1`), directory, FIFO/socket/device `objects/info/alternates` entries remain refused, and `commondir`, `objects/info/http-alternates`, and `info/grafts` remain unconditionally refused even at 0 bytes (`commondir` breaks real `git` with exit 128). `core.alternateRefsCommand=` remains in `HOST_GIT_EXTRA_ARGS` as defense-in-depth.
- **Closed path-free `HostGitRefusedError.detail`.** `HostGitRefusedError` carries an optional closed union `detail?: HostGitDirShapeDetail` (`not-dir`, `stat-error`, `readdir-error`, `symlink`, `walk-depth`, `walk-entries`, `redirect-commondir`, `redirect-alternates`, `redirect-http-alternates`, `redirect-grafts`), formatted as `host git refused: git-dir-shape (<detail>)` with zero filesystem paths or workspace IDs, and propagated in structured telemetry across all six host-git consumers (`connected-repo-git`, `worktree-config-seed`, `git-data-replication`, `context-queries-hook`, `workspace`, `session-sync`). `ensureGitDataRemote` preserves `{ cause: err }` so `replicateToGitData` unwraps and routes refusals under `op: "git_data_replication_refused"`.

## Addendum — 2026-12-30 (#12668): server git reads with a token that can only read

Appended; no earlier text is edited. The approval side of the change is in ADR-309, addendum of the same date.

- **Token.** `gitWithInstallationAuth` (`apps/web-platform/server/git-auth.ts`) asks for `contents: read` (`GIT_READ_TOKEN_PERMISSIONS`) for clone, pull, fetch, `ls-remote` and any verb it does not know. Only `push` gets the App's write permissions. An answer from GitHub with a wider level is refused: the token is given to nobody and its revocation is requested.
- **What this narrows.** The `filter.*` and merge-driver residual of the 2026-11-09 amendment stays open: git in the agent-writable workspace can still run a planted program as the server's user, and that program can reach the token of the call. After a pull or a fetch it finds a token that can read and not write. That token covers every repository of the installation, not only the connected one.
- **What stays.** The older runner's Owner-approved push sends a write token through the workspace's git config. Both parts are tracked in #14999, whose direction is the isolated git directory and a token for the connected repository only.
- **Related.** The shell's own read-only token can still open an issue on a public repository (#15000).

## Addendum — 2026-12-31 (#15052): fetches that git starts by itself

Appended; no earlier text is edited. Ruled by the CTO agent on 2026-12-31 (rulings K3 to K5, recorded with #15052).

- **What git does.** For a missing object, git starts a fetch child when the repo config names a promisor remote. A fetch also reads `fetch.bundleURI` from the repo config and downloads that address before it checks the transport. Measured on git 2.56.1 with dummy values: with curl 8.23, under `GIT_ALLOW_PROTOCOL=none`, that child still made the download, and a login request from the address ran the repo's own `credential.helper`. With curl 8.5 (CI) and 8.14 (Debian trixie, the base of the image) the same ban stopped the download, so on the `none` arm this route was not open in production. On the https arm an https address was sent the value that stands for the call's token.
- **What changed.** `hostGitInvocation` passes an empty `fetch.bundleURI` on every arm, and sets `GIT_NO_LAZY_FETCH=1` on the `none` arm. The transport ban stays. `buildSnapshotGitEnv` (`git-hardened-env.ts`) already set the same variable beside the ban.
- **Why the save fetches a damaged tag again.** With the variable, git answers "not a commit" for a tag in a promisor pack whose commit is missing, and the git-data save read that as "nothing to rescue". Without a promisor remote git gave this answer already before the change (measured), so the save could replace such a tag without a rescue. The save now fetches such a store tag again (`--refetch`) and rescues its commit before it replaces the tag. If the commit is still missing, the save stops with `tag_target_missing`.
- **Supersedes, for the `none` arm only.** Row C1 of the 2026-11-09 review round (`knowledge-base/project/specs/archive/20261110-132647-feat-one-shot-host-git-consumers-hardening/decision-challenges.md`) reads "`GIT_NO_LAZY_FETCH` not used (git 2.44, floor 2.38)". The floor is still 2.38 and an older git may not know the variable, so it is used in addition to the ban and the empty address, never instead of them.
- **Still open, all on the arms that carry a credential.** `url.<x>.insteadOf` toward an https host is followed. A promisor remote with an https address is contacted for a missing object, and it can ask for a login (contact and a username request were measured, delivery of a token was not). The variable is not set there: a pull in a partial clone needs that fetch (measured: exit 128 with the variable). The cause of both is that the askpass script answers for any host, tracked in #15053. The shared `GIT_HARDENING_ARGS` (cron helpers) does not carry the empty address.
- **Superseded since #14988.** The 2026-11-09 amendment lists `push-branch.ts` among the sites whose `cat-file` and `config user.*` calls run unhardened. Those calls now run through `runWorkspaceLocalGit`, which uses `hostGitInvocation`.
- **Narrows the 2026-11-09 amendment on hooks.** It lists hooks as closed on git 2.56. `core.hooksPath=/dev/null` closes the hooks directory only. Newer git also runs hooks that the repo config defines (`hook.<name>.command`); on 2.56.1 they ran through `hostGitInvocation` on `add`, `commit` and `status`. A released image (`v0.478.7`, git 2.47.3) did not run one. The gap opens with a git upgrade and is tracked in #15057.

## Addendum — 2027-01-01 (#15060): push-only `GIT_SHALLOW_FILE` typed option

Appended; no earlier text is edited. Ruled by the CTO agent on 2027-01-01 (rulings D4 and G5).

- **Typed push-only option, never `extraEnv`.** `GIT_SHALLOW_FILE` stays outside `ALLOWED_EXTRA_ENV` in `apps/web-platform/server/host-git.ts` so a fetch or `ls-remote` can never run with a false view of history. `hostGitInvocation` accepts a dedicated `pushShallowFile?: string` option that sets `GIT_SHALLOW_FILE` only when the git subcommand is `push`, `cwd` is set, and the path is absolute; any other combination throws `HostGitRefusedError("extra-env")`.
- **Caller-owned temporary file and store push overrides.** `gitWithPrivateKeyAuth` (`apps/web-platform/server/git-auth.ts`) accepts `shallowBoundaries?: readonly string[]` (40-hex commit ids, never a path; empty list allowed only when every refspec is a delete), destructures it before calling `execFile`, writes a mode-`0600` `.git-transport-<uuid>.shallow` file inside its existing `try`, and unlinks it in its existing `finally` alongside the key and known-hosts files. On store `push` calls it also passes `-c push.recurseSubmodules=no`, `-c push.followTags=false`, and `-c push.gpgSign=false` so workspace-level git config cannot silently skip the push or add hook-refused refs.
