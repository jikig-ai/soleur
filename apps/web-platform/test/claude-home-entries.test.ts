import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { afterEach, beforeEach, expect, it, vi } from "vitest";

const log = vi.hoisted(() => ({ info: vi.fn(), warn: vi.fn() }));
vi.mock("@/server/logger", () => ({ createChildLogger: () => log }));

import { logClaudeHomeEntries } from "@/server/claude-home-entries";

let dir: string;
beforeEach(() => {
  dir = mkdtempSync(path.join(tmpdir(), "claude-home-"));
});
afterEach(() => {
  rmSync(dir, { recursive: true, force: true });
  vi.clearAllMocks();
});

it("lists top-level names, kinds and sizes, and neither contents nor nested names", async () => {
  mkdirSync(path.join(dir, "projects"));
  writeFileSync(path.join(dir, "projects", "nested-name"), "x");
  writeFileSync(path.join(dir, "settings.json"), "secret-text");
  symlinkSync("/etc/hostname", path.join(dir, "zlink"));
  await logClaudeHomeEntries(dir);
  const [fields] = log.info.mock.calls[0];
  expect(fields.total).toBe(3);
  expect(fields.entries.map((e: { name: string; kind: string }) => `${e.name}:${e.kind}`)).toEqual(["projects:dir", "settings.json:file", "zlink:other"]);
  expect(fields.entries[1].bytes).toBe(11);
  expect(JSON.stringify(log.info.mock.calls)).not.toMatch(/secret-text|nested-name/);
});

it("caps the list but reports the true total", async () => {
  for (let i = 0; i < 60; i++) writeFileSync(path.join(dir, `f${i}`), "");
  await logClaudeHomeEntries(dir);
  const [fields] = log.info.mock.calls[0];
  expect(fields.entries).toHaveLength(50);
  expect(fields.total).toBe(60);
});

it("says so when the directory cannot be read, and does not throw", async () => {
  await logClaudeHomeEntries(path.join(dir, "missing"));
  expect(log.warn).toHaveBeenCalledWith({ code: "ENOENT" }, "SOLEUR_CLAUDE_HOME_ENTRIES state=unreadable");
});
