"""Run explicitly with Python. All database traffic stays on a disposable container's socket."""
import json
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch

import codex_ledger as ledger

HERE = Path(__file__).resolve().parent
MIG = HERE.parents[1] / "supabase/migrations"
RECOVERY_TABLES = (
    "_schema_migrations", "agent_engine_runs", "agent_engine_attempts",
    "agent_engine_events", "agent_engine_recovery_checkpoints", "workspace_engine_settings",
    "codex_history_transfer_acknowledgments", "workspace_members", "conversations",
)


def run(*args, **kw):
    return subprocess.run(args, check=True, text=True, stdout=subprocess.PIPE,
                          timeout=60, **kw).stdout.strip()


class Source(unittest.TestCase):
    def test_217_is_required_in_every_mode(self):
        for mode in ("inspect", "rehearse", "apply", "verify"):
            with self.subTest(mode=mode):
                sql = ledger.render(mode, None if mode == "inspect" else "a" * 64)
                self.assertRegex(sql, r"(?m)^\('217_approval_request_merge\.sql',"
                                      r"'e0f9eaea66c2bfe8cea1156be9f38e3218e501f0'\)")
                self.assertNotIn("217_approval_request_merge.down.sql", sql)

    def test_tree_drift_even_with_identical_forward_files(self):
        # A rollback-only change alters the directory object, not the forward inventory.
        git = ledger.git
        for ref in ("origin/main", "HEAD"):
            directory = f"{git('rev-parse', '--verify', ref)}:{ledger.DIR}"

            def changed_tree(*args):
                if args == ("rev-parse", "--verify", directory):
                    return "f" * 40
                return git(*args)

            for mode in ("inspect", "rehearse", "apply", "verify"):
                with self.subTest(ref=ref, mode=mode), patch.object(ledger, "git", changed_tree):
                    with self.assertRaisesRegex(ValueError, "migration tree"):
                        ledger.render(mode, None if mode == "inspect" else "a" * 64)

    def test_template_is_bound_to_commit(self):
        baseline = ledger.render("inspect")
        with patch.object(Path, "read_text", return_value="SELECT 'substituted';"):
            self.assertEqual(ledger.render("inspect"), baseline)


class Recovery(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.container = run("docker", "run", "--pull=never", "--rm", "--network", "none",
                            "--user", "postgres", "--entrypoint", "sleep", "-d",
                            "public.ecr.aws/supabase/postgres:17.6.1.167", "600")
        cls.addClassCleanup(run, "docker", "stop", "-t", "1", cls.container)
        cls.cmd = ["docker", "exec", "-i", cls.container]
        run(*cls.cmd, "bash", "-euc", """
            initdb -D /tmp/ledger -A trust >/dev/null
            pg_ctl -D /tmp/ledger -o '-k /tmp -c listen_addresses=' -l /tmp/server.log -w start
        """)
        cls.psql = cls.cmd + ["psql", "-XAtq", "-v", "ON_ERROR_STOP=1", "-h", "/tmp"]
        fixture = run("bash", HERE / "agent-engine-attempt-scope.sh", "emit_legacy_fixture")
        base = ledger.tree("origin/main")
        original = ledger.tree(ledger.ORIGINAL)
        rows = {**base, **{name: original[name] for name, _, _ in ledger.MAP}}
        values = ",".join(f"('{name}','{blob}')" for name, blob in rows.items())
        run(*cls.psql, "postgres", input=fixture + """
            CREATE TABLE public._schema_migrations(filename text PRIMARY KEY, content_sha text,
                applied_at timestamptz NOT NULL DEFAULT '2026-10-10 01:02:03.456789+00');
            ALTER TABLE public._schema_migrations ENABLE ROW LEVEL SECURITY;
            INSERT INTO public._schema_migrations(filename,content_sha) VALUES """ + values + """;
            INSERT INTO public._schema_migrations(filename)
                VALUES ('051_action_class_widening_and_action_sends.down.sql');
            REVOKE EXECUTE ON FUNCTION public.record_codex_history_transfer_acknowledgment(uuid,bigint)
                FROM authenticated;
        """)
        cls.inspect = ledger.render("inspect")

    def setUp(self):
        run(*self.psql, "postgres", input="CREATE DATABASE trial TEMPLATE codex_first;")
        self.addCleanup(run, *self.psql, "postgres", input="DROP DATABASE trial WITH (FORCE);")
        self.db = self.psql + ["trial"]
        self.receipt = json.loads(self.sql(self.inspect))
        self.apply = ledger.render("apply", self.receipt["digest"])
        self.dry = ledger.render("rehearse", self.receipt["digest"])

    def sql(self, stmt):
        return run(*self.db, input=stmt)

    def client(self, *args):
        # Bound open transactions even if the Python coordinator stalls.
        return subprocess.Popen(self.cmd + ["timeout", "25", *self.db[len(self.cmd):], *args],
                                text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE)

    def state(self):
        return self.sql("TABLE public._schema_migrations ORDER BY filename;")

    def refused(self, sql, reason):
        before = self.state()
        result = subprocess.run(self.db, text=True, input=sql, capture_output=True, timeout=15)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(reason, result.stderr)
        self.assertEqual(self.state(), before)

    def test_history(self):
        before = self.state()
        verify = ledger.render("verify", self.receipt["digest"])
        self.refused(verify, "ledger")
        self.assertEqual(len(self.receipt["moves"]), 10)
        self.sql(self.dry)
        self.assertEqual(self.state(), before)
        self.sql(self.apply)
        self.assertEqual(json.loads(self.sql(verify)), self.receipt)
        self.refused(verify.replace("BEGIN READ ONLY;", "BEGIN; UPDATE public._schema_migrations "
                                    "SET applied_at=now() WHERE filename LIKE '219_agent%';"), "receipt")
        for old, new, blob in ledger.MAP:
            self.assertIn(old + "|" + blob, before)
            before = before.replace(old, new)
        self.assertEqual(self.state().splitlines(), sorted(before.splitlines()))
        self.refused(self.apply, "ledger")
        verification = (MIG.parent / "verify/218_agent_engine_event_attempt_scope.sql").read_text()
        result = self.sql("BEGIN;\n" + (MIG / "218_agent_engine_event_attempt_scope.sql").read_text()
                          + "\nCOMMIT;\n" + verification)
        self.assertEqual([line.split("|")[-1] for line in result.splitlines()], ["0", "0"])
        self.assertEqual(self.sql("SELECT count(*) FROM public.agent_engine_events e JOIN "
                                  "public.agent_engine_attempts a ON e.attempt_id=a.id "
                                  "WHERE e.event_id='existing'"), "1")

    def test_ledger_api_grants(self):
        # A matching 178 ledger row does not establish effective revocation.
        for mutation in [
            "GRANT TRUNCATE ON public._schema_migrations TO service_role",
            "GRANT MAINTAIN ON public._schema_migrations TO anon",
            "GRANT UPDATE (filename) ON public._schema_migrations TO authenticated",
            "GRANT SELECT (content_sha) ON public._schema_migrations TO PUBLIC",
            "CREATE ROLE fixture_parent; GRANT fixture_parent TO anon; "
            "GRANT INSERT (applied_at) ON public._schema_migrations TO fixture_parent",
        ]:
            with self.subTest(mutation=mutation):
                self.refused(self.inspect.replace("BEGIN READ ONLY;", "BEGIN;\n" + mutation + ";"),
                             "ledger API grants refused")

    def test_bad_states(self):
        for mutation in [
            "ALTER TABLE public._schema_migrations DISABLE ROW LEVEL SECURITY",
            "CREATE POLICY expose ON public._schema_migrations USING (true)",
            "CREATE INDEX unexpected ON public._schema_migrations ((lower(filename)))",
            "CREATE INDEX unexpected ON public._schema_migrations (filename) WHERE content_sha IS NULL",
            "DROP INDEX public.agent_engine_runs_codex_rebind_idx; "
            "CREATE INDEX agent_engine_runs_codex_rebind_idx ON public.agent_engine_runs(workspace_id, auth_mode) "
            "WHERE engine_id='codex'",
            "DROP TRIGGER workspace_members_purge_codex_history_ack_on_update ON public.workspace_members; "
            "CREATE TRIGGER workspace_members_purge_codex_history_ack_on_update AFTER UPDATE OF user_id "
            "ON public.workspace_members FOR EACH ROW EXECUTE FUNCTION "
            "public.purge_codex_history_transfer_acknowledgments_on_member_change()",
            "DROP TRIGGER workspace_members_purge_codex_history_ack_on_delete ON public.workspace_members; "
            "CREATE TRIGGER workspace_members_purge_codex_history_ack_on_delete AFTER DELETE "
            "ON public.workspace_members FOR EACH ROW EXECUTE FUNCTION "
            "public.purge_stale_codex_history_transfer_acknowledgments()",
            "DELETE FROM public._schema_migrations WHERE filename LIKE '143_agent%'",
            "DELETE FROM public._schema_migrations WHERE filename LIKE '210_open%'",
            "DELETE FROM public._schema_migrations WHERE filename = '217_approval_request_merge.sql'",
            "UPDATE public._schema_migrations SET content_sha=NULL WHERE filename = '217_approval_request_merge.sql'",
            "UPDATE public._schema_migrations SET content_sha=NULL WHERE filename LIKE '145_codex%'",
            "UPDATE public._schema_migrations SET content_sha=repeat('a',40) WHERE filename LIKE '144_codex%'",
            "INSERT INTO public._schema_migrations(filename) VALUES ('219_agent_engine_attempts.sql')",
            "INSERT INTO public._schema_migrations(filename) VALUES ('167_codex_auth_mode_rebind.sql')",
            "INSERT INTO public._schema_migrations(filename) VALUES ('229_codex_history_notice_issuance.sql')",
            "DROP INDEX public.agent_engine_events_attempt_id_idx",
            "DROP INDEX public.agent_engine_events_attempt_id_idx; "
            "CREATE INDEX agent_engine_events_attempt_id_idx ON public.agent_engine_events(run_id)",
            "DROP INDEX public.agent_engine_events_projection_idempotency_uniq; "
            "CREATE INDEX agent_engine_events_projection_idempotency_uniq ON public.agent_engine_events(run_id)",
            "ALTER TABLE public._schema_migrations ALTER COLUMN applied_at TYPE timestamp",
            "DROP FUNCTION public.anonymise_agent_engine_data(uuid)",
            "ALTER TABLE public.agent_engine_attempts DISABLE ROW LEVEL SECURITY",
            "GRANT EXECUTE ON FUNCTION public.record_codex_history_transfer_acknowledgment(uuid,bigint) TO authenticated",
        ]:
            with self.subTest(mutation=mutation):
                self.refused(self.inspect.replace("BEGIN READ ONLY;", "BEGIN;\n" + mutation + ";"), "refused")

    def test_stale_evidence(self):
        for mutation in [
            "UPDATE public._schema_migrations SET applied_at=now() WHERE filename LIKE '051_%'",
            "GRANT SELECT (attempt_key) ON public.agent_engine_attempts TO authenticated",
            "GRANT authenticated TO anon",
            "ALTER ROLE anon CREATEROLE",
            "ALTER ROLE anon REPLICATION",
            "ALTER ROLE anon VALID UNTIL '2000-01-01 UTC'",
            "ALTER ROLE anon CONNECTION LIMIT 0",
            "ALTER ROLE anon CREATEDB",
            "REVOKE CONNECT ON DATABASE trial FROM PUBLIC",
            "ALTER FUNCTION public.anonymise_agent_engine_data(uuid) COST 17",
        ]:
            with self.subTest(mutation=mutation):
                # Even a missed refusal must roll back before the next case.
                self.refused(self.dry.replace("BEGIN;", "BEGIN;\n" + mutation + ";", 1), "receipt")

    def restart(self, slots):
        run(*self.cmd, "pg_ctl", "-D", "/tmp/ledger", "-m", "fast", "-w",
            "-l", "/tmp/server.log", "-o",
            f"-k /tmp -c listen_addresses= -c max_prepared_transactions={slots}", "restart")
        self.assertEqual(self.sql("SHOW max_prepared_transactions"), str(slots))

    def test_same_role_different_login(self):
        # Two independent connections assume the same effective role.
        self.sql("CREATE ROLE fixture_login LOGIN; GRANT postgres TO fixture_login")
        try:
            receipt = json.loads(self.sql(self.inspect))
            other = self.db + ["-U", "fixture_login"]
            prefix = "SET ROLE postgres;\n"
            self.assertEqual(run(*other, input=prefix + "SELECT session_user,current_user"),
                             "fixture_login|postgres")
            other_receipt = json.loads(run(*other, input=prefix + self.inspect))
            self.assertEqual(receipt["role"], other_receipt["role"])
            self.assertNotEqual(receipt["digest"], other_receipt["digest"])
            self.refused(ledger.render("rehearse", other_receipt["digest"]), "stale receipt")
        finally:
            self.sql("DROP ROLE fixture_login")

    def test_restart_invalidates_receipt(self):
        self.restart(0)
        self.refused(self.dry, "stale receipt")
        self.refused(self.apply, "stale receipt")
        fresh = json.loads(self.sql(self.inspect))
        self.assertNotEqual(fresh["digest"], self.receipt["digest"])
        self.sql(ledger.render("rehearse", fresh["digest"]))

    def test_prepared_writer(self):
        self.addCleanup(self.restart, 0)
        self.restart(1)
        # A detached writer can keep a lock outside the ledger's table list
        # after its client exits. A session census alone misses that writer.
        self.sql("CREATE TABLE public.writer_fixture (n int); "
                 "BEGIN; INSERT INTO public.writer_fixture VALUES (1); "
                 "PREPARE TRANSACTION 'fixture_writer';")
        try:
            self.assertEqual(self.sql(
                "SELECT count(*) FROM pg_locks WHERE relation='public.writer_fixture'::regclass "
                "AND pid IS NULL AND granted AND mode='RowExclusiveLock'"), "1")
            self.refused(self.inspect, "prepared transactions")
        finally:
            self.sql("ROLLBACK PREPARED 'fixture_writer'")
        # An empty snapshot still allows a new prepared transaction.
        for mode in ("inspect", "rehearse", "apply", "verify"):
            with self.subTest(mode=mode):
                digest = None if mode == "inspect" else self.receipt["digest"]
                self.refused(ledger.render(mode, digest), "prepared transactions")

    def test_login_revocation_is_not_a_stop(self):
        self.sql("CREATE ROLE fixture_writer LOGIN; "
                 "CREATE TABLE public.writer_fixture (n int); "
                 "GRANT INSERT ON public.writer_fixture TO fixture_writer")
        writer = self.db + ["-U", "fixture_writer"]
        with self.client("-U", "fixture_writer") as client:
            def send(commands):
                client.stdin.write(commands + "; SELECT pg_backend_pid();\n")
                client.stdin.flush()
                return int(client.stdout.readline())

            pid = send("BEGIN; INSERT INTO public.writer_fixture VALUES (1)")
            self.sql("ALTER ROLE fixture_writer NOLOGIN")
            denied = subprocess.run(writer, input="SELECT 1", text=True, capture_output=True, timeout=10)
            self.assertNotEqual(denied.returncode, 0)
            self.assertIn("is not permitted to log in", denied.stderr)
            self.assertEqual(send("COMMIT; BEGIN; INSERT INTO public.writer_fixture VALUES (2)"), pid)
            self.assertEqual(self.sql("TABLE public.writer_fixture"), "1")
            self.assertEqual(self.sql(
                f"SELECT count(*) FROM pg_locks WHERE pid={pid} AND granted "
                "AND relation='public.writer_fixture'::regclass AND mode='RowExclusiveLock'"), "1")
            client.communicate("ROLLBACK;\n", timeout=10)
            self.assertEqual(client.returncode, 0)
        self.assertEqual(self.sql(f"SELECT count(*) FROM pg_stat_activity WHERE pid={pid}"), "0")
        self.assertEqual(self.sql(f"SELECT count(*) FROM pg_locks WHERE pid={pid}"), "0")
        self.assertEqual(self.sql("TABLE public.writer_fixture"), "1")
        self.sql("DROP TABLE public.writer_fixture; DROP ROLE fixture_writer")

    def test_fault_after_update(self):
        self.refused(self.apply.replace("COMMIT;", "SELECT 1/0;\nCOMMIT;"), "division by zero")
        self.refused(self.apply.replace("GET DIAGNOSTICS changed = ROW_COUNT;",
                                        "GET DIAGNOSTICS changed = ROW_COUNT; "
                                        "UPDATE public._schema_migrations SET applied_at=now();"), "postcondition")

    def test_contention(self):
        locks = [
            ("PERFORM pg_advisory_xact_lock(hashtextextended('tenant_integration_dev_suite',0))", "mutex"),
            ("LOCK public._schema_migrations IN ROW EXCLUSIVE MODE", "could not obtain lock"),
        ]
        # FOR UPDATE takes RowShareLock even if the fixture table is empty.
        # A writer may lock its input before issuing its first UPDATE.
        for table in RECOVERY_TABLES:
            locks.append((f"PERFORM 1 FROM public.{table} LIMIT 1 FOR UPDATE", "could not obtain lock"))
        for lock, reason in locks:
            with self.subTest(lock=lock), self.client() as holder:
                try:
                    holder.stdin.write(f"BEGIN; DO $$ BEGIN {lock}; END $$; SELECT 'held';\n")
                    holder.stdin.flush()
                    self.assertEqual(holder.stdout.readline().strip(), "held")
                    self.refused(self.dry, reason)
                    self.refused(self.apply, reason)
                finally:
                    holder.communicate("ROLLBACK;\n", timeout=10)

    def test_writer_queued_across_commit(self):
        # Pause after the postcondition but before releasing transaction locks.
        body, commit = self.apply.rstrip().rsplit("\n", 1)
        self.assertEqual(commit, "COMMIT;")
        with self.client() as recovery, self.client() as writer:
            recovery.stdin.write(body + "\nSELECT pg_backend_pid();\n")
            recovery.stdin.flush()
            self.assertEqual(json.loads(recovery.stdout.readline()), self.receipt)
            blocker = int(recovery.stdout.readline())
            writer.stdin.write("SELECT pg_backend_pid();\n"
                               "UPDATE public._schema_migrations SET applied_at=now() "
                               "WHERE filename='051_action_class_widening_and_action_sends.down.sql' "
                               "RETURNING 'changed';\n")
            writer.stdin.flush()
            waiting = int(writer.stdout.readline())
            # A third connection must still get the lock used by plain SELECT
            # on every table while the writer queues behind recovery.
            tables = ", ".join(f"public.{table}" for table in RECOVERY_TABLES)
            self.sql(f"""
                BEGIN READ ONLY;
                DO $$ BEGIN
                  FOR i IN 1..200 LOOP
                    IF {blocker} = ANY(pg_blocking_pids({waiting})) THEN RETURN; END IF;
                    PERFORM pg_sleep(0.01);
                  END LOOP;
                  RAISE EXCEPTION 'writer did not queue behind recovery';
                END $$;
                LOCK TABLE {tables} IN ACCESS SHARE MODE NOWAIT;
                ROLLBACK;
            """)
            recovery.communicate(commit + "\n", timeout=10)
            self.assertEqual(recovery.returncode, 0)
            self.assertEqual(writer.communicate(timeout=10)[0].strip(), "changed")
            self.assertEqual(writer.returncode, 0)
        self.refused(ledger.render("verify", self.receipt["digest"]), "stale receipt")


if __name__ == "__main__":
    unittest.main(verbosity=2)
