// The bwrap shim (infra/bwrap-shim/bwrap) is what closes inherited descriptors, denies nested user namespaces and masks /proc
// for every sandboxed command. The CLI finds it through the admin settings file baked into the image
// (infra/claude-managed-settings.json -> /etc/claude-code/managed-settings.json, `sandbox.bwrapPath`): from CLI 2.1.346 on, PATH is
// ignored, and Bash keeps working without the shim, so nothing else would show that isolation is off (ADR-075).
// This module checks that file and refuses to build a production session without it.
import { accessSync, constants, lstatSync, readFileSync } from "fs";
import { join } from "path";

import { ERR_AGENT_SESSIONS_PAUSED } from "./error-messages";
import { mirrorWithDebounce, reportSilentFallback, type SilentFallbackOptions } from "./observability";

export const CLAUDE_ADMIN_SETTINGS_DIR = "/etc/claude-code";
export const BWRAP_SHIM_PATH = "/usr/local/bin/bwrap";

/** Sentry op of the refusal, routed by the rule `shim-not-enforced` (infra/sentry/issue-alerts.tf). */
export const SHIM_NOT_ENFORCED_OP = "shim-not-enforced";

/** Which property of the admin settings file does not hold. A closed set: it is a Sentry tag. */
export type ShimSettingsFault = "content" | "owner" | "mode" | "extra_dir" | "unreadable";

interface SettingsStat {
  uid: number;
  gid: number;
  mode: number;
  isFile(): boolean;
  isDirectory(): boolean;
}

export interface ShimSettingsFs {
  lstat(path: string): SettingsStat;
  readFile(path: string): string;
  /** Can this process write `path`? */
  writable(path: string): boolean;
}

/** The real filesystem. Exported so its lstat/access semantics are tested on real files, not only on stubs. */
export const realFs: ShimSettingsFs = {
  lstat: (path) => lstatSync(path),
  readFile: (path) => readFileSync(path, "utf8"),
  writable: (path) => {
    try {
      accessSync(path, constants.W_OK);
      return true;
    } catch {
      return false;
    }
  },
};

function selectsOnlyTheShim(text: string): boolean {
  try {
    // Compared after parsing, so whitespace is free; any extra key is a setting nobody reviewed.
    return JSON.stringify(JSON.parse(text)) === JSON.stringify({ sandbox: { bwrapPath: BWRAP_SHIM_PATH } });
  } catch {
    return false;
  }
}

/** The first property of `<dir>/managed-settings.json` that does not hold, or null when the file is the one the image bakes:
 *  root-owned, writable by nobody but root (directory included), no `managed-settings.d` beside it, selecting the shim and
 *  nothing else. Measures, never throws. */
export function checkShimSettings(
  dir: string = CLAUDE_ADMIN_SETTINGS_DIR,
  fs: ShimSettingsFs = realFs,
): ShimSettingsFault | null {
  const file = join(dir, "managed-settings.json");
  let dirStat: SettingsStat;
  let fileStat: SettingsStat;
  let text: string;
  try {
    dirStat = fs.lstat(dir);
    fileStat = fs.lstat(file);
    text = fs.readFile(file);
  } catch {
    return "unreadable";
  }
  if ([dirStat, fileStat].some((s) => s.uid !== 0 || s.gid !== 0)) return "owner";
  if (!dirStat.isDirectory() || !fileStat.isFile()) return "mode"; // a symlink is judged by lstat, never followed
  if ((dirStat.mode & 0o022) !== 0 || (fileStat.mode & 0o222) !== 0) return "mode";
  if (fs.writable(dir) || fs.writable(file)) return "mode";
  try {
    fs.lstat(join(dir, "managed-settings.d"));
    return "extra_dir";
  } catch (err) {
    if ((err as NodeJS.ErrnoException)?.code !== "ENOENT") return "unreadable";
  }
  return selectsOnlyTheShim(text) ? null : "content";
}

/** Thrown instead of starting a session whose commands would run without the shim, or whose model traffic has no relay
 *  (`model-relay.ts`). The message is the founder-facing copy, and
 *  carries no sandbox vocabulary: `classifySandboxStartupError` would tag it as a different failure. Already reported when thrown,
 *  so no catch may send a second Sentry event. */
export class AgentSessionsPausedError extends Error {
  constructor(readonly fault: ShimSettingsFault | "model_relay") {
    super(ERR_AGENT_SESSIONS_PAUSED);
    this.name = "AgentSessionsPausedError";
  }
}

/** What the boot check and the gate can find: a fault of the settings file, or (boot only) no usable shim at the path it names. */
export type ShimNotEnforcedCheck = ShimSettingsFault | "shim_binary";

/** One tagged event per call at boot; at most one per fault and 5 minutes for refusals. The first argument is the literal `null`,
 *  NEVER an Error: an Error is captured first by the logger's own mirror (feature=pino-mirror), Sentry drops the tagged one as a
 *  duplicate, and the alert could never match (#8629 class). The check is in the message because Sentry groups these by message:
 *  a second, different fault must open its own issue. */
export function reportShimNotEnforced(check: ShimNotEnforcedCheck, phase: "boot" | "refusal"): void {
  const event: SilentFallbackOptions = {
    feature: "agent-sandbox",
    op: SHIM_NOT_ENFORCED_OP,
    tags: { check },
    extra: { phase, dir: CLAUDE_ADMIN_SETTINGS_DIR },
    message: `agent-sandbox: the bwrap shim is not enforced (${check})`,
  };
  if (phase === "boot") reportSilentFallback(null, event);
  else mirrorWithDebounce(null, event, SHIM_NOT_ENFORCED_OP, `${SHIM_NOT_ENFORCED_OP}:${check}`);
}

/** Builds the production gate. Only a PASS is remembered (the file is root-owned and read-only, so it cannot change under the
 *  process); a fault is measured again on the next call, so a transient read error cannot lock the process out. */
export function createShimGate(check: () => ShimSettingsFault | null = checkShimSettings): () => void {
  let passed = false;
  return () => {
    if (passed || process.env.NODE_ENV !== "production") return;
    const fault = check();
    if (fault === null) {
      passed = true;
      return;
    }
    reportShimNotEnforced(fault, "refusal");
    throw new AgentSessionsPausedError(fault);
  };
}

/** Throws `AgentSessionsPausedError` in production when the shim is not enforced. `buildAgentQueryOptions` calls it first, so no
 *  session can skip it; both dispatch paths and the background sync also call it before their own setup work. */
export const assertShimEnforced = createShimGate();
