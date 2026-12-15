// Native CLI integration. No model requests, user installation, or remote writes.
// Run with bun scripts/test-codex-marketplace.ts from the repository root.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { appendFileSync, copyFileSync, cpSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { gitFixtureEnv } from "../plugins/soleur/test/lib/git-fixture-env";
import { gitCleanEnv } from "../plugins/soleur/test/lib/git-clean-env";
import { runtimeDigest } from "../plugins/soleur/scripts/codex-health.mjs";

const repo = resolve(import.meta.dir, "..");
mkdirSync(join(repo, ".soleur"), { recursive: true });
const scratch = mkdtempSync(join(repo, ".soleur/codex-test-"));
const home = join(scratch, "Codex home");
const migrated = join(scratch, "migration");
const channel = join(scratch, "release");
const origin = join(scratch, "origin.git");
const project = join(scratch, "project");
const remote = "https://example.invalid/fixture/soleur.git";
const bin = join(scratch, "bin");
const fixture = gitFixtureEnv(scratch);
// The CLI can only transport Git objects from this local fixture. No inherited
// Codex credentials, cloud environment or parent worktree variables.
const env = {
  ...Object.fromEntries(Object.entries(fixture).filter(([key]) => key.startsWith("GIT_"))),
  PATH: bin + ":" + process.env.PATH, HOME: home, CODEX_HOME: home,
  GIT_ALLOW_PROTOCOL: "file", GIT_CONFIG_COUNT: "2",
  GIT_CONFIG_KEY_1: "url." + pathToFileURL(origin).href + ".insteadOf", GIT_CONFIG_VALUE_1: remote,
};
function run(cwd: string, bin: string, ...args: string[]) {
  // Node's console can silently drop writes to Bun's captured descriptors
  // under the Codex sandbox. Real files preserve the failure diagnostic.
  const out = join(scratch, "stdout");
  const err = join(scratch, "stderr");
  writeFileSync(out, "");
  writeFileSync(err, "");
  const result = Bun.spawnSync([bin, ...args], {
    cwd, env, timeout: 60_000, stdout: Bun.file(out), stderr: Bun.file(err),
  });
  if (result.exitCode !== 0) throw new Error(bin + " failed: " + readFileSync(err, "utf8").slice(-1200));
  return readFileSync(out, "utf8").trim();
}
const git = (...args: string[]) => run(channel, "git", ...args);
const codex = (...args: string[]) => run(project, "codex", "plugin", ...args);
const cache = join(home, "plugins/cache/soleur-codex");
const skills = join(cache, "soleur/local");
const guards = join(cache, "soleur-hooks/local");
const client = (market = "soleur-codex") => join(env.CODEX_HOME, "plugins/cache", market, "soleur/local/scripts/codex-health.mjs");
const health = (...args: string[]) => run(project, "node", client(), ...args);
const save = (message: string) => {
  git("add", "-f", "--", ".agents/plugins", "plugins/soleur", "plugins/soleur-hooks");
  git("commit", "-qm", message);
  git("push", "-q", "origin", "HEAD");
};

try {
  mkdirSync(home);
  mkdirSync(project);
  // Only the GitHub lookup is simulated. Reject inherited URL rewrites or
  // repository configuration before substituting our isolated remote.
  mkdirSync(bin);
  writeFileSync(join(bin, "git"), `#!/usr/bin/env bash
set -eu
export PATH="\${PATH#*:}"
if [[ $1 == ls-remote && $* == *github.com* ]]; then
  [[ $* == "ls-remote --exit-code --heads https://github.com/jikig-ai/soleur.git refs/heads/codex-marketplace" ]]
  [[ $PWD == / && -z \${GIT_CONFIG_COUNT:-} && $GIT_CONFIG_NOSYSTEM == 1 && $GIT_CONFIG_GLOBAL == /dev/null ]]
  [[ $GIT_ALLOW_PROTOCOL == https && $GIT_TERMINAL_PROMPT == 0 ]]
  export GIT_ALLOW_PROTOCOL=file
  exec git ls-remote --exit-code --heads "$(dirname "$0")/../origin.git" "$5"
fi
exec git "$@"
`, { mode: 0o755 });
  run(project, "git", "init", "-q");
  execFileSync("node", [join(repo, "scripts/build-codex-marketplace.mjs"), channel], { env: gitCleanEnv() });
  // Keep the remote's default branch on main throughout both upgrades.
  run(scratch, "git", "init", "--bare", "-q", "-b", "main", origin);
  run(origin, "git", "config", "uploadpack.allowFilter", "true");
  git("init", "-q", "-b", "codex-marketplace");
  git("remote", "add", "origin", origin);
  save("First release");
  const tree = git("rev-parse", "HEAD^{tree}");
  // Both marketplace names come from the same Git URL. The default branch
  // continues to serve the original single-plugin catalog.
  git("switch", "-qc", "main");
  copyFileSync(join(repo, ".agents/plugins/marketplace.json"), join(channel, ".agents/plugins/marketplace.json"));
  cpSync(join(repo, "plugins/soleur/hooks"), join(channel, "plugins/soleur/hooks"), { recursive: true });
  save("Legacy marketplace");
  const install = () => {
    codex("marketplace", "add", remote, "--ref", "codex-marketplace", "--sparse", ".agents/plugins", "--sparse", "plugins");
    codex("add", "soleur-hooks@soleur-codex");
    codex("add", "soleur@soleur-codex");
  };
  install();
  assert.throws(() => health(), /hooks need attention \(untrusted\)/);

  // Simulate one human review in the throwaway home only. Values come from
  // this installation's native hooks/list, never a developer's trust config.
  function reviewFixture(market = "soleur-codex") {
    assert.ok(env.CODEX_HOME === home || env.CODEX_HOME === migrated);
    const plugin = market === "soleur" ? "soleur@soleur" : "soleur-hooks@soleur-codex";
    const listing = run(project, "node", "--input-type=module", "-e",
      'import {inspectCodex} from ' + JSON.stringify(pathToFileURL(client(market)).href) +
      '; console.log(JSON.stringify((await inspectCodex(process.cwd())).hooks))');
    const hooks = JSON.parse(listing).filter((h: { pluginId: string }) => h.pluginId === plugin);
    assert.ok(hooks.length > 0);
    for (const hook of hooks) {
      assert.equal(hook.trustStatus, "untrusted");
      assert.match(hook.currentHash, /^sha256:[a-f0-9]{64}\/sha256:[a-f0-9]{64}$/);
      const [declaration, content] = hook.currentHash.split("/");
      appendFileSync(join(env.CODEX_HOME, "config.toml"), '\n[hooks.state.' + JSON.stringify(hook.key) +
        ']\ntrusted_hash = "' + declaration + '"\ntrusted_content_hash = "' + content + '"\n');
    }
    return hooks;
  }
  const hooks = reviewFixture();
  const first = health();
  assert.equal(JSON.parse(first).hooks, hooks.length);
  assert.equal(JSON.parse(health("--latest")).revision, git("rev-parse", "codex-marketplace"));
  console.log("New install", first);
  // Exercise the installed files with synthetic events. Nothing in the input
  // runs as a command, and the repository and home are both disposable.
  for (const hook of hooks) {
    const file = hook.command.slice(6, -1);
    assert.ok(hook.command.startsWith('bash "' + guards + '/hooks/') && hook.command.endsWith('.sh"'));
    const event = hook.eventName[0].toUpperCase() + hook.eventName.slice(1);
    const output = execFileSync("bash", [file], {
      cwd: project, env: { ...env, CODEX_THREAD_ID: "fixture", CLAUDE_PLUGIN_ROOT: guards, PLUGIN_ROOT: guards },
      input: JSON.stringify({ hook_event_name: event, cwd: project, session_id: "fixture", source: "startup",
        tool_name: "Bash", tool_input: { command: "agent-browser snapshot" } }),
      encoding: "utf8", timeout: 10_000,
    });
    if (file.endsWith("/browser-snapshot-credential-guard.sh")) {
      assert.equal(JSON.parse(output).hookSpecificOutput.permissionDecision, "deny");
    } else if (file.endsWith("/codex-session-start.sh")) {
      assert.ok(JSON.parse(output).hookSpecificOutput.additionalContext.startsWith("Soleur plugin root: " + skills + "\n"));
    }
  }
  console.log("Installed lifecycle hooks exercised");

  // Keep the old copy until the new pair has independently passed the check.
  // Start with a second, independent home and an existing Git installation.
  mkdirSync(migrated);
  env.CODEX_HOME = env.HOME = migrated;
  codex("marketplace", "add", remote, "--sparse", ".agents/plugins", "--sparse", "plugins/soleur");
  codex("add", "soleur@soleur");
  reviewFixture("soleur");
  const legacyHealth = () => run(project, "node", client("soleur"));
  const original = legacyHealth();
  assert.equal(JSON.parse(original).trusted, true);
  assert.throws(() => run(project, "node", client("soleur"), "--check-migration"), /published skills/);
  install();
  assert.throws(() => health("--check-migration"), /hooks need attention \(untrusted\)/);
  reviewFixture();
  assert.throws(() => health(), /legacy Soleur plugin/);
  const migrationSkill = join(migrated, "plugins/cache/soleur-codex/soleur/local/skills/go/SKILL.md");
  appendFileSync(migrationSkill, "\nIncomplete upgrade.\n");
  assert.throws(() => health("--check-migration"), /out of date/);
  // A saved command can still point at an earlier, clean CODEX_HOME.
  const otherClient = join(skills, "scripts/codex-health.mjs");
  assert.throws(() => run(project, "node", otherClient, "--check-migration"), /active Codex home/);
  const checkedOutSkill = join(realpathSync(migrated), ".tmp/marketplaces/soleur-codex/plugins/soleur/skills/go/SKILL.md");
  assert.equal(realpathSync(checkedOutSkill), checkedOutSkill);
  copyFileSync(migrationSkill, checkedOutSkill);
  assert.throws(() => health("--check-migration"), /out of date/);
  copyFileSync(join(channel, "plugins/soleur/skills/go/SKILL.md"), checkedOutSkill);
  copyFileSync(join(channel, "plugins/soleur/skills/go/SKILL.md"), migrationSkill);
  assert.equal(JSON.parse(health("--check-migration")).revision, git("rev-parse", "codex-marketplace"));
  codex("remove", "soleur@soleur");
  assert.equal(health(), first);
  assert.throws(() => run(project, "node", otherClient, "--latest"), /active Codex home/);
  assert.throws(() => health("--check-rollback"), /soleur@soleur/);
  codex("add", "soleur@soleur");
  assert.throws(() => health(), /legacy Soleur plugin/);
  const legacySkill = join(migrated, "plugins/cache/soleur/soleur/local/skills/go/SKILL.md");
  appendFileSync(legacySkill, "\nLegacy content changed.\n");
  assert.throws(() => health("--check-rollback"), /hooks need attention \(modified\)/);
  copyFileSync(join(channel, "plugins/soleur/skills/go/SKILL.md"), legacySkill);
  assert.equal(health("--check-rollback"), original);
  codex("remove", "soleur@soleur-codex");
  codex("remove", "soleur-hooks@soleur-codex");
  assert.equal(legacyHealth(), original);
  console.log("Migration and rollback verified");
  env.CODEX_HOME = env.HOME = home;
  git("switch", "-q", "codex-marketplace");

  const skill = "skills/go/SKILL.md";
  appendFileSync(join(channel, "plugins/soleur", skill), "\nSkill-only release.\n");
  const manifest = join(channel, "plugins/soleur/codex/expected-hooks.json");
  const expected = JSON.parse(readFileSync(manifest, "utf8"));
  expected.skillsDigest = runtimeDigest(join(channel, "plugins/soleur"), "codex/expected-hooks.json");
  writeFileSync(manifest, JSON.stringify(expected));
  save("New skill documentation");
  assert.throws(() => health("--latest"), /out of date/);
  codex("marketplace", "upgrade", "soleur-codex");
  assert.ok(readFileSync(join(skills, skill), "utf8").endsWith("Skill-only release.\n"));
  assert.equal(health(), first);
  assert.equal(JSON.parse(health("--latest")).revision, git("rev-parse", "HEAD"));
  const cachedSkill = join(skills, skill);
  appendFileSync(cachedSkill, "\nUnexpected local edit.\n");
  assert.throws(() => health("--latest"), /out of date/);
  copyFileSync(join(channel, "plugins/soleur", skill), cachedSkill);
  console.log("Skill update installed with unchanged hook approvals");

  const helper = "hooks/lib/hook-tool-kind.sh";
  appendFileSync(join(channel, "plugins/soleur-hooks", helper), "\n# New hook dependency\n");
  expected.digest = runtimeDigest(join(channel, "plugins/soleur-hooks"));
  writeFileSync(manifest, JSON.stringify(expected));
  save("Updated guard helper");
  codex("marketplace", "upgrade", "soleur-codex");
  assert.ok(readFileSync(join(guards, helper), "utf8").endsWith("# New hook dependency\n"));
  assert.throws(() => health(), /hooks need attention \(modified\)/);
  console.log("Changed hook dependency requires review");
  console.log("Verified marketplace tree " + tree);
  if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, "tree=" + tree + "\n");
} finally {
  rmSync(scratch, { recursive: true, force: true });
}
