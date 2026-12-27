import { describe, it, expect } from "vitest";
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import path from "node:path";

// Mirror guard (#13311, ADR-337 Stage 3): apps/web-platform/lib/kb-semantic/
// mirrors ONLY the 4 offline-core .mjs modules plus NOTICE byte-identically
// from plugins/soleur/lib/kb-semantic/. kb-semantic-cli.mjs (downloader/CLI)
// must NEVER be mirrored anywhere in apps/web-platform.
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
const ALLOWED_MIRROR_ENTRIES = [...MIRRORED_FILES, "types.ts"].sort();

function walkRelativeFiles(rootDir: string, baseDir = rootDir, skipDirs = new Set<string>()): string[] {
  const out: string[] = [];
  for (const entry of readdirSync(rootDir)) {
    if (skipDirs.has(entry)) continue;
    const full = path.join(rootDir, entry);
    const st = statSync(full);
    if (st.isDirectory()) {
      out.push(...walkRelativeFiles(full, baseDir, skipDirs));
    } else {
      out.push(path.relative(baseDir, full).replace(/\\/g, "/"));
    }
  }
  return out.sort();
}

describe("kb-semantic 4-file offline-core mirror (Guard 1)", () => {
  it("enforces exact recursive mirror directory set and SOURCE_DIR runtime .mjs parity", () => {
    expect(SOURCE_DIR).not.toBe(MIRROR_DIR);

    // Every runtime .mjs in plugins/soleur/lib/kb-semantic/ (excluding kb-semantic-cli.mjs)
    // MUST be mirrored so a newly added 5th plugin runtime module cannot be missed.
    const sourceRuntimeMjs = readdirSync(SOURCE_DIR)
      .filter((name) => name.endsWith(".mjs") && name !== "kb-semantic-cli.mjs")
      .sort();
    expect(sourceRuntimeMjs.length).toBeGreaterThanOrEqual(MIN_MIRRORED_MJS);
    expect(sourceRuntimeMjs).toEqual([...MIRRORED_MJS].sort());

    // Exact recursive file-set equality on MIRROR_DIR (catches extra .js/.ts/subdirs).
    const actualMirrorEntries = walkRelativeFiles(MIRROR_DIR);
    expect(actualMirrorEntries).toEqual(ALLOWED_MIRROR_ENTRIES);

    // Repo-wide apps/web-platform scan: zero kb-semantic-cli.* files anywhere.
    const appFiles = walkRelativeFiles(
      APP,
      APP,
      new Set(["node_modules", ".next", "dist", "_plugin-vendored", ".turbo"]),
    );
    const cliHits = appFiles.filter((rel) => /(?:^|\/)kb-semantic-cli(?:\.|$)/.test(rel));
    expect(cliHits).toEqual([]);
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
