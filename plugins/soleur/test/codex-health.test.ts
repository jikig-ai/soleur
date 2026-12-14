import { expect, test } from "bun:test";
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
