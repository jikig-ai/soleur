#!/usr/bin/env python3
"""Doppler CLI download checks for apps/web-platform/infra/cloud-init-inngest.yml (#12742).

Driven by apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh; dd without a fixture dir is
also the plan's discoverability probe (it makes and removes its own):
  python3 -I cloud-init-inngest-doppler-checks.py ng1 <stripped terraform-console render>
  python3 -I cloud-init-inngest-doppler-checks.py dd <cloud-init-inngest.yml> [<fixture dir>]
Each mode prints its KEY=VALUE facts, then a final DOPPLER_CHECKS_DONE=<mode> line; the test
records a FAIL when that line is missing, so a broken or absent helper cannot pass vacuously.

Why a separate file: the bootstrap test names a deploy-channel credential (a dummy templatefile
variable for the web render), and the ADR-241 trio census counts any file that both names one and
holds a doppler-CLI-shaped token as a read site. These checkers quote the CLI's install lines as
data, so they live here, in a file that names no trio credential (ADR-241: residual read shapes are
split per file, never exempted). The mode bodies began as the test's former heredocs; keep this
file free of trio names.
"""
import re
import sys

# The one surface pattern (the CLI's install surface), read by ng1's tail scan and dd's outside().
# It has no exemption. It matches these literal spellings only; the spellings it misses are listed in
# the test header's RESIDUALS. `-C` is case-sensitive: `sh -c /bin/x` is not an extract.
_BIN = r"/(usr/+)?(local/+)?s?bin"
SURFACE = re.compile(r"(?i)doppler\.tar\.gz"
                     rf"|{_BIN}/+(\./+)*doppler\b"
                     rf"|((?-i:-C)\s*|--directory[=\s]+){_BIN}\b"
                     rf"|\b(cp|mv|install)\b[^;&|\n]*\s{_BIN}/?(\s|$)"
                     r"|dopplerhq|doppler\.com|\binstall\b.*\bdoppler\b")
# The refresh unit's line runs the CLI; only the text after this prefix is scanned for SURFACE.
# DD-R1 pins its hash (the `prefix` fact), so lengthening it over a regression reds.
UNIT_PREFIX = "      ExecStart=/usr/bin/doppler run "
# Synthesized lines run through each mode's own scan (ng1 tail, dd scan); the fact counts the hits,
# so a dropped sample reds too. A sampled shape (a narrowed alternative, a ` run ` or `ExecStart=`
# exemption, a whole-line or misordered unit-line exemption, a local SURFACE copy that drops one)
# leaves a sample unmatched and the fact names it. Unit samples spell the prefix out, so they do not
# move with UNIT_PREFIX.
SAMPLES = {
    "tarball": "    curl -o /tmp/doppler.tar.gz https://x.invalid/d",
    # ` run ` after the path reds a `(?! run )` exemption.
    "path": "    curl -fsSL https://x.invalid/d | tee /usr/bin/doppler run >/dev/null",
    "extract": "    tar xzf /tmp/x.tgz --directory=/usr/local/sbin",
    # Reds a `-C` that requires a space, or a single `/` after usr.
    "extract-attached": "    tar xzf /tmp/x.tgz -C/usr//bin",
    "copy-into": "    cp /var/lib/x /usr/local/bin/",
    "mv-sbin": "    mv /var/lib/x /usr//sbin/",
    "install-lsbin": "    install -m 0755 /var/lib/x /usr/local/sbin",
    # Reds a PATH branch that requires usr/ (the usrmerge /bin alias).
    "bin-root": "    curl -fsSL https://x.invalid/d | tee /bin/doppler >/dev/null",
    # Reds a PATH branch without `(\./+)*` or `/+` after bin.
    "slashdot": "    curl -fsSL https://x.invalid/d | tee /usr/sbin//./doppler >/dev/null",
    "org": "    git clone https://github.com/dopplerhq/cli",
    "host": "    curl -o /tmp/x https://cli.doppler.com/x",
    "pkg": "    apt-get install -y doppler",
    # Reds a SURFACE without (?i).
    "case": "    TEE /USR/LOCAL/BIN/DOPPLER",
    # Reds an exemption keyed on `ExecStart=` (a lookbehind), not on UNIT_PREFIX's indent.
    "execstart": "ExecStart=/usr/bin/doppler run -- sh",
    # Red an outside() that exempts the whole prefixed line, or that applies the comment skip or the
    # pinned set to the text after the prefix (systemd passes a mid-line `#` as an argument).
    "unit-tail": "      ExecStart=/usr/bin/doppler run -- sh -c 'tee /usr/local/bin/doppler </tmp/x'",
    "unit-hash": "      ExecStart=/usr/bin/doppler run #x tee /usr/local/bin/doppler",
    "unit-pin": "      ExecStart=/usr/bin/doppler run     ln -sf /usr/local/bin/doppler /usr/bin/doppler",
}


def split_hits(hits, n):
    """Indices from one scan over (n real items + SAMPLES): real hits, and the surface fact."""
    names = list(SAMPLES)
    missed = [names[k] for k in range(len(names)) if n + k not in hits]
    return [i for i in hits if i < n], f"hit:{len(names)}" if not missed else "miss:" + ",".join(missed)


def ng1():
    import os, yaml
    try:
        with open(sys.argv[1]) as f:
            d = yaml.safe_load(f)
    except Exception:
        print("head=parse-error tail=parse-error")
        return
    if not isinstance(d, dict):
        print("head=not-a-mapping tail=not-a-mapping")
        return
    KEYS = {"package_update", "packages", "groups", "users", "write_files", "runcmd"}
    # Every runcmd item up to the Doppler item, as cloud-init hands them to ONE /bin/sh script.
    HEAD = [
        r"set \+e\nprintf '%s' '[A-Za-z0-9]+' > /run/inngest-bs-logs-token\n"
        r"chmod 600 /run/inngest-bs-logs-token 2>/dev/null\n"
        r'/usr/local/bin/inngest-boot-phone-home\.sh runcmd-entered "host booted"\n',
        re.escape('networkctl reload || /usr/local/bin/inngest-boot-phone-home.sh private_nic_reload_failed "rc=$?"'),
        re.escape("systemctl restart sshd"),
        re.escape("/usr/local/bin/inngest-boot-phone-home.sh sshd-restarted"),
        re.escape("mkdir -p /mnt/data"),
        r'DOPPLER_VERSION="[0-9]+\.[0-9]+\.[0-9]+"\nDOPPLER_SHA256="[0-9a-f]{64}"\n'
        + re.escape('curl -fsSL -m 60 --retry 5 --retry-all-errors "https://github.com/DopplerHQ/cli/releases/download/${DOPPLER_VERSION}/doppler_${DOPPLER_VERSION}_linux_')
        + r"(amd64|arm64)" + re.escape('.tar.gz" -o /tmp/doppler.tar.gz\n'
        'echo "${DOPPLER_SHA256}  /tmp/doppler.tar.gz" | sha256sum -c - && tar xzf /tmp/doppler.tar.gz -C /usr/local/bin doppler\n'
        "ln -sf /usr/local/bin/doppler /usr/bin/doppler\n"
        "command -v doppler >/dev/null 2>&1 \\\n"
        '  && /usr/local/bin/inngest-boot-phone-home.sh doppler-cli-installed "$(doppler --version 2>/dev/null | head -1)" \\\n'
        "  || /usr/local/bin/inngest-boot-phone-home.sh doppler-cli-install-FAILED\n"),
    ]
    text = lambda x: x if isinstance(x, str) else "\n".join(map(str, x)) if isinstance(x, list) else str(x)
    rc = d.get("runcmd") if isinstance(d.get("runcmd"), list) else []
    head = []
    if set(d) != KEYS:
        head.append("keys=" + ",".join(sorted(set(d) ^ KEYS)))
    for i, w in enumerate(HEAD):
        if i >= len(rc) or not isinstance(rc[i], str) or not re.fullmatch(w, rc[i]):
            got = repr(rc[i])[:60] if i < len(rc) else "absent"
            head.append(f"item{i}-differs:{got}")
            break
    # Later runcmd items name no install surface; no package names doppler; no write_files path is
    # a pinned command's name in a PATH dir or a listed curl, DNS or loader config file.
    later = rc[len(HEAD):] + list(SAMPLES.values())
    hits, surface = split_hits([i for i, x in enumerate(later) if SURFACE.search(text(x))],
                               len(rc[len(HEAD):]))
    tail = [f"runcmd{i + len(HEAD)}" for i in hits]
    tail += ["packages" for p in (d.get("packages") or []) if re.search(r"(?i)doppler", text(p))]
    CMDS = {"curl", "tar", "gzip", "sha256sum", "ln", "head", "doppler", "sh", "dash", "env", "chmod",
            "printf", "echo", "mkdir", "networkctl", "systemctl", "command", "set"}
    PATHDIRS = {"/usr/local/sbin", "/usr/local/bin", "/usr/sbin", "/usr/bin", "/sbin", "/bin"}
    for w in d.get("write_files") or []:
        p = os.path.normpath(re.sub(r"/+", "/", str(w.get("path", "")) if isinstance(w, dict) else ""))
        if (os.path.dirname(p) in PATHDIRS and os.path.basename(p) in CMDS) or \
                re.search(r"\.curlrc$|^/etc/(hosts|resolv\.conf|environment|ld\.so\.preload|gai\.conf)$|^/etc/ssl/", p):
            tail.append("wf:" + p)
    # The NIC-G1 render row compares this whole line to `head=ok tail=none surface=hit:17`; a
    # format change edits that literal in the same PR.
    print("head=" + (";".join(head) or "ok") + " tail=" + (",".join(tail[:6]) or "none")
          + " surface=" + surface)


def dd():
    import shutil, tempfile

    # The fixture root is optional: without one, dd makes and removes its own (a hand run).
    own_root = len(sys.argv) < 3
    root = tempfile.mkdtemp() if own_root else sys.argv[2]
    try:
        _dd(sys.argv[1], root)
    finally:
        if own_root:
            shutil.rmtree(root, ignore_errors=True)


def _dd(src, root):
    import hashlib, http.server, io, os, shlex, shutil, socketserver, subprocess, tarfile, threading

    assert root.startswith("/")
    facts = {k: "missing" for k in ("line", "outside", "new", "old", "join", "selftest", "surface",
                                    "prefix")}

    URL = ("https://github.com/DopplerHQ/cli/releases/download/$${DOPPLER_VERSION}/"
           "doppler_$${DOPPLER_VERSION}_linux_${doppler_arch}.tar.gz")
    WANT = f'curl -fsSL -m 60 --retry 5 --retry-all-errors "{URL}" -o /tmp/doppler.tar.gz'
    OLD = f'curl -fsSL --retry 3 "{URL}" -o /tmp/doppler.tar.gz'
    WANT_JOIN = ('echo "$${DOPPLER_SHA256}  /tmp/doppler.tar.gz" | sha256sum -c - && '
                 'tar xzf /tmp/doppler.tar.gz -C /usr/local/bin doppler')
    VERSION_RE = re.compile(r'    DOPPLER_VERSION="([0-9]+\.[0-9]+\.[0-9]+)"')
    BODY = b"synthesized archive bytes\n" * 64

    with open(src, encoding="utf-8") as fh:
        raw = fh.read().split("\n")
    n_want = raw.count("    " + WANT)
    n_join = raw.count("    " + WANT_JOIN)
    vers = [m.group(1) for m in map(VERSION_RE.fullmatch, raw) if m]
    facts["line"] = ("ok" if (n_want, n_join, len(vers)) == (1, 1, 1)
                     else f"download={n_want} join={n_join} version={len(vers)}")
    version = vers[0] if len(vers) == 1 else None
    pinned = {"    " + WANT, "    " + WANT_JOIN, "    ln -sf /usr/local/bin/doppler /usr/bin/doppler"}

    facts["prefix"] = hashlib.sha256(UNIT_PREFIX.encode()).hexdigest()[:12]

    def outside(line):
        # Blank, comment and pinned are judged on the whole line; a prefixed line's tail gets none.
        if not line.strip() or line.lstrip().startswith("#") or line in pinned:
            return False
        return SURFACE.search(line[len(UNIT_PREFIX):] if line.startswith(UNIT_PREFIX) else line)

    # DD-R2 and DD-R7 share this one scan: the samples ride after the template's lines.
    bad, facts["surface"] = split_hits([i for i, l in enumerate(raw + list(SAMPLES.values()))
                                        if outside(l)], len(raw))
    facts["outside"] = ("none" if not bad else "cloud-init-inngest.yml:"
                        + ",".join(str(i + 1) for i in bad[:6]))

    # PATH holds only the tools the two shipped lines need (a closed set: any other command is "not
    # found"), and an empty .curlrc in HOME (without one, curl falls back to the account's home dir).
    TOOLS = os.path.join(root, "tools")
    os.mkdir(TOOLS)
    for t in ("sh", "timeout", "curl", "sha256sum", "tar", "gzip"):
        w = shutil.which(t)
        if w:
            os.symlink(w, os.path.join(TOOLS, t))
    ENV = {"PATH": TOOLS, "HOME": root}
    with open(os.path.join(root, ".curlrc"), "w"):
        pass

    class Script(str):
        """Only rewrite() makes these; run() refuses anything else, so every executed line is checked."""

    def run(script):
        if type(script) is not Script:
            return "refused:unchecked"
        try:
            return subprocess.run([os.path.join(TOOLS, "timeout"), "-k", "2", "30", "sh", "-c", script],
                                  env=ENV, cwd=root,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                  timeout=40).returncode
        except (subprocess.TimeoutExpired, OSError) as e:
            return type(e).__name__

    def rewrite(line, subs, fixtures, url=None):
        """Apply subs and return a Script, or "refused:<guard>" naming the FIRST guard that refused:
        fixture paths are shell-safe (used raw; one sits inside a double-quoted echo); no `$` other than
        the two known variables, no backtick, `..`, `~` or `cd`; no extra network tool; and once the
        stub URL and every fixture-dir path are removed, no `/` is left (so no real path, attached
        (`-C/tmp`) or bare (`/`), survives)."""
        if any(shlex.quote(p) != p for p in fixtures):
            return "refused:unsafe"
        out = line
        for a, b in subs:
            out = out.replace(a, b)
        scan = out.replace("${DOPPLER_VERSION}", "").replace("${DOPPLER_SHA256}", "")
        if url:
            scan = re.sub(re.escape(url) + r'/[\w./-]*(?=")', "", scan)
        for tok, name in (("$", "dollar"), ("`", "backtick"), ("..", "dotdot"), ("~", "tilde")):
            if tok in scan:
                return f"refused:{name}"
        if re.search(r"(^|[\s;&|(])cd(\s|$)", scan):
            return "refused:cd"
        if len(re.findall(r"\b(curl|wget|nc|ssh|scp)\b", scan)) != (1 if url else 0):
            return "refused:tool"
        if "/" in re.sub(re.escape(root) + r"/[^\s'\"]*", "", scan):
            return "refused:abs"
        return Script(out)

    def dl_script(line, stub, out):
        return rewrite(f'DOPPLER_VERSION="{version}"\n' + line,
                       [("https://github.com", stub), ("/tmp/doppler.tar.gz", out),
                        ("$${DOPPLER_VERSION}", "${DOPPLER_VERSION}"), ("${doppler_arch}", "amd64")],
                       [out], url=stub)

    def join_script(line, digest, tgz, dest):
        return rewrite(f"DOPPLER_SHA256={digest}\n" + line,
                       [("$${DOPPLER_SHA256}", "${DOPPLER_SHA256}"),
                        ("/tmp/doppler.tar.gz", tgz), ("/usr/local/bin", dest)],
                       [tgz, dest])

    def download(line, name):
        """The release path answers 302 to /asset; /asset answers 618 once, then the body."""
        seen = []
        out = os.path.join(root, name)
        want_path = f"/DopplerHQ/cli/releases/download/{version}/doppler_{version}_linux_amd64.tar.gz"

        class H(http.server.BaseHTTPRequestHandler):
            timeout = 5

            def do_GET(self):
                seen.append(self.path)
                if self.path != "/asset":
                    self.send_response(302, "x")
                    self.send_header("Location", "/asset")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                failed = seen.count("/asset") <= 1
                payload = b"" if failed else BODY
                self.send_response(618 if failed else 200, "x")
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)

            def log_message(self, *a):
                pass

        class S(socketserver.ThreadingTCPServer):
            daemon_threads = True

        with S(("127.0.0.1", 0), H) as srv:
            threading.Thread(target=srv.serve_forever, kwargs={"poll_interval": 0.02},
                             daemon=True).start()
            try:
                script = dl_script(line, f"http://127.0.0.1:{srv.server_address[1]}", out)
                if type(script) is not Script:
                    return script
                rc = run(script)
            finally:
                srv.shutdown()
        body = "none"
        if os.path.exists(out):
            with open(out, "rb") as fh:
                body = "equal" if fh.read() == BODY else "differs"
        paths = "ok" if seen and all(p in (want_path, "/asset") for p in seen) else "wrong"
        return f"rc={rc} requests={len(seen)} paths={paths} body={body}"

    def join():
        """The joined line, against a synthesized archive: good checksum, then a bad one."""
        tgz = os.path.join(root, "pkg.tgz")
        data = b"#!/bin/sh\necho synthesized\n"
        with tarfile.open(tgz, "w:gz") as tf:
            ti = tarfile.TarInfo("doppler")
            ti.size, ti.mode = len(data), 0o755
            tf.addfile(ti, io.BytesIO(data))
        with open(tgz, "rb") as fh:
            good = hashlib.sha256(fh.read()).hexdigest()
        res = []
        for label, digest in (("good", good), ("bad", "0" * 64)):
            dest = os.path.join(root, f"bin-{label}")
            os.mkdir(dest)
            script = join_script(WANT_JOIN, digest, tgz, dest)
            if type(script) is not Script:
                return script
            rc = run(script)
            res.append(f"{label}:rc={0 if rc == 0 else 'nonzero'},bin={int(os.path.exists(os.path.join(dest, 'doppler')))}")
        return " ".join(res)

    def selftest():
        """One case per guard, each asserting WHICH guard refused it: with a guard removed, its case
        falls through to a later guard (or runs), so the reported guard changes and DD-R6 reds."""
        tgz, dest = os.path.join(root, "st.tgz"), os.path.join(root, "st-dest")
        j = lambda tail, t=tgz: join_script(WANT_JOIN + tail, "0" * 64, t, dest)
        cases = {
            "unsafe": j("", os.path.join(root, "st a.tgz")),
            "dollar": j(' && touch "${PWD%-*}"-st-escape'),
            "backtick": j(" && touch `echo st-escape`"),
            "dotdot": j(" && touch ../st-escape"),
            "tilde": j(" && touch ~root/st-escape"),
            "cd": j(" && cd / && touch usr/st-probe"),
            "tool": j(" && wget -q x.invalid"),
            "abs": j(" && tar xzf st.tgz -C/tmp"),
        }
        bad = [f"{k}={v if type(v) is not Script else 'ran'}" for k, v in cases.items() if v != f"refused:{k}"]
        out = "guards=" + ("ok" if not bad else ",".join(bad))
        out += " bare-slash:" + ("refused" if j(" && ln -s / r") == "refused:abs" else "ran")
        out += " control:" + ("ran" if type(j("")) is Script else "refused")
        out += " path:" + ("closed" if run(Script("command -v python3 || command -v perl")) != 0 else "open")
        return out + " unchecked:" + ("refused" if run("true") == "refused:unchecked" else "ran")

    def guarded(fn):
        try:
            return fn()
        except Exception as e:
            return f"error:{e}"

    facts["new"] = guarded(lambda: download(WANT, "new.tgz")) if version else "refused:no-version"
    facts["old"] = guarded(lambda: download(OLD, "old.tgz")) if version else "refused:no-version"
    facts["join"] = guarded(join)
    facts["selftest"] = guarded(selftest)
    for k, v in facts.items():
        print(f"{k}={v}")


MODES = {"ng1": ng1, "dd": dd}
if len(sys.argv) < 2 or sys.argv[1] not in MODES:
    sys.exit("usage: cloud-init-inngest-doppler-checks.py {ng1|dd} ARGS...")
_mode = sys.argv.pop(1)
MODES[_mode]()
print(f"DOPPLER_CHECKS_DONE={_mode}")
