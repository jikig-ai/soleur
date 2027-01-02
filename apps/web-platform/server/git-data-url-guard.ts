// Preflight for the git-data transport (Ref #9601). The key-auth arm pins the HOST key, not the repository path on that
// host, and `url.<base>.insteadOf` / `pushInsteadOf` in the workspace's (agent-writable) `.git/config` can rewrite an
// explicit git-data URL to another tenant's repository on the same host (measured: the push landed in the other repo).
// `-c` cannot unset these keys, so refuse when any `url.*` key is effective.
//
// ALSO refused: any `remote.<name>.*` key whose <name> is URL-shaped (contains `/`, `:` or `@`). Git resolves a push or
// fetch argument as a remote NAME first, so an agent-written `[remote "<the explicit URL>"] pushurl = <other repo>` section
// defeats the explicit-URL push (measured in review: the push landed in the other repository and the fetch pulled its refs).
// Ordinary remotes (`upstream`, `origin`) and `remote.pushDefault` are not touched: only a name equal to the argument can matter.
// NOT covered: the implicit remotes (`remote.origin.*`, `branch.<b>.remote`) the legacy arm resolves by name.
//
// A PREFLIGHT, NOT A STRUCTURAL CONTROL: a write between this check and the git call is not covered, and it reads only
// the effective config of the workspace. It is a leaf (host git only: no observability, no git-data-client import) so both the push
// side (git-data-replication) and the fetch side (git-data-client) can share it without an import cycle.
import { execFileSync } from "node:child_process";
import { ALLOW_PROTOCOL_NONE, hostGitInvocation } from "./host-git";
import { runWorkspaceLocalGit } from "./workspace-local-git";

/** Thrown when a `url.*` rewrite (or, before a fetch into a copy in use, a hook) is effective in the workspace config. Carries a count, never a key or value. */
export class GitDataUrlRewriteError extends Error {
  constructor(readonly keyCount: number) {
    super(`git-data: refused, the workspace config carries ${keyCount} url/remote rewrite or hook key(s)`);
    this.name = "GitDataUrlRewriteError";
  }
}

/** `remote.<name>.<var>` -> <name>; the name may itself contain dots (a URL), so strip the prefix and the last segment. */
function remoteNameOf(key: string): string | undefined {
  if (!key.startsWith("remote.")) return undefined;
  const rest = key.slice("remote.".length);
  const dot = rest.lastIndexOf(".");
  return dot < 0 ? undefined : rest.slice(0, dot);
}

const REWRITE_KEYS = "^(url|remote)\\.";
/** A newer git also runs the hooks that a config defines (`hook.<name>.command`), during a fetch too (#15006). */
const REWRITE_AND_HOOK_KEYS = "^(url|remote|hook)\\.";

/** NUL-separated key names (`--name-only -z`: no values, no whitespace parsing). */
const keyNames = (out: string): string[] => out.split("\0").filter((k) => k !== "");

function refuseRewrites(keys: readonly string[]): void {
  const rewrites = keys.filter((k) => {
    if (/^(url|hook)\./i.test(k)) return true;
    const name = remoteNameOf(k);
    return name !== undefined && /[/:@]/.test(name);
  });
  if (rewrites.length > 0) throw new GitDataUrlRewriteError(rewrites.length);
}

const CONFIG_READ_TIMEOUT_MS = 5_000;

/**
 * The effective config keys of a workspace whose name matches `pattern`, included files too (#15006, S4). It does not block the
 * event loop, which matters because the config can include a FIFO that never answers. Throws when git could not answer in time: a
 * caller must read that as "the key may be there".
 */
export async function matchingConfigKeys(workspacePath: string, pattern: string): Promise<string[]> {
  try {
    const out = await runWorkspaceLocalGit(["config", "--name-only", "-z", "--get-regexp", pattern], {
      cwd: workspacePath,
      timeout: CONFIG_READ_TIMEOUT_MS,
    });
    return keyNames(out.toString("utf8"));
  } catch (err) {
    // exit 1 = no matching key
    if ((err as { code?: unknown } | null)?.code === 1) return [];
    throw err;
  }
}

/**
 * {@link assertNoUrlRewrite} without blocking the event loop, for a session start in an existing copy. It refuses a hook in the
 * config as well; the synchronous form does not, because that would stop saves.
 */
export async function assertNoUrlRewriteAsync(workspacePath: string): Promise<void> {
  refuseRewrites(await matchingConfigKeys(workspacePath, REWRITE_AND_HOOK_KEYS));
}

export function assertNoUrlRewrite(workspacePath: string): void {
  const h = hostGitInvocation(["config", "--name-only", "-z", "--get-regexp", REWRITE_KEYS], { cwd: workspacePath, allowProtocol: ALLOW_PROTOCOL_NONE });
  let out = "";
  try {
    out = String(execFileSync("git", h.args, { cwd: workspacePath, env: h.env, stdio: "pipe", timeout: 5000 }) ?? "");
  } catch (err) {
    // exit 1 = no matching key: the expected, clean case. Anything else is a real failure and propagates.
    if ((err as { status?: number }).status === 1) return;
    throw err;
  }
  refuseRewrites(keyNames(out));
}
