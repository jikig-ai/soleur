#!/usr/bin/env python3
"""r2-mint-receive.py -- the one-shot R2 mint receiver for #13199 (CTO P4-17; plan Guard 4).

Launch shape (one hold line per mint; see the plan's ## Operator Holds and the runbook):

    python3 -I scripts/r2-mint-receive.py <ACCESS_KEY_NAME> <SECRET_NAME> <doppler-project> <doppler-config>

It binds 127.0.0.1 on an ephemeral port, prints one `listen http://127.0.0.1:<port>/<nonce>` line
(the nonce is 32 random hex characters), and waits for exactly one POST to that path. The Playwright
step on the dashboard's token success page `fetch`es the pair there as JSON:

    {"access_key_id": "<32 lowercase hex>", "secret_access_key": "<64 lowercase hex>"}

The POST must carry `Host: 127.0.0.1:<port>` exactly (a DNS-rebinding defence) and a
`Content-Type` of `application/json`; either mismatch is refused (403 / 415) without consuming the
receiver. The body is shape-checked (exactly those two keys, no duplicates, both strings of exactly
that shape). Each value is then written by its own `doppler secrets set <NAME> --project <p> --config
<c> --silent`, the value on STDIN only, the CLI's stdout and stderr discarded (its stdout echoes the
value). The SECRET is written first and the ID second: the id is the pair's visible marker, so it only
changes once the secret has landed, and a failed id write leaves the old id (which no longer matches
the new secret, so the pair fails closed at use). A failed write prints one stderr line naming which
key was written and which was not. Each name is then read back with `doppler secrets get <NAME>
--plain`; the read-back value is compared in process, by SHA-256 digest, with the value written, and
only its LENGTH is printed, as `readback <NAME> len=<n>`. The last stdout line is the verdict, one of:

    ok             0   both written, both read back equal to the values written
    error          2   usage, a refused environment (below), a missing doppler, or an internal failure
    shape-fail     3   the body was not exactly the two well-shaped values; doppler never called
    doppler-fail   4   a `secrets set` failed (the id write is not tried after the secret write fails)
    readback-fail  5   a readback failed, or its value differs from the value written
    timeout        6   the deadline (900 s) passed with no POST taken; doppler never called
    (error)       78   not run under -I, or the test seam refused (see below)

Environment: doppler runs under a CONSTRUCTED environment, never the caller's: PATH (the doppler
binary's directory, /usr/bin, /bin), HOME, and, when set, DOPPLER_TOKEN (auth) plus
DBUS_SESSION_BUS_ADDRESS and XDG_RUNTIME_DIR (the system keyring that `doppler login` stores its token
in). Every other DOPPLER_* override is dropped; the project and config travel as flags. The receiver
refuses to start (exit 2, the variable named on stderr) when any of DOPPLER_API_HOST,
DOPPLER_DASHBOARD_HOST, DOPPLER_NO_VERIFY_TLS, DOPPLER_CONFIGURATION, HTTPS_PROXY, https_proxy,
ALL_PROXY or all_proxy is set at all: each can send the pair to another host, and a readback through
the same redirect would still agree.

The HTTP response body is the same word. No value, request body, exception text or traceback is
ever printed, logged or written to a file: every exception is mapped to `error`.

Rules (each is a Guard 4 row in plugins/soleur/test/r2-mint-receive.test.sh):
  * only one POST on the nonce path is ever processed; the listener closes right after it (M1);
  * any other path, method or query is refused without consuming the receiver (M2);
  * values are written on stdin, one name per `doppler secrets set` call (M4, M5);
  * the listener binds 127.0.0.1 only (M7); the process refuses to run without -I (M8, exit 78);
  * a POST carrying an Origin other than the dashboard's is refused (403) without consuming the
    receiver; the dashboard origin gets CORS and Private Network Access preflight answers;
  * a request whose Host is not exactly 127.0.0.1:<port> is refused (403), and a POST whose
    Content-Type is not application/json is refused (415), neither consuming the receiver (HOST, CT);
  * the readback compares digests, so a stale same-length value is readback-fail (RB);
  * a redirecting environment variable refuses the start, and doppler sees only the constructed
    environment (ENV); the deadline is its own verdict, `timeout`, exit 6 (TIMEOUT).

Test seam: R2_MINT_RECEIVE_TOOLDIR=<absolute dir> runs <dir>/doppler instead of the doppler on PATH,
and is honoured only when BOTH posted values start with the synthesized fixture prefix; a real-shaped
pair under the seam exits 78 before any doppler call, so a real credential never reaches a stub.
R2_MINT_RECEIVE_DEADLINE_SECONDS=<1..900> shortens the deadline (it can only shorten it; any other
value refuses the start with exit 2), so the suite can reach the `timeout` verdict.
"""

import sys

# First statement after `import sys`: without -I, PYTHONPATH, PYTHONSTARTUP, the user site and the
# script directory's neighbours could inject code into the process that holds the values.
if not sys.flags.isolated:
    sys.stderr.write("r2-mint-receive: refusing to run without python3 -I (isolated mode)\n")
    sys.exit(78)

import hashlib  # noqa: E402
import hmac  # noqa: E402
import http.server  # noqa: E402
import json  # noqa: E402
import os  # noqa: E402
import re  # noqa: E402
import resource  # noqa: E402
import secrets  # noqa: E402
import shutil  # noqa: E402
import socketserver  # noqa: E402
import subprocess  # noqa: E402
import time  # noqa: E402

ID_RE = re.compile(r"[0-9a-f]{32}")
SECRET_RE = re.compile(r"[0-9a-f]{64}")
ID_LEN = 32
SECRET_LEN = 64
NAME_RE = re.compile(r"[A-Z][A-Z0-9_]{0,127}")
SLUG_RE = re.compile(r"[a-z0-9][a-z0-9_-]{0,63}")
BODY_KEYS = frozenset({"access_key_id", "secret_access_key"})
MAX_BODY = 4096
ALLOWED_ORIGINS = frozenset({"https://dash.cloudflare.com"})
SEAM_ENV = "R2_MINT_RECEIVE_TOOLDIR"
DEADLINE_ENV = "R2_MINT_RECEIVE_DEADLINE_SECONDS"
# Any of these, set at all, refuses the start: each can point the doppler write at another host.
REDIRECT_ENV = ("DOPPLER_API_HOST", "DOPPLER_DASHBOARD_HOST", "DOPPLER_NO_VERIFY_TLS",
                "DOPPLER_CONFIGURATION", "HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy")
# Copied from the caller into doppler's constructed environment when set; nothing else is.
PASS_ENV = ("DOPPLER_TOKEN", "DBUS_SESSION_BUS_ADDRESS", "XDG_RUNTIME_DIR")
FIXTURE_PREFIX = "f1c7f1c7f1c7"
DEADLINE_SECONDS = 900
DOPPLER_TIMEOUT_SECONDS = 60
REQUEST_TIMEOUT_SECONDS = 10

EXIT_CODES = {"ok": 0, "error": 2, "shape-fail": 3, "doppler-fail": 4, "readback-fail": 5,
              "timeout": 6}
SEAM_REFUSED = "seam-refused"  # printed as `error`, exit 78
HTTP_STATUS = {"ok": 200, "shape-fail": 422, "doppler-fail": 502, "readback-fail": 502}


def say(line):
    """The only writer to stdout. Callers pass fixed words, names and integers, never a value."""
    sys.stdout.write(line + "\n")
    sys.stdout.flush()


class ShapeFail(Exception):
    """Raised by the body parser. Carries no message, so nothing about the body can leak through it."""


def _no_duplicate_keys(pairs):
    seen = {}
    for key, value in pairs:
        if key in seen:
            raise ShapeFail()
        seen[key] = value
    return seen


def parse_body(raw):
    """Return (access_key_id, secret_access_key) or raise ShapeFail. Never echoes its input."""
    try:
        obj = json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=_no_duplicate_keys)
    except (ShapeFail, UnicodeDecodeError, ValueError, RecursionError):
        raise ShapeFail() from None
    if type(obj) is not dict or set(obj) != BODY_KEYS:
        raise ShapeFail()
    access_key_id = obj["access_key_id"]
    secret_access_key = obj["secret_access_key"]
    if type(access_key_id) is not str or type(secret_access_key) is not str:
        raise ShapeFail()
    if not ID_RE.fullmatch(access_key_id) or not SECRET_RE.fullmatch(secret_access_key):
        raise ShapeFail()
    return access_key_id, secret_access_key


class Doppler:
    """The single Doppler invocation helper. Values travel on stdin; output streams are discarded."""

    def __init__(self, binary, project, config):
        self.binary = binary
        self.project = project
        self.config = config
        self.env = child_env(binary)

    def set(self, name, value):
        argv = [self.binary, "secrets", "set", name, "--project", self.project,
                "--config", self.config, "--silent"]
        try:
            done = subprocess.run(argv, input=value.encode("ascii"), stdout=subprocess.DEVNULL,
                                  stderr=subprocess.DEVNULL, timeout=DOPPLER_TIMEOUT_SECONDS,
                                  check=False, close_fds=True, env=self.env)
        except (OSError, subprocess.SubprocessError):
            return False
        return done.returncode == 0

    def readback(self, name):
        """(length, SHA-256 digest) of the stored value (one trailing newline dropped), or None. The
        value itself is held only inside this call and never leaves it."""
        argv = [self.binary, "secrets", "get", name, "--plain", "--project", self.project,
                "--config", self.config]
        try:
            done = subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL, timeout=DOPPLER_TIMEOUT_SECONDS,
                                  check=False, close_fds=True, env=self.env)
        except (OSError, subprocess.SubprocessError):
            return None
        if done.returncode != 0:
            return None
        out = done.stdout
        if out.endswith(b"\n"):
            out = out[:-1]
        return len(out), hashlib.sha256(out).digest()


def child_env(binary):
    """doppler's constructed environment: never the caller's (see the header's Environment)."""
    env = {"PATH": os.path.dirname(binary) + ":/usr/bin:/bin", "HOME": os.environ.get("HOME", "/")}
    for key in PASS_ENV:
        if key in os.environ:
            env[key] = os.environ[key]
    return env


class Receiver(socketserver.TCPServer):
    """socketserver.TCPServer rather than http.server.HTTPServer: the latter resolves the bind
    address with getfqdn, a DNS lookup this process has no reason to make."""

    allow_reuse_address = False

    def __init__(self, names, doppler, seam):
        self.names = names
        self.doppler = doppler
        self.seam = seam
        self.nonce_path = "/" + secrets.token_hex(16)
        self.verdict = None
        self.reply_failed = False
        self.consumed = False
        super().__init__(("127.0.0.1", 0), Handler)

    def handle_error(self, request, client_address):
        # The default prints a traceback to stderr. Print nothing; a failure after the one POST was
        # taken still ends the run as `error`.
        if self.consumed and self.verdict is None:
            self.verdict = "error"

    def receive(self, raw):
        """Process the one POST body. Returns the verdict word."""
        try:
            access_key_id, secret_access_key = parse_body(raw)
        except ShapeFail:
            return "shape-fail"
        if self.seam and not (access_key_id.startswith(FIXTURE_PREFIX)
                              and secret_access_key.startswith(FIXTURE_PREFIX)):
            return SEAM_REFUSED
        id_name, secret_name = self.names
        where = "%s/%s" % (self.doppler.project, self.doppler.config)
        # The secret first, the id second: the id is the pair's visible marker, so it changes only once
        # the secret has landed. A failed id write leaves the old id beside the new secret, a pair that
        # fails closed at use, and the stderr line names exactly which key was written.
        if not self.doppler.set(secret_name, secret_access_key):
            sys.stderr.write("r2-mint-receive: doppler-fail: wrote nothing; %s failed, %s not tried;"
                             " %s is unchanged\n" % (secret_name, id_name, where))
            return "doppler-fail"
        if not self.doppler.set(id_name, access_key_id):
            sys.stderr.write("r2-mint-receive: doppler-fail: wrote %s only; %s failed; %s holds a"
                             " mismatched pair until a re-run with a fresh mint\n"
                             % (secret_name, id_name, where))
            return "doppler-fail"
        verdict = "ok"
        for name, value in ((id_name, access_key_id), (secret_name, secret_access_key)):
            got = self.doppler.readback(name)
            if got is None:
                verdict = "readback-fail"
                continue
            length, digest = got
            say("readback %s len=%d" % (name, length))
            # A digest compare, not a length check: a stale earlier pair has the same lengths.
            if not hmac.compare_digest(digest, hashlib.sha256(value.encode("ascii")).digest()):
                verdict = "readback-fail"
        return verdict


class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "r2-mint-receive"
    sys_version = ""
    protocol_version = "HTTP/1.0"
    timeout = REQUEST_TIMEOUT_SECONDS

    def log_message(self, format, *args):  # noqa: A002 - the base class's signature
        pass

    def send_error(self, code, message=None, explain=None):
        # The default page quotes the request line; answer with the bare status instead.
        self._reply(code, "")

    def _host_allowed(self):
        """Exactly one Host header, exactly 127.0.0.1:<port>: a rebound DNS name is refused."""
        hosts = self.headers.get_all("Host") or []
        return len(hosts) == 1 and hosts[0] == "127.0.0.1:%d" % self.server.server_address[1]

    def _json_body(self):
        ctype = self.headers.get("Content-Type", "")
        return ctype.split(";", 1)[0].strip().lower() == "application/json"

    def _origin_allowed(self):
        return self.headers.get("Origin") in ALLOWED_ORIGINS

    def _reply(self, code, word, extra_headers=()):
        body = (word + "\n").encode("ascii") if word else b""
        self.send_response(code)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        for key, value in extra_headers:
            self.send_header(key, value)
        self.end_headers()
        if body and self.command != "HEAD":
            self.wfile.write(body)

    def _cors(self):
        if not self._origin_allowed():
            return ()
        return (("Access-Control-Allow-Origin", self.headers.get("Origin")), ("Vary", "Origin"))

    def _on_nonce_path(self):
        return hmac.compare_digest(self.path.encode("utf-8", "replace"),
                                   self.server.nonce_path.encode("ascii"))

    def _not_found(self):
        self._reply(404, "")

    do_GET = do_HEAD = do_PUT = do_DELETE = do_PATCH = _not_found

    def do_OPTIONS(self):
        if not self._host_allowed():
            self._reply(403, "")
            return
        if not self._on_nonce_path() or not self._origin_allowed() \
                or self.headers.get("Access-Control-Request-Method") != "POST":
            self._reply(404 if not self._on_nonce_path() else 403, "")
            return
        self._reply(204, "", self._cors() + (
            ("Access-Control-Allow-Methods", "POST"),
            ("Access-Control-Allow-Headers", "content-type"),
            ("Access-Control-Allow-Private-Network", "true"),
            ("Access-Control-Max-Age", "0"),
        ))

    def do_POST(self):
        if not self._on_nonce_path():
            self._not_found()
            return
        if not self._host_allowed():
            self._reply(403, "")
            return
        if "Origin" in self.headers and not self._origin_allowed():
            self._reply(403, "")
            return
        if not self._json_body():
            self._reply(415, "")
            return
        # From here this is the one POST, whatever its outcome.
        self.server.consumed = True
        verdict = "error"
        try:
            raw = self._read_body()
            verdict = "shape-fail" if raw is None else self.server.receive(raw)
        except Exception:  # noqa: BLE001 - every failure is `error`, never its message
            verdict = "error"
        self.server.verdict = verdict
        word = "error" if verdict == SEAM_REFUSED else verdict
        try:
            self._reply(HTTP_STATUS.get(word, 500), word, self._cors())
        except Exception:  # noqa: BLE001 - the client may have gone; the verdict stands
            self.server.reply_failed = True

    def _read_body(self):
        """The raw body, or None when it is not a plain body of 0..MAX_BODY bytes."""
        if "Transfer-Encoding" in self.headers:
            return None
        length = self.headers.get("Content-Length", "")
        if not length.isascii() or not length.isdigit():
            return None
        length = int(length)
        if length > MAX_BODY:
            return None
        raw = self.rfile.read(length)
        if len(raw) != length:
            raise EOFError()
        return raw


def resolve_doppler():
    """(binary, seam) or a (None, exit code) refusal."""
    if SEAM_ENV in os.environ:
        tooldir = os.environ[SEAM_ENV]
        binary = os.path.join(tooldir, "doppler")
        if not os.path.isabs(tooldir) or not os.path.isdir(tooldir) or not os.access(binary, os.X_OK):
            sys.stderr.write("r2-mint-receive: refusing the test seam (%s)\n" % SEAM_ENV)
            return None, 78
        return binary, True
    binary = shutil.which("doppler")
    if binary is None:
        sys.stderr.write("r2-mint-receive: doppler is not on PATH\n")
        return None, 2
    return binary, False


def refused_env():
    """The first redirecting variable that is set, or None."""
    for key in REDIRECT_ENV:
        if key in os.environ:
            return key
    return None


def deadline_seconds():
    """The deadline, or None when the override is malformed or would lengthen it."""
    raw = os.environ.get(DEADLINE_ENV)
    if raw is None:
        return DEADLINE_SECONDS
    if not raw.isascii() or not raw.isdigit() or not 1 <= int(raw) <= DEADLINE_SECONDS:
        return None
    return int(raw)


def main(argv):
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    if len(argv) != 4:
        sys.stderr.write("usage: python3 -I scripts/r2-mint-receive.py <ACCESS_KEY_NAME> <SECRET_NAME>"
                         " <doppler-project> <doppler-config>\n")
        say("error")
        return 2
    id_name, secret_name, project, config = argv
    if not (NAME_RE.fullmatch(id_name) and NAME_RE.fullmatch(secret_name) and id_name != secret_name
            and SLUG_RE.fullmatch(project) and SLUG_RE.fullmatch(config)):
        sys.stderr.write("r2-mint-receive: names must be distinct [A-Z][A-Z0-9_]*, project and config"
                         " [a-z0-9][a-z0-9_-]*\n")
        say("error")
        return 2
    redirect = refused_env()
    if redirect is not None:
        sys.stderr.write("r2-mint-receive: refusing to start: %s is set and can send the pair to"
                         " another host; unset it and re-run\n" % redirect)
        say("error")
        return 2
    deadline_s = deadline_seconds()
    if deadline_s is None:
        sys.stderr.write("r2-mint-receive: refusing to start: %s must be 1..%d\n"
                         % (DEADLINE_ENV, DEADLINE_SECONDS))
        say("error")
        return 2
    binary, seam = resolve_doppler()
    if binary is None:
        say("error")
        return seam
    server = Receiver((id_name, secret_name), Doppler(binary, project, config), seam)
    try:
        host, port = server.server_address[:2]
        say("listen http://%s:%d%s" % (host, port, server.nonce_path))
        server.timeout = 0.5
        deadline = time.monotonic() + deadline_s
        while server.verdict is None and time.monotonic() < deadline:
            server.handle_request()
    finally:
        server.server_close()
    # No verdict and nothing taken is the deadline (exit 6), never the usage code (AN-8).
    verdict = server.verdict or ("error" if server.consumed else "timeout")
    if verdict == SEAM_REFUSED:
        say("error")
        return 78
    say(verdict)
    return EXIT_CODES[verdict]


if __name__ == "__main__":
    try:
        code = main(sys.argv[1:])
    except BaseException:  # noqa: BLE001 - no traceback: it could quote a frame holding a value
        code = 2
        try:
            say("error")
        except Exception:  # noqa: BLE001 - stdout itself is gone; the exit code still says error
            code = 2
    sys.exit(code)
