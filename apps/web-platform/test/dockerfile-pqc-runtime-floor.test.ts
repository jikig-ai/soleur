import { describe, it, expect } from "vitest";
import { spawnSync } from "node:child_process";
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";

// #13769 (ADR-343): app-local guard for Guard 1 (base-image Trixie Node 24 digest pin census)
// and Guard 2 (runner build-time Node >= 24, OpenSSL >= 3.5, and OpenSSH mlkem768x25519-sha256
// KEX floor). Reads ONLY apps/web-platform/Dockerfile to stay within repo-wide-containment.test.ts.
const dockerfile = readFileSync(path.resolve(__dirname, "..", "Dockerfile"), "utf8");

const PACKAGE_MANAGER_RE = /\b(npm|npx|pnpm|yarn|bun|bunx|corepack)\b/i;

function stripCommentsAndJoinContinuations(src: string): string {
  return src.replace(/^\s*#.*$/gm, "").replace(/\\\n\s*/g, " ");
}

function runnerStage(src: string): string {
  const start = src.search(/^FROM\s+\S+\s+AS\s+runner\s*$/m);
  if (start === -1) throw new Error("Dockerfile has no `FROM ... AS runner` stage");
  const rest = src.slice(start + 1);
  const next = rest.search(/^FROM\s/m);
  return next === -1 ? src.slice(start) : src.slice(start, start + 1 + next);
}

interface BaseImageCheckResult {
  ok: boolean;
  reason?: string;
  digests: string[];
}

function checkBaseImageCensus(src: string): BaseImageCheckResult {
  const cleaned = stripCommentsAndJoinContinuations(src);
  const fromLines = [...cleaned.matchAll(/^FROM\s+(?:--\S+\s+)*(node:\S+)(?:\s+AS\s+\S+)?\s*$/gm)].map(
    (m) => m[1],
  );
  if (fromLines.length === 0) {
    return { ok: false, reason: "no FROM node:* stages found (anti-vacuity)", digests: [] };
  }
  const trixiePinRe = /^node:24-trixie-slim@sha256:[0-9a-f]{64}$/;
  for (const ref of fromLines) {
    if (!trixiePinRe.test(ref)) {
      return {
        ok: false,
        reason: `base stage '${ref}' is not a digest-pinned node:24-trixie-slim image`,
        digests: fromLines,
      };
    }
  }
  const unique = [...new Set(fromLines)];
  if (unique.length !== 1) {
    return {
      ok: false,
      reason: `base-image digest divergence across FROM node:* stages (${unique.join(", ")})`,
      digests: unique,
    };
  }
  return { ok: true, digests: unique };
}

function extractPqcFloorRun(src: string): { body?: string; afterOpensshInstall: boolean } {
  const stage = runnerStage(src);
  const joined = stripCommentsAndJoinContinuations(stage);
  const runMatch = joined.match(/^RUN ([^\n]*mlkem768x25519-sha256[^\n]*)$/m);
  if (!runMatch) {
    return { body: undefined, afterOpensshInstall: false };
  }
  const aptMatch = joined.match(/^RUN [^\n]*apt-get install[^\n]*openssh-client[^\n]*$/m);
  const afterOpensshInstall =
    aptMatch !== null &&
    aptMatch.index !== undefined &&
    runMatch.index !== undefined &&
    runMatch.index > aptMatch.index;
  return { body: runMatch[1], afterOpensshInstall };
}

function runPqcFloorWithShims(
  body: string,
  opts: { nodeOutput: string | null; sshKexLines: string[] | null },
): { status: number | null; stderr: string; stdout: string } {
  const dir = mkdtempSync(path.join(tmpdir(), "pqcfloor-"));
  try {
    const nodeScript =
      opts.nodeOutput === null
        ? "#!/bin/sh\nexit 0\n"
        : `#!/bin/sh\nprintf '%s\\n' '${opts.nodeOutput}'\n`;
    const sshScript =
      opts.sshKexLines === null
        ? "#!/bin/sh\nexit 1\n"
        : `#!/bin/sh\nprintf '%s\\n' ${opts.sshKexLines.map((l) => `'${l}'`).join(" ")}\n`;
    writeFileSync(path.join(dir, "node"), nodeScript);
    chmodSync(path.join(dir, "node"), 0o755);
    writeFileSync(path.join(dir, "ssh"), sshScript);
    chmodSync(path.join(dir, "ssh"), 0o755);
    const r = spawnSync("sh", ["-c", body], {
      env: { PATH: `${dir}:/usr/bin:/bin`, NODE_ENV: "test" },
      encoding: "utf8",
    });
    return { status: r.status, stderr: r.stderr, stdout: r.stdout };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

describe("Guard 1: Dockerfile base-image Trixie Node 24 digest pin census (#13769)", () => {
  it("pins every FROM node:* stage in apps/web-platform/Dockerfile to the same node:24-trixie-slim@sha256 digest", () => {
    const result = checkBaseImageCensus(dockerfile);
    expect(result.ok, result.reason).toBe(true);
    expect(result.digests).toHaveLength(1);
    const cleaned = stripCommentsAndJoinContinuations(dockerfile);
    const stageCount = [...cleaned.matchAll(/^FROM\s+node:/gm)].length;
    expect(stageCount).toBeGreaterThanOrEqual(2);
  });

  it("rejects Bookworm bare node:24-slim and node:22-slim base images", () => {
    const fakeBookworm24 = `FROM node:24-slim@sha256:${"a".repeat(64)} AS deps\nFROM node:24-slim@sha256:${"a".repeat(64)} AS cli-tools\n`;
    const fakeNode22 = `FROM node:22-slim@sha256:${"b".repeat(64)} AS deps\nFROM node:22-slim@sha256:${"b".repeat(64)} AS cli-tools\n`;
    expect(checkBaseImageCensus(fakeBookworm24).ok).toBe(false);
    expect(checkBaseImageCensus(fakeNode22).ok).toBe(false);
  });

  it("rejects second-member digest divergence across stages", () => {
    const mutated =
      dockerfile + `\nFROM node:24-trixie-slim@sha256:${"0".repeat(64)} AS extra\n`;
    expect(checkBaseImageCensus(mutated).ok).toBe(false);
  });

  it("rejects an empty Dockerfile or zero FROM node:* stages (anti-vacuity)", () => {
    expect(checkBaseImageCensus("").ok).toBe(false);
    expect(checkBaseImageCensus("# FROM node:24-trixie-slim@sha256:" + "a".repeat(64)).ok).toBe(false);
  });

  it("passes on a non-canonical compliant Dockerfile with a rotated valid 64-hex digest", () => {
    const rotated = "1".repeat(64);
    const nonCanonical =
      `FROM node:24-trixie-slim@sha256:${rotated} AS deps\n` +
      `FROM node:24-trixie-slim@sha256:${rotated} AS cli-tools\n`;
    const res = checkBaseImageCensus(nonCanonical);
    expect(res.ok, res.reason).toBe(true);
    expect(res.digests).toEqual([`node:24-trixie-slim@sha256:${rotated}`]);
  });
});

describe("Guard 2: Dockerfile runner build-time Node/OpenSSL/OpenSSH PQC floor (#13769)", () => {
  const extracted = extractPqcFloorRun(dockerfile);

  it("exists in runner after apt-get install openssh-client and carries zero package-manager tokens", () => {
    expect(extracted.body, "Dockerfile runner stage missing PQC runtime floor RUN").toBeDefined();
    expect(extracted.afterOpensshInstall, "PQC floor RUN must execute after apt-get install openssh-client").toBe(true);
    expect(PACKAGE_MANAGER_RE.test(extracted.body!)).toBe(false);
  });

  it("rejects reorder mutation placing the floor RUN before apt-get install openssh-client", () => {
    const reordered = [
      "FROM cli-tools AS runner",
      `RUN ${extracted.body ?? "ssh -Q kex | grep -qx 'mlkem768x25519-sha256'"}`,
      "RUN apt-get update && apt-get install -y --no-install-recommends openssh-client",
    ].join("\n");
    expect(extractPqcFloorRun(reordered).afterOpensshInstall).toBe(false);
  });

  it("rejects empty runner stage or missing floor RUN (anti-vacuity)", () => {
    const emptyRunner = "FROM cli-tools AS runner\nRUN apt-get install -y openssh-client\n";
    expect(extractPqcFloorRun(emptyRunner).body).toBeUndefined();
  });

  it("fails when ssh -Q kex omits mlkem768x25519-sha256 even when Node and OpenSSL meet the floor", () => {
    const r = runPqcFloorWithShims(extracted.body!, {
      nodeOutput: "24.23.0 3.5.9",
      sshKexLines: ["sntrup761x25519-sha512@openssh.com", "curve25519-sha256"],
    });
    expect(r.status).not.toBe(0);
    expect(r.stderr).toContain("mlkem768x25519-sha256");
  });

  it.each([
    ["Node 22 with OpenSSL 3.5.9", "22.23.4 3.5.9"],
    ["Node 24 with OpenSSL 3.0.15", "24.23.0 3.0.15"],
    ["Node 24 with OpenSSL 3.4.9", "24.23.0 3.4.9"],
    ["Empty node output", null],
  ])("fails when runtime floor is violated: %s", (_label, nodeOutput) => {
    expect(extracted.body).toBeDefined();
    const r = runPqcFloorWithShims(extracted.body!, {
      nodeOutput,
      sshKexLines: ["mlkem768x25519-sha256", "curve25519-sha256"],
    });
    expect(r.status).not.toBe(0);
    expect(r.stderr).toContain("PQC runtime floor failed");
  });

  it.each([
    ["exact floor boundary (24.0.0 / 3.5.0)", "24.0.0 3.5.0"],
    ["non-canonical future minor (24.99.0 / 3.6.1)", "24.99.0 3.6.1"],
    ["future major (26.1.0 / 4.0.0)", "26.1.0 4.0.0"],
  ])("passes on compliant shimmed runtime: %s", (_label, nodeOutput) => {
    const r = runPqcFloorWithShims(extracted.body!, {
      nodeOutput,
      sshKexLines: ["curve25519-sha256", "mlkem768x25519-sha256"],
    });
    expect(r.status, r.stderr).toBe(0);
  });
});
