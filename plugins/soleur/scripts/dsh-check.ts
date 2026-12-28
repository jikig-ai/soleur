#!/usr/bin/env node
/**
 * Offline, read-only verifier for the Soleur DSH plugin adapter (Guard 4, AP-021, AP-023).
 *
 * Performs zero outbound network calls. Distinguishes `UNVERIFIABLE` (missing/unreadable root,
 * exit 2) from `FAIL` (integrity/policy violations, exit 1) and prints `dsh-adapter: ok` on exit 0.
 *
 * @module plugins/soleur/scripts/dsh-check
 */

import { accessSync, constants as fsConstants, readFileSync, realpathSync } from "node:fs";
import { join, resolve } from "node:path";
import { loadCanonicalAuthority } from "../dsh/plugin.ts";
import { isPlainObject } from "./dsh-release-gate.ts";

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
const VALID_DISPOSITIONS = new Set([
  "bind",
  "downgraded",
  "already-covered-by-config",
  "absent-with-reason",
]);

function checkReadable(targetPath: string): boolean {
  try {
    accessSync(targetPath, fsConstants.R_OK);
    return true;
  } catch {
    return false;
  }
}

function isContainedPackageRelative(target: unknown): boolean {
  return (
    typeof target === "string" &&
    target.startsWith("./") &&
    !target.includes("\\") &&
    !target.includes("\0") &&
    !target.split("/").includes("..")
  );
}

const FORBIDDEN_LIFECYCLE_HOOKS = new Set([
  "preinstall",
  "install",
  "postinstall",
  "prepare",
  "preprepare",
  "postprepare",
  "prepublish",
  "prepublishOnly",
  "prepack",
  "postpack",
  "preversion",
  "version",
  "postversion",
]);

function sameResolvedPath(a: string, b: string): boolean {
  try {
    return realpathSync(a) === realpathSync(b);
  } catch {
    return resolve(a) === resolve(b);
  }
}

/**
 * Verify DSH adapter manifests, canonical authorities, disposition ledger, and bundle policy.
 */
export function verifyDshAdapter(options: VerifyDshOptions = {}): DshCheckReport {
  const pluginRoot = options.pluginRoot ?? resolve(import.meta.dirname, "..");
  const repoRoot = options.repoRoot ?? resolve(pluginRoot, "../..");

  // AP-021 diagnostic honesty: distinguish unreadable/missing roots from integrity failures.
  if (!checkReadable(pluginRoot)) {
    return {
      status: "UNVERIFIABLE",
      checksRun: 0,
      errors: [`unreadable pluginRoot (${pluginRoot})`],
    };
  }

  // Canonical monorepo plugins/soleur/ has no package.json, whereas every standalone installed
  // @soleur/dsh package carries package.json at pluginRoot. Check standalone first so an unpacked
  // package inside or beneath a monorepo checkout is never misclassified as monorepo mode.
  const standalonePkgPath = join(pluginRoot, "package.json");
  const monorepoPkgPath = join(repoRoot, "packages", "dsh-plugin", "package.json");
  const isStandalonePackage = checkReadable(standalonePkgPath);

  if (!isStandalonePackage && !checkReadable(repoRoot)) {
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

  // Check 4: package.json license, ESM type, publish metadata, contained exports/patch, zero @deepseek-ai/* deps.
  // Supports both monorepo layout (<repoRoot>/packages/dsh-plugin/package.json with private=true)
  // and standalone installed @soleur/dsh package layout (<pluginRoot>/package.json without private).
  checksRun += 1;
  const pkgPath = isStandalonePackage ? standalonePkgPath : monorepoPkgPath;
  const pkgLabel = isStandalonePackage ? "package.json" : "packages/dsh-plugin/package.json";
  try {
    const pkgRaw = readFileSync(pkgPath, "utf8");
    const pkgParsed: unknown = JSON.parse(pkgRaw);
    if (!isPlainObject(pkgParsed)) {
      errors.push(`${pkgLabel} root must be a JSON object`);
    } else {
      const pkg = pkgParsed;
      if (pkg["name"] !== "@soleur/dsh") {
        errors.push(`${pkgLabel} name must be '@soleur/dsh', got '${String(pkg["name"])}'`);
      }
      if (typeof pkg["name"] === "string" && /deepseek\s*harness/i.test(pkg["name"])) {
        errors.push(`${pkgLabel} name must not contain 'DeepSeek Harness'`);
      }
      if (pkg["type"] !== "module") errors.push(`${pkgLabel} must set type=module`);
      if (pkg["license"] !== "BUSL-1.1") errors.push(`${pkgLabel} must set license=BUSL-1.1`);
      if (isStandalonePackage) {
        if ("private" in pkg) {
          errors.push(`${pkgLabel} in published package must omit private`);
        }
      } else if (pkg["private"] !== true) {
        errors.push(`${pkgLabel} must stay private=true (staged dist/ strips private at publish time)`);
      }
      if (pkg["author"] !== "Jikigai") {
        errors.push(`${pkgLabel} must set author='Jikigai'`);
      }

      const pubCfg = pkg["publishConfig"];
      if (!isPlainObject(pubCfg) || pubCfg["access"] !== "public") {
        errors.push(`${pkgLabel} must set publishConfig.access='public'`);
      }

      const repoObj = pkg["repository"];
      if (
        !isPlainObject(repoObj) ||
        repoObj["type"] !== "git" ||
        repoObj["url"] !== "git+https://github.com/jikig-ai/soleur.git" ||
        repoObj["directory"] !== "packages/dsh-plugin"
      ) {
        errors.push(`${pkgLabel} repository must point to git+https://github.com/jikig-ai/soleur.git (packages/dsh-plugin)`);
      }

      const keywords = pkg["keywords"];
      if (Array.isArray(keywords)) {
        for (const kw of keywords) {
          if (typeof kw === "string" && /deepseek\s*harness/i.test(kw)) {
            errors.push(`${pkgLabel} keywords must not contain 'DeepSeek Harness' (${kw})`);
          }
        }
      }

      const exportsObj = pkg["exports"];
      if (!isPlainObject(exportsObj)) {
        errors.push(`${pkgLabel} must declare an exports object`);
      } else {
        for (const [key, target] of Object.entries(exportsObj)) {
          if (!isContainedPackageRelative(target)) {
            errors.push(`${pkgLabel} exports['${key}'] escapes package root: ${String(target)}`);
          }
        }
      }

      const dshMeta = pkg["dsh"];
      const bundleMeta = isPlainObject(dshMeta) ? dshMeta["bundle"] : undefined;
      const patchTarget = isPlainObject(bundleMeta) ? bundleMeta["patch"] : undefined;
      if (patchTarget !== "./cordis.patch.yml") {
        errors.push(`${pkgLabel} dsh.bundle.patch must equal './cordis.patch.yml': ${String(patchTarget)}`);
      }

      for (const depField of [
        "dependencies",
        "optionalDependencies",
        "peerDependencies",
        "devDependencies",
        "bundledDependencies",
        "bundleDependencies",
      ]) {
        const deps = pkg[depField];
        if (Array.isArray(deps)) {
          for (const depName of deps) {
            if (typeof depName === "string" && depName.startsWith("@deepseek-ai/")) {
              errors.push(`${pkgLabel} forbids @deepseek-ai/* dependency (${depName})`);
            }
          }
        } else if (isPlainObject(deps)) {
          for (const depName of Object.keys(deps)) {
            if (depName.startsWith("@deepseek-ai/")) {
              errors.push(`${pkgLabel} forbids @deepseek-ai/* dependency (${depName})`);
            }
          }
        }
      }

      const scriptsObj = pkg["scripts"];
      if (isPlainObject(scriptsObj)) {
        for (const key of Object.keys(scriptsObj)) {
          if (FORBIDDEN_LIFECYCLE_HOOKS.has(key)) {
            errors.push(`${pkgLabel} forbids npm lifecycle script '${key}'`);
          }
        }
      }
    }
  } catch (err) {
    errors.push(`invalid ${pkgLabel}: ${err instanceof Error ? err.message : String(err)}`);
  }

  // Check 5: .claude/hooks/dsh-dispositions.tsv 7-column schema and hooks.json parity (monorepo checkout)
  // or staged LICENSE/NOTICE/index.ts integrity (standalone installed npm package).
  checksRun += 1;
  if (isStandalonePackage) {
    for (const reqFile of ["LICENSE", "NOTICE", "index.ts", "cordis.patch.yml"]) {
      if (!checkReadable(join(pluginRoot, reqFile))) {
        errors.push(`standalone @soleur/dsh package missing ${reqFile}`);
      }
    }
  } else {
    try {
      const ledger = readFileSync(join(repoRoot, ".claude", "hooks", "dsh-dispositions.tsv"), "utf8");
      const rows = ledger
        .split("\n")
        .map((l) => l.trim())
        .filter((l) => l.length > 0 && !l.startsWith("#"));
      if (rows.length < 14) {
        errors.push(`.claude/hooks/dsh-dispositions.tsv has too few rows (${rows.length})`);
      }
      for (let i = 0; i < rows.length; i++) {
        const cols = (rows[i] ?? "").split("\t");
        if (cols.length !== 7 || cols.some((c) => c.trim().length === 0)) {
          errors.push(`.claude/hooks/dsh-dispositions.tsv row ${i + 1} is not 7 non-empty TAB columns`);
        } else if (!VALID_DISPOSITIONS.has(cols[4] ?? "")) {
          errors.push(`.claude/hooks/dsh-dispositions.tsv row ${i + 1} has invalid disposition '${String(cols[4])}'`);
        }
      }
    } catch (err) {
      errors.push(`unreadable dsh-dispositions.tsv: ${err instanceof Error ? err.message : String(err)}`);
    }
  }

  // Check 6: dsh/plugin.ts & dsh/cordis-host.ts exist, have zero hardcoded /home/ or /Users/ paths,
  // and have zero @deepseek-ai/* runtime imports (AP-023 non-vacuous fail-closed).
  checksRun += 1;
  for (const rel of ["dsh/plugin.ts", "dsh/cordis-host.ts"]) {
    const p = join(pluginRoot, rel);
    if (!checkReadable(p)) {
      errors.push(`missing or unreadable adapter source: plugins/soleur/${rel}`);
      continue;
    }
    const text = readFileSync(p, "utf8");
    if (/["'`]\/(?:home|Users)\//.test(text)) {
      errors.push(`plugins/soleur/${rel} contains a hardcoded /home/ or /Users/ path`);
    }
    if (/(?:from|import|require)\s*\(?["'`]@deepseek-ai\//.test(text)) {
      errors.push(`plugins/soleur/${rel} contains a forbidden @deepseek-ai/* runtime import`);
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

const USAGE = [
  "Usage: node|bun plugins/soleur/scripts/dsh-check.ts [--help|-h]",
  "",
  "Offline read-only verifier for the Soleur DSH adapter (supports monorepo checkout and installed @soleur/dsh package).",
  "Exit codes: 0 OK, 1 FAIL, 2 UNVERIFIABLE or usage error.",
].join("\n");

const isMain =
  typeof process !== "undefined" &&
  Array.isArray(process.argv) &&
  typeof process.argv[1] === "string" &&
  sameResolvedPath(process.argv[1], import.meta.filename);

if (isMain) {
  const cliArgs = process.argv.slice(2);
  for (const arg of cliArgs) {
    if (arg === "--help" || arg === "-h") {
      process.stdout.write(`${USAGE}\n`);
      process.exit(0);
    }
    process.stderr.write(`dsh-adapter: UNVERIFIABLE: unknown argument '${arg}'\n`);
    process.exit(2);
  }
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
