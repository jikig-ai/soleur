import { execFile } from "node:child_process";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { checkDeveloperInstall, inspectCodex } from "../plugins/soleur/scripts/codex-health.mjs";

const repo = fileURLToPath(new URL("../", import.meta.url));
try {
  const { stdout } = await promisify(execFile)("git", ["rev-parse", "--path-format=absolute", "--git-common-dir"], { cwd: repo });
  const source = join(dirname(stdout.trim()), ".codex/config.toml");
  const report = await inspectCodex(repo);
  const plugin = checkDeveloperInstall(report, join(repo, "plugins/soleur"));
  const project = report.hooks.filter(hook => hook.sourcePath === source);
  if (project.length !== 2 || project.some(hook => !hook.enabled || hook.trustStatus !== "trusted")) {
    throw new Error("Check project trust and both Soleur repository guards in /hooks. Linked worktrees use " + source);
  }
  console.log(JSON.stringify({ ...plugin, projectHooks: project.length }));
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
