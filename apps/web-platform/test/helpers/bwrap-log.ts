// Real-SDK suites run their Bash call through OUR bwrap shim, and must prove it. The CLI takes its sandbox binary from
// /etc/claude-code/managed-settings.json (from 2.1.346 on it ignores PATH), so CI installs an admin file that names
// test/helpers/bwrap-test-wrapper.sh. Locally: scripts/run-with-test-bwrap-wrapper.sh <command>.
//
// The wrapper writes one record per call. A log that is only non-empty proves nothing (the CLI also calls `bwrap --version`), so every
// suite asserts that a record holds ITS OWN scripted command: `log.expectRan(marker)`.
//
// No vitest import: test/sandbox-isolation.test.ts loads this file only in the tiers that start the SDK.

import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const APP_ROOT = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const ADMIN_FILE = "/etc/claude-code/managed-settings.json";
export const TEST_BWRAP = "/etc/soleur-test-bwrap/bwrap";
export const LOCAL_RUNNER = "apps/web-platform/scripts/run-with-test-bwrap-wrapper.sh";

/** Why the CLI would not run this checkout's shim here, or null when it would. */
export function wrapperProblem(adminFile = ADMIN_FILE, wrapper = TEST_BWRAP): string | null {
  let named: unknown;
  try {
    named = (JSON.parse(readFileSync(adminFile, "utf8")) as { sandbox?: { bwrapPath?: unknown } }).sandbox?.bwrapPath;
  } catch {
    return `no readable ${adminFile}`;
  }
  if (named !== TEST_BWRAP) return `${adminFile} does not name ${TEST_BWRAP}`;
  let text: string;
  try {
    text = readFileSync(wrapper, "utf8");
  } catch {
    return `${wrapper} is missing`;
  }
  const shim = join(APP_ROOT, "infra", "bwrap-shim", "bwrap");
  return text.includes(`\nSHIM='${shim}'\n`) ? null : `${wrapper} belongs to another checkout`;
}

/**
 * Can a real-SDK suite run here? False = skip it (the reason is printed). Where CI sets C4_BWRAP_REQUIRED it throws instead, so the
 * suite cannot go silently absent.
 */
export function realSandboxReady(suite: string, tools: readonly string[] = ["socat"]): boolean {
  if (process.platform !== "linux") return false;
  const problems: string[] = [];
  const probe = spawnSync("bwrap", ["--unshare-user", "--unshare-pid", "--ro-bind", "/", "/", "--", "true"], {
    stdio: "ignore",
    timeout: 15_000,
  });
  if (probe.status !== 0) {
    problems.push("bwrap cannot create a sandbox (Ubuntu: sysctl -w kernel.apparmor_restrict_unprivileged_userns=0)");
  }
  for (const tool of tools) {
    if (spawnSync("sh", ["-c", `command -v ${tool}`], { stdio: "ignore" }).status !== 0) problems.push(`${tool} is not on PATH`);
  }
  const wrapper = wrapperProblem();
  if (wrapper) problems.push(`${wrapper}; run it through ${LOCAL_RUNNER}`);
  if (problems.length === 0) return true;
  if (process.env.C4_BWRAP_REQUIRED) throw new Error(`C4_BWRAP_REQUIRED is set but ${suite} cannot run here: ${problems.join("; ")}`);
  console.warn(`::warning::${suite} SKIPPED: ${problems.join("; ")}`);
  return false;
}

export interface BwrapCall {
  /** Which binary the wrapper started: our shim, or (one control arm only) the system bwrap. */
  mode: "shim" | "unshimmed";
  /** Whether the caller's environment carried SOLEUR_BWRAP_SECCOMP_BPF. */
  filterSet: boolean;
  /** The argv the CLI passed; the value of each `--setenv` is dropped. */
  argv: string[];
}

export class BwrapLog {
  readonly dir: string;

  constructor() {
    // /dev/shm, because a sandboxed command gets its own /dev: a record in /tmp would show one tenant's command line to another, and
    // the two-tenant scan in sandbox-wrapped-command-runtime.test.ts would find it. mkdtemp makes it 0700.
    this.dir = mkdtempSync(join(existsSync("/dev/shm") ? "/dev/shm" : tmpdir(), "sbx-bwrap-log-"));
  }

  calls(): BwrapCall[] {
    return readdirSync(this.dir)
      .filter((f) => f.endsWith(".done"))
      .map((f) => {
        const [head, ...argv] = readFileSync(join(this.dir, f), "utf8").split("\0").slice(0, -1);
        const m = /^mode=(shim|unshimmed) filter=(set|unset)$/.exec(head ?? "");
        if (!m) throw new Error("bwrap log: a record has no valid first line");
        return { mode: m[1] as BwrapCall["mode"], filterSet: m[2] === "set", argv };
      });
  }

  /** Calls whose command part (after the `--` boundary) holds `marker`. */
  commandCalls(marker: string): BwrapCall[] {
    return this.calls().filter(({ argv }) => {
      const boundary = argv.indexOf("--");
      return boundary >= 0 && argv.slice(boundary + 1).some((t) => t.includes(marker));
    });
  }

  /** The suite's own command went through the expected binary, and through nothing else. Reports counts only, never an argv. */
  expectRan(marker: string, mode: BwrapCall["mode"] = "shim"): BwrapCall[] {
    const own = this.commandCalls(marker);
    const wrong = own.filter((c) => c.mode !== mode).length;
    if (own.length === 0 || wrong > 0) {
      throw new Error(
        `SHIM_NOT_PROVEN: of ${this.calls().length} recorded bwrap calls, ${own.length} hold this suite's command and ${wrong} of those did not run as "${mode}"`,
      );
    }
    return own;
  }

  /** Forget the calls so far, so the next arm is judged on its own. */
  clear(): void {
    for (const f of readdirSync(this.dir)) rmSync(join(this.dir, f), { force: true });
  }

  dispose(): void {
    rmSync(this.dir, { recursive: true, force: true });
  }
}
