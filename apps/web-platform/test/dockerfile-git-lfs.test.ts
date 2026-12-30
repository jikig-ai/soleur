import { spawnSync } from "node:child_process";
import {
  chmodSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  realpathSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";

import { BROKER_LIVE_PROMPT_ADDENDUM } from "@/server/credential-broker/vend-agent-text";

// git-lfs lives off PATH, so a `filter.lfs` left behind by Debian's install step would break every checkout of a
// repository that uses LFS (CTO ruling O1). These tests execute the Dockerfile's own RUN below a scratch root, with a
// fake apt-get that leaves what the package leaves.
const APP = path.resolve(__dirname, "..");
const OFF_PATH = "/usr/local/lib/soleur/git-lfs";

/** The instructions of the runner stage: comments dropped, continuations joined. */
function runnerInstructions(): string[] {
  const stage = readFileSync(path.join(APP, "Dockerfile"), "utf8").split(/^(?=FROM\s)/m).find((s) => /^FROM\s+\S+\s+AS\s+runner\s*$/m.test(s));
  if (stage === undefined) throw new Error("Dockerfile has no `FROM … AS runner` stage");
  return stage.replace(/^\s*#.*\n/gm, "").replace(/\\\n\s*/g, " ").split("\n").filter((l) => l.trim() !== "");
}

const instructions = runnerInstructions();
const installs = instructions.filter((l) => l.startsWith("RUN ") && /apt-get install[^&]*\bgit-lfs\b/.test(l));

interface PackageState {
  readonly version?: string;
  readonly systemConfig?: string;
  readonly globalConfig?: string;
  readonly copyright?: string | null;
  readonly secondCopyOnPath?: boolean;
}

const FILTER = '[filter "lfs"]\n\tclean = git-lfs clean -- %f\n\trequired = true\n';

let root: string;
const at = (p: string) => path.join(root, p);

function put(file: string, content: string, mode = 0o644): void {
  mkdirSync(path.dirname(at(file)), { recursive: true });
  writeFileSync(at(file), content);
  chmodSync(at(file), mode);
}

function runInstall(state: PackageState = {}) {
  const { version = "git-lfs/3.6.1 (Debian; linux amd64; go 1.24.4)", systemConfig = FILTER, copyright = "MIT\n" } = state;
  const binary = `#!/bin/sh\necho '${version}'\n`;
  put("package/git-lfs", binary, 0o755);
  put("package/gitconfig", systemConfig);
  if (copyright !== null) put("usr/share/doc/git-lfs/copyright", copyright);
  if (state.secondCopyOnPath) put("usr/local/bin/git-lfs", binary, 0o755);
  put("root/gitconfig", state.globalConfig ?? "[user]\n\tname = Synthetic\n");
  put(
    "tools/apt-get",
    `#!/bin/sh\n[ "$1" = install ] || exit 0\ncp -p '${at("package/git-lfs")}' '${at("usr/bin/git-lfs")}'\ncp '${at("package/gitconfig")}' '${at("etc/gitconfig")}'\n`,
    0o755,
  );
  const [install] = installs;
  if (install === undefined) throw new Error("the runner stage has no git-lfs install step");
  const body = install.slice("RUN ".length).replace(/(?<=\s)\/(?=usr\/|var\/)/g, '"$FIXTURE_ROOT"/');
  return spawnSync("/bin/sh", ["-c", body], {
    cwd: root,
    // The host's own /usr/bin stays off PATH: a CI runner ships git-lfs there.
    env: {
      PATH: [at("tools"), at("usr/local/bin"), at("usr/bin")].join(":"),
      HOME: at("root"),
      FIXTURE_ROOT: root,
      NODE_ENV: "test",
      GIT_CONFIG_SYSTEM: at("etc/gitconfig"),
      GIT_CONFIG_GLOBAL: at("root/gitconfig"),
    },
    encoding: "utf8",
  });
}

beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), "dockerfile-lfs-")));
  for (const dir of ["tools", "etc", "usr/bin", "usr/local/bin"]) mkdirSync(at(dir), { recursive: true });
  for (const tool of ["cp", "git", "grep", "mkdir", "mv", "rm"]) {
    const found = ["/usr/bin", "/bin"].map((d) => path.join(d, tool)).find((p) => existsSync(p));
    if (found === undefined) throw new Error(`${tool} is missing on this host`);
    symlinkSync(found, at(`tools/${tool}`));
  }
});

afterEach(() => {
  rmSync(root, { recursive: true, force: true });
});

describe("runner image ships git-lfs 3.6.1 off PATH", () => {
  it("moves the binary off PATH and removes the package's filter, and nothing else, from the system config", () => {
    expect(installs).toHaveLength(1);
    const r = runInstall({ systemConfig: `[core]\n\tpager = cat\n${FILTER}` });
    expect(r.status, r.stderr).toBe(0);
    expect(existsSync(at("usr/bin/git-lfs"))).toBe(false);
    expect(existsSync(at(`${OFF_PATH}/git-lfs`))).toBe(true);
    expect(readFileSync(at("etc/gitconfig"), "utf8")).toBe("[core]\n\tpager = cat\n");
  });

  it("passes when the package writes no filter", () => {
    const r = runInstall({ systemConfig: "" });
    expect(r.status, r.stderr).toBe(0);
  });

  it.each<[string, PackageState]>([
    ["a filter remains in the system config", { systemConfig: `${FILTER}[filter "other"]\n\tclean = cat\n` }],
    ["a filter is in the global config", { globalConfig: FILTER }],
    ["git-lfs is still on PATH", { secondCopyOnPath: true }],
    ["the licence file is missing", { copyright: null }],
    ["the licence file is empty", { copyright: "" }],
    ["the version is newer", { version: "git-lfs/3.7.0 (Debian; linux amd64; go 1.24.4)" }],
    ["the version only starts the same", { version: "git-lfs/3.6.10 (Debian; linux amd64; go 1.24.4)" }],
  ])("fails the build when %s", (_case, state) => {
    expect(runInstall(state).status).not.toBe(0);
  });

  it("checks after the last step that can install a package, and above the per-commit layers", () => {
    const step = instructions.findIndex((l) => l === installs[0]);
    const lastInstaller = instructions.findLastIndex((l) => /apt-get install|--with-deps/.test(l));
    const perCommit = instructions.findIndex((l) => l.startsWith("ARG BUILD_VERSION"));
    expect(lastInstaller).toBe(step);
    expect(step).toBeLessThan(perCommit);
  });

  it("bakes lfs-get beside it, from a build context that holds the script", () => {
    expect(instructions).toContain("COPY --chmod=0755 infra/lfs-get.sh /usr/local/lib/soleur/lfs-get");
    expect(readFileSync(path.join(APP, "infra/lfs-get.sh"), "utf8")).toContain(`\${LFS_DIR:-${OFF_PATH}}`);
    // `infra/` is excluded, and the repo-wide parity guard reads only `COPY --from=` sources.
    const ignore = readFileSync(path.join(APP, ".dockerignore"), "utf8").split("\n");
    expect(ignore.indexOf("!infra/lfs-get.sh")).toBeGreaterThan(ignore.indexOf("infra/"));
  });

  // Three files name the same path and the same prefix, in three languages: a change in one leaves every download refused.
  it("the agent's texts, the image and the broker agree on the command's path and the stand-in's prefix", () => {
    const destination = instructions.find((l) => l.startsWith("COPY ") && l.includes("infra/lfs-get.sh"))?.split(" ").at(-1);
    expect(BROKER_LIVE_PROMPT_ADDENDUM).toContain(`\`${destination} '<oid>' '<size>' '<ext>'\``);
    const prefix = /case \$\{GIT_INSTALLATION_TOKEN:-\} in (\S+)\*\) ;;/.exec(readFileSync(path.join(APP, "infra/lfs-get.sh"), "utf8"))?.[1];
    expect(readFileSync(path.join(APP, "server/credential-broker/b1-seam.ts"), "utf8")).toContain(`\`${prefix}\${randomBytes(16)`);
  });
});
