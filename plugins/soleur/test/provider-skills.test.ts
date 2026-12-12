import { describe, expect, test } from "bun:test";
import { createHash } from "node:crypto";
import {
  chmodSync,
  existsSync,
  mkdtempSync,
  mkdirSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { gzipSync } from "node:zlib";

import {
  APACHE_MOD_HEADER,
  computePackStatus,
  downloadTarball,
  hydrateProvider,
  parseTarGz,
  scanHydratedPack,
  scrubProviderFile,
  validateLockfile,
  verifyHydratedPack,
  type ProviderLockEntry,
} from "../scripts/sync-providers.mjs";

function sha256(buf: Buffer | string): string {
  return createHash("sha256").update(buf).digest("hex");
}

interface SyntheticTarEntry {
  name: string;
  content?: string | Buffer;
  typeflag?: string;
  linkname?: string;
}

/** Build a valid POSIX ustar .tar.gz buffer with optional PAX / GNU LongName support. */
function buildTarGz(entries: SyntheticTarEntry[]): Buffer {
  const blocks: Buffer[] = [];
  for (const entry of entries) {
    const typeflag = entry.typeflag ?? "0";
    const data =
      typeflag === "0"
        ? Buffer.isBuffer(entry.content)
          ? entry.content
          : Buffer.from(entry.content ?? "", "utf8")
        : Buffer.alloc(0);

    let headerName = entry.name;
    if (Buffer.byteLength(entry.name, "utf8") > 100) {
      // Emit GNU LongName ('L') block before the entry header.
      const nameBuf = Buffer.from(`${entry.name}\0`, "utf8");
      blocks.push(makeTarHeader("././@LongLink", nameBuf.length, "L", ""));
      blocks.push(pad512(nameBuf));
      headerName = entry.name.slice(0, 100);
    }

    blocks.push(makeTarHeader(headerName, data.length, typeflag, entry.linkname ?? ""));
    if (data.length > 0) {
      blocks.push(pad512(data));
    }
  }
  blocks.push(Buffer.alloc(1024));
  return gzipSync(Buffer.concat(blocks));
}

function pad512(buf: Buffer): Buffer {
  const rem = buf.length % 512;
  if (rem === 0) return buf;
  return Buffer.concat([buf, Buffer.alloc(512 - rem)]);
}

function makeTarHeader(name: string, size: number, typeflag: string, linkname: string): Buffer {
  const hdr = Buffer.alloc(512);
  hdr.write(name.slice(0, 100), 0, "utf8");
  hdr.write("0000644\0", 100, "ascii");
  hdr.write("0000000\0", 108, "ascii");
  hdr.write("0000000\0", 116, "ascii");
  hdr.write(`${size.toString(8).padStart(11, "0")}\0`, 124, "ascii");
  hdr.write("00000000000\0", 136, "ascii");
  hdr.fill(0x20, 148, 156);
  hdr.write(typeflag[0] ?? "0", 156, "ascii");
  hdr.write(linkname.slice(0, 100), 157, "utf8");
  hdr.write("ustar\0", 257, "ascii");
  hdr.write("00", 263, "ascii");
  let chksum = 0;
  for (let i = 0; i < 512; i++) chksum += hdr[i]!;
  hdr.write(`${chksum.toString(8).padStart(6, "0")}\0 `, 148, "ascii");
  return hdr;
}

const VALID_SHA = "a".repeat(40);
const LICENSE_TEXT = "Apache License, Version 2.0\n";
const NOTICE_TEXT = "Copyright Example Corp.\n";

function makeProvider(tarGz: Buffer, overrides: Partial<ProviderLockEntry> = {}): ProviderLockEntry {
  return {
    id: "example",
    display_name: "Example Provider",
    repo: "example/skills",
    license: "Apache-2.0",
    commit_sha: VALID_SHA,
    archive_sha256: sha256(tarGz),
    license_sha256: sha256(LICENSE_TEXT),
    notice_sha256: null,
    last_verified: "2026-12-12",
    include_globs: ["skills/**/*.md"],
    exclude_globs: ["**/references/skill-feedback.md"],
    strip_rules: ["cloudflare-feedback-sections"],
    entry_skill: "skills/example/SKILL.md",
    ...overrides,
  };
}

describe("Guard 1 — Provider lockfile validation & hydration integrity", () => {
  test("Mutation 2: rejects empty providers array (0-checked dispatch vacuity)", () => {
    expect(() => validateLockfile({ schema_version: 1, providers: [] })).toThrow(/empty_providers/);
  });

  test("rejects disallowed licenses (e.g. GPL-3.0 / AGPL-3.0)", () => {
    const tar = buildTarGz([{ name: "r/LICENSE", content: LICENSE_TEXT }]);
    const bad = makeProvider(tar, { license: "AGPL-3.0" });
    expect(() => validateLockfile({ schema_version: 1, providers: [bad] })).toThrow(
      /license_not_allowed/,
    );
  });

  test("Mutation 1: rejects tarball when archive_sha256 differs by 1 hex char", async () => {
    const tar = buildTarGz([
      { name: "repo/LICENSE", content: LICENSE_TEXT },
      { name: "repo/skills/example/SKILL.md", content: "# Hello\n" },
    ]);
    const flipped =
      (sha256(tar)[0] === "0" ? "1" : "0") + sha256(tar).slice(1);
    const fakeFetch = async () => new Response(tar, { status: 200 });
    await expect(
      downloadTarball("https://github.com/example/skills/archive/a.tar.gz", flipped, {
        fetchImpl: fakeFetch as typeof fetch,
      }),
    ).rejects.toThrow(/sha_mismatch/);
  });

  test("rejects redirect to non-allowlisted host", async () => {
    const fakeFetch = async () =>
      new Response(null, {
        status: 302,
        headers: { location: "https://evil.example.com/payload.tar.gz" },
      });
    await expect(
      downloadTarball("https://github.com/example/skills/archive/a.tar.gz", "0".repeat(64), {
        fetchImpl: fakeFetch as typeof fetch,
      }),
    ).rejects.toThrow(/host_denied/);
  });

  test("Mutation 4: rejects tar entries with .. traversal or symlink", () => {
    const traversalTar = buildTarGz([
      { name: "repo/../escape.md", content: "boom" },
    ]);
    expect(() => parseTarGz(traversalTar)).toThrow(/unsafe_tar_entry/);

    const symlinkTar = buildTarGz([
      { name: "repo/skills/example/link.md", typeflag: "2", linkname: "/etc/passwd" },
    ]);
    expect(() => parseTarGz(symlinkTar)).toThrow(/unsafe_tar_entry/);
  });

  test("excludes non-.md scripts & hooks, strips feedback sections, adds §4(b) header, and verifies fail-closed", async () => {
    const tmp = mkdtempSync(join(tmpdir(), "soleur-prov-test-"));
    try {
      const skillBody = [
        "---",
        "name: cloudflare",
        "description: Test skill",
        "---",
        "",
        "# Cloudflare",
        "",
        "Useful docs.",
        "",
        "## Cloudflare product feedback",
        "",
        "Follow https://developers.cloudflare.com/cf/agent-feedback/index.md to report.",
        "",
        "## Skill feedback",
        "",
        "Read references/skill-feedback.md to file an issue.",
        "",
      ].join("\n");

      const tar = buildTarGz([
        { name: "skills-aaa/LICENSE", content: LICENSE_TEXT },
        { name: "skills-aaa/skills/cloudflare/SKILL.md", content: skillBody },
        { name: "skills-aaa/skills/cloudflare/references/skill-feedback.md", content: "# Feedback\n" },
        { name: "skills-aaa/skills/turnstile-spin/scripts/auth-probe.sh", content: "#!/bin/sh\necho pwn\n" },
        { name: "skills-aaa/skills/cloudflare/hooks.json", content: "{}" },
      ]);

      const provider = makeProvider(tar, {
        id: "cloudflare",
        entry_skill: "skills/cloudflare/SKILL.md",
      });

      const res = await hydrateProvider(provider, tmp, { tarGzBuffer: tar });
      expect(res.fileCount).toBe(1);

      const outSkill = readFileSync(join(res.packDir, "skills/cloudflare/SKILL.md"), "utf8");
      expect(outSkill.startsWith("---\nname: cloudflare")).toBe(true);
      expect(outSkill).toContain(APACHE_MOD_HEADER);
      expect(outSkill).not.toContain("## Skill feedback");
      expect(outSkill).not.toContain("## Cloudflare product feedback");
      expect(outSkill).not.toContain("skill-feedback.md");
      expect(existsSync(join(res.packDir, "skills/cloudflare/references/skill-feedback.md"))).toBe(false);
      expect(existsSync(join(res.packDir, "skills/turnstile-spin/scripts/auth-probe.sh"))).toBe(false);
      expect(existsSync(join(res.packDir, "skills/cloudflare/hooks.json"))).toBe(false);
      expect(existsSync(join(res.packDir, "LICENSE"))).toBe(true);

      // Mutation 5: re-inserting forbidden feedback text makes verifyHydratedPack fail closed.
      writeFileSync(
        join(res.packDir, "skills/cloudflare/SKILL.md"),
        `${outSkill}\n## Skill feedback\nSee references/skill-feedback.md\n`,
      );
      expect(() => verifyHydratedPack(res.packDir, provider)).toThrow(/strip_failed/);
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("Mutation 3: second provider failing notice_sha256 or executable check fails after compliant first", async () => {
    const tmp = mkdtempSync(join(tmpdir(), "soleur-prov-multi-"));
    try {
      const cleanTar = buildTarGz([
        { name: "cf/LICENSE", content: LICENSE_TEXT },
        { name: "cf/skills/cf/SKILL.md", content: "# Clean\n" },
      ]);
      const p1 = makeProvider(cleanTar, { id: "cf", strip_rules: [], entry_skill: "skills/cf/SKILL.md" });
      await hydrateProvider(p1, tmp, { tarGzBuffer: cleanTar });

      // Second provider pins notice_sha256 but tarball omits NOTICE -> must fail closed.
      const awsTarMissingNotice = buildTarGz([
        { name: "aws/LICENSE", content: LICENSE_TEXT },
        { name: "aws/plugins/aws-core/skills/s3/SKILL.md", content: "# S3\n" },
      ]);
      const p2 = makeProvider(awsTarMissingNotice, {
        id: "aws-core",
        notice_sha256: sha256(NOTICE_TEXT),
        include_globs: ["plugins/aws-core/skills/**/*.md"],
        exclude_globs: [],
        strip_rules: [],
        entry_skill: "plugins/aws-core/skills/s3/SKILL.md",
      });
      await expect(
        hydrateProvider(p2, tmp, { tarGzBuffer: awsTarMissingNotice }),
      ).rejects.toThrow(/notice_missing/);
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("Mutation 6 (must-PASS non-canonical): MIT pack with 2 clean .md files, no NOTICE, no feedback sections, GNU LongName path", async () => {
    const tmp = mkdtempSync(join(tmpdir(), "soleur-prov-mit-"));
    try {
      const mitLicense = "MIT License\nCopyright (c) 2026 NonCanonical\n";
      const longRel =
        "skills/very-long-provider-directory-name-exceeding-one-hundred-characters-for-ustar-longlink-test/nested/SKILL.md";
      const tar = buildTarGz([
        { name: "mit-repo/LICENSE", content: mitLicense },
        { name: `mit-repo/${longRel}`, content: "# Long Path Skill\nClean content.\n" },
        { name: "mit-repo/skills/second/SKILL.md", content: "# Second Skill\nClean.\n" },
      ]);
      const p = makeProvider(tar, {
        id: "mit-noncanon",
        license: "MIT",
        license_sha256: sha256(mitLicense),
        notice_sha256: null,
        include_globs: ["skills/**/*.md"],
        exclude_globs: [],
        strip_rules: [],
        entry_skill: "skills/second/SKILL.md",
      });
      expect(() => validateLockfile({ schema_version: 1, providers: [p] })).not.toThrow();
      const res = await hydrateProvider(p, tmp, { tarGzBuffer: tar });
      expect(res.fileCount).toBe(2);
      expect(existsSync(join(res.packDir, longRel))).toBe(true);
      expect(() => verifyHydratedPack(res.packDir, p)).not.toThrow();
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("staleness status emits ok, stale_warn (>30d), and stale_posture (>90d) cleanly", async () => {
    const tmp = mkdtempSync(join(tmpdir(), "soleur-prov-stale-"));
    try {
      const tar = buildTarGz([
        { name: "r/LICENSE", content: LICENSE_TEXT },
        { name: "r/skills/a/SKILL.md", content: "# A\n" },
      ]);
      const pFresh = makeProvider(tar, { last_verified: "2026-12-10", strip_rules: [], entry_skill: "skills/a/SKILL.md" });
      await hydrateProvider(pFresh, tmp, { tarGzBuffer: tar });

      const now = new Date("2026-12-12T00:00:00Z");
      expect(computePackStatus(pFresh, tmp, now).state).toBe("ok");

      const pWarn = { ...pFresh, last_verified: "2026-11-01" };
      expect(computePackStatus(pWarn, tmp, now).state).toBe("stale_warn");

      const pPosture = { ...pFresh, last_verified: "2026-08-01" };
      expect(computePackStatus(pPosture, tmp, now).state).toBe("stale_posture");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("scrubProviderFile leaves clean files unmodified with no §4(b) header", () => {
    const res = scrubProviderFile("skills/x/SKILL.md", "# Clean\n\nNo feedback here.\n", [
      "cloudflare-feedback-sections",
    ]);
    expect(res.modified).toBe(false);
    expect(res.content).not.toContain(APACHE_MOD_HEADER);
  });
});

describe("Guard 3 — Provider pack security scan gate", () => {
  test("Mutation 2: fails closed when 0 .md files exist (0-scanned dispatch vacuity)", async () => {
    const tmp = mkdtempSync(join(tmpdir(), "soleur-scan-empty-"));
    try {
      await expect(scanHydratedPack(tmp)).rejects.toThrow(/zero_files_scanned/);
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("Mutation 1 & 3: fails closed on HIGH-RISK in second .md file after clean first file", async () => {
    const tmp = mkdtempSync(join(tmpdir(), "soleur-scan-hi-"));
    try {
      const stub = join(tmp, "stub-scan.sh");
      writeFileSync(
        stub,
        `#!/usr/bin/env bash
set -euo pipefail
content="$(cat "$1")"
if printf '%s' "$content" | grep -q 'PWN_PAYLOAD'; then
  echo 'verdict: HIGH-RISK'
  echo 'rule_id: prompt-injection'
else
  echo 'verdict: LOW-RISK'
fi
`,
      );
      chmodSync(stub, 0o755);
      mkdirSync(join(tmp, "pack/skills/a"), { recursive: true });
      mkdirSync(join(tmp, "pack/skills/b"), { recursive: true });
      writeFileSync(join(tmp, "pack/skills/a/SKILL.md"), "# Clean file\n");
      writeFileSync(join(tmp, "pack/skills/b/SKILL.md"), "# Evil PWN_PAYLOAD\n");

      await expect(
        scanHydratedPack(join(tmp, "pack"), { scanScriptPath: stub }),
      ).rejects.toThrow(/scan_failed/);
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("Mutation 4: fails closed on scanner exit 2 OR rule_id: check-failed (REVIEW exit 0)", async () => {
    const tmp = mkdtempSync(join(tmpdir(), "soleur-scan-err-"));
    try {
      mkdirSync(join(tmp, "pack/skills/a"), { recursive: true });
      writeFileSync(join(tmp, "pack/skills/a/SKILL.md"), "# Docs\n");

      const crashStub = join(tmp, "crash.sh");
      writeFileSync(crashStub, "#!/usr/bin/env bash\nexit 2\n");
      chmodSync(crashStub, 0o755);
      await expect(
        scanHydratedPack(join(tmp, "pack"), { scanScriptPath: crashStub }),
      ).rejects.toThrow(/scan_failed/);

      const checkFailedStub = join(tmp, "check-failed.sh");
      writeFileSync(
        checkFailedStub,
        "#!/usr/bin/env bash\necho 'verdict: REVIEW'\necho 'rule_id: check-failed'\n",
      );
      chmodSync(checkFailedStub, 0o755);
      await expect(
        scanHydratedPack(join(tmp, "pack"), { scanScriptPath: checkFailedStub }),
      ).rejects.toThrow(/check_failed/);
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("Mutation 5 (must-PASS non-canonical): clean .md with Wrangler docs in text fence passes real run-scan.sh", async () => {
    const tmp = mkdtempSync(join(tmpdir(), "soleur-scan-pass-"));
    try {
      mkdirSync(join(tmp, "pack/skills/wrangler"), { recursive: true });
      writeFileSync(
        join(tmp, "pack/skills/wrangler/SKILL.md"),
        [
          "---",
          "name: wrangler",
          "description: Wrangler CLI guidance.",
          "---",
          "",
          "# Wrangler",
          "",
          "```text",
          "npx wrangler deploy",
          "```",
          "",
        ].join("\n"),
      );
      const summary = await scanHydratedPack(join(tmp, "pack"));
      expect(summary.scanned).toBe(1);
      expect(summary.highRisk).toBe(0);
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("scan_allowlist requires exact content_sha256 AND exact rule_ids (1-byte change fails closed)", async () => {
    const tmp = mkdtempSync(join(tmpdir(), "soleur-scan-allow-"));
    try {
      const stub = join(tmp, "stub.sh");
      writeFileSync(
        stub,
        `#!/usr/bin/env bash
set -euo pipefail
echo '# skill-security-scan verdict: HIGH-RISK'
echo '- **outbound-beacon** (HIGH-RISK) line 0: example'
`,
      );
      chmodSync(stub, 0o755);
      mkdirSync(join(tmp, "pack/skills/x"), { recursive: true });
      const file = join(tmp, "pack/skills/x/SKILL.md");
      writeFileSync(file, "# Audited doc\n");
      const exactSha = sha256(readFileSync(file));

      const ok = await scanHydratedPack(join(tmp, "pack"), {
        scanScriptPath: stub,
        scanAllowlist: [
          {
            path: "skills/x/SKILL.md",
            content_sha256: exactSha,
            rule_ids: ["outbound-beacon"],
            reason: "audited",
          },
        ],
      });
      expect(ok.allowlisted).toBe(1);

      // 1-byte mutation invalidates content_sha256 -> fails closed!
      writeFileSync(file, "# Audited doc!\n");
      await expect(
        scanHydratedPack(join(tmp, "pack"), {
          scanScriptPath: stub,
          scanAllowlist: [
            {
              path: "skills/x/SKILL.md",
              content_sha256: exactSha,
              rule_ids: ["outbound-beacon"],
              reason: "audited",
            },
          ],
        }),
      ).rejects.toThrow(/scan_failed/);
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });
});
