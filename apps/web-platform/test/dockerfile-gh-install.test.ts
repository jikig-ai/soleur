import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";

// Guard 3 (#14892): the gh in the image comes from the package whose sha256 is in the Dockerfile. These tests execute the
// Dockerfile's own RUN below a scratch root, with a fake apt-get and curl, so they pin what the layer does, not how it is written.
const APP = path.resolve(__dirname, "..");
const DOCKERFILE = readFileSync(path.join(APP, "Dockerfile"), "utf8");
const MEASURE = readFileSync(path.join(APP, "test/infra/egress-chain/measure.test.sh"), "utf8");

/** The instructions of a Dockerfile text: comments dropped, continuations joined. */
const instructionsOf = (text: string): string[] => text.replace(/^\s*#.*\n/gm, "").replace(/\\\n\s*/g, " ").split("\n").filter((l) => l.trim() !== "");
/** The usual ways to get a gh: the release download, the CLI's apt source, or the package by name. What a list like this misses, the
 *  image's own last check stops if its path or version differs (`checksGh`). */
const INSTALLS_GH = /github\.com\/cli\/cli|cli\.github\.com|(?:apt-get|apt)\s[^&|;]*\s["']?gh(?:[=:/][^\s;]*)?["']?(?=\s|;|$)/;
const ghInstalls = (text: string): string[] => instructionsOf(text).filter((l) => /^(?:RUN|ADD|COPY)\s/.test(l) && INSTALLS_GH.test(l));

const instructions = instructionsOf(DOCKERFILE);
const checksGh = instructions.findIndex((l) => l.startsWith("RUN ") && l.includes("command -v gh"));
const runnerAt = instructions.findIndex((l) => /^FROM\s+\S+\s+AS\s+runner\s*$/.test(l));
const arg = (name: string): string => {
  const values = instructions.flatMap((l) => new RegExp(`^ARG ${name}=(\\S+)$`).exec(l)?.[1] ?? []);
  if (values.length !== 1) throw new Error(`the Dockerfile has ${values.length} \`ARG ${name}\` lines, not 1`);
  return values[0];
};

const PACKAGE = "synthesized gh package\n";
const sha256 = (s: string) => createHash("sha256").update(s).digest("hex");

let root: string;
const at = (p: string) => path.join(root, p);
function put(file: string, content: string): void {
  mkdirSync(path.dirname(at(file)), { recursive: true });
  writeFileSync(at(file), content);
  chmodSync(at(file), 0o755);
}

/** A RUN's body with the paths it writes and reads moved below the scratch root, run by /bin/sh from a file. */
function runBody(instruction: string, env: Record<string, string>) {
  put("body.sh", instruction.slice("RUN ".length).replace(/(?<=[\s"'=])\/(?=tmp\/|var\/|usr\/|etc\/)/g, `${root}/`));
  return spawnSync("/bin/sh", ["body.sh"], { cwd: root, encoding: "utf8", env: { HOME: root, NODE_ENV: "test", ...env } });
}

function runInstall(state: { served?: string; curlFails?: boolean; aptFails?: boolean; installedVersion?: string } = {}) {
  const version = arg("GH_VERSION");
  const [install] = ghInstalls(DOCKERFILE);
  if (install === undefined) throw new Error("the Dockerfile has no gh install step");
  put("served.deb", state.served ?? PACKAGE);
  put("gh", `#!/bin/sh\necho 'gh version ${state.installedVersion ?? version} (2026-12-16)'\necho 'https://github.com/cli/cli/releases'\n`);
  // Only the local package installs a gh, so a step that asks apt for `gh` by name ends without one.
  put(
    "tools/apt-get",
    `#!/bin/sh\necho "apt-get $*" >> '${at("calls")}'\n[ "$1" = install ] || exit 0\nfor a in "$@"; do case "$a" in */*.deb) ${state.aptFails ? "exit 100" : `[ -f "$a" ] && cp '${at("gh")}' '${at("tools/gh")}'`} ;; esac; done\n`,
  );
  put(
    "tools/curl",
    `#!/bin/sh\necho "curl $*" >> '${at("calls")}'\n${state.curlFails ? "exit 22" : ""}\nwhile [ $# -gt 0 ]; do [ "$1" = -o ] && { shift; cp '${at("served.deb")}' "$1"; }; shift; done\n`,
  );
  mkdirSync(at("tmp"), { recursive: true });
  const r = runBody(install, { PATH: `${at("tools")}:/usr/bin:/bin`, GH_VERSION: version, GH_DEB_SHA256: sha256(PACKAGE) });
  return { status: r.status, output: `${r.stdout}${r.stderr}`, calls: existsSync(at("calls")) ? readFileSync(at("calls"), "utf8") : "", installed: existsSync(at("tools/gh")) };
}

beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), "gh-install-")));
});
afterEach(() => rmSync(root, { recursive: true, force: true }));

describe("the gh of the runner image", () => {
  it("is installed in exactly one place, in the runner stage, above the arguments that change on each release", () => {
    expect(ghInstalls(DOCKERFILE)).toHaveLength(1);
    const line = instructions.indexOf(ghInstalls(DOCKERFILE)[0]);
    expect(runnerAt).toBeGreaterThan(-1);
    expect(line).toBeGreaterThan(runnerAt);
    expect(line).toBeLessThan(instructions.findIndex((l, i) => i > runnerAt && l.startsWith("ARG BUILD_VERSION")));
  });

  it("names a version and the sha256 of its package, where the install step can read them", () => {
    expect(arg("GH_VERSION")).toMatch(/^\d+\.\d+\.\d+$/);
    expect(arg("GH_DEB_SHA256")).toMatch(/^[0-9a-f]{64}$/);
    const install = instructions.indexOf(ghInstalls(DOCKERFILE)[0]);
    for (const name of ["GH_VERSION", "GH_DEB_SHA256"]) {
      const declared = instructions.findIndex((l) => l.startsWith(`ARG ${name}=`));
      expect(declared, name).toBeGreaterThan(runnerAt);
      expect(declared, name).toBeLessThan(install);
    }
    // An ENV of the same name would win over the ARG.
    expect(instructions.filter((l) => l.startsWith("ENV ") && /\bGH_(?:VERSION|DEB_SHA256)\b/.test(l))).toEqual([]);
  });

  it("is looked at once more when nothing can replace it any longer", () => {
    expect(checksGh).toBeGreaterThan(runnerAt);
    // The step runs as the session's user, after the last file copied in and with no way back to root.
    const users = instructions.flatMap((l, i) => (i > runnerAt && l.startsWith("USER ") ? [[i, l] as const] : []));
    expect(users.map(([, l]) => l)).toEqual(["USER soleur"]);
    expect(checksGh).toBeGreaterThan(users[0][0]);
    expect(checksGh).toBeGreaterThan(instructions.findLastIndex((l) => /^(?:ADD|COPY|ENV)\s/.test(l)));
  });

  it.each([
    ["the package's own gh", "usr/bin/gh", "", true],
    ["another version at the same path", "usr/bin/gh", "0", false],
    ["a gh that comes first on PATH", "usr/local/bin/gh", "", false],
    ["no gh", "usr/share/gh", "", false],
  ])("the last check of the image, with %s", (_name, file, suffix, passes) => {
    put(file, `#!/bin/sh\necho 'gh version ${arg("GH_VERSION")}${suffix} (2026-12-16)'\n`);
    put("tools/grep", '#!/bin/sh\nexec /usr/bin/grep "$@"\n');
    const r = runBody(instructions[checksGh], { PATH: ["usr/local/bin", "usr/bin", "tools"].map(at).join(":"), GH_VERSION: arg("GH_VERSION") });
    expect(r.status === 0, r.stderr).toBe(passes);
    expect(`${r.stdout}${r.stderr}`.includes("SOLEUR_GH_REPLACED")).toBe(!passes);
  });

  it("installs the package it checked and prints the version", () => {
    const r = runInstall();
    expect(r.output).toContain(`SOLEUR_GH_INSTALLED version=gh version ${arg("GH_VERSION")} `);
    expect(r.status).toBe(0);
    expect(r.installed).toBe(true);
    // A release file is a redirect: without -L the download is an empty page.
    expect(r.calls).toMatch(/^curl .*-fsSL /m);
    expect(r.calls).toContain(`https://github.com/cli/cli/releases/download/v${arg("GH_VERSION")}/gh_${arg("GH_VERSION")}_linux_amd64.deb`);
  });

  it.each([
    ["the package has other bytes", { served: "other bytes\n" }],
    ["the download fails", { curlFails: true }],
    ["the package does not install", { aptFails: true }],
    ["the gh on PATH is another version", { installedVersion: "2.96.0" }],
    ["the gh on PATH has a longer version", { installedVersion: `${/ARG GH_VERSION=(\S+)/.exec(DOCKERFILE)?.[1]}0` }],
  ])("fails the build and names gh when %s", (_name, state) => {
    const r = runInstall(state);
    expect(r.status).not.toBe(0);
    expect(r.output).toContain("SOLEUR_GH_INSTALL_FAILED");
    expect(r.output).not.toContain("SOLEUR_GH_INSTALLED");
    if ("served" in state) expect(r.installed).toBe(false);
  });

  it.each([
    "RUN apt-get update && apt-get install -y gh",
    "RUN apt-get install -y --no-install-recommends curl gh=2.96.0 jq",
    'RUN apt-get install -y --no-install-recommends "gh=${GH_VERSION}"',
    "RUN apt-get install -y gh/trixie",
    "RUN curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg -o /k.gpg",
    "RUN curl -fsSL https://github.com/cli/cli/releases/download/v2.1.0/gh.tar.gz | tar xz",
    "ADD https://github.com/cli/cli/releases/download/v2.1.0/gh.deb /gh.deb",
  ])("the census sees a second install: %s", (line) => {
    expect(ghInstalls(`${DOCKERFILE}\n${line}\n`)).toHaveLength(2);
  });
});

describe("the gh of the session rows", () => {
  it("is the image's package, checked against the same sha256", () => {
    expect(MEASURE).toMatch(/sed -n 's\/\^ARG GH_VERSION=/);
    expect(MEASURE).toMatch(/sed -n 's\/\^ARG GH_DEB_SHA256=/);
    expect(MEASURE).toMatch(/^\s*echo "\$gh_sha256 {2}\$WORK\/gh\/\$gh_deb" \| sha256sum -c - >\/dev\/null \\\n\s*\|\| \{ echo "[^"\n]*" >&2; exit 2; \}$/m);
    expect(MEASURE).not.toMatch(/checksums\.txt|linux_amd64\.tar\.gz/);
    expect(MEASURE.split("cli/cli/releases")).toHaveLength(2);
    // That the rows then use it is the row `sdk-actions-log`, which compares `gh --version`.
  });
});
