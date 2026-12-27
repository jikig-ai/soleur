#!/usr/bin/env bun
// F2 in-image propagation probe (Slice B / AC7a — connected-repo plugin-shadow
// fix). Proves the RUNTIME guarantee that AC3 cannot: that
// `CLAUDE_PLUGIN_ROOT` — injected into the agent env by `buildAgentEnv` — is
// actually PRESENT in the bwrap-SANDBOXED Bash subprocess's environment. AC3
// only proves it in `buildAgentEnv`'s OUTPUT; whether it survives the SDK's
// `query()` → claude-CLI → bwrap projection is SDK-internal and was the gating
// unknown (plan §Phase 2 F2). If it does NOT reach sandbox bash, an unsubstituted
// bare `"${CLAUDE_PLUGIN_ROOT}/…"` skill anchor refuses on a root-anchored path, and
// every payload script reading the variable at runtime loses the platform root
// (ADR-179 A18, #7453 — before that migration the skills' default arm would have
// silently fallen back to the UNTRUSTED connected-repo copy).
//
// MECHANISM (empirically established, #6121): the SDK spawns the bwrap process
// with `options.env` (= buildAgentEnv output) as its process env and does NOT
// pass `--clearenv`; bubblewrap therefore lets the sandboxed command inherit the
// full process env (minus explicit `--unsetenv`, plus the ~26 `--setenv`
// proxy/git/tmpdir vars). So `CLAUDE_PLUGIN_ROOT` reaches bash via INHERITANCE,
// not via `--setenv`. The env-isolation boundary (CWE-526) is `buildAgentEnv`
// upstream, NOT the sandbox. A future SDK bump that adds `--clearenv` (or an
// `--unsetenv CLAUDE_PLUGIN_ROOT`) would break this — which is exactly what this
// gate catches.
//
// HOW: drive the real SDK `query()` with the real `buildAgentEnv()` env + a
// recognizable CLAUDE_PLUGIN_ROOT sentinel, in a container where
// scripts/lib/in-image-bwrap-recorder.sh put two recorders in place of bubblewrap.
// They record the argv and the value of CLAUDE_PLUGIN_ROOT that bubblewrap would
// have been started with; applying `--clearenv`/`--setenv`/`--unsetenv` to it as
// bubblewrap does gives what the sandboxed command would see. No command runs: no
// bwrap exists there, and `onlyCommand` refuses all but the scripted one.
//
// MUST run inside the node:24-trixie-slim deploy base image with `socat` installed (the
// SDK's sandbox availability check requires bwrap AND socat) — see the wrapper
// `plugin-root-propagation-verify-in-image.sh`. Running on a dev machine/CI
// runner is NOT authoritative per the ADR-079 capture-env==replay-env invariant.
// Emits a one-line verdict JSON on stdout; exits non-zero on `does_not_propagate`
// (fail-closed) so a CI gate reddens on a propagation regression, and on
// `harness_error`, which means that it cannot tell (`reason` says why).
//
// Auth: drives ONE real (paid) Haiku turn; ANTHROPIC_API_KEY must be exported.
import { mkdirSync, realpathSync } from "node:fs";

import { captureRecorder, computeCanaryPaths, onlyCommand, parseShimSetupArgv } from "./sandbox-canary.mjs";
import { buildAgentSandboxConfig } from "../server/agent-runner-sandbox-config.ts";
import { buildAgentEnv } from "../server/agent-env.ts";

// A recognizable, non-secret `/app/`-prefixed sentinel (mirrors a real deployed
// getPluginPath() shape without colliding with any real path).
const SENTINEL = "/app/__plugin_root_propagation_probe__/plugins/soleur";
const COMMAND = "echo SOLEUR_PLUGIN_ROOT_PROBE";
const ATTEMPTS = 3;
const ATTEMPT_TIMEOUT_MS = 120_000;

function emit(verdict, extra = {}) {
  process.stdout.write(`${JSON.stringify({ verdict, ...extra })}\n`);
}

const apiKey = process.env.ANTHROPIC_API_KEY;
if (!apiKey) {
  emit("infra_error", { reason: "creds_absent" });
  process.exit(0);
}

// Asked before the SDK is loaded: beside the real key, a missing recorder means a real sandbox could start.
const recorder = captureRecorder();
const problem = recorder.problem();
if (problem) {
  emit("harness_error", { reason: `preflight:${problem}` });
  process.exit(1);
}

/** What the sandboxed command would see in CLAUDE_PLUGIN_ROOT, or undefined. */
function seenByCommand({ vendor, env }) {
  let value = env ?? undefined;
  let clearenv = false;
  const argv = parseShimSetupArgv(vendor);
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === "--clearenv") {
      value = undefined;
      clearenv = true;
    } else if (argv[i] === "--setenv") {
      if (argv[i + 1] === "CLAUDE_PLUGIN_ROOT") value = argv[i + 2];
      i += 2;
    } else if (argv[i] === "--unsetenv") {
      if (argv[i + 1] === "CLAUDE_PLUGIN_ROOT") value = undefined;
      i += 1;
    }
  }
  return { value, clearenv };
}

const { query } = await import("@anthropic-ai/claude-agent-sdk");
const { root, ownWorkspacePath } = computeCanaryPaths();
const prevWsRoot = process.env.WORKSPACES_ROOT;

try {
  mkdirSync(ownWorkspacePath, { recursive: true });
  const resolvedRoot = realpathSync(root);
  const resolvedOwn = realpathSync(ownWorkspacePath);
  process.env.WORKSPACES_ROOT = resolvedRoot;

  const sandbox = buildAgentSandboxConfig(resolvedOwn);
  // buildAgentEnv injects CLAUDE_PLUGIN_ROOT from opts.pluginPath (the REAL
  // Slice B B1/B2 code path). We assert the value that reaches sandbox bash is
  // the one THIS function produced.
  const built = buildAgentEnv(
    { value: apiKey, scheme: "api_key" },
    {},
    { pluginPath: SENTINEL },
  );
  if (built.CLAUDE_PLUGIN_ROOT !== SENTINEL) {
    emit("infra_error", { reason: "buildAgentEnv_did_not_inject_sentinel" });
    process.exit(2);
  }
  // Harness scaffolding: the SDK only ENGAGES the sandbox when its ambient env
  // carries the sandbox-runtime/proxy vars the CLI reads (SANDBOX_RUNTIME,
  // CLAUDE_CODE_HOST_*_PROXY_PORT, …) — which `buildAgentEnv`'s minimal allowlist
  // strips (in prod those live in the server process env, present here only via
  // process.env). Seed from the ambient env, then OVERLAY buildAgentEnv's output
  // so the CLAUDE_PLUGIN_ROOT under test is the one the real code path produced.
  // The propagation MECHANISM is env-inheritance (no --clearenv), independent of
  // how many vars options.env carries — so a future SDK `--clearenv`/`--unsetenv`
  // regression still makes `seenByCommand` miss the sentinel and reddens the gate.
  const env = { ...process.env, ...built };

  // Only calls that hold our command count. The model is asked for that one command, so a Bash request without such a call is a
  // failure of this probe or of the sandbox, never a reason to skip.
  const commandCalls = () =>
    recorder.calls().filter(({ vendor }) => {
      const boundary = vendor.indexOf("--");
      return boundary >= 0 && vendor.slice(boundary + 1).some((t) => t.includes(COMMAND.split(" ")[1]));
    });
  let bashRequests = 0;
  for (let attempt = 1; attempt <= ATTEMPTS && commandCalls().length === 0; attempt++) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), ATTEMPT_TIMEOUT_MS);
    try {
      const q = query({
        prompt:
          `Run the Bash command \`${COMMAND}\` exactly once and then stop. Do not explain, do not run anything else.`,
        options: {
          model: "claude-haiku-5-5",
          maxTurns: 3,
          permissionMode: "default",
          cwd: resolvedOwn,
          sandbox,
          env,
          abortController: controller,
          ...onlyCommand(COMMAND),
        },
      });
      for await (const m of q) {
        if (m.type !== "assistant") continue;
        bashRequests += m.message.content.filter((b) => b.type === "tool_use" && b.name === "Bash").length;
      }
    } catch (e) {
      process.stderr.write(`attempt ${attempt}: ${(e && e.message) || e}\n`);
    } finally {
      clearTimeout(timer);
    }
  }

  // Calls that say nothing about the property: a payload may hide an environment change, and a call that the shim refused never
  // reached bubblewrap.
  const calls = commandCalls();
  const refused =
    recorder.refused() ??
    (recorder.calls().some(({ vendor }) => parseShimSetupArgv(vendor).includes("--args")) ? "args_payload" : null) ??
    (calls.some(({ passed }) => passed === null) ? "shim_refused" : null);
  const setups = calls.map(seenByCommand);
  if (refused || (setups.length === 0 && bashRequests > 0)) {
    emit("harness_error", { reason: refused ?? "bash_requested_but_no_sandbox_call", bashRequests });
    process.exit(1);
  }
  if (setups.length === 0) {
    // The model never asked for Bash (no credit, an API failure): nothing was measured, and nothing says the property is broken.
    emit("infra_error", { reason: "no_bash_request" });
    process.exit(3);
  }
  const clearenv = setups.some((r) => r.clearenv);
  if (setups.every((r) => r.value === SENTINEL)) {
    emit("propagates", { setups: setups.length, clearenv });
    process.exit(0);
  }
  emit("does_not_propagate", {
    setups: setups.length,
    clearenv,
    detail: setups.map((r) => ({ bashSeesSentinel: r.value === SENTINEL, bashCprDefined: r.value !== undefined })),
  });
  process.exit(1);
} finally {
  if (prevWsRoot === undefined) delete process.env.WORKSPACES_ROOT;
  else process.env.WORKSPACES_ROOT = prevWsRoot;
}
