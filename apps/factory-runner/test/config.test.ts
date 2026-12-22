import "./no-network.ts";

import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";

import { ALLOWED_WORKER_ORIGIN_HOSTS } from "../../factory-orchestrator/contract/runner-wire.ts";
import { DEFAULT_CONFIG_FILE, configPathFromArgv, parseKeyValueText, parseSecrets, parseSettings } from "../src/config.ts";
import { CALLBACK_SECRET, DISPATCH_SECRET, WORKER_ORIGIN } from "./helpers.ts";

function settingsText(overrides: Record<string, string | undefined> = {}): string {
  const base: Record<string, string | undefined> = {
    FACTORY_RUNNER_LISTEN_HOST: "0.0.0.0",
    FACTORY_RUNNER_PORT: "8787",
    WORKER_ORIGIN,
    FACTORY_RUNNER_STATE_DIR: "/var/lib/factory-runner",
    FACTORY_RUNNER_WORKSPACE_ROOT: "/workspaces",
    FACTORY_RUNNER_SECRETS_FILE: "/run/secrets/runner",
    ...overrides,
  };
  return Object.entries(base)
    .filter(([, v]) => v !== undefined)
    .map(([k, v]) => `${k}=${v}`)
    .join("\n");
}

describe("settings (F14, F22)", () => {
  test("the bootstrap-shaped settings file parses", () => {
    const r = parseSettings(`${settingsText()}\n`);
    expect(r).toEqual({
      ok: true,
      value: {
        listenHost: "0.0.0.0",
        port: 8787,
        workerOrigin: WORKER_ORIGIN,
        stateDir: "/var/lib/factory-runner",
        workspaceRoot: "/workspaces",
        secretsFile: "/run/secrets/runner",
      },
    });
  });

  test("the host bootstrap writes exactly the keys this parser reads", () => {
    const bootstrap = readFileSync(join(import.meta.dir, "..", "host", "bootstrap.sh"), "utf8");
    for (const key of [
      "FACTORY_RUNNER_LISTEN_HOST=0.0.0.0",
      "FACTORY_RUNNER_PORT=8787",
      "WORKER_ORIGIN=",
      "FACTORY_RUNNER_STATE_DIR=/var/lib/factory-runner",
      "FACTORY_RUNNER_WORKSPACE_ROOT=/workspaces",
      "FACTORY_RUNNER_SECRETS_FILE=/run/secrets/runner",
    ]) {
      expect(bootstrap.includes(key)).toBe(true);
    }
  });

  test.each([
    ["::", "listen_host_not_allowed"],
    ["192.0.2.10", "listen_host_not_allowed"],
    ["localhost", "listen_host_not_allowed"],
    ["", "listen_host_not_allowed"],
  ])("F14: listen host %p is refused (%s)", (host, reason) => {
    expect(parseSettings(settingsText({ FACTORY_RUNNER_LISTEN_HOST: host }))).toEqual({ ok: false, reason: reason as "listen_host_not_allowed" });
  });

  test("F14: 127.0.0.1 is allowed", () => {
    const r = parseSettings(settingsText({ FACTORY_RUNNER_LISTEN_HOST: "127.0.0.1" }));
    expect(r.ok && r.value.listenHost).toBe("127.0.0.1");
  });

  test.each([
    "https://evil.example",
    "http://soleur-factory-orchestrator-staging.soleur.workers.dev",
    "https://soleur-factory-orchestrator-staging.soleur.workers.dev:8443",
    "https://user@soleur-factory-orchestrator-staging.soleur.workers.dev",
    "https://soleur-factory-orchestrator-staging.soleur.workers.dev/v1",
    "https://soleur-factory-orchestrator-staging.soleur.workers.dev.evil.example",
    "",
  ])("F22: WORKER_ORIGIN %p is refused", (origin) => {
    expect(parseSettings(settingsText({ WORKER_ORIGIN: origin }))).toEqual({ ok: false, reason: "worker_origin_not_allowed" });
  });

  test("F22: the allowlist has exactly one host and the test origin is it", () => {
    expect(ALLOWED_WORKER_ORIGIN_HOSTS.length).toBe(1);
    expect(new URL(WORKER_ORIGIN).hostname).toBe(ALLOWED_WORKER_ORIGIN_HOSTS[0]);
  });

  test.each([
    ["FACTORY_RUNNER_STATE_DIR", "var/lib/factory-runner"],
    ["FACTORY_RUNNER_WORKSPACE_ROOT", "/workspaces/../etc"],
    ["FACTORY_RUNNER_SECRETS_FILE", "/"],
  ])("relative or dot-segment path in %s is refused", (key, value) => {
    expect(parseSettings(settingsText({ [key]: value }))).toEqual({ ok: false, reason: "path_invalid" });
  });

  test("port, duplicate keys and malformed lines are refused", () => {
    expect(parseSettings(settingsText({ FACTORY_RUNNER_PORT: "0" }))).toEqual({ ok: false, reason: "port_invalid" });
    expect(parseSettings(settingsText({ FACTORY_RUNNER_PORT: "70000" }))).toEqual({ ok: false, reason: "port_invalid" });
    expect(parseSettings(`${settingsText()}\nFACTORY_RUNNER_PORT=8788`)).toEqual({ ok: false, reason: "settings_malformed" });
    expect(parseKeyValueText("no-equals-sign")).toBeNull();
    expect(parseKeyValueText("# comment\n\nA=b=c")?.get("A")).toBe("b=c");
  });

  test("the settings path defaults to the bind-mounted file; --config overrides it", () => {
    expect(configPathFromArgv([])).toBe(DEFAULT_CONFIG_FILE);
    expect(DEFAULT_CONFIG_FILE).toBe("/run/config/runner");
    expect(configPathFromArgv(["--config=/tmp/x"])).toBe("/tmp/x");
  });
});

describe("secrets (T17(c), FR-25)", () => {
  const ok = `FACTORY_RUNNER_DISPATCH_HMAC_SECRET=${DISPATCH_SECRET}\nCALLBACK_HMAC_SECRET=${CALLBACK_SECRET}\n`;

  test("the secrets-fetch.sh-shaped file parses", () => {
    expect(parseSecrets(ok)).toEqual({ ok: true, value: { dispatchSecret: DISPATCH_SECRET, callbackSecret: CALLBACK_SECRET } });
  });

  test("a secret under 32 bytes is refused, at 31 and accepted at 32", () => {
    const at = (n: number): string =>
      `FACTORY_RUNNER_DISPATCH_HMAC_SECRET=${"d".repeat(n)}\nCALLBACK_HMAC_SECRET=${CALLBACK_SECRET}\n`;
    expect(parseSecrets(at(31))).toEqual({ ok: false, reason: "secret_too_short" });
    expect(parseSecrets(at(32)).ok).toBe(true);
  });

  test("equal secrets are refused", () => {
    expect(parseSecrets(`FACTORY_RUNNER_DISPATCH_HMAC_SECRET=${DISPATCH_SECRET}\nCALLBACK_HMAC_SECRET=${DISPATCH_SECRET}\n`)).toEqual({
      ok: false,
      reason: "secrets_equal",
    });
  });

  test("a missing or whitespace-padded secret is refused; refusals never echo a value", () => {
    expect(parseSecrets(`CALLBACK_HMAC_SECRET=${CALLBACK_SECRET}\n`)).toEqual({ ok: false, reason: "secret_missing" });
    const padded = parseSecrets(`FACTORY_RUNNER_DISPATCH_HMAC_SECRET= ${DISPATCH_SECRET}\nCALLBACK_HMAC_SECRET=${CALLBACK_SECRET}\n`);
    expect(padded).toEqual({ ok: false, reason: "secret_too_short" });
    expect(JSON.stringify(padded).includes(DISPATCH_SECRET)).toBe(false);
  });

  test("the secrets file names match what secrets-fetch.sh writes", () => {
    const fetch = readFileSync(join(import.meta.dir, "..", "host", "secrets-fetch.sh"), "utf8");
    expect(fetch.includes("FACTORY_RUNNER_DISPATCH_HMAC_SECRET=%s\\nCALLBACK_HMAC_SECRET=%s\\n")).toBe(true);
  });
});
