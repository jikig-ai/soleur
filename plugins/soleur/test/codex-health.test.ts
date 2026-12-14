import { expect, test } from "bun:test";
import { existsSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { gitCleanEnv } from "./lib/git-clean-env";
import { checkInstall } from "../scripts/codex-health.mjs";

const skill = { pluginId: "soleur@soleur-codex", enabled: true, name: "soleur:go" };
const hook = {
  pluginId: "soleur-hooks@soleur-codex", enabled: true, trustStatus: "trusted",
  sourcePath: "/example/hooks/hooks.json", matcher: "startup",
  eventName: "sessionStart", command: 'bash "/example/hooks/codex-session-start.sh"',
};
const expected = { skills: ["soleur:go"], hooks: [["sessionStart", "startup", "codex-session-start.sh"]] };
const good = { skills: [skill], hooks: [hook], errors: [] };

test("a complete, enabled and trusted install passes", () => {
  expect(checkInstall(good, expected).hooks).toBe(1);
});

test("discovery times out even when a CLI wrapper leaves a child holding stdout", () => {
  const dir = mkdtempSync(join(tmpdir(), "soleur discovery "));
  try {
    writeFileSync(join(dir, "codex"), `#!/bin/sh
sleep 6 &
child=$!
trap 'kill "$child"; touch stopped; exit 0' TERM
wait "$child"
`, { mode: 0o755 });
    const health = new URL("../scripts/codex-health.mjs", import.meta.url).href;
    const program = `import { inspectCodex } from ${JSON.stringify(health)};
      try { await inspectCodex(process.cwd(), 500); process.exitCode = 1; }
      catch (err) { if (!/timed out/.test(err.message)) throw err; }`;
    const result = Bun.spawnSync(["node", "--input-type=module", "-e", program], {
      cwd: dir, timeout: 3500, env: gitCleanEnv({ PATH: dir + ":" + process.env.PATH }),
    });
    expect(result.exitCode).toBe(0);
    expect(existsSync(join(dir, "stopped"))).toBe(true);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("review is required for every missing, disabled, changed or unexpected state", () => {
  for (const change of [{ enabled: false }, { trustStatus: "modified" }, { trustStatus: "untrusted" },
    { trustStatus: undefined }, { eventName: "stop" }, { command: "true" }, { matcher: "other" },
    { command: 'bash "/unknown/hooks/codex-session-start.sh"' }, { sourcePath: "/other/hooks/hooks.json" }]) {
    expect(() => checkInstall({ ...good, hooks: [{ ...hook, ...change }] }, expected)).toThrow();
  }
  for (const change of [{ skills: [] }, { hooks: [] }, { skills: [{ ...skill, enabled: false }] },
    { hooks: [hook, hook] }, { errors: ["failed to load hooks"] }]) {
    expect(() => checkInstall({ ...good, ...change }, expected)).toThrow();
  }
});

test("only an explicit migration tolerates the old plugin and still requires the new approvals", () => {
  const legacy = { ...hook, pluginId: "soleur@soleur" };
  const both = { ...good, hooks: [legacy, hook] };
  expect(() => checkInstall(both, expected)).toThrow(/legacy/i);
  expect(checkInstall(both, expected, "migration").hooks).toBe(1);
  expect(() => checkInstall({ ...good, hooks: [legacy] }, expected, "migration")).toThrow();
  expect(() => checkInstall({ ...both, hooks: [legacy, { ...hook, trustStatus: "modified" }] },
    expected, "migration")).toThrow(/modified/);
});

test("rollback requires the original installation to work independently before retiring the pair", () => {
  const pluginId = "soleur@soleur";
  const old = { ...hook, pluginId };
  const both = { ...good, skills: [skill, { ...skill, pluginId }], hooks: [hook, old] };
  expect(checkInstall(both, expected, "rollback").plugin).toBe(pluginId);
  expect(() => checkInstall(good, expected, "rollback")).toThrow();
  for (const change of [{ enabled: false }, { trustStatus: "modified" }, { trustStatus: "untrusted" }]) {
    expect(() => checkInstall({ ...both, hooks: [hook, { ...old, ...change }] }, expected, "rollback")).toThrow();
  }
});
