// #15006, C7: how the session-start fast-forward is stopped when it takes too long. Real processes: a `git` on PATH that never ends.
import { afterEach, beforeEach, expect, test, vi } from "vitest";
import { existsSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { runWorkspaceLocalGit } from "@/server/workspace-local-git";

let dir = "";
let cleanedUp = "";

/** `onTerm`: what the program does with SIGTERM, after it has removed its lock file (here: written `cleanedUp`). */
function endlessGit(onTerm: string): void {
  writeFileSync(join(dir, "git"), `#!/bin/sh\ntrap 'echo done > ${cleanedUp}; ${onTerm}' TERM\nwhile :; do sleep 0.05; done\n`, { mode: 0o755 });
}

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "local-git-kill-"));
  cleanedUp = join(dir, "cleaned-up");
  vi.stubEnv("PATH", `${dir}:${process.env.PATH ?? ""}`);
});
afterEach(() => {
  vi.unstubAllEnvs();
  rmSync(dir, { recursive: true, force: true });
});

const TIMEOUT = 2_000;

test("a program that ignores SIGTERM gets SIGKILL, after the grace period", async () => {
  endlessGit(":");
  const start = performance.now();
  await expect(runWorkspaceLocalGit(["merge"], { cwd: dir, timeout: TIMEOUT, killAfterTermMs: 700 })).rejects.toMatchObject({ signal: "SIGKILL" });
  expect(performance.now() - start).toBeGreaterThan(TIMEOUT + 600);
  expect(existsSync(cleanedUp)).toBe(true);
});

test("a program that ends on SIGTERM has cleaned up, and the call does not wait for the grace period", async () => {
  endlessGit("trap - TERM; kill -TERM $$");
  await expect(runWorkspaceLocalGit(["merge"], { cwd: dir, timeout: TIMEOUT, killAfterTermMs: 60_000 })).rejects.toMatchObject({ signal: "SIGTERM" });
  expect(existsSync(cleanedUp)).toBe(true);
});

test("without the option: SIGKILL at the timeout", async () => {
  endlessGit(":");
  await expect(runWorkspaceLocalGit(["merge"], { cwd: dir, timeout: TIMEOUT })).rejects.toMatchObject({ signal: "SIGKILL" });
  expect(existsSync(cleanedUp)).toBe(false);
});

test("an answer that arrives at the timeout is a timeout, never an empty answer", async () => {
  writeFileSync(join(dir, "git"), "#!/bin/sh\necho an-answer\n", { mode: 0o755 });
  const run = runWorkspaceLocalGit(["ls-files"], { cwd: dir, timeout: 300 });
  const outcome = run.then((out) => `answer: ${out.toString()}`, (err: { killed?: boolean; signal?: string }) => `${err.killed} ${err.signal}`);
  // git ends at once, but the event loop is busy until after the timeout. Node then drops what git wrote and reports exit 0.
  const until = performance.now() + 1_500;
  while (performance.now() < until);
  expect(await outcome).toBe("true SIGKILL");
});
