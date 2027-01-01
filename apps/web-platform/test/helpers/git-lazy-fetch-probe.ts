// Behaviour probes for tests about fetches that git starts by itself. The suite's git floor is 2.38, and an older git may
// ignore GIT_NO_LAZY_FETCH or `fetch.bundleURI`. A probe answers what THIS git does, without the code under test.
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

/** An environment with none of our protections: PATH, an empty HOME, no system or global config. */
export function bareGitEnv(home: string): NodeJS.ProcessEnv {
  return { PATH: process.env.PATH ?? "/usr/bin:/bin", HOME: home, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_TERMINAL_PROMPT: "0" } as unknown as NodeJS.ProcessEnv;
}

/** A capability may be missing on a developer's old git; in CI that would hide a security row, so there it fails. */
export function capability(present: boolean, what: string): boolean {
  if (!present && process.env.CI) throw new Error(`this git lacks a behaviour the suite must test in CI: ${what}`);
  return present;
}

/** True when GIT_NO_LAZY_FETCH=1 stops git from starting a fetch for a missing object. */
export function gitHonoursNoLazyFetch(): boolean {
  const root = mkdtempSync(join(tmpdir(), "lazy-fetch-probe-"));
  try {
    const marker = join(root, "ran");
    const repo = join(root, "r");
    mkdirSync(repo);
    const env = bareGitEnv(root);
    const git = (args: string[], extra: Record<string, string> = {}) =>
      spawnSync("git", args, { cwd: repo, env: { ...env, ...extra }, timeout: 20_000 });
    git(["init", "-q"]);
    for (const [k, v] of [
      ["core.repositoryformatversion", "1"],
      ["extensions.partialClone", "p"],
      ["remote.p.promisor", "true"],
      ["remote.p.url", `ext::touch ${marker}`],
      ["protocol.ext.allow", "always"],
    ]) git(["config", k, v]);
    const absent = ["cat-file", "-e", "c".repeat(40)];
    git(absent);
    if (!existsSync(marker)) throw new Error("probe is dead: git started no fetch for a missing object");
    rmSync(marker);
    git(absent, { GIT_NO_LAZY_FETCH: "1" });
    return capability(!existsSync(marker), "GIT_NO_LAZY_FETCH");
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}
