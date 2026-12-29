"""Synthetic loopback HTTP and worker candidate, with no production entry point."""

from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import os
from signal import SIGTERM, signal
import subprocess
from tempfile import TemporaryDirectory
from threading import Lock, Thread
from time import sleep
from uuid import UUID, uuid4
from urllib.parse import parse_qs, urlsplit

from dsar_attempt_store import AttemptStore, Refused

HERE = Path(__file__).resolve().parent
MIGRATIONS = HERE / "../../supabase/migrations"
SUBJECT = "00000000-0000-4000-8000-000000000001"
WORKSPACE = "00000000-0000-4000-8000-000000000002"
SESSION = "00000000-0000-4000-8000-000000000003"
OTHER = "00000000-0000-4000-8000-000000000004"
REPLACEMENT = "00000000-0000-4000-8000-000000000005"
TEAM = "00000000-0000-4000-8000-000000000006"
SESSIONS = {"original": (SUBJECT, SESSION), "replacement": (SUBJECT, REPLACEMENT),
            "other": (OTHER, SESSION)}
ARCHIVE_FIXTURE_KEY = "dsar-disposable-fixture"


def uid(value):
    return f"'{UUID(value)}'::uuid"


class Lifecycle:
    def __init__(self, root, *, socket_dir=None):
        self.root = root
        self.socket_dir = socket_dir
        self.postgres_socket = "/fixture" if socket_dir is not None else "/tmp"
        self.volume = root / "private-archive"
        self.volume.mkdir(mode=0o700)
        self.store = AttemptStore(root / "authority.sqlite", self.volume, initialize=True)
        self.container = f"dsar-http-fixture-{uuid4()}"
        self.lock = Lock()

    def __enter__(self):
        with ExitStack() as stack:
            # Register teardown before launch so setup failures still remove the fixture.
            stack.callback(self.cleanup_container)
            mount = []
            if self.socket_dir is not None:
                mount = ["--mount", f"type=bind,source={self.socket_dir},target={self.postgres_socket}"]
            subprocess.run([
                "docker", "run", "--detach", "--pull=never", "--network", "none", "--user", "postgres",
                *mount, "--name", self.container, "--entrypoint", "/bin/bash", "public.ecr.aws/supabase/postgres:17.6.1.167",
                "-euc", 'data=$(mktemp -d); initdb -D "$data" -A trust >/dev/null; '
                'exec postgres -D "$data" -k "$1" -c listen_addresses=', "postgres", self.postgres_socket,
            ], check=True, stdout=subprocess.DEVNULL, timeout=20)
            subprocess.run([
                "docker", "exec", self.container, "/bin/bash", "-euc",
                'for i in {1..100}; do if pg_isready -q -h "$1"; then exit 0; fi; sleep 0.1; done; exit 1',
                "pg_isready", self.postgres_socket,
            ], check=True, timeout=15)
            self.bootstrap()
            server = ThreadingHTTPServer(("127.0.0.1", 0), self.handler())
            stack.callback(server.server_close)
            thread = Thread(target=server.serve_forever, daemon=True)
            thread.start()
            stack.callback(thread.join, 5)
            stack.callback(server.shutdown)
            self.url = f"http://127.0.0.1:{server.server_port}"
            self.cleanup = stack.pop_all()
        return self

    def __exit__(self, *exc):
        self.cleanup.close()

    def cleanup_container(self):
        subprocess.run(["docker", "rm", "-f", self.container], stdout=subprocess.DEVNULL,
                       check=True, timeout=15)

    def query(self, sql, *, role=None, denial=False):
        if role:
            assert role == "service_role"
            sql = "SET ROLE service_role;\n" + sql
        result = subprocess.run([
            "docker", "exec", "-i", self.container, "psql", "-h", self.postgres_socket,
            "--no-psqlrc", "-qAt", "-v", "ON_ERROR_STOP=1", "-v", "VERBOSITY=verbose",
        ], input=sql, capture_output=True, text=True, timeout=10)
        if denial:
            if result.returncode and "42501:" in result.stderr:
                return True
            if result.returncode:
                raise RuntimeError(result.stderr)
            return False
        if result.returncode:
            raise RuntimeError(result.stderr)
        return result.stdout.strip() or None

    def bootstrap(self):
        self.query("""
            CREATE SCHEMA auth;
            CREATE TABLE auth.users (id uuid PRIMARY KEY);
            CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS 'SELECT NULL::uuid';
            CREATE SCHEMA cron;
            CREATE TABLE cron.job (jobname text PRIMARY KEY, schedule text, command text);
            CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS $$
              INSERT INTO cron.job VALUES ($1, $2, $3)
              ON CONFLICT (jobname) DO UPDATE SET schedule = EXCLUDED.schedule, command = EXCLUDED.command;
              SELECT 1::bigint;
            $$;
            CREATE ROLE anon;
            CREATE ROLE authenticated;
            CREATE ROLE service_role BYPASSRLS;
        """ + (MIGRATIONS / "041_dsar_export_jobs.sql").read_text() + (MIGRATIONS / "226_dsar_export_claim_recovery.sql").read_text() + """
            ALTER TABLE public.dsar_export_jobs ADD COLUMN workspace_id uuid NOT NULL;
            GRANT INSERT ON public.dsar_export_jobs TO service_role;
            CREATE TABLE public.workspaces (id uuid PRIMARY KEY);
            CREATE TABLE public.workspace_members (workspace_id uuid, user_id uuid, PRIMARY KEY (workspace_id, user_id));
            CREATE FUNCTION public.is_workspace_member(p_workspace_id uuid, p_user_id uuid)
            RETURNS boolean LANGUAGE sql AS $$
              SELECT EXISTS (SELECT FROM public.workspace_members
                WHERE workspace_id = p_workspace_id AND user_id = p_user_id)
            $$;
            CREATE TABLE public.codex_history_transfer_notice_issuances (
              conversation_id uuid, workspace_id uuid, member_user_id uuid, auth_mode_generation bigint,
              workspace_member_created_at timestamptz, nonce_hash text, delivered_at timestamptz, issued_at timestamptz
            );
        """ + (MIGRATIONS / "160_dsar_export_audit_pii_cascade_null_carveout.sql").read_text()
            + (MIGRATIONS / "227_dsar_notice_admission.sql").read_text()
            + (MIGRATIONS / "229_dsar_notice_snapshot_bigint.sql").read_text()
            + (HERE / "dsar-postgres-pointer.sql").read_text()
            + "GRANT SELECT, UPDATE, DELETE, TRUNCATE ON public.dsar_export_jobs TO service_role;"
            + (MIGRATIONS / "230_dsar_legacy_rollout_fence.sql").read_text())
        self.query(f"""
            INSERT INTO auth.users VALUES ({uid(SUBJECT)}), ({uid(OTHER)});
            INSERT INTO public.workspaces VALUES ({uid(WORKSPACE)}), ({uid(TEAM)});
            INSERT INTO public.workspace_members VALUES ({uid(WORKSPACE)}, {uid(SUBJECT)}),
              ({uid(TEAM)}, {uid(SUBJECT)}), ({uid(TEAM)}, {uid(OTHER)});
            INSERT INTO public.codex_history_transfer_notice_issuances VALUES
              (gen_random_uuid(), {uid(TEAM)}, {uid(SUBJECT)}, 2, now(), repeat('a', 64), NULL, now()),
              (gen_random_uuid(), {uid(TEAM)}, {uid(OTHER)}, 3, now(), repeat('b', 64), now(), now());
        """)

    def seed_legacy(self):
        return self.query(f"""
            INSERT INTO public.dsar_export_jobs (user_id, workspace_id)
            VALUES ({uid(OTHER)}, {uid(TEAM)}) RETURNING id;
        """)

    def new_claim(self, claim):
        return self.query(f"SELECT id FROM public.claim_next_dsar_export_job({uid(claim)});", role="service_role")

    def legacy_sweep(self):
        command = self.query("SELECT command FROM cron.job WHERE jobname = 'dsar-export-bundle-ttl-sweep';")
        if not command:
            raise RuntimeError("Legacy expiry schedule did not register")
        self.query(command)

    def legacy_delete_denied(self, job):
        return self.query(f"DELETE FROM public.dsar_export_jobs WHERE id = {uid(job)};",
                          role="service_role", denial=True)

    def legacy_claim(self):
        return self.query("SELECT id FROM public.claim_next_dsar_export_job();", role="service_role")

    def legacy_insert_denied(self):
        return self.query(f"""
            INSERT INTO public.dsar_export_jobs (user_id, workspace_id) VALUES ({uid(SUBJECT)}, {uid(WORKSPACE)});
        """, role="service_role", denial=True)

    def legacy_reset_denied(self, job):
        assert self.job(job)["status"] == "running"
        return self.query("""
            UPDATE public.dsar_export_jobs SET status = 'pending', started_at = NULL WHERE status = 'running';
        """, role="service_role", denial=True)

    def legacy_reissue_denied(self, job):
        return self.query(f"""
            UPDATE public.dsar_export_jobs
            SET owner_session_id = {uid(REPLACEMENT)}, signed_url_expires_at = clock_timestamp() + interval '168 hours'
            WHERE id = {uid(job)} AND user_id = {uid(SUBJECT)};
        """, role="service_role", denial=True)

    def legacy_download_denied(self, job):
        return self.query(f"""
            UPDATE public.dsar_export_jobs SET status = 'delivered', delivered_at = clock_timestamp()
            WHERE id = {uid(job)} AND status = 'completed';
        """, role="service_role", denial=True)

    def insert_unrelated_attempt(self, job, attempt):
        self.query(f"""
            INSERT INTO dsar_pointer_fixture.attempts(id, job, claim)
            VALUES ({uid(attempt)}, {uid(job)}, gen_random_uuid());
        """)

    def replace_pointer(self, job, attempt):
        self.query(f"""
            UPDATE dsar_pointer_fixture.pointers SET attempt = {uid(attempt)} WHERE job = {uid(job)};
        """)

    def restore_completed_status(self, job):
        self.query(f"""
            INSERT INTO auth.users VALUES ({uid(SUBJECT)}) ON CONFLICT DO NOTHING;
            UPDATE public.dsar_export_jobs SET status = 'completed', delivered_at = NULL, user_id = {uid(SUBJECT)}
            WHERE id = {uid(job)};
        """)

    def delete_source_notices(self):
        self.query("DELETE FROM public.codex_history_transfer_notice_issuances;")

    def account_exists(self, subject):
        return self.query(f"SELECT 1 FROM auth.users WHERE id = {uid(subject)};") == "1"

    def admit(self, subject, session):
        if self.store.is_erased(subject) or not self.account_exists(subject):
            return None
        workspace = WORKSPACE if subject == SUBJECT else TEAM
        proof = self.query(f"""
            SELECT public.issue_dsar_export_proof({uid(subject)}, {uid(workspace)}, {uid(session)}, NULL);
        """, role="service_role")
        result = self.query(f"""
            SELECT row_to_json(r) FROM public.admit_dsar_export_request(
              {uid(proof)}, {uid(subject)}, {uid(workspace)}, {uid(session)}, NULL, NULL
            ) AS r;
        """, role="service_role")
        return json.loads(result)

    def elapse_admission_limit(self):
        self.query("""
            UPDATE public.dsar_export_jobs SET requested_at = clock_timestamp() - interval '61 seconds'
            WHERE notice_snapshot_required;
        """)

    def job(self, job):
        result = self.query(f"SELECT row_to_json(j) FROM public.dsar_export_jobs AS j WHERE j.id = {uid(job)};")
        return json.loads(result) if result else None

    def has_snapshot(self, job):
        return self.query(f"SELECT 1 FROM public.dsar_notice_snapshots WHERE job_id = {uid(job)};") == "1"

    def write_one(self):
        claim = str(uuid4())
        job = self.new_claim(claim)
        if job is None:
            raise Refused("no snapshot job available")
        attempt, content = self.write_claimed(job, claim)
        return claim, attempt, content

    def run_worker_until_sigterm(self):
        stopping = False

        def request_stop(_signum, _frame):
            nonlocal stopping
            stopping = True

        previous_handler = signal(SIGTERM, request_stop)
        try:
            # Finish work already claimed before stopping at the poll boundary.
            while not stopping:
                claim = str(uuid4())
                job = self.new_claim(claim)
                if job is None:
                    sleep(0.25)
                    continue
                attempt, content = self.write_claimed(job, claim)
                if self.publish(job, claim, attempt, content) != attempt:
                    raise Refused("worker could not publish its archive")
        finally:
            signal(SIGTERM, previous_handler)

    def write_claimed(self, job, claim):
        row = self.job(job)
        if row is None or row["status"] != "running" or row["claim_id"] != claim:
            raise Refused("worker no longer owns the job claim")
        subject, workspace = (row[key] for key in ("user_id", "workspace_id"))
        if not row["notice_snapshot_required"]:
            raise Refused("legacy job cannot enter the candidate")
        superseded = self.query(f"""
            SELECT a.claim, a.id FROM dsar_pointer_fixture.attempts AS a
            WHERE a.job = {uid(job)} AND a.claim <> {uid(claim)};
        """)
        for line in superseded.splitlines() if superseded else ():
            old_claim, old_attempt = line.split("|")
            self.reconcile_publication(job, old_claim, UUID(old_attempt).hex)
        # Assembly uses private fixture scratch and the database claim. Start
        # the shorter storage lease after assembly, before any attempt bytes.
        with TemporaryDirectory(dir=self.root, prefix="assembly-") as assembly:
            # Start Node directly so the timeout owns the builder, even during cold imports.
            # Loading the worker alone took 14s. Its independent 10s archive deadline starts after import.
            result = subprocess.run([
                "node", "--import", "tsx", str(HERE / "dsar-claimed-archive.ts"),
                job, subject, workspace, claim,
            ], cwd=HERE.parent.parent, check=False, capture_output=True, timeout=60, env={
                "PATH": os.environ["PATH"],
                "NODE_ENV": "test",
                "SENTRY_USERID_PEPPER": "disposable-dsar-fixture",
                "SUPABASE_URL": self.url,
                "SUPABASE_SERVICE_ROLE_KEY": ARCHIVE_FIXTURE_KEY,
                "TMPDIR": assembly,
            })
        if result.returncode or not result.stdout.startswith(b"PK"):
            raise Refused(f"application archive assembly failed: {result.stderr.decode()}")
        content = result.stdout
        return self.stage_claimed_archive(job, claim, content), content

    def stage_claimed_archive(self, job, claim, content):
        row = self.job(job)
        if row is None or not row["notice_snapshot_required"] or row["status"] != "running" or row["claim_id"] != claim:
            raise Refused("archive staging requires the current snapshot claim")
        self.store.admit(job, row["user_id"], row["owner_session_id"], lifetime=168 * 3600)
        attempt = self.store.reserve(job, lease=8)
        try:
            reserved = self.query(f"SELECT dsar_pointer_fixture.reserve({uid(job)}, {uid(claim)}, {uid(attempt)});")
            if reserved != "t":
                raise Refused("PostgreSQL reservation rejected")
            with self.store.start_writer(attempt) as writer:
                writer.communicate(content, timeout=9)
                if writer.returncode:
                    raise Refused("supervised writer failed")
        except (OSError, Refused, RuntimeError, subprocess.TimeoutExpired):
            self.store.revoke(attempt)
            self.store.cleanup(attempt)
            raise
        return attempt

    def publish(self, job, claim, attempt, content):
        with self.lock:
            row = self.job(job)
            if row is None or row["user_id"] is None or row["claim_id"] != claim:
                return None
            sealed_bytes = (self.volume / attempt).read_bytes()
            if content != sealed_bytes:
                return None
            self.store.publish(job, attempt)
            candidate = self.query(f"""
                SELECT dsar_pointer_fixture.publish_bytes(
                  {uid(job)}, {uid(claim)}, {uid(attempt)}, decode('{sealed_bytes.hex()}', 'hex')
                );
            """)
            if candidate is None:
                self._resolve_publication(job, claim, attempt)
                return None
            return UUID(candidate).hex

    def reconcile_publication(self, job, claim, attempt):
        with self.lock:
            return self._resolve_publication(job, claim, attempt)

    def _resolve_publication(self, job, claim, attempt):
        # Take the finalizer's row lock first, then read in a fresh statement
        # snapshot so a commit that completed during the wait is visible.
        # A failed read or lock wait leaves the sealed bytes for retry.
        state = self.query(f"""
            BEGIN ISOLATION LEVEL READ COMMITTED;
            SET LOCAL lock_timeout = '2s';
            DO $lock$
            BEGIN
                PERFORM FROM public.dsar_export_jobs AS j WHERE j.id = {uid(job)} FOR UPDATE;
            END
            $lock$;
            SELECT CASE
                WHEN p.attempt = a.id THEN 'published'
                WHEN p.attempt IS NULL AND j.status = 'running' AND j.user_id IS NOT NULL
                  AND j.claim_id = a.claim AND j.claim_expires_at > clock_timestamp()
                  THEN 'retry'
                ELSE 'retired'
            END
            FROM dsar_pointer_fixture.attempts AS a
            LEFT JOIN public.dsar_export_jobs AS j ON j.id = a.job
            LEFT JOIN dsar_pointer_fixture.pointers AS p ON p.job = a.job
            WHERE a.job = {uid(job)} AND a.claim = {uid(claim)} AND a.id = {uid(attempt)};
            COMMIT;
        """)
        if state is None:
            raise Refused("publication attempt is unregistered")
        if state == "retired":
            self.store.discard_unpublished(job, attempt)
            self.store.cleanup(attempt)
        return state

    def elapse(self, job):
        self.query(f"""
            UPDATE public.dsar_export_jobs SET signed_url_expires_at = clock_timestamp() - interval '1 second'
            WHERE id = {uid(job)};
        """)

    def sweep(self):
        with self.lock:
            rows = self.query("""
                SELECT row_to_json(expiring) FROM (
                  SELECT j.id AS job, p.attempt
                  FROM public.dsar_export_jobs AS j JOIN dsar_pointer_fixture.pointers AS p ON p.job = j.id
                  WHERE j.status = 'completed' AND j.signed_url_expires_at <= clock_timestamp()
                ) AS expiring;
            """)
            for line in rows.splitlines() if rows else ():
                row = json.loads(line)
                attempt = UUID(row["attempt"]).hex
                self.store.revoke(attempt)
                self.query(f"UPDATE public.dsar_export_jobs SET status = 'expired' WHERE id = {uid(row['job'])};")
                self.store.cleanup(attempt)
            self.store.drain()

    def restore(self):
        with self.lock:
            self.store.reconcile()

    def dispatch(self, method, path, subject, session):
        with self.lock:
            if (method, path) == ("POST", "/requests"):
                receipt = self.admit(subject, session)
                if receipt is None:
                    return 410, {}
                if receipt["outcome"] == "rate_limited":
                    return 429, {}
                if receipt["outcome"] != "admitted":
                    raise RuntimeError("Unexpected fresh admission result")
                return 202, {"id": receipt["job_id"]}
            if (method, path) == ("DELETE", "/account"):
                self.store.erase(subject)
                self.query(f"DELETE FROM auth.users WHERE id = {uid(subject)};")
                return 204, b""
            parts = path.strip("/").split("/")
            if len(parts) != 3 or parts[0] != "jobs":
                return 404, {}
            _, job, action = parts
            row = self.query(f"""
                SELECT row_to_json(j)::jsonb || jsonb_build_object('attempt', p.attempt)
                FROM public.dsar_export_jobs AS j JOIN dsar_pointer_fixture.pointers AS p ON p.job = j.id
                WHERE j.id = {uid(job)} AND j.user_id = {uid(subject)} AND j.notice_snapshot_required
                  AND j.status = 'completed' AND j.signed_url_expires_at > clock_timestamp();
            """)
            if row is None:
                return 410, {}
            selected = json.loads(row)
            attempt = UUID(selected["attempt"]).hex
            try:
                if (method, action) == ("POST", "reissue"):
                    self.store.reissue(job, subject, session, expected_attempt=attempt)
                    self.query(f"""
                        UPDATE public.dsar_export_jobs SET owner_session_id = {uid(session)} WHERE id = {uid(job)};
                    """)
                    return 200, {}
                if (method, action) == ("GET", "download"):
                    if selected["owner_session_id"] != session:
                        return 409, {}
                    body = self.store.download(job, subject, session, expected_attempt=attempt)
                    self.query(f"""
                        UPDATE public.dsar_export_jobs SET status = 'delivered', delivered_at = clock_timestamp()
                        WHERE id = {uid(job)};
                    """)
                    self.store.drain()
                    return 200, body
            except Refused:
                return 410, {}
            return 404, {}

    def archive_request(self, method, path, body):
        target = urlsplit(path)
        if method == "POST" and target.path == "/rest/v1/rpc/read_dsar_notice_snapshot":
            args = json.loads(body)
            result = self.query(f"""
                SELECT public.read_dsar_notice_snapshot(
                    {uid(args['p_job_id'])}, {uid(args['p_user_id'])},
                    {uid(args['p_workspace_id'])}, {uid(args['p_claim_id'])}
                );
            """, role="service_role")
            return 200, json.loads(result) if result is not None else None
        # The synthetic job contains no attachments. Pin the SDK's subject
        # and selected columns so the empty fixture is scoped.
        if method == "POST" and target.path == "/storage/v1/object/list/chat-attachments":
            if json.loads(body).get("prefix") == SUBJECT:
                return 200, []
        if method == "GET" and target.path == "/rest/v1/workspace_members":
            if parse_qs(target.query) == {"select": ["workspace_id"], "user_id": [f"eq.{SUBJECT}"]}:
                return 200, []
        return 404, {"message": "Unexpected disposable archive request"}

    def handler(self):
        lifecycle = self

        class Handler(BaseHTTPRequestHandler):
            def respond(self):
                scheme, _, auth = self.headers.get("Authorization", "").partition(" ")
                if scheme == "Bearer" and auth == ARCHIVE_FIXTURE_KEY:
                    if self.headers.get("apikey") != ARCHIVE_FIXTURE_KEY:
                        status, content = 401, {}
                    else:
                        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
                        status, content = lifecycle.archive_request(self.command, self.path, body)
                elif scheme != "Bearer" or auth not in SESSIONS:
                    status, content = 401, {}
                else:
                    status, content = lifecycle.dispatch(self.command, self.path, *SESSIONS[auth])
                is_archive = isinstance(content, bytes) and status == 200
                body = content if isinstance(content, bytes) else json.dumps(content).encode()
                self.send_response(status)
                self.send_header("Content-Type", "application/zip" if is_archive else "application/json")
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *_args):
                pass

            do_GET = do_POST = do_DELETE = respond

        return Handler
