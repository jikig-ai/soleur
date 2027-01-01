/**
 * Stage 0 Spike S11 (#9866, Epic #9842, ADR-355) — Primary-Source Candidate Capability,
 * Repo IaC Hard-Rule Conformance, Unit Economics, and CLO Legal Matrix.
 *
 * Strictly quarantined under `apps/web-platform/test/s11-kvm-eu-iac-spike/`.
 * Zero production imports, zero live cloud calls, `$0.00` incremental spend.
 */
import { z } from "zod/v4";
import { SCALEWAY_CLOUD_INIT_MAX_CHARS } from "./iac-prototype";

export const S11_CANDIDATE_IDS = [
  "hetzner-robot-ax42",
  "scaleway-em-b220e-nvme",
  "hetzner-cloud-cpx32",
  "hyperscaler-nested-virt",
] as const;

export type S11CandidateId = (typeof S11_CANDIDATE_IDS)[number];

export const S11_IAC_HARD_RULES = [
  "hr-all-infrastructure-provisioning-servers",
  "hr-fresh-host-provisioning-reachable-from-terraform-apply",
  "hr-prod-host-config-change-immutable-redeploy",
  "hr-no-ssh-fallback-in-runbooks",
  "hr-every-new-terraform-root-must-include-an",
  "hr-tf-variable-no-operator-mint-default",
] as const;

export type S11IacRuleId = (typeof S11_IAC_HARD_RULES)[number];

export const S11CandidateSpecSchema = z.strictObject({
  id: z.enum(S11_CANDIDATE_IDS),
  displayName: z.string().min(1),
  providerEntity: z.string().min(1),
  euZones: z.array(z.string().min(1)).min(1),
  supportsDevKvm: z.boolean(),
  cpuSpec: z.string().min(1),
  ramGiB: z.number().positive(),
  storageSpec: z.string().min(1),
  officialTerraformRegistryProvider: z.boolean(),
  terraformProviderRef: z.string().min(1),
  nativeCloudInitSupported: z.boolean(),
  cloudInitMaxChars: z.number().int().nonnegative().nullable(),
  immutableRedeployWithoutSsh: z.boolean(),
  reinstallOnCloudInitEditNative: z.boolean(),
  perDcStockApiAvailable: z.boolean(),
  privateNetworkModel: z.string().min(1),
  localNvmeWipedOnReplace: z.boolean(),
  monthlyNetEur: z.number().nonnegative(),
  setupOrCommitmentEur: z.number().nonnegative(),
  hourlyNetEur: z.number().nonnegative().nullable(),
  adr355ReferenceMonthlyEur: z.number().nonnegative().nullable(),
  legalPostureCode: z.enum([
    "existing_cloud_avv_covered",
    "same_entity_robot_avv_unverified_d7_g1_avv",
    "net_new_eu_art28_subprocessor_9853",
    "net_new_us_subprocessor_chapter_v_9853",
  ]),
  hardRuleCompliance: z.record(z.enum(S11_IAC_HARD_RULES), z.boolean()),
  adr120DurableProdEligible: z.boolean(),
  verdict: z.enum([
    "PRIMARY_STAGE1_ARM_A_GVISOR",
    "NO_GO_UNDER_REPO_IAC_RULES",
    "CONDITIONAL_GO_PARKED_ARM_C",
    "DISQUALIFIED_COST_PERF_CHAPTER_V",
  ]),
  primarySourceNotes: z.string().min(1),
});

export type S11CandidateSpec = z.infer<typeof S11CandidateSpecSchema>;

const RAW_CANDIDATES: readonly S11CandidateSpec[] = [
  {
    id: "hetzner-robot-ax42",
    displayName: "Hetzner Robot AX42 (Dedicated Bare Metal)",
    providerEntity: "Hetzner Online GmbH (EU)",
    euZones: ["FSN", "HEL"],
    supportsDevKvm: true,
    cpuSpec: "AMD Ryzen 7 PRO 8700GE (8c/16t, AMD-V)",
    ramGiB: 64,
    storageSpec: "2x 512 GB NVMe SSD (local RAID1)",
    officialTerraformRegistryProvider: false,
    terraformProviderRef: "gen0sec/hetzner-robot v0.1.0 (absent from official Terraform Registry)",
    nativeCloudInitSupported: false,
    cloudInitMaxChars: null,
    immutableRedeployWithoutSsh: false,
    reinstallOnCloudInitEditNative: false,
    perDcStockApiAvailable: false,
    privateNetworkModel: "Hetzner vSwitch (VLAN 4000-4091, eu-central only, MTU 1400)",
    localNvmeWipedOnReplace: true,
    monthlyNetEur: 99.0,
    setupOrCommitmentEur: 49.0,
    hourlyNetEur: null,
    adr355ReferenceMonthlyEur: 97.3,
    legalPostureCode: "same_entity_robot_avv_unverified_d7_g1_avv",
    hardRuleCompliance: {
      "hr-all-infrastructure-provisioning-servers": false,
      "hr-fresh-host-provisioning-reachable-from-terraform-apply": false,
      "hr-prod-host-config-change-immutable-redeploy": false,
      "hr-no-ssh-fallback-in-runbooks": false,
      "hr-every-new-terraform-root-must-include-an": false,
      "hr-tf-variable-no-operator-mint-default": true,
    },
    adr120DurableProdEligible: false,
    verdict: "NO_GO_UNDER_REPO_IAC_RULES",
    primarySourceNotes:
      "Live catalog EUR 99.00/mo excl. VAT + EUR 49.00 setup (ADR-355 cites EUR 97.30/mo = $105.08/mo net @ 1.08 FX); requires Rescue SSH + installimage + POST_INSTALL NoCloud seed; no official TF Registry provider; no instant-orderable stock boolean; FSN/HEL only; ADR-120 limits Robot to <=1-week R&D soak.",
  },
  {
    id: "scaleway-em-b220e-nvme",
    displayName: "Scaleway Elastic Metal EM-B220E-NVMe",
    providerEntity: "Scaleway SAS (France, EU)",
    euZones: ["fr-par-1", "fr-par-2"],
    supportsDevKvm: true,
    cpuSpec: "AMD EPYC 7232P (8c/16t, AMD-V)",
    ramGiB: 64,
    storageSpec: "2x 1.02 TB NVMe SSD (local RAID1)",
    officialTerraformRegistryProvider: true,
    terraformProviderRef: "scaleway/scaleway ~> 2.91 (official Terraform Registry)",
    nativeCloudInitSupported: true,
    cloudInitMaxChars: SCALEWAY_CLOUD_INIT_MAX_CHARS,
    immutableRedeployWithoutSsh: true,
    reinstallOnCloudInitEditNative: false,
    perDcStockApiAvailable: true,
    privateNetworkModel: "Scaleway 10 Gbps Private Network VPC + encrypted tunnel to Hetzner Cloud",
    localNvmeWipedOnReplace: true,
    monthlyNetEur: 119.99,
    setupOrCommitmentEur: 119.99,
    hourlyNetEur: 0.333,
    adr355ReferenceMonthlyEur: null,
    legalPostureCode: "net_new_eu_art28_subprocessor_9853",
    hardRuleCompliance: {
      "hr-all-infrastructure-provisioning-servers": true,
      "hr-fresh-host-provisioning-reachable-from-terraform-apply": true,
      "hr-prod-host-config-change-immutable-redeploy": true,
      "hr-no-ssh-fallback-in-runbooks": true,
      "hr-every-new-terraform-root-must-include-an": true,
      "hr-tf-variable-no-operator-mint-default": true,
    },
    adr120DurableProdEligible: true,
    verdict: "CONDITIONAL_GO_PARKED_ARM_C",
    primarySourceNotes:
      "First-party scaleway/scaleway TF provider with cloud_init (127,998 chars), data.scaleway_baremetal_offer.stock, and hourly EUR 0.333/hr zero-commitment (~EUR 243.09/mo net = $315.04/mo VAT-incl., CTS-viable at N>=2) or monthly EUR 119.99/mo + EUR 119.99 commitment ($168.47/mo VAT-incl. 12m amort., requires OS-reinstall workflow instead of destroy/replace); reinstall_on_config_changes does NOT reinstall on cloud_init edits so lifecycle replace_triggered_by = [terraform_data.cloud_init_hash] is mandatory; net-new Art. 28 sub-processor gated on #9853.",
  },
  {
    id: "hetzner-cloud-cpx32",
    displayName: "Hetzner Cloud cpx32 (Stage-1 Arm A gVisor Primary)",
    providerEntity: "Hetzner Online GmbH (EU)",
    euZones: ["fsn1", "nbg1", "hel1"],
    supportsDevKvm: false,
    cpuSpec: "4 shared AMD EPYC vCPU (no nested /dev/kvm per vendor FAQ)",
    ramGiB: 8,
    storageSpec: "160 GB NVMe + attached 20 GB LUKS2 Cloud Volume",
    officialTerraformRegistryProvider: true,
    terraformProviderRef: "hetznercloud/hcloud (official Terraform Registry, in production)",
    nativeCloudInitSupported: true,
    cloudInitMaxChars: 32_768,
    immutableRedeployWithoutSsh: true,
    reinstallOnCloudInitEditNative: true,
    perDcStockApiAvailable: true,
    privateNetworkModel: "Native Hetzner Cloud Private Network (10.0.1.0/24)",
    localNvmeWipedOnReplace: false,
    monthlyNetEur: 29.99,
    setupOrCommitmentEur: 0,
    hourlyNetEur: 0.0481,
    adr355ReferenceMonthlyEur: null,
    legalPostureCode: "existing_cloud_avv_covered",
    hardRuleCompliance: {
      "hr-all-infrastructure-provisioning-servers": true,
      "hr-fresh-host-provisioning-reachable-from-terraform-apply": true,
      "hr-prod-host-config-change-immutable-redeploy": true,
      "hr-no-ssh-fallback-in-runbooks": true,
      "hr-every-new-terraform-root-must-include-an": true,
      "hr-tf-variable-no-operator-mint-default": true,
    },
    adr120DurableProdEligible: true,
    verdict: "PRIMARY_STAGE1_ARM_A_GVISOR",
    primarySourceNotes:
      "Vendor FAQ confirms nested /dev/kvm is unsupported; live expenses.md hel1 snapshot (2026-12-27): cpx32 EUR 29.99/mo (EUR 0.0481/hr) + IPv4 EUR 0.50/mo + 20 GB LUKS EUR 1.144/mo = EUR 31.634/mo net ($41.00/mo VAT-incl.; pre-reconciliation WBS net baseline was $39.58/mo); selected as Stage-1 Arm A primary via S0/S2 live hel1 cpx32 conformance (run 52849563741, CTO T1-T4 2026-12-31, existing 2026-03-19 Cloud Console AVV).",
  },
  {
    id: "hyperscaler-nested-virt",
    displayName: "Hyperscaler Nested Virt (AWS / GCP / Azure EU)",
    providerEntity: "US-parented Hyperscaler EU Subsidiary",
    euZones: ["eu-central-1", "europe-west3", "germanywestcentral"],
    supportsDevKvm: true,
    cpuSpec: "8 vCPU nested KVM (double VM-exit overhead)",
    ramGiB: 32,
    storageSpec: "Network block volume + ephemeral NVMe",
    officialTerraformRegistryProvider: true,
    terraformProviderRef: "hashicorp/aws | hashicorp/google | hashicorp/azurerm",
    nativeCloudInitSupported: true,
    cloudInitMaxChars: 16_384,
    immutableRedeployWithoutSsh: true,
    reinstallOnCloudInitEditNative: true,
    perDcStockApiAvailable: true,
    privateNetworkModel: "Cross-provider encrypted tunnel to Hetzner Cloud",
    localNvmeWipedOnReplace: true,
    monthlyNetEur: 420.0,
    setupOrCommitmentEur: 0,
    hourlyNetEur: 0.58,
    adr355ReferenceMonthlyEur: null,
    legalPostureCode: "net_new_us_subprocessor_chapter_v_9853",
    hardRuleCompliance: {
      "hr-all-infrastructure-provisioning-servers": true,
      "hr-fresh-host-provisioning-reachable-from-terraform-apply": true,
      "hr-prod-host-config-change-immutable-redeploy": true,
      "hr-no-ssh-fallback-in-runbooks": true,
      "hr-every-new-terraform-root-must-include-an": true,
      "hr-tf-variable-no-operator-mint-default": true,
    },
    adr120DurableProdEligible: true,
    verdict: "DISQUALIFIED_COST_PERF_CHAPTER_V",
    primarySourceNotes:
      "4-5x cost (~$400-600+/mo, breaches <40% CTS), nested double-VM-exit overhead compounding S1b file I/O, and US-parented Chapter V importer (DPF + EU SCCs Modules 2/3 + TIA + #9853).",
  },
];

export const S11_CANDIDATE_MATRIX: readonly S11CandidateSpec[] = RAW_CANDIDATES.map((c) =>
  S11CandidateSpecSchema.parse(c),
);

export const S11_ECONOMICS_MODEL = {
  expensesFixedPlatformCogsUsd: 414.59,
  expensesAllInFixedPlusRdFloorUsd: 1454.3,
  stage0CumulativeSpendUsd: 0.21,
  s11IncrementalSpendUsd: 0.0,
  eurToUsdFx: 1.08,
  vatRate: 0.2,
  armACpx32ServerNetEur: 29.99,
  armACpx32BundleNetEur: 31.634,
  armACpx32BundleMonthlyVatInclUsd: 41.0,
  armALegacyWbsNetUsd: 39.58,
  ax42LiveMonthlyNetEur: 99.0,
  ax42SetupNetEur: 49.0,
  ax42Adr355MonthlyNetEur: 97.3,
  ax42Adr355MonthlyNetUsd: 105.08,
  scalewayHourlyNetEur: 0.333,
  scalewayHourly24x7MonthlyVatInclUsd: 315.04,
  scalewayMonthlyNetEur: 119.99,
  scalewayCommitmentNetEur: 119.99,
  scalewayMonthlyAmortized12mVatInclUsd: 168.47,
  hyperscalerMonthlyFloorUsd: 400.0,
  betterStackUptimeUsed: 10,
  betterStackUptimeCap: 10,
  betterStackHeartbeatUsed: 18,
  betterStackHeartbeatArmedStepUp: 19,
  betterStackHeartbeatCap: 20,
  sentryCronMonthlyUsd: 0.78,
  ctsAnchorMonthlyUsd: 599.0,
  ctsByTenants: {
    n1: {
      armAPctOf599: 6.8,
      scalewayHourlyPctOf599: 52.6,
      scalewayMonthlyAmortPctOf599: 28.1,
    },
    n3: {
      armAPctOf599: 2.3,
      scalewayHourlyPctOf599: 17.5,
      scalewayMonthlyAmortPctOf599: 9.4,
    },
    n10: {
      armAPctOf599: 0.7,
      scalewayHourlyPctOf599: 5.3,
      scalewayMonthlyAmortPctOf599: 2.8,
    },
  },
  unparkGates: [
    "P1_TECHNICAL_TRIGGER_AND_S1B_VIRTIO_BLK_S9_DISCHARGE",
    "P2_OPERATOR_SPEND_REQUOTE_AND_COST_MODEL_REFRESH",
    "P3_CLO_9853_SUBPROCESSOR_OR_D7_G1_AVV_CLEARANCE",
    "P4_LIVE_PAID_BOOT_DESTROY_AND_KVM_CONFORMANCE",
  ],
  readyTimeBudgetSeconds: {
    scalewayEmB220eBootAndCloudInitMax: 900,
    scalewayEmB220eDestroyAndRecreateMax: 1200,
    hetznerRobotRescueInstallimageUnbounded: true,
  },
} as const;

export const S11_CLO_LEGAL_MATRIX = {
  quarantineStatus: "QUARANTINED / ZERO-TRIGGER",
  disclosedAs: "not-publicly-claimed" as const,
  tcVersion: "2.6.2",
  conditions: [
    "S11-CLO-C1",
    "S11-CLO-C2",
    "S11-CLO-C3",
    "S11-CLO-C4",
    "S11-CLO-C5",
    "S11-CLO-C6",
  ] as const,
  openLegalTrackers: ["#9853", "D7-G1-AVV"] as const,
  rulings: {
    L1: "Stage-0 S11 at $0.00 spend is QUARANTINED / ZERO-TRIGGER: zero personal data, zero live servers, zero edits to docs/legal, Eleventy mirrors, knowledge-base/legal, LEGAL_DOC_SHAS, TC_VERSION (2.6.2), or encryption-posture-ledger.json.",
    L2: "Hetzner Cloud is covered by the 2026-03-19 Cloud Console AVV (dpa-verification-memo.md -> Detailed Findings -> Hetzner Online GmbH); Hetzner Robot (same entity Hetzner Online GmbH, EU-only) is UNVERIFIED on file (D7-G1-AVV) and requires written Robot AVV verification/addendum, scope-note updates, conservative 30-day notice if active DPAs widen, and #13173 local-NVMe write-path audit before personal data.",
    L3: "Scaleway Elastic Metal (Scaleway SAS, France) is a net-new Art. 28 sub-processor blocked on 6 #9853 pre-personal-data gates: MSA/DPA, sub-processor chain/Chapter V check, 30-day advance notice, atomic lockstep legal updates, DPIA/TOM extension, and CLO attestation.",
    L4: "Hyperscalers (AWS/GCP/Azure) add net-new Art. 28 sub-processor onboarding AND a full GDPR Chapter V US-parented transfer package (DPF + EU SCCs Modules 2/3 + TIA) on top of all L3 gates.",
    L5: "brand_survival_threshold: none applies strictly to this $0.00 Stage-0 S11 PR; ADR-355, #9842, #9773, #9853, and any Arm C unpark PR stay locked at single-user incident.",
    L6: "All legal records cited by symbol/section anchor only (never line numbers); #9853 and D7-G1-AVV remain OPEN.",
  },
} as const;

export function validateCandidateMatrix(
  candidates: readonly S11CandidateSpec[] = S11_CANDIDATE_MATRIX,
): { readonly passed: boolean; readonly violations: readonly string[] } {
  const violations: string[] = [];
  const seen = new Set<S11CandidateId>();
  for (const c of candidates) {
    const parsed = S11CandidateSpecSchema.safeParse(c);
    if (!parsed.success) {
      violations.push(`candidate_schema_invalid:${c.id}`);
      continue;
    }
    if (seen.has(c.id)) {
      violations.push(`candidate_duplicate:${c.id}`);
      continue;
    }
    seen.add(c.id);
  }
  for (const requiredId of S11_CANDIDATE_IDS) {
    if (!seen.has(requiredId)) {
      violations.push(`candidate_missing:${requiredId}`);
    }
  }

  const robot = candidates.find((c) => c.id === "hetzner-robot-ax42");
  if (robot) {
    if (robot.verdict !== "NO_GO_UNDER_REPO_IAC_RULES") {
      violations.push("robot_verdict_must_be_no_go");
    }
    if (robot.officialTerraformRegistryProvider || robot.nativeCloudInitSupported) {
      violations.push("robot_capability_misrepresented");
    }
    if (robot.hardRuleCompliance["hr-no-ssh-fallback-in-runbooks"]) {
      violations.push("robot_false_ssh_rule_pass");
    }
    if (robot.adr120DurableProdEligible) {
      violations.push("robot_adr120_boundary_violated");
    }
    if (
      robot.monthlyNetEur !== S11_ECONOMICS_MODEL.ax42LiveMonthlyNetEur ||
      robot.setupOrCommitmentEur !== S11_ECONOMICS_MODEL.ax42SetupNetEur
    ) {
      violations.push("robot_economics_drift");
    }
  }

  const scaleway = candidates.find((c) => c.id === "scaleway-em-b220e-nvme");
  if (scaleway) {
    if (scaleway.verdict !== "CONDITIONAL_GO_PARKED_ARM_C") {
      violations.push("scaleway_verdict_must_be_conditional_parked");
    }
    if (!scaleway.supportsDevKvm || !scaleway.officialTerraformRegistryProvider) {
      violations.push("scaleway_capability_misrepresented");
    }
    if (scaleway.reinstallOnCloudInitEditNative) {
      violations.push("scaleway_cloud_init_reinstall_trap_obscured");
    }
    const allRulesTrue = S11_IAC_HARD_RULES.every((r) => scaleway.hardRuleCompliance[r]);
    if (!allRulesTrue) {
      violations.push("scaleway_missing_hard_rule_compliance");
    }
    if (
      scaleway.hourlyNetEur !== S11_ECONOMICS_MODEL.scalewayHourlyNetEur ||
      scaleway.monthlyNetEur !== S11_ECONOMICS_MODEL.scalewayMonthlyNetEur
    ) {
      violations.push("scaleway_economics_drift");
    }
  }

  const cloud = candidates.find((c) => c.id === "hetzner-cloud-cpx32");
  if (cloud) {
    if (cloud.supportsDevKvm || cloud.verdict !== "PRIMARY_STAGE1_ARM_A_GVISOR") {
      violations.push("hetzner_cloud_kvm_or_verdict_invalid");
    }
    if (cloud.monthlyNetEur !== S11_ECONOMICS_MODEL.armACpx32ServerNetEur) {
      violations.push("hetzner_cloud_economics_drift");
    }
  }

  const hyperscaler = candidates.find((c) => c.id === "hyperscaler-nested-virt");
  if (
    hyperscaler &&
    (hyperscaler.verdict !== "DISQUALIFIED_COST_PERF_CHAPTER_V" ||
      hyperscaler.legalPostureCode !== "net_new_us_subprocessor_chapter_v_9853")
  ) {
    violations.push("hyperscaler_verdict_or_legal_invalid");
  }

  return { passed: violations.length === 0, violations };
}
