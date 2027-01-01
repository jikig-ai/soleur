// #15006: when the timeout of `execFile` finds a git that has just ended, Node drops its unread output and reports exit 0. A
// caller of a read would take that for an answer ("no changes", "no saved branch"). Real processes: a `git` on PATH that ends
// well, while the event loop is busy until after the timeout. What writes still resolves, because it did happen.
import { afterEach, beforeEach, expect, test, vi } from "vitest";
import { existsSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";

vi.mock("@/server/github-app", () => ({ generateInstallationToken: async () => `ghs_${"a".repeat(40)}` }));

import { mergeArgv, runConnectedRepoGitAsync } from "@/server/connected-repo-git";
import { gitWithInstallationAuth, gitWithPrivateKeyAuth } from "@/server/git-auth";

const TIMEOUT = 1_500;
const SHA = "a".repeat(40);
const HEADS = "refs/heads/main:refs/remotes/origin/main";
let dir = "";

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "git-cut-off-"));
  writeFileSync(join(dir, "git"), `#!/bin/sh\n: > ${dir}/started\nsleep 0.2\necho an-answer\n`, { mode: 0o755 });
  vi.stubEnv("PATH", `${dir}:${process.env.PATH ?? ""}`);
});
afterEach(() => {
  vi.unstubAllEnvs();
  rmSync(dir, { recursive: true, force: true });
});

/** `call`, with the event loop busy from git's start until after the timeout. */
async function cutOff(call: () => Promise<Buffer>): Promise<string> {
  const ended = call().then(
    (out) => `resolved: ${out.toString()}`,
    (err: { signal?: string }) => `rejected: ${err.signal}`,
  );
  await vi.waitFor(() => expect(existsSync(join(dir, "started"))).toBe(true), { timeout: 10_000, interval: 5 });
  await new Promise(setImmediate); // After this turn Node runs its timers before it reads what git wrote.
  const until = performance.now() + TIMEOUT + 300;
  while (performance.now() < until);
  return ended;
}

test.each([
  [["status", "--porcelain=v1", "-z"]],
  [["remote", "-v"]],
  [["rev-list", "--count", "HEAD"]],
  [["diff", "--name-status", "-z", "--no-renames", "--no-ext-diff", "--no-textconv", "--diff-filter=AD", "HEAD", SHA, "--"]],
  [["ls-files", "-z", "--others", "--directory", "--", ":(literal)a/"]],
])("connected repository, a read: %j is a timeout", async (argv) => {
  expect(await cutOff(() => runConnectedRepoGitAsync(argv, { cwd: dir, timeoutMs: TIMEOUT }))).toBe("rejected: SIGKILL");
});

test.each([[["add", "--", "a"]], [mergeArgv(SHA)]])("connected repository, a write: %j was done", async (argv) => {
  expect(await cutOff(() => runConnectedRepoGitAsync(argv, { cwd: dir, timeoutMs: TIMEOUT }))).toBe("resolved: ");
});

const installation = (args: string[]) => gitWithInstallationAuth(args, 1, { timeout: TIMEOUT });
const store = (args: string[]) => gitWithPrivateKeyAuth(args, "synthesized", makeEd25519Pin(), { timeout: TIMEOUT });

test.each([
  ["GitHub", installation, "https://github.com/acme/site.git"],
  ["the store", store, "ssh://git@git-data/data/x.git"],
])("%s: a list of branches is a timeout, a fetch was done", async (_name, call, url) => {
  expect(await cutOff(() => call(["ls-remote", url]))).toBe("rejected: SIGTERM");
  rmSync(join(dir, "started"));
  expect(await cutOff(() => call(["fetch", url, HEADS]))).toBe("resolved: ");
});
