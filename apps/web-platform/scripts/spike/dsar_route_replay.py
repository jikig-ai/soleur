"""Run shipped account-export handlers against disposable PostgREST and PostgreSQL."""

from base64 import urlsafe_b64encode
from contextlib import ExitStack
from hashlib import sha256
from hmac import digest
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import socket
import subprocess
from tempfile import TemporaryDirectory
from threading import Thread
from time import monotonic, sleep, time
from uuid import uuid4

from dsar_postgres_http import Lifecycle, OTHER, SESSION, SUBJECT, uid

APP = Path(__file__).resolve().parents[2]
JWT_SECRET = "synthetic-dsar-route-replay-secret-only"
IMAGE = "public.ecr.aws/supabase/postgrest@sha256:8b53afca2e239bc90a0facdb880710232886c38dae5743a57d66056e96d5596a"


def token(role, **claims):
    def encode(value):
        return urlsafe_b64encode(value).rstrip(b"=")

    header = encode(b'{"alg":"HS256","typ":"JWT"}')
    payload = encode(json.dumps({"role": role, "exp": int(time()) + 180, **claims}).encode())
    message = header + b"." + payload
    return (message + b"." + encode(digest(JWT_SECRET.encode(), message, sha256))).decode()


class UnixHTTPConnection(HTTPConnection):
    def __init__(self, path):
        super().__init__("localhost", timeout=5)
        self.path = path

    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(str(self.path))


def gateway(path):
    class Handler(BaseHTTPRequestHandler):
        def forward(self):
            if not self.path.startswith("/rest/v1/"):
                self.send_error(404)
                return
            connection = UnixHTTPConnection(path)
            try:
                headers = {key: value for key, value in self.headers.items()
                           if key.lower() in {"authorization", "accept", "content-type", "prefer"}}
                body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
                connection.request(self.command, self.path.removeprefix("/rest/v1"), body, headers)
                response = connection.getresponse()
                self.send_response(response.status)
                for key, value in response.getheaders():
                    if key.lower() in {"content-type", "content-range", "preference-applied"}:
                        self.send_header(key, value)
                self.end_headers()
                self.wfile.write(response.read())
            finally:
                connection.close()

        do_GET = do_POST = do_PATCH = forward

        def log_message(self, *_):
            pass

    return Handler


def run():
    node_version = subprocess.check_output(["node", "--version"], text=True).strip()
    if node_version != "v" + (APP / ".nvmrc").read_text().strip():
        raise RuntimeError("Run this replay with the web platform's pinned Node version")
    with TemporaryDirectory(prefix="dsar-route-", dir="/tmp") as scratch, ExitStack() as stack:
        root = Path(scratch)
        socket_dir = root / "sockets"
        # The containers run the postgres and PostgREST UIDs. Their only
        # shared directory contains sockets under a private host parent.
        socket_dir.mkdir()
        socket_dir.chmod(0o777)
        app = stack.enter_context(Lifecycle(root, socket_dir=socket_dir))
        app.query(f"""
            CREATE ROLE authenticator LOGIN NOINHERIT;
            GRANT anon, authenticated, service_role TO authenticator;
            GRANT SELECT ON public.dsar_export_jobs TO authenticated;
            GRANT USAGE ON SCHEMA auth TO authenticated;
            CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS $$
                SELECT (current_setting('request.jwt.claims', true)::jsonb->>'sub')::uuid
            $$;
            INSERT INTO public.workspaces VALUES ({uid(SUBJECT)});
            INSERT INTO public.workspace_members VALUES ({uid(SUBJECT)}, {uid(SUBJECT)});
            UPDATE public.codex_history_transfer_notice_issuances
            SET auth_mode_generation = 9223372036854775807 WHERE member_user_id = {uid(SUBJECT)};
        """)
        proof_sql = f"SELECT public.issue_dsar_export_proof({uid(SUBJECT)}, {uid(SUBJECT)}, {uid(SESSION)}, NULL);"
        first = app.query(proof_sql, role="service_role")
        snapshot = app.query(f"""SELECT job_id FROM public.admit_dsar_export_request(
            {uid(first)}, {uid(SUBJECT)}, {uid(SUBJECT)}, {uid(SESSION)}, NULL, NULL
        );""", role="service_role")
        app.query(f"""UPDATE public.dsar_export_jobs SET status = 'completed',
            requested_at = clock_timestamp() - interval '61 seconds',
            signed_url_expires_at = clock_timestamp() + interval '1 hour'
            WHERE id = {uid(snapshot)};""")
        legacy = app.seed_legacy()
        app.query(f"""UPDATE public.dsar_export_jobs SET status = 'completed',
            owner_session_id = {uid(SESSION)}, signed_url_expires_at = clock_timestamp() - interval '1 second'
            WHERE id = {uid(legacy)};""")
        proof = app.query(proof_sql, role="service_role")
        held_job = app.job(snapshot)
        if app.has_snapshot(snapshot):
            raise RuntimeError("Completed fixture job still has its admission snapshot")
        container = f"dsar-postgrest-{uuid4()}"
        subprocess.run([
            "docker", "run", "--detach", "--pull=never", "--network", "none", "--name", container,
            "--mount", f"type=bind,source={socket_dir},target=/fixture",
            "-e", "PGRST_DB_URI=postgresql://authenticator@/postgres?host=/fixture",
            "-e", "PGRST_DB_ANON_ROLE=anon", "-e", f"PGRST_JWT_SECRET={JWT_SECRET}",
            "-e", "PGRST_SERVER_UNIX_SOCKET=/fixture/rest.sock",
            "-e", "PGRST_SERVER_UNIX_SOCKET_MODE=0666", IMAGE,
        ], check=True, stdout=subprocess.DEVNULL, timeout=20)
        stack.callback(subprocess.run, ["docker", "rm", "-f", container], check=True,
                       stdout=subprocess.DEVNULL, timeout=15)
        rest_socket = socket_dir / "rest.sock"
        deadline = monotonic() + 12
        while True:
            connection = UnixHTTPConnection(rest_socket)
            try:
                connection.request("GET", "/")
                if connection.getresponse().status == 200:
                    break
            except (FileNotFoundError, ConnectionRefusedError):
                pass
            finally:
                connection.close()
            if monotonic() >= deadline:
                subprocess.run(["docker", "logs", "--tail", "20", container], check=True, timeout=10)
                raise RuntimeError("Disposable PostgREST did not become ready")
            sleep(0.1)

        server = ThreadingHTTPServer(("127.0.0.1", 0), gateway(rest_socket))
        stack.callback(server.server_close)
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        stack.callback(thread.join, 5)
        stack.callback(server.shutdown)
        url = f"http://127.0.0.1:{server.server_port}"
        subprocess.run([
            "node", "node_modules/vitest/vitest.mjs", "run", "test/dsar-route-disposable.test.ts",
        ], cwd=APP, env={
            "PATH": os.environ["PATH"], "HOME": str(root),
            "DSAR_ROUTE_FIXTURE_URL": url, "SUPABASE_URL": url,
            "SUPABASE_SERVICE_ROLE_KEY": token("service_role"),
            "SENTRY_USERID_PEPPER": "dsar-route-replay-synthetic-pepper",
            "DSAR_ROUTE_FIXTURE_OWNER": token("authenticated", sub=SUBJECT, session_id=SESSION),
            "DSAR_ROUTE_FIXTURE_OTHER": token("authenticated", sub=OTHER, session_id=SESSION),
            "DSAR_ROUTE_FIXTURE_PROOF": proof,
            "DSAR_ROUTE_FIXTURE_SNAPSHOT": snapshot, "DSAR_ROUTE_FIXTURE_LEGACY": legacy,
        }, check=True, timeout=90)
        if app.job(snapshot) != held_job or app.has_snapshot(snapshot):
            raise RuntimeError("Shipped legacy handlers mutated the held snapshot job")
        audit_count = app.query(f"""SELECT count(*) FROM public.dsar_export_audit_pii
            WHERE job_id = {uid(snapshot)} AND event_type <> 'enqueue';""")
        if audit_count != "0":
            raise RuntimeError("Shipped legacy handlers audited an action on the held snapshot job")


if __name__ == "__main__":
    run()
