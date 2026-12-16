import { describe, it, expect } from "vitest";
import { spawnSync } from "node:child_process";
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";

// #13769 (ADR-343): app-local guard for Guard 1 (base-image Trixie Node 24 digest pin census
// + final-stage runner lineage) and Guard 2 (runner build-time Node >= 24, OpenSSL >= 3.5,
// and OpenSSH mlkem768x25519-sha256 KEX floor). Reads ONLY apps/web-platform/Dockerfile to
// stay within repo-wide-containment.test.ts.
const dockerfile = readFileSync(path.resolve(__dirname, "..", "Dockerfile"), "utf8");

const PACKAGE_MANAGER_RE = /\b(npm|npx|pnpm|yarn|bun|bunx|corepack)\b/i;
// Every external FROM pulls from mirror.gcr.io, never bare Docker Hub (#14288). The digest decides
// the image; the tag is informational. Rotation: knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md
const TRIXIE_PIN_RE = /^mirror\.gcr\.io\/library\/node:24-trixie-slim@sha256:[0-9a-f]{64}$/;
// PR-3b2 of #11637 (CTO R17): the one stage the release replaces with a BuildKit named context
// (`--build-context egress-injector=<dir>`). `scratch` pulls no base image, so it is not an external
// image to pin; it is admitted only under this exact alias, and nothing may descend from it.
const NAMED_CONTEXT_PLACEHOLDER = { image: "scratch", alias: "egress-injector" } as const;

function stripCommentsAndJoinContinuations(src: string): string {
  return src.replace(/^\s*#.*$/gm, "").replace(/\\\n\s*/g, " ");
}

interface ParsedFrom {
  image: string;
  alias: string | null;
}

function parseAllFromDirectives(src: string): ParsedFrom[] {
  const cleaned = stripCommentsAndJoinContinuations(src);
  const re = /^\s*FROM\s+(?:--\S+\s+)*(\S+)(?:\s+AS\s+(\S+))?\s*$/gim;
  const out: ParsedFrom[] = [];
  for (const m of cleaned.matchAll(re)) {
    out.push({ image: m[1], alias: m[2] ? m[2].toLowerCase() : null });
  }
  return out;
}

function runnerStage(src: string): string {
  const start = src.search(/^\s*FROM\s+(?:--\S+\s+)*\S+\s+AS\s+runner\s*$/im);
  if (start === -1) throw new Error("Dockerfile has no `FROM ... AS runner` stage");
  const rest = src.slice(start + 1);
  const next = rest.search(/^\s*FROM\s/im);
  return next === -1 ? src.slice(start) : src.slice(start, start + 1 + next);
}

interface BaseImageCheckResult {
  ok: boolean;
  reason?: string;
  digests: string[];
}

function checkBaseImageCensus(src: string): BaseImageCheckResult {
  const stages = parseAllFromDirectives(src);
  if (stages.length === 0) {
    return { ok: false, reason: "no FROM stages found (anti-vacuity)", digests: [] };
  }
  const declared = new Map<string, string>();
  const externalRefs: string[] = [];
  for (const st of stages) {
    const parentKey = st.image.toLowerCase();
    if (st.image === NAMED_CONTEXT_PLACEHOLDER.image && st.alias === NAMED_CONTEXT_PLACEHOLDER.alias) {
      continue;
    }
    if (!declared.has(parentKey)) {
      externalRefs.push(st.image);
      if (!TRIXIE_PIN_RE.test(st.image)) {
        return {
          ok: false,
          reason: `external base image '${st.image}' is not a digest-pinned mirror.gcr.io/library/node:24-trixie-slim image. Fix: restore the mirror.gcr.io/library/ prefix; do not loosen this test. Rotation: knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md`,
          digests: externalRefs,
        };
      }
    }
    if (st.alias) {
      declared.set(st.alias, st.image);
    }
  }
  if (externalRefs.length === 0) {
    return { ok: false, reason: "no external FROM stages found", digests: [] };
  }
  const unique = [...new Set(externalRefs)];
  if (unique.length !== 1) {
    return {
      ok: false,
      reason: `base-image digest divergence across FROM stages (${unique.join(", ")})`,
      digests: unique,
    };
  }
  const lastStage = stages[stages.length - 1];
  if (lastStage.alias !== "runner") {
    return {
      ok: false,
      reason: `final Dockerfile stage must be 'runner' (got '${lastStage.alias ?? lastStage.image}')`,
      digests: unique,
    };
  }
  // Trace runner ancestry back to an external base image to guarantee no cyclic or unpinned chain.
  let cur: string | undefined = lastStage.image;
  const visited = new Set<string>();
  while (cur && declared.has(cur.toLowerCase())) {
    const k = cur.toLowerCase();
    if (visited.has(k)) {
      return { ok: false, reason: `cyclic stage lineage at '${cur}'`, digests: unique };
    }
    visited.add(k);
    cur = declared.get(k);
  }
  if (!cur || !TRIXIE_PIN_RE.test(cur)) {
    return {
      ok: false,
      reason: `runner stage does not descend from pinned mirror.gcr.io/library/node:24-trixie-slim (root='${cur ?? "none"}')`,
      digests: unique,
    };
  }
  return { ok: true, digests: unique };
}

function extractPqcFloorRun(src: string): { body?: string; afterOpensshInstall: boolean } {
  const stage = runnerStage(src);
  const joined = stripCommentsAndJoinContinuations(stage);
  const runMatch = joined.match(/^\s*RUN ([^\n]*mlkem768x25519-sha256[^\n]*)$/m);
  if (!runMatch) {
    return { body: undefined, afterOpensshInstall: false };
  }
  const aptMatch = joined.match(/^\s*RUN [^\n]*apt-get install[^\n]*openssh-client[^\n]*$/m);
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
    // Strict argv-validating shims: reject non-printing `node -e` or wrong `ssh -Q` queries with exit 64.
    const nodePayload =
      opts.nodeOutput === null
        ? "exit 0"
        : `printf '%s\\n' '${opts.nodeOutput}'`;
    const nodeScript = [
      "#!/bin/sh",
      'if [ "$#" -ne 2 ] || [ "$1" != "-p" ]; then echo "SHIM_BAD_NODE_ARGV: $*" >&2; exit 64; fi',
      'case "$2" in *process.versions.node*process.versions.openssl*) ;; *) echo "SHIM_BAD_NODE_EXPR: $2" >&2; exit 64 ;; esac',
      nodePayload,
      "",
    ].join("\n");
    const sshPayload =
      opts.sshKexLines === null
        ? "exit 1"
        : `printf '%s\\n' ${opts.sshKexLines.map((l) => `'${l}'`).join(" ")}`;
    const sshScript = [
      "#!/bin/sh",
      'if [ "$#" -ne 2 ] || [ "$1" != "-Q" ] || [ "$2" != "kex" ]; then echo "SHIM_BAD_SSH_ARGV: $*" >&2; exit 64; fi',
      sshPayload,
      "",
    ].join("\n");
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

describe("Guard 1: Dockerfile base-image Trixie Node 24 digest pin census & final runner lineage (#13769)", () => {
  it("pins every external FROM stage to the same mirror.gcr.io/library/node:24-trixie-slim@sha256 digest and proves runner is the final stage descending from it", () => {
    const result = checkBaseImageCensus(dockerfile);
    expect(result.ok, result.reason).toBe(true);
    expect(result.digests).toHaveLength(1);
    const externalStages = parseAllFromDirectives(dockerfile).filter((s) => TRIXIE_PIN_RE.test(s.image));
    expect(externalStages.length).toBeGreaterThanOrEqual(2);
  });

  it("rejects Bookworm bare node:24-slim, node:22-slim, registry-qualified, ARG, lowercase, and non-runner final stages", () => {
    const h = "a".repeat(64);
    const cases: Array<[string, string]> = [
      ["bare node:24-slim", `FROM mirror.gcr.io/library/node:24-slim@sha256:${h} AS deps\nFROM deps AS runner\n`],
      ["node:22-slim", `FROM mirror.gcr.io/library/node:22-slim@sha256:${h} AS deps\nFROM deps AS runner\n`],
      ["registry-qualified docker.io/library/node", `FROM docker.io/library/node:24-bookworm-slim@sha256:${h} AS runner\n`],
      ["ARG indirection FROM $BASE", `ARG BASE=node:22-slim\nFROM $BASE AS runner\n`],
      ["lowercase indented from", `  from mirror.gcr.io/library/node:22-slim@sha256:${h} as deps\n  from deps as runner\n`],
      ["appended non-runner final stage", `${dockerfile}\nFROM debian:bookworm-slim\n`],
    ];
    for (const [label, src] of cases) {
      expect(checkBaseImageCensus(src).ok, `expected rejection for ${label}`).toBe(false);
    }
  });

  it("admits `scratch` only as the egress-injector named-context placeholder, which nothing descends from (PR-3b2)", () => {
    const h = "a".repeat(64);
    const ok = `FROM mirror.gcr.io/library/node:24-trixie-slim@sha256:${h} AS deps\nFROM scratch AS egress-injector\nFROM deps AS runner\n`;
    expect(checkBaseImageCensus(ok).ok, checkBaseImageCensus(ok).reason).toBe(true);
    const cases: Array<[string, string]> = [
      ["scratch under another alias", `FROM mirror.gcr.io/library/node:24-trixie-slim@sha256:${h} AS deps\nFROM scratch AS tools\nFROM deps AS runner\n`],
      ["scratch with no alias", `FROM mirror.gcr.io/library/node:24-trixie-slim@sha256:${h} AS deps\nFROM scratch\nFROM deps AS runner\n`],
      ["runner descending from the placeholder", `FROM mirror.gcr.io/library/node:24-trixie-slim@sha256:${h} AS deps\nFROM scratch AS egress-injector\nFROM egress-injector AS runner\n`],
      ["the placeholder alone", `FROM scratch AS egress-injector\nFROM egress-injector AS runner\n`],
    ];
    for (const [label, src] of cases) {
      expect(checkBaseImageCensus(src).ok, `expected rejection for ${label}`).toBe(false);
    }
  });

  it("rejects second-member digest divergence across stages", () => {
    const mutated =
      `FROM mirror.gcr.io/library/node:24-trixie-slim@sha256:${"a".repeat(64)} AS deps\n` +
      `FROM mirror.gcr.io/library/node:24-trixie-slim@sha256:${"b".repeat(64)} AS cli-tools\n` +
      `FROM cli-tools AS runner\n`;
    const res = checkBaseImageCensus(mutated);
    expect(res.ok).toBe(false);
    expect(res.reason).toMatch(/digest divergence/);
  });

  // Guard 2 matrix (#14288): a stage that drops the mirror prefix is rejected for exactly that reason.
  const BARE_PIN = /^FROM mirror\.gcr\.io\/library\/(node:\S+) AS (\S+)$/gm;
  const revertCliTools = dockerfile.replace(/^FROM mirror\.gcr\.io\/library\/(node:\S+) AS cli-tools$/m, "FROM $1 AS cli-tools");
  it("the cli-tools revert fixture differs from the real Dockerfile", () => {
    expect(revertCliTools).not.toBe(dockerfile);
  });
  it.each<[string, string]>([
    ["every stage reverts to bare Docker Hub", dockerfile.replace(BARE_PIN, "FROM $1 AS $2")],
    ["explicit docker.io/library/ prefix", dockerfile.replace(BARE_PIN, "FROM docker.io/library/$1 AS $2")],
    ["only cli-tools reverts (third external FROM)", revertCliTools],
    ["tag-only mirror reference", `FROM mirror.gcr.io/library/node:24-trixie-slim AS deps\nFROM deps AS runner\n`],
    ["unescaped-dot host mirrorXgcrXio", `FROM mirrorXgcrXio/library/node:24-trixie-slim@sha256:${"a".repeat(64)} AS deps\nFROM deps AS runner\n`],
    ["mirror without library/", `FROM mirror.gcr.io/node:24-trixie-slim@sha256:${"a".repeat(64)} AS deps\nFROM deps AS runner\n`],
  ])("rejects %s", (_label, src) => {
    const res = checkBaseImageCensus(src);
    expect(res.ok).toBe(false);
    expect(res.reason).toMatch(/is not a digest-pinned/);
  });

  it("rejects an empty Dockerfile or comment-only FROM (anti-vacuity)", () => {
    expect(checkBaseImageCensus("").ok).toBe(false);
    expect(checkBaseImageCensus("# FROM mirror.gcr.io/library/node:24-trixie-slim@sha256:" + "a".repeat(64)).ok).toBe(false);
  });

  it("passes on a non-canonical compliant Dockerfile with a rotated valid 64-hex digest and runner final stage", () => {
    const rotated = "1".repeat(64);
    const nonCanonical =
      `FROM mirror.gcr.io/library/node:24-trixie-slim@sha256:${rotated} AS deps\n` +
      `FROM mirror.gcr.io/library/node:24-trixie-slim@sha256:${rotated} AS cli-tools\n` +
      `FROM cli-tools AS runner\n`;
    const res = checkBaseImageCensus(nonCanonical);
    expect(res.ok, res.reason).toBe(true);
    expect(res.digests).toEqual([`mirror.gcr.io/library/node:24-trixie-slim@sha256:${rotated}`]);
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
      `RUN ${extracted.body ?? "ssh -Q kex | grep -x 'mlkem768x25519-sha256' >/dev/null"}`,
      "RUN apt-get update && apt-get install -y --no-install-recommends openssh-client",
    ].join("\n");
    expect(extractPqcFloorRun(reordered).afterOpensshInstall).toBe(false);
  });

  it("rejects empty runner stage or missing floor RUN (anti-vacuity)", () => {
    const emptyRunner = "FROM cli-tools AS runner\nRUN apt-get install -y openssh-client\n";
    expect(extractPqcFloorRun(emptyRunner).body).toBeUndefined();
  });

  it("strict shims reject mutated node -e or ssh -Q cipher invocations", () => {
    const mutatedNode = extracted.body!.replace("node -p ", "node -e ");
    const rNode = runPqcFloorWithShims(mutatedNode, {
      nodeOutput: "24.23.0 3.5.9",
      sshKexLines: ["mlkem768x25519-sha256"],
    });
    expect(rNode.status).not.toBe(0);
    const mutatedSsh = extracted.body!.replace("ssh -Q kex", "ssh -Q cipher");
    const rSsh = runPqcFloorWithShims(mutatedSsh, {
      nodeOutput: "24.23.0 3.5.9",
      sshKexLines: ["mlkem768x25519-sha256"],
    });
    expect(rSsh.status).not.toBe(0);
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
