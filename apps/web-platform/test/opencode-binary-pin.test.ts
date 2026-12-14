// ADR-349 pin agreement (claude-cli-pin-knows-models pattern, Dockerfile arm):
// the Dockerfile Stage-3 opencode install must carry exactly the version and
// sha256 the route-config/launcher constants name, exactly once outside
// comments, so a pin bump in one place cannot silently drift from the other.
import { readFileSync } from "fs";
import { join } from "path";
import { describe, expect, it } from "vitest";
import {
  OPENCODE_BINARY_PATH,
  OPENCODE_BINARY_SHA256,
  OPENCODE_BINARY_VERSION,
} from "@/server/opencode-route-config";
import { OPENCODE_BINARY_PATH as LAUNCHER_PATH } from "@/server/opencode-launcher";

const APP_ROOT = join(__dirname, "..");

function dockerfilePinLines(): string[] {
  return readFileSync(join(APP_ROOT, "Dockerfile"), "utf8")
    .split("\n")
    .filter((l) => !l.trimStart().startsWith("#"));
}

describe("opencode binary pin agreement", () => {
  it("Dockerfile pins the exact version once and the launcher resolves that install path", () => {
    const src = dockerfilePinLines().join("\n");
    const versionPins = [...src.matchAll(/OPENCODE_VERSION=([0-9]+\.[0-9]+\.[0-9]+)/g)].map((m) => m[1]);
    expect(versionPins).toEqual([OPENCODE_BINARY_VERSION]);
    expect(OPENCODE_BINARY_VERSION).toMatch(/^\d+\.\d+\.\d+$/);
    const shaPins = [...src.matchAll(/OPENCODE_SHA256=([0-9a-f]{64})/g)].map((m) => m[1]);
    expect(shaPins).toEqual([OPENCODE_BINARY_SHA256]);
    expect(src).toContain("/usr/local/bin/opencode");
    expect(LAUNCHER_PATH).toBe(OPENCODE_BINARY_PATH);
    expect(OPENCODE_BINARY_PATH).toBe("/usr/local/bin/opencode");
  });

  it("the install downloads the versioned GitHub release asset (not a floating latest)", () => {
    const src = dockerfilePinLines().join("\n");
    expect(src).toContain("releases/download/v${OPENCODE_VERSION}/opencode-linux-x64.tar.gz");
    expect(src).not.toContain("releases/latest");
  });
});
