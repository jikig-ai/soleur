/**
 * Stage 0 Spike S11 (#9866, Epic #9842, ADR-355) — Thin `$0.00` Offline Verification CLI.
 *
 * Orchestrates the read-only local `/dev/kvm` probe, `os.tmpdir()` HCL synthesis + validation +
 * optional `terraform fmt -check` (cleaned in `try/finally`), hermetic stock-preflight checks,
 * and deterministic CLO-C2-redacted `s11.kvm-iac.v1` JSON + SHA-256 verdict output.
 */
import path from "node:path";
import { fileURLToPath } from "node:url";
import { S11_CANDIDATE_MATRIX } from "./candidate-matrix";
import {
  renderHetznerRobotDiagnosticBlueprint,
  renderScalewayBlueprint,
  runTerraformFmtCheck,
  validateBaremetalIacBlueprint,
  withSynthesizedBlueprintDir,
} from "./iac-prototype";
import { probeLocalKvmSubstrate } from "./kvm-substrate-probe";
import { evaluateS11Spike, serializeS11Report, type S11SerializedArtifact } from "./s11-evaluator";
import { evaluateScalewayStockResponse } from "./stock-preflight";

export function runS11Offline(): S11SerializedArtifact {
  const localKvmProbe = probeLocalKvmSubstrate();
  const scalewayFiles = renderScalewayBlueprint();
  const scalewayBlueprintValidation = validateBaremetalIacBlueprint(scalewayFiles);
  const robotBlueprintValidation = validateBaremetalIacBlueprint(
    renderHetznerRobotDiagnosticBlueprint(),
  );
  const terraformFmtCheck = withSynthesizedBlueprintDir(scalewayFiles, (dir) =>
    runTerraformFmtCheck(dir),
  );
  const dualPeriodAvailableBody = JSON.stringify({
    offers: [
      { name: "EM-B220E-NVMe", stock: "available", subscription_period: "hourly" },
      { name: "EM-B220E-NVMe", stock: "available", subscription_period: "monthly" },
    ],
  });
  const lowHourlyBody = JSON.stringify({
    offers: [
      { name: "EM-B220E-NVMe", stock: "low", subscription_period: "hourly" },
      { name: "EM-B220E-NVMe", stock: "available", subscription_period: "monthly" },
    ],
  });
  const stockPreflightVerified =
    evaluateScalewayStockResponse({
      baseUrl: "https://api.scaleway.com",
      zone: "fr-par-1",
      offer: "EM-B220E-NVMe",
      subscriptionPeriod: "hourly",
      action: "create",
      httpStatus: 200,
      rawBody: dualPeriodAvailableBody,
    }).status === "ORDERABLE" &&
    evaluateScalewayStockResponse({
      baseUrl: "https://api.scaleway.com",
      zone: "fr-par-1",
      offer: "EM-B220E-NVMe",
      subscriptionPeriod: "hourly",
      action: "replace",
      httpStatus: 200,
      rawBody: lowHourlyBody,
    }).status === "LOW_STOCK_BLOCK_REPLACE";

  const report = evaluateS11Spike({
    candidates: S11_CANDIDATE_MATRIX,
    scalewayBlueprintValidation,
    robotBlueprintValidation,
    stockPreflightVerified,
    incrementalSpendUsd: 0,
    prodOrInfraOrLegalFilesEdited: 0,
    adr355RemainsProposed: true,
    liveBaremetalBootVerified: false,
    armCUnparkBlocked: true,
    environmentReceipt: {
      localKvmProbe,
      terraformFmtCheck,
      generatedAt: new Date().toISOString(),
    },
  });

  return serializeS11Report(report);
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  try {
    const artifact = runS11Offline();
    process.stdout.write(artifact.json);
    process.stderr.write(`${artifact.verdictLine}\n`);
    process.exitCode = artifact.report.verdict === "PASS" ? 0 : 1;
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    process.stderr.write(`S11_OFFLINE_ERROR: ${msg}\n`);
    process.exitCode = 1;
  }
}
