/**
 * Runner configuration (ADR-352 D2, D8, F14, F22, T17(c)). Two files are read, both written on
 * the host and bind-mounted read-only into the container (`factory-runner.service`):
 *
 * - the non-secret settings file (`/run/config/runner`, from cloud-init via `bootstrap.sh`):
 *   `FACTORY_RUNNER_LISTEN_HOST`, `FACTORY_RUNNER_PORT`, `WORKER_ORIGIN`,
 *   `FACTORY_RUNNER_STATE_DIR`, `FACTORY_RUNNER_WORKSPACE_ROOT`, `FACTORY_RUNNER_SECRETS_FILE`;
 * - the secrets file it names (`/run/secrets/runner`, from `secrets-fetch.sh`):
 *   `FACTORY_RUNNER_DISPATCH_HMAC_SECRET` and `CALLBACK_HMAC_SECRET`.
 *
 * No setting is read from the process environment, and no secret is ever on argv.
 *
 * Refused: a listen host outside {`127.0.0.1`, `0.0.0.0`} (F14), a `WORKER_ORIGIN` whose host is
 * not the one allowlisted host (F22), a secret under 32 bytes, two equal secrets, a relative or
 * dot-segment path. A secrets file that is absent is not a refusal: the runner still starts,
 * `/health` reports `secrets: missing` and every route answers `503 state_store_unavailable`.
 * A missing state-dir mount sentinel is not a config refusal either: `state-mount.ts` turns it
 * into the D8 `state_store_unavailable` answer, so the process stays up and observable.
 */

import {
  MIN_RUNNER_SECRET_BYTES,
  isAllowedWorkerOrigin,
} from "../../factory-orchestrator/contract/runner-wire.ts";
import { UTF8_ENCODER } from "../../factory-orchestrator/contract/bytes.ts";

/** Listen hosts the server may bind (F14): the container namespace or local tests. */
export const ALLOWED_LISTEN_HOSTS = ["127.0.0.1", "0.0.0.0"] as const;

/** One member of {@link ALLOWED_LISTEN_HOSTS}. */
export type ListenHost = (typeof ALLOWED_LISTEN_HOSTS)[number];

/** Default location of the non-secret settings file inside the container. */
export const DEFAULT_CONFIG_FILE = "/run/config/runner";

/** Name of the LUKS mount sentinel inside the state dir (`/var/lib/factory-runner/.luks-mapper`). */
export const MOUNT_SENTINEL_NAME = ".luks-mapper";

/** File name of the SQLite store inside the state dir. */
export const STORE_FILE_NAME = "runner.sqlite";

/** Non-secret settings. */
export interface RunnerSettings {
  readonly listenHost: ListenHost;
  readonly port: number;
  readonly workerOrigin: string;
  readonly stateDir: string;
  readonly workspaceRoot: string;
  readonly secretsFile: string;
}

/** The two HMAC secrets. */
export interface RunnerSecrets {
  /** Verifies Worker requests and signs responses (`FACTORY_RUNNER_DISPATCH_HMAC_SECRET`). */
  readonly dispatchSecret: string;
  /** Signs stage callbacks (`CALLBACK_HMAC_SECRET`). */
  readonly callbackSecret: string;
}

/** Why configuration was refused (names a setting, never a value). */
export type ConfigRefusal =
  | "settings_malformed"
  | "listen_host_not_allowed"
  | "port_invalid"
  | "worker_origin_not_allowed"
  | "path_invalid"
  | "secrets_malformed"
  | "secret_missing"
  | "secret_too_short"
  | "secrets_equal";

/** Result of a config parse. */
export type ConfigResult<T> = { readonly ok: true; readonly value: T } | { readonly ok: false; readonly reason: ConfigRefusal };

const KEY_RE = /^[A-Z][A-Z0-9_]{0,63}$/;

/**
 * Parses `NAME=value` lines. Blank lines and `#` comments are skipped; the value is taken
 * verbatim (no quotes, no trimming of the value). A duplicate name or a malformed line fails.
 *
 * @param text - The file contents.
 * @returns The map, or `null` when a line is malformed or a name repeats.
 */
export function parseKeyValueText(text: string): ReadonlyMap<string, string> | null {
  const out = new Map<string, string>();
  for (const rawLine of text.split("\n")) {
    const line = rawLine.endsWith("\r") ? rawLine.slice(0, -1) : rawLine;
    if (line.length === 0 || line.startsWith("#")) continue;
    const eq = line.indexOf("=");
    if (eq <= 0) return null;
    const key = line.slice(0, eq);
    if (!KEY_RE.test(key) || out.has(key)) return null;
    out.set(key, line.slice(eq + 1));
  }
  return out;
}

function isAbsoluteCleanPath(path: string): boolean {
  return (
    path.startsWith("/") &&
    path.length > 1 &&
    !path.split("/").some((seg) => seg === ".." || seg === ".") &&
    !/[\x00-\x1f]/.test(path)
  );
}

/**
 * Parses and validates the non-secret settings file.
 *
 * @param text - Contents of the settings file.
 * @returns The settings, or the refusal reason.
 */
export function parseSettings(text: string): ConfigResult<RunnerSettings> {
  const kv = parseKeyValueText(text);
  if (kv === null) return { ok: false, reason: "settings_malformed" };
  const listenHost = kv.get("FACTORY_RUNNER_LISTEN_HOST") ?? "";
  const hosts: ReadonlyArray<string> = ALLOWED_LISTEN_HOSTS;
  if (!hosts.includes(listenHost)) return { ok: false, reason: "listen_host_not_allowed" };
  const portText = kv.get("FACTORY_RUNNER_PORT") ?? "";
  const port = /^[1-9]\d{0,4}$/.test(portText) ? Number(portText) : Number.NaN;
  if (!Number.isInteger(port) || port < 1 || port > 65_535) return { ok: false, reason: "port_invalid" };
  const workerOrigin = kv.get("WORKER_ORIGIN") ?? "";
  if (!isAllowedWorkerOrigin(workerOrigin)) return { ok: false, reason: "worker_origin_not_allowed" };
  const stateDir = kv.get("FACTORY_RUNNER_STATE_DIR") ?? "";
  const workspaceRoot = kv.get("FACTORY_RUNNER_WORKSPACE_ROOT") ?? "";
  const secretsFile = kv.get("FACTORY_RUNNER_SECRETS_FILE") ?? "";
  if (!isAbsoluteCleanPath(stateDir) || !isAbsoluteCleanPath(workspaceRoot) || !isAbsoluteCleanPath(secretsFile)) {
    return { ok: false, reason: "path_invalid" };
  }
  const listen: ListenHost = listenHost === "0.0.0.0" ? "0.0.0.0" : "127.0.0.1";
  return {
    ok: true,
    value: {
      listenHost: listen,
      port,
      workerOrigin: new URL(workerOrigin).origin,
      stateDir,
      workspaceRoot,
      secretsFile,
    },
  };
}

/**
 * Parses and validates the secrets file (T17(c)): both secrets present, each at least
 * {@link MIN_RUNNER_SECRET_BYTES} UTF-8 bytes, equal to its own trim, and different from the
 * other. Refusal reasons name the rule, never the value.
 *
 * @param text - Contents of the secrets file.
 * @returns The secrets, or the refusal reason.
 */
export function parseSecrets(text: string): ConfigResult<RunnerSecrets> {
  const kv = parseKeyValueText(text);
  if (kv === null) return { ok: false, reason: "secrets_malformed" };
  const dispatchSecret = kv.get("FACTORY_RUNNER_DISPATCH_HMAC_SECRET");
  const callbackSecret = kv.get("CALLBACK_HMAC_SECRET");
  if (dispatchSecret === undefined || callbackSecret === undefined) return { ok: false, reason: "secret_missing" };
  for (const secret of [dispatchSecret, callbackSecret]) {
    if (secret !== secret.trim() || UTF8_ENCODER.encode(secret).byteLength < MIN_RUNNER_SECRET_BYTES) {
      return { ok: false, reason: "secret_too_short" };
    }
  }
  if (dispatchSecret === callbackSecret) return { ok: false, reason: "secrets_equal" };
  return { ok: true, value: { dispatchSecret, callbackSecret } };
}

/**
 * Reads the command line for a `--config=<path>` override (local runs and the Node 24 test
 * leg); the unit passes none, so production reads {@link DEFAULT_CONFIG_FILE}.
 *
 * @param argv - `process.argv.slice(2)`.
 * @returns The settings file path.
 */
export function configPathFromArgv(argv: ReadonlyArray<string>): string {
  for (const arg of argv) {
    if (arg.startsWith("--config=")) return arg.slice("--config=".length);
  }
  return DEFAULT_CONFIG_FILE;
}
