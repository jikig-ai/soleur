import { spawn, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import {
  chmodSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  lstatSync,
  readdirSync,
  readFileSync,
  realpathSync,
  rmSync,
  symlinkSync,
  utimesSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { afterEach, beforeEach, describe, expect, it } from "vitest";

const SCRIPT = path.resolve(__dirname, "../../infra/lfs-get.sh");
const STAND_IN = `soleur-stand-in-${"ab".repeat(16)}`;
const DECK_TEXT = "Soleur refused this request: DECKTEXT sentence one. Sentence two.";
const SIGNATURE = "DECOYSIG";

const CONTENT = Buffer.concat([Buffer.from([0, 255, 10, 13, 0]), Buffer.from("synthetic\n".repeat(400))]);
const OID = createHash("sha256").update(CONTENT).digest("hex");
const SIZE = String(CONTENT.length);
const POINTER = `version https://git-lfs.github.com/spec/v1\noid sha256:${OID}\nsize ${SIZE}\n`;

// Real git runs this as `git lfs`. It copies what git-lfs 3.6.1 was measured to do on `smudge` (CTO rulings N1, O1, O2):
// hooks go wherever core.hooksPath points, an object its filters leave out is passed over with exit 0, and a failure names the signed
// link on stderr and in a log below lfs.storage. Input that is not exactly a pointer goes through unchanged with exit 0.
const FAKE_GIT_LFS = `#!/bin/sh
set -eu
echo "$*" >>"$FAKE_LFS_CALLS"
echo "askpass=[\${GIT_ASKPASS-unset}] prompt=[\${GIT_TERMINAL_PROMPT-unset}] helper=[$(git config --get-all credential.helper | tail -n 1)] trace=[\${GIT_TRACE-}\${GIT_TRANSFER_TRACE-}\${GIT_CURL_VERBOSE-}\${LFS_DEBUG_HTTP-}]" >"$FAKE_LFS_CALLS.login"
[ "$1" = smudge ]
pointer=$(cat)
oid=$(printf '%s\\n' "$pointer" | sed -n 's/^oid sha256://p')
size=$(printf '%s\\n' "$pointer" | sed -n 's/^size //p')
if [ "$pointer" != "$(printf 'version https://git-lfs.github.com/spec/v1\\noid sha256:%s\\nsize %s' "$oid" "$size")" ]; then printf '%s\\n' "$pointer"; exit 0; fi
hooks=$(git rev-parse --git-path hooks)
if [ -d "$hooks" ]; then
  for h in pre-push post-checkout post-commit post-merge; do
    printf '#!/bin/sh\\nexit 1\\n' >"$hooks/$h"
    chmod +x "$hooks/$h"
  done
fi
setting() {
  git config --get "$1" || git config -f "$(git rev-parse --show-cdup).lfsconfig" --get "$1" || true
}
if [ -n "$(setting lfs.fetchexclude)$(setting lfs.fetchinclude)" ]; then printf '%s\\n' "$pointer"; exit 0; fi
storage=$(git config --get lfs.storage) || storage=$(git rev-parse --path-format=absolute --git-common-dir)/lfs
object=$storage/objects/$(printf %s "$oid" | cut -c1-2)/$(printf %s "$oid" | cut -c3-4)/$oid
mkdir -p "$storage/logs" "$storage/incomplete" "$(dirname "$object")"
fail() {
  echo "$1" >&2
  echo "$1" >"$storage/logs/synthetic.log"
  echo partial >"$storage/incomplete/$oid.part"
  printf "\\nErrors logged to '%s'.\\nUse \\\`git lfs logs last\\\` to view the log.\\n" "$storage/logs/synthetic.log" >&2
  printf '%s\\n' "$pointer"
  exit 2
}
case $FAKE_LFS_MODE in
  refused) fail "batch response: $FAKE_LFS_TEXT" ;;
  said) fail "$FAKE_LFS_TEXT" ;;
  denied) fail "LFS: Get \\"https://storage.example.test/x/$oid?X-Amz-Signature=$FAKE_LFS_TEXT\\": Forbidden" ;;
  corrupt) echo other >"$object" ;;
  hang) : >"$FAKE_LFS_CALLS.hanging"; sleep 20 ;;
  ok | raced)
    [ "$(wc -c <"$FAKE_LFS_SOURCE")" -eq "$size" ]
    cp "$FAKE_LFS_SOURCE" "$object"
    cat "$object"
    [ "$FAKE_LFS_MODE" = ok ] || cp "$object" "$FAKE_LFS_TEXT"
    ;;
esac
`;

/** `raced`: while this call downloads, another one writes the same object to the path in `text`. */
type FakeMode = "ok" | "raced" | "refused" | "said" | "denied" | "corrupt" | "hang";

interface RunOptions {
  readonly mode?: FakeMode;
  readonly text?: string;
  readonly cwd?: string;
  readonly token?: string | null;
  /** `LFS_LIMIT`, the script's time limit in seconds. */
  readonly limit?: string;
}

let root: string;
let repo: string;

const calls = () => path.join(root, "calls");
const lfsFiles = () => path.join(repo, ".git", "lfs-files");

function gitEnv(): NodeJS.ProcessEnv {
  return {
    PATH: "/usr/local/bin:/usr/bin:/bin",
    HOME: root,
    NODE_ENV: "test",
    GIT_CONFIG_NOSYSTEM: "1",
    GIT_CONFIG_GLOBAL: path.join(root, "gitconfig"),
  };
}

function scriptEnv({ mode = "ok", text = "", token = STAND_IN, limit }: RunOptions): NodeJS.ProcessEnv {
  return {
    ...gitEnv(),
    LFS_DIR: path.join(root, "off-path"),
    FAKE_LFS_MODE: mode,
    FAKE_LFS_TEXT: text,
    FAKE_LFS_SOURCE: path.join(root, "source"),
    FAKE_LFS_CALLS: calls(),
    ...(limit === undefined ? {} : { LFS_LIMIT: limit }),
    ...(token === null ? {} : { GIT_INSTALLATION_TOKEN: token }),
  };
}

function git(cwd: string, ...args: string[]): string {
  const r = spawnSync("git", args, { cwd, env: gitEnv(), encoding: "utf8" });
  expect(r.status, `git ${args.join(" ")}: ${r.stderr}`).toBe(0);
  return r.stdout;
}

function lfsGet(args: readonly string[], options: RunOptions = {}) {
  return spawnSync("sh", [SCRIPT, ...args], {
    cwd: options.cwd ?? repo,
    env: scriptEnv(options),
    encoding: "utf8",
  });
}

function expectDownloaded(options: RunOptions = {}): void {
  const r = lfsGet([OID, SIZE, "png"], options);
  expect(r.status, r.stderr).toBe(0);
  expect(r.stdout).toBe(`${path.join(lfsFiles(), `${OID}.png`)}\n`);
  expect(readFileSync(r.stdout.trimEnd()).equals(CONTENT)).toBe(true);
}

beforeEach(() => {
  root = realpathSync(mkdtempSync(path.join(tmpdir(), "lfs-get-")));
  repo = path.join(root, "repo");
  mkdirSync(path.join(root, "off-path"));
  writeFileSync(path.join(root, "off-path", "git-lfs"), FAKE_GIT_LFS);
  chmodSync(path.join(root, "off-path", "git-lfs"), 0o755);
  writeFileSync(path.join(root, "source"), CONTENT);
  writeFileSync(path.join(root, "gitconfig"), "[user]\n\tname = Synthetic\n\temail = synthetic@example.invalid\n");
  mkdirSync(repo);
  git(repo, "init", "-q", "-b", "main");
  mkdirSync(path.join(repo, ".git", "hooks"), { recursive: true });
  writeFileSync(path.join(repo, ".gitattributes"), "*.png filter=lfs diff=lfs merge=lfs -text\n");
  writeFileSync(path.join(repo, "image.png"), POINTER);
  git(repo, "add", "-A");
  git(repo, "commit", "-q", "-m", "pointer");
});

afterEach(() => {
  rmSync(root, { recursive: true, force: true });
});

describe("lfs-get", () => {
  it("returns the exact bytes and one copy", () => {
    expectDownloaded();
    expect(readdirSync(lfsFiles())).toEqual([`${OID}.png`]);
    expect(existsSync(path.join(repo, ".git", "lfs"))).toBe(false);
  });

  it.each([[[OID, SIZE]], [[OID, SIZE, ""]]])("names the copy .bin without an extension: %j", (args) => {
    expect(lfsGet(args).stdout).toBe(`${path.join(lfsFiles(), `${OID}.bin`)}\n`);
  });

  describe("a file it already has", () => {
    const clientCalls = () => readFileSync(calls(), "utf8").split("\n").filter(Boolean).length;

    it("is reused: a second call starts no client", () => {
      expectDownloaded();
      expectDownloaded();
      expect(clientCalls()).toBe(1);
      expect(readdirSync(lfsFiles())).toEqual([`${OID}.png`]);
    });

    it("is downloaded again when its content is not the object's, and says that it replaces the copy", () => {
      expectDownloaded();
      const file = path.join(lfsFiles(), `${OID}.png`);
      writeFileSync(file, "changed since\n");
      const r = lfsGet([OID, SIZE, "png"]);
      expect([r.status, r.stdout, r.stderr]).toEqual([0, `${file}\n`, `lfs-get: replaced ${file}, which had changed\n`]);
      expect(readFileSync(file).equals(CONTENT)).toBe(true);
      expect(clientCalls()).toBe(2);
    });

    it("is not called changed when a parallel call has just written the same object", () => {
      const file = path.join(lfsFiles(), `${OID}.png`);
      const r = lfsGet([OID, SIZE, "png"], { mode: "raced", text: file });
      expect([r.status, r.stdout, r.stderr]).toEqual([0, `${file}\n`, ""]);
      expect(readFileSync(file).equals(CONTENT)).toBe(true);
    });

    it.each([
      ["a directory", (file: string) => mkdirSync(file)],
      ["a link to a directory", (file: string) => symlinkSync(root, file)],
    ])("never reports a file inside %s that stands in its place", (_case, plant) => {
      mkdirSync(lfsFiles());
      const file = path.join(lfsFiles(), `${OID}.png`);
      plant(file);
      const r = lfsGet([OID, SIZE, "png"]);
      if (r.status === 0) expect(lstatSync(file).isFile()).toBe(true);
      else expect(r.stdout).toBe("");
      expect(existsSync(path.join(root, OID))).toBe(false);
    });

    it("is downloaded again under another extension or through a link", () => {
      expectDownloaded();
      symlinkSync(path.join(lfsFiles(), `${OID}.png`), path.join(lfsFiles(), `${OID}.bin`));
      expect(lfsGet([OID, SIZE]).status).toBe(0);
      expect(clientCalls()).toBe(2);
      expect(lstatSync(path.join(lfsFiles(), `${OID}.bin`)).isFile()).toBe(true);
    });

    it("is not handed out without a stand-in", () => {
      expectDownloaded();
      const r = lfsGet([OID, SIZE, "png"], { token: null });
      expect([r.status, r.stdout]).toEqual([1, ""]);
    });
  });

  it("refuses to run traced with a credential set, before any line prints it", () => {
    const r = spawnSync("sh", ["-x", SCRIPT, OID, SIZE], { cwd: repo, env: scriptEnv({}), encoding: "utf8" });
    expect(r.status).toBe(78);
    expect(r.stdout).toBe("");
    expect(r.stderr).toContain("refusing to trace");
    expect(r.stderr).not.toContain(STAND_IN);
    expect(existsSync(calls())).toBe(false);
  });

  it.each([".git", ""])("writes nothing when git answers %j instead of an absolute directory", (answer) => {
    const fakeGit = path.join(root, "off-path", "git");
    writeFileSync(fakeGit, `#!/bin/sh\nprintf '%s' '${answer}'\n`);
    chmodSync(fakeGit, 0o755);
    const r = lfsGet([OID, SIZE, "png"]);
    expect(r.status).toBe(1);
    expect(r.stdout).toBe("");
    expect(r.stderr).toBe("lfs-get: no absolute git directory\n");
    expect(existsSync(lfsFiles())).toBe(false);
    expect(existsSync(calls())).toBe(false);
  });

  it("installs no hook and leaves status clean", () => {
    const hooks = path.join(repo, ".git", "hooks");
    const before = readdirSync(hooks);
    expectDownloaded();
    expect(readdirSync(hooks)).toEqual(before);
    expect(git(repo, "status", "--porcelain")).toBe("");
  });

  it.each(["fetchexclude = *", "fetchinclude = other/*"])("ignores fetchexclude in .lfsconfig: %s", (line) => {
    writeFileSync(path.join(repo, ".lfsconfig"), `[lfs]\n\t${line}\n`);
    expectDownloaded();
  });

  it("works from a linked worktree", () => {
    const linked = path.join(root, "linked");
    git(repo, "worktree", "add", "-q", linked);
    expectDownloaded({ cwd: linked });
    expect(git(linked, "status", "--porcelain")).toBe("");
  });

  it("a later commit keeps the pointer", () => {
    expectDownloaded();
    writeFileSync(path.join(repo, "image.png"), POINTER);
    writeFileSync(path.join(repo, "note.txt"), "unrelated\n");
    git(repo, "add", "-A");
    git(repo, "commit", "-q", "-m", "after the download");
    expect(git(repo, "show", "HEAD:image.png")).toBe(POINTER);
    expect(git(repo, "ls-files").trimEnd().split("\n")).toEqual([".gitattributes", "image.png", "note.txt"]);
  });

  it.each([
    ["a missing oid", []],
    ["a short oid", [OID.slice(1), SIZE, "png"]],
    ["a long oid", [`${OID}0`, SIZE, "png"]],
    ["an uppercase oid", ["A".repeat(64), SIZE, "png"]],
    ["a path in the oid", [`../${OID.slice(3)}`, SIZE, "png"]],
    ["a second line in the oid", [`${OID.slice(2)}\n0`, SIZE, "png"]],
    ["a missing size", [OID]],
    ["a negative size", [OID, "-1", "png"]],
    ["a leading zero in the size", [OID, "08", "png"]],
    ["two zeros as the size", [OID, "00", "png"]],
    ["a size of 16 digits", [OID, "1".repeat(16), "png"]],
    ["a second line in the size", [OID, `${SIZE}\noid sha256:0`, "png"]],
    ["a path in the extension", [OID, SIZE, "../png"]],
    ["a space in the extension", [OID, SIZE, "p g"]],
  ])("refuses a malformed oid, size or extension: %s", (_case, args) => {
    const r = lfsGet(args);
    expect(r.status).toBe(1);
    expect(r.stdout).toBe("");
    expect(r.stderr).toMatch(/^lfs-get: bad (oid|size|extension)\n$/);
    expect(existsSync(calls())).toBe(false);
    expect(existsSync(lfsFiles())).toBe(false);
  });

  it.each([
    ["no token", null],
    ["an empty token", ""],
    ["another token", "synthetic-other-token"],
    ["the prefix in the middle", `x${STAND_IN}`],
  ])("refuses without a stand-in: %s", (_case, token) => {
    const r = lfsGet([OID, SIZE, "png"], { token });
    expect(r.status).toBe(1);
    expect(r.stdout).toBe("");
    expect(r.stderr).toBe("lfs-get: not available in this conversation\n");
    expect(existsSync(calls())).toBe(false);
    expect(existsSync(lfsFiles())).toBe(false);
  });

  it("gives the client no way to log in again after a 401, whatever the session or the repository configures", () => {
    const helper = "!echo username=synthetic; echo password=synthetic; :";
    git(repo, "config", "credential.helper", helper);
    git(repo, "config", "core.askPass", "/synthetic/askpass");
    const r = spawnSync("sh", [SCRIPT, OID, SIZE, "png"], {
      cwd: repo,
      env: { ...scriptEnv({}), GIT_ASKPASS: "/synthetic/askpass", SSH_ASKPASS: "/synthetic/askpass", GIT_TERMINAL_PROMPT: "1", GIT_TRACE: "1", GIT_TRANSFER_TRACE: "1", GIT_CURL_VERBOSE: "1", LFS_DEBUG_HTTP: "1" },
      encoding: "utf8",
    });
    expect(r.status, r.stderr).toBe(0);
    expect(readFileSync(`${calls()}.login`, "utf8")).toBe("askpass=[] prompt=[0] helper=[] trace=[]\n");
  });

  describe("runs the client for a limited time", () => {
    /** The seconds the script gives `timeout`, from a stand-in for it that starts nothing. */
    function secondsFor(size: string, limit?: string): number {
      const fakeTimeout = path.join(root, "off-path", "timeout");
      writeFileSync(fakeTimeout, `#!/bin/sh\necho "$*" >"${root}/timeout-args"\nexit 1\n`);
      chmodSync(fakeTimeout, 0o755);
      expect(lfsGet([OID, size, "png"], { limit }).status).toBe(1);
      const args = /^--foreground -k 5 (\d+) git -c /.exec(readFileSync(path.join(root, "timeout-args"), "utf8"));
      return Number(args?.[1]);
    }

    it.each([
      ["0", 120],
      ["499999", 120],
      ["100000000", 320],
      ["210000000", 540],
      ["1000000000000", 540],
      ["9".repeat(15), 540],
    ])("%s bytes: %i seconds", (size, seconds) => {
      expect(secondsFor(size)).toBe(seconds);
    });

    it.each(["1", "7", "99"])("LFS_LIMIT=%s shortens it", (limit) => {
      expect(secondsFor("100000000", limit)).toBe(Number(limit));
    });

    it.each(["", "0", "-1", "007", "100", "121", "99999", "9h", "1e9", "9 9", "infinity"])("LFS_LIMIT=%j changes nothing", (limit) => {
      expect(secondsFor("100000000", limit)).toBe(320);
    });
  });

  it("shows a broker refusal message", () => {
    const r = lfsGet([OID, SIZE, "png"], { mode: "refused", text: DECK_TEXT });
    expect(r.status).toBe(1);
    expect(r.stdout).toBe("");
    expect(r.stderr).toContain(`batch response: ${DECK_TEXT}\n`);
    expect(r.stderr).toContain("lfs-get: download failed\n");
  });

  it("never prints or stores a signed link when storage is denied", () => {
    const r = lfsGet([OID, SIZE, "png"], { mode: "denied", text: SIGNATURE });
    expect(r.status).toBe(1);
    expect(r.stdout).toBe("");
    expect(r.stderr).toContain('"https://storage.example.test/...": Forbidden');
    expect(r.stderr).not.toContain(SIGNATURE);
    expect(r.stderr).not.toMatch(/Errors logged to|lfs logs last/);
    const stored = spawnSync("grep", ["-rl", SIGNATURE, repo], { env: gitEnv(), encoding: "utf8" });
    expect(stored.status, stored.stdout).toBe(1);
  });

  it.each([
    ["a login in the link", "for https://synthetic:DECOYSIG@storage.example.test/x/y failed", "for https://storage.example.test/... failed"],
    ["an at sign in the password", "https://synthetic:a@DECOYSIG@storage.example.test/x", "https://storage.example.test/..."],
    ["a port", "https://storage.example.test:8443/x?sig=DECOYSIG", "https://storage.example.test:8443/..."],
    ["a query right after the host", "https://storage.example.test?X-Sig=DECOYSIG", "https://storage.example.test/..."],
    ["an uppercase scheme", "HTTPS://storage.example.test/1?X-Sig=DECOYSIG", "HTTPS://storage.example.test/..."],
    ["an address in brackets", "https://[::1]:8443/DECOYSIG", "https:///..."],
    ["another scheme", "ssh://synthetic:DECOYSIG@storage.example.test/x", "ssh://storage.example.test/..."],
    ["two links on one line", '"https://a.example.test/DECOYSIG" "https://b.example.test/DECOYSIG"', '"https://a.example.test/..." "https://b.example.test/..."'],
    ["a path without a host", "> GET /media/1?X-Sig=DECOYSIG HTTP/1.1", "> GET /media/1?... HTTP/1.1"],
    ["a quote in the password", 'for https://synthetic:p"DECOYSIG@storage.example.test/x?a=1 failed', "... failed"],
    ["a space in the password", "https://synthetic:p DECOYSIG@storage.example.test/x failed", "... failed"],
    ["a slash in the password", "https://synthetic:1/DECOYSIG@storage.example.test/x failed", "... failed"],
    ["a token with a slash as the user name", "https://DECOYSIG/x@storage.example.test/y failed", "... failed"],
    ["a login without a scheme", "synthetic:DECOYSIG@storage.example.test:o/r failed", "... failed"],
    ["a header line", "> Authorization: Basic DECOYSIG", "> Authorization: ..."],
    ["a header in JSON", '{"href":"x","header":{"Authorization":"RemoteAuth DECOYSIG"}}', '{"href":"x","header":{"Authorization": ...'],
    ["a cookie", "< Set-Cookie: s=DECOYSIG", "< Set-Cookie: ..."],
    ["a git credential", "password=DECOYSIG", "password= ..."],
  ])("shows no login or query, and no path after a host: %s", (_case, text, shown) => {
    const r = lfsGet([OID, SIZE, "png"], { mode: "said", text });
    expect(r.status).toBe(1);
    expect(r.stderr.split("\n")[0]).toBe(shown);
    expect(r.stderr).not.toContain(SIGNATURE);
  });

  it("removes what a killed call left, once no call can still be using it", () => {
    const [old, recent] = [".tmp.oldone", ".tmp.recent"].map((name) => path.join(lfsFiles(), name));
    for (const dir of [old, recent]) {
      mkdirSync(path.join(dir, "store"), { recursive: true });
      writeFileSync(path.join(dir, "store", "partial"), "partial\n");
    }
    const hourAgo = Date.now() / 1000 - 3600;
    utimesSync(old, hourAgo, hourAgo);
    expectDownloaded();
    expect(readdirSync(lfsFiles()).sort()).toEqual([".tmp.recent", `${OID}.png`].sort());
  });

  describe("leaves nothing behind on failure", () => {
    const expectNothingLeft = () => {
      expect(readFileSync(calls(), "utf8")).toBe("smudge\n");
      expect(readdirSync(lfsFiles())).toEqual([]);
      expect(existsSync(path.join(repo, ".git", "lfs"))).toBe(false);
      expect(git(repo, "status", "--porcelain")).toBe("");
    };

    it.each<FakeMode>(["denied", "refused", "corrupt"])("%s", (mode) => {
      const r = lfsGet([OID, SIZE, "png"], { mode });
      expect(r.status).toBe(1);
      expect(r.stdout).toBe("");
      expect(r.stderr).toContain("lfs-get: download failed\n");
      expectNothingLeft();
    });

    it("a client that never ends is stopped at the limit", () => {
      const started = performance.now();
      const r = lfsGet([OID, SIZE, "png"], { mode: "hang", limit: "1" });
      expect(performance.now() - started).toBeLessThan(10_000);
      expect(r.status).toBe(1);
      expect(r.stdout).toBe("");
      expect(r.stderr).toBe("lfs-get: stopped after 1 seconds\nlfs-get: download failed\n");
      expectNothingLeft();
    });

    it("stopped by a signal", async () => {
      const child = spawn("sh", [SCRIPT, OID, SIZE, "png"], {
        cwd: repo,
        env: scriptEnv({ mode: "hang" }),
        detached: true,
        stdio: "ignore",
      });
      const closed = new Promise<number | null>((resolve, reject) => {
        child.once("error", reject);
        child.once("close", resolve);
      });
      const { pid } = child;
      if (pid === undefined) throw new Error("the script did not start");
      try {
        await expect.poll(() => existsSync(`${calls()}.hanging`), { timeout: 10_000 }).toBe(true);
        expect(readdirSync(lfsFiles())).toHaveLength(1);
        process.kill(-pid, "SIGTERM");
        expect(await Promise.race([closed, sleep(5_000, "still running")])).toBe(1);
      } finally {
        if (child.exitCode === null && child.signalCode === null) process.kill(-pid, "SIGKILL");
      }
      expectNothingLeft();
    });
  });
});
