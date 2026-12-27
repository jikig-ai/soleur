/**
 * Stage 0 Spike S5 (#9847, Epic #9842, ADR-355) — Standalone `$0.00` Live Conformance
 * CLI Driver (`runsc release-20261226.0` + `bwrap --unshare-net`).
 *
 * Usage:
 *   cd apps/web-platform && ./node_modules/.bin/tsx test/s5-netns-egress-spike/run-s5-live.ts \
 *     --runsc /path/to/runsc --bench-dir /data/git-repositories/.s5-bench-ext4 [--out-json /tmp/s5.json]
 *
 * Exit codes:
 *   0 = PASS (all required substrates & criteria S5-1..S5-8 green)
 *   1 = FAIL (security, vacuity, corroboration, or cleanup failure)
 *   2 = Configuration / CLI argument error (or tmpfs --bench-dir rejection)
 *   3 = Required substrate missing or unverified (emits valid `s5.egress.v1` JSON)
 */
import fs from "node:fs";
import path from "node:path";
import { runS5ConformanceSuite } from "./probe-suite";
import { RunscPinVerificationError } from "./runsc-pin";
import { TmpfsBenchmarkTrapError, type SandboxSubstrate } from "./sandbox-runners";

function parseArgs(argv: readonly string[]): {
  readonly runsc?: string;
  readonly benchDir?: string;
  readonly outJson?: string;
  readonly substrates: readonly SandboxSubstrate[];
} {
  let runsc: string | undefined;
  let benchDir: string | undefined;
  let outJson: string | undefined;
  let substrates: SandboxSubstrate[] = ["runsc", "bwrap"];

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--runsc" && argv[i + 1]) {
      runsc = argv[++i];
    } else if (arg === "--bench-dir" && argv[i + 1]) {
      benchDir = argv[++i];
    } else if (arg === "--out-json" && argv[i + 1]) {
      outJson = argv[++i];
    } else if (arg === "--substrates" && argv[i + 1] !== undefined) {
      const raw = argv[++i].split(",").map((s) => s.trim()).filter(Boolean);
      if (raw.length === 0) {
        throw new Error("--substrates must specify at least one substrate (runsc, bwrap)");
      }
      const parsed: SandboxSubstrate[] = [];
      for (const s of raw) {
        if (s !== "runsc" && s !== "bwrap") {
          throw new Error(`Invalid substrate: ${s}`);
        }
        if (!parsed.includes(s)) parsed.push(s);
      }
      substrates = parsed;
    } else if (arg === "--help" || arg === "-h") {
      console.log(
        "Usage: run-s5-live.ts --runsc <path> --bench-dir <ext4-dir> [--out-json <path>] [--substrates runsc,bwrap]",
      );
      process.exit(0);
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }
  return { runsc, benchDir, outJson, substrates };
}

async function main(): Promise<void> {
  let parsed: ReturnType<typeof parseArgs>;
  try {
    parsed = parseArgs(process.argv.slice(2));
  } catch (err) {
    console.error(`S5 CLI config error: ${err instanceof Error ? err.message : String(err)}`);
    process.exit(2);
  }

  if (!parsed.benchDir) {
    console.error("S5 CLI config error: --bench-dir <block-backed-dir> is required");
    process.exit(2);
  }

  const { report, evaluation } = await runS5ConformanceSuite({
    runscBinaryPath: parsed.runsc ? path.resolve(parsed.runsc) : undefined,
    benchParentDir: path.resolve(parsed.benchDir),
    substrates: parsed.substrates,
    requiredSubstrates: parsed.substrates,
  });

  const payload = `${JSON.stringify({ report, evaluation }, null, 2)}\n`;
  if (parsed.outJson) {
    fs.writeFileSync(path.resolve(parsed.outJson), payload, "utf8");
  }
  console.log(payload);
  process.exit(evaluation.exitCode);
}

main().catch((err) => {
  if (err instanceof TmpfsBenchmarkTrapError) {
    console.error(`S5 CLI config error: ${err.message}`);
    process.exit(2);
  }
  if (err instanceof RunscPinVerificationError) {
    console.error(`S5 substrate verification error: ${err.message}`);
    process.exit(3);
  }
  console.error(`S5 live runner fatal error: ${err instanceof Error ? err.stack ?? err.message : String(err)}`);
  process.exit(1);
});
