// #9723 — the tail-bind defect, observed through the FULL production chain:
// real Agent SDK + real production `buildAgentSandboxConfig` + a scripted API
// stand-in (no model, no network, no real credential). The CLI starts the test wrapper
// (test/helpers/bwrap-test-wrapper.sh), which records the incoming argv and then runs
// the REAL shim — pinning two end-to-end facts the unit rows cannot:
//
//   (a) the vendored spawn reaches OUR shim through `sandbox.bwrapPath` in a
//       root-owned managed-settings.json, the way the prod image selects it
//       (see server/agent-shim-enforcement.ts);
//   (b) the setup argv handed to it carries the #9723 defect shape — a tail
//       `--bind /proc /proc` after the denyRead `--tmpfs /proc`.
//
// The mask's positional rewrite and the empty-tmpfs + fd re-home outcome are pinned by
// the bwrap-shim unit rows, the real-bwrap row in that file, sandbox-isolation
// FR7b (control/treatment), and the canary proc_mask probe — all of which
// measure the setup namespace directly. An in-sandbox outcome assertion is
// deliberately absent here: before #10445 the vendored `apply-seccomp` helper was in every command's path and
// either re-mounted /proc in a deeper userns (masking the defect from the command's view) or was denied
// CLONE_NEWUSER by the shim's own --add-seccomp-fd filter. Production now sets allowAllUnixSockets, so the helper
// is no longer in the path; the in-sandbox command outcome is asserted in sandbox-wrapped-command-runtime.test.ts.
// Same two-arm convention as
// sandbox-credential-deny-runtime.test.ts (W1/ADR-272).

import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";
import { mkdirSync, mkdtempSync, realpathSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import { query } from "@anthropic-ai/claude-agent-sdk";

import { buildAgentSandboxConfig } from "@/server/agent-runner-sandbox-config";
import { startAnthropicStub, type AnthropicStub } from "./helpers/anthropic-stub";
import { BwrapLog, realSandboxReady } from "./helpers/bwrap-log";
import { pointCliAtStub, scrubAmbientCliEnv } from "./helpers/hermetic-cli-env";
import {
  assertTailMatchesFixture,
  liveTailOf,
  normalizeSpawnTail,
  readFixtureTail,
} from "./helpers/vendored-bwrap-tail";

const APP_ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const BWRAP_BPF = join(APP_ROOT, "infra", "bwrap-userns-clone3-deny.bpf");
const CANARY_FIXTURE = join(APP_ROOT, "infra", "sandbox-canary-argv.json");

const SANDBOX_OK = realSandboxReady("sandbox-proc-mask-runtime");

// Side-effect free — the stub answers every tool turn with this.
const PROBE = "echo PROCMASK_PROBE";

describe.skipIf(!SANDBOX_OK)("the vendored sandbox spawn reaches our bwrap shim (#9723)", () => {
  let stub: AnthropicStub | undefined;
  let root: string;
  let own: string;
  let home: string;
  let log: BwrapLog;

  beforeAll(async () => {
    root = realpathSync(mkdtempSync(join(tmpdir(), "sbx-procmask-")));
    own = join(root, "00000000-0000-0000-0000-000000000001");
    mkdirSync(own);
    home = realpathSync(mkdtempSync(join(tmpdir(), "sbx-procmask-home-")));
    log = new BwrapLog();
    stub = await startAnthropicStub(PROBE);
    scrubAmbientCliEnv();
    pointCliAtStub(stub.port, home, "decoy-api-key-sentinel");
    vi.stubEnv("WORKSPACES_ROOT", root);
    vi.stubEnv("C4_RENDER_STAGING_ROOT", `${root}-c4-staging`);
    vi.stubEnv("SOLEUR_BWRAP_REAL", "/usr/bin/bwrap");
    vi.stubEnv("SOLEUR_BWRAP_SECCOMP_BPF", BWRAP_BPF);
    vi.stubEnv("SOLEUR_TEST_BWRAP_LOG", log.dir);
  });

  afterAll(async () => {
    vi.unstubAllEnvs();
    await stub?.close();
    log?.dispose();
    for (const dir of [root, root && `${root}-c4-staging`, home]) {
      if (!dir) continue;
      try {
        rmSync(dir, { recursive: true, force: true, maxRetries: 10, retryDelay: 300 });
      } catch {
        /* scratch space; the runner's temp dir is ephemeral */
      }
    }
  });

  it("the SDK's sandbox spawn reaches our shim and hands it the tail-bind shape", async () => {
    const sandbox = buildAgentSandboxConfig(own);
    const controller = new AbortController();
    const q = query({
      prompt: "probe",
      options: {
        abortController: controller,
        model: "claude-haiku-5-5",
        maxTurns: 3,
        permissionMode: "default",
        cwd: own,
        allowedTools: ["Bash"],
        settingSources: [],
        sandbox: sandbox as never,
        canUseTool: async (_name, input) => ({ behavior: "allow", updatedInput: input }),
      },
    });
    try {
      for await (const _msg of q) {
        /* drain — the assertion is on the recorded spawn, not the result */
      }
    } finally {
      controller.abort();
    }

    // Our own command went through the shim.
    log.expectRan("PROCMASK_PROBE");
    const calls = log.calls().map((c) => c.argv);

    // At least one call is a SETUP spawn carrying the #9723 defect shape:
    // `--tmpfs /proc` (denyRead) followed later by `--bind /proc /proc` (the
    // enableWeakerNestedSandbox tail) ahead of the `--` command boundary.
    const sawDefectShape = calls.some((toks) => {
      const boundary = toks.indexOf("--");
      const setup = boundary >= 0 ? toks.slice(0, boundary) : toks;
      const tmpfsIdx = setup.findIndex((t, i) => t === "--tmpfs" && setup[i + 1] === "/proc");
      const bindIdx = setup.findIndex(
        (t, i) => t === "--bind" && setup[i + 1] === "/proc" && setup[i + 2] === "/proc",
      );
      return tmpfsIdx >= 0 && bindIdx > tmpfsIdx;
    });
    expect(sawDefectShape, "no setup spawn carried `--tmpfs /proc` … `--bind /proc /proc`").toBe(true);

    // #10065 live-tail row: for every recorded SETUP spawn (the ones carrying the config's
    // `--tmpfs /proc` denyRead), the tokens from the last `--dev` to the `--` boundary equal the
    // committed fixture tail (infra/sandbox-canary-argv.json), cap segment normalized: the literal
    // tokens must match, `--cap-drop ALL` is required and every `--cap-add` must be CAP_SETFCAP
    // (the fixture was captured as root; a non-root run records a shorter segment). The relative
    // order check above only sees `--tmpfs`/`--bind` positions; this one sees the whole tail.
    const fixture = readFixtureTail(CANARY_FIXTURE);
    // A setup spawn is selected by its SHAPE (`--dev` and `--unshare-pid` before the boundary), never by the
    // property under test: selecting on `--tmpfs /proc` would silently skip a spawn that lost the denyRead.
    const setupSpawns = calls.filter((toks) => {
      const boundary = toks.indexOf("--");
      const setup = boundary >= 0 ? toks.slice(0, boundary) : toks;
      return setup.includes("--dev") && setup.includes("--unshare-pid");
    });
    for (const toks of setupSpawns) {
      const boundary = toks.indexOf("--");
      const setup = boundary >= 0 ? toks.slice(0, boundary) : toks;
      expect(
        setup.some((t, i) => t === "--tmpfs" && setup[i + 1] === "/proc"),
        "a setup spawn lacks the config's `--tmpfs /proc` denyRead",
      ).toBe(true);
    }
    const setupTails = setupSpawns.map((toks) => liveTailOf(toks));
    expect(setupTails.length, "TAIL_DRIFT: no recorded setup spawn to compare against the fixture tail").toBeGreaterThan(0);
    for (const tail of setupTails) {
      expect(tail, "TAIL_DRIFT: a setup spawn has no --dev before the -- boundary").not.toBeNull();
      assertTailMatchesFixture(tail as string[], fixture, "live spawn");
      // normalizeSpawnTail drops `--disable-userns` from both sides, so a spawn that carries it would compare equal. Under the
      // production config (enableWeakerNestedSandbox: true) the builder never emits it, and on the production bwrap 0.8.0 it is the
      // flag recorded as breaking (server/c4-render.ts): assert its absence here instead of letting the normalizer hide it. The binding property is the config pin (enableWeakerNestedSandbox: true); this assertion only has teeth on hosts whose bwrap lists the flag.
      expect(tail, "USERNS_FLAG: a production-config spawn carries --disable-userns").not.toContain("--disable-userns");
    }
  }, 180_000);
});

// Creds-free, tool-free: the comparison the live row applies, driven on synthetic spawns built from
// the committed fixture tail. A normalization that ignored the cap segment would pass the
// CAP_SYS_ADMIN row; one that compared the raw segment would fail the non-root row.
describe("live-spawn tail comparison (pure rows)", () => {
  const fixture = readFixtureTail(CANARY_FIXTURE);
  const spawn = (tail: string[]) => ["--new-session", "--ro-bind", "/", "/", "--tmpfs", "/proc", ...tail, "--", "bash", "-c", "true"];
  const live = (toks: string[]) => liveTailOf(toks) as string[];
  const drift = (tail: string[]) => {
    try {
      assertTailMatchesFixture(live(spawn(tail)), fixture, "live spawn");
    } catch (e) {
      return (e as Error).message;
    }
    return "";
  };
  const capAt = fixture.indexOf("--cap-drop");

  it("the fixture's own tail matches itself (must-PASS control)", () => {
    expect(drift(fixture)).toBe("");
  });

  it("both recorded cap shapes (`--cap-drop ALL` with and without `--cap-add CAP_SETFCAP`) match the fixture", () => {
    // The fixture records whichever shape its capture environment produced (the SDK adds CAP_SETFCAP only for a root
    // with setfcap), so build BOTH shapes from it instead of assuming a position.
    const noAdd = fixture.filter((t, i) => !(t === "--cap-add" || (i > 0 && fixture[i - 1] === "--cap-add")));
    const withSetfcap = [...noAdd.slice(0, capAt + 2), "--cap-add", "CAP_SETFCAP", ...noAdd.slice(capAt + 2)];
    expect(withSetfcap).not.toEqual(noAdd);
    expect(drift(noAdd)).toBe("");
    expect(drift(withSetfcap)).toBe("");
  });

  it("an added `--cap-add CAP_SYS_ADMIN` is rejected as CAP_BARRIER, not normalized away", () => {
    const withAdmin = [...fixture.slice(0, capAt + 2), "--cap-add", "CAP_SYS_ADMIN", ...fixture.slice(capAt + 2)];
    expect(drift(withAdmin)).toMatch(/CAP_BARRIER/);
  });

  it("a missing `--cap-drop ALL` is rejected as CAP_BARRIER", () => {
    const noDrop = fixture.filter((t, i) => !(i >= capAt && i < capAt + 2));
    expect(drift(noDrop)).toMatch(/CAP_BARRIER/);
  });

  it("an extra `--tmpfs /proc` after the bind is TAIL_DRIFT naming the in-image regeneration command", () => {
    const msg = drift([...fixture, "--tmpfs", "/proc"]);
    expect(msg).toMatch(/TAIL_DRIFT/);
    expect(msg).toMatch(/SANDBOX_CANARY_MODE=capture/);
    expect(msg).toMatch(/never hand-edit a fixture/);
  });

  it("a spawn whose proc branch flipped to `--proc /proc` is TAIL_DRIFT", () => {
    const flipped = [...fixture.slice(0, -3), "--proc", "/proc"];
    expect(drift(flipped)).toMatch(/TAIL_DRIFT/);
  });

  it("normalizeSpawnTail is idempotent on its own output", () => {
    const once = normalizeSpawnTail(fixture);
    expect(normalizeSpawnTail(once)).toEqual(once);
  });
});
