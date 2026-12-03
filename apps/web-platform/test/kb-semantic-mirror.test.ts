import { describe, it, expect } from "vitest";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import path from "node:path";

// Mirror guard (#13311, ADR-337 Stage 3): apps/web-platform/lib/kb-semantic/
// mirrors ONLY the 4 offline-core .mjs modules plus NOTICE byte-identically
// from plugins/soleur/lib/kb-semantic/. kb-semantic-cli.mjs (downloader/CLI)
// must NEVER be mirrored into apps/web-platform.
const APP = path.resolve(__dirname, "..");
const MIRROR_DIR = path.join(APP, "lib/kb-semantic");
const SOURCE_DIR = path.resolve(APP, "../../plugins/soleur/lib/kb-semantic");

const MIRRORED_MJS = [
  "paths.mjs",
  "store.mjs",
  "embedder.mjs",
  "search.mjs",
] as const;

const MIN_MIRRORED_MJS = 4;
const MIRRORED_FILES = [...MIRRORED_MJS, "NOTICE"] as const;

describe("kb-semantic 4-file offline-core mirror (Guard 1)", () => {
  it("enforces the non-empty mirrored .mjs floor", () => {
    expect(MIRRORED_MJS.length).toBeGreaterThanOrEqual(MIN_MIRRORED_MJS);
    expect(SOURCE_DIR).not.toBe(MIRROR_DIR);
  });

  it("mirrors ONLY the 4 offline-core .mjs modules (exact set equality, no CLI)", () => {
    const actualMjs = readdirSync(MIRROR_DIR)
      .filter((name) => name.endsWith(".mjs"))
      .sort();
    const expectedMjs = [...MIRRORED_MJS].sort();
    expect(actualMjs).toEqual(expectedMjs);
    expect(existsSync(path.join(MIRROR_DIR, "kb-semantic-cli.mjs"))).toBe(false);
    expect(existsSync(path.join(APP, "lib/kb-semantic-cli.mjs"))).toBe(false);
  });

  for (const fileName of MIRRORED_FILES) {
    it(`keeps ${fileName} byte-identical to plugins/soleur/lib/kb-semantic/${fileName}`, () => {
      const mirrorPath = path.join(MIRROR_DIR, fileName);
      const sourcePath = path.join(SOURCE_DIR, fileName);
      expect(existsSync(mirrorPath), `missing mirror file: ${mirrorPath}`).toBe(true);
      expect(existsSync(sourcePath), `missing source file: ${sourcePath}`).toBe(true);
      const mirrorBuf = readFileSync(mirrorPath);
      const sourceBuf = readFileSync(sourcePath);
      expect(
        mirrorBuf.equals(sourceBuf),
        `mirror drifted for ${fileName} — run: cp plugins/soleur/lib/kb-semantic/${fileName} apps/web-platform/lib/kb-semantic/${fileName}`,
      ).toBe(true);
    });
  }
});
