#!/usr/bin/env bun
// keyward-admin: the operator's signed control path for keyward (ADR-341).
// Run `keyward-admin --help` for commands, flags and exit codes.
//
// Keys live in $KEYWARD_HOME (default ~/.config/keyward), mode 0600 in a 0700
// directory; anything readable by group or others is refused. Secrets are
// never printed, except R by ack-recovery, which exists to show it once.
// Canonicalization comes from the Worker's own crypto.js, so the CLI and the
// DO cannot disagree on the signed bytes.

import { S3Client } from "bun";
import { spawnSync } from "node:child_process";
import {
  chmodSync,
  constants,
  createReadStream,
  existsSync,
  fstatSync,
  linkSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  openSync,
  closeSync,
  readdirSync,
  readFileSync,
  realpathSync,
  renameSync,
  rmSync,
  fsyncSync,
  writeFileSync,
  writeSync,
} from "node:fs";
import { constants as osConstants, homedir, tmpdir, userInfo } from "node:os";
import { basename, dirname, join, resolve } from "node:path";
import { b64, canonical, sha256Hex, unb64, verifySignature } from "../worker/src/crypto.js";
import { ADMIN_KEYS, CF_ACCOUNT_ID, LABELS, ORIGIN } from "../worker/src/config.js";
import { LABEL_SCOPED_ADMIN_OPS, REASON_UNSAFE_RE, validateResetLabel } from "../worker/src/policy.js";

const enc = new TextEncoder();
const HERE = import.meta.dir;
const REPO = resolve(HERE, "../../..");
const INFRA = resolve(HERE, "../infra");
const CF_API = "https://api.cloudflare.com/client/v4";
// The deploy watcher's manual trigger. admin-cli.test.js pins it to the
// `event:` in cron-keyward-deploy-watch.ts and to the README.
export const WATCH_TRIGGER_EVENT = "cron/keyward-deploy-watch.manual-trigger";
const WATCH_TRIGGER = `soleur:trigger-cron --event ${WATCH_TRIGGER_EVENT}`;

// Exit 1: any error that is not a keyward refusal (network, local checks).
export class AdminError extends Error {}
// Exit 1 too: nothing could be measured (network, a vendor error). Only preflight
// tells it apart from a refusal (exit 2 there); deploy keeps one error exit (D7).
export class Unmeasured extends AdminError {}
// Exit 64: bad command line.
export class UsageError extends AdminError {}
// Exit 3: keyward answered with a refusal; printed as one JSON line on stderr.
export class AdminRefusal extends AdminError {
  hint?: string; // a next step the CLI adds (withRotationHint); never part of json()
  constructor(
    readonly status: number,
    readonly reason: string,
  ) {
    super(`refused ${status} ${reason}`);
  }
  json() {
    return JSON.stringify({ error: "refused", status: this.status, reason: this.reason });
  }
}

export const keywardHome = () => process.env.KEYWARD_HOME ?? join(homedir(), ".config", "keyward");

// The messages name the scheme and host only: a URL can carry user:pass@, and
// preflight prints its reasons to stdout.
export function assertHttps(url: string): string {
  let u: URL;
  try {
    u = new URL(url);
  } catch {
    throw new AdminError("not a URL (the value is not shown)");
  }
  if (u.protocol !== "https:") throw new AdminError(`refusing non-https URL ${u.protocol}//${u.host}`);
  return u.origin;
}

// Every command talks to the committed ORIGIN only. canonical() signs over ORIGIN,
// not over the host a request is sent to, so a signed command sent anywhere else is
// still valid at ORIGIN and that host could replay (or withhold) it there. A
// KEYWARD_URL naming any other origin is therefore refused for every command. The
// only way to another base is adminRequest's explicit `base` option (tests).
export function assertOriginPinned(env: Record<string, string | undefined> = process.env): void {
  if (env.KEYWARD_URL === undefined) return;
  const got = assertHttps(env.KEYWARD_URL); // an origin: never echoes user:pass@
  if (got !== ORIGIN) throw new AdminError(`KEYWARD_URL ${got} differs from the committed ORIGIN ${ORIGIN}: keyward-admin talks only to ORIGIN; unset KEYWARD_URL`);
}

export const baseUrl = (env: Record<string, string | undefined> = process.env) => (assertOriginPinned(env), ORIGIN);

const myUid = () => (typeof process.getuid === "function" ? process.getuid() : -1);

// $KEYWARD_HOME must be a real directory (not a symlink) that this user owns and that
// no one else can enter (CTO H9): a key loaded from a home another user can write is
// a key someone else may have chosen. Checked before every admin key load.
export function assertKeywardHome(home: string, uid: number = myUid()): void {
  let st;
  try {
    st = lstatSync(home);
  } catch (e: any) {
    if (e?.code === "ENOENT") throw new AdminError(`missing: ${home} (set KEYWARD_HOME to the directory that holds the admin keys; run keygen only for a first-time setup)`);
    throw new AdminError(`cannot stat ${home}: ${e?.message ?? e}`);
  }
  if (st.isSymbolicLink()) throw new AdminError(`refusing ${home}: it is a symlink; KEYWARD_HOME must be a real directory`);
  if (!st.isDirectory()) throw new AdminError(`refusing ${home}: not a directory`);
  if (st.uid !== uid) throw new AdminError(`refusing ${home}: it is owned by uid ${st.uid}, not by you (uid ${uid})`);
  if ((st.mode & 0o077) !== 0) throw new AdminError(`refusing ${home}: mode ${(st.mode & 0o777).toString(8)} is readable by group or others (chmod 700 ${home})`);
}

// Refuse a secret file that group or others can read, that another user owns, that is
// a symlink, or that is not a regular file. One descriptor for the check and the read.
// missingNext: the repair a missing file names (null: none; only an admin key names one).
export function readSecretFile(path: string, uid: number = myUid(), missingNext: string | null = null): string {
  let fd: number;
  try {
    fd = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW);
  } catch (e: any) {
    if (e?.code === "ELOOP") throw new AdminError(`refusing ${path}: it is a symlink`);
    // Only ENOENT is "missing": EIO or EACCES on a file that exists is not (F31).
    if (e?.code === "ENOENT") throw new AdminError(`missing: ${path}${missingNext ? ` (${missingNext})` : ""}`);
    throw new AdminError(`cannot open ${path} (${e?.code ?? "no errno"})`);
  }
  try {
    const st = fstatSync(fd);
    if (!st.isFile()) throw new AdminError(`not a regular file: ${path}`);
    if (st.uid !== uid) throw new AdminError(`refusing ${path}: it is owned by uid ${st.uid}, not by you (uid ${uid})`);
    if ((st.mode & 0o077) !== 0) throw new AdminError(`refusing ${path}: mode ${(st.mode & 0o777).toString(8)} is readable by group or others (chmod 600)`);
    return readFileSync(fd, "utf8").trim();
  } finally {
    closeSync(fd);
  }
}

// A home or file check failure is an AdminError; decoding and importing the text is
// importPkcs8's job, so verifiesCommitted can tell "not a key" from "cannot read".
const readKeyText = (path: string, missingNext: string | null = null) => (assertKeywardHome(dirname(path)), readSecretFile(path, undefined, missingNext));
const importPkcs8 = (text: string, extractable: boolean) => crypto.subtle.importKey("pkcs8", unb64(text), { name: "Ed25519" }, extractable, ["sign"]);

// A missing admin-full.key names the repair its home's rotation state calls for
// (missingKeyRepair): the home is classified only when that key is not there. Any other
// missing key (admin-lock.key above all, CTO RV11) names its password-manager entry and
// never reads admin-full.key: lock --lock-key reads it only after a 401 (withRotationHint).
export async function loadPrivateKey(path: string, { extractable = false }: { extractable?: boolean } = {}): Promise<CryptoKey> {
  const repair = existsSync(path) ? null : basename(path) === ADMIN_KEY_FILES.full ? await missingKeyRepair(path) : missingRepair(path);
  return importPkcs8(readKeyText(path, repair), extractable);
}

// --- admin key files and their rotation states (B5, CTO F1, F3a) ------------------------
export type Role = "full" | "lock";
export const ADMIN_KEY_FILES: Record<Role, string> = { full: "admin-full.key", lock: "admin-lock.key" };
const fullKeyPath = () => join(keywardHome(), ADMIN_KEY_FILES.full);
const lockKeyPath = () => join(keywardHome(), ADMIN_KEY_FILES.lock);
// The resume step every rotation message names, as a whole command line like the
// "keyward-admin smoke" beside it; a test parses it.
export const PROMOTE_CMD = "keyward-admin rotate-admin-keys --promote";
const KEYCHECK_MSG = "keyward-admin/v1 local key check";

// Does the private key at path belong to the committed public key for role? Signs a fixed
// local message and verifies it with the Worker's own verifySignature: nothing is sent
// and nothing is printed. A file that is not a key at all (it does not decode or import)
// is simply "no"; a file that cannot be read (mode, owner, symlink, I/O) throws.
export async function verifiesCommitted(path: string, role: Role): Promise<boolean> {
  const text = readKeyText(path);
  let key: CryptoKey;
  try {
    key = await importPkcs8(text, false);
  } catch {
    return false;
  }
  const sig = b64(new Uint8Array(await crypto.subtle.sign({ name: "Ed25519" }, key, enc.encode(KEYCHECK_MSG))));
  const want = ADMIN_KEYS[role];
  return typeof want === "string" && verifySignature(want, sig, KEYCHECK_MSG);
}

type Stat = { dev: bigint; ino: bigint } | null;
// bigint so 64-bit inode numbers compare exactly. A symlink or a non-regular file is
// never a key file: it throws, and the caller reports the state as invalid.
function keyStat(p: string): Stat {
  let st;
  try {
    st = lstatSync(p, { bigint: true });
  } catch (e: any) {
    if (e?.code === "ENOENT") return null;
    throw new AdminError(`cannot stat ${p}: ${e?.message ?? e}`);
  }
  if (!st.isFile()) throw new AdminError(`${p} is not a regular file (a symlink or a directory): remove it`);
  return { dev: st.dev, ino: st.ino };
}
const sameFile = (a: Stat, b: Stat) => a !== null && b !== null && a.dev === b.dev && a.ino === b.ino;

// pending: .new present, no .old, current absent or another file (promote's start).
// resume:  .new present, .old the same file as current (a promote stopped after its link).
// done:    no .new, .old present, current another file (promoted, .old kept).
// idle:    current only.  absent: no file at all.  invalid: anything else.
// verifies: the candidate key (.new when present, else current) matches ADMIN_KEYS[role].
export type KeyState = "pending" | "resume" | "done" | "idle" | "absent" | "invalid";
type KeyFiles = { cur: string; neu: string; old: string; hasCur: boolean };
// An invalid state always carries its reason (the one repair it names); no other state has one.
export type KeyClass = KeyFiles & ({ state: Exclude<KeyState, "invalid">; verifies: boolean; reason?: undefined } | { state: "invalid"; verifies: false; reason: string });

// E1e, X5: rotate refuses while any admin-*.key.old exists (CTO F3b), so a lost key's
// repair names every .old in the home, the other key's included.
function lostKeyRepair(home: string): string {
  const olds = Object.values(ADMIN_KEY_FILES)
    .map((n) => join(home, `${n}.old`))
    .filter((p) => existsSync(p));
  if (!olds.length) return "if the key is lost, run rotate-admin-keys";
  const many = olds.length > 1;
  return `if the key is lost, store ${olds.join(" and ")} ${many ? "each " : ""}under its own password-manager entry, delete ${many ? "them" : "it"}, then run rotate-admin-keys`;
}

/**
 * Classify one admin key's files in home per the F3a state machine (CTO PR4). Its
 * consumers: rotate (rotateCore), promote (promoteCore), deploy's key mode
 * (rotationMode), the 401 rotation hint (withRotationHint) and the repair a missing
 * admin-full.key names (missingKeyRepair), all but promote's per-key re-check through
 * classifyHome.
 */
export async function classifyKey(home: string, role: Role): Promise<KeyClass> {
  assertKeywardHome(home);
  const cur = join(home, ADMIN_KEY_FILES[role]);
  const neu = `${cur}.new`;
  const old = `${cur}.old`;
  const files: KeyFiles = { cur, neu, old, hasCur: false };
  const invalid = (reason: string): KeyClass => ({ ...files, state: "invalid", verifies: false, reason });
  let c: Stat, n: Stat, o: Stat;
  try {
    c = keyStat(cur);
    n = keyStat(neu);
    o = keyStat(old);
  } catch (e: any) {
    return invalid(e.message);
  }
  files.hasCur = c !== null;
  const lostWithOld = `; ${lostKeyRepair(home)}`;
  let state: Exclude<KeyState, "invalid">;
  if (n) {
    if (sameFile(c, n))
      return invalid(`${cur} and ${neu} are the same file: restore ${neu} from the password-manager entry the rotated key was stored under (keyward/${ADMIN_KEY_FILES[role]}.new; keyward/${ADMIN_KEY_FILES[role]} once a rotation's step 6 renamed it)`);
    if (!o) state = "pending";
    else if (sameFile(c, o)) state = "resume";
    else return invalid(c ? `${old} is not the previous ${cur} (an unrelated .old): move it into the password manager under its own entry, delete it, and re-run` : `${old} exists but ${cur} does not: restore ${cur} from the password manager${lostWithOld}`);
  } else if (o) {
    if (!c) return invalid(`${old} exists but neither ${cur} nor ${neu} does: restore ${cur} from the password manager${lostWithOld}`);
    if (sameFile(c, o)) return invalid(`${cur} and ${old} are the same file but ${neu} is gone: restore ${neu} from the password-manager entry holding the key committed in config.js`);
    state = "done";
  } else state = c ? "idle" : "absent";
  const candidate = n ? neu : c ? cur : null;
  const verifies = candidate ? await verifiesCommitted(candidate, role) : false;
  return { ...files, state, verifies };
}

// fsync a file's data or a directory's entries, so a key file written by another program
// (age-keygen), or a link or rename in a directory, survives a crash (keygen, writePin,
// rotate and promote).
export function fsyncPath(path: string) {
  const fd = openSync(path, "r");
  try {
    fsyncSync(fd);
  } finally {
    closeSync(fd);
  }
}

// A new private key file: O_EXCL ("wx", never written through a planted file), 0600,
// its data fsynced before the caller links it into place (keygen, rotate-admin-keys).
export function writeKeyFile(path: string, text: string) {
  const fd = openSync(path, "wx", 0o600);
  try {
    writeSync(fd, text);
    fsyncSync(fd);
  } finally {
    closeSync(fd);
  }
}

export async function newKeyPair(): Promise<{ privB64: string; pubB64: string }> {
  const k = (await crypto.subtle.generateKey({ name: "Ed25519" }, true, ["sign", "verify"])) as CryptoKeyPair;
  return {
    privB64: b64(new Uint8Array(await crypto.subtle.exportKey("pkcs8", k.privateKey))),
    pubB64: b64(new Uint8Array(await crypto.subtle.exportKey("spki", k.publicKey))),
  };
}

// Build the exact signed request the DO verifies (D3). Which ops sign their
// label is the Worker's own list, so the two cannot drift.
export async function adminRequest(
  op: string,
  fields: Record<string, unknown>,
  key: CryptoKey,
  { base = baseUrl(), ttlS = 300, nonce = crypto.randomUUID().replace(/-/g, "") } = {},
): Promise<Request> {
  const body = JSON.stringify({ ...fields, nonce, not_after: Math.floor(Date.now() / 1000) + ttlS });
  const label = (LABEL_SCOPED_ADMIN_OPS as readonly string[]).includes(op) ? String(fields.label ?? "") : "";
  const path = `/v1/admin/${op}`;
  const msg = canonical({ method: "POST", path, label, counterOrNonce: nonce, bodySha256: await sha256Hex(body) });
  const sig = b64(new Uint8Array(await crypto.subtle.sign({ name: "Ed25519" }, key, enc.encode(msg))));
  return new Request(`${assertHttps(base)}${path}`, { method: "POST", headers: { "content-type": "application/json", sig }, body });
}

// The characters keyward-controlled text may not put on a terminal (CTO H8, RV13): every
// control (Cc: C0, DEL, C1), every format character (Cf: zero-width marks, bidi
// embeddings, overrides and isolates, U+061C, U+2060-U+2064, U+FEFF, the U+E0000 tags)
// and the line and paragraph separators U+2028/U+2029 (Zl, Zp): no escape sequence,
// OSC 52 clipboard write, forged line or reordered text. Lone surrogate halves (Cs) too:
// stripping a character between two halves must never join them into one astral character
// (a tag, U+E0000-U+E007F, is Cf). One class for both sinks below.
const REMOTE_UNSAFE_RE = new RegExp(REASON_UNSAFE_RE.source, "gu");
// A run of at most 200 code points outside that class (sanitizeRemote's search).
const REMOTE_SAFE_RUN_RE = new RegExp(`[^${REMOTE_UNSAFE_RE.source.slice(1, -1)}]{1,200}`, "gu");

// At most n code points of s, never splitting a surrogate pair; it walks only the
// first n code points, however long s is.
export function capCodePoints(s: string, n = 200): string {
  let o = "";
  let k = 0;
  for (const ch of s) {
    if (k++ === n) break;
    o += ch;
  }
  return o;
}

// A keyward value as text: a string as it is, anything else as its JSON (String() throws on
// a parsed {"toString":0}), or <invalid> when it has none (CTO H8).
function remoteText(v: unknown): string {
  if (typeof v === "string") return v;
  try {
    return String(JSON.stringify(v));
  } catch {
    return "<invalid>";
  }
}

// Text a keyward response controls reaches the terminal only through this: the unsafe
// class removed, then capped at 200 code points. A native regex search finds each run of
// kept characters and the loop stops after the 200th kept code point, so a huge string body
// is never stripped or copied whole (a body of unsafe characters only costs that one search);
// the text is the same as stripping everything first and then capping.
export function sanitizeRemote(text: unknown): string {
  const s = remoteText(text);
  REMOTE_SAFE_RUN_RE.lastIndex = 0;
  let o = "";
  let k = 0;
  while (k < 200) {
    const m = REMOTE_SAFE_RUN_RE.exec(s);
    if (m === null) break;
    for (const ch of m[0]) {
      if (k === 200) break;
      o += ch;
      k++;
    }
  }
  return o;
}

// Every UTF-16 unit of an unsafe character in JSON text as a \uXXXX escape (an astral tag
// becomes an escaped surrogate pair). JSON.stringify already escapes C0 inside strings, so
// a raw newline is indent's own layout and stays.
function escapeUnsafe(json: string): string {
  return json.replace(REMOTE_UNSAFE_RE, (m) => {
    if (m === "\n") return m;
    let o = "";
    for (let i = 0; i < m.length; i++) o += `\\u${m.charCodeAt(i).toString(16).padStart(4, "0")}`;
    return o;
  });
}

// A keyward success body printed as JSON (CTO RV5, RV13): escapeUnsafe of its JSON text, so
// the printed text is inert on a terminal and JSON.parse still gives the same value.
export function remoteJson(v: unknown, indent?: number): string {
  return escapeUnsafe(String(JSON.stringify(v, null, indent)));
}
// remoteJson(v) cut to 200 code points, for a keyward value quoted in an error message (smoke,
// cfVerify). Capped before the escape too, so the escape and the caps walk at most 200 code
// points (stringifying the value still costs its whole length); the text is the same as
// capping remoteJson(v), since the escape maps each code point on its own.
const cappedRemoteJson = (v: unknown) => capCodePoints(escapeUnsafe(capCodePoints(String(JSON.stringify(v)))));

// A keyward refusal ({"error":"refused"}) becomes AdminRefusal (exit 3);
// any other non-2xx answer is an AdminError (exit 1).
export async function readResponse(path: string, res: Response): Promise<any> {
  const text = await res.text();
  let j: any = null;
  try {
    j = JSON.parse(text);
  } catch {}
  if (res.ok) return j;
  if (j?.error === "refused") throw new AdminRefusal(res.status, sanitizeRemote(j.reason ?? "unknown"));
  throw new AdminError(`${path} -> ${res.status} ${sanitizeRemote(j?.error ?? text)}`);
}

export async function send(req: Request, fetchFn: typeof fetch = fetch): Promise<any> {
  let res: Response;
  try {
    res = await fetchFn(req, { signal: AbortSignal.timeout(20000) });
  } catch (e: any) {
    throw new AdminError(`${new URL(req.url).origin} unreachable: ${e?.message ?? e}`);
  }
  return readResponse(new URL(req.url).pathname, res);
}

// --- argument parsing ---------------------------------------------------------
// Per command: flag -> "value" (takes one argument) or "bool".
const COMMAND_FLAGS: Record<string, Record<string, "value" | "bool">> = {
  help: {},
  keygen: {},
  "rotate-admin-keys": { promote: "bool" },
  window: { label: "value", minutes: "value", "expect-kek": "bool", "pin-ipv4": "value", "no-pin": "bool", "discard-unacked-recovery": "bool" },
  lock: { "lock-key": "bool", reason: "value" },
  arm: {},
  status: {},
  "ack-recovery": { label: "value", "expect-r-sha256": "value", "expect-age-r-sha256": "value" },
  "reset-label": { label: "value", "expect-kek-version": "value", reason: "value" },
  deploy: { "minter-token-file": "value", "accept-state-etag": "value" },
  preflight: {},
  smoke: {},
};

export function parseArgs(argv: string[]) {
  let [cmd, ...rest] = argv;
  if (cmd === "--help" || cmd === "-h") cmd = "help";
  if (cmd === undefined || !Object.hasOwn(COMMAND_FLAGS, cmd)) throw new UsageError(`unknown command: ${cmd ?? "(none)"}`);
  const allowed = COMMAND_FLAGS[cmd];
  const flags: Record<string, string | true> = {};
  for (let i = 0; i < rest.length; i++) {
    const a = rest[i];
    if (!a.startsWith("--")) throw new UsageError(`unexpected argument: ${a}`);
    const name = a.slice(2);
    const kind = Object.hasOwn(allowed, name) ? allowed[name] : undefined;
    if (!kind) throw new UsageError(`${cmd}: unknown flag ${a}`);
    if (Object.hasOwn(flags, name)) throw new UsageError(`${cmd}: ${a} given twice`);
    if (kind === "bool") {
      flags[name] = true;
      continue;
    }
    const next = rest[i + 1];
    if (next === undefined || next.startsWith("--") || next === "") throw new UsageError(`${cmd}: ${a} needs a value`);
    flags[name] = next;
    i++;
  }
  if (flags["no-pin"] === true && flags["pin-ipv4"] !== undefined) throw new UsageError("window: give --pin-ipv4 or --no-pin, not both");
  // B6: both expected hashes are required and checked here, before stdin, any key or
  // the network. Lowercased, so the later comparisons are exact.
  if (cmd === "ack-recovery") for (const n of ACK_EXPECT_FLAGS) flags[n] = expectHex(flags[n], n, UsageError);
  if (cmd === "reset-label") resetLabelBody(flags);
  return { cmd, flags };
}

// --- ack-recovery expected values (B6, CTO F5) -------------------------------------------
const ACK_EXPECT_FLAGS = ["expect-r-sha256", "expect-age-r-sha256"] as const;
const HEX64_RE = /^[0-9a-fA-F]{64}$/;
const EXPECT_SOURCE = "take it from the host's keyward_enroll line, never from status";

// A 64-hex expected value, lowercased; anything else throws (UsageError from the
// command line, AdminError from a direct ackRecoveryCore call).
function expectHex(v: unknown, flag: string, E: new (m: string) => AdminError = AdminError): string {
  if (v === undefined) throw new E(`ack-recovery: --${flag} is required: ${EXPECT_SOURCE}`);
  if (typeof v !== "string" || !HEX64_RE.test(v)) throw new E(`ack-recovery: --${flag} must be 64 hex characters: ${EXPECT_SOURCE}`);
  return v.toLowerCase();
}

// Every expected-value refusal ends with this, in the order the README's "ack-recovery
// refused" runs. It never quotes a hash keyward supplied or one computed from keyward's
// data: a refused value must not be pasteable back as an expected value (the laundering path).
const ackRefusedNext = (label: string) =>
  `Next, in this order: (1) re-check that the value came from the newest keyward_enroll line for ${label}: the stdout of the newest replace run for this label, never keyward_escrow, never by matching status and never an older line (a replayed older record would match an older line); if it did not, re-run ack-recovery with that line's values. (2) If it did, keyward's record may be substituted: run keyward-admin lock --lock-key, then keyward-admin status, and treat it as a security incident (README, ack-recovery refused). (3) Once the incident is understood (arm only when the cause is understood), re-enroll: keyward-admin arm first if keyward is locked (a global lock) or the label is locked, then keyward-admin window --label ${label} --expect-kek --discard-unacked-recovery (with --pin-ipv4), then a host replace, then ack-recovery with that run's keyward_enroll line`;

// A custody audit killed by a signal, or exiting anything but 0, 1 or 78, measured nothing. Unknown
// permission-group or role names (#13783) are the expected first cause; the recovery cycle is in README, Custody.
const auditUnmeasured = (how: string, cause = "") =>
  `custody audit ${how}: it could not measure custody, so nothing was checked. ${cause}` +
  `If "custody-audit: unclassified" lines are above, paste them into a session that prepares the classification PR for apps/keyward/bin/keyward-custody-names.json: ` +
  "add each unclassified name to custody (no research needed), or to safe only with a cited Cloudflare source; " +
  "a renamed group the deploy or watch token needs keeps the class of the name it replaces (a custody group stays custody). " +
  "Merge it, then update this checkout to origin/main. " +
  "If a name listing was refused (error 9109), the deploy token lacks the read group that listing needs (Account API Tokens Read for tokens/permission_groups, Account Settings Read for iam/permission_groups); " +
  "re-minting the same shape gives the same refusal: the fix is a keyward-mint.js deploy-group change in its own PR (README, Custody names, Recovery cycle). " +
  "A response-shape failure (a member without roles, an incomplete result_info or page count) is a code fix in keyward-custody-audit.sh, not a classification PR. " +
  "Then revoke this attempt's tokens with keyward-revoke.js, mint a new deploy token and re-run (README, Custody; Deploy token lifecycle)";
// The custodians file is local and unreviewed: naming someone there silences the audit for them.
const AUDIT_FLAGGED =
  "custody audit exit 1: it flagged holders above; narrow or remove each one before deploying. " +
  "Name a member in custodians only if they are a real KEK custodian (README, Custody)";
// bash, jq and curl are checked (need), and gitPreflight has pinned the checkout (the audit script
// included) to origin/main before the audit runs, so a 127 is a command the audit calls.
const AUDIT_127_CAUSE =
  "Exit 127 means a command the audit calls (bash names it above) is missing from PATH: install it and re-run. ";

const flagStr = (f: Readonly<Record<string, string | true>>, k: string) => (typeof f[k] === "string" ? f[k] : undefined);

// Read one line from the controlling terminal (stdin may carry the age
// identity). Asynchronous on purpose: a blocking read would hold off the
// SIGINT handler that removes the plan file during deploy.
export async function ttyLine(prompt: string, path = "/dev/tty"): Promise<string> {
  process.stderr.write(prompt);
  let fd: number;
  try {
    fd = openSync(path, "r");
  } catch {
    throw new AdminError("no terminal: this step is attended and needs a typed answer");
  }
  const stream = createReadStream("", { fd, autoClose: true, highWaterMark: 256 });
  return new Promise((done, fail) => {
    let out = "";
    const finish = () => {
      stream.destroy();
      done(out.split("\n")[0].trim());
    };
    stream.on("data", (c) => {
      out += c.toString();
      if (out.includes("\n") || out.length > 4096) finish();
    });
    stream.on("end", finish);
    stream.on("error", (e) => fail(new AdminError(`terminal read failed: ${e.message}`)));
  });
}

export type TtyLine = (prompt: string) => Promise<string>;
async function attend(prompt: string, expected: string, tty: TtyLine = ttyLine) {
  if ((await tty(prompt)) !== expected) throw new AdminError("not confirmed; nothing sent");
}

// git ignores any inherited GIT_DIR / GIT_WORK_TREE / GIT_INDEX_FILE etc., so
// the checks read the checkout that gets deployed.
export function gitEnv(src: Record<string, string | undefined> = process.env): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(src)) if (v !== undefined && !k.startsWith("GIT_")) out[k] = v;
  return out;
}

type RunOpts = { env?: Record<string, string>; input?: string | Uint8Array; capture?: boolean; cwd?: string };
// signal: the signal that killed the command (status is then 1); absent or null when it exited.
export type Runner = (cmd: string, args: string[], opts?: RunOpts) => { status: number; stdout: string; signal?: string | null };

// The command could not be started (a missing tool, ENOENT): nothing was measured.
export class SpawnFailed extends Unmeasured {}

// Throws only when the command could not be started (r.error): a status is never invented.
export function run(cmd: string, args: string[], opts: RunOpts = {}) {
  const r = spawnSync(cmd, args, {
    cwd: opts.cwd,
    env: opts.env ?? (process.env as Record<string, string>),
    input: opts.input,
    stdio: [opts.input === undefined ? "inherit" : "pipe", opts.capture ? "pipe" : "inherit", "inherit"],
    maxBuffer: 256 * 1024 * 1024,
  });
  if (r.error) throw new SpawnFailed(`${cmd}: ${r.error.message}`);
  return { status: r.status ?? 1, stdout: r.stdout ? r.stdout.toString() : "", signal: r.signal ?? null };
}

function need(cmd: string) {
  if (spawnSync("sh", ["-c", 'command -v "$1"', "sh", cmd]).status !== 0) throw new AdminError(`${cmd} is not installed`);
}

// Run fn; cleanup runs on every exit path, SIGINT/SIGTERM/SIGHUP included
// (a signal is handled at the next await, never inside a synchronous step).
// fn gets defer(g, msg): while g runs, a signal is only recorded; once g has
// settled, cleanup runs and the process exits 128+n, with msg when g succeeded and
// with g's own error when it failed (so a held signal never claims a success that
// did not happen). deploy defers across terraform apply and the re-pin, so a Ctrl-C
// (which terraform also gets) cannot skip the re-pin of a state it may have written.
const SIGNALS = ["SIGINT", "SIGTERM", "SIGHUP"] as const;
export type SignalSource = {
  on(sig: string, h: (sig: NodeJS.Signals) => void): unknown;
  off(sig: string, h: (sig: NodeJS.Signals) => void): unknown;
};
export type Defer = <U>(g: () => Promise<U>, msg: string) => Promise<U>;
export async function withSignalCleanup<T>(
  cleanup: () => void,
  onSignalMsg: string,
  fn: (defer: Defer) => Promise<T>,
  { signals = process as SignalSource, exit = (code: number): void => process.exit(code) } = {},
): Promise<T> {
  let deferring = false;
  let held: NodeJS.Signals | null = null;
  const stop = (sig: NodeJS.Signals, msg: string) => {
    cleanup();
    console.error(`\nkeyward-admin: ${sig}; ${msg}`);
    exit(128 + (osConstants.signals[sig] ?? 1));
  };
  const onSignal = (sig: NodeJS.Signals) => {
    if (deferring) held ??= sig;
    else stop(sig, onSignalMsg);
  };
  const defer: Defer = async (g, msg) => {
    deferring = true;
    let outcome = msg;
    try {
      return await g();
    } catch (e: any) {
      outcome = e?.message ?? String(e);
      throw e;
    } finally {
      deferring = false;
      if (held) stop(held, outcome);
    }
  };
  for (const s of SIGNALS) signals.on(s, onSignal);
  try {
    return await fn(defer);
  } finally {
    cleanup();
    for (const s of SIGNALS) signals.off(s, onSignal);
  }
}

// --- commands -------------------------------------------------------------------
// The recovery identity is post-quantum (hybrid ML-KEM-768 + X25519): R's ciphertext
// can be captured today and decrypted later, so it must outlast a quantum computer.
// The recipient is "age1pq1" + 1952 bech32 characters. age 1.3+ takes -pq (1.4 makes it
// the default); an older age rejects the flag and keygen fails closed.
export const AGE_RECIPIENT_RE = /^age1pq1[02-9ac-hj-np-z]{1952}$/;
const KEYGEN_AGE_ARGS = ["-pq"];

// A keygen killed by SIGKILL (or a crash) leaves its .keygen-* temp dir, which
// holds private keys: every keygen removes them first. One modified in the last
// KEYGEN_TEMP_MIN_AGE_MS may belong to a keygen or rotate still running in this home, so
// it is left for a later sweep.
export const KEYGEN_TEMP_MIN_AGE_MS = 60000;
export function sweepKeygenTemps(home: string, now: number = Date.now()): string[] {
  if (!existsSync(home)) return [];
  const stale = readdirSync(home).filter((n) => {
    if (!n.startsWith(".keygen-")) return false;
    try {
      return now - lstatSync(join(home, n)).mtimeMs >= KEYGEN_TEMP_MIN_AGE_MS;
    } catch (e: any) {
      if (e?.code === "ENOENT") return false; // gone already
      throw e;
    }
  });
  for (const n of stale) rmSync(join(home, n), { recursive: true, force: true });
  return stale;
}

async function keygen() {
  need("age-keygen");
  process.umask(0o077);
  const home = keywardHome();
  const names = [ADMIN_KEY_FILES.full, ADMIN_KEY_FILES.lock, "age-identity.txt"];
  for (const n of names) if (existsSync(join(home, n))) throw new AdminError(`refusing to overwrite ${join(home, n)}`);
  mkdirSync(home, { recursive: true, mode: 0o700 });
  chmodSync(home, 0o700);
  for (const n of sweepKeygenTemps(home)) console.error(`keyward-admin: removed ${join(home, n)} left by an interrupted keygen`);
  // Everything is generated in a private temp dir in $KEYWARD_HOME and moved
  // in only once every step succeeded: a failure leaves no partial key set.
  const tmp = mkdtempSync(join(home, ".keygen-"));
  chmodSync(tmp, 0o700);
  await withSignalCleanup(() => rmSync(tmp, { recursive: true, force: true }), "temporary keys removed, nothing written", async () => {
    const full = await newKeyPair();
    const lock = await newKeyPair();
    writeKeyFile(join(tmp, ADMIN_KEY_FILES.full), `${full.privB64}\n`);
    writeKeyFile(join(tmp, ADMIN_KEY_FILES.lock), `${lock.privB64}\n`);
    const ageTmp = join(tmp, "age-identity.txt");
    if (run("age-keygen", [...KEYGEN_AGE_ARGS, "-o", ageTmp], { capture: true }).status !== 0 || !existsSync(ageTmp)) throw new AdminError("age-keygen failed (an age older than 1.3 rejects -pq: check `age --version`; otherwise see age-keygen's message above)");
    chmodSync(ageTmp, 0o600);
    fsyncPath(ageTmp);
    const y = run("age-keygen", ["-y", ageTmp], { capture: true });
    const recipient = y.stdout.trim();
    if (y.status !== 0 || !AGE_RECIPIENT_RE.test(recipient)) throw new AdminError("age-keygen -y failed: no post-quantum age recipient");
    // link() refuses an existing target, so a concurrent keygen cannot be overwritten.
    const done: string[] = [];
    try {
      for (const n of names) {
        linkSync(join(tmp, n), join(home, n));
        done.push(n);
      }
    } catch (e: any) {
      for (const n of done) rmSync(join(home, n), { force: true });
      throw new AdminError(`could not move the keys into ${home}: ${e?.message ?? e}`);
    }
    fsyncPath(home);
    console.log(`Wrote ${fullKeyPath()}, ${lockKeyPath()} and ${join(home, "age-identity.txt")} (mode 0600).

Commit these PUBLIC keys to apps/keyward/worker/src/config.js (a PR before deploy):
  full: "${full.pubB64}",
  lock: "${lock.pubB64}",

age recipient for the host's recovery R (slice B): ${recipient}

Now: copy all three files to the password manager, move age-identity.txt OFFLINE
(kept apart from the admin keys), then delete the local age-identity.txt.`);
  });
}

// --- rotate-admin-keys (B5, CTO F3b, G2) -------------------------------------------------
// The two Ed25519 admin keys only: this code never names, stats or opens age-identity.txt.
const ROLES: Role[] = ["full", "lock"];
const partnerOf = (r: Role): Role => (r === "full" ? "lock" : "full");
// A key with a .new to promote, or one already promoted: "done" keeps an .old; a lost
// key promoted by its single rename is "idle" and verifies against the committed key.
const toPromote = (c: KeyClass) => c.state === "pending" || c.state === "resume";
const promoted = (c: KeyClass) => c.state === "done" || (c.state === "idle" && c.verifies);
// An .old that a promote made (it linked the current key there).
const hasOld = (c: KeyClass) => c.state === "resume" || c.state === "done";
// CTO RV8: one key promoted and the other still to promote with a .new that matches the
// committed key (a promote, or a lost-key rotation, interrupted between the two keys).
// Only --promote finishes it; neither rotate nor deploy may treat it as half a pair.
type Keys = Record<Role, KeyClass>;
const halfPromoted = (k: Keys) => ROLES.some((r) => promoted(k[r]) && toPromote(k[partnerOf(r)]) && k[partnerOf(r)].verifies);
// A promote started and not confirmed, or a finished one whose .old files are kept. rotate
// refuses it and names --promote. deploy refuses it beside a .new, or when a key is missing
// or does not match; a home whose keys are all promoted and matching deploys in normal mode
// (leftover .old files do not block it).
const inFlight = (k: Keys) => ROLES.some((r) => hasOld(k[r])) || halfPromoted(k);
// Waiting for its promote (CTO RV11): both keys have a .new that matches the committed key,
// or one key is already promoted and the other's .new matches the committed key. Unlike
// inFlight it covers a rotation not deployed yet and ignores leftover .old files; an invalid
// key never counts (toPromote and promoted exclude it by construction).
const awaitingPromote = (k: Keys) => ROLES.every((r) => toPromote(k[r]) && k[r].verifies) || halfPromoted(k);
// Both admin keys of home, classified as one.
const classifyHome = async (home: string): Promise<Keys> => ({ full: await classifyKey(home, "full"), lock: await classifyKey(home, "lock") });
// The first invalid key's own reason: every reader refuses with it before anything else.
const invalidReason = (k: Keys): string | undefined => ROLES.map((r) => k[r]).find((c) => c.state === "invalid")?.reason;
// X2: a rollback (README, Rollback) with one `mv -n` skipped once the revert is merged: key
// r's .new (the moved-back .old) matches the reverted committed key, while its partner still
// holds its .old beside a current key that matches nothing committed. Only that move repairs
// it: --promote would refuse the partner's current key, and a password-manager restore
// would overwrite a live key. Rotate, deploy and promote name it first.
const skippedMove = (k: Keys) => ROLES.find((r) => toPromote(k[r]) && k[r].verifies && k[partnerOf(r)].state === "done" && !k[partnerOf(r)].verifies);
const skippedMoveRepair = (k: Keys, r: Role) => {
  const p = k[partnerOf(r)];
  return `a rollback with one move skipped: ${k[r].neu} matches the committed key, but ${p.cur} does not and ${p.old} is still there: run mv -n ${shq(p.old)} ${shq(p.neu)}, then deploy (README, Rollback)`;
};

// One text per predicate (E12), shared by every command that meets it. The rotation
// files a rotation in flight must keep:
const rotationFiles = (k: Keys) => ROLES.flatMap((r) => [...(toPromote(k[r]) ? [k[r].neu] : []), ...(hasOld(k[r]) ? [k[r].old] : [])]).join(", ");
// inFlight: rotate, deploy and a missing admin-full.key.
const inFlightRepair = (k: Keys) =>
  `a rotation is in progress (${rotationFiles(k)}): a promote stopped half-way, or finished and was not confirmed; run ${PROMOTE_CMD} (it resumes, or confirms and says when the .old files may go), and never delete these files`;
// Both .new pending and matching, nothing in flight (CTO RV8, RV10): rotate and a missing admin-full.key.
const waitingRepair = (k: Keys) =>
  `${k.full.neu} and ${k.lock.neu} match the committed ADMIN_KEYS (the rotation PR is merged): run deploy: it applies and promotes (a no-change re-run still promotes); never delete these files (if a rotation deploy already applied, ${PROMOTE_CMD} finishes it; it refuses \`not deployed yet\` otherwise)`;
// A missing key with no rotation state around it.
const missingRepair = (path: string) =>
  `restore it from the password manager (keyward/${basename(path)}); if the key is lost, run rotate-admin-keys; if it is elsewhere, set KEYWARD_HOME to the directory that holds it`;

// The repair for admin key r when it is missing or does not match the committed key (K5,
// E1), from its home's classification, never from which files exist: an invalid key's own
// reason first, then a rotation in flight (--promote), then a matching .new pair not yet
// deployed (deploy first), then a lone .new (the repair rotate, deploy and promote give),
// then the password-manager entry.
function keyRepair(k: Keys, r: Role): string {
  const bad = invalidReason(k);
  if (bad !== undefined) return bad;
  if (inFlight(k)) return inFlightRepair(k);
  if (awaitingPromote(k)) return waitingRepair(k);
  const news = ROLES.filter((x) => toPromote(k[x]));
  if (news.length === 1) return loneNewRepair(k, news[0]);
  return k[r].hasCur ? `update this checkout to origin/main, or restore it from the password manager (keyward/${ADMIN_KEY_FILES[r]})` : missingRepair(k[r].cur);
}
// The repair a missing admin-full.key names. A home problem is refused as itself (classifyKey
// throws it here and is named as the repair, but loadPrivateKey's own home check then
// refuses with that same error); a key file classifyKey refuses (a 0644 .new, say) is named
// as that refusal, never swallowed.
async function missingKeyRepair(path: string): Promise<string> {
  const home = dirname(path);
  let k: Keys;
  try {
    k = await classifyHome(home);
  } catch (e: any) {
    return e?.message ?? String(e);
  }
  return keyRepair(k, "full");
}
// A lone .new that is not half-promoted (CTO RV8). With a rotation in flight (the other key
// promoted with its .old, or this key resuming) or a rollback under way, the .new is part of
// that rotation: never "delete" it (E5). Otherwise a matching one is half of a merged
// rotation (its partner is in the password manager) and any other may be stale or unused.
const loneNewRepair = (k: Keys, r: Role) => {
  const c = k[r];
  const partner = k[partnerOf(r)].neu;
  const rollback = `rolling back? keep ${c.neu} and write ${partner} too (README, Rollback)`;
  if (inFlight(k)) {
    const restore = ROLES.filter((x) => !promoted(k[x]) && !(toPromote(k[x]) && k[x].verifies)).map((x) => `${k[x].neu} from the password-manager entry keyward/${ADMIN_KEY_FILES[x]}.new`);
    return `half a key pair while a rotation is in flight (${rotationFiles(k)}): ${rollback}; if this checkout predates the rotation PR, update it to origin/main and re-run; otherwise restore ${restore.join(" and ")} (check it back with cmp), then run ${PROMOTE_CMD}; never delete these files`;
  }
  return c.verifies
    ? `half a key pair: ${c.neu} matches the committed key but ${partner} is missing: restore ${partner} from the password-manager entry holding the key committed in config.js and re-run`
    : `half a key pair: ${c.neu} exists without ${partner} and does not match the committed key: ${rollback}; otherwise, if the rotation PR is merged, update this checkout to origin/main and re-run; if it is not, delete ${c.neu} and re-run rotate-admin-keys`;
};
// A path for a shell line the operator copies: single-quoted, so nothing in it expands.
const shq = (s: string) => `'${s.replace(/'/g, `'\\''`)}'`;

/** The SPKI (base64) of the private key at path: extractable pkcs8 import, JWK `x`, re-imported as a public key. */
export async function derivePublicKey(path: string): Promise<string> {
  const priv = await loadPrivateKey(path, { extractable: true });
  const { x } = (await crypto.subtle.exportKey("jwk", priv)) as JsonWebKey;
  const pub = await crypto.subtle.importKey("jwk", { kty: "OKP", crv: "Ed25519", x }, { name: "Ed25519" }, true, ["verify"]);
  return b64(new Uint8Array(await crypto.subtle.exportKey("spki", pub)));
}

export type RotateDeps = {
  home: string;
  ask: (prompt: string) => Promise<string>; // one typed line (production: ttyLine)
  out: (s: string) => void; // stdout: the config.js lines
  err: (s: string) => void;
};

/** Write admin-full.key.new and admin-lock.key.new; print their public keys only after the operator types "stored" (CTO G2). */
export async function rotateCore({ home, ask, out, err }: RotateDeps): Promise<{ full: string; lock: string }> {
  if (!existsSync(home)) {
    mkdirSync(home, { recursive: true, mode: 0o700 });
    chmodSync(home, 0o700);
  }
  assertKeywardHome(home);
  // CTO RV8: the same classification as promote and deploy, so the three never disagree.
  const k = await classifyHome(home);
  const bad = invalidReason(k);
  if (bad !== undefined) throw new AdminError(bad);
  const moved = skippedMove(k);
  if (moved) throw new AdminError(skippedMoveRepair(k, moved));
  // In flight first: the refusals below would otherwise walk the operator into deleting
  // a deployed key.
  if (inFlight(k)) throw new AdminError(inFlightRepair(k));
  const news = ROLES.filter((r) => toPromote(k[r]));
  if (news.length === 1) throw new AdminError(loneNewRepair(k, news[0]));
  if (news.length === 2 && ROLES.every((r) => k[r].verifies)) throw new AdminError(waitingRepair(k));
  if (news.length === 0) {
    for (const n of sweepKeygenTemps(home)) err(`keyward-admin: removed ${join(home, n)} left by an interrupted keygen\n`);
    // Generated in a private temp dir in the home and linked in only once both exist;
    // link() refuses an existing target, so a concurrent run cannot be overwritten.
    const tmp = mkdtempSync(join(home, ".keygen-"));
    chmodSync(tmp, 0o700);
    await withSignalCleanup(() => rmSync(tmp, { recursive: true, force: true }), "temporary keys removed, nothing written", async () => {
      for (const r of ROLES) writeKeyFile(join(tmp, ADMIN_KEY_FILES[r]), `${(await newKeyPair()).privB64}\n`);
      const linked: Role[] = [];
      try {
        for (const r of ROLES) {
          linkSync(join(tmp, ADMIN_KEY_FILES[r]), k[r].neu);
          linked.push(r);
        }
      } catch (e: any) {
        for (const r of linked) rmSync(k[r].neu, { force: true });
        throw new AdminError(`could not move the new keys into ${home}: ${e?.message ?? e}`);
      }
      fsyncPath(home);
    });
    err(`Wrote ${k.full.neu} and ${k.lock.neu} (mode 0600).\n`);
  } else {
    err(`${k.full.neu} and ${k.lock.neu} already exist: nothing generated.\n`);
  }
  err(
    `Store each .new file in the password manager under a NEW entry (keyward/admin-full.key.new, keyward/admin-lock.key.new); keep the entries of the current keys until promote and smoke are green. Check both back byte for byte first:
  pass show keyward/admin-full.key.new | cmp - ${shq(k.full.neu)}
  pass show keyward/admin-lock.key.new | cmp - ${shq(k.lock.neu)}
`,
  );
  if ((await ask('Type "stored" once both .new files are in the password manager: ')) !== "stored")
    throw new AdminError("not confirmed: no public key printed; the .new files stay. Store both in the password manager, then re-run rotate-admin-keys");
  const keys = { full: await derivePublicKey(k.full.neu), lock: await derivePublicKey(k.lock.neu) };
  out(`Commit these PUBLIC keys to apps/keyward/worker/src/config.js ADMIN_KEYS (a PR):
  full: "${keys.full}",
  lock: "${keys.lock}",

Then merge the PR and run deploy at once: it sees both .new keys match the committed keys,
runs in rotation mode and promotes them right after the apply (README, Rotating the admin keys).
If deploy says "applied, but ... run ${PROMOTE_CMD}", run exactly that, then smoke; do the same
after a rotation deploy that was interrupted or whose output you did not see.`);
  return keys;
}

// --- promote (B5, CTO F1, F3a, G1, H1, H2) ------------------------------------------------
export type PromoteFs = { link: (a: string, b: string) => void; rename: (a: string, b: string) => void; fsyncDir: (dir: string) => void };
export type PromoteDeps = {
  home: string;
  env: Env;
  execArgv: string[]; // production: process.execArgv (a debugger or preload refuses, as in deploy)
  signedStatus: (keyPath: string) => Promise<any>; // a status signed with the key at keyPath
  sleep: (ms: number) => Promise<unknown>;
  err: (s: string) => void;
  fs?: PromoteFs; // a seam: tests inject crashes between the steps
};
const realPromoteFs: PromoteFs = { link: linkSync, rename: renameSync, fsyncDir: fsyncPath };
// Inside deploy the old Worker version can still answer for a few seconds after the
// apply: a 401 signature refusal is retried this many times, this far apart (CTO H2).
export const PROMOTE_RETRIES = 6;
export const PROMOTE_RETRY_MS = 10000;
const isSig401 = (e: unknown): e is AdminRefusal & { status: 401; reason: "signature" } => e instanceof AdminRefusal && e.status === 401 && e.reason === "signature";

/** Retry fn while keyward answers 401 signature (inside deploy only), PROMOTE_RETRIES times PROMOTE_RETRY_MS apart. */
export async function retrySignature<T>(fn: () => Promise<T>, sleep: (ms: number) => Promise<unknown>, retry: boolean): Promise<T> {
  for (let i = 0; ; i++) {
    try {
      return await fn();
    } catch (e) {
      if (!retry || !isSig401(e) || i >= PROMOTE_RETRIES) throw e;
      await sleep(PROMOTE_RETRY_MS);
    }
  }
}

// E3, X7: an .old holds the key the promote replaced, and a lost-key promote makes none. The
// line names the .old files that exist and cites README step 6, whose check (and its
// rollback variant, where an .old holds the refused key) it does not repeat.
const promotedLine = (olds: Role[]) =>
  `promoted: ${ADMIN_KEY_FILES.full} and ${ADMIN_KEY_FILES.lock} now hold the new keys` +
  (olds.length
    ? `; the old keys are in ${olds.map((r) => `${ADMIN_KEY_FILES[r]}.old`).join(" and ")}: delete them only after the check in README step 6 (Rotating the admin keys)\n`
    : " (README, Rotating the admin keys)\n");

/**
 * Promote admin-*.key.new to admin-*.key: only when both .new keys verify against the
 * committed ADMIN_KEYS and the deployed Worker accepts a status signed with the new full
 * key. Never runs the PQ check (CTO H1). Returns "idle" when there is nothing to promote.
 */
export async function promoteCore(d: PromoteDeps, { retry = false }: { retry?: boolean } = {}): Promise<"idle" | "promoted"> {
  refuseInterceptionEnv(d.env, d.execArgv);
  assertOriginPinned(d.env);
  const fs = d.fs ?? realPromoteFs;
  const k = await classifyHome(d.home);
  const bad = invalidReason(k);
  if (bad !== undefined) throw new AdminError(`cannot promote: ${bad}`);
  const moved = skippedMove(k);
  if (moved) throw new AdminError(`cannot promote: ${skippedMoveRepair(k, moved)}`);
  if (!ROLES.some((r) => toPromote(k[r]) || hasOld(k[r]))) {
    d.err("nothing to promote: no admin-*.key.new and no admin-*.key.old\n");
    return "idle";
  }
  // A lone .new that is not half-promoted: the same repair rotate and deploy give (CTO RV8).
  const news = ROLES.filter((r) => toPromote(k[r]));
  if (news.length === 1 && !halfPromoted(k)) throw new AdminError(`cannot promote: ${loneNewRepair(k, news[0])}`);
  const missing = ROLES.find((r) => !toPromote(k[r]) && !promoted(k[r]));
  if (missing)
    throw new AdminError(
      `half a rotation: ${k[missing].neu} does not exist and ${k[missing].cur} is not the committed key; restore ${k[missing].neu} from the password-manager entry holding the key committed in config.js; ${lostKeyRepair(d.home)}`,
    );
  // F1, once for both keys, before anything is sent or renamed.
  const stale = ROLES.filter((r) => !k[r].verifies).map((r) => (toPromote(k[r]) ? k[r].neu : k[r].cur));
  if (stale.length)
    throw new AdminError(
      `${stale.join(" and ")} do not match ADMIN_KEYS in this checkout's config.js: if the rotation PR is not merged, merge it first and update this checkout to origin/main; if it is, these are not the keys in that PR: restore them from the password manager. Nothing sent`,
    );
  // B5: the deployed Worker must accept the new full key before anything is renamed.
  const statusKey = toPromote(k.full) ? k.full.neu : k.full.cur;
  const name = statusKey.split("/").pop();
  try {
    await retrySignature(() => d.signedStatus(statusKey), d.sleep, retry);
  } catch (e: any) {
    if (isSig401(e) && retry)
      throw new AdminError(
        `the Worker still refuses ${name} after ${(PROMOTE_RETRIES * PROMOTE_RETRY_MS) / 1000} s (${PROMOTE_RETRIES + 1} tries ${PROMOTE_RETRY_MS / 1000} s apart); re-run ${PROMOTE_CMD} in a minute; nothing renamed`,
      );
    if (isSig401(e)) throw new AdminError(`the Worker refuses ${name}: not deployed yet (deploy first), or deployed under a minute ago (re-run in a minute); nothing renamed`);
    if (e instanceof AdminRefusal) throw new AdminError(`the Worker refused the status signed with ${name} (${e.json()}); nothing renamed`);
    throw new AdminError(`the status signed with ${name} failed (${sanitizeRemote(e?.message ?? e)}); nothing renamed`);
  }
  // A failed link or rename (EEXIST, EACCES, EIO, ...) leaves a state the next run resumes from.
  const fsStep = (what: string, f: () => void) => {
    try {
      f();
    } catch (e: any) {
      throw new AdminError(`could not ${what} (${e?.code ?? "no errno"}: ${e?.message ?? e}); re-run ${PROMOTE_CMD} (it resumes)`);
    }
  };
  // F3a, full key first. link() keeps the old key as .old (and makes a crash between the
  // two steps resumable); rename() then replaces the current name in one step.
  for (const r of ROLES) {
    const c = await classifyKey(d.home, r); // the lock key moves only after the full key re-checks
    if (promoted(c)) continue;
    if (!c.verifies || !toPromote(c)) throw new AdminError(`cannot promote ${c.cur}: its state changed during the promote (${c.reason ?? c.state}); re-run ${PROMOTE_CMD}`);
    if (c.state === "pending" && c.hasCur) fsStep(`link ${c.cur} to ${c.old}`, () => fs.link(c.cur, c.old));
    fsStep(`rename ${c.neu} to ${c.cur}`, () => fs.rename(c.neu, c.cur));
    fsStep(`fsync ${d.home}`, () => fs.fsyncDir(d.home));
  }
  const olds: Role[] = [];
  for (const r of ROLES) {
    const c = await classifyKey(d.home, r);
    if (!promoted(c)) throw new AdminError(`promote did not finish for ${c.cur} (${c.reason ?? c.state}); re-run ${PROMOTE_CMD}`);
    if (hasOld(c)) olds.push(r);
  }
  d.err(promotedLine(olds));
  // A rotate-admin-keys killed mid-generation leaves a .keygen-* dir holding private keys.
  // The keys are promoted already: a sweep that fails is a warning, never a failed promote
  // (inside deploy that would say "promote failed" and send the operator round again).
  try {
    for (const n of sweepKeygenTemps(d.home)) d.err(`keyward-admin: removed ${join(d.home, n)} left by an interrupted rotate-admin-keys or keygen\n`);
  } catch (e: any) {
    d.err(`keyward-admin: warning: could not remove the .keygen-* temp dirs in ${d.home} (${e?.code ?? "no errno"}): remove them by hand; the keys are promoted\n`);
  }
  return "promoted";
}

export function windowBody(f: Record<string, string | true>, nowS = Math.floor(Date.now() / 1000)) {
  const label = flagStr(f, "label");
  const minutes = Number(flagStr(f, "minutes") ?? "15");
  if (!label) throw new UsageError("window: --label is required");
  if (!Number.isInteger(minutes) || minutes < 1 || minutes > 30) throw new UsageError("window: --minutes must be 1..30");
  const pin = f["no-pin"] === true ? null : flagStr(f, "pin-ipv4");
  if (pin === undefined) throw new UsageError("window: give --pin-ipv4 <address>, or --no-pin (only the rehearsal label accepts it)");
  return {
    label,
    expect_kek: f["expect-kek"] === true,
    pinned_ipv4: pin,
    discard_unacked_recovery: f["discard-unacked-recovery"] === true,
    window_not_after: nowS + minutes * 60,
  };
}

// A keyward value quoted in a message prints only if it passes its type check (CTO H8).
const IPV4_RE = /^(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}$/;
const WINDOW_FIELD_OK: Record<string, (v: unknown) => boolean> = {
  expect_kek: (v) => typeof v === "boolean",
  pinned_ipv4: (v) => v === null || (typeof v === "string" && IPV4_RE.test(v)),
  discard_unacked_recovery: (v) => typeof v === "boolean",
  not_after: (v) => Number.isSafeInteger(v),
};
const shownValue = (field: string, v: unknown) => (WINDOW_FIELD_OK[field](v) ? JSON.stringify(v).replace(/^"(.*)"$/, "$1") : "<invalid>");

export type WindowDeps = {
  body: ReturnType<typeof windowBody>;
  attend: (prompt: string, expected: string) => Promise<unknown>;
  send: (body: ReturnType<typeof windowBody>) => Promise<any>;
  status: () => Promise<any>;
  out: (s: string) => void; // stdout: the POST response, only once the read-back matched
  err: (s: string) => void;
};

/** Open a window, then read keyward's own record of it back (D1, CTO F6): success only when every setting matches. */
export async function windowCore({ body, attend, send, status, out, err }: WindowDeps): Promise<any> {
  err(
    `Opening an enrollment window: ${JSON.stringify(body)}\n` +
      (body.discard_unacked_recovery ? "WARNING: --discard-unacked-recovery lets the next enroll replace an R that was never acknowledged.\n" : ""),
  );
  await attend(`Type the label "${body.label}" to open this window: `, body.label);
  const res = await send(body); // a refusal stays AdminRefusal (exit 3)
  const unread = (why: string) =>
    new AdminError(
      `the window for ${body.label} opened but could not be read back (${why}): run status and compare expect_kek, pinned_ipv4, discard_unacked_recovery and not_after by eye, or re-run window; do not dispatch the replace until one of them matches`,
    );
  let st: any;
  try {
    st = await status();
  } catch (e: any) {
    throw unread(e instanceof AdminRefusal ? `status refused: ${e.json()}` : sanitizeRemote(e?.message ?? e));
  }
  const entry = Array.isArray(st?.labels) ? st.labels.find((l: any) => l?.label === body.label) : undefined;
  if (!entry) throw unread(`status has no entry for ${body.label}`);
  const win = entry.window;
  if (win === null || typeof win !== "object" || win.open !== true)
    throw new AdminError(
      `the window for ${body.label} closed before it could be read back: a waiting host may have enrolled in it. Run status and check the label's enrollment before opening another window (README, Reboot or deadline during enrollment)`,
    );
  // The request names the expiry window_not_after; keyward's record names it not_after.
  const want: [string, unknown][] = [
    ["expect_kek", body.expect_kek],
    ["pinned_ipv4", body.pinned_ipv4],
    ["discard_unacked_recovery", body.discard_unacked_recovery],
    ["not_after", body.window_not_after],
  ];
  for (const [field, requested] of want) {
    if (win[field] !== requested)
      throw new AdminError(
        `the window for ${body.label} is open with ${field} = ${shownValue(field, win[field])}, not ${requested === null ? "null" : String(requested)}: do not dispatch the git-data replace. Re-run window with the intended flags (a new window replaces this one); if it differs again, run lock --lock-key and treat it like deploy_mismatch (README, Triage)`,
      );
  }
  out(remoteJson(res));
  return res;
}

/** Runtime type guard for non-null, non-array plain object records. */
export function isRecord(v: unknown): v is Record<string, unknown> {
  return v !== null && typeof v === "object" && !Array.isArray(v);
}

/** Request body signed and posted to `/v1/admin/reset-label`. */
export type ResetLabelBody = { label: string; expect_kek_version: number | null; reason?: string };

/** Verified response returned by `/v1/admin/reset-label`. */
export type ResetLabelResponse = Record<string, unknown> & { reset: true };

function isResetLabelResponse(v: unknown): v is ResetLabelResponse {
  return isRecord(v) && v.reset === true;
}

/** Injectable seams for {@link resetLabelCore} so it is testable without a terminal or network. */
export type ResetLabelDeps = {
  body: ResetLabelBody;
  env?: Env;
  execArgv?: string[];
  signals?: SignalSource;
  exit?: (code: number) => void;
  attend: (prompt: string, expected: string) => Promise<unknown>;
  send: (body: ResetLabelBody) => Promise<unknown>;
  status: () => Promise<unknown>;
  out: (s: string) => void;
  err: (s: string) => void;
};

const POS_INT_RE = /^[1-9][0-9]*$/;
const HEX16_RE = /^[0-9a-f]{16}$/;

/** Parse and validate `reset-label` CLI flags into the signed Worker request body (exit 64 on error). */
export function resetLabelBody(f: Readonly<Record<string, string | true>>): ResetLabelBody {
  const label = flagStr(f, "label");
  if (!label || !LABELS.includes(label)) {
    throw new UsageError(`reset-label: --label is required and must be one of ${LABELS.join(", ")}`);
  }
  const rawVer = flagStr(f, "expect-kek-version");
  if (rawVer === undefined) {
    throw new UsageError("reset-label: --expect-kek-version is required (positive integer from status, or 'none' for an orphan/corrupt KEK)");
  }
  let expect_kek_version: number | null;
  if (rawVer === "none") {
    expect_kek_version = null;
  } else if (POS_INT_RE.test(rawVer)) {
    const n = Number(rawVer);
    if (!Number.isSafeInteger(n) || n >= Number.MAX_SAFE_INTEGER) {
      throw new UsageError("reset-label: --expect-kek-version exceeds safe integer range");
    }
    expect_kek_version = n;
  } else {
    throw new UsageError("reset-label: --expect-kek-version must be a positive integer (1, 2, ...) or 'none'");
  }
  const reason = Object.hasOwn(f, "reason") && f.reason !== undefined ? f.reason : undefined;
  if (validateResetLabel({ expect_kek_version, reason }) !== null) {
    throw new UsageError("reset-label: --reason must be 1..200 non-blank characters with no control, format, or line-separator characters");
  }
  return { label, expect_kek_version, ...(typeof reason === "string" ? { reason } : {}) };
}

const RESET_EXPECT: readonly [string, unknown, (v: unknown) => string][] = [
  ["has_kek", false, (v) => (typeof v === "boolean" ? String(v) : "<invalid>")],
  ["kek_version", null, (v) => (typeof v === "number" && Number.isSafeInteger(v) && v >= 1 ? String(v) : "<invalid>")],
  ["host_key_fp", null, (v) => (typeof v === "string" && HEX16_RE.test(v) ? v : "<invalid>")],
  ["window", null, (v) => (isRecord(v) && typeof v.open === "boolean" ? (v.open ? "<open>" : "<closed>") : "<invalid>")],
  ["last_counter", null, (v) => (typeof v === "number" && Number.isSafeInteger(v) && v >= 0 ? String(v) : "<invalid>")],
  ["pinned_ipv4", null, (v) => (typeof v === "string" && IPV4_RE.test(v) ? v : "<invalid>")],
];

/**
 * Reset a label's KEK, host authorization, and open enrollment window, then verify the
 * post-reset state via signed `status` read-back (ADR-341 amendment 2026-12-15, CTO T4).
 */
export async function resetLabelCore({ body, env, execArgv, signals, exit, attend: attendFn, send: sendFn, status: statusFn, out, err }: ResetLabelDeps): Promise<ResetLabelResponse> {
  refuseInterceptionEnv(env, execArgv);
  err(
    `Resetting label KEK: ${remoteJson(body)}\n` +
      `WARNING: this deletes the KEK, revokes the enrolled host key and IP pin, and closes any open enrollment window for ${body.label}.\n` +
      `Any enrolled host will fail boot key release until re-enrolled. Recovery R and release_log are preserved.\n` +
      (body.reason !== undefined ? "NOTE: --reason is sent verbatim to Sentry (90-day retention); never include customer PII or secrets.\n" : ""),
  );
  const sigOpts = { signals, exit };
  // Phase A: "nothing sent" holds only while awaiting confirmation and until POST starts;
  // a signal during POST is held until POST settles and reports the post-sent warning.
  const res = await withSignalCleanup(
    () => {},
    "nothing sent",
    async (defer) => {
      await attendFn(`Type "reset ${body.label}" to delete the KEK for ${body.label}: `, `reset ${body.label}`);
      return defer(
        () => sendFn(body),
        `reset-label for ${body.label} was sent and keyward may have deleted the KEK: do not run reset-label again; run keyward-admin status to verify has_kek: false`,
      );
    },
    sigOpts,
  );
  if (!isResetLabelResponse(res)) {
    throw new AdminError(
      `reset-label for ${body.label} returned an unexpected 200 body (${cappedRemoteJson(res)}): do not run reset-label again; run keyward-admin status to check the label state`,
    );
  }
  // Phase B: POST already returned 200 (KEK deleted). A Ctrl-C here must never claim "nothing sent".
  await withSignalCleanup(
    () => {},
    "reset-label already returned 200 (KEK deleted; do not run reset-label again); status read-back interrupted — run keyward-admin status to verify has_kek: false",
    async () => {
      const unread = (why: string) =>
        new AdminError(
          `reset-label for ${body.label} returned 200 (KEK deleted; do not run reset-label again), but status read-back failed (${why}): run keyward-admin status once _control is reachable to verify has_kek: false`,
        );
      let st: unknown;
      try {
        st = await statusFn();
      } catch (e: unknown) {
        throw unread(e instanceof AdminRefusal ? `status refused: ${e.json()}` : sanitizeRemote(e instanceof Error ? e.message : e));
      }
      if (!isRecord(st) || !Array.isArray(st.labels)) throw unread("status response has no labels array");
      const matches = st.labels.filter((l): l is Record<string, unknown> => isRecord(l) && l.label === body.label);
      const [entry] = matches;
      if (entry === undefined) throw unread(`status has no entry for ${body.label}`);
      if (matches.length > 1) throw unread(`status has ${matches.length} entries for ${body.label}`);
      if (entry.error !== undefined) throw unread(`status returned error entry: ${sanitizeRemote(entry.error)}`);
      for (const [field, expected, fmt] of RESET_EXPECT) {
        if (entry[field] !== expected) {
          throw new AdminError(
            `reset-label for ${body.label} returned 200, but status reports ${field} = ${fmt(entry[field])} (expected ${String(expected)}): do not run reset-label again; run keyward-admin status and keyward-admin lock --lock-key if unexpected`,
          );
        }
      }
      if (isRecord(entry.recovery) && entry.recovery.acked === false) {
        err(
          `NOTE: ${body.label} still has an unacknowledged recovery R (/health degrades after 24 h); run ack-recovery or let keyward-window-line.ts add --discard-unacked-recovery on the next window.\n`,
        );
      }
    },
    sigOpts,
  );
  out(remoteJson(res));
  return res;
}

// A 401 signature while a rotation waits for its promote: the Worker most likely runs
// the rotated keys already, and the current files are the old ones (CTO L2, RV11). The
// home is read by classifyKey, as rotate, promote and deploy read it (each key's .new, or
// its current file when there is no .new, signed and verified locally), and only after a
// 401 signature: the hint is added only when awaitingPromote holds. It names an operator
// step (lock --lock-key is agent-safe, --promote is not). It stays the same AdminRefusal
// (exit 3, the same JSON line); formatFatal prints e.hint on the line after the JSON.
// Anything thrown while classifying rethrows the original refusal unchanged. classify is a
// seam: a test checks it runs after a 401 signature only.
export async function withRotationHint<T>(p: Promise<T>, home: string = keywardHome(), classify: (home: string) => Promise<Keys> = classifyHome): Promise<T> {
  try {
    return await p;
  } catch (e) {
    if (!isSig401(e)) throw e;
    let pending = false;
    try {
      pending = awaitingPromote(await classify(home));
    } catch {
      throw e;
    }
    if (pending) e.hint = `a rotation is pending; operator: run ${PROMOTE_CMD}`;
    throw e;
  }
}

async function windowCmd(f: Record<string, string | true>, tty: TtyLine) {
  const body = windowBody(f);
  const key = await loadPrivateKey(fullKeyPath());
  await withRotationHint(
    windowCore({
      body,
      attend: (q, want) => attend(q, want, tty),
      send: async (b) => send(await adminRequest("window", b, key)),
      status: async () => send(await adminRequest("status", {}, key)),
      out: (s) => console.log(s),
      err: (s) => process.stderr.write(s),
    }),
  );
}

async function resetLabelCmd(f: Record<string, string | true>, tty: TtyLine) {
  const body = resetLabelBody(f);
  // Refuse proxy/debugger/preload interception BEFORE reading admin-full.key into memory.
  refuseInterceptionEnv(process.env, process.execArgv);
  const key = await loadPrivateKey(fullKeyPath());
  await resetLabelCore({
    body,
    env: process.env,
    execArgv: process.execArgv,
    attend: (q, want) => attend(q, want, tty),
    // Rotation hint applies to the reset POST only; a post-commit status refusal stays exit 1.
    send: async (b) => withRotationHint(send(await adminRequest("reset-label", b, key))),
    status: async () => send(await adminRequest("status", {}, key)),
    out: (s) => console.log(s),
    err: (s) => process.stderr.write(s),
  });
}

// lock never asks, so _tty is unused. It is kept so that a prompt added here asks through it,
// where a test's throwing tty catches it; a prompt that reads the terminal another way is not caught.
async function lockCmd(f: Record<string, string | true>, _tty: TtyLine) {
  const key = await loadPrivateKey(f["lock-key"] === true ? lockKeyPath() : fullKeyPath());
  const reason = flagStr(f, "reason");
  console.log(remoteJson(await withRotationHint(send(await adminRequest("lock", reason ? { reason } : {}, key)))));
}

async function armCmd(tty: TtyLine) {
  const key = await loadPrivateKey(fullKeyPath());
  await attend('Type "arm" to lift the global lock: ', "arm", tty);
  console.log(remoteJson(await withRotationHint(send(await adminRequest("arm", {}, key)))));
}

async function statusJson() {
  return send(await adminRequest("status", {}, await loadPrivateKey(fullKeyPath())));
}

// --- ack-recovery ------------------------------------------------------------------
// R is 32 raw random bytes (plan: /dev/urandom). It is shown as standard
// base64 (44 characters, one line) and must be pasted back before the ack.
export const R_BYTES = 32;
const R_B64_RE = /^[A-Za-z0-9+/]{43}=$/;

export function recoveryRToBase64(R: Uint8Array): string {
  if (R.length !== R_BYTES) throw new AdminError(`decrypted R is ${R.length} bytes, expected ${R_BYTES}: refusing to show or acknowledge it`);
  return b64(R);
}

export async function pastedRMatches(paste: string, rSha256: string): Promise<boolean> {
  const s = paste.trim();
  if (!R_B64_RE.test(s)) return false;
  const bytes = unb64(s);
  return bytes.length === R_BYTES && (await sha256Hex(bytes)) === rSha256;
}

// The ack-recovery flow without a terminal, age or network, so it is testable.
// Order (CTO F5): the expected values' shape, keyward's r_sha256, sha256 of keyward's
// exact age_r bytes (no trim: the host hashes it verbatim), decrypt, length, sha256(R);
// only then is R shown. Any mismatch sends nothing.
export async function ackRecoveryCore({
  label,
  status,
  decrypt,
  prompt,
  write,
  key,
  base,
  post,
  expectRSha256,
  expectAgeRSha256,
}: {
  label: string;
  status: any;
  expectRSha256: string;
  expectAgeRSha256: string;
  decrypt: (ageR: string) => Uint8Array;
  prompt: (q: string) => Promise<string>;
  write: (s: string) => void;
  key: CryptoKey;
  base?: string;
  post: (req: Request) => Promise<any>;
}) {
  const wantR = expectHex(expectRSha256, "expect-r-sha256");
  const wantAgeR = expectHex(expectAgeRSha256, "expect-age-r-sha256");
  const entry = Array.isArray(status?.labels) ? status.labels.find((l: any) => l?.label === label) : undefined;
  if (!entry?.recovery) throw new AdminError(`no recovery record for ${label}`);
  if (entry.recovery.acked) throw new AdminError(`${label}: recovery already acknowledged`);
  if (typeof entry.recovery.age_r !== "string") throw new AdminError(`${label}: no age_r in status`);
  if (entry.recovery.r_sha256 !== wantR) throw new AdminError(`${label}: keyward's r_sha256 differs from --expect-r-sha256 ${wantR}: do not ack; nothing sent. ${ackRefusedNext(label)}`);
  if ((await sha256Hex(entry.recovery.age_r)) !== wantAgeR)
    throw new AdminError(`${label}: the sha256 of keyward's age_r differs from --expect-age-r-sha256 ${wantAgeR}: do not ack; nothing sent. ${ackRefusedNext(label)}`);
  const R = decrypt(entry.recovery.age_r);
  const shown = recoveryRToBase64(R);
  if ((await sha256Hex(R)) !== wantR) throw new AdminError(`${label}: the decrypted R does not match --expect-r-sha256 ${wantR}: do not ack; nothing sent. ${ackRefusedNext(label)}`);
  write(`\nR for ${label}, base64 of ${R_BYTES} raw bytes (copy it to the password manager now):\n\n  ${shown}\n\n`);
  const paste = await prompt("Paste R back from the password manager to confirm it was saved: ");
  if (!(await pastedRMatches(paste, wantR))) throw new AdminError("the pasted R does not match; nothing sent. Run ack-recovery again.");
  return post(await adminRequest("ack-recovery", { label, r_sha256: wantR }, key, base ? { base } : {}));
}

async function ackRecovery(f: Record<string, string | true>, tty: TtyLine) {
  need("age");
  const label = flagStr(f, "label");
  if (!label) throw new UsageError("ack-recovery: --label is required");
  if (process.stdin.isTTY) throw new AdminError("pipe the age identity on stdin (from the password manager)");
  const identity = await new Response(Bun.stdin.stream()).text();
  const key = await loadPrivateKey(fullKeyPath());
  const status = await withRotationHint(send(await adminRequest("status", {}, key)));
  // r.age is removed on every exit path, a Ctrl-C at the paste-back prompt included. A
  // signal during the ack POST is held until keyward answered: it may have recorded the ack.
  const dir = mkdtempSync(join(tmpdir(), "keyward-ack-"));
  chmodSync(dir, 0o700);
  await withSignalCleanup(() => rmSync(dir, { recursive: true, force: true }), "nothing acknowledged; the temporary ciphertext was removed", async (defer) => {
    const res = await ackRecoveryCore({
      label,
      status,
      key,
      expectRSha256: f["expect-r-sha256"] as string,
      expectAgeRSha256: f["expect-age-r-sha256"] as string,
      decrypt: (ageR) => {
        const ct = join(dir, "r.age");
        writeFileSync(ct, ageR, { mode: 0o600 });
        const r = spawnSync("age", ["--decrypt", "-i", "/dev/stdin", ct], { input: identity, stdio: ["pipe", "pipe", "inherit"] });
        if (r.status !== 0 || !r.stdout?.length) throw new AdminError("age could not decrypt age_r: the wrong identity, or an age older than 1.3, which cannot read the post-quantum identity (check `age --version`)");
        return new Uint8Array(r.stdout);
      },
      prompt: (q) => tty(q),
      write: (s) => process.stderr.write(s),
      post: (req) =>
        defer(
          () => withRotationHint(send(req)),
          `the ack for ${label} was sent and keyward may have recorded it: run keyward-admin status to see whether R for ${label} is acked; the temporary ciphertext was removed`,
        ),
    });
    console.log(remoteJson(res));
  });
}

// --- deploy, preflight and smoke (attended deploy; D2, C6) ---------------------------
type Env = Record<string, string | undefined>;
type FetchFn = (url: string, init?: RequestInit) => Promise<Response>;
type DopplerGet = (project: string, config: string, name: string) => string;

// Guard 1: the deploy uses the pinned CF_ACCOUNT_ID from config.js. Doppler's
// KEYWARD_CF_ACCOUNT_ID (written by apps/web-platform/infra/keyward-account.tf) is a
// tripwire: if it names any other account, something upstream drifted, so refuse.
export function resolveDeployAccount(get: DopplerGet): string {
  const v = get("soleur", "prd_terraform", "KEYWARD_CF_ACCOUNT_ID");
  if (v !== CF_ACCOUNT_ID)
    throw new AdminError(`Doppler soleur/prd_terraform KEYWARD_CF_ACCOUNT_ID (${v || "empty"}) is not the committed dedicated account ${CF_ACCOUNT_ID} (config.js CF_ACCOUNT_ID): refusing to deploy`);
  return CF_ACCOUNT_ID;
}

// Variables that let something other than this process read or answer its TLS
// sessions, print its requests, attach to it, load code into it, or choose whose
// Doppler answers it. deploy, preflight and smoke check them FIRST, before any token
// is read or any request leaves: a proxy or an extra CA would capture the tokens,
// not just skew the PQ measurement. Names only are printed (a proxy URL can hold
// credentials).
export const PQ_REFUSED_ENV = [
  "HTTPS_PROXY",
  "HTTP_PROXY",
  "ALL_PROXY",
  "NODE_EXTRA_CA_CERTS",
  "SSL_CERT_FILE",
  "SSL_CERT_DIR",
  "CURL_CA_BUNDLE",
  "NODE_TLS_REJECT_UNAUTHORIZED", // 0 turns off Bun's certificate check
  "NODE_USE_SYSTEM_CA",
  "BUN_CONFIG_VERBOSE_FETCH", // =curl prints the Authorization header in cleartext
  "SSLKEYLOGFILE", // writes the TLS session keys to a file
  "CURL_SSL_BACKEND",
  "OPENSSL_CONF",
  "BUN_OPTIONS", // prepends CLI arguments (--preload, --inspect)
  "BUN_INSPECT", // a debugger would see the tokens in memory
  "BUN_INSPECT_CONNECT_TO",
  "BUN_INSPECT_PRELOAD",
  "DOPPLER_TOKEN", // these three choose whose Doppler answers (the R2 keys, DOPPLER_TOKEN_TF)
  "DOPPLER_API_HOST",
  "DOPPLER_CONFIG_DIR",
];

// Bun flags that attach a debugger or load code before this module runs.
const refusedExecArg = (a: string) => a.startsWith("--inspect") || ["-r", "--require", "--preload"].includes(a) || a.startsWith("--require=") || a.startsWith("--preload=");

export function refuseInterceptionEnv(env: Env = process.env, execArgv: string[] = process.execArgv): void {
  const set = PQ_REFUSED_ENV.flatMap((n) => [n, n.toLowerCase()]).filter((n) => env[n] !== undefined);
  if (set.length)
    throw new AdminError(
      `refusing with ${set.join(", ")} set: a proxy, an extra CA, a TLS override, a request trace, a debugger, a preload or another Doppler identity would see the tokens or stand in for ${ORIGIN}; unset it`,
    );
  const args = execArgv.filter(refusedExecArg).map((a) => a.split("=")[0]);
  if (args.length) throw new AdminError(`refusing: bun was started with ${args.join(", ")} (a debugger or preloaded code would run next to the tokens)`);
}

// Guard 4: the TLS key exchange to ORIGIN is measured before anything is applied.
const PQ_KEX = "X25519MLKEM768";
// curl exit 35 (handshake failed) and 59 (group/cipher not usable) mean the server
// would not complete an X25519MLKEM768-only handshake: a refusal. Any other non-zero
// exit (DNS, connect, timeout, ...) means nothing was measured.
const HANDSHAKE_REFUSED = new Set([35, 59]);
// While the first apply's workers.dev route propagates: curl 0 with 404/52x, or 6/7/28.
const ROUTE_NOT_UP = new Set([6, 7, 28]);

// --disable must stay first (curl reads ~/.curlrc otherwise). The handshake offers
// only the hybrid group, so exit 0 means the PQ key exchange completed.
export const pqCurlArgs = () => [
  "--disable",
  "--noproxy",
  "*",
  "--proto",
  "=https",
  "--curves",
  PQ_KEX,
  "--max-time",
  "10",
  "-sS",
  "-o",
  "/dev/null",
  "-w",
  "%{http_code}",
  `${ORIGIN}/health`,
];

// curl and doppler get a minimal environment, never the caller's whole one. doppler
// reads its login from ~/.doppler and the OS keyring (D-Bus Secret Service on
// Linux), so it also gets the keyring transport. HOME comes from the passwd entry,
// not from $HOME, so a shell with HOME pointed elsewhere (sudo -E, a sandbox) does
// not pick another ~/.doppler login. This guards against accidents, not an
// adversary: PATH is forwarded and trusted, so whoever controls the caller's
// environment controls which doppler and curl run.
export function toolEnv(env: Env = process.env): Record<string, string> {
  const out: Record<string, string> = { PATH: env.PATH ?? "", HOME: userInfo().homedir };
  for (const k of ["DBUS_SESSION_BUS_ADDRESS", "XDG_RUNTIME_DIR"]) if (env[k] !== undefined) out[k] = env[k] as string;
  return out;
}

export async function pqPreflight(fetchFn: FetchFn, runFn: Runner, env: Env = process.env): Promise<void> {
  refuseInterceptionEnv(env);
  const url = `${ORIGIN}/cdn-cgi/trace`;
  let res: Response;
  let text: string;
  try {
    res = await fetchFn(url, { signal: AbortSignal.timeout(20000) });
    text = await res.text();
  } catch (e: any) {
    throw new Unmeasured(`${url} unreachable: ${e?.message ?? e}`);
  }
  if (!res.ok) throw new Unmeasured(`${url} -> ${res.status}: cannot measure the key exchange`);
  const lines = text.split("\n").map((l) => l.replace(/\r$/, ""));
  if (!lines.includes(`kex=${PQ_KEX}`)) throw new AdminError(`${url} has no line kex=${PQ_KEX}: the connection to ${ORIGIN} is not post-quantum`);
  if (!lines.includes("tls=TLSv1.3")) throw new AdminError(`${url} has no line tls=TLSv1.3`);
  const host = new URL(ORIGIN).host;
  if (!lines.includes(`h=${host}`)) throw new AdminError(`${url}: h= is not ${host}, so the trace describes another host`);
  const c = runFn("curl", pqCurlArgs(), { capture: true, env: toolEnv(env) });
  if (c.status === 0) return;
  if (HANDSHAKE_REFUSED.has(c.status))
    throw new AdminError(`no ${PQ_KEX} handshake (curl_exit=${c.status}) with ${ORIGIN} (curl needs OpenSSL 3.5+ or another library with ${PQ_KEX})`);
  throw new Unmeasured(`could not measure the ${PQ_KEX} handshake with ${ORIGIN} (curl_exit=${c.status})`);
}

// A pqPostApply failure: the message is the normal-mode text; detail is the bare cause,
// which a rotation-mode deploy words differently (CTO H1).
export class PostApplyError extends AdminError {
  constructor(
    message: string,
    readonly detail: string,
  ) {
    super(message);
  }
}

// After the apply the Worker is live: the same PQ-only curl must reach /health with
// 200 within 12 tries 5 s apart. It retries only while the route is not up yet and
// stops at once on a refused handshake. A failure here is not a deploy failure.
export async function pqPostApply(runFn: Runner, sleep: (ms: number) => Promise<unknown> = Bun.sleep, env: Env = process.env): Promise<void> {
  let last = "";
  let allTimeouts = true;
  for (let i = 0; i < 12; i++) {
    if (i > 0) await sleep(5000);
    const c = runFn("curl", pqCurlArgs(), { capture: true, env: toolEnv(env) });
    const code = c.stdout.trim();
    if (c.status === 0 && code === "200") return;
    if (HANDSHAKE_REFUSED.has(c.status)) {
      const detail = `no ${PQ_KEX} handshake (curl_exit=${c.status}) with ${ORIGIN}`;
      throw new PostApplyError(`applied, but ${detail}: the Worker is live; re-run keyward-admin smoke`, detail);
    }
    if (c.status !== 28) allTimeouts = false;
    last = c.status === 0 ? `/health answered ${code}` : `curl_exit=${c.status}`;
    const notUp = c.status === 0 ? code === "404" || /^52\d$/.test(code) : ROUTE_NOT_UP.has(c.status);
    if (!notUp) throw new PostApplyError(`applied, smoke failed (${last}): the Worker is live; re-run keyward-admin smoke`, last);
  }
  // A path that silently drops the larger hybrid ClientHello shows up as a timeout, not as exit 35.
  const why = allTimeouts ? `every try timed out (curl_exit=28): the ${PQ_KEX} handshake may be blocked on this network path` : `last ${last}`;
  const detail = `${ORIGIN} not up after 12 tries 5 s apart; ${why}`;
  throw new PostApplyError(`applied, smoke failed (${detail}): re-run keyward-admin smoke`, detail);
}

// Guard 6: deploy refuses state it did not write. The pin is the ETag of the state
// object as this machine's last apply left it. The ETag (an MD5, not a secret) is
// printed at every re-pin and in every refusal, so the operator can keep a record
// apart from this machine and compare against it.
// The backend block in infra/main.tf names the same three (infra-parity.test.js).
export const STATE_KEY = "keyward/terraform.tfstate";
export const STATE_BUCKET = "soleur-terraform-state";
export const STATE_ENDPOINT = "https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com";
// The default workspace is STATE_KEY itself; a non-default one is env:/<ws>/STATE_KEY.
// Other roots' workspaces under env:/ are not keyward's and are ignored.
const WORKSPACE_PREFIX = "env:/";
const reEscape = (s: string) => s.replace(/[.*+?^${}()|[\]\\/]/g, "\\$&");
export const WORKSPACE_STATE_RE = new RegExp(`^${reEscape(WORKSPACE_PREFIX)}[^/]+/${reEscape(STATE_KEY)}$`);
const statePinPath = () => join(keywardHome(), "state.etag");
const pendingPathFor = (pinPath: string) => `${pinPath}.pending`;

// The one documented way out of a pin this machine can no longer vouch for (its own
// apply whose re-pin failed, a crash, a hand-pushed errored.tfstate). Every refusal
// and post-apply failure that can lead there names it.
// The off-machine record is ONLY an ETag this machine printed at "== applied; the
// state is now ..." (its re-pin), or a preflight line taken before the change whose
// state.status is pass AND state.pinned is true. A preflight whose state step refused
// reports the live ETag as liveEtag: that is the ETag under suspicion, never a record.
const recoverySteps = (pinPath: string) =>
  `compare the live ETag with your off-machine record (only the ETag this machine printed at "== applied; the state is now ..." or its re-pin, or a preflight line taken before the change with state.status pass and state.pinned true; never a preflight whose state step refused, whose liveEtag is the ETag in question); only if this change is yours, run rm -f ${pinPath} ${pendingPathFor(pinPath)} and deploy again with --accept-state-etag <live ETag>`;
export const recoveryHint = (pinPath: string) => `To recover: ${recoverySteps(pinPath)}`;

export type StateHead = { etag: string; lastModified: string | null };
// count(prefix, match): how many keys under prefix match (throws on any failure);
// head(key): the live ETag and last-modified time, or null when the object does not exist.
export type StateStore = { count(prefix: string, match: RegExp): Promise<number>; head(key: string): Promise<StateHead | null> };

const normEtag = (e: string) => e.trim().replace(/^W\//, "").replace(/^"(.*)"$/, "$1");

// Each store call is bounded, so a stalled R2 takes the refusal (or "could not be
// re-pinned") path instead of hanging the deploy.
function within<T>(p: Promise<T>, ms: number, what: string): Promise<T> {
  let t: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<never>((_, fail) => {
    t = setTimeout(() => fail(new Error(`${what} timed out after ${ms} ms`)), ms);
  });
  return Promise.race([p, timeout]).finally(() => clearTimeout(t));
}

// Bun's S3 client (the aws CLI is not assumed to be installed). endpoint, timeoutMs
// (per request) and totalMs (per count, all pages) are test seams; deploy and
// preflight use the defaults.
export function r2StateStore(accessKeyId: string, secretAccessKey: string, endpoint = STATE_ENDPOINT, timeoutMs = 20000, totalMs = 60000): StateStore {
  const c = new S3Client({ accessKeyId, secretAccessKey, bucket: STATE_BUCKET, endpoint, region: "auto" });
  return {
    async count(prefix, match) {
      const deadline = Date.now() + totalMs;
      let n = 0;
      let token: string | undefined;
      for (let page = 0; page < 10; page++) {
        const left = deadline - Date.now();
        if (left <= 0) throw new Error(`list ${prefix}: timed out after ${totalMs} ms over ${page} pages`);
        const r: any = await within(c.list({ prefix, maxKeys: 1000, ...(token ? { continuationToken: token } : {}) }), Math.min(timeoutMs, left), `list ${prefix}`);
        // A 2xx without KeyCount or IsTruncated is not a listing: never read it as empty or as the last page.
        if (typeof r?.keyCount !== "number") throw new Error(`list ${prefix}: the answer has no KeyCount`);
        if (typeof r?.isTruncated !== "boolean") throw new Error(`list ${prefix}: the answer has no IsTruncated`);
        const keys = (r.contents ?? []).map((o: any) => o?.key);
        if (keys.length !== r.keyCount || keys.some((k: unknown) => typeof k !== "string")) throw new Error(`list ${prefix}: KeyCount ${r.keyCount} but ${keys.length} keys`);
        for (const k of keys) if (match.test(k)) n++;
        if (!r.isTruncated) return n;
        token = r.nextContinuationToken;
        if (!token) throw new Error(`list ${prefix}: truncated without a continuation token`);
      }
      throw new Error(`list ${prefix}: more than 10 pages`);
    },
    async head(key) {
      let st: any;
      try {
        st = await within(c.stat(key), timeoutMs, `stat ${key}`);
      } catch (err: any) {
        if (err?.code === "NoSuchKey") return null;
        throw err;
      }
      const lm = st?.lastModified;
      return { etag: st?.etag, lastModified: lm instanceof Date && !Number.isNaN(lm.getTime()) ? lm.toISOString() : null };
    },
  };
}

export function readPin(path: string): string | null {
  try {
    lstatSync(path);
  } catch (e: any) {
    if (e?.code === "ENOENT") return null;
    throw new AdminError(`cannot stat ${path}: ${e?.message ?? e}`);
  }
  return normEtag(readSecretFile(path));
}

// Written to a fresh, randomly named temp file (O_EXCL, so a stale or planted file
// is never written through), fsynced, renamed into place (which replaces a symlink at
// path rather than following it), and the directory fsynced.
export function writePin(path: string, etag: string) {
  const tmp = `${path}.tmp-${process.pid}-${crypto.randomUUID()}`;
  let fd: number | null = null;
  let created = false;
  try {
    fd = openSync(tmp, "wx", 0o600);
    created = true;
    writeSync(fd, `${normEtag(etag)}\n`);
    fsyncSync(fd);
    closeSync(fd);
    fd = null;
    renameSync(tmp, path);
    created = false;
    fsyncPath(dirname(path));
  } catch (err: any) {
    if (fd !== null) closeSync(fd);
    if (created) rmSync(tmp, { force: true });
    throw new AdminError(`cannot write ${path}: ${err?.message ?? err}`);
  }
}

const describeHead = (h: StateHead | null) => (h ? `ETag ${h.etag}${h.lastModified ? `, last modified ${h.lastModified}` : ""}` : "absent");

// A Guard 6 refusal; preflight reports `live` in its JSON line.
export class StateRefused extends AdminError {
  constructor(
    message: string,
    readonly live: StateHead | null,
  ) {
    super(message);
  }
}

async function liveHead(store: StateStore): Promise<StateHead | null> {
  let h: StateHead | null;
  try {
    h = await store.head(STATE_KEY);
  } catch (err: any) {
    throw new Unmeasured(`cannot read the ETag of ${STATE_KEY}: ${err?.message ?? err}; refusing`);
  }
  if (h === null) return null;
  if (typeof h?.etag !== "string" || !normEtag(h.etag)) throw new Unmeasured(`cannot read the ETag of ${STATE_KEY}: empty answer; refusing`);
  return { etag: normEtag(h.etag), lastModified: h.lastModified ?? null };
}

// pin: this machine's state.etag; pending: state.etag.pending, written when a failed
// apply changed the state (applyWithRepin). accept: --accept-state-etag. pinFile is
// where the pin was read from (named in the messages).
export async function stateGuard(
  store: StateStore,
  pin: string | null,
  accept?: string,
  pending: string | null = null,
  pinFile: string = statePinPath(),
): Promise<{ pin: string | null; live: StateHead | null; accepted?: true }> {
  if (pin !== null) pin = normEtag(pin);
  if (pending !== null) pending = normEtag(pending);
  const pendingFile = pendingPathFor(pinFile);
  if (accept !== undefined) {
    const want = normEtag(accept);
    if (pending !== null) {
      if (want !== pending) throw new StateRefused(`--accept-state-etag ${want} is not the pending ETag ${pending} in ${pendingFile}: refusing. ${recoveryHint(pinFile)}`, null);
    } else if (pin !== null) {
      throw new StateRefused(`--accept-state-etag is only for a lost pin or a pending ETag, and ${pinFile} exists with nothing pending (pin ETag ${pin}): refusing`, null);
    }
    const live = await liveHead(store);
    if (live === null) throw new StateRefused(`--accept-state-etag given but ${STATE_KEY} is absent: nothing to accept`, null);
    if (live.etag !== want) throw new StateRefused(`--accept-state-etag ${want} does not match the live state (${describeHead(live)}): refusing. ${recoveryHint(pinFile)}`, live);
    return { pin: live.etag, live, accepted: true };
  }
  if (pending !== null) {
    let live: StateHead | null;
    try {
      live = await liveHead(store);
    } catch (err: any) {
      // Never printed as "absent": an unreadable state is not a measurement.
      throw new Unmeasured(`a failed apply changed the state: ${pendingFile} holds ETag ${pending}, and the live state could not be read (${err?.message ?? err}): refusing`);
    }
    throw new StateRefused(
      `a failed apply changed the state: ${pendingFile} holds ETag ${pending} (live: ${describeHead(live)}; pin: ${pin ?? "none"}). Check that the change is the failed apply's own, then pass --accept-state-etag ${pending}: refusing`,
      live,
    );
  }
  if (pin === null) {
    const live = await liveHead(store);
    if (live !== null)
      throw new StateRefused(
        `${STATE_KEY} exists (${describeHead(live)}) but this machine has no pin (${pinFile}): refusing. If this machine lost its pin, compare that ETag with the one recorded at your last re-pin, then pass --accept-state-etag <etag>`,
        live,
      );
    let n: number;
    try {
      n = await store.count(WORKSPACE_PREFIX, WORKSPACE_STATE_RE);
    } catch (err: any) {
      throw new Unmeasured(`cannot list ${WORKSPACE_PREFIX} in ${STATE_BUCKET} (${err?.message ?? err}); refusing: a failed list is never read as empty`);
    }
    if (n !== 0) throw new StateRefused(`keyward state exists in ${n} workspace(s) (${WORKSPACE_PREFIX}<workspace>/${STATE_KEY}) but this machine has no pin (${pinFile}): refusing`, null);
    return { pin: null, live: null };
  }
  const live = await liveHead(store);
  if (live === null)
    throw new StateRefused(`${STATE_KEY} is pinned (ETag ${pin}) but ${STATE_KEY} is absent: someone removed the state; refusing. Only if you removed it yourself: rm -f ${pinFile} ${pendingFile}, then deploy again`, null);
  if (live.etag !== pin)
    throw new StateRefused(
      `the live state (${describeHead(live)}) does not match this machine's pin (ETag ${pin}): someone else wrote the state since this machine's last apply, or this machine's own re-pin failed; refusing. ${recoveryHint(pinFile)}`,
      live,
    );
  return { pin, live };
}

// Run right after the typed confirm, immediately before apply: the state must still
// be the one the guard checked (absent stays absent).
export async function recheckState(store: StateStore, guardPin: string | null): Promise<void> {
  const live = await liveHead(store);
  if ((live?.etag ?? null) !== guardPin)
    throw new StateRefused(`the state changed after the guard (guard saw ${guardPin === null ? "no state" : `ETag ${guardPin}`}, now ${describeHead(live)}): refusing; nothing applied`, live);
}

// prePin: the ETag the guard (and the re-check) saw right before apply, null when absent.
//  - apply() throws (terraform never started): no pin, no pending.
//  - apply succeeded: print the live ETag, then pin it. The state is read up to
//    READ_TRIES times with backoff; every failure from here says "applied, " and
//    names the recovery.
//  - apply failed, state unchanged: keep the pin.
//  - apply failed, state changed: write it to state.etag.pending, keep the old pin; the
//    next deploy refuses until --accept-state-etag names exactly that pending ETag.
//  - apply failed and left infra/errored.tfstate (a state terraform could not upload):
//    every failed-apply message says how to push it, remove it and accept.
// infra is required (no default), so a call site cannot silently drop that check.
const READ_TRIES = 3;
export async function applyWithRepin(
  apply: () => number,
  store: StateStore,
  pinPath: string,
  prePin: string | null,
  infra: string,
  { sleep = Bun.sleep as (ms: number) => Promise<unknown> } = {},
): Promise<StateHead | null> {
  if (typeof infra !== "string" || !infra) throw new AdminError("applyWithRepin: infra (the Terraform root) is required");
  const status = apply();
  const pendingPath = pendingPathFor(pinPath);
  let live: StateHead | null = null;
  let readErr: any = null;
  for (let i = 0; i < READ_TRIES; i++) {
    if (i > 0) {
      console.error(`== reading the state ETag (try ${i + 1}/${READ_TRIES}); a held signal waits for this`);
      await sleep(1000 * 2 ** (i - 1));
    }
    try {
      live = await liveHead(store);
      readErr = null;
      break;
    } catch (err: any) {
      readErr = err;
    }
  }
  const unread = readErr ? `could not be read after ${READ_TRIES} tries (${readErr?.message ?? readErr})` : "";
  const absentHint = `Find out where the state went first; then rm -f ${pinPath} ${pendingPath} and deploy again (with --accept-state-etag <live ETag> if a state object is back)`;
  if (status === 0) {
    if (readErr) throw new AdminError(`applied, but the state ETag ${unread}: the pin is unchanged and the next deploy refuses. ${recoveryHint(pinPath)}`);
    if (!live) throw new AdminError(`applied, but ${STATE_KEY} is absent: nothing to pin, the pin is unchanged. ${absentHint}`);
    // Printed before the pin is written, so a failed write still leaves the record.
    console.error(`== applied; the state is now ${describeHead(live)}. Record this ETag apart from this machine (with the admin keys).`);
    try {
      writePin(pinPath, live.etag);
    } catch (err: any) {
      throw new AdminError(`applied, but the pin could not be written (${err?.message ?? err}); the live state is ${describeHead(live)}. ${recoveryHint(pinPath)}`);
    }
    console.error(`== state re-pinned: ETag ${live.etag}`);
    return live;
  }
  const errored = join(infra, "errored.tfstate");
  const erroredNote =
    existsSync(errored)
      ? ` ${errored} exists: terraform could not upload the state it wrote, and that file holds secret values. Push it first (terraform state push errored.tfstate in ${infra}, with deploy's backend credentials), then shred -u it, then ${recoverySteps(pinPath)}`
      : "";
  const failed = `terraform apply failed (exit ${status})`;
  if (readErr) throw new AdminError(`${failed}, and the state ETag ${unread}: the pin is unchanged, so the next deploy refuses if the apply wrote the state. ${recoveryHint(pinPath)}${erroredNote}`);
  if ((live?.etag ?? null) === prePin) throw new AdminError(`${failed}; the state is unchanged (${describeHead(live)}), the pin is kept.${erroredNote}`);
  if (!live) throw new AdminError(`${failed} and ${STATE_KEY} is now absent: the pin is kept, so the next deploy refuses. ${absentHint}.${erroredNote}`);
  console.error(`== ${failed}; the state changed to ${describeHead(live)}. Recording it in ${pendingPath}.`);
  try {
    writePin(pendingPath, live.etag);
  } catch (err: any) {
    throw new AdminError(`${failed} and the state changed (${describeHead(live)}), but ${pendingPath} could not be written (${err?.message ?? err}). ${recoveryHint(pinPath)}${erroredNote}`);
  }
  throw new AdminError(
    `${failed} and the state changed (${describeHead(live)}): recorded in ${pendingPath}, pin kept. The next deploy refuses until you check the change and pass --accept-state-etag ${live.etag}.${erroredNote}`,
  );
}

async function cfVerify(fetchFn: FetchFn, token: string, account: string): Promise<string> {
  let res: Response;
  try {
    res = await fetchFn(`${CF_API}/accounts/${account}/tokens/verify`, { headers: { authorization: `Bearer ${token}` }, signal: AbortSignal.timeout(20000) });
  } catch (e: any) {
    throw new Unmeasured(`token verify unreachable: ${e?.message ?? e}`);
  }
  const j: any = await res.json().catch(() => null);
  if (!res.ok || j?.result?.status !== "active" || typeof j?.result?.id !== "string")
    throw new AdminError(`token verify failed (HTTP ${res.status}, token status ${cappedRemoteJson(j?.result?.status ?? null)}): refusing`);
  return j.result.id;
}

function dopplerGet(project: string, config: string, name: string): string {
  const r = run("doppler", ["secrets", "get", name, "-p", project, "-c", config, "--plain"], { capture: true, env: toolEnv(process.env) });
  const v = r.stdout.trim();
  if (r.status !== 0 || !v) throw new Unmeasured(`doppler: cannot read ${name} from ${project}/${config}`);
  return v;
}

// The write-capable R2 keys of the state bucket (Tier B, soleur-infra-privileged/prd):
// read by deploy only (backend + guard + post-apply re-pin, CTO T3).
function stateCreds(get: DopplerGet) {
  return {
    accessKeyId: get("soleur-infra-privileged", "prd", "TF_STATE_AWS_ACCESS_KEY_ID"),
    secretAccessKey: get("soleur-infra-privileged", "prd", "TF_STATE_AWS_SECRET_ACCESS_KEY"),
  };
}

// The bucket-scoped read-only R2 keys of the shared state bucket (Tier A, ADR-241 D4, #13822):
// read by preflight only, from soleur/prd_terraform (never soleur-infra-privileged/prd).
function preflightStateCreds(get: DopplerGet) {
  return {
    accessKeyId: get("soleur", "prd_terraform", "AWS_ACCESS_KEY_ID"),
    secretAccessKey: get("soleur", "prd_terraform", "AWS_SECRET_ACCESS_KEY"),
  };
}

export function adminKeysCommitted(keys: { full: string | null; lock: string | null } = ADMIN_KEYS) {
  return typeof keys.full === "string" && typeof keys.lock === "string" && keys.full !== keys.lock;
}

// Terraform auto-loads these from the root and they override TF_VAR_*.
export const tfvarsFiles = (names: string[]) => names.filter((n) => /\.tfvars(\.json)?$/.test(n));

const stable = (v: unknown): string =>
  v === null || typeof v !== "object"
    ? JSON.stringify(v ?? null)
    : Array.isArray(v)
      ? `[${v.map(stable).join(",")}]`
      : `{${Object.keys(v as object)
          .sort()
          .map((k) => `${JSON.stringify(k)}:${stable((v as any)[k])}`)
          .join(",")}}`;

// Terraform's after_unknown mirrors `after`: a true leaf is unknown until
// apply; false (or absent) is known. {"new_sqlite_classes":[false]} is known.
export const hasUnknown = (v: unknown): boolean =>
  v === true || (v !== null && typeof v === "object" && Object.values(v as object).some(hasUnknown));

// Plan JSON renders an unset optional attribute as null: null means "not set".
const dropNulls = (v: unknown): unknown =>
  Array.isArray(v)
    ? v.map(dropNulls)
    : v !== null && typeof v === "object"
      ? Object.fromEntries(Object.entries(v as object).filter(([, x]) => x !== null).map(([k, x]) => [k, dropNulls(x)]))
      : v;

// The only migrations a first create may carry (infra/worker.tf; the test pins both).
export const FIRST_MIGRATIONS = { new_tag: "v1", new_sqlite_classes: ["KeywardDO"] };

// `terraform show -json <plan>`: refuse anything that would delete, replace or
// forget the keyward script, create it with other migrations than
// FIRST_MIGRATIONS, or change its migrations once it exists. Each would
// destroy or move the KeywardDO namespace, which holds every KEK.
export function planRefusal(plan: any): string | null {
  const rcs = plan?.resource_changes;
  if (!Array.isArray(rcs)) return "the plan has no resource_changes list, so it cannot be checked";
  const rc = rcs.find((r: any) => r?.address === "cloudflare_workers_script.keyward");
  if (!rc) return "the plan does not mention cloudflare_workers_script.keyward, so it cannot be checked";
  const actions: string[] = Array.isArray(rc.change?.actions) ? rc.change.actions : [];
  if (actions.length === 0) return "cloudflare_workers_script.keyward has no planned action list";
  if (actions.includes("delete") || actions.includes("forget"))
    return `the plan would ${actions.join("+")} cloudflare_workers_script.keyward: that destroys the KeywardDO namespace and every label's KEK`;
  const unknown = rc.change?.after_unknown;
  if (unknown === true || hasUnknown(unknown?.migrations)) return "the plan leaves the migrations of cloudflare_workers_script.keyward unknown until apply";
  const before = rc.change?.before;
  const after = stable(dropNulls(rc.change?.after?.migrations ?? null));
  if (before == null) {
    if (after !== stable(FIRST_MIGRATIONS))
      return `the plan creates cloudflare_workers_script.keyward with migrations ${after}, not exactly ${stable(FIRST_MIGRATIONS)}`;
    return null;
  }
  const was = stable(dropNulls(before.migrations ?? null));
  if (was !== after)
    return `the plan changes the migrations of cloudflare_workers_script.keyward (${was} -> ${after}): a migration can delete, rename or transfer KeywardDO`;
  return null;
}

// The one ignored path preflight tolerates: deploy's own init cache, which preflight
// must not delete (it may run while a deploy waits at its confirm).
const INIT_CACHE_PORCELAIN = "!! apps/keyward/infra/.terraform/";

function gitPreflight(runFn: Runner, repo: string, srcEnv: Env, { keepInitCache = false, unattended = false } = {}) {
  // Unattended (preflight has no terminal): never a prompt, so no credential prompt and
  // ssh in batch mode. An attended deploy keeps git's prompts so the operator can answer
  // an ssh host-key or credential prompt.
  const env = unattended ? { ...gitEnv(srcEnv), GIT_TERMINAL_PROMPT: "0", GIT_SSH_COMMAND: "ssh -o BatchMode=yes" } : gitEnv(srcEnv);
  const git = (args: string[], what: string) => {
    // A repo-local fsmonitor hook could under-report changes: never consult it.
    const r = runFn("git", ["-c", "core.fsmonitor=false", "-C", repo, ...args], { env, capture: true });
    if (r.status !== 0) {
      const msg = `git ${what} failed (exit ${r.status}): refusing to deploy unchecked code`;
      throw what === "fetch" ? new Unmeasured(msg) : new AdminError(msg);
    }
    return r.stdout.trim();
  };
  // The watcher hashes main's apps/keyward/worker/src; deploy exactly that.
  git(["fetch", "--quiet", "--no-tags", "origin", "main"], "fetch");
  const head = git(["rev-parse", "HEAD"], "rev-parse HEAD");
  const main = git(["rev-parse", "origin/main"], "rev-parse origin/main");
  if (!head || head !== main) throw new AdminError(`HEAD ${head.slice(0, 10)} is not origin/main ${main.slice(0, 10)}: deploy from main`);
  // Drift detection, not tamper resistance: bunfig.toml's preload and every imported
  // module have already run inside this process, next to the tokens, so a writer of
  // the checkout is out of scope. This catches a tracked file that differs from main.
  const changed = git(["status", "--porcelain", "--untracked-files=no"], "status");
  if (changed) throw new AdminError(`the checkout has local changes to tracked files (code that would run inside this process):\n${changed}`);
  // skip-worktree (S) and assume-unchanged (lower case) entries hide edits from status.
  const hidden = git(["ls-files", "-v"], "ls-files")
    .split("\n")
    .filter((l) => l && !l.startsWith("H "));
  if (hidden.length) throw new AdminError(`tracked files carry index bits that hide local edits from git status (only H is accepted):\n${hidden.slice(0, 20).join("\n")}`);
  const dirty = git(["status", "--porcelain", "--ignored", "--", "apps/keyward"], "status")
    .split("\n")
    .filter((l) => l && !(keepInitCache && l === INIT_CACHE_PORCELAIN))
    .join("\n");
  if (dirty) throw new AdminError(`apps/keyward has local changes or ignored files (an ignored file can still be read by terraform):\n${dirty}`);
}

// What deploy, preflight and smoke touch outside this module (fakes in the tests).
export type DeployDeps = {
  env: Env;
  repo: string;
  infra: string;
  home: string; // $KEYWARD_HOME: custodians, state.etag
  cwd: () => string;
  need: (cmd: string) => void;
  run: Runner;
  fetch: FetchFn;
  dopplerGet: DopplerGet;
  store: (accessKeyId: string, secretAccessKey: string) => StateStore;
  ttyLine: (prompt: string) => Promise<string>;
  sleep: (ms: number) => Promise<unknown>;
  statusJson: () => Promise<any>;
  smoke: (opts: { pq: boolean; retrySignature?: boolean }) => Promise<void>;
  promote: (opts: { retry: boolean }) => Promise<unknown>;
  signals: SignalSource;
  exit: (code: number) => void;
};

const realpath = (p: string) => {
  try {
    return realpathSync(p);
  } catch {
    return resolve(p);
  }
};

// The checks deploy and preflight share, after the environment checks. Bun reads
// bunfig.toml and .env from the working directory, so it must be the repository root
// (whose tracked files gitPreflight pins) with no .env* file in it.
// preflight (readOnly) deletes nothing: it skips the init-cache removal and tolerates
// exactly that one ignored directory instead.
function localChecks(d: Pick<DeployDeps, "env" | "repo" | "infra" | "cwd" | "run">, { readOnly = false } = {}) {
  if (realpath(d.cwd()) !== realpath(d.repo)) throw new AdminError(`run from the repository root ${d.repo} (the working directory is ${d.cwd()}): Bun reads bunfig.toml and .env from it`);
  const dotenv = readdirSync(d.repo).filter((n) => n.startsWith(".env"));
  if (dotenv.length) throw new AdminError(`refusing: ${dotenv.join(", ")} at the repository root (Bun loads .env files into this process); remove them and run with bun --no-env-file`);
  // deploy removes the init cache first so the ignored-files check sees a clean tree.
  // Any other ignored file (a hand-run tfplan, an errored.tfstate) refuses.
  if (!readOnly) rmSync(join(d.infra, ".terraform"), { recursive: true, force: true });
  const vars = tfvarsFiles(readdirSync(d.infra));
  if (vars.length) throw new AdminError(`refusing: ${vars.join(", ")} in ${d.infra} would override the deploy's variables; remove them`);
  gitPreflight(d.run, d.repo, d.env, { keepInitCache: readOnly, unattended: readOnly });
}

const DEPLOY_TOKEN_HINT = '"$XDG_RUNTIME_DIR/keyward/deploy-token"';

// A token file is read (and later removed) only at its fixed name on the runtime
// tmpfs: a mistyped path to another 0600 file (admin-full.key) is refused before it
// is read, so it is never sent to Cloudflare as a Bearer nor deleted.
export function tokenPath(env: Env, given: string, name: "deploy-token" | "minter-token"): string {
  const rt = env.XDG_RUNTIME_DIR;
  const want = `$XDG_RUNTIME_DIR/keyward/${name}`;
  if (!rt) throw new AdminError(`XDG_RUNTIME_DIR is not set: the ${name} must be ${want}`);
  const expected = join(realpath(rt), "keyward", name);
  let got: string;
  try {
    got = realpathSync(given);
  } catch {
    throw new AdminError(`missing: ${given} (the ${name} must be ${want})`);
  }
  if (got !== expected) throw new AdminError(`refusing ${given}: the ${name} must be ${want} (${expected}); nothing was read`);
  return expected;
}

// A Cloudflare API token: 40 characters of [A-Za-z0-9_-] (longer is accepted).
export const CF_TOKEN_RE = /^[A-Za-z0-9_-]{40,}$/;
function assertTokenShape(v: string, path: string) {
  if (!CF_TOKEN_RE.test(v)) throw new AdminError(`${path} does not hold a Cloudflare API token (40+ characters of A-Z, a-z, 0-9, _ and -): refusing to send it`);
}

// terraform apply runs with SIGHUP ignored (inherited across exec): terraform handles
// only interrupt and TERM, so a closed terminal would otherwise kill it mid-apply
// without persisting the state.
export const APPLY_NOHUP = ["-c", 'trap "" HUP; exec terraform "$@"', "sh"];

// --- deploy's key mode (CTO F2, G1) --------------------------------------------------------
export type KeyMode = "normal" | "rotation";

/**
 * Pick deploy's key mode before the apply. normal: admin-full.key (and admin-lock.key when
 * present) match the committed keys and no .new exists. rotation: both keys are pending
 * (no .old; the current file may be absent) and both .new keys match. Anything else
 * refuses here, so a promote run after the apply cannot refuse on local files.
 */
export async function rotationMode(home: string): Promise<KeyMode> {
  const refuse = (why: string) => new AdminError(`refusing to deploy: ${why}. Nothing was sent`);
  const k = await classifyHome(home);
  const bad = invalidReason(k);
  if (bad !== undefined) throw refuse(bad);
  const moved = skippedMove(k);
  if (moved) throw refuse(skippedMoveRepair(k, moved));
  const news = ROLES.filter((r) => toPromote(k[r]));
  if (news.length === 0) {
    // admin-full.key must match; admin-lock.key may be absent (it may live off this
    // machine), never present and not matching. Either failure gets the repair a missing
    // key names elsewhere (keyRepair): with a rotation in flight, --promote (E1d).
    const failing = ROLES.find((r) => !k[r].verifies && (r === "full" || k[r].hasCur));
    if (failing === undefined) return "normal";
    const c = k[failing];
    throw refuse(`${c.hasCur ? `${c.cur} does not match the committed ADMIN_KEYS.${failing}` : `missing: ${c.cur}`} (${keyRepair(k, failing)})`);
  }
  // CTO RV8: a half-promoted pair is not half a key pair, and deploy does not run it as a rotation.
  if (inFlight(k)) throw refuse(inFlightRepair(k));
  if (news.length === 1) throw refuse(loneNewRepair(k, news[0]));
  const stale = ROLES.filter((r) => !k[r].verifies).map((r) => k[r].neu);
  if (stale.length)
    throw refuse(`${stale.join(" and ")} do not match the committed ADMIN_KEYS: merge the rotation PR and update this checkout to origin/main first, or, if no rotation deploy applied, roll back (README, Rotating the admin keys)`);
  return "rotation";
}

export type AppliedStep = "pq" | "promote" | "smoke";
/**
 * The message of a failure after the apply (the Worker is live), per key mode (CTO RV2).
 * Only keyward's text is sanitized: a refusal is quoted as its JSON line, and any other
 * non-AdminError text is capped; the CLI's own AdminError messages (and their remedies)
 * are quoted whole.
 */
export function appliedMessage(step: AppliedStep, e: unknown, mode: KeyMode): string {
  const what =
    e instanceof AdminRefusal
      ? `keyward refused ${e.json()}`
      : e instanceof AdminError
        ? e.message
        : sanitizeRemote(e instanceof Error ? e.message : typeof e === "object" && e !== null && "message" in e ? e.message : e);
  if (mode === "normal") {
    if (e instanceof PostApplyError) return e.message;
    return `applied, but the post-apply check failed (${what}): the Worker is live; re-run keyward-admin smoke, not deploy`;
  }
  if (step === "pq")
    return `applied, but the post-apply PQ check failed (${e instanceof PostApplyError ? e.detail : what}): the Worker is live and accepts only the new keys; run ${PROMOTE_CMD} now (it needs no PQ check), then investigate the PQ path before keyward-admin smoke`;
  // smoke runs only after promote succeeded: the keys are in place, so only smoke is left.
  if (step === "smoke") return `applied, promoted, but smoke failed (${what}): the Worker is live and the new keys are in place; re-run keyward-admin smoke (not ${PROMOTE_CMD}, not deploy)`;
  return `applied, but ${step} failed (${what}): the Worker is live; run ${PROMOTE_CMD}, then keyward-admin smoke`;
}
const ROTATION_APPLY_NOTE = `; this is a rotation deploy: once the apply has succeeded, run ${PROMOTE_CMD} before smoke`;
// CTO RV3: a signal held during a rotation apply stops the deploy before its promote.
const DEFER_MSG: Record<KeyMode, string> = {
  normal: "terraform apply succeeded and its state was re-pinned before exiting",
  rotation: `terraform apply succeeded and its state was re-pinned before exiting; the Worker accepts only the new keys: run ${PROMOTE_CMD} now, then keyward-admin smoke`,
};

// The deploy sequence: environment checks, local and git checks, the token read, the
// account tripwire, token verify, custody audit, PQ check, state guard, then
// init/plan/confirm/state re-check/apply/re-pin, then the post-apply PQ check and smoke.
// The token files it read are removed on every exit path (Ctrl-C included).
export async function deployCore(f: Record<string, string | true>, d: DeployDeps): Promise<void> {
  refuseInterceptionEnv(d.env);
  assertOriginPinned(d.env);
  for (const c of ["terraform", "doppler", "git", "bash", "jq", "curl"]) d.need(c);
  if (!adminKeysCommitted()) throw new AdminError("ADMIN_KEYS in config.js are null: run keygen and merge the public keys first");
  // The per-deploy token lives on the runtime tmpfs; there is deliberately no default
  // path (an older write token for another account may still sit in $KEYWARD_HOME).
  const deployGiven = d.env.KEYWARD_DEPLOY_TOKEN_FILE;
  if (!deployGiven) throw new AdminError(`KEYWARD_DEPLOY_TOKEN_FILE is not set: point it at the per-deploy token the mint wrote, ${DEPLOY_TOKEN_HINT}`);
  const deployFile = tokenPath(d.env, deployGiven, "deploy-token");
  const minterGiven = flagStr(f, "minter-token-file");
  const minterFile = minterGiven === undefined ? null : tokenPath(d.env, minterGiven, "minter-token");
  const acceptEtag = flagStr(f, "accept-state-etag");
  localChecks(d);
  // Before any token is read: the key mode decides what runs after the apply.
  const mode = await rotationMode(d.home);
  if (mode === "rotation") console.error("rotation mode: deploy will promote admin-full.key.new and admin-lock.key.new after the apply");

  let planDir: string | null = null;
  let auditHome: string | null = null;
  // Only a file that was read is removed.
  const read = new Set<string>();
  const readToken = (path: string) => {
    const v = readSecretFile(path);
    read.add(path);
    assertTokenShape(v, path);
    return v;
  };
  const cleanup = () => {
    if (planDir) rmSync(planDir, { recursive: true, force: true });
    if (auditHome) rmSync(auditHome, { recursive: true, force: true });
    for (const path of read) rmSync(path, { force: true });
  };
  let applied = false;
  await withSignalCleanup(
    cleanup,
    "plan and token files removed, nothing applied by this CLI",
    async (defer) => {
      const deployToken = readToken(deployFile);
      const minterToken = minterFile ? readToken(minterFile) : null;
      const account = resolveDeployAccount(d.dopplerGet);
      const allow = [await cfVerify(d.fetch, deployToken, account)];
      if (minterToken) allow.push(await cfVerify(d.fetch, minterToken, account));

      console.error("== custody audit");
      // A fresh, empty 0700 HOME: the audit's jq must not auto-load ~/.jq definitions
      // (they could redefine the filters that decide exit 1 vs 0).
      auditHome = mkdtempSync(join(tmpdir(), "keyward-audit-"));
      chmodSync(auditHome, 0o700);
      const audit = d.run("bash", [join(HERE, "keyward-custody-audit.sh")], {
        env: {
          PATH: d.env.PATH ?? "",
          HOME: auditHome,
          CF_AUDIT_TOKEN: deployToken,
          CF_ACCOUNT_ID: account,
          KEYWARD_ALLOW_TOKEN_IDS: allow.join(" "),
          KEYWARD_CUSTODIANS_FILE: join(d.home, "custodians"),
        },
      });
      rmSync(auditHome, { recursive: true, force: true });
      auditHome = null;
      // A signal-killed audit reports status 1 from run(): test the signal first, never read it as flagged holders.
      if (audit.signal) throw new AdminError(auditUnmeasured(`killed by ${audit.signal}`));
      if (audit.status === 1) throw new AdminError(AUDIT_FLAGGED);
      if (audit.status === 78) throw new AdminError("custody audit exit 78: it refused to run with shell tracing on while holding the token; run it without -x or SHELLOPTS=xtrace");
      if (audit.status !== 0) throw new AdminError(auditUnmeasured(`exit ${audit.status}`, audit.status === 127 ? AUDIT_127_CAUSE : ""));

      const creds = stateCreds(d.dopplerGet);
      const dopplerTokenTf = d.dopplerGet("soleur-infra-privileged", "prd", "DOPPLER_TOKEN_TF");

      console.error("== post-quantum key exchange");
      await pqPreflight(d.fetch, d.run, d.env);
      console.error("== state guard");
      const store = d.store(creds.accessKeyId, creds.secretAccessKey);
      const pinPath = join(d.home, "state.etag");
      const pendingPath = pendingPathFor(pinPath);
      const guard = await stateGuard(store, readPin(pinPath), acceptEtag, readPin(pendingPath), pinPath);
      if (guard.accepted) {
        writePin(pinPath, guard.pin as string);
        rmSync(pendingPath, { force: true });
        console.error(`== state pin accepted: ${describeHead(guard.live)}`);
      }

      // The plan file holds every TF_VAR in cleartext (the deploy token included):
      // it lives in a 0700 dir outside the repo and is removed on every exit path.
      planDir = mkdtempSync(join(tmpdir(), "keyward-plan-"));
      chmodSync(planDir, 0o700);
      if (resolve(planDir).startsWith(`${d.repo}/`)) throw new AdminError(`TMPDIR resolves inside the repository (${planDir}); unset it`);
      const plan = join(planDir, "tfplan");
      // An explicit, minimal environment: no Doppler-wide injection, no CLI config
      // (~/.terraformrc), no ~/.aws config (HOME is the private plan dir), so nothing
      // planted in a config can stand in for the deploy token, the backend or the
      // providers. The account is the root's pinned local.
      const env: Record<string, string> = {
        PATH: d.env.PATH ?? "",
        HOME: planDir,
        TF_CLI_CONFIG_FILE: "/dev/null",
        AWS_CONFIG_FILE: "/dev/null",
        AWS_SHARED_CREDENTIALS_FILE: "/dev/null",
        TF_IN_AUTOMATION: "1",
        TF_INPUT: "0",
        AWS_ACCESS_KEY_ID: creds.accessKeyId,
        AWS_SECRET_ACCESS_KEY: creds.secretAccessKey,
        TF_VAR_doppler_token_tf: dopplerTokenTf,
        TF_VAR_keyward_cf_deploy_token: deployToken,
      };
      if (minterToken) env.TF_VAR_keyward_cf_minter_token = minterToken;
      const tf = (args: string[], capture = false) => d.run("terraform", args, { env, cwd: d.infra, capture });
      if (tf(["init", "-input=false"]).status !== 0) throw new AdminError("terraform init failed");
      const p = tf(["plan", "-input=false", "-detailed-exitcode", "-out", plan]);
      if (p.status === 0) {
        console.error("== no changes");
        return;
      }
      if (p.status !== 2) throw new AdminError("terraform plan failed");
      const js = tf(["show", "-json", plan], true);
      if (js.status !== 0) throw new AdminError("terraform show -json failed: cannot check the plan");
      let parsed: any;
      try {
        parsed = JSON.parse(js.stdout);
      } catch {
        throw new AdminError("terraform show -json printed no JSON: cannot check the plan");
      }
      const why = planRefusal(parsed);
      if (why) throw new AdminError(`refusing this plan: ${why}`);
      // terraform show renders sensitive values as (sensitive value); print only that form.
      if (tf(["show", "-no-color", plan]).status !== 0) throw new AdminError("terraform show failed: refusing to apply a plan you have not seen");
      if ((await d.ttyLine('Type "deploy keyward" to apply this plan: ')) !== "deploy keyward") throw new AdminError("not confirmed; nothing applied");
      await recheckState(store, guard.pin);
      const apply = () => d.run("sh", [...APPLY_NOHUP, "apply", "-input=false", plan], { env, cwd: d.infra }).status;
      const applyStep = async () => {
        try {
          return await applyWithRepin(apply, store, pinPath, guard.pin, d.infra, { sleep: d.sleep });
        } catch (e: any) {
          if (mode === "rotation" && e instanceof AdminError) throw new AdminError(`${e.message}${ROTATION_APPLY_NOTE}`);
          throw e;
        }
      };
      await defer(applyStep, DEFER_MSG[mode]);
      applied = true;
    },
    { signals: d.signals, exit: d.exit },
  );
  const rotation = mode === "rotation";
  if (!applied && !rotation) return d.smoke({ pq: true });
  // The Worker is live from here (in rotation mode with no changes, a previous run applied):
  // anything that fails says "applied, " first. Rotation mode promotes before smoke, and
  // smoke retries a signature 401 (an edge may still answer with the old version).
  const step = async (s: AppliedStep, fn: () => Promise<unknown>) => {
    try {
      await fn();
    } catch (e) {
      throw new AdminError(appliedMessage(s, e, mode));
    }
  };
  if (applied) await step("pq", () => pqPostApply(d.run, d.sleep, d.env));
  if (rotation) await step("promote", () => d.promote({ retry: true }));
  // After the apply, pqPostApply was the PQ check; a no-change re-run measures it in smoke.
  await step("smoke", () => d.smoke({ pq: !applied, retrySignature: rotation }));
}

type Verdict = "pass" | "refused" | "unmeasured" | "skipped";
type Check = { status: Verdict; reason?: string; [k: string]: unknown };
const WORST: Record<Verdict, number> = { skipped: 0, pass: 0, unmeasured: 1, refused: 2 };

// D7/E2 (#13822): the deploy's own checks, without a terminal, a keyward key or a token
// file, and deleting nothing: the cwd/.env, tfvars and git checks (the init cache is left
// in place), the account tripwire, the PQ check, and the state guard (never --accept).
// The state guard reads the bucket-scoped read-only R2 state credentials
// (AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY) from Doppler soleur/prd_terraform with the
// caller's own Doppler identity (never soleur-infra-privileged/prd).
// The environment checks come first and stop everything; git, account and pq stop at
// the first that does not pass; the read-only state step always runs, so its ETag is
// reported even when the checkout is behind main. One JSON line
// {preflight,env,git,account,pq,state} on stdout; the worst verdict wins:
// exit 1 refused, else 2 could not measure (a missing tool included), else 0.
export async function preflightCore(d: Pick<DeployDeps, "env" | "repo" | "infra" | "home" | "cwd" | "run" | "fetch" | "dopplerGet" | "store">) {
  const report: { preflight: Verdict; env: Check; git: Check; account: Check; pq: Check; state: Check } = {
    preflight: "pass",
    env: { status: "pass" },
    git: { status: "skipped" },
    account: { status: "skipped" },
    pq: { status: "skipped" },
    state: { status: "skipped", etag: null, lastModified: null },
  };
  const verdict = (status: Verdict) => {
    if (WORST[status] > WORST[report.preflight]) report.preflight = status;
  };
  const codeOf = () => (report.preflight === "refused" ? 1 : report.preflight === "unmeasured" ? 2 : 0);
  // The environment checks come first, before anything is read or sent.
  try {
    refuseInterceptionEnv(d.env);
    assertOriginPinned(d.env);
  } catch (e: any) {
    report.env = { status: "refused", reason: e?.message ?? String(e) };
    verdict("refused");
    return { code: codeOf(), report };
  }
  const step = async (key: "git" | "account" | "pq" | "state", fn: () => unknown): Promise<boolean> => {
    try {
      report[key] = { ...report[key], status: "pass", ...((await fn()) as object) };
      return true;
    } catch (e: any) {
      // A missing tool (SpawnFailed) or any non-AdminError is "could not measure".
      const status = e instanceof AdminError && !(e instanceof Unmeasured) ? "refused" : "unmeasured";
      // A refused state step reports the live ETag as liveEtag, never as etag: it is the
      // ETag under suspicion, so it can never be mistaken for an off-machine record.
      const live: StateHead | null = e instanceof StateRefused ? e.live : null;
      report[key] = { ...report[key], status, reason: e?.message ?? String(e), ...(key === "state" && live ? { liveEtag: live.etag, liveLastModified: live.lastModified } : {}) };
      verdict(status);
      return false;
    }
  };
  (await step("git", () => localChecks(d, { readOnly: true }))) &&
    (await step("account", () => ({ id: resolveDeployAccount(d.dopplerGet) }))) &&
    (await step("pq", async () => (await pqPreflight(d.fetch, d.run, d.env), { kex: PQ_KEX })));
  await step("state", async () => {
    const creds = preflightStateCreds(d.dopplerGet);
    const pinPath = join(d.home, "state.etag");
    const g = await stateGuard(d.store(creds.accessKeyId, creds.secretAccessKey), readPin(pinPath), undefined, readPin(pendingPathFor(pinPath)), pinPath);
    return { pinned: g.pin !== null, etag: g.live?.etag ?? null, lastModified: g.live?.lastModified ?? null };
  });
  return { code: codeOf(), report };
}

// smoke: the PQ check (unless deploy just ran it), /health, one unsigned probe, signed status.
export async function smokeCore(
  d: Pick<DeployDeps, "env" | "need" | "run" | "fetch" | "sleep" | "statusJson">,
  { pq = true, retrySignature: retrySig = false }: { pq?: boolean; retrySignature?: boolean } = {},
): Promise<void> {
  const statusJson = () => retrySignature(d.statusJson, d.sleep, retrySig);
  refuseInterceptionEnv(d.env);
  assertOriginPinned(d.env);
  d.need("curl");
  if (pq) await pqPreflight(d.fetch, d.run, d.env);
  console.error("== smoke: the unsigned status probe below is refused by design and emits ONE keyward refusal event (reason=signature), so ONE refusal page arrives. That page is this smoke test.");
  const healthText = await (await d.fetch(`${ORIGIN}/health`, { signal: AbortSignal.timeout(20000) })).text();
  let h: unknown;
  try {
    h = JSON.parse(healthText);
  } catch {
    throw new AdminError(`/health returned non-JSON: ${sanitizeRemote(healthText)}`);
  }
  const health = h !== null && typeof h === "object" ? (h as { status?: unknown }).status : undefined;
  // Capped: an AdminError message is quoted whole (appliedMessage), and keyward chose this body.
  if (health !== "ok") throw new AdminError(`/health: ${cappedRemoteJson(h)}`);
  const before = await statusJson();
  const c0 = before?.telemetry_failures?.count;
  if (!Number.isInteger(c0)) throw new AdminError("status has no telemetry_failures.count");
  const unsigned = await d.fetch(`${ORIGIN}/v1/admin/status`, { method: "POST", body: JSON.stringify({ nonce: "smoke-unsigned-000", not_after: 0 }), signal: AbortSignal.timeout(20000) });
  if (unsigned.status !== 401) throw new AdminError(`unsigned status returned ${unsigned.status}, expected 401`);
  await d.sleep(5000);
  const st = await statusJson();
  const c1 = st?.telemetry_failures?.count;
  if (!Number.isInteger(c1)) throw new AdminError("status has no telemetry_failures.count");
  if (c1 > c0) throw new AdminError(`telemetry_failures.count rose ${c0} -> ${c1}: keyward could not deliver the refusal event to Sentry`);
  console.log(JSON.stringify({ health, unsigned_status: unsigned.status, labels: Array.isArray(st.labels) ? st.labels.length : 0, locked: Boolean(st.global_lock) }));
  console.error(`== ok. Check the deploy watcher now instead of waiting for the hour: ${WATCH_TRIGGER}`);
}

export function realPromoteDeps(): PromoteDeps {
  return {
    home: keywardHome(),
    env: process.env,
    execArgv: process.execArgv,
    signedStatus: async (keyPath) => send(await adminRequest("status", {}, await loadPrivateKey(keyPath))),
    sleep: (ms) => Bun.sleep(ms),
    err: (s) => process.stderr.write(s),
  };
}

export function realDeps(): DeployDeps {
  const d: DeployDeps = {
    env: process.env,
    repo: REPO,
    infra: INFRA,
    home: keywardHome(),
    cwd: () => process.cwd(),
    need,
    run,
    fetch: (url, init) => fetch(url, init),
    dopplerGet,
    store: (a, s) => r2StateStore(a, s),
    ttyLine: (p) => ttyLine(p),
    sleep: (ms) => Bun.sleep(ms),
    statusJson,
    smoke: (o) => smokeCore(d, o),
    promote: (o) => promoteCore({ ...realPromoteDeps(), home: d.home, env: d.env, sleep: d.sleep }, o),
    signals: process,
    exit: (code) => process.exit(code),
  };
  return d;
}

export const HELP = `usage: keyward-admin <command> [flags]

commands:
  keygen                       full key, lock-only key and age identity into $KEYWARD_HOME
  rotate-admin-keys [--promote]
                               writes admin-full.key.new and admin-lock.key.new (never the
                               age identity) and prints their public keys for a config.js PR
                               once you type "stored" (attended; --promote asks nothing).
                               Merge the PR, then deploy:
                               when both .new keys match the committed keys, deploy runs in
                               rotation mode and promotes them itself right after the apply.
                               --promote is the resume step after a deploy that printed
                               "applied, but ... run ${PROMOTE_CMD}", or after a
                               rotation deploy that was interrupted or whose output you
                               did not see: it checks both .new keys against config.js
                               and one status signed with admin-full.key.new, then moves
                               each key to *.key.old and the .new key into its place
  window --label L [--minutes N] (--pin-ipv4 A | --no-pin) [--expect-kek] [--discard-unacked-recovery]
                               open an enrollment window (attended: type the label).
                               --no-pin only for the rehearsal label; --discard-unacked-recovery
                               lets the next enroll replace an R that was never acknowledged.
                               Then it reads the window back with status and exits 1 (stdout
                               empty) unless keyward recorded exactly these settings
  lock [--lock-key] [--reason TEXT]
                               global lock (non-interactive); without --lock-key it
                               signs with admin-full.key
  arm                          lift the global lock (attended: type "arm")
  status                       signed status as JSON (non-interactive, operator-only:
                               it signs with admin-full.key)
  ack-recovery --label L --expect-r-sha256 H --expect-age-r-sha256 A
                               age identity on stdin. H and A come from the host's
                               keyward_enroll line of the newest replace run, never from
                               keyward_escrow or status. Refuses unless keyward's r_sha256,
                               the sha256 of keyward's age_r and the decrypted R all match;
                               then shows R as base64 (${R_BYTES} raw bytes) once and asks
                               you to paste it back before acknowledging (attended)
  reset-label --label L --expect-kek-version <N|none> [--reason TEXT]
                               delete the label's KEK, revoke its enrolled host key and IP
                               pin, and close any open window (attended: type "reset <L>").
                               Preserves recovery R and release_log; allowed while globally
                               locked. Pass N from status, or "none" for an orphan/corrupt
                               KEK. --reason is sent verbatim to Sentry (90-day retention;
                               no PII or secrets). Reads status back and exits 1 (stdout
                               empty) unless has_kek is false and host state is cleared
  preflight                    deploy's own checks, with no terminal, deleting nothing,
                               and reading no keyward key or token file: the environment,
                               cwd and .env, tfvars, git (HEAD is origin/main, no changed
                               tracked file), the Doppler account tripwire, the
                               X25519MLKEM768 key exchange, and the state guard (no
                               accept), which always runs. The state guard reads the
                               bucket-scoped read-only R2 state credentials (AWS_ACCESS_KEY_ID,
                               AWS_SECRET_ACCESS_KEY) from Doppler soleur/prd_terraform
                               with the caller's own Doppler identity (never
                               soleur-infra-privileged/prd). Prints one JSON line
                               {preflight,env,git,account,pq,state}, each check
                               {status,reason?}, state also {pinned,etag,lastModified}
                               (a refused state step reports the live ETag as
                               liveEtag, never as etag: it is not a record);
                               exit 1 if any check refused, else 2 if any could not be
                               measured (a missing tool included), else 0
  deploy [--minter-token-file F] [--accept-state-etag E]
                               attended terraform apply of apps/keyward/infra on the
                               dedicated Cloudflare account, then smoke (in rotation mode:
                               promote, then smoke). Run it from the
                               repository root as
                                 KEYWARD_DEPLOY_TOKEN_FILE="$XDG_RUNTIME_DIR/keyward/deploy-token" \\
                                   bun --no-env-file apps/keyward/bin/keyward-admin.ts deploy
                               KEYWARD_DEPLOY_TOKEN_FILE and --minter-token-file must be
                               exactly $XDG_RUNTIME_DIR/keyward/deploy-token and
                               .../minter-token (it removes the token files it read).
                               Refuses unless the
                               TLS key exchange to ORIGIN is X25519MLKEM768 (no proxy, CA
                               or TLS override variables may be set) and the state is
                               absent or matches this machine's pin
                               ($KEYWARD_HOME/state.etag, rewritten and printed after
                               every apply). --accept-state-etag E re-pins a lost pin,
                               or a pending one a failed apply recorded, only if E
                               equals the live state ETag. A pin this machine can no
                               longer vouch for: compare the live ETag with your
                               off-machine record, rm the pin (and .pending), then
                               --accept-state-etag E
  smoke                        PQ key-exchange check, /health, one unsigned probe (one
                               refusal page by design), signed status; prints a JSON
                               summary line

Every command refuses a KEYWARD_URL other than ORIGIN.

Agent-safe: lock --lock-key (it signs with admin-lock.key, which can do nothing but
lock; only after a 401 signature refusal does it also read admin-full.key and any .new
file, signing and verifying a fixed message locally and sending nothing, for the
rotation hint) and preflight (it reads no keyward key or token file; it reads the
bucket-scoped read-only R2 state keys from Doppler soleur/prd_terraform as the caller). Every other command uses
admin-full.key, the deploy token or the age identity, so it is
operator-only (ADR-341 D3): status too, though it is non-interactive, and
rotate-admin-keys, which writes admin keys. Every other command that changes state
(window, arm, ack-recovery, reset-label, deploy, and rotate-admin-keys without --promote) needs a
typed answer on the terminal and fails closed without one.

exit codes:
  0   done
  1   error (network, local check, or a non-refusal HTTP answer); after an apply
      the message starts "applied, " (the Worker is live: re-run smoke, not deploy;
      after a rotation deploy: ${PROMOTE_CMD} first, then smoke, unless the
      message says it promoted)
  2   preflight only: could not measure
  3   keyward refused: the first stderr line is {"error":"refused","status":N,"reason":"..."};
      a "keyward-admin: <hint>" line may follow
  64  bad command line`;

// tty: the typed-answer reader for window, arm, ack-recovery's paste-back and reset-label (a seam:
// tests answer without a terminal).
export async function main(argv: string[], { tty = ttyLine }: { tty?: TtyLine } = {}): Promise<number> {
  const { cmd, flags } = parseArgs(argv);
  if (cmd === "help") {
    console.log(HELP);
    return 0;
  }
  if (cmd === "preflight") {
    const { code, report } = await preflightCore(realDeps());
    console.log(JSON.stringify(report));
    return code;
  }
  if (cmd !== "keygen") baseUrl(); // refuse a KEYWARD_URL other than ORIGIN before touching any key
  switch (cmd) {
    case "keygen":
      await keygen();
      break;
    case "rotate-admin-keys":
      process.umask(0o077);
      if (flags.promote === true) await promoteCore(realPromoteDeps());
      else await rotateCore({ home: keywardHome(), ask: (q) => ttyLine(q), out: (s) => console.log(s), err: (s) => process.stderr.write(s) });
      break;
    case "window":
      await windowCmd(flags, tty);
      break;
    case "lock":
      await lockCmd(flags, tty);
      break;
    case "arm":
      await armCmd(tty);
      break;
    case "status":
      console.log(remoteJson(await withRotationHint(statusJson()), 2));
      break;
    case "ack-recovery":
      await ackRecovery(flags, tty);
      break;
    case "reset-label":
      await resetLabelCmd(flags, tty);
      break;
    case "deploy":
      process.umask(0o077);
      await deployCore(flags, realDeps());
      break;
    case "smoke":
      await withRotationHint(smokeCore(realDeps())); // deploy's own smoke is not wrapped: appliedMessage names the step
      break;
  }
  return 0;
}

export function exitCodeFor(e: unknown): number {
  if (e instanceof AdminRefusal) return 3;
  if (e instanceof UsageError) return 64;
  return 1;
}

// What the CLI prints on stderr for an error main threw: a refusal is its JSON line
// (and withRotationHint's hint on the next line), a usage error adds HELP.
export function formatFatal(e: unknown): string {
  if (e instanceof AdminRefusal) return e.hint ? `${e.json()}\nkeyward-admin: ${e.hint}` : e.json();
  if (e instanceof UsageError) return `keyward-admin: ${e.message}\n\n${HELP}`;
  return `keyward-admin: ${e instanceof AdminError ? e.message : e instanceof Error ? (e.stack ?? e.message) : String(e)}`;
}

if (import.meta.main) {
  main(process.argv.slice(2)).then(
    (rc) => process.exit(rc),
    (e) => {
      console.error(formatFatal(e));
      process.exit(exitCodeFor(e));
    },
  );
}
