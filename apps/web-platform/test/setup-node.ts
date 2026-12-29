// Node (unit) project setup.
//
// Default WORKSPACES_ROOT to a writable temp dir. Server startup paths
// (`realSdkQueryFactory`, `startAgentSession`) now UNCONDITIONALLY mkdir the
// resolved workspace dir before sandbox construction (feat-one-shot-warm-
// reprovision-ensure-dir-presandbox) — previously the only mkdir was gated
// behind `ensureWorkspaceRepoCloned`'s not-connected / `.git`-present early
// returns, so unmocked startup tests never hit a real FS write. The production
// default "/workspaces" is a root-owned mount that is NOT writable in CI/dev,
// so an unguarded default makes that real mkdir EACCES-throw and abort startup.
//
// `||=` only fills an UNSET/empty value — any test that sets its own
// WORKSPACES_ROOT (or deletes it to assert the "/workspaces" default) is
// unaffected: its file-top assignment runs after this setup, and its
// per-test delete restores the unset state for its own scenarios.
import { tmpdir } from "node:os";
import { join } from "node:path";
import { vi } from "vitest";
import { installViWaitForFloor } from "./helpers/install-vi-waitfor-floor";

// #12757 (CTO H1) — the cron chokepoints probe the image-owned identity file and the XDG ignore/attributes residual on
// every spawn and report a transition to Sentry. Off-image the identity file is missing, so without this partial mock
// every suite that drives a cron would see an extra `cron-git-config-pin` report (and the `reportSilentFallback` count
// assertions would go red). Both probes read "healthy" here; everything else in host-git is the real module. The real
// probes are covered by cron-spawn-git-config-pin.test.ts (vi.importActual), and substrate-exit overrides this mock to
// drive the report wiring.
vi.mock("@/server/host-git", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/host-git")>()),
  agentGitConfigReadable: () => true,
  xdgGitResidualPresent: () => false,
}));

// Vehicle #3 (`web1-freeze-admission-prerequisite`, Ref #14081; CTO Fork T1):
// `readNewAgentSessionsPausedDetailed` is strictly fail-closed on `no-client`
// (`FLAGSMITH_ENVIRONMENT_KEY` is deleted below so unit suites never dial Flagsmith).
// Partially mock ONLY that reader here so unrelated unit suites stay isolated while
// dedicated flag/quiet-window suites test the real fail-closed reader via `vi.unmock`
// or explicit module mocks.
vi.mock("@/lib/feature-flags/server", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/lib/feature-flags/server")>()),
  readNewAgentSessionsPausedDetailed: async () => ({
    status: "authoritative" as const,
    paused: false,
  }),
}));

process.env.WORKSPACES_ROOT ||= join(tmpdir(), "soleur-vitest-workspaces");

// #10734 — the quiet-window kill-switch's env mirror is ON in the dev Doppler config while the
// git-data rehearsal is armed, and the push-time `tenant-integration` job runs this project under
// `doppler run -c dev`. An ambient FLAG_NEW_SESSIONS_PAUSED=1 made `newAgentSessionsRefused()` true
// in every suite that drives the real `startAgentSession` / `triggerHeadlessSync`, so those suites
// took the refusal branch (and, with a partial `@/server/observability` mock, threw) on every push
// to main while passing on a clean env. Clear it here; a test that needs the switch on sets it
// itself, and that assignment runs after this setup.
delete process.env.FLAG_NEW_SESSIONS_PAUSED;
// The env mirror was only HALF of it (PR 10784 cleared it and the push run still failed 3/3): the dev
// Doppler config ALSO carries FLAGSMITH_ENVIRONMENT_KEY, so `client()` in lib/feature-flags/server.ts
// is live and `readNewAgentSessionsPausedDetailed()` would dial the dev Flagsmith environment, where
// the flag may be ON during rehearsal. A unit suite must never reach a vendor: deleting the key keeps
// `client() === null`, while the partial mock above supplies `{ status: "authoritative", paused: false }`
// to unrelated unit suites (flag/quiet-window suites `vi.unmock` or override it to test fail-closed).
delete process.env.FLAGSMITH_ENVIRONMENT_KEY;
// The rehearsal's exempt synthetic account id (#8211) must never leak in from an ambient Doppler config:
// a suite that needs it sets it itself, after this setup.
delete process.env.QUIET_WINDOW_EXEMPT_USER_ID;
// #14422 (ADR-350) — ambient Gate-A customer binding maps from `doppler run -c dev` must never leak
// into unit suites; suites that exercise Gate-A bindings set this env var explicitly.
delete process.env.CUSTOMER_GITHUB_APP_BINDINGS;

// #5796 — raise vitest's `vi.waitFor` default timeout floor (1s → 10s) for the
// node/unit project. Must mirror the identical install in setup-dom.ts: a
// setup-dom-only fix would leave the node-project sites (cc-dispatcher.test.ts,
// server/templates/is-template-authorized.test.ts, …) at the 1s default. See
// ./helpers/install-vi-waitfor-floor.ts for the full rationale.
installViWaitForFloor();
