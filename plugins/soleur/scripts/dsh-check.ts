#!/usr/bin/env bun
/**
 * Offline, read-only verifier for the Soleur DSH plugin adapter (Guard 4, AP-021, AP-023).
 *
 * Performs zero outbound network calls. Distinguishes `UNVERIFIABLE` (missing/unreadable root,
 * exit 2) from `FAIL` (integrity/policy violations, exit 1) and prints `dsh-adapter: ok` on exit 0.
 *
 * @module plugins/soleur/scripts/dsh-check
 */

import { accessSync, constants as fsConstants, readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { loadCanonicalAuthority } from "../dsh/plugin.ts";

/** Structured result returned by {@link verifyDshAdapter}. */
export interface DshCheckReport {
  readonly status: "OK" | "FAIL" | "UNVERIFIABLE";
  readonly checksRun: number;
  readonly errors: readonly string[];
}

/** Options for {@link verifyDshAdapter}. */
export interface VerifyDshOptions {
  readonly repoRoot?: string;
  readonly pluginRoot?: string;
}

const MIN_CHECKS_FLOOR = 6;

function checkReadable(targetPath: string): boolean {
  try {
    accessSync(targetPath, fsConstants.R_OK);
    return true;
  } catch {
    return false;
  }
}

/**
 * Verify DSH adapter manifests, canonical authorities, disposition ledger, and bundle policy.
 */
export function verifyDshAdapter(options: VerifyDshOptions = {}): DshCheckReport {
  const pluginRoot = options.pluginRoot ?? resolve(import.meta.dirname, "..");
  const repoRoot = options.repoRoot ?? resolve(pluginRoot, "../..");

  // AP-021 diagnostic honesty: distinguish unreadable/missing roots from integrity failures.
  if (!checkReadable(repoRoot) || !checkReadable(pluginRoot)) {
    return {
      status: "UNVERIFIABLE",
      checksRun: 0,
      errors: [`unreadable repoRoot (${repoRoot}) or pluginRoot (${pluginRoot})`],
    };
  }

  const errors: string[] = [];
  let checksRun = 0;

  // Check 1: Verified plugin identity + canonical hooks.json + agents.manifest.json + guard scripts.
  checksRun += 1;
  const authRes = loadCanonicalAuthority(pluginRoot);
  if (!authRes.ok) {
    errors.push(`${authRes.code}: ${authRes.reason}`);
  } else if (authRes.authority.agents.length < 70) {
    errors.push(`expected >= 70 canonical agents in manifest, got ${authRes.authority.agents.length}`);
  }

  // Check 2: dsh/INSTRUCTIONS.md exists and contains required CLO notices.
  checksRun += 1;
  try {
    const instructions = readFileSync(join(pluginRoot, "dsh", "INSTRUCTIONS.md"), "utf8");
    if (!instructions.includes("## Tools")) {
      errors.push("plugins/soleur/dsh/INSTRUCTIONS.md missing '## Tools' section");
    }
    if (!instructions.includes("not affiliated with or endorsed by DeepSeek")) {
      errors.push("plugins/soleur/dsh/INSTRUCTIONS.md missing trademark non-endorsement notice");
    }
  } catch (err) {
    errors.push(`unreadable dsh/INSTRUCTIONS.md: ${err instanceof Error ? err.message : String(err)}`);
  }

  // Check 3: cordis.patch.yml has zero hardcoded /home/ or /Users/ paths.
  checksRun += 1;
  try {
    const patchText = readFileSync(join(pluginRoot, "dsh", "cordis.patch.yml"), "utf8");
    if (/\/(?:home|Users)\//.test(patchText)) {
      errors.push("plugins/soleur/dsh/cordis.patch.yml contains a hardcoded /home/ or /Users/ path");
    }
    if (!patchText.includes("soleur-dsh") || !patchText.includes("./cordis-host.ts")) {
      errors.push("plugins/soleur/dsh/cordis.patch.yml missing soleur-dsh ./cordis-host.ts entry");
    }
  } catch (err) {
    errors.push(`unreadable dsh/cordis.patch.yml: ${err instanceof Error ? err.message : String(err)}`);
  }

  // Check 4: packages/dsh-plugin/package.json license, ESM type, zero @deepseek-ai/* deps.
  checksRun += 1;
  try {
    const pkgRaw = readFileSync(join(repoRoot, "packages", "dsh-plugin", "package.json"), "utf8");
    const pkg = JSON.parse(pkgRaw) as Record<string, unknown>;
    if (pkg["type"] !== "module") errors.push("packages/dsh-plugin/package.json must set type=module");
    if (pkg["license"] !== "BUSL-1.1") errors.push("packages/dsh-plugin/package.json must set license=BUSL-1.1");
    if (pkg["private"] !== true) errors.push("packages/dsh-plugin/package.json must stay private=true until #14822");
    for (const depField of ["dependencies", "optionalDependencies", "peerDependencies", "devDependencies"]) {
      const deps = pkg[depField];
      if (typeof deps === "object" && deps !== null && !Array.isArray(deps)) {
        for (const depName of Object.keys(deps as Record<string, unknown>)) {
          if (depName.startsWith("@deepseek-ai/")) {
            errors.push(`packages/dsh-plugin/package.json forbids @deepseek-ai/* dependency (${depName})`);
          }
        }
      }
    }
  } catch (err) {
    errors.push(`invalid packages/dsh-plugin/package.json: ${err instanceof Error ? err.message : String(err)}`);
  }

  // Check 5: .claude/hooks/dsh-dispositions.tsv present and well-formed.
  checksRun += 1;
  try {
    const ledger = readFileSync(join(repoRoot, ".claude", "hooks", "dsh-dispositions.tsv"), "utf8");
    const rows = ledger
      .split("\n")
      .map((l) => l.trim())
      .filter((l) => l.length > 0 && !l.startsWith("#"));
    if (rows.length < 10) {
      errors.push(`.claude/hooks/dsh-dispositions.tsv has too few rows (${rows.length})`);
    }
  } catch (err) {
    errors.push(`unreadable dsh-dispositions.tsv: ${err instanceof Error ? err.message : String(err)}`);
  }

  // Check 6: Zero hardcoded /home/ or /Users/ paths in dsh/plugin.ts or dsh/cordis-host.ts.
  checksRun += 1;
  for (const rel of ["dsh/plugin.ts", "dsh/cordis-host.ts"]) {
    const p = join(pluginRoot, rel);
    if (!checkReadable(p)) continue;
    const text = readFileSync(p, "utf8");
    if (/["'`]\/(?:home|Users)\//.test(text)) {
      errors.push(`plugins/soleur/${rel} contains a hardcoded /home/ or /Users/ path`);
    }
  }

  if (checksRun < MIN_CHECKS_FLOOR) {
    errors.push(`vacuous check floor violation: ran ${checksRun} < ${MIN_CHECKS_FLOOR} (AP-023)`);
  }

  return {
    status: errors.length === 0 ? "OK" : "FAIL",
    checksRun,
    errors,
  };
}

const isMain =
  typeof process !== "undefined" &&
  Array.isArray(process.argv) &&
  typeof process.argv[1] === "string" &&
  resolve(process.argv[1]) === resolve(import.meta.filename);

if (isMain) {
  const report = verifyDshAdapter();
  if (report.status === "OK") {
    process.stdout.write("dsh-adapter: ok\n");
    process.exit(0);
  }
  for (const err of report.errors) {
    process.stderr.write(`dsh-adapter: ${report.status}: ${err}\n`);
  }
  process.exit(report.status === "UNVERIFIABLE" ? 2 : 1);
}
