// W1 (#9601, ADR-272): the credential deny must survive an SDK bump. The unit
// suite (`agent-sandbox-credential-deny.test.ts`) pins the CONFIG object; this
// pins what the real SDK DOES with it. It drives the canary's own capture path
// (real SDK, real `buildAgentSandboxConfig`) against a scripted API stand-in, then
// asserts the real bwrap setup argv carries `--unsetenv <NAME>` for each Anthropic
// auth variable. The CLI starts the test wrapper, that starts our shim, and the shim
// finds a stand-in that exits 0 where it expects bubblewrap: no command runs.
//
// No credential, no bubblewrap run, no model: the stand-in answers one Bash tool
// call, so the property observed is the SDK's, not a model's.
// An SDK that silently stops honouring `sandbox.credentials` strips the pair
// from the argv and this reds. That is the ONLY detector: the SDK schema strips
// unknown keys, so a runtime session would start normally with the key exposed.
//
// This proves the SDK renders the config. That the production factories hand
// `query()` this config is pinned in agent-runner-query-options.test.ts.

import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";
import http from "node:http";
import type { AddressInfo } from "node:net";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { AGENT_AUTH_ENV_VARS, deriveOpencodeCredentialEnvVars } from "@/server/agent-auth-env-vars";
import { OPENCODE_PRODUCTION_ROUTES } from "@/server/opencode-route-config";
import { startAnthropicStub, type AnthropicStub } from "./helpers/anthropic-stub";
import { BwrapLog, realSandboxReady } from "./helpers/bwrap-log";
import { pointCliAtStub, scrubAmbientCliEnv } from "./helpers/hermetic-cli-env";
import { CAPTURE_COMMAND, doCapture } from "../scripts/sandbox-canary.mjs";

describe.skipIf(!realSandboxReady("sandbox-credential-deny-argv"))(
  "real SDK bwrap argv carries the Anthropic credential deny (W1)",
  () => {
    let stub: AnthropicStub | undefined;
    let home: string | undefined;
    let log: BwrapLog;
    const recorder = {
      problem: () => null,
      refused: () => null,
      clear: () => log.clear(),
      calls: () => log.calls().map((c) => ({ vendor: c.argv, passed: null, env: null })),
    };

    beforeAll(async () => {
      stub = await startAnthropicStub(CAPTURE_COMMAND);
      // An isolated HOME, and every ambient CLI/provider/proxy variable cleared
      // (including CLAUDE_CONFIG_DIR, which would otherwise re-point the CLI at
      // the developer's real settings), so nothing but the local stand-in is reachable.
      home = mkdtempSync(join(tmpdir(), "sbx-deny-argv-home-"));
      scrubAmbientCliEnv();
      pointCliAtStub(stub.port, home, "decoy-key-not-a-secret");
      log = new BwrapLog();
      const standIn = join(home, "bwrap-stand-in"); // not in log.dir: clear() empties it
      writeFileSync(standIn, "#!/bin/sh\n[ \"$*\" = --version ] && echo 'bubblewrap 0.11.1'\nexit 0\n", { mode: 0o755 });
      vi.stubEnv("SOLEUR_TEST_BWRAP_LOG", log.dir);
      vi.stubEnv("SOLEUR_BWRAP_REAL", standIn);
      vi.stubEnv("SOLEUR_BWRAP_SECCOMP_BPF", join(import.meta.dirname, "..", "infra", "bwrap-userns-clone3-deny.bpf"));
    });

    afterAll(async () => {
      vi.unstubAllEnvs();
      await stub?.close();
      log?.dispose();
      // Best-effort. The CLI `doCapture` started can
      // still be writing under HOME here, and removal then races it (ENOTEMPTY in CI, even
      // with retries). The directory is scratch space under the OS temp dir, not something
      // the test asserts on, so a leftover directory must not fail a green test.
      if (home) {
        try {
          rmSync(home, { recursive: true, force: true, maxRetries: 10, retryDelay: 300 });
        } catch {
          /* a draining CLI child; the runner's temp dir is ephemeral */
        }
      }
    });

    it("emits --unsetenv for every auth variable, in the real captured setup argv", async () => {
      // One attempt with a bound well under the test timeout: a CLI that never
      // reaches the stub fails here and is aborted, instead of outliving the test.
      const result = await doCapture({ attempts: 1, attemptTimeoutMs: 60_000, recorder });
      if (!result.ok) {
        throw new Error(`capture failed: ${JSON.stringify(result)}`);
      }
      log.expectRan(CAPTURE_COMMAND.split(" ")[1]);
      const argv: string[] = result.rawSetupArgv;
      // The instrument saw a real argv, not an empty one.
      expect(argv.length).toBeGreaterThan(20);
      expect(stub?.requests()).toBeGreaterThan(0);

      const unset: string[] = [];
      argv.forEach((tok, i) => {
        if (tok === "--unsetenv" && typeof argv[i + 1] === "string") {
          unset.push(argv[i + 1]);
        }
      });
      for (const name of AGENT_AUTH_ENV_VARS) {
        expect(unset.filter((n) => n === name), `--unsetenv ${name}`).toHaveLength(1);
      }
      // The deny is exactly the auth set: no blanket scrub, and nothing the
      // SDK adds on its own that would hide a connected-service token.
      // The one named exception: CLI 2.1.311 / SDK 0.3.311 (and still 2.1.354 / 0.3.354, 2026-12-25) itself unsets its nested-userns
      // opt-in after the masked-/proc bind
      // (hardening, ADR-075 addendum 2026-11-04). It is not a connected-service token, and any OTHER SDK-added unset still reds here.
      const SDK_INTERNAL_UNSETS = ["SRT_ALLOW_NESTED_USERNS"];
      // Builder-derived census (#14177): the deny set is Anthropic names ∪ the
      // opencode credential derivation over the production route table, plus the
      // stored GITHUB_TOKEN: it can write, the shell's minted token cannot (#12668).
      const EXPECTED_DENY = [...new Set([...AGENT_AUTH_ENV_VARS, ...deriveOpencodeCredentialEnvVars(OPENCODE_PRODUCTION_ROUTES), "GITHUB_TOKEN"])];
      expect([...new Set(unset.filter((n) => !SDK_INTERNAL_UNSETS.includes(n)))].sort()).toEqual([...EXPECTED_DENY].sort());

      // A later `--setenv <NAME>` would undo the unset; none may follow.
      const reSet = argv.flatMap((tok, i) =>
        tok === "--setenv" && EXPECTED_DENY.includes(argv[i + 1])
          ? [argv[i + 1]]
          : [],
      );
      expect(reSet).toEqual([]);
    }, 90_000);

    it("honours the capture options: a CLI that never answers is aborted at the bound, not the module default", async () => {
      // The test above leans on `attempts: 1` and `attemptTimeoutMs`. If they were
      // ignored, a CLI that never reaches the API would burn 3 x 120 s and outlive
      // the test. A server that accepts and never replies is that CLI.
      const hang = http.createServer(() => {
        /* accept, never respond */
      });
      await new Promise<void>((resolve) => hang.listen(0, "127.0.0.1", () => resolve()));
      vi.stubEnv("ANTHROPIC_BASE_URL", `http://127.0.0.1:${(hang.address() as AddressInfo).port}`);
      try {
        const started = Date.now();
        const result = await doCapture({ attempts: 1, attemptTimeoutMs: 3_000, recorder });
        expect(result).toEqual({ ok: false, reason: "capture_no_bwrap:timeout" });
        // Bound + the SDK's SIGTERM grace, far under the 120 s module default.
        expect(Date.now() - started).toBeLessThan(40_000);
      } finally {
        vi.stubEnv("ANTHROPIC_BASE_URL", `http://127.0.0.1:${stub?.port}`);
        hang.closeAllConnections?.();
        await new Promise<void>((resolve) => hang.close(() => resolve()));
      }
    }, 90_000);
  },
);
