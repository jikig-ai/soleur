#!/usr/bin/env node
/**
 * Generate and validate the DSH Format 1 plugin-market index (`https://soleur.ai/dsh/index.json`).
 *
 *   node plugins/soleur/scripts/dsh-market-index.ts --from-npm --out _site/dsh/index.json
 *
 * Pure Node 24/26 ESM (`node:` built-ins only, `erasableSyntaxOnly: true`, zero external deps).
 * Enforces upstream `deepseek-ai/deepseek-harness/docs/user/guide/plugin-market.md` Format 1:
 * `format: 1`, integer Unix-second `publishTimestamp`, non-empty stable-SemVer `versions`, and
 * `source: { type: "npm" }`. Skips cleanly with zero directory/file creation on HTTP 404 or
 * prerelease-only packuments; fails closed (exit 1) on non-200/404 or schema errors so transient
 * npm outages never wipe a live Cloudflare Pages deployment.
 *
 * @module plugins/soleur/scripts/dsh-market-index
 */

import { randomBytes } from "node:crypto";
import {
  closeSync,
  constants as fsConstants,
  fchmodSync,
  fsyncSync,
  lstatSync,
  mkdirSync,
  openSync,
  renameSync,
  unlinkSync,
  writeSync,
} from "node:fs";
import { dirname, join, resolve } from "node:path";
import {
  STABLE_RELEASE_RE,
  appendNoFollow,
  fetchNpmPackument,
  isPlainObject,
  sanitizeLogValue,
  type FetchPackumentOptions,
} from "./dsh-release-gate.ts";

/** Hardcoded npm packument URL for `@soleur/dsh`. */
export const SOLEUR_DSH_PACKUMENT_URL = "https://registry.npmjs.org/@soleur%2fdsh";

const MIN_UNIX_SECONDS = 1_000_000_000;
const MAX_UNIX_SECONDS_EXCLUSIVE = 100_000_000_000;
const MAX_INDEX_JSON_BYTES = 10 * 1024 * 1024;
const ENGINES_DSH_RE = /^[><=~^0-9A-Za-z. *|-]{1,64}$/;

/** Localized text value allowed by DSH Format 1 (`string` or language-keyed map with `en`). */
export type LocalizedText = string | Readonly<Record<string, string>>;

/** Single published version entry in a DSH Format 1 plugin-market index. */
export interface DshMarketVersion {
  readonly version: string;
  readonly publishTimestamp: number;
  readonly source: { readonly type: "npm" };
  readonly engines?: { readonly dsh: string };
}

/** Package metadata used to construct a DSH Format 1 plugin entry. */
export interface DshMarketPackageMeta {
  readonly name: string;
  readonly title: LocalizedText;
  readonly description: string;
  readonly author: string;
  readonly homepage: string;
  readonly repository: {
    readonly url: string;
    readonly directory: string;
  };
}

/** Single plugin entry in a DSH Format 1 plugin-market index. */
export interface DshMarketPlugin extends DshMarketPackageMeta {
  readonly versions: readonly DshMarketVersion[];
}

/** Root DSH Format 1 plugin-market index document. */
export interface DshMarketIndex {
  readonly format: 1;
  readonly title: LocalizedText;
  readonly plugins: readonly DshMarketPlugin[];
}

/** Result returned by {@link validateMarketIndex}. */
export type MarketIndexValidationResult =
  | { readonly ok: true; readonly index: DshMarketIndex }
  | { readonly ok: false; readonly errors: readonly string[] };

/** Options for {@link runMarketIndexFromNpm}. */
export interface MarketIndexRunOptions extends FetchPackumentOptions {
  readonly outPath: string;
  readonly stepSummaryPath?: string;
  readonly githubActions?: boolean;
}

/** Structured outcome returned by {@link runMarketIndexFromNpm}. */
export interface MarketIndexRunReport {
  readonly exitCode: 0 | 1;
  readonly status: "skipped-unpublished" | "skipped-no-eligible-versions" | "written" | "error";
  readonly stdoutLine: string;
  readonly annotation?: string;
  readonly versionCount?: number;
  readonly reason?: string;
}

/** Canonical package metadata emitted into `https://soleur.ai/dsh/index.json` (pinned to `packages/dsh-plugin/package.json`). */
export const DEFAULT_PACKAGE_META: DshMarketPackageMeta = {
  name: "@soleur/dsh",
  title: "Soleur for DSH",
  description:
    "Soleur AI engineering workflows, skills, and safety guards for DSH (compatible with DeepSeek Harness).",
  author: "Jikigai",
  homepage: "https://soleur.ai",
  repository: {
    url: "https://github.com/jikig-ai/soleur",
    directory: "packages/dsh-plugin",
  },
};

function compareStableSemverDesc(a: string, b: string): number {
  const ma = STABLE_RELEASE_RE.exec(a);
  const mb = STABLE_RELEASE_RE.exec(b);
  if (ma === null || mb === null) return a < b ? 1 : a > b ? -1 : 0;
  for (let i = 1; i <= 3; i += 1) {
    const na = Number(ma[i] ?? "0");
    const nb = Number(mb[i] ?? "0");
    if (na !== nb) return nb - na;
  }
  return 0;
}

function isValidLocalizedText(v: unknown): v is LocalizedText {
  if (typeof v === "string") return v.trim().length > 0;
  if (!isPlainObject(v)) return false;
  const en = v["en"];
  if (typeof en !== "string" || en.trim().length === 0) return false;
  for (const val of Object.values(v)) {
    if (typeof val !== "string" || val.trim().length === 0) return false;
  }
  return true;
}

function isValidHttpsUrl(v: unknown): v is string {
  if (typeof v !== "string") return false;
  try {
    const parsed = new URL(v);
    return (
      parsed.protocol === "https:" &&
      parsed.hostname.length > 0 &&
      parsed.username.length === 0 &&
      parsed.password.length === 0
    );
  } catch {
    return false;
  }
}

/**
 * Construct a DSH Format 1 plugin-market index document with versions sorted descending by SemVer.
 *
 * @param pkgMeta - Package-level descriptive metadata for `@soleur/dsh`.
 * @param publishedVersions - Eligible stable published versions.
 * @returns Format 1 index document ready for validation and serialization.
 */
export function buildMarketIndex(
  pkgMeta: DshMarketPackageMeta,
  publishedVersions: readonly DshMarketVersion[],
): DshMarketIndex {
  const sorted = [...publishedVersions].sort((a, b) => compareStableSemverDesc(a.version, b.version));
  return {
    format: 1,
    title: "Soleur DSH Plugin Market",
    plugins: [
      {
        name: pkgMeta.name,
        title: pkgMeta.title,
        description: pkgMeta.description,
        author: pkgMeta.author,
        homepage: pkgMeta.homepage,
        repository: {
          url: pkgMeta.repository.url,
          directory: pkgMeta.repository.directory,
        },
        versions: sorted,
      },
    ],
  };
}

/**
 * Strictly validate an arbitrary unknown document against DSH Format 1 invariants.
 *
 * @param doc - Parsed JSON value or in-memory index document.
 * @returns Discriminated `ok` with validated index, or `ok: false` with detailed errors.
 */
export function validateMarketIndex(doc: unknown): MarketIndexValidationResult {
  const errors: string[] = [];
  if (!isPlainObject(doc)) {
    return { ok: false, errors: ["index root must be a JSON object"] };
  }

  if (doc["format"] !== 1) {
    errors.push(`format must equal 1, got ${String(doc["format"])}`);
  }
  if (!isValidLocalizedText(doc["title"])) {
    errors.push("root title must be a non-empty LocalizedText");
  }

  const pluginsRaw = doc["plugins"];
  if (!Array.isArray(pluginsRaw) || pluginsRaw.length === 0) {
    errors.push("plugins must be a non-empty array");
  }

  const seenPluginNames = new Set<string>();
  const validatedPlugins: DshMarketPlugin[] = [];

  if (Array.isArray(pluginsRaw)) {
    for (let i = 0; i < pluginsRaw.length; i += 1) {
      const p = pluginsRaw[i];
      if (!isPlainObject(p)) {
        errors.push(`plugins[${i}] must be an object`);
        continue;
      }
      const name = p["name"];
      if (typeof name !== "string" || name.trim().length === 0) {
        errors.push(`plugins[${i}].name must be a non-empty string`);
      } else if (seenPluginNames.has(name)) {
        errors.push(`duplicate plugin name '${name}'`);
      } else {
        seenPluginNames.add(name);
      }

      const title = p["title"];
      if (!isValidLocalizedText(title)) {
        errors.push(`plugins[${i}].title must be a non-empty LocalizedText`);
      }

      const description = p["description"];
      if (typeof description !== "string" || description.trim().length === 0) {
        errors.push(`plugins[${i}].description must be a non-empty string`);
      }

      const author = p["author"];
      if (typeof author !== "string" || author.trim().length === 0) {
        errors.push(`plugins[${i}].author must be a non-empty string`);
      }

      const homepage = p["homepage"];
      if (!isValidHttpsUrl(homepage)) {
        errors.push(`plugins[${i}].homepage must be an https:// URL`);
      }

      const repo = p["repository"];
      let repoUrl = "";
      let repoDir = "";
      if (
        !isPlainObject(repo) ||
        !isValidHttpsUrl(repo["url"]) ||
        typeof repo["directory"] !== "string" ||
        repo["directory"].trim().length === 0
      ) {
        errors.push(`plugins[${i}].repository must provide https:// url and non-empty directory`);
      } else {
        repoUrl = repo["url"];
        repoDir = repo["directory"];
      }

      const versionsRaw = p["versions"];
      if (!Array.isArray(versionsRaw) || versionsRaw.length === 0) {
        errors.push(`plugins[${i}].versions must be a non-empty array`);
        continue;
      }

      const seenVersions = new Set<string>();
      const validatedVersions: DshMarketVersion[] = [];

      for (let j = 0; j < versionsRaw.length; j += 1) {
        const v = versionsRaw[j];
        if (!isPlainObject(v)) {
          errors.push(`plugins[${i}].versions[${j}] must be an object`);
          continue;
        }
        const ver = v["version"];
        if (typeof ver !== "string" || !STABLE_RELEASE_RE.test(ver)) {
          errors.push(`plugins[${i}].versions[${j}].version must be stable SemVer >= 1.0.0`);
        } else if (seenVersions.has(ver)) {
          errors.push(`plugins[${i}].versions[${j}] duplicate version '${ver}'`);
        } else {
          seenVersions.add(ver);
        }

        const ts = v["publishTimestamp"];
        if (
          typeof ts !== "number" ||
          !Number.isSafeInteger(ts) ||
          ts < MIN_UNIX_SECONDS ||
          ts >= MAX_UNIX_SECONDS_EXCLUSIVE
        ) {
          errors.push(
            `plugins[${i}].versions[${j}].publishTimestamp must be an integer Unix-second timestamp in [${MIN_UNIX_SECONDS}, ${MAX_UNIX_SECONDS_EXCLUSIVE})`,
          );
        }

        const source = v["source"];
        if (!isPlainObject(source) || source["type"] !== "npm") {
          errors.push(`plugins[${i}].versions[${j}].source must be { type: "npm" }`);
        }

        let enginesOut: { readonly dsh: string } | undefined;
        const engines = v["engines"];
        if (engines !== undefined) {
          if (
            !isPlainObject(engines) ||
            typeof engines["dsh"] !== "string" ||
            engines["dsh"].trim().length === 0 ||
            !ENGINES_DSH_RE.test(engines["dsh"])
          ) {
            errors.push(`plugins[${i}].versions[${j}].engines.dsh is invalid`);
          } else {
            enginesOut = { dsh: engines["dsh"] };
          }
        }

        if (
          typeof ver === "string" &&
          typeof ts === "number" &&
          isPlainObject(source) &&
          source["type"] === "npm"
        ) {
          validatedVersions.push(
            enginesOut !== undefined
              ? { version: ver, publishTimestamp: ts, source: { type: "npm" }, engines: enginesOut }
              : { version: ver, publishTimestamp: ts, source: { type: "npm" } },
          );
        }
      }

      if (
        typeof name === "string" &&
        isValidLocalizedText(title) &&
        typeof description === "string" &&
        typeof author === "string" &&
        isValidHttpsUrl(homepage)
      ) {
        validatedPlugins.push({
          name,
          title,
          description,
          author,
          homepage,
          repository: { url: repoUrl, directory: repoDir },
          versions: validatedVersions,
        });
      }
    }
  }

  if (errors.length === 0) {
    const rootTitle = doc["title"];
    if (isValidLocalizedText(rootTitle)) {
      const candidate: DshMarketIndex = {
        format: 1,
        title: rootTitle,
        plugins: validatedPlugins,
      };
      const serializedBytes = Buffer.byteLength(`${JSON.stringify(candidate, null, 2)}\n`, "utf8");
      if (serializedBytes > MAX_INDEX_JSON_BYTES) {
        errors.push(`serialized index size ${serializedBytes} exceeds ${MAX_INDEX_JSON_BYTES} bytes`);
      } else {
        return { ok: true, index: candidate };
      }
    }
  }

  return { ok: false, errors };
}

function writeIndexAtomically(outPath: string, jsonText: string): void {
  const resolvedOut = resolve(outPath);
  const parentDir = dirname(resolvedOut);

  try {
    const parentStat = lstatSync(parentDir);
    if (parentStat.isSymbolicLink() || !parentStat.isDirectory()) {
      throw new Error(`refusing non-directory or symlink parent: ${parentDir}`);
    }
  } catch (err) {
    const code = isPlainObject(err) ? err["code"] : undefined;
    if (code !== "ENOENT") throw err;
  }

  try {
    const targetStat = lstatSync(resolvedOut);
    if (targetStat.isSymbolicLink() || !targetStat.isFile()) {
      throw new Error(`refusing symlink or non-regular target: ${resolvedOut}`);
    }
  } catch (err) {
    const code = isPlainObject(err) ? err["code"] : undefined;
    if (code !== "ENOENT") throw err;
  }

  mkdirSync(parentDir, { recursive: true, mode: 0o755 });
  const tmpPath = join(parentDir, `.index.json.tmp-${randomBytes(16).toString("hex")}`);
  let fd: number | undefined;
  try {
    fd = openSync(
      tmpPath,
      fsConstants.O_WRONLY | fsConstants.O_CREAT | fsConstants.O_EXCL | fsConstants.O_NOFOLLOW,
      0o644,
    );
    const buf = Buffer.from(jsonText, "utf8");
    let written = 0;
    while (written < buf.length) {
      written += writeSync(fd, buf, written, buf.length - written);
    }
    fchmodSync(fd, 0o644);
    fsyncSync(fd);
    closeSync(fd);
    fd = undefined;
    renameSync(tmpPath, resolvedOut);
  } catch (err) {
    if (fd !== undefined) {
      try {
        closeSync(fd);
      } catch {
        // Best-effort fd close.
      }
    }
    try {
      unlinkSync(tmpPath);
    } catch {
      // Best-effort temp cleanup.
    }
    throw err;
  }
}

function appendStepSummaryBestEffort(summaryPath: string | undefined, line: string): void {
  if (summaryPath === undefined || summaryPath.length === 0) return;
  try {
    appendNoFollow(summaryPath, `- ${line}\n`);
  } catch {
    // Summary write is informational; never mask primary verdict.
  }
}

/**
 * Fetch `@soleur/dsh` from `registry.npmjs.org` and atomically write a validated Format 1 index.
 *
 * @param options - Output path, fetch DI, retry settings, and optional GitHub Actions summary path.
 * @returns Structured report with exact `DSH_MARKET_INDEX=` stdout marker and exit code.
 */
export async function runMarketIndexFromNpm(
  options: MarketIndexRunOptions,
): Promise<MarketIndexRunReport> {
  const ghActions = options.githubActions ?? false;
  const summaryPath = options.stepSummaryPath;

  const failReport = (reason: string): MarketIndexRunReport => {
    const cleanReason = sanitizeLogValue(reason);
    const stdoutLine = `DSH_MARKET_INDEX=error reason=${cleanReason}`;
    appendStepSummaryBestEffort(summaryPath, stdoutLine);
    if (ghActions) {
      return {
        exitCode: 1,
        status: "error",
        stdoutLine,
        annotation: `::error title=DSH market index::${stdoutLine}`,
        reason: cleanReason,
      };
    }
    return {
      exitCode: 1,
      status: "error",
      stdoutLine,
      reason: cleanReason,
    };
  };

  const res = await fetchNpmPackument(SOLEUR_DSH_PACKUMENT_URL, options);
  switch (res.kind) {
    case "not-found": {
      const stdoutLine = "DSH_MARKET_INDEX=skipped-unpublished";
      appendStepSummaryBestEffort(summaryPath, stdoutLine);
      return { exitCode: 0, status: "skipped-unpublished", stdoutLine };
    }
    case "error":
      return failReport(res.reason);
    case "ok": {
      if (!isPlainObject(res.body)) {
        return failReport("packument root is not a JSON object");
      }
      const versionsObj = res.body["versions"];
      const timeObj = res.body["time"];
      if (!isPlainObject(versionsObj)) {
        return failReport("packument missing versions object");
      }
      if (!isPlainObject(timeObj)) {
        return failReport("packument missing time object");
      }

      const eligible: DshMarketVersion[] = [];
      for (const [verKey, verMeta] of Object.entries(versionsObj)) {
        if (!STABLE_RELEASE_RE.test(verKey)) continue;
        if (!isPlainObject(verMeta)) continue;
        const deprecatedVal = verMeta["deprecated"];
        if (
          deprecatedVal === true ||
          (typeof deprecatedVal === "string" && deprecatedVal.trim().length > 0)
        ) {
          continue;
        }
        if (verMeta["private"] === true) continue;
        const dshMeta = verMeta["dsh"];
        if (!isPlainObject(dshMeta) || !isPlainObject(dshMeta["bundle"])) continue;

        if (!Object.hasOwn(timeObj, verKey)) {
          return failReport(`missing publish timestamp for stable version ${verKey}`);
        }
        const rawTs = timeObj[verKey];
        if (typeof rawTs !== "string") {
          return failReport(`non-string publish timestamp for stable version ${verKey}`);
        }
        const parsedMs = Date.parse(rawTs);
        if (!Number.isFinite(parsedMs)) {
          return failReport(`unparseable publish timestamp for stable version ${verKey}`);
        }
        const unixSeconds = Math.floor(parsedMs / 1000);
        if (unixSeconds < MIN_UNIX_SECONDS || unixSeconds >= MAX_UNIX_SECONDS_EXCLUSIVE) {
          return failReport(`out-of-range publishTimestamp (${unixSeconds}) for stable version ${verKey}`);
        }

        const enginesMeta = verMeta["engines"];
        const rawDshEngine = isPlainObject(enginesMeta) ? enginesMeta["dsh"] : undefined;
        const dshEngine =
          typeof rawDshEngine === "string" && rawDshEngine.trim().length > 0
            ? rawDshEngine.trim()
            : ">=1.0.0";

        eligible.push({
          version: verKey,
          publishTimestamp: unixSeconds,
          source: { type: "npm" },
          engines: { dsh: dshEngine },
        });
      }

      if (eligible.length === 0) {
        const stdoutLine = "DSH_MARKET_INDEX=skipped-no-eligible-versions";
        appendStepSummaryBestEffort(summaryPath, stdoutLine);
        return { exitCode: 0, status: "skipped-no-eligible-versions", stdoutLine };
      }

      const doc = buildMarketIndex(DEFAULT_PACKAGE_META, eligible);
      const validation = validateMarketIndex(doc);
      if (!validation.ok) {
        return failReport(`schema validation failed: ${validation.errors.join("; ")}`);
      }

      const serialized = `${JSON.stringify(validation.index, null, 2)}\n`;
      try {
        writeIndexAtomically(options.outPath, serialized);
      } catch (err) {
        return failReport(
          `failed writing market index: ${err instanceof Error ? err.message : String(err)}`,
        );
      }

      const versionCount = validation.index.plugins[0]?.versions.length ?? 0;
      const stdoutLine = `DSH_MARKET_INDEX=written versions=${versionCount}`;
      appendStepSummaryBestEffort(summaryPath, stdoutLine);
      return {
        exitCode: 0,
        status: "written",
        stdoutLine,
        versionCount,
      };
    }
    default: {
      const _exhaustive: never = res;
      return _exhaustive;
    }
  }
}

const USAGE = [
  "Usage: node plugins/soleur/scripts/dsh-market-index.ts --from-npm --out <path>",
  "",
  "  --from-npm      query registry.npmjs.org/@soleur%2fdsh for published stable versions",
  "  --out <path>    output path for validated DSH Format 1 JSON (e.g. _site/dsh/index.json)",
  "  --help, -h      print this help and exit 0",
].join("\n");

async function main(): Promise<void> {
  const argv = process.argv.slice(2);
  let fromNpm = false;
  let outPath: string | undefined;

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--help" || arg === "-h") {
      process.stdout.write(`${USAGE}\n`);
      process.exit(0);
    } else if (arg === "--from-npm") {
      fromNpm = true;
    } else if (arg === "--out") {
      const next = argv[i + 1];
      if (next === undefined || next.startsWith("-")) {
        process.stdout.write("DSH_MARKET_INDEX=error reason=missing value for --out\n");
        process.exit(2);
      }
      outPath = next;
      i += 1;
    } else {
      process.stdout.write(
        `DSH_MARKET_INDEX=error reason=${sanitizeLogValue(`unknown argument: ${String(arg)}`)}\n`,
      );
      process.exit(2);
    }
  }

  if (!fromNpm || outPath === undefined) {
    process.stdout.write("DSH_MARKET_INDEX=error reason=both --from-npm and --out are required\n");
    process.exit(2);
  }

  const ghActions = process.env["GITHUB_ACTIONS"] === "true";
  const stepSummaryPath = process.env["GITHUB_STEP_SUMMARY"];
  const report = await runMarketIndexFromNpm(
    stepSummaryPath !== undefined
      ? { outPath, githubActions: ghActions, stepSummaryPath }
      : { outPath, githubActions: ghActions },
  );
  process.stdout.write(`${report.stdoutLine}\n`);
  if (report.annotation !== undefined) {
    process.stdout.write(`${report.annotation}\n`);
  }
  process.exit(report.exitCode);
}

const entry = process.argv[1];
const isMain = typeof entry === "string" && resolve(entry) === resolve(import.meta.filename);

if (isMain) {
  void main().catch((err: unknown) => {
    const reason = sanitizeLogValue(err instanceof Error ? err.message : String(err));
    const line = `DSH_MARKET_INDEX=error reason=${reason}`;
    appendStepSummaryBestEffort(process.env["GITHUB_STEP_SUMMARY"], line);
    process.stdout.write(`${line}\n`);
    if (process.env["GITHUB_ACTIONS"] === "true") {
      process.stdout.write(`::error title=DSH market index::${line}\n`);
    }
    process.exit(1);
  });
}
