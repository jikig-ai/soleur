/**
 * Process entry point: `node apps/factory-runner/src/main.ts` (run by `factory-runner.service`
 * inside the digest-pinned node:24 base, source mounted read-only).
 *
 * Reads the non-secret settings file (default `/run/config/runner`, `--config=<path>` for local
 * runs) and the secrets file it names, refuses an invalid configuration with one `fatal` line
 * and exit 1, then starts the runner (recovery before `listen()`). `unhandledRejection` and
 * `uncaughtException` log only `event` and `reason` (the error's `name`) and exit 1, so a crash
 * never writes a raw stack. SIGTERM and SIGINT run the ordered shutdown, then exit 0.
 */

import { readFileSync } from "node:fs";

import { configPathFromArgv, parseSecrets, parseSettings, type RunnerSecrets } from "./config.ts";
import { createLogger, stdoutSink } from "./log.ts";
import { Runner } from "./server.ts";

const log = createLogger({ sink: stdoutSink, strict: false });

function fatal(reason: string): never {
  log({ event: "fatal", reason });
  process.exit(1);
}

process.on("unhandledRejection", (err: unknown) => {
  fatal(err instanceof Error ? err.name : "unhandled_rejection");
});
process.on("uncaughtException", (err: unknown) => {
  fatal(err instanceof Error ? err.name : "uncaught_exception");
});

function readText(path: string): string | null {
  try {
    return readFileSync(path, "utf8");
  } catch {
    return null;
  }
}

const settingsText = readText(configPathFromArgv(process.argv.slice(2)));
if (settingsText === null) fatal("config_unreadable");
const settings = parseSettings(settingsText);
if (!settings.ok) fatal(`config_${settings.reason}`);

const secretsText = readText(settings.value.secretsFile);
let secrets: RunnerSecrets | null = null;
if (secretsText !== null) {
  const parsed = parseSecrets(secretsText);
  if (!parsed.ok) fatal(`config_${parsed.reason}`);
  secrets = parsed.value;
}

const runner = new Runner({ settings: settings.value, secrets, log });
await runner.start();

let stopping = false;
const stop = (): void => {
  if (stopping) return;
  stopping = true;
  void runner
    .shutdown()
    .then(() => process.exit(0))
    .catch((err: unknown) => fatal(err instanceof Error ? err.name : "shutdown_failed"));
};
process.on("SIGTERM", stop);
process.on("SIGINT", stop);
