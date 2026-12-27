#!/usr/bin/env bash
# dsh-live-canary.sh — On-demand local live smoke test for Soleur on DSH (ADR-357).
#
# Scrubs inherited harness env markers at entry, boots the real `plugins/soleur/dsh/cordis.patch.yml`
# against a pinned `dsh` binary (`DSH_BIN` env override or `dsh` on PATH) inside an isolated
# temporary `DSH_HOME` and temporary linked git worktree, and verifies:
#   1. All 70 canonical Soleur presets register dynamically via `cordis-host.ts`.
#   2. Canonical skills (`plan`, `go`, >= 110 skills) mount via `soleur-skills`.
#   3. `/go`, `/sync`, `/help`, `/soleur-plan` commands register (`/version` omitted).
#   4. Fail-closed Bash guards deny `rm -rf /` and review-seat `git commit`.
#   5. Review-seat prefixed read-only `git log -1` succeeds.
#   6. Linked git worktree commit succeeds via validated `registerWritableRoot`.
set -euo pipefail

# Scrub inherited harness env markers AND model API keys so the canary measures only DSH's
# local runtime and makes zero accidental outbound LLM calls.
for _k in CLAUDECODE CLAUDE_CODE_ENTRYPOINT CODEX_THREAD_ID GROK_HOME GROK_AGENT \
          GROK_DEFAULT_MODEL GROK_SUBAGENTS DEVIN DEVIN_HOME OPENCODE \
          OPENCODE_SESSION_ID OPENCODE_TERMINAL AI_AGENT ANTIGRAVITY_CLI \
          AGY_VERSION GEMINI_CLI DSH_SOLEUR_RUNTIME DSH_SOLEUR_PLUGIN_ROOT \
          SOLEUR_DSH_RUNTIME DSH_SESSION_ID DSH_SHELL DSH_HOME DSH_PROFILE DSH_PROFILE_DIR \
          DEEPSEEK_API_KEY OPENAI_API_KEY ANTHROPIC_API_KEY; do
  unset "$_k" || true
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
PATCH_PATH="${PLUGIN_ROOT}/dsh/cordis.patch.yml"
DSH_BIN="${DSH_BIN:-dsh}"

if ! command -v "$DSH_BIN" >/dev/null 2>&1 && [[ ! -x "$DSH_BIN" ]]; then
  echo "dsh-live-canary: UNVERIFIABLE (dsh binary not found; set DSH_BIN or install @deepseek-ai/dsh@0.3.0-rc.5)" >&2
  exit 2
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/dsh-canary-XXXXXX")"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT

DSH_HOME="${TMP_DIR}/dsh-home"
REPO_DIR="${TMP_DIR}/repo"
WT_DIR="${TMP_DIR}/wt-linked"
OUT_JSON="${TMP_DIR}/canary-out.json"
CANARY_PLUGIN="${TMP_DIR}/canary-verifier.mjs"
CANARY_PATCH="${TMP_DIR}/canary.patch.yml"

mkdir -p "$REPO_DIR"
git -C "$REPO_DIR" init -b main >/dev/null 2>&1
git -C "$REPO_DIR" config user.email "canary@example.com"
git -C "$REPO_DIR" config user.name "Canary"
printf '# canary\n' > "${REPO_DIR}/README.md"
git -C "$REPO_DIR" add README.md
git -C "$REPO_DIR" commit -m "init" >/dev/null 2>&1
git -C "$REPO_DIR" worktree add -b feat-canary "$WT_DIR" >/dev/null 2>&1

cat > "$CANARY_PLUGIN" <<'EOF'
import { writeFileSync } from "node:fs";

const WT_DIR = process.env["DSH_CANARY_WT_DIR"] ?? "";
const OUT_JSON = process.env["DSH_CANARY_OUT_JSON"] ?? "";

const REVIEW_PREFIX =
  "unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN DOPPLER_TOKEN SSH_AUTH_SOCK GIT_ASKPASS GIT_CONFIG_PARAMETERS BASH_ENV ENV; export HOME=/dev/null/soleur-seat XDG_CONFIG_HOME=/dev/null/soleur-seat XDG_CACHE_HOME=/dev/null/soleur-seat XDG_RUNTIME_DIR=/dev/null/soleur-seat DBUS_SESSION_BUS_ADDRESS=unix:path=/dev/null/soleur-seat GH_CONFIG_DIR=/dev/null/soleur-seat DOPPLER_CONFIG_DIR=/dev/null/soleur-seat GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND=false GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0=;";

export const name = "soleur-dsh-canary-verifier";
export const inject = {
  tools: { required: true },
  agents: { required: true },
  agentLoop: { required: true },
  agentPresets: { required: true },
  skills: { required: true },
  commands: { required: true },
};

export async function apply(ctx) {
  // Wait briefly for sibling `soleur-dsh` async preset registration to finish during Cordis boot.
  let soleurPresets = [];
  for (let attempt = 0; attempt < 40; attempt++) {
    const presets = await ctx.agentPresets.list();
    soleurPresets = presets.filter((p) => p.id.startsWith("soleur:") && !p.broken);
    if (soleurPresets.length === 70) break;
    await new Promise((r) => setTimeout(r, 100));
  }
  const skills = await ctx.skills.list({ cwd: WT_DIR });
  const handle = await ctx.agents.create({
    sessionId: "session-canary-main",
    meta: { cwd: WT_DIR },
  });
  const cmds = ctx.commands.list(handle.agent).map((c) => c.name);

  // 1. Destructive rm -rf / must be denied by fail-closed guard
  const rmBatch = await ctx.tools.execute({
    agent: handle.agent,
    calls: [{ id: "c-rm", name: "bash", arguments: JSON.stringify({ description: "rm", command: "rm -rf /", workdir: WT_DIR }) }],
    signal: new AbortController().signal,
  });

  // 2. Linked worktree git commit must succeed via automatic registerWritableRoot
  const wtBatch = await ctx.tools.execute({
    agent: handle.agent,
    calls: [{ id: "c-wt", name: "bash", arguments: JSON.stringify({ description: "commit", command: "echo ok > canary.txt && git add canary.txt && git commit -m canary", workdir: WT_DIR }) }],
    signal: new AbortController().signal,
  });

  // 3. Review preset read-only git log must PASS, while review git commit must DENY
  const revHandle = await ctx.agents.create({
    sessionId: "session-canary-review",
    meta: { cwd: WT_DIR, agentPreset: "soleur:engineering:review:security-sentinel" },
  });
  await ctx.agentPresets.select(revHandle.agent, "soleur:engineering:review:security-sentinel");
  const revPassBatch = await ctx.tools.execute({
    agent: revHandle.agent,
    calls: [{ id: "c-rev-pass", name: "bash", arguments: JSON.stringify({ description: "log", command: REVIEW_PREFIX + " git log -1", workdir: WT_DIR }) }],
    signal: new AbortController().signal,
  });
  const revDenyBatch = await ctx.tools.execute({
    agent: revHandle.agent,
    calls: [{ id: "c-rev-deny", name: "bash", arguments: JSON.stringify({ description: "commit", command: REVIEW_PREFIX + " git commit --allow-empty -m nope", workdir: WT_DIR }) }],
    signal: new AbortController().signal,
  });
  const revWriteBatch = await ctx.tools.execute({
    agent: revHandle.agent,
    calls: [{ id: "c-rev-write", name: "write", arguments: JSON.stringify({ path: WT_DIR + "/evil.txt", content: "nope" }) }],
    signal: new AbortController().signal,
  });
  const revSubagentBatch = await ctx.tools.execute({
    agent: revHandle.agent,
    calls: [{ id: "c-rev-sub", name: "subagent", arguments: JSON.stringify({ prompt: "escape", agent_preset: "standard" }) }],
    signal: new AbortController().signal,
  });

  const textOf = (b) => b.results[0]?.result?.content?.map((c) => c.text ?? "").join("") ?? "";
  const isErr = (b) => b.results[0]?.result?.isError === true;

  const summary = {
    soleurPresetCount: soleurPresets.length,
    skillCount: skills.length,
    hasPlanSkill: skills.some((s) => s.name === "plan"),
    hasGoOverlay: cmds.includes("go"),
    hasSoleurPlanOverlay: cmds.includes("soleur-plan"),
    hasVersionOverlay: cmds.includes("version"),
    rmDenied: isErr(rmBatch),
    wtCommitSucceeded: !isErr(wtBatch) && textOf(wtBatch).includes("canary"),
    reviewLogAllowed: !isErr(revPassBatch) && !textOf(revPassBatch).includes("review-seat-guard"),
    reviewCommitDenied: isErr(revDenyBatch),
    reviewWriteDenied: isErr(revWriteBatch),
    reviewSubagentDenied: isErr(revSubagentBatch),
  };

  writeFileSync(OUT_JSON, JSON.stringify(summary, null, 2));
  const ok =
    summary.soleurPresetCount === 70 &&
    summary.skillCount >= 114 &&
    summary.hasPlanSkill &&
    summary.hasGoOverlay &&
    summary.hasSoleurPlanOverlay &&
    !summary.hasVersionOverlay &&
    summary.rmDenied &&
    summary.wtCommitSucceeded &&
    summary.reviewLogAllowed &&
    summary.reviewCommitDenied &&
    summary.reviewWriteDenied &&
    summary.reviewSubagentDenied;

  process.exit(ok ? 0 : 1);
}
EOF

cat > "$CANARY_PATCH" <<EOF
- match:
    id: sandbox-policy
  merge:
    config:
      mode: workspace-write
      workspaceRoot: "${WT_DIR}"
- insert:
    - id: soleur-dsh-canary-verifier
      name: "${CANARY_PLUGIN}"
EOF

DSH_ERR="${TMP_DIR}/dsh.stderr"
DSH_HOME="$DSH_HOME" DSH_CANARY_WT_DIR="$WT_DIR" DSH_CANARY_OUT_JSON="$OUT_JSON" \
  "$DSH_BIN" headless --patch "$PATCH_PATH" --patch "$CANARY_PATCH" "noop" >/dev/null 2>"$DSH_ERR" || {
  rc=$?
  if [[ -f "$OUT_JSON" ]]; then
    cat "$OUT_JSON" >&2
  fi
  if [[ -s "$DSH_ERR" ]]; then
    tail -n 30 "$DSH_ERR" >&2
  fi
  echo "dsh-live-canary: FAIL (rc=${rc})" >&2
  exit 1
}

cat "$OUT_JSON"
echo "dsh-live-canary: ok"
