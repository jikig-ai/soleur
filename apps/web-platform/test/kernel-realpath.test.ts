import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, relative } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { kernelRealpathOfTargetSync, kernelRealpathSync } from "../server/kernel-realpath.mjs";

const APP = join(__dirname, "..");
const codeOf = (fn: () => unknown) => {
  try {
    return `returned ${String(fn())}`;
  } catch (err) {
    return (err as NodeJS.ErrnoException).code;
  }
};

describe("kernel-realpath", () => {
  let root: string;
  beforeEach(() => {
    root = realpathSync(mkdtempSync(join(tmpdir(), "kernel-realpath-")));
    mkdirSync(join(root, "dir"));
    writeFileSync(join(root, "dir", "file"), "x");
    symlinkSync("dir", join(root, "link"));
    symlinkSync("missing", join(root, "dangling"));
    symlinkSync("loop", join(root, "loop"));
  });
  afterEach(() => rmSync(root, { recursive: true, force: true }));

  it("resolves files, directories and links as realpath does", () => {
    for (const p of ["dir/file", "link/file", "link", "."]) {
      expect(kernelRealpathSync(join(root, p)), p).toBe(realpathSync(join(root, p)));
      expect(kernelRealpathOfTargetSync(join(root, p)), p).toBe(realpathSync(join(root, p)));
    }
    expect(kernelRealpathOfTargetSync("/")).toBe("/");
  });

  it("puts the missing rest behind the real ancestor", () => {
    expect(kernelRealpathOfTargetSync(join(root, "link/new.md"))).toBe(join(root, "dir/new.md"));
    expect(kernelRealpathOfTargetSync(join(root, "link/a/b/c/new.md"))).toBe(join(root, "dir/a/b/c/new.md"));
    expect(kernelRealpathOfTargetSync("/soleur-does-not-exist/x")).toBe("/soleur-does-not-exist/x");
  });

  it.each([
    ["a link without a target", "dangling", "ENOENT"],
    ["a new file behind such a link", "dangling/new.md", "ENOENT"],
    ["a link to itself", "loop", "ELOOP"],
    ["a new file behind that link", "loop/new.md", "ELOOP"],
    ["a new file below a file", "dir/file/new.md", "ENOTDIR"],
    ["a text of 4,200 characters", "a/".repeat(2_100), "ENAMETOOLONG"],
  ])("throws for %s", (_name, p, code) => {
    expect(codeOf(() => kernelRealpathOfTargetSync(join(root, p)))).toBe(code);
  });

  it.runIf(process.platform === "linux")("does not wait for a FIFO, and refuses what has no path", () => {
    const fifo = join(root, "fifo");
    expect(spawnSync("mkfifo", [fifo]).status).toBe(0);
    // In a child with a time limit: a blocked open would hold this worker for good. A shell pipe is a descriptor without a name.
    const src = `import(${JSON.stringify(join(APP, "server/kernel-realpath.mjs"))}).then((m) => { for (const p of process.argv.slice(1)) { try { console.log(m.kernelRealpathSync(p)); } catch (e) { console.log(e.code); } } })`;
    const out = spawnSync("bash", ["-c", 'exec "$0" -e "$1" "$2" /proc/self/fd/0 < <(true)', process.execPath, src, fifo], { encoding: "utf8", timeout: 10_000 });
    expect(out.stdout.trim().split("\n")).toEqual([fifo, "ESTALE"]);
  });

  it.runIf(process.platform === "linux")("closes what it opens", () => {
    const open = () => readdirSync("/proc/self/fd").length;
    const before = open();
    for (let i = 0; i < 50; i++) kernelRealpathOfTargetSync(join(root, "link/new.md"));
    expect(open() - before).toBeLessThan(10);
  });

  it.runIf(process.platform === "linux").each([
    [2, "returned"],
    [3, "ESTALE"],
  ])("a file that is replaced during %i lookups gives: %s", async (replaced, result) => {
    let lookups = 0;
    vi.resetModules();
    vi.doMock("node:fs", async (original) => {
      const fs = await original<typeof import("node:fs")>();
      return { ...fs, lstatSync: (...a: Parameters<typeof fs.lstatSync>) => (++lookups <= replaced ? undefined : fs.lstatSync(...a)) };
    });
    try {
      const fresh = await import("../server/kernel-realpath.mjs");
      expect(codeOf(() => fresh.kernelRealpathSync(join(root, "link/file")))).toContain(result);
      expect(lookups).toBe(3);
    } finally {
      vi.doUnmock("node:fs");
      vi.resetModules();
    }
  });

  it("the cron Bash hook has the same functions", () => {
    const own = readFileSync(join(APP, "server/kernel-realpath.mjs"), "utf8");
    const hook = readFileSync(join(APP, "server/inngest/cron-bash-allowlist-hook.mjs"), "utf8");
    const start = hook.indexOf("const O_PATH");
    expect(start).toBeGreaterThan(-1);
    expect(hook.slice(start, hook.indexOf("// End of the copy.", start)).trim()).toBe(
      own.slice(own.indexOf("const O_PATH")).replaceAll("export function", "function").trim(),
    );
  });
});

// Every other synchronous realpath in the server's code, and who chooses its path. The real path of
// something that a session or a repository can shape comes from kernel-realpath.mjs. `realpath` of `fs/promises` runs outside the main thread and is not listed; the callback form
// `fs.realpath` does not, so it counts. The number is how often the file names them in code, imports included, so a new call in a
// listed file fails too. A count does not see a listed call that gets another path.
const OTHER_USES: Record<string, [number, string]> = {
  "lib/kb-semantic/embedder.mjs": [2, "model directory of the image"],
  "lib/kb-semantic/paths.mjs": [5, "workspace root; below it, fixed names that were checked with lstat first; hosts without /proc"],
  "server/agent-outer-wrap.ts": [4, "paths of the server: the workspace, the plugin, /usr, its HOME and fixed names in it; only with AGENT_OUTER_WRAP on"],
  "server/agent-sandbox-seccomp.ts": [2, "configured filter file"],
  "server/connected-repo-git.ts": [2, "workspace root"],
  "server/git-carrier-guard.ts": [2, "workspace root"],
  "server/git-env-paths.ts": [3, "paths of the server: TMPDIR, PATH, SSL_CERT_* and the roots of the tenants"],
  "server/git-isolated-push-dir.ts": [4, "paths of the server: workspace root, HOME, its own push root"],
  "server/git-worktree-validity.ts": [2, "parent of the workspace root"],
  "server/inngest/cron-bash-allowlist-hook.mjs": [3, "the copy of kernel-realpath.mjs"],
  "server/kb-semantic-service.ts": [4, "workspace root; below it, fixed names that were checked with lstat first"],
  "server/kb-sync-held.ts": [3, "workspace root"],
  "server/kernel-realpath.mjs": [3, "hosts without /proc, and other systems than Linux"],
  "server/opencode-launcher.ts": [5, "tenant directories that the server makes"],
  "server/opencode-model-config.ts": [4, "tenant directories that the server makes"],
  "server/workspace-fs-migrate.ts": [3, "workspace root"],
  "server/workspace-resolver.ts": [3, "workspace root"],
  "server/workspace-tree-erasure-reconciler.ts": [2, "workspace root"],
  "server/workspace.ts": [2, "transcript directory of the server"],
};

it("lists every file of the server's code that names realpathSync", () => {
  const found: Record<string, number> = {};
  for (const dir of ["server", "lib", "app"]) {
    for (const e of readdirSync(join(APP, dir), { recursive: true, withFileTypes: true })) {
      if (!e.isFile() || !/\.(?:ts|tsx|mjs|js)$/.test(e.name)) continue;
      const file = join(e.parentPath, e.name);
      const code = readFileSync(file, "utf8").replace(/^\s*(?:\/\/|\*(?!\/)).*$/gm, "").replace(/\/\*.*?\*\//g, "");
      const n = code.match(/\brealpathSync\b|\bfs\.realpath\(/g)?.length ?? 0;
      if (n > 0) found[relative(APP, file)] = n;
    }
  }
  expect(found).toEqual(Object.fromEntries(Object.entries(OTHER_USES).map(([file, [n]]) => [file, n])));
});
