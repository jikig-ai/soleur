// What can still be read from the vendored Claude CLI itself, creds-free: the log lines of its unix-socket helper selection (#10445)
// and the version of every platform package. Also the normalizer that compares the argv tail of a sandbox call with the committed
// fixture infra/sandbox-canary-argv.json (#10065).
//
// What the CLI's sandbox builder DOES (its mounts, capabilities and proxy bridges) is not read from the binary: from 2.1.354 the
// bundle is bytecode. test/sandbox-captured-calls.test.ts reads it from captured calls, and test/sandbox-proc-mask-runtime.test.ts
// compares the tail of a live spawn. This file does NOT read the sdk-bump ack trailer or any git state (guard row at the bottom).
// The embedded Bun floor is asserted by claude-cli-pin-knows-models.test.ts.

import { beforeAll, describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import { stripComments } from "./helpers/strip-comments";
import {
  HELPER_SELECTION_NEEDLES,
  SETTINGS_MAPPING_NEEDLES,
  assertHelperSelection,
  scanHelperSelection,
  assertTailMatchesFixture,
  bufferSource,
  fileSource,
  normalizeSpawnTail,
  readFixtureTail,
  resolveVendoredBinary,
  scanNeedles,
  shouldSkipRealBinaryRows,
  type HelperSelectionPins,
} from "./helpers/vendored-bwrap-tail";

const APP_ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const FIXTURE_PATH = join(APP_ROOT, "infra", "sandbox-canary-argv.json");
const HELPER_PATH = join(APP_ROOT, "test", "helpers", "vendored-bwrap-tail.ts");
const THIS_FILE = fileURLToPath(import.meta.url);

const SKIP_REAL = shouldSkipRealBinaryRows(process.platform, process.arch, process.env.CI);

// A scan of a ~250 MB binary is I/O bound; the vitest default (16 s) is too tight on a cold cache.
const REAL_BINARY_TIMEOUT_MS = 90_000;

// The installed version each binary was measured on (0.3.354 / 2.1.354: 2026-12-24, #14551).
const PINS = {
  "claude-agent-sdk": { measuredVersion: "0.3.354" },
  "claude-code": { measuredVersion: "2.1.354" },
} as const;
type Pkg = keyof typeof PINS;
const PKGS = Object.keys(PINS) as Pkg[];

function failureOf(fn: () => void): string {
  try {
    fn();
  } catch (e) {
    return (e as Error).message;
  }
  return "";
}

/** The committed fixture from its LAST `--dev`. */
const fixtureTail = (): string[] => readFixtureTail(FIXTURE_PATH);

describe("sandbox-vendored-argv-tail: environment gate (the skip arm cannot hide a missing binary in CI)", () => {
  it("skips only off linux-x64 with CI unset; every other combination RUNS the real-binary rows", () => {
    expect(shouldSkipRealBinaryRows("darwin", "arm64", undefined)).toBe(true);
    expect(shouldSkipRealBinaryRows("linux", "arm64", "")).toBe(true);
    expect(shouldSkipRealBinaryRows("darwin", "arm64", "1")).toBe(false);
    expect(shouldSkipRealBinaryRows("linux", "x64", undefined)).toBe(false);
    expect(shouldSkipRealBinaryRows("linux", "x64", "1")).toBe(false);
  });

  it("an absent platform binary FAILS with BINARY_MISSING (never a skip, never 0 checked)", () => {
    const msg = failureOf(() => resolveVendoredBinary("claude-code", join(APP_ROOT, "no-such-node-modules")));
    expect(msg).toMatch(/BINARY_MISSING/);
    expect(msg).toMatch(/claude-code-linux-x64/);
  });
});

describe("sandbox-vendored-argv-tail: the chunked scanner", () => {
  it("counts a literal that straddles a chunk boundary exactly once", () => {
    const needle = Buffer.from("needle-literal");
    const buf = Buffer.concat([Buffer.alloc(6000, "x"), needle, Buffer.alloc(9000, "y"), needle, Buffer.alloc(100, "z")]);
    const at = buf.indexOf(needle);
    // Place the chunk edge in the middle of the needle, and also exactly on it, and just after it.
    for (const chunkSize of [at + 3, at, at + needle.length, 4096, 997]) {
      expect(scanNeedles(bufferSource(buf), { needle }, { chunkSize }).needle, `chunkSize=${chunkSize}`).toEqual([at, at + needle.length + 9000]);
    }
  });
});

describe("sandbox-vendored-argv-tail: helper-selection pins (#10445, synthetic)", () => {
  const FULL = Buffer.from([...Object.values(HELPER_SELECTION_NEEDLES), ...Object.values(SETTINGS_MAPPING_NEEDLES)].join(" \0 "));
  const PINS_ONE: HelperSelectionPins = { skipLine: 1, applyLine: 1, missingLine: 1 };

  it("a buffer carrying every selection literal once passes (must-PASS control)", () => {
    expect(failureOf(() => assertHelperSelection(scanHelperSelection(bufferSource(FULL)), PINS_ONE, "synthetic"))).toBe("");
  });

  it("a vanished skip line reds HELPER_SELECTION skipLine naming the wrapped-command arm", () => {
    const without = Buffer.from(FULL.toString().replace(HELPER_SELECTION_NEEDLES.skipLine, "X"));
    const msg = failureOf(() => assertHelperSelection(scanHelperSelection(bufferSource(without)), PINS_ONE, "synthetic"));
    expect(msg).toMatch(/HELPER_SELECTION skipLine want 1 got 0/);
    expect(msg).toMatch(/sandbox-masked-proc-docker\.test\.sh/);
  });

  it("each vanished settings-mapping anchor reds even when all three log lines remain", () => {
    expect(Object.keys(SETTINGS_MAPPING_NEEDLES).length, "a tripwire over zero anchors cannot fire").toBeGreaterThanOrEqual(1);
    for (const [k, needle] of Object.entries(SETTINGS_MAPPING_NEEDLES)) {
      const without = Buffer.from(FULL.toString().replace(needle, "X"));
      const msg = failureOf(() => assertHelperSelection(scanHelperSelection(bufferSource(without)), PINS_ONE, "synthetic"));
      expect(msg, k).toMatch(new RegExp(`HELPER_SELECTION settingsMapping\\.${k} want >= 1 got 0`));
    }
  });

  it("the mapping anchors are CONTENT, never a minified identifier or the old optional chain", () => {
    for (const needle of Object.values(SETTINGS_MAPPING_NEEDLES)) {
      expect(needle).toMatch(/allowAllUnixSockets/);
      expect(needle).not.toMatch(/\?\./);
      expect(needle).not.toMatch(/\b[A-Za-z]\$?\b[,)]/);
    }
  });

  it("a second copy of a log literal reds (a new code path selects the helper elsewhere)", () => {
    const doubled = Buffer.concat([FULL, Buffer.from(" \0 " + HELPER_SELECTION_NEEDLES.applyLine)]);
    const msg = failureOf(() => assertHelperSelection(scanHelperSelection(bufferSource(doubled)), PINS_ONE, "synthetic"));
    expect(msg).toMatch(/HELPER_SELECTION applyLine want 1 got 2/);
  });

  it("MORE copies of a mapping anchor still pass (a short key's count is not stable across minifier runs)", () => {
    const more = Buffer.concat([FULL, Buffer.from(" \0 network.allowAllUnixSockets")]);
    expect(failureOf(() => assertHelperSelection(scanHelperSelection(bufferSource(more)), PINS_ONE, "synthetic"))).toBe("");
  });
});

describe("sandbox-vendored-argv-tail: spawn-tail normalization (cap segment is not ignored)", () => {
  const base = ["--dev", "/dev", "--unshare-pid", "--unshare-user"];
  it("collapses `--cap-drop ALL` with and without `--cap-add CAP_SETFCAP` to the same token", () => {
    const a = normalizeSpawnTail([...base, "--cap-drop", "ALL", "--bind", "/proc", "/proc"]);
    const b = normalizeSpawnTail([...base, "--cap-drop", "ALL", "--cap-add", "CAP_SETFCAP", "--bind", "/proc", "/proc"]);
    expect(a).toEqual(b);
    expect(a).toContain("<CAP_SEGMENT>");
  });
  it("rejects a tail with no `--cap-drop ALL` and a non-CAP_SETFCAP `--cap-add` (CAP_BARRIER)", () => {
    expect(failureOf(() => normalizeSpawnTail([...base, "--bind", "/proc", "/proc"]))).toMatch(/CAP_BARRIER/);
    expect(
      failureOf(() =>
        normalizeSpawnTail([...base, "--cap-drop", "ALL", "--cap-add", "CAP_SYS_ADMIN", "--bind", "/proc", "/proc"]),
      ),
    ).toMatch(/CAP_BARRIER/);
    expect(
      failureOf(() =>
        normalizeSpawnTail([...base, "--cap-drop", "ALL", "--bind", "/proc", "/proc", "--cap-add", "CAP_SYS_ADMIN"]),
      ),
    ).toMatch(/CAP_BARRIER/);
  });
});

describe("sandbox-vendored-argv-tail: trailing flags in spawn-tail normalization (--unsetenv, --disable-userns)", () => {
  const head = ["--dev", "/dev", "--unshare-pid", "--unshare-user", "--cap-drop", "ALL", "--bind", "/proc", "/proc"];
  it("the env var NAME is collapsed on both sides, so two names compare equal", () => {
    expect(normalizeSpawnTail([...head, "--unsetenv", "SRT_ALLOW_NESTED_USERNS"])).toEqual(
      normalizeSpawnTail([...head, "--unsetenv", "SOME_OTHER_VAR"]),
    );
    expect(normalizeSpawnTail([...head, "--unsetenv", "SRT_ALLOW_NESTED_USERNS"]).slice(-2)).toEqual(["--unsetenv", "<UNSETENV_VAR>"]);
  });
  it("`--disable-userns` is host-conditional: a tail with it equals a tail without it", () => {
    expect(normalizeSpawnTail([...head, "--unsetenv", "A", "--disable-userns"])).toEqual(normalizeSpawnTail([...head, "--unsetenv", "A"]));
  });
  it("an `--unsetenv` with no operand, or one that swallowed a flag, reds UNSETENV_SHAPE", () => {
    expect(failureOf(() => normalizeSpawnTail([...head, "--unsetenv"]))).toMatch(/UNSETENV_SHAPE/);
    expect(failureOf(() => normalizeSpawnTail([...head, "--unsetenv", "--disable-userns"]))).toMatch(/UNSETENV_SHAPE/);
    expect(failureOf(() => normalizeSpawnTail([...head, "--unsetenv", "bad name"]))).toMatch(/UNSETENV_SHAPE/);
  });
  it("a mount placed right after `--disable-userns` is still a different tail (the flag swallows nothing, whatever the mount's arity)", () => {
    for (const mount of [["--tmpfs", "/proc"], ["--bind", "/proc", "/proc"], ["--ro-bind", "/a", "/b"]]) {
      // Exact output: the flag is dropped and every mount token survives (a normalizer that also ate one operand would fail here).
      expect(normalizeSpawnTail([...head, "--unsetenv", "A", "--disable-userns", ...mount]), mount.join(" ")).toEqual([
        ...normalizeSpawnTail([...head, "--unsetenv", "A"]),
        ...mount,
      ]);
    }
  });
  it("a tail that gained an extra mount after `--unsetenv` is still a different tail", () => {
    expect(normalizeSpawnTail([...head, "--unsetenv", "A", "--tmpfs", "/proc"])).not.toEqual(normalizeSpawnTail([...head, "--unsetenv", "A"]));
  });
});

describe("sandbox-vendored-argv-tail: fixture tail equality (synthetic)", () => {
  it("the committed fixture tail equals itself (must-PASS control)", () => {
    expect(failureOf(() => assertTailMatchesFixture(fixtureTail(), fixtureTail(), "synthetic"))).toBe("");
  });

  it("a tail with `--tmpfs /proc` after the bind reds TAIL_DRIFT naming the only regenerator", () => {
    const msg = failureOf(() => assertTailMatchesFixture([...fixtureTail(), "--tmpfs", "/proc"], fixtureTail(), "synthetic"));
    expect(msg).toMatch(/TAIL_DRIFT/);
    expect(msg).toMatch(/SANDBOX_CANARY_MODE=capture/);
    expect(msg).toMatch(/Without credentials, stop and report/);
  });

  it("a tail that lacks `--bind /proc /proc` reds TAIL_DRIFT", () => {
    const ft = fixtureTail();
    const at = ft.findIndex((t, i) => t === "--bind" && ft[i + 1] === "/proc" && ft[i + 2] === "/proc");
    expect(at, "the fixture tail has a `--bind /proc /proc`").toBeGreaterThan(0);
    const noBind = [...ft.slice(0, at), ...ft.slice(at + 3)];
    expect(failureOf(() => assertTailMatchesFixture(noBind, ft, "synthetic"))).toMatch(/TAIL_DRIFT/);
  });

  it("the fixture's own tail has the expected shape (--dev first, one --bind /proc /proc, then only --unsetenv and the optional --disable-userns)", () => {
    const t = fixtureTail();
    expect(t.slice(0, 4)).toEqual(["--dev", "/dev", "--unshare-pid", "--unshare-user"]);
    // The mask is still the LAST mount; the only things after it are the env unset and (when bubblewrap supports it) the userns hardening.
    const bindAt = t.findIndex((x, i) => x === "--bind" && t[i + 1] === "/proc" && t[i + 2] === "/proc");
    expect(bindAt, "exactly one `--bind /proc /proc` in the fixture tail").toBe(t.lastIndexOf("--bind"));
    expect(bindAt).toBeGreaterThan(0);
    const after = t.slice(bindAt + 3);
    expect(after[0]).toBe("--unsetenv");
    expect(after.filter((x) => x === "--unsetenv")).toHaveLength(1);
    expect(after.slice(2).filter((x) => x !== "--disable-userns")).toEqual([]);
  });
});

// Measured 2026-11-04 (claude-agent-sdk 0.3.311, claude-code 2.1.311) with two hits each, unchanged on 2026-11-10 (0.3.321 / 2.1.321),
// one hit each on 2026-12-24 (the versions in PINS above, #14551), with fixed-string scans (`grep -a -o -F <literal> claude | wc -l`).
// The setting's dotted path is a tripwire (SETTINGS_MAPPING_NEEDLES, >= 1 hit), not a count: the wrapped-command arm is the proof.
const HELPER_PINS: Record<"claude-agent-sdk" | "claude-code", HelperSelectionPins> = {
  "claude-agent-sdk": { skipLine: 1, applyLine: 1, missingLine: 1 },
  "claude-code": { skipLine: 1, applyLine: 1, missingLine: 1 },
};

describe.skipIf(SKIP_REAL)("sandbox-vendored-argv-tail: real vendored binaries", () => {
  for (const pkg of PKGS) {
    const pins = PINS[pkg];
    describe(`@anthropic-ai/${pkg}-linux-x64 (measured ${pins.measuredVersion})`, () => {
      it(
        "the platform binary resolves (BINARY_MISSING under CI and on linux-x64, never a silent skip)",
        () => {
          const bin = resolveVendoredBinary(pkg, join(APP_ROOT, "node_modules"));
          expect(bin.path).toMatch(new RegExp(`${pkg}-linux-x64`));
          expect(bin.size).toBeGreaterThan(1_000_000);
        },
        REAL_BINARY_TIMEOUT_MS,
      );

      let helper: ReturnType<typeof scanHelperSelection>;
      beforeAll(() => {
        const fs = fileSource(resolveVendoredBinary(pkg, join(APP_ROOT, "node_modules")).path);
        try {
          helper = scanHelperSelection(fs.source);
        } finally {
          fs.close();
        }
      }, REAL_BINARY_TIMEOUT_MS);

      it("the unix-socket helper selection (skip/apply/missing lines exact, settings-mapping anchors >= 1) equals the measured pin (#10445)", () => {
        expect(failureOf(() => assertHelperSelection(helper, HELPER_PINS[pkg], `${pkg} (measured ${pins.measuredVersion})`))).toBe("");
      });

    });
  }
});

describe("sandbox-vendored-argv-tail: the scanned x64 binary stands for every platform package", () => {
  it("package-lock.json pins every linux variant (x64, x64-musl, arm64, arm64-musl) of each package to the measured version", () => {
    const lock = JSON.parse(readFileSync(join(APP_ROOT, "package-lock.json"), "utf8")) as {
      packages: Record<string, { version?: string }>;
    };
    for (const pkg of PKGS) {
      const variants = ["linux-x64", "linux-x64-musl", "linux-arm64", "linux-arm64-musl"];
      for (const v of variants) {
        const entry = lock.packages[`node_modules/@anthropic-ai/${pkg}-${v}`];
        expect(entry, `${pkg}-${v} is missing from package-lock.json (a platform variant that is no longer pinned)`).toBeDefined();
        expect(
          entry?.version,
          `${pkg}-${v} is pinned to ${entry?.version}, the scan measured ${PINS[pkg].measuredVersion}: the builder in another platform package may differ`,
        ).toBe(PINS[pkg].measuredVersion);
      }
    }
  });
});

describe("sandbox-vendored-argv-tail: independence from the ack trailer and git state", () => {
  it("neither this test nor its helper names the sdk-bump ack trailer, imports a process spawner, or reads git state", () => {
    // Needles are assembled from fragments so this file does not contain them contiguously.
    const forbidden = [
      ["sdk", "bump", "verified"].join("-"),
      ["child", "process"].join("_"),
      ["git", "log"].join(" "),
      ["git", "show"].join(" "),
      ["git", "diff"].join(" "),
      ["git", "rev-parse"].join(" "),
      ["GIT", "DIR"].join("_"),
      ["GIT", "WORK", "TREE"].join("_"),
      [".g", "it/"].join(""),
    ];
    for (const path of [THIS_FILE, HELPER_PATH]) {
      const code = stripComments(readFileSync(path, "utf8"), "x.ts");
      for (const needle of forbidden) {
        expect(code.includes(needle), `${path} contains ${JSON.stringify(needle)}`).toBe(false);
      }
    }
  });
});
