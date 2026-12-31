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
