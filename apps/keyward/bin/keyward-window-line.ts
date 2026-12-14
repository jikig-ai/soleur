#!/usr/bin/env bun
// keyward-window-line: prints the exact `keyward-admin window` line for a label, and never runs it
// (keyward slice B-2, plan rulings PR-D1, C1, D4).
//
//   bun apps/keyward/bin/keyward-window-line.ts --label <prd|rehearsal> (--pin-ipv4 <ipv4> | --no-pin) [--commit <sha>]
//
// It signs ONE request, `status`, with admin-full.key (the same signing path keyward-admin uses), reads the
// label's entry and decides the flags from keyward's own record:
//   no entry for the label            -> no KEK and no recovery: no --expect-kek
//   has_kek true                      -> --expect-kek
//   an unacknowledged recovery record -> --discard-unacked-recovery
//   an `error` entry                  -> refuse: stop, nothing printed on stdout
// The window verb is operator-typed only (binding brief): this helper sends no window request.
//
// --commit <sha> (D4, required for prd): before any key is read or any request is sent, the commit must be
// on origin/main, its pinned recipient_sha256 (apps/keyward/host/keyward-host.sha256) must equal sha256 of
// `pass show keyward/age-identity | age-keygen -y` with newlines removed, or nothing is printed. The
// identity moves only through an OS pipe between pass and age-keygen: it never enters this process, a file,
// an argument list or an environment (age-keygen 1.4.0 reads the identity on stdin; verified 2026-12-14
// with a temporary -pq identity).
//
// Exit codes: 0 the line was printed; 1 refused or failed (the reason is on stderr); 3 keyward refused
// the status request; 64 bad command line.

import { join } from "node:path";
import {
  ADMIN_KEY_FILES,
  AGE_RECIPIENT_RE,
  AdminError,
  AdminRefusal,
  UsageError,
  adminRequest,
  baseUrl,
  exitCodeFor,
  gitEnv,
  keywardHome,
  loadPrivateKey,
  run,
  sanitizeRemote,
  send,
  withRotationHint,
  type Runner,
} from "./keyward-admin.ts";
import { sha256Hex } from "../worker/src/crypto.js";
import { LABELS } from "../worker/src/config.js";
import { LABEL_RE } from "../worker/src/policy.js";

// The CLI's exit-code mapping (re-exported so the suite pins the table this entry point exits with).
export { exitCodeFor };

export const PIN_PATH = "apps/keyward/host/keyward-host.sha256";
export const IDENTITY_ENTRY = "keyward/age-identity";
export const WINDOW_MINUTES = 30; // CPO N4: always 30
const IPV4_RE = /^(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}$/;
const SHA40_RE = /^[0-9a-f]{40}$/;
const RECIPIENT_LINE_RE = /^recipient_sha256 ([0-9a-f]{64})$/;

export const USAGE = `usage: bun apps/keyward/bin/keyward-window-line.ts --label <${LABELS.join("|")}> (--pin-ipv4 <ipv4> | --no-pin) [--commit <40-hex sha>]
  Prints the keyward-admin window line for the label; never runs it. --commit is required for prd.`;

export type Opts = { label: string; pin: string | null; commit: string | null };

export function parseWindowLineArgs(argv: string[]): Opts {
  const f: Record<string, string | true> = {};
  const kinds: Record<string, "value" | "bool"> = { label: "value", "pin-ipv4": "value", "no-pin": "bool", commit: "value" };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (!a.startsWith("--")) throw new UsageError(`unexpected argument: ${a}`);
    const name = a.slice(2);
    const kind = Object.hasOwn(kinds, name) ? kinds[name] : undefined;
    if (!kind) throw new UsageError(`unknown flag ${a}`);
    if (Object.hasOwn(f, name)) throw new UsageError(`${a} given twice`);
    if (kind === "bool") {
      f[name] = true;
      continue;
    }
    const next = argv[i + 1];
    if (next === undefined || next.startsWith("--") || next === "") throw new UsageError(`${a} needs a value`);
    f[name] = next;
    i++;
  }
  const label = typeof f.label === "string" ? f.label : "";
  if (!LABEL_RE.test(label) || !LABELS.some((l) => l === label)) throw new UsageError(`--label must be one of ${LABELS.join(", ")}`);
  const noPin = f["no-pin"] === true;
  const pinRaw = typeof f["pin-ipv4"] === "string" ? f["pin-ipv4"] : undefined;
  if (noPin && pinRaw !== undefined) throw new UsageError("give --pin-ipv4 or --no-pin, not both");
  if (!noPin && pinRaw === undefined) throw new UsageError("give --pin-ipv4 <address> (from the replace job's log), or --no-pin (rehearsal only)");
  if (pinRaw !== undefined && !IPV4_RE.test(pinRaw)) throw new UsageError("--pin-ipv4 must be a dotted-quad IPv4 address");
  if (noPin && label !== "rehearsal") throw new UsageError(`--no-pin is accepted only for the rehearsal label; ${label} must pin the host's IPv4`);
  const commit = typeof f.commit === "string" ? f.commit : null;
  if (commit !== null && !SHA40_RE.test(commit)) throw new UsageError("--commit must be a full 40-character lowercase hex commit sha");
  if (label === "prd" && commit === null) throw new UsageError("--commit <sha> is required for prd (D4: the pinned recipient is checked against your identity first)");
  return { label, pin: pinRaw ?? null, commit };
}

const isRecord = (v: unknown): v is Record<string, unknown> => v !== null && typeof v === "object" && !Array.isArray(v);

type StatusRecord = Record<string, unknown> & { labels: unknown[] };
function assertStatusRecord(status: unknown): asserts status is StatusRecord {
  if (!isRecord(status) || !Array.isArray(status.labels)) throw new AdminError("status has no labels list: cannot decide the window flags; nothing printed");
}

/** The flags keyward's own status record calls for. Throws on an error entry or a shape it cannot read. */
export function decideFlags(status: unknown, label: string): { expectKek: boolean; discard: boolean } {
  assertStatusRecord(status);
  const entries = status.labels.filter(isRecord).filter((l) => l.label === label);
  if (entries.length > 1) throw new AdminError(`status lists ${label} more than once: stop; nothing printed`);
  const entry = entries[0];
  if (entry === undefined) return { expectKek: false, discard: false }; // never enrolled: no KEK, no recovery
  if (entry.error !== undefined)
    throw new AdminError(`status for ${label} is an error entry (${sanitizeRemote(entry.error)}): stop; do not open a window until status reads cleanly`);
  if (typeof entry.has_kek !== "boolean") throw new AdminError(`status for ${label} has no boolean has_kek: stop; nothing printed`);
  const rec = entry.recovery;
  let discard = false;
  if (rec !== null && rec !== undefined) {
    if (!isRecord(rec) || typeof rec.acked !== "boolean") throw new AdminError(`status for ${label} has an unreadable recovery record: stop; nothing printed`);
    discard = rec.acked === false;
  }
  return { expectKek: entry.has_kek, discard };
}

export function windowLine(o: Opts, flags: { expectKek: boolean; discard: boolean }): string {
  return [
    "bun apps/keyward/bin/keyward-admin.ts window",
    `--label ${o.label}`,
    `--minutes ${WINDOW_MINUTES}`,
    ...(flags.expectKek ? ["--expect-kek"] : []),
    ...(flags.discard ? ["--discard-unacked-recovery"] : []),
    o.pin === null ? "--no-pin" : `--pin-ipv4 ${o.pin}`,
  ].join(" ");
}

export type Deps = {
  // The one remote call: a signed `status` with no operation argument, so no other verb (window above all) is reachable.
  status: () => Promise<unknown>;
  run: Runner; // git and the identity pipe
  passCmd: string;
  ageKeygenCmd: string;
  out: (s: string) => void;
  err: (s: string) => void;
};

// git reads the checkout this runs in: inherited GIT_* variables are dropped (keyward-admin's gitEnv) and a
// repo-local fsmonitor hook is never consulted (the keyward-admin deploy checks do the same).
const git = (d: Pick<Deps, "run">, args: string[]) => d.run("git", ["-c", "core.fsmonitor=false", ...args], { capture: true, env: gitEnv() });

/** D4: the commit is on origin/main and its pinned recipient_sha256 is the operator's own identity's. */
export async function checkCommitRecipient(commit: string, d: Pick<Deps, "run" | "passCmd" | "ageKeygenCmd" | "err">): Promise<void> {
  const anc = git(d, ["merge-base", "--is-ancestor", commit, "origin/main"]);
  if (anc.status !== 0)
    throw new AdminError(
      `commit ${commit} is not on origin/main (git merge-base rc=${anc.status}): run \`git fetch --no-tags origin main\` and retry with the sha the replace job printed; nothing printed`,
    );
  const show = git(d, ["show", `${commit}:${PIN_PATH}`]);
  if (show.status !== 0) throw new AdminError(`could not read ${PIN_PATH} at ${commit}; nothing printed`);
  const pinned = show.stdout
    .split("\n")
    .map((l) => RECIPIENT_LINE_RE.exec(l))
    .filter((m): m is RegExpExecArray => m !== null)
    .map((m) => m[1]);
  if (pinned.length !== 1) throw new AdminError(`${PIN_PATH} at ${commit} has ${pinned.length} recipient_sha256 lines, not one; nothing printed`);
  if (/^0{64}$/.test(pinned[0])) throw new AdminError(`${PIN_PATH} at ${commit} still holds the all-zero placeholder; nothing printed`);
  // The identity moves pass -> age-keygen through an OS pipe inside bash; this process sees only the recipient.
  const y = d.run("bash", ["-c", 'set -o pipefail; "$1" show "$3" | "$2" -y', "bash", d.passCmd, d.ageKeygenCmd, IDENTITY_ENTRY], { capture: true });
  const recipient = y.stdout.replace(/\n/g, "");
  if (y.status !== 0 || !AGE_RECIPIENT_RE.test(recipient))
    throw new AdminError(`could not derive a post-quantum age recipient from pass ${IDENTITY_ENTRY} (rc=${y.status}); nothing printed`);
  const mine = await sha256Hex(recipient);
  if (mine !== pinned[0]) {
    d.err(`pinned recipient_sha256 at ${commit}: ${pinned[0]}\nyour identity's recipient_sha256:   ${mine}\n`);
    throw new AdminError(
      'the recipient pinned in this commit is not your identity\'s: do not open a window; nothing printed. This is a breach trigger (git-data-luks-cutover-5274.md "Breach-triage trigger"): run bun apps/keyward/bin/keyward-admin.ts lock --lock-key --reason "recipient mismatch", then open an incident',
    );
  }
}

/** Decide and print the window line. Sends exactly one request, `status`. */
export async function windowLineCore(o: Opts, d: Deps): Promise<string> {
  if (o.commit !== null) await checkCommitRecipient(o.commit, d);
  const status = await d.status();
  assertStatusRecord(status);
  const flags = decideFlags(status, o.label);
  const lock = status.global_lock;
  if (lock !== null && lock !== undefined) d.err("keyward-window-line: warning: keyward is globally locked; keyward-admin arm must run before the window line will be accepted\n");
  if (flags.discard) d.err(`keyward-window-line: ${o.label} holds an unacknowledged recovery record; the line carries --discard-unacked-recovery, which lets the next enroll replace it\n`);
  const line = windowLine(o, flags);
  d.out(`${line}\n`);
  return line;
}

export function realDeps(): Deps {
  return {
    status: async () => {
      const key = await loadPrivateKey(join(keywardHome(), ADMIN_KEY_FILES.full));
      return withRotationHint(send(await adminRequest("status", {}, key)));
    },
    run,
    passCmd: "pass",
    ageKeygenCmd: "age-keygen",
    out: (s) => process.stdout.write(s),
    err: (s) => process.stderr.write(s),
  };
}

export async function main(argv: string[], deps: Deps = realDeps()): Promise<number> {
  if (argv.includes("--help") || argv.includes("-h")) {
    deps.out(`${USAGE}\n`);
    return 0;
  }
  const o = parseWindowLineArgs(argv);
  baseUrl(); // refuse a KEYWARD_URL other than ORIGIN before any key or request
  await windowLineCore(o, deps);
  return 0;
}

export function formatError(e: unknown): string {
  if (e instanceof AdminRefusal) return e.hint ? `${e.json()}\nkeyward-window-line: ${e.hint}` : e.json();
  if (e instanceof UsageError) return `keyward-window-line: ${e.message}\n\n${USAGE}`;
  return `keyward-window-line: ${e instanceof AdminError ? e.message : e instanceof Error ? e.message : String(e)}`;
}

if (import.meta.main) {
  main(process.argv.slice(2)).then(
    (rc) => process.exit(rc),
    (e) => {
      console.error(formatError(e));
      process.exit(exitCodeFor(e));
    },
  );
}
