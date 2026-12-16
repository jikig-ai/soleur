import { afterEach, beforeEach, expect, test } from "bun:test";
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { gitFixture, gitFixtureEnv } from "./lib/git-fixture-env";

const script = resolve(import.meta.dir, "../../../scripts/publish-codex-marketplace.sh");
const branch = "refs/heads/codex-marketplace";
let scratch: string, bundle: string, checkout: string;
let git: ReturnType<typeof gitFixture>, remote: typeof git, candidate: typeof git;

beforeEach(() => {
  scratch = mkdtempSync(join(tmpdir(), "soleur release "));
  checkout = join(scratch, "checkout");
  bundle = join(scratch, "output");
  const origin = join(scratch, "origin.git");
  for (const dir of [checkout, bundle, origin]) mkdirSync(dir);
  git = gitFixture(checkout);
  remote = gitFixture(origin);
  candidate = gitFixture(bundle);
  remote(["init", "-q", "--bare", "-b", "main"]);
  git(["init", "-q", "-b", "main"]);
  git(["remote", "add", "origin", origin]);
  candidate(["init", "-q"]);
  for (const sub of [".agents/plugins", "plugins/soleur", "plugins/soleur-hooks"]) {
    mkdirSync(join(bundle, sub), { recursive: true });
    writeFileSync(join(bundle, sub, "marketplace.json"), "{}");
  }
});
afterEach(() => rmSync(scratch, { recursive: true, force: true }));

function release(name: string) {
  git(["commit", "-q", "--allow-empty", "-m", name]);
  git(["push", "-q", "origin", "HEAD:main"]);
  writeFileSync(join(bundle, "plugins/soleur/README.md"), name);
  candidate(["add", "--", ".agents/plugins", "plugins"]);
  return candidate(["write-tree"]).trim();
}

function publish(tree: string) {
  return execFileSync("bash", [script, bundle, tree], {
    cwd: checkout, env: { ...gitFixtureEnv(checkout), GIT_ALLOW_PROTOCOL: "file" }, encoding: "utf8", stdio: "pipe",
  });
}

test("publish only the tested tree, fast-forward once and skip delayed reruns", () => {
  const first = release("one");
  const original = git(["rev-parse", "HEAD"]).trim();
  publish(first);
  const initial = remote(["rev-parse", branch]).trim();
  expect(remote(["rev-parse", branch + "^{tree}"]).trim()).toBe(first);
  expect(remote(["rev-list", "--count", branch]).trim()).toBe("1");
  publish(first);
  expect(remote(["rev-parse", branch]).trim()).toBe(initial);
  expect(git(["status", "--porcelain"])).toBe("");
  const next = release("two");
  expect(() => publish(first)).toThrow(/tested tree/);
  expect(remote(["rev-parse", branch]).trim()).toBe(initial);
  publish(next);
  const latest = remote(["rev-parse", branch]).trim();
  expect(remote(["rev-parse", latest + "^"]).trim()).toBe(initial);
  expect(remote(["rev-parse", latest + "^{tree}"]).trim()).toBe(next);
  git(["switch", "-q", "--detach", original]);
  writeFileSync(join(bundle, "plugins/soleur/README.md"), "one");
  expect(publish(first)).toMatch(/superseded/);
  expect(remote(["rev-parse", branch]).trim()).toBe(latest);
});

test("refuse a non-main source and an existing branch managed by somebody else", () => {
  const tree = release("one");
  git(["push", "-q", "origin", "HEAD:" + branch]);
  const before = remote(["rev-parse", branch]);
  expect(() => publish(tree)).toThrow(/unrecognized/);
  git(["commit", "-q", "--allow-empty", "-m", "unmerged"]);
  expect(() => publish(tree)).toThrow(/origin\/main/);
  expect(remote(["rev-parse", branch])).toBe(before);
});
