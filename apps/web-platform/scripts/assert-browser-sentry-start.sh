#!/usr/bin/env bash
# assert-browser-sentry-start.sh — fails a build whose pages do not load the browser Sentry start (#14616).
#
# WHY. The start used to sit in a config file that only Sentry's webpack plugin reads. `next build` runs on
# Turbopack, which ignored it without a word: the build was green, and no browser error was ever
# reported. Nothing but the built files can show that.
#
# PROPERTY. The scripts EVERY page loads hold this build's DSN, version and SHA, which only the start
# module reads. It does NOT show that the SDK is enabled or that a report arrives. `rootMainFiles` in
# `.next/build-manifest.json` is the list Next itself uses for every App Router page, so a start that
# sits only in some page's own chunk does not count. The version and the SHA show that the release name
# is this build's and not `dev`.
#
# To switch reporting off, set `enabled: false` in instrumentation-client.ts and keep the file. This
# check then stays green, and `--url` still says `present`.
#
# There is no switch that skips the check. No message prints the DSN.
#
# Usage:
#   bash scripts/assert-browser-sentry-start.sh
#     Build mode, from the Dockerfile builder stage directly after `npm run build`. Reads
#     NEXT_PUBLIC_SENTRY_DSN, BUILD_VERSION and BUILD_SHA from the environment (build arguments are
#     visible to RUN as environment). Exit 0 = found, 1 = missing, 2 = no build to look at.
#   bash scripts/assert-browser-sentry-start.sh --url <page>
#     Reads a deployed page. It has no DSN, so it looks for the SHAPE of one. Prints exactly `present`
#     or `missing` (of the DSN) with exit 0. When it cannot measure it exits 2 and prints no state. A reader, not a gate.
#
# The builder image has node but neither jq nor curl; only --url uses curl.
set -uo pipefail

if [[ "${1:-}" == "--url" ]]; then
  page="${2:-}"
  if [[ ! "$page" =~ ^https?://[^[:space:]]+$ ]]; then
    echo "usage: assert-browser-sentry-start.sh --url <http(s) page address>" >&2
    exit 2
  fi
  # --globoff: the page names the scripts, and curl would expand a range such as [1-999] into requests.
  fetch() { curl -fsSL --globoff --proto '=http,https' --max-time 30 --max-filesize 20000000 --url "$1"; }

  if ! html="$(fetch "$page")"; then
    echo "cannot measure: the page could not be fetched" >&2
    exit 2
  fi
  # Only the framework's own scripts: an injected third-party tag says nothing about this build.
  if ! scripts="$(PAGE="$page" node -e '
    const html = require("node:fs").readFileSync(0, "utf8");
    const out = new Set();
    for (const [, src] of html.matchAll(/<script\b[^>]*?\ssrc="([^"]+)"/gi)) {
      const u = new URL(src.replaceAll("&amp;", "&"), process.env.PAGE);
      if (u.pathname.includes("/_next/static/")) out.add(u.href);
    }
    process.stdout.write([...out].join("\n"));
  ' <<<"$html")"; then
    echo "cannot measure: the page could not be read" >&2
    exit 2
  fi
  if [[ -z "$scripts" ]]; then
    echo "cannot measure: the page names no framework script" >&2
    exit 2
  fi

  state=missing
  while IFS= read -r src; do
    if ! body="$(fetch "$src")"; then
      echo "cannot measure: a script of the page could not be fetched" >&2
      exit 2
    fi
    if [[ "$body" =~ https://[0-9a-f]{32}@[a-z0-9.-]+\.sentry\.io/[0-9]+ ]]; then
      state=present
    fi
  done <<<"$scripts"
  echo "$state"
  exit 0
fi

if [[ $# -ne 0 ]]; then
  echo "usage: assert-browser-sentry-start.sh [--url <page>]" >&2
  exit 2
fi

cd "$(dirname "$0")/.." || exit 2

if [[ ! -d .next ]]; then
  echo "::error::.next not found — run \`npm run build\` first."
  exit 2
fi

node - <<'JS'
const fs = require("node:fs");
const path = require("node:path");

const problems = [];
const env = (name) => process.env[name] ?? "";

const dsn = env("NEXT_PUBLIC_SENTRY_DSN");
const version = env("BUILD_VERSION");
const sha = env("BUILD_SHA");
if (!/^https:\/\/[0-9a-f]{32}@[a-z0-9.-]+\.sentry\.io\/[0-9]+$/.test(dsn)) {
  problems.push("NEXT_PUBLIC_SENTRY_DSN is empty or not shaped like a DSN");
}
if (version === "" || version === "dev") problems.push("BUILD_VERSION is empty or `dev`");
if (sha === "" || sha === "dev") problems.push("BUILD_SHA is empty or `dev`");

let manifest = null;
try {
  manifest = JSON.parse(fs.readFileSync(".next/build-manifest.json", "utf8"));
} catch {
  problems.push(".next/build-manifest.json is missing or not JSON");
}

const chunks = [];
if (manifest) {
  const files = Array.isArray(manifest.rootMainFiles) ? manifest.rootMainFiles : [];
  if (files.length === 0) problems.push("rootMainFiles is absent or empty, so there is no script to check");
  if (Object.keys(manifest.rootMainFilesTree ?? {}).length > 0) {
    problems.push("rootMainFilesTree is not empty: Next has a second list of page scripts that this check does not read");
  }
  for (const file of files) {
    try {
      chunks.push(fs.readFileSync(path.join(".next", file), "utf8"));
    } catch {
      problems.push(`${file} is named in rootMainFiles but cannot be read`);
    }
  }
}

if (problems.length === 0) {
  const absent = (value) => !chunks.some((text) => text.includes(value));
  if (absent(dsn)) problems.push("no script that every page loads holds this build's DSN");
  if (absent(version)) problems.push("no script that every page loads holds BUILD_VERSION");
  if (absent(sha)) problems.push("no script that every page loads holds BUILD_SHA");
}

if (problems.length > 0) {
  console.log("::error::browser Sentry start missing");
  for (const p of problems) console.log(`::error::  ${p}`);
  console.log("::error::The start lives in instrumentation-client.ts. Without it no browser error is reported (#14616).");
  process.exit(1);
}
console.log(`::notice::The ${chunks.length} scripts every page loads hold this build's Sentry DSN and release.`);
JS
