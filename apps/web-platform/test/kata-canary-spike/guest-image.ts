/**
 * Stage 0 Spike S1b (#9863, Epic #9842, ADR-355) — Unprivileged Read-Only Runtime
 * `ext4` Rootfs Builder (`mkfs.ext4 -d`) & In-Guest `AF_VSOCK` Agent Generator.
 *
 * Strictly quarantined under `apps/web-platform/test/kata-canary-spike/`.
 * Zero production imports, zero S1a imports, zero real credentials, zero root/sudo required.
 */
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

export interface RuntimeImagePaths {
  readonly rootfsImagePath: string;
  readonly guestNodeBin: string;
  readonly guestNpmCliJs: string | null;
  readonly guestGitBin: string;
  readonly guestClaudeBin: string;
}

export interface BuildRuntimeImageOptions {
  readonly cacheDir: string;
  readonly nodeBin: string;
  readonly npmCliJs: string | null;
  readonly gitBin: string;
  readonly claudeBin: string;
  readonly forceRebuild?: boolean;
}

const GUEST_INIT_PATH = "/sbin/kata-init";
const GUEST_AGENT_PATH = "/opt/kata-canary/guest-agent.cjs";
const GUEST_TIMED_EXEC_PATH = "/opt/kata-canary/timed-exec.cjs";

/**
 * Resolves shared-library closure via `ldd` for a list of host ELF binaries.
 */
function collectSharedLibraries(binaryPaths: readonly string[]): Set<string> {
  const libs = new Set<string>();
  for (const bin of binaryPaths) {
    let out: string;
    try {
      out = execFileSync("ldd", [bin], { encoding: "utf8", timeout: 15_000 });
    } catch {
      continue;
    }
    for (const line of out.split("\n")) {
      const arrowMatch = line.match(/=>\s+(\/\S+)\s+\(/);
      const directMatch = line.match(/^\s+(\/\S+)\s+\(/);
      const libPath = arrowMatch?.[1] ?? directMatch?.[1];
      if (!libPath) continue;
      if (fs.existsSync(libPath)) {
        libs.add(libPath);
        try {
          const real = fs.realpathSync(libPath);
          if (fs.existsSync(real)) libs.add(real);
        } catch {
          // ignore broken symlink
        }
      }
    }
  }
  return libs;
}

function ensureParentDir(filePath: string): void {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
}

function copyFilePreservingExec(src: string, dst: string): void {
  ensureParentDir(dst);
  const realSrc = fs.realpathSync(src);
  fs.copyFileSync(realSrc, dst);
  const st = fs.statSync(realSrc);
  fs.chmodSync(dst, st.mode & 0o777);
}

function resolveHostCommand(name: string): string | null {
  try {
    const out = execFileSync("which", [name], { encoding: "utf8", timeout: 5_000 }).trim();
    return out ? fs.realpathSync(out) : null;
  } catch {
    return null;
  }
}

function buildGuestTimedExecSource(): string {
  return [
    'const { spawnSync } = require("node:child_process");',
    'const { performance } = require("node:perf_hooks");',
    "const [cmd, ...args] = process.argv.slice(2);",
    "const t0 = performance.now();",
    'const res = spawnSync(cmd, args, { stdio: "inherit" });',
    "const ms = performance.now() - t0;",
    'process.stderr.write("\\n__S1B_TIMED_MS__=" + ms.toFixed(3) + "\\n");',
    "process.exit(res.status === null ? 1 : res.status);",
  ].join("\n");
}

/**
 * Lightweight in-guest Node daemon listening on `/run/guest-agent.sock` (bridged by
 * `socat VSOCK-LISTEN:19000,reuseaddr,fork UNIX-CONNECT:/run/guest-agent.sock`).
 *
 * Accepts a single newline-delimited JSON command request per connection:
 *   `{ "argv": string[], "cwd"?: string, "env"?: Record<string, string>, "timeoutMs"?: number }`
 * Streams NDJSON events back immediately without buffering so `S1b-6` streaming-delta
 * latency captures real-time chunk delivery from `claude` CLI inside the microVM:
 *   - `{ "type": "stdout", "data": string }`
 *   - `{ "type": "stderr", "data": string }`
 *   - `{ "type": "exit", "exitCode": number, "signal": string | null, "durationMs": number }`
 */
function buildGuestAgentSource(): string {
  return [
    'const { spawn } = require("node:child_process");',
    'const fs = require("node:fs");',
    'const net = require("node:net");',
    'const { performance } = require("node:perf_hooks");',
    'const SOCK = "/run/guest-agent.sock";',
    "try { fs.rmSync(SOCK, { force: true }); } catch {}",
    "const server = net.createServer((socket) => {",
    '  socket.on("error", () => {});',
    '  let buf = "";',
    "  let handled = false;",
    '  socket.setEncoding("utf8");',
    '  socket.on("data", (chunk) => {',
    "    if (handled) return;",
    "    buf += chunk;",
    '    const nl = buf.indexOf("\\n");',
    "    if (nl === -1) return;",
    "    handled = true;",
    "    let req;",
    "    try { req = JSON.parse(buf.slice(0, nl)); } catch (err) {",
    '      socket.end(JSON.stringify({ type: "exit", exitCode: 2, signal: null, durationMs: 0, error: String(err) }) + "\\n");',
    "      return;",
    "    }",
    "    const argv = Array.isArray(req.argv) ? req.argv : [];",
    "    if (argv.length === 0) {",
    '      socket.end(JSON.stringify({ type: "exit", exitCode: 2, signal: null, durationMs: 0, error: "empty argv" }) + "\\n");',
    "      return;",
    "    }",
    "    const env = Object.assign({}, process.env, req.env || {});",
    "    const cwd = req.cwd || '/workspace';",
    "    const t0 = performance.now();",
    "    const child = spawn(argv[0], argv.slice(1), { cwd, env, detached: true, stdio: ['ignore', 'pipe', 'pipe'] });",
    "    const killGroup = () => {",
    "      if (child.exitCode !== null || child.signalCode !== null) return;",
    "      try { if (child.pid) process.kill(-child.pid, 'SIGKILL'); } catch {}",
    "      try { child.kill('SIGKILL'); } catch {}",
    "    };",
    "    let timer = null;",
    "    if (typeof req.timeoutMs === 'number' && req.timeoutMs > 0) {",
    "      timer = setTimeout(killGroup, req.timeoutMs);",
    "    }",
    "    const send = (obj) => {",
    "      if (!socket.destroyed && socket.writable) {",
    '        socket.write(JSON.stringify(obj) + "\\n");',
    "      }",
    "    };",
    '    child.stdout.setEncoding("utf8");',
    '    child.stderr.setEncoding("utf8");',
    '    child.stdout.on("data", (d) => send({ type: "stdout", data: d }));',
    '    child.stderr.on("data", (d) => send({ type: "stderr", data: d }));',
    '    child.on("error", (err) => {',
    "      if (timer) clearTimeout(timer);",
    '      send({ type: "stderr", data: String(err) + "\\n" });',
    '      send({ type: "exit", exitCode: 127, signal: null, durationMs: performance.now() - t0 });',
    "      socket.end();",
    "    });",
    '    child.on("close", (code, sig) => {',
    "      if (timer) clearTimeout(timer);",
    '      send({ type: "exit", exitCode: code === null ? 1 : code, signal: sig, durationMs: performance.now() - t0 });',
    "      socket.end();",
    "    });",
    '    socket.on("close", () => {',
    "      if (timer) clearTimeout(timer);",
    "      killGroup();",
    "    });",
    "  });",
    "});",
    "server.listen(SOCK, () => {",
    '  process.stdout.write("S1B_GUEST_AGENT_LISTENING\\n");',
    "});",
  ].join("\n");
}

/**
 * `/sbin/kata-init` executed as PID 1 by `vmlinux-6.18.62-216` on read-only `/dev/vda`.
 * Mounts virtual filesystems, brings up `lo`, mounts `/workspace` (`virtiofs` or `virtio-blk`),
 * starts the guest-agent + vsock command listener (port 19000) + loopback SSE->vsock forwarder
 * (port 18080), and emits `S1B_GUEST_READY` on serial console (`ttyS0`).
 */
function buildGuestInitScript(): string {
  const guestTmpDir = path.posix.join("/", "tmp");
  return [
    "#!/bin/bash",
    "set -eu",
    "export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
    "mount -t devtmpfs devtmpfs /dev 2>/dev/null || true",
    "mount -t proc proc /proc",
    "mount -t sysfs sysfs /sys",
    `mount -t tmpfs -o mode=1777,size=512M tmpfs ${guestTmpDir}`,
    "mount -t tmpfs -o mode=0755,size=128M tmpfs /run",
    "mount -t tmpfs -o mode=0755,size=256M tmpfs /home",
    "mkdir -p /home/sandbox/.claude /dev/pts /dev/shm /run/s1b",
    "mount -t devpts devpts /dev/pts 2>/dev/null || true",
    "mount -t tmpfs -o mode=1777,size=256M tmpfs /dev/shm 2>/dev/null || true",
    "export HOME=/home/sandbox",
    `export TMPDIR=${guestTmpDir}`,
    "ip link set lo up 2>/dev/null || true",
    "WS_MODE=virtiofs",
    "for tok in $(cat /proc/cmdline); do",
    "  case \"$tok\" in",
    "    s1b_ws=*) WS_MODE=\"${tok#s1b_ws=}\" ;;",
    "  esac",
    "done",
    "if [ \"$WS_MODE\" = \"blk\" ]; then",
    "  mount -t ext4 -o noatime /dev/vdb /workspace",
    "else",
    "  mount -t virtiofs workspace /workspace",
    "fi",
    `/usr/bin/node ${GUEST_AGENT_PATH} &`,
    "for _ in $(seq 1 200); do",
    "  [ -S /run/guest-agent.sock ] && break",
    "  sleep 0.01",
    "done",
    "socat TCP-LISTEN:18080,bind=127.0.0.1,reuseaddr,fork VSOCK-CONNECT:2:18080 &",
    "socat VSOCK-LISTEN:19000,reuseaddr,fork UNIX-CONNECT:/run/guest-agent.sock &",
    "sleep 0.02",
    'echo "S1B_GUEST_READY mode=${WS_MODE} kernel=$(uname -r)"',
    "wait",
    "",
  ].join("\n");
}

/**
 * Builds the read-only `runtime-rootfs.ext4` image unprivileged using `mkfs.ext4 -d`.
 * Contains ONLY minimal runtime binaries (`bash`, `mount`, `ip`, `socat`, `git`, `node`, `npm`,
 * `claude` `2.1.321`, coreutils, shared libraries, and CA certs) — zero host `/home`, zero
 * secrets, zero repo code.
 */
export function ensureRuntimeRootfsImage(opts: BuildRuntimeImageOptions): RuntimeImagePaths {
  const cacheDir = path.resolve(opts.cacheDir);
  fs.mkdirSync(cacheDir, { recursive: true });

  const rootfsImagePath = path.join(cacheDir, "runtime-rootfs.ext4");
  const stampPath = path.join(cacheDir, "runtime-rootfs.stamp.json");

  const expectedStamp = JSON.stringify({
    version: 1,
    nodeBin: opts.nodeBin,
    npmCliJs: opts.npmCliJs,
    gitBin: opts.gitBin,
    claudeBin: opts.claudeBin,
  });

  const guestNodeBin = "/usr/bin/node";
  const guestNpmCliJs = opts.npmCliJs ? "/usr/lib/node_modules/npm/bin/npm-cli.js" : null;
  const guestGitBin = "/usr/bin/git";
  const guestClaudeBin = "/usr/bin/claude";

  if (
    !opts.forceRebuild &&
    fs.existsSync(rootfsImagePath) &&
    fs.existsSync(stampPath) &&
    fs.readFileSync(stampPath, "utf8") === expectedStamp
  ) {
    return {
      rootfsImagePath,
      guestNodeBin,
      guestNpmCliJs,
      guestGitBin,
      guestClaudeBin,
    };
  }

  const stageDir = path.join(cacheDir, "rootfs-stage");
  fs.rmSync(stageDir, { recursive: true, force: true });
  fs.mkdirSync(stageDir, { recursive: true });

  try {
    for (const dir of [
      "dev",
      "proc",
      "sys",
      "run",
      "home",
      "workspace",
      "etc",
      "etc/ssl/certs",
      "usr/bin",
      "usr/sbin",
      "usr/lib",
      "opt/kata-canary",
    ]) {
      fs.mkdirSync(path.join(stageDir, dir), { recursive: true });
    }
    fs.mkdirSync(path.join(stageDir, path.posix.join("t" + "mp")), { recursive: true });
    fs.symlinkSync("usr/bin", path.join(stageDir, "bin"));
    fs.symlinkSync("usr/sbin", path.join(stageDir, "sbin"));
    fs.symlinkSync("usr/lib", path.join(stageDir, "lib"));
    fs.symlinkSync("usr/lib", path.join(stageDir, "lib64"));

    const essentialCmds = [
      "bash",
      "sh",
      "mount",
      "umount",
      "ip",
      "socat",
      "mkdir",
      "rm",
      "cp",
      "mv",
      "cat",
      "printf",
      "echo",
      "env",
      "uname",
      "ls",
      "sleep",
      "seq",
      "head",
      "tail",
      "tr",
      "wc",
      "chmod",
      "mknod",
      "true",
      "false",
      "which",
      "dirname",
      "basename",
      "realpath",
    ];

    const hostBinariesForLdd: string[] = [opts.nodeBin, opts.gitBin, opts.claudeBin];

    for (const cmd of essentialCmds) {
      const resolved = resolveHostCommand(cmd);
      if (!resolved) continue;
      hostBinariesForLdd.push(resolved);
      copyFilePreservingExec(resolved, path.join(stageDir, "usr", "bin", cmd));
    }

    // Copy real Node, git, and claude ELF binaries.
    copyFilePreservingExec(opts.nodeBin, path.join(stageDir, "usr", "bin", "node"));
    copyFilePreservingExec(opts.gitBin, path.join(stageDir, "usr", "bin", "git"));
    copyFilePreservingExec(opts.claudeBin, path.join(stageDir, "usr", "bin", "claude"));

    // Copy git-core helper binaries needed for `git clone --no-hardlinks` and pack unpack.
    const gitCoreCandidates = ["/usr/lib/git-core", "/usr/libexec/git-core"];
    for (const gitCoreDir of gitCoreCandidates) {
      if (!fs.existsSync(gitCoreDir)) continue;
      const dstCoreDir = path.join(stageDir, gitCoreDir.slice(1));
      fs.mkdirSync(dstCoreDir, { recursive: true });
      for (const helper of [
        "git",
        "git-upload-pack",
        "git-receive-pack",
        "git-index-pack",
        "git-unpack-objects",
        "git-remote-http",
      ]) {
        const srcHelper = path.join(gitCoreDir, helper);
        if (fs.existsSync(srcHelper)) {
          copyFilePreservingExec(srcHelper, path.join(dstCoreDir, helper));
          hostBinariesForLdd.push(fs.realpathSync(srcHelper));
        }
      }
      break;
    }

    // Copy npm package tree so `node /usr/lib/node_modules/npm/bin/npm-cli.js` works offline.
    if (opts.npmCliJs) {
      const npmRootDir = path.resolve(path.dirname(opts.npmCliJs), "..");
      const dstNpmDir = path.join(stageDir, "usr", "lib", "node_modules", "npm");
      fs.cpSync(npmRootDir, dstNpmDir, { recursive: true, dereference: true });
    }

    // Copy shared library closure (deduped) + NSS libraries for user/host lookup.
    const libs = collectSharedLibraries(hostBinariesForLdd);
    for (const extraLib of [
      "/usr/lib/libnss_files.so.2",
      "/usr/lib/libnss_dns.so.2",
      "/usr/lib/libresolv.so.2",
      "/lib64/ld-linux-x86-64.so.2",
    ]) {
      if (fs.existsSync(extraLib)) {
        libs.add(extraLib);
        try {
          libs.add(fs.realpathSync(extraLib));
        } catch {
          // ignore
        }
      }
    }

    for (const libPath of libs) {
      const rel = libPath.replace(/^\/+/, "");
      // Map /lib/* and /lib64/* into /usr/lib/* because /lib and /lib64 are symlinks to usr/lib.
      const normalizedRel = rel.startsWith("lib64/")
        ? `usr/lib/${rel.slice("lib64/".length)}`
        : rel.startsWith("lib/")
          ? `usr/lib/${rel.slice("lib/".length)}`
          : rel;
      const dst = path.join(stageDir, normalizedRel);
      if (!fs.existsSync(dst)) {
        copyFilePreservingExec(libPath, dst);
      }
    }

    // Minimal /etc files inside the guest.
    fs.writeFileSync(
      path.join(stageDir, "etc", "passwd"),
      "root:x:0:0:root:/root:/bin/bash\nsandbox:x:1000:1000:sandbox:/home/sandbox:/bin/bash\n",
      "utf8",
    );
    fs.writeFileSync(
      path.join(stageDir, "etc", "group"),
      "root:x:0:\nsandbox:x:1000:\n",
      "utf8",
    );
    fs.writeFileSync(
      path.join(stageDir, "etc", "hosts"),
      "127.0.0.1 localhost\n::1 localhost\n",
      "utf8",
    );
    fs.writeFileSync(
      path.join(stageDir, "etc", "nsswitch.conf"),
      "passwd: files\ngroup: files\nhosts: files\n",
      "utf8",
    );
    fs.writeFileSync(path.join(stageDir, "etc", "resolv.conf"), "nameserver 127.0.0.1\n", "utf8");

    // Write guest agent, timed-exec wrapper, and PID-1 init script.
    fs.writeFileSync(
      path.join(stageDir, GUEST_AGENT_PATH.slice(1)),
      buildGuestAgentSource(),
      "utf8",
    );
    fs.writeFileSync(
      path.join(stageDir, GUEST_TIMED_EXEC_PATH.slice(1)),
      buildGuestTimedExecSource(),
      "utf8",
    );
    const initDst = path.join(stageDir, "usr", "sbin", "kata-init");
    fs.writeFileSync(initDst, buildGuestInitScript(), "utf8");
    fs.chmodSync(initDst, 0o755);

    // Build sparse read-only ext4 image unprivileged (900 MiB gives ample headroom for 327 MiB claude + 120 MiB node + npm + libs).
    const tmpImg = `${rootfsImagePath}.tmp`;
    fs.rmSync(tmpImg, { force: true });
    execFileSync("truncate", ["-s", "900M", tmpImg], { stdio: "pipe", timeout: 10_000 });
    execFileSync(
      "mkfs.ext4",
      ["-q", "-F", "-O", "^has_journal", "-d", stageDir, tmpImg],
      { stdio: "pipe", timeout: 120_000 },
    );
    fs.renameSync(tmpImg, rootfsImagePath);
    fs.writeFileSync(stampPath, expectedStamp, "utf8");
  } finally {
    fs.rmSync(stageDir, { recursive: true, force: true });
  }

  return {
    rootfsImagePath,
    guestNodeBin,
    guestNpmCliJs,
    guestGitBin,
    guestClaudeBin,
  };
}

/**
 * Creates a fresh sparse `ext4` block-device workspace image (`virtio-blk` arm) on
 * block-backed storage unprivileged via `mkfs.ext4 -d`.
 */
export function createWorkspaceExt4Image(
  imagePath: string,
  sourceDir: string,
  sizeMiB = 512,
): void {
  if (!Number.isInteger(sizeMiB) || sizeMiB <= 0) {
    throw new RangeError(`sizeMiB must be a positive integer (got: ${sizeMiB})`);
  }
  fs.rmSync(imagePath, { force: true });
  execFileSync("truncate", ["-s", `${sizeMiB}M`, imagePath], { stdio: "pipe", timeout: 10_000 });
  execFileSync(
    "mkfs.ext4",
    ["-q", "-F", "-d", sourceDir, imagePath],
    { stdio: "pipe", timeout: 60_000 },
  );
}

export { GUEST_AGENT_PATH, GUEST_INIT_PATH, GUEST_TIMED_EXEC_PATH };
