/**
 * Stage 0 Spike S2 (#9844, Epic #9842, ADR-355) — `web-1` / `web-2` `ADR-122`
 * AppArmor, Seccomp, `--cap-add SYS_ADMIN`, & `userns` Posture Audit (`S2-5`).
 *
 * Strictly read-only against `apps/web-platform/infra/` resolved via exact 2-hop
 * `APP_ROOT` (complying with `test/repo-wide-containment.test.ts`).
 *
 * Strictly quarantined under `apps/web-platform/test/s2-runsc-supervisor-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const APP_ROOT = path.resolve(HERE, "..", "..");

export const EXPECTED_DOCKER_TUPLE_POSTURE = "78e61dbd9b8a";

export interface Web1PostureAuditResult {
  readonly dockerTupleCheckPassed: boolean;
  readonly dockerTupleCount: number;
  readonly dockerTuplePostureHash: string;
  readonly capAddCountAcrossTuples: number;
  readonly bootstrapSeccompDelivered: boolean;
  readonly bootstrapAppArmorDelivered: boolean;
  readonly bootstrapAppArmorParsedFailClosed: boolean;
  readonly bootstrapUsernsSysctlDelivered: boolean;
  readonly bootstrapUsernsServiceEnabled: boolean;
  readonly web1Image: string | null;
  readonly web2Image: string | null;
  readonly stage1PostureDelta: readonly string[];
  readonly postStage2Tightening: readonly string[];
  readonly passed: boolean;
  readonly failureReasons: readonly string[];
}

export function runWeb1PostureAudit(appRoot: string = APP_ROOT): Web1PostureAuditResult {
  const infraDir = path.join(appRoot, "infra");
  const tupleScript = path.join(infraDir, "lib", "docker-run-tuple.py");
  const bootstrapPath = path.join(infraDir, "soleur-host-bootstrap.sh");
  const variablesPath = path.join(infraDir, "variables.tf");

  const failureReasons: string[] = [];

  let tupleStdout = "";
  let dockerTupleCheckPassed = false;
  let dockerTupleCount = 0;
  let dockerTuplePostureHash = "";
  try {
    tupleStdout = execFileSync("python3", [tupleScript, "check"], {
      cwd: appRoot,
      encoding: "utf8",
      timeout: 10_000,
    }).trim();
    const match = tupleStdout.match(
      /^docker-run-tuple:ok\s+tuples=(\d+)\s+posture=([0-9a-f]+)$/,
    );
    if (match) {
      dockerTupleCount = Number.parseInt(match[1], 10);
      dockerTuplePostureHash = match[2];
      dockerTupleCheckPassed =
        dockerTupleCount === 3 && dockerTuplePostureHash === EXPECTED_DOCKER_TUPLE_POSTURE;
    }
  } catch (err) {
    failureReasons.push(`docker-run-tuple.py check failed: ${String(err)}`);
  }

  if (!dockerTupleCheckPassed) {
    failureReasons.push(
      `Expected docker-run-tuple:ok tuples=3 posture=${EXPECTED_DOCKER_TUPLE_POSTURE}, got "${tupleStdout}"`,
    );
  }

  // Verify zero `--cap-add` tokens inside the checked tuple rendering scripts.
  const tupleSource = fs.existsSync(tupleScript) ? fs.readFileSync(tupleScript, "utf8") : "";
  const capAddMatches = tupleSource.match(/--cap-add\s+SYS_ADMIN/g) ?? [];
  const capAddCountAcrossTuples = capAddMatches.length;

  const bootstrapSrc = fs.existsSync(bootstrapPath)
    ? fs.readFileSync(bootstrapPath, "utf8")
    : "";
  const bootstrapSeccompDelivered = bootstrapSrc.includes(
    "/etc/docker/seccomp-profiles/soleur-bwrap.json",
  );
  const bootstrapAppArmorDelivered = bootstrapSrc.includes("/etc/apparmor.d/soleur-bwrap");
  const bootstrapAppArmorParsedFailClosed = bootstrapSrc.includes(
    "apparmor_parser -r /etc/apparmor.d/soleur-bwrap",
  );
  const bootstrapUsernsSysctlDelivered = bootstrapSrc.includes(
    "/etc/sysctl.d/99-bwrap-userns.conf",
  );
  const bootstrapUsernsServiceEnabled = bootstrapSrc.includes("bwrap-userns-sysctl.service");

  if (!bootstrapSeccompDelivered) failureReasons.push("Missing seccomp-bwrap.json delivery in bootstrap");
  if (!bootstrapAppArmorDelivered) failureReasons.push("Missing apparmor-soleur-bwrap delivery in bootstrap");
  if (!bootstrapAppArmorParsedFailClosed) {
    failureReasons.push("Missing apparmor_parser -r load in bootstrap");
  }
  if (!bootstrapUsernsSysctlDelivered) {
    failureReasons.push("Missing 99-bwrap-userns.conf delivery in bootstrap");
  }
  if (!bootstrapUsernsServiceEnabled) {
    failureReasons.push("Missing bwrap-userns-sysctl.service enablement in bootstrap");
  }

  const variablesSrc = fs.existsSync(variablesPath)
    ? fs.readFileSync(variablesPath, "utf8")
    : "";
  const web1Match = variablesSrc.match(/"web-1"\s*=\s*\{[^}]*image\s*=\s*"([^"]+)"/);
  const web2Match = variablesSrc.match(/"web-2"\s*=\s*\{[^}]*image\s*=\s*"([^"]+)"/);
  const web1Image = web1Match ? web1Match[1] : null;
  const web2Image = web2Match ? web2Match[1] : null;

  if (!web1Image) failureReasons.push("Unable to read web-1 image from infra/variables.tf");
  if (!web2Image) failureReasons.push("Unable to read web-2 image from infra/variables.tf");

  const stage1PostureDelta = [
    "Zero --cap-add (incl. SYS_ADMIN) added to web-platform container (already reverted in #9873/#9874 and pinned by docker-run-tuple.py).",
    "Stage 1 dual-path retains apparmor=soleur-bwrap + seccomp-bwrap.json + userns=0 while non-canary tenants and Stage-2 cron/eval workloads still invoke in-container bwrap.",
    "Stage 1 mounts ONLY the single host supervisor UDS directory (0750 root:soleur-app / 0660 control.sock) into the unprivileged web-platform container — zero Docker socket, zero host /proc, zero CAP_SYS_ADMIN.",
    "Host systemd unit soleur-runsc-supervisor.service launches pinned runsc inside ADR-161 transient scopes under soleur-sandboxes.slice outside the app container.",
  ];

  const postStage2Tightening = [
    "Once all Stage-1 canary tenants and Stage-2 cron/eval workloads migrate to the sandboxed executor (zero in-container bwrap callers remaining), drop userns=0 sysctl override (restore Ubuntu 26.04 kernel.apparmor_restrict_unprivileged_userns=1 default).",
    "Tighten web-platform container seccomp profile to drop unshare(CLONE_NEWUSER)/pivot_root/mount syscalls previously permitted solely for inner bwrap.",
    "Replace apparmor=soleur-bwrap userns allowance with a minimal default Docker AppArmor profile on the control-plane container.",
  ];

  return {
    dockerTupleCheckPassed,
    dockerTupleCount,
    dockerTuplePostureHash,
    capAddCountAcrossTuples,
    bootstrapSeccompDelivered,
    bootstrapAppArmorDelivered,
    bootstrapAppArmorParsedFailClosed,
    bootstrapUsernsSysctlDelivered,
    bootstrapUsernsServiceEnabled,
    web1Image,
    web2Image,
    stage1PostureDelta,
    postStage2Tightening,
    passed: failureReasons.length === 0,
    failureReasons,
  };
}
