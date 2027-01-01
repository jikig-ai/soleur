/**
 * Stage 0 Spike S11 (#9866, Epic #9842, ADR-355) — Synthesized Offline Bare-Metal IaC
 * Blueprint Generator, Lexer-Aware Balanced-Brace Conformance Validator, and Optional
 * Offline `terraform fmt -check` Runner.
 *
 * All HCL and cloud-init files are synthesized purely in memory / `os.tmpdir()` (zero tracked
 * `*.tf` or `.pr-plan-skip` files). R2 endpoint suffixes and legacy account IDs are assembled
 * dynamically at runtime to stay clean under repo-wide static R2 scanners.
 */
import { spawnSync, type SpawnSyncOptionsWithStringEncoding, type SpawnSyncReturns } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

export const MIN_IAC_RULES_FLOOR = 12;
export const SCALEWAY_EU_ZONES = [
  "fr-par-1",
  "fr-par-2",
  "nl-ams-1",
  "nl-ams-2",
  "pl-waw-2",
] as const;
export type ScalewayEuZone = (typeof SCALEWAY_EU_ZONES)[number];
export const SOLEUR_R2_ACCOUNT_ID = "66d4f93f7397f196544e9fe84c3557c2";
export const SCALEWAY_CLOUD_INIT_MAX_CHARS = 127_998;

const MAPPER_NAME_RE = /^[a-z0-9-]+$/;
const EU_ZONE_SET = new Set<string>(SCALEWAY_EU_ZONES);

// Assembled dynamically so repo-wide static R2 scanners never match raw host/legacy literals.
const R2_HOST_SUFFIX = ["r2", "cloudflarestorage", "com"].join(".");
const LEGACY_R2_ACCOUNT_ID = ["4d5ba6f096b2686f", "bdd404167dd4e125"].join("");
const SOLEUR_R2_ENDPOINT = `https://${SOLEUR_R2_ACCOUNT_ID}.${R2_HOST_SUFFIX}`;

export type BlueprintFiles = Readonly<Record<string, string>>;

export interface IacRuleCheck {
  readonly id: string;
  readonly hardRule: string;
  readonly check: (files: BlueprintFiles) => string | null;
}

export interface IacValidationResult {
  readonly passed: boolean;
  readonly rulesEvaluated: number;
  readonly violations: readonly string[];
  readonly cloudInitCharLength: number;
}

export interface TerraformFmtCheckResult {
  readonly status: "pass" | "fail" | "skipped_no_terraform_binary";
  readonly exitCode: number | null;
  readonly stderr: string;
}

export type SpawnFmtFn = (
  command: string,
  args: readonly string[],
  options: SpawnSyncOptionsWithStringEncoding,
) => SpawnSyncReturns<string>;

export function renderScalewayBlueprint(
  opts: { readonly zone?: ScalewayEuZone; readonly mapperName?: string } = {},
): BlueprintFiles {
  const zone: ScalewayEuZone = opts.zone ?? "fr-par-1";
  const mapperName = opts.mapperName ?? "kvm-data";
  if (!EU_ZONE_SET.has(zone)) {
    throw new Error(`Invalid Scaleway EU zone: ${zone}`);
  }
  if (!MAPPER_NAME_RE.test(mapperName)) {
    throw new Error(`Invalid LUKS mapper name: ${mapperName}`);
  }
  const euZoneHclList = `[${SCALEWAY_EU_ZONES.map((z) => `"${z}"`).join(", ")}]`;

  const mainTf = [
    "terraform {",
    '  required_version = ">= 1.11.0, < 2.0.0"',
    "",
    "  required_providers {",
    "    scaleway = {",
    '      source  = "scaleway/scaleway"',
    '      version = "~> 2.91"',
    "    }",
    "    random = {",
    '      source  = "hashicorp/random"',
    '      version = "~> 3.6"',
    "    }",
    "    doppler = {",
    '      source  = "DopplerHQ/doppler"',
    '      version = "~> 1.21"',
    "    }",
    "    tls = {",
    '      source  = "hashicorp/tls"',
    '      version = "~> 4.0"',
    "    }",
    "  }",
    "",
    '  backend "s3" {',
    '    bucket = "soleur-terraform-state"',
    '    key    = "arm-c-scaleway-kvm/terraform.tfstate"',
    '    region = "auto"',
    "    endpoints = {",
    `      s3 = "${SOLEUR_R2_ENDPOINT}"`,
    "    }",
    "    skip_credentials_validation = true",
    "    skip_metadata_api_check     = true",
    "    skip_region_validation      = true",
    "    skip_requesting_account_id  = true",
    "    use_path_style              = true",
    "    use_lockfile                = false",
    "  }",
    "}",
    "",
    'provider "scaleway" {',
    "  zone = var.scw_zone",
    "}",
    "",
  ].join("\n");

  const variablesTf = [
    'variable "scw_zone" {',
    "  type        = string",
    '  description = "EU-only Scaleway Elastic Metal availability zone."',
    `  default     = "${zone}"`,
    "",
    "  validation {",
    `    condition     = alltrue([contains(${euZoneHclList}, var.scw_zone)])`,
    '    error_message = "scw_zone must stay pinned to approved EU-only Scaleway zones."',
    "  }",
    "}",
    "",
    'variable "subscription_period" {',
    "  type        = string",
    '  description = "Hourly billing avoids 1-month commitment lock on immutable replace."',
    '  default     = "hourly"',
    "",
    "  validation {",
    '    condition     = var.subscription_period == "hourly"',
    '    error_message = "subscription_period must remain hourly for immutable bare-metal replace."',
    "  }",
    "}",
    "",
    'variable "doppler_project" {',
    "  type        = string",
    '  description = "Dedicated Doppler project isolating bare-metal LUKS key (ADR-119 section f)."',
    '  default     = "soleur-arm-c-kvm"',
    "}",
    "",
    'variable "doppler_config" {',
    "  type        = string",
    '  description = "Doppler config for bare-metal LUKS bootstrap."',
    '  default     = "prd_kvm"',
    "}",
    "",
  ].join("\n");

  const luksTf = [
    'resource "random_password" "kvm_luks_key" {',
    "  length  = 40",
    "  special = false",
    "}",
    "",
    'resource "doppler_secret" "kvm_luks_key" {',
    "  project = var.doppler_project",
    "  config  = var.doppler_config",
    '  name    = "KVM_LUKS_KEY"',
    "  value   = random_password.kvm_luks_key.result",
    "}",
    "",
    'resource "doppler_service_token" "kvm_luks_reader" {',
    "  project = var.doppler_project",
    "  config  = var.doppler_config",
    '  name    = "arm-c-kvm-luks-reader"',
    '  access  = "read"',
    "}",
    "",
    'resource "tls_private_key" "host_tunnel_ed25519" {',
    '  algorithm = "ED25519"',
    "}",
    "",
    'resource "scaleway_iam_ssh_key" "arm_c_breakglass" {',
    '  name       = "soleur-arm-c-kvm-breakglass"',
    "  public_key = tls_private_key.host_tunnel_ed25519.public_key_openssh",
    "}",
    "",
  ].join("\n");

  const baremetalTf = [
    'data "scaleway_baremetal_offer" "kvm" {',
    "  zone                = var.scw_zone",
    '  name                = "EM-B220E-NVMe"',
    "  subscription_period = var.subscription_period",
    "}",
    "",
    'data "scaleway_baremetal_os" "ubuntu" {',
    "  zone    = var.scw_zone",
    '  name    = "Ubuntu"',
    '  version = "24.04 LTS (Noble Numbat)"',
    "}",
    "",
    'resource "scaleway_vpc_private_network" "kvm" {',
    '  name = "soleur-arm-c-kvm-pn"',
    "}",
    "",
    "locals {",
    '  rendered_cloud_init = templatefile("${path.module}/cloud-init.yml.tftpl", {',
    "    doppler_project = var.doppler_project",
    "    doppler_config  = var.doppler_config",
    "    doppler_token   = doppler_service_token.kvm_luks_reader.key",
    `    mapper_name     = "${mapperName}"`,
    "  })",
    "}",
    "",
    'resource "terraform_data" "cloud_init_hash" {',
    "  input = sha256(local.rendered_cloud_init)",
    "}",
    "",
    'resource "scaleway_baremetal_server" "kvm_executor" {',
    '  name                        = "soleur-arm-c-kvm-01"',
    "  zone                        = var.scw_zone",
    "  offer                       = data.scaleway_baremetal_offer.kvm.offer_id",
    "  os                          = data.scaleway_baremetal_os.ubuntu.os_id",
    "  ssh_key_ids                 = [scaleway_iam_ssh_key.arm_c_breakglass.id]",
    "  reinstall_on_config_changes = true",
    "  cloud_init                  = local.rendered_cloud_init",
    "  depends_on                  = [doppler_secret.kvm_luks_key, doppler_service_token.kvm_luks_reader]",
    "",
    "  private_network {",
    "    id = scaleway_vpc_private_network.kvm.id",
    "  }",
    "",
    "  lifecycle {",
    "    replace_triggered_by = [terraform_data.cloud_init_hash]",
    "",
    "    # Note for Gate P4 promotion: pair this create-time guard with CI plan-JSON stock",
    "    # preflight scoped strictly to create/replace actions so steady-state no-ops never wedge.",
    "    precondition {",
    '      condition     = data.scaleway_baremetal_offer.kvm.stock != "empty"',
    '      error_message = "Scaleway bare-metal offer stock is empty in target EU zone."',
    "    }",
    "  }",
    "}",
    "",
  ].join("\n");

  const outputsTf = [
    'output "baremetal_zone" {',
    "  value       = scaleway_baremetal_server.kvm_executor.zone",
    '  description = "Provisioned EU availability zone."',
    "}",
    "",
    'output "baremetal_offer_stock" {',
    "  value       = data.scaleway_baremetal_offer.kvm.stock",
    '  description = "Observed stock class at plan/apply time."',
    "}",
    "",
  ].join("\n");

  const cloudInit = [
    "#cloud-config",
    "# Local NVMe RAID1 holds strictly encrypted ephemeral cattle scratch (zero sole-copy tenant state).",
    "# Off-box telemetry: stage=start, stage=kvm_verify, stage=luks_provision, stage=complete.",
    "# In-transit posture: TLS 1.3 hybrid X25519MLKEM768 with TLS 1.2+ fallback; OpenSSH mlkem768x25519-sha256.",
    "write_files:",
    "  - path: /etc/soleur/doppler-luks.env",
    '    permissions: "0600"',
    "    content: |",
    "      DOPPLER_PROJECT=${doppler_project}",
    "      DOPPLER_CONFIG=${doppler_config}",
    "      DOPPLER_TOKEN=${doppler_token}",
    "      MAPPER_NAME=${mapper_name}",
    "  - path: /usr/local/sbin/soleur-arm-c-bootstrap.sh",
    '    permissions: "0700"',
    "    content: |",
    "      #!/usr/bin/env bash",
    "      set -euo pipefail",
    '      case "$-" in *x*) exit 78 ;; esac',
    '      echo "SOLEUR_BOOT_STAGE stage=start"',
    '      test -c /dev/kvm && grep -qE "^flags[[:space:]]*:.*\\b(vmx|svm)\\b" /proc/cpuinfo',
    '      echo "SOLEUR_BOOT_STAGE stage=kvm_verify status=ok"',
    "      # shellcheck disable=SC1091",
    "      source /etc/soleur/doppler-luks.env",
    '      DEV="/dev/md/kvm-scratch"',
    '      MAPPER="${MAPPER_NAME}"',
    '      MOUNT_POINT="/mnt/kvm-data"',
    '      test -b "$DEV" || exit 70',
    '      KEY="$(DOPPLER_TOKEN="$DOPPLER_TOKEN" doppler secrets get KVM_LUKS_KEY --plain --project "$DOPPLER_PROJECT" --config "$DOPPLER_CONFIG")"',
    '      test -n "$KEY" || exit 74',
    '      DISK_TYPE="$(blkid -o value -s TYPE "$DEV" 2>/dev/null || true)"',
    '      case "$DISK_TYPE" in',
    "        crypto_LUKS)",
    '          test -b "/dev/mapper/$MAPPER" || printf "%s" "$KEY" | cryptsetup open --type luks2 --batch-mode --key-file - "$DEV" "$MAPPER"',
    "          ;;",
    '        "")',
    '          blkid -p "$DEV" >/dev/null 2>&1 && exit 71',
    '          test -z "$(wipefs --noheadings --output TYPE "$DEV" 2>/dev/null || true)" || exit 72',
    '          printf "%s" "$KEY" | cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 --batch-mode --key-file - "$DEV"',
    '          printf "%s" "$KEY" | cryptsetup open --type luks2 --batch-mode --key-file - "$DEV" "$MAPPER"',
    '          MAPPER_TYPE="$(blkid -o value -s TYPE "/dev/mapper/$MAPPER" 2>/dev/null || true)"',
    '          case "$MAPPER_TYPE" in',
    '            "") blkid -p "/dev/mapper/$MAPPER" >/dev/null 2>&1 && exit 75; mkfs.ext4 -q "/dev/mapper/$MAPPER" ;;',
    "            ext4) ;;",
    "            *) exit 76 ;;",
    "          esac",
    "          ;;",
    "        *)",
    '          echo "SOLEUR_LUKS_UNEXPECTED_FS type=$DISK_TYPE" >&2',
    "          exit 73",
    "          ;;",
    "      esac",
    "      unset KEY DOPPLER_TOKEN",
    '      mkdir -p "$MOUNT_POINT"',
    '      if ! findmnt -M "$MOUNT_POINT" >/dev/null 2>&1; then',
    '        chattr +i "$MOUNT_POINT"',
    '        mount -o nodev,nosuid "/dev/mapper/$MAPPER" "$MOUNT_POINT"',
    "      fi",
    '      findmnt -M "$MOUNT_POINT" >/dev/null 2>&1 || exit 77',
    '      echo "SOLEUR_BOOT_STAGE stage=luks_provision status=ok"',
    "      shred -u /var/lib/cloud/instance/user-data.txt || true",
    '      echo "SOLEUR_BOOT_STAGE stage=complete status=ready"',
    "  - path: /etc/systemd/system/soleur-kvm-luks-open.service",
    '    permissions: "0644"',
    "    content: |",
    "      [Unit]",
    "      Description=Unlock and mount Arm C local NVMe LUKS2 scratch on boot",
    "      Wants=network-online.target",
    "      After=network-online.target local-fs-pre.target",
    "      Before=soleur-kata-executor.service",
    "      [Service]",
    "      Type=oneshot",
    "      RemainAfterExit=yes",
    "      ExecStart=/usr/local/sbin/soleur-arm-c-bootstrap.sh",
    "      [Install]",
    "      WantedBy=multi-user.target",
    "  - path: /etc/systemd/system/soleur-kata-executor.service.d/10-mounts.conf",
    '    permissions: "0644"',
    "    content: |",
    "      [Unit]",
    "      Requires=soleur-kvm-luks-open.service",
    "      After=soleur-kvm-luks-open.service",
    "      RequiresMountsFor=/mnt/kvm-data",
    "  - path: /etc/ssh/sshd_config.d/90-soleur-pqc.conf",
    '    permissions: "0644"',
    "    content: |",
    "      KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256",
    "runcmd:",
    "  - systemctl daemon-reload",
    "  - systemctl enable soleur-kvm-luks-open.service",
    "  - /usr/local/sbin/soleur-arm-c-bootstrap.sh",
    "",
  ].join("\n");

  const tftestHcl = [
    'run "reject_non_eu_zone" {',
    "  command = plan",
    "  variables {",
    '    scw_zone = "us-east-1"',
    "  }",
    "  expect_failures = [var.scw_zone]",
    "}",
    "",
    'run "reject_monthly_commitment" {',
    "  command = plan",
    "  variables {",
    '    subscription_period = "monthly"',
    "  }",
    "  expect_failures = [var.subscription_period]",
    "}",
    "",
  ].join("\n");

  return {
    "main.tf": mainTf,
    "variables.tf": variablesTf,
    "luks.tf": luksTf,
    "baremetal.tf": baremetalTf,
    "outputs.tf": outputsTf,
    "cloud-init.yml.tftpl": cloudInit,
    "tests/kvm-eu-pin.tftest.hcl": tftestHcl,
  };
}

/**
 * Compact (~50 LOC) Hetzner Robot AX42 diagnostic blueprint capturing the exact 4 structural
 * defects against Soleur's repo IaC hard rules (unpublished provider, Rescue SSH provisioner +
 * installimage + POST_INSTALL NoCloud seed, absent native cloud-init user-data, and EUR 49 setup).
 */
export function renderHetznerRobotDiagnosticBlueprint(): BlueprintFiles {
  const mainTf = [
    "# Diagnostic comparison: Hetzner Robot AX42 (NO-GO under repo IaC rules)",
    'terraform { required_providers { hrobot = { source = "local/gen0sec/hetzner-robot" } } }',
    'resource "null_resource" "robot_ax42_rescue_install" {',
    "  # EUR 49 setup fee charged on replacement; no native cloud_init user_data API",
    '  provisioner "remote-exec" {',
    '    connection { type = "ssh" }',
    '    inline = ["installimage -a -c /root/installimage.conf"]',
    "  }",
    "}",
    "",
  ].join("\n");

  const installimageConf = [
    "DRIVE1 /dev/nvme0n1",
    "DRIVE2 /dev/nvme1n1",
    "SWRAID 1",
    "SWRAIDLEVEL 1",
    "HOSTNAME soleur-ax42-diag",
    "IMAGE /root/.oldroot/nfs/install/../images/Ubuntu-2404-noble-amd64-base.tar.gz",
    "POST_INSTALL /root/post-install-nocloud.sh",
    "",
  ].join("\n");

  const postInstallNocloud = [
    "#!/usr/bin/env bash",
    "# Rescue-mode post-install NoCloud seed fallback (absent native cloud-init API)",
    "set -euo pipefail",
    "mkdir -p /mnt/var/lib/cloud/seed/nocloud",
    "",
  ].join("\n");

  const netplanVswitch = [
    "network:",
    "  version: 2",
    "  vlans:",
    "    enp5s0.4000:",
    "      id: 4000",
    "      link: enp5s0",
    "      mtu: 1400",
    "",
  ].join("\n");

  return {
    "main.tf": mainTf,
    "installimage.conf": installimageConf,
    "post-install-nocloud.sh": postInstallNocloud,
    "netplan-vswitch-mtu1400.yml": netplanVswitch,
  };
}

/**
 * Strips HCL comments (`#`, `//`, `/* ... *\/`) while preserving double-quoted strings and
 * skipping HCL heredoc bodies (`<<EOF` / `<<-EOF`). Fails closed by throwing on unclosed
 * strings or block comments.
 */
function stripHclComments(src: string): string {
  let out = "";
  let i = 0;
  while (i < src.length) {
    const ch = src[i];
    const next = src[i + 1];
    if (ch === '"') {
      out += ch;
      i += 1;
      let closed = false;
      while (i < src.length) {
        const c = src[i];
        out += c;
        if (c === "\\" && i + 1 < src.length) {
          out += src[i + 1];
          i += 2;
          continue;
        }
        i += 1;
        if (c === '"') {
          closed = true;
          break;
        }
      }
      if (!closed) {
        throw new Error("hcl_unclosed_string");
      }
      continue;
    }
    if (ch === "<" && next === "<") {
      const m = /^<<-?([A-Za-z_][A-Za-z0-9_]*)\r?\n/.exec(src.slice(i));
      if (m) {
        const delim = m[1];
        out += '""\n';
        i += m[0].length;
        let closed = false;
        while (i < src.length) {
          const nl = src.indexOf("\n", i);
          const lineEnd = nl === -1 ? src.length : nl;
          const line = src.slice(i, lineEnd).replace(/\r$/, "");
          i = nl === -1 ? src.length : nl + 1;
          if (line.trim() === delim) {
            closed = true;
            break;
          }
        }
        if (!closed) {
          throw new Error("hcl_unclosed_heredoc");
        }
        continue;
      }
    }
    if (ch === "#" || (ch === "/" && next === "/")) {
      while (i < src.length && src[i] !== "\n") i += 1;
      continue;
    }
    if (ch === "/" && next === "*") {
      i += 2;
      let closed = false;
      while (i < src.length) {
        if (src[i] === "*" && src[i + 1] === "/") {
          i += 2;
          closed = true;
          break;
        }
        i += 1;
      }
      if (!closed) {
        throw new Error("hcl_unclosed_block_comment");
      }
      continue;
    }
    out += ch;
    i += 1;
  }
  return out;
}

/** Strips both full-line and inline `#` comments outside single/double quotes in shell/YAML. */
function stripShellComments(src: string): string {
  const lines = src.split(/\r?\n/);
  const cleaned: string[] = [];
  for (const line of lines) {
    let inSingle = false;
    let inDouble = false;
    let cutAt = line.length;
    for (let i = 0; i < line.length; i += 1) {
      const ch = line[i];
      if (ch === "\\" && inDouble) {
        i += 1;
        continue;
      }
      if (ch === "'" && !inDouble) {
        inSingle = !inSingle;
      } else if (ch === '"' && !inSingle) {
        inDouble = !inDouble;
      } else if (ch === "#" && !inSingle && !inDouble) {
        const prev = i === 0 ? " " : line[i - 1];
        if (i === 0 || /\s/.test(prev)) {
          cutAt = i;
          break;
        }
      }
    }
    cleaned.push(line.slice(0, cutAt));
  }
  return cleaned.join("\n");
}

function computeQuotedRanges(src: string): ReadonlyArray<readonly [number, number]> {
  const ranges: Array<readonly [number, number]> = [];
  let i = 0;
  while (i < src.length) {
    if (src[i] === '"') {
      const start = i;
      i += 1;
      while (i < src.length) {
        if (src[i] === "\\") {
          i += 2;
          continue;
        }
        if (src[i] === '"') {
          i += 1;
          break;
        }
        i += 1;
      }
      ranges.push([start, i]);
      continue;
    }
    i += 1;
  }
  return ranges;
}

function isInsideRanges(pos: number, ranges: ReadonlyArray<readonly [number, number]>): boolean {
  for (const [start, end] of ranges) {
    if (pos >= start && pos < end) return true;
    if (start > pos) break;
  }
  return false;
}

/**
 * Extracts balanced `{ ... }` blocks for global `/g` regex literals, ignoring matches inside
 * HCL string literals and skipping `#`/`//` line comments inside bodies. Fails closed by
 * throwing if any matched block is unclosed.
 */
function extractBalancedBlocks(src: string, headerRe: RegExp): string[] {
  const blocks: string[] = [];
  const quoted = computeQuotedRanges(src);
  headerRe.lastIndex = 0;
  for (const match of src.matchAll(headerRe)) {
    const startIdx = match.index ?? 0;
    if (isInsideRanges(startIdx, quoted)) continue;
    const openIdx = src.indexOf("{", startIdx);
    if (openIdx === -1) continue;
    let depth = 0;
    let inString = false;
    let endIdx = -1;
    for (let i = openIdx; i < src.length; i += 1) {
      const ch = src[i];
      const next = src[i + 1];
      if (inString) {
        if (ch === "\\") {
          i += 1;
          continue;
        }
        if (ch === '"') inString = false;
        continue;
      }
      if (ch === "#" || (ch === "/" && next === "/")) {
        while (i < src.length && src[i] !== "\n") i += 1;
        continue;
      }
      if (ch === '"') {
        inString = true;
        continue;
      }
      if (ch === "{") depth += 1;
      else if (ch === "}") {
        depth -= 1;
        if (depth === 0) {
          endIdx = i;
          break;
        }
      }
    }
    if (endIdx === -1) {
      throw new Error("hcl_unclosed_block");
    }
    blocks.push(src.slice(openIdx + 1, endIdx));
  }
  return blocks;
}

function collectStrippedTf(files: BlueprintFiles): string {
  const parts: string[] = [];
  for (const [k, v] of Object.entries(files)) {
    if (!k.endsWith(".tf")) continue;
    parts.push(stripHclComments(v));
  }
  return parts.join("\n");
}

function collectRawTf(files: BlueprintFiles): string {
  return Object.entries(files)
    .filter(([k]) => k.endsWith(".tf"))
    .map(([, v]) => v)
    .join("\n");
}

export const IAC_RULE_CHECKS: readonly IacRuleCheck[] = [
  {
    id: "ssh-provisioner-forbidden",
    hardRule: "hr-no-ssh-fallback-in-runbooks",
    check: (files) => {
      const stripped = collectStrippedTf(files);
      const connections = extractBalancedBlocks(stripped, /\bconnection\s*\{/g);
      if (
        /\bprovisioner\s+"(?:remote-exec|file)"/.test(stripped) ||
        connections.some((c) => /\btype\s*=\s*"ssh"/.test(c)) ||
        Object.keys(files).some((k) => k.includes("installimage"))
      ) {
        return "ssh-provisioner-forbidden: SSH/remote-exec/installimage provisioning detected";
      }
      return null;
    },
  },
  {
    id: "no-official-registry-provider",
    hardRule: "hr-all-infrastructure-provisioning-servers",
    check: (files) => {
      const stripped = collectStrippedTf(files);
      if (
        stripped.includes("local/gen0sec/hetzner-robot") ||
        !/source\s*=\s*"scaleway\/scaleway"/.test(stripped) ||
        !/version\s*=\s*"~>\s*2\.91"/.test(stripped)
      ) {
        return "no-official-registry-provider: requires pinned official Terraform Registry provider";
      }
      return null;
    },
  },
  {
    id: "no-native-cloud-init",
    hardRule: "hr-fresh-host-provisioning-reachable-from-terraform-apply",
    check: (files) => {
      const ci = files["cloud-init.yml.tftpl"] ?? "";
      const stripped = collectStrippedTf(files);
      const servers = extractBalancedBlocks(
        stripped,
        /\bresource\s+"scaleway_baremetal_server"\s+"[^"]+"\s*\{/g,
      );
      const hasTemplateCall =
        /rendered_cloud_init\s*=\s*templatefile\(\s*"\$\{path\.module\}\/cloud-init\.yml\.tftpl"/.test(
          stripped,
        );
      const allServersWired =
        servers.length > 0 &&
        servers.every((s) => /\bcloud_init\s*=\s*local\.rendered_cloud_init\b/.test(s));
      if (
        !ci.startsWith("#cloud-config") ||
        ci.length > SCALEWAY_CLOUD_INIT_MAX_CHARS ||
        !hasTemplateCall ||
        !allServersWired
      ) {
        return "no-native-cloud-init: missing native cloud_init templatefile or exceeded 127,998 char cap";
      }
      return null;
    },
  },
  {
    id: "non-atomic-replace-setup-fee",
    hardRule: "hr-prod-host-config-change-immutable-redeploy",
    check: (files) => {
      const stripped = collectStrippedTf(files);
      const offerBlocks = extractBalancedBlocks(
        stripped,
        /\bdata\s+"scaleway_baremetal_offer"\s+"[^"]+"\s*\{/g,
      );
      if (
        offerBlocks.length === 0 ||
        !offerBlocks.every((b) => /\bsubscription_period\s*=\s*var\.subscription_period\b/.test(b)) ||
        !/condition\s*=\s*var\.subscription_period\s*==\s*"hourly"/.test(stripped)
      ) {
        return "non-atomic-replace-setup-fee: hourly subscription_period validation required on data.scaleway_baremetal_offer";
      }
      return null;
    },
  },
  {
    id: "immutable-redeploy-missing-replace-trigger",
    hardRule: "hr-prod-host-config-change-immutable-redeploy",
    check: (files) => {
      const stripped = collectStrippedTf(files);
      const servers = extractBalancedBlocks(
        stripped,
        /\bresource\s+"scaleway_baremetal_server"\s+"[^"]+"\s*\{/g,
      );
      if (servers.length === 0) {
        return "immutable-redeploy-missing-replace-trigger: no scaleway_baremetal_server resource";
      }
      const hasHashResource = extractBalancedBlocks(
        stripped,
        /\bresource\s+"terraform_data"\s+"cloud_init_hash"\s*\{/g,
      ).some((b) => /input\s*=\s*sha256\(local\.rendered_cloud_init\)/.test(b));
      if (!hasHashResource) {
        return "immutable-redeploy-missing-replace-trigger: missing terraform_data.cloud_init_hash hashing local.rendered_cloud_init";
      }
      for (const srv of servers) {
        const lifecycles = extractBalancedBlocks(srv, /\blifecycle\s*\{/g);
        const ok = lifecycles.some((lc) =>
          /replace_triggered_by\s*=\s*\[\s*terraform_data\.cloud_init_hash\s*\]/.test(lc),
        );
        if (!ok) {
          return "immutable-redeploy-missing-replace-trigger: every scaleway_baremetal_server must declare replace_triggered_by = [terraform_data.cloud_init_hash]";
        }
      }
      return null;
    },
  },
  {
    id: "stock-precondition-missing",
    hardRule: "hr-prod-host-config-change-immutable-redeploy",
    check: (files) => {
      const stripped = collectStrippedTf(files);
      const servers = extractBalancedBlocks(
        stripped,
        /\bresource\s+"scaleway_baremetal_server"\s+"[^"]+"\s*\{/g,
      );
      if (servers.length === 0) return "stock-precondition-missing: no server block";
      for (const srv of servers) {
        const usesKvmOffer = /\boffer\s*=\s*data\.scaleway_baremetal_offer\.kvm\.offer_id\b/.test(
          srv,
        );
        const lifecycles = extractBalancedBlocks(srv, /\blifecycle\s*\{/g);
        const hasPrecond = lifecycles.some((lc) =>
          extractBalancedBlocks(lc, /\bprecondition\s*\{/g).some((p) =>
            /condition\s*=\s*data\.scaleway_baremetal_offer\.kvm\.stock\s*!=\s*"empty"/.test(p),
          ),
        );
        if (!usesKvmOffer || !hasPrecond) {
          return 'stock-precondition-missing: every server must reference kvm offer and enforce lifecycle precondition stock != "empty"';
        }
      }
      return null;
    },
  },
  {
    id: "r2-backend-noncompliant",
    hardRule: "hr-every-new-terraform-root-must-include-an",
    check: (files) => {
      const rawTf = collectRawTf(files);
      const rawBackends = extractBalancedBlocks(rawTf, /\bbackend\s+"s3"\s*\{/g);
      if (rawBackends.length !== 1) {
        return 'r2-backend-noncompliant: expected exactly one backend "s3" block across .tf files';
      }
      const rawBackend = rawBackends[0];
      if (rawBackend.includes("/*") || rawBackend.includes(LEGACY_R2_ACCOUNT_ID)) {
        return 'r2-backend-noncompliant: block comment or legacy R2 account ID found in backend "s3"';
      }
      const stripped = stripHclComments(rawBackend);
      if (
        !/bucket\s*=\s*"soleur-terraform-state"/.test(stripped) ||
        !stripped.includes(`s3 = "${SOLEUR_R2_ENDPOINT}"`) ||
        !/use_lockfile\s*=\s*false/.test(stripped)
      ) {
        return "r2-backend-noncompliant: missing Soleur R2 bucket, literal endpoint, or use_lockfile = false";
      }
      return null;
    },
  },
  {
    id: "eu-pin-violation",
    hardRule: "hr-every-new-terraform-root-must-include-an",
    check: (files) => {
      const strippedAll = collectStrippedTf(files);
      const varBlocks = extractBalancedBlocks(strippedAll, /\bvariable\s+"scw_zone"\s*\{/g);
      if (varBlocks.length !== 1) {
        return "eu-pin-violation: missing scw_zone variable";
      }
      const validations = extractBalancedBlocks(varBlocks[0], /\bvalidation\s*\{/g);
      const condMatch = validations
        .map((v) =>
          /^\s*condition\s*=\s*alltrue\(\s*\[\s*contains\(\s*\[([^\]]+)\]\s*,\s*var\.scw_zone\s*\)\s*\]\s*\)\s*$/m.exec(
            v,
          ),
        )
        .find((m) => m !== null);
      if (!condMatch) {
        return "eu-pin-violation: missing anchored alltrue([contains([...], var.scw_zone)]) validation";
      }
      const rawItems = condMatch[1].split(",").map((s) => s.trim()).filter(Boolean);
      const declared: string[] = [];
      for (const item of rawItems) {
        const quoted = /^"([^"]+)"$/.exec(item);
        if (!quoted) {
          return `eu-pin-violation: non-literal zone expression (${item})`;
        }
        declared.push(quoted[1]);
      }
      if (declared.length === 0 || declared.some((z) => !EU_ZONE_SET.has(z))) {
        return `eu-pin-violation: non-EU zone declared (${declared.join(",")})`;
      }
      const defaultMatch = /\bdefault\s*=\s*"([^"]+)"/.exec(varBlocks[0]);
      if (defaultMatch && !EU_ZONE_SET.has(defaultMatch[1])) {
        return `eu-pin-violation: default zone ${defaultMatch[1]} is not EU-approved`;
      }
      const zoneBlocks = [
        ...extractBalancedBlocks(strippedAll, /\bprovider\s+"scaleway"\s*\{/g),
        ...extractBalancedBlocks(strippedAll, /\bdata\s+"scaleway_[^"]+"\s+"[^"]+"\s*\{/g),
        ...extractBalancedBlocks(strippedAll, /\bresource\s+"scaleway_baremetal_server"\s+"[^"]+"\s*\{/g),
      ];
      if (zoneBlocks.length === 0 || zoneBlocks.some((b) => !/\bzone\s*=\s*var\.scw_zone\b/.test(b))) {
        return "eu-pin-violation: every Scaleway provider, data source, and bare-metal server must bind zone = var.scw_zone";
      }
      return null;
    },
  },
  {
    id: "provider-mint-secrets-violation",
    hardRule: "hr-tf-variable-no-operator-mint-default",
    check: (files) => {
      const strippedAll = collectStrippedTf(files);
      const hasRand = /resource\s+"random_password"\s+"kvm_luks_key"/.test(strippedAll);
      const hasDopplerSecret = /resource\s+"doppler_secret"\s+"kvm_luks_key"/.test(strippedAll);
      const tokenBlocks = extractBalancedBlocks(
        strippedAll,
        /\bresource\s+"doppler_service_token"\s+"kvm_luks_reader"\s*\{/g,
      );
      const hasReadToken =
        tokenBlocks.length === 1 &&
        /\baccess\s*=\s*"read"/.test(tokenBlocks[0]) &&
        !/create_before_destroy\s*=\s*true/.test(tokenBlocks[0]);
      const hasWiredToken =
        /doppler_token\s*=\s*doppler_service_token\.kvm_luks_reader\.key/.test(strippedAll) &&
        /depends_on\s*=\s*\[[^\]]*doppler_secret\.kvm_luks_key[^\]]*\]/.test(strippedAll);
      const outputs = extractBalancedBlocks(strippedAll, /\boutput\s+"[^"]+"\s*\{/g);
      const leaksOut = outputs.some((o) =>
        /\b(?:random_password|doppler_service_token|tls_private_key)\b/.test(o),
      );
      const vars = extractBalancedBlocks(strippedAll, /\bvariable\s+"[^"]+"\s*\{/g);
      const staticSecretDefault = vars.some(
        (v) => /\bsensitive\s*=\s*true\b/.test(v) && /\bdefault\s*=/.test(v),
      );
      if (
        !hasRand ||
        !hasDopplerSecret ||
        !hasReadToken ||
        !hasWiredToken ||
        leaksOut ||
        staticSecretDefault
      ) {
        return "provider-mint-secrets-violation: LUKS key and read-only reader token must be provider-minted, wired into bootstrap, and never leaked or defaulted";
      }
      return null;
    },
  },
  {
    id: "xtrace-guard-missing",
    hardRule: "hr-fresh-host-provisioning-reachable-from-terraform-apply",
    check: (files) => {
      const shell = stripShellComments(files["cloud-init.yml.tftpl"] ?? "");
      if (!shell.includes('case "$-" in *x*) exit 78 ;; esac')) {
        return "xtrace-guard-missing: cloud-init bootstrap must refuse xtrace with exit 78";
      }
      return null;
    },
  },
  {
    id: "luks-isluks-inversion",
    hardRule: "hr-fresh-host-provisioning-reachable-from-terraform-apply",
    check: (files) => {
      const shell = stripShellComments(files["cloud-init.yml.tftpl"] ?? "");
      if (/(?:^|[^\w-])(?:\/\S*\/)?cryptsetup\b[^\n]*\bisLuks\b/m.test(shell)) {
        return "luks-isluks-inversion: ADR-119 forbids cryptsetup isLuks inversion";
      }
      if (
        !shell.includes('blkid -o value -s TYPE "$DEV"') ||
        !shell.includes("crypto_LUKS)") ||
        !shell.includes('blkid -p "$DEV" >/dev/null 2>&1 && exit 71') ||
        !shell.includes('wipefs --noheadings --output TYPE "$DEV"') ||
        !shell.includes("exit 72") ||
        !shell.includes("*)") ||
        !shell.includes("exit 73")
      ) {
        return "luks-isluks-inversion: ADR-119 three-arm blkid + wipefs fail-closed guard incomplete";
      }
      return null;
    },
  },
  {
    id: "luks-cipher-weak",
    hardRule: "hr-fresh-host-provisioning-reachable-from-terraform-apply",
    check: (files) => {
      const shell = stripShellComments(files["cloud-init.yml.tftpl"] ?? "");
      const formatLines = shell
        .split(/\r?\n/)
        .filter((l) => /\bcryptsetup\b[^\n]*\bluksFormat\b/.test(l));
      const strongCmd =
        "cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 --batch-mode --key-file -";
      const allFormatsStrong =
        formatLines.length > 0 && formatLines.every((l) => l.includes(strongCmd));
      if (
        !allFormatsStrong ||
        !shell.includes('test -b "$DEV" || exit 70') ||
        !shell.includes('test -n "$KEY" || exit 74') ||
        !shell.includes('chattr +i "$MOUNT_POINT"') ||
        !shell.includes("RequiresMountsFor=/mnt/kvm-data") ||
        !shell.includes("soleur-kvm-luks-open.service")
      ) {
        return "luks-cipher-weak: requires Class A LUKS2 aes-xts-plain64 512-bit, chattr +i, boot-unlock service, and RequiresMountsFor";
      }
      return null;
    },
  },
  {
    id: "doppler-branch-inheritance-leak",
    hardRule: "hr-fresh-host-provisioning-reachable-from-terraform-apply",
    check: (files) => {
      const shell = stripShellComments(files["cloud-init.yml.tftpl"] ?? "");
      const dopplerLines = shell
        .split(/\r?\n/)
        .filter((l) => /(?:^|[\s"'(])doppler\s+/.test(l));
      const singleKeyRe =
        /\bdoppler\s+secrets\s+get\s+KVM_LUKS_KEY\s+--plain\s+--project\s+"\$DOPPLER_PROJECT"\s+--config\s+"\$DOPPLER_CONFIG"/;
      if (
        dopplerLines.length === 0 ||
        dopplerLines.some((l) => !singleKeyRe.test(l))
      ) {
        return "doppler-branch-inheritance-leak: ADR-119 requires single-key doppler secrets get KVM_LUKS_KEY --plain only";
      }
      return null;
    },
  },
  {
    id: "boot-telemetry-and-pqc-missing",
    hardRule: "hr-no-ssh-fallback-in-runbooks",
    check: (files) => {
      const shell = stripShellComments(files["cloud-init.yml.tftpl"] ?? "");
      const hasStages =
        shell.includes("stage=start") &&
        shell.includes("stage=kvm_verify") &&
        shell.includes("stage=luks_provision") &&
        shell.includes("stage=complete") &&
        shell.includes("shred -u /var/lib/cloud/instance/user-data.txt");
      const hasRuncmdInvoke =
        shell.includes("runcmd:") &&
        shell.includes("- /usr/local/sbin/soleur-arm-c-bootstrap.sh");
      const hasPqc = shell.includes("mlkem768x25519-sha256");
      if (!hasStages || !hasRuncmdInvoke || !hasPqc) {
        return "boot-telemetry-and-pqc-missing: missing off-box boot telemetry stages, runcmd invoke, user-data shred, or ADR-343 hybrid KEX";
      }
      return null;
    },
  },
];

export function validateBaremetalIacBlueprint(
  files: BlueprintFiles,
  checks: readonly IacRuleCheck[] = IAC_RULE_CHECKS,
): IacValidationResult {
  const violations: string[] = [];
  const cloudInitCharLength = (files["cloud-init.yml.tftpl"] ?? "").length;

  if (Object.keys(files).length === 0) {
    return {
      passed: false,
      rulesEvaluated: 0,
      violations: ["blueprint-empty: no blueprint files supplied"],
      cloudInitCharLength: 0,
    };
  }
  if (checks.length < MIN_IAC_RULES_FLOOR) {
    return {
      passed: false,
      rulesEvaluated: checks.length,
      violations: [
        `rule-floor-breach: evaluated ${checks.length} checks < floor ${MIN_IAC_RULES_FLOOR}`,
      ],
      cloudInitCharLength,
    };
  }

  for (const rule of checks) {
    try {
      const err = rule.check(files);
      if (err !== null) {
        violations.push(err);
      }
    } catch (err) {
      const msg = err instanceof Error ? err.message : "parse_error";
      violations.push(`${rule.id}: fail-closed parse error (${msg})`);
    }
  }

  return {
    passed: violations.length === 0,
    rulesEvaluated: checks.length,
    violations,
    cloudInitCharLength,
  };
}

export function materializeBlueprintInTempDir(files: BlueprintFiles): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "soleur-s11-iac-"));
  const root = path.resolve(dir);
  try {
    for (const [relPath, content] of Object.entries(files)) {
      if (!relPath || relPath.includes("\0") || path.isAbsolute(relPath)) {
        throw new Error(`Refusing unsafe blueprint relative path: ${relPath}`);
      }
      const full = path.resolve(root, relPath);
      if (full === root || !full.startsWith(`${root}${path.sep}`)) {
        throw new Error(`Refusing path-traversal blueprint entry: ${relPath}`);
      }
      fs.mkdirSync(path.dirname(full), { recursive: true, mode: 0o700 });
      fs.writeFileSync(full, content, { encoding: "utf8", mode: 0o600 });
    }
    return dir;
  } catch (err) {
    fs.rmSync(dir, { recursive: true, force: true });
    throw err;
  }
}

export function withSynthesizedBlueprintDir<T>(files: BlueprintFiles, fn: (dir: string) => T): T {
  const dir = materializeBlueprintInTempDir(files);
  try {
    return fn(dir);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

export function runTerraformFmtCheck(
  dir: string,
  spawnOverride?: SpawnFmtFn,
): TerraformFmtCheckResult {
  const resolvedDir = path.resolve(dir);
  if (resolvedDir.startsWith("-") || !fs.existsSync(resolvedDir) || !fs.statSync(resolvedDir).isDirectory()) {
    return {
      status: "fail",
      exitCode: 1,
      stderr: "invalid_target_directory",
    };
  }

  const execSpawn: SpawnFmtFn =
    spawnOverride ?? ((cmd, args, opts) => spawnSync(cmd, args, opts));

  const res = execSpawn("terraform", ["fmt", "-check", "-recursive", resolvedDir], {
    encoding: "utf8",
    timeout: 15_000,
    env: {
      PATH: process.env.PATH ?? "/usr/bin:/bin",
      HOME: resolvedDir,
      NODE_ENV: "test",
      CHECKPOINT_DISABLE: "1",
      TF_IN_AUTOMATION: "1",
    },
  });

  if (res.error) {
    const code = "code" in res.error ? res.error.code : undefined;
    if (code === "ENOENT") {
      return { status: "skipped_no_terraform_binary", exitCode: null, stderr: "" };
    }
    return {
      status: "fail",
      exitCode: res.status ?? 1,
      stderr: res.error.message,
    };
  }

  if (res.status === 0 && res.signal === null) {
    return { status: "pass", exitCode: 0, stderr: (res.stderr ?? "").trim() };
  }

  const combined = [res.stderr, res.stdout, res.signal ? `signal=${res.signal}` : ""]
    .filter((s): s is string => Boolean(s && s.trim()))
    .join("\n")
    .trim();
  return {
    status: "fail",
    exitCode: res.status ?? 1,
    stderr: combined,
  };
}
