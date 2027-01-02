"""Run with python3 -B apps/web-platform/scripts/spike/test_dsar_attempt_store.py."""

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import os
import select
import shutil
import signal
import sqlite3
import tempfile
import time
import unittest

from dsar_attempt_store import AttemptStore, CHUNK_BYTES, MAX_BYTES, Refused


class AttemptStoreTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="dsar-attempt-store-")
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.volume = self.root / "archive"
        self.volume.mkdir(mode=0o700)
        self.ledger = self.root / "authority.sqlite"
        self.store = AttemptStore(self.ledger, self.volume, initialize=True)
        self.store.admit("job", "subject", "session", lifetime=30)

    def start_writer(self, attempt):
        writer = self.store.start_writer(attempt)
        self.addCleanup(self.stop_writer, writer)
        return writer

    @staticmethod
    def stop_writer(writer):
        if writer.stdin and not writer.stdin.closed:
            writer.stdin.close()
        try:
            writer.wait(timeout=5)
        finally:
            if writer.poll() is None:
                writer.kill()
                writer.wait(timeout=5)
            writer.stdout.close()

    def append(self, writer, content):
        writer.stdin.write(content)
        writer.stdin.flush()
        self.assertTrue(select.select([writer.stdout], [], [], 3)[0], "write acknowledgement")
        pid, count = writer.stdout.readline().split()
        self.assertEqual(int(count), len(content))
        return int(pid)

    def seal(self, attempt, content):
        writer = self.start_writer(attempt)
        self.append(writer, content)
        writer.stdin.close()
        self.assertEqual(writer.wait(timeout=5), 0)
        self.assertEqual(self.store.state(attempt), "sealed")

    def assert_absent(self, attempt):
        self.assertEqual(self.store.state(attempt), "cleaned")
        with self.assertRaises(FileNotFoundError):
            (self.volume / attempt).lstat()

    def test_watchdog_stops_an_accepted_stalled_write(self):
        attempt = self.store.reserve("job", lease=2)
        writer = self.start_writer(attempt)
        child_pid = self.append(writer, b"first")
        self.assertEqual((self.volume / attempt).read_bytes(), b"first")
        os.kill(child_pid, signal.SIGSTOP)
        started = time.monotonic()
        self.assertNotEqual(writer.wait(timeout=3), 0)
        self.assertLess(time.monotonic() - started, 3)
        with self.assertRaises(ProcessLookupError):
            os.kill(child_pid, 0)
        self.assertEqual(self.store.state(attempt), "writing")
        with self.assertRaises(Refused):
            self.store.publish("job", attempt)
        with self.assertRaises(Refused):
            self.store.start_writer(attempt)
        self.store.expire()
        self.assert_absent(attempt)

    def test_death_before_seal_and_uncertain_unlink_remain_recoverable(self):
        attempt = self.store.reserve("job", lease=6)
        writer = self.start_writer(attempt)
        child_pid = self.append(writer, b"orphan")
        os.kill(child_pid, signal.SIGKILL)
        self.assertNotEqual(writer.wait(timeout=5), 0)
        reopened = AttemptStore(self.ledger, self.volume)
        self.assertEqual(reopened.state(attempt), "writing")
        self.assertEqual((self.volume / attempt).read_bytes(), b"orphan")
        reopened.revoke(attempt)
        self.assertEqual(reopened.state(attempt), "retired")
        # ENOTEMPTY/EISDIR must not be mistaken for ENOENT.
        orphan = self.volume / attempt
        saved = self.root / "saved"
        orphan.rename(saved)
        orphan.mkdir()
        with self.assertRaises(IsADirectoryError):
            reopened.cleanup(attempt)
        self.assertEqual(reopened.state(attempt), "retired")
        orphan.rmdir()
        saved.rename(orphan)
        reopened.cleanup(attempt)
        self.assert_absent(attempt)
        reopened.cleanup(attempt)
        self.assert_absent(attempt)

    def test_cleanup_cannot_confirm_absence_while_the_write_lock_is_held(self):
        attempt = self.store.reserve("job", lease=6)
        writer = self.start_writer(attempt)
        self.append(writer, b"prefix")
        self.store.revoke(attempt)
        with self.store.transaction():
            with self.assertRaisesRegex(sqlite3.OperationalError, "locked"):
                self.store.cleanup(attempt)
            self.assertEqual((self.volume / attempt).read_bytes(), b"prefix")
        self.assertEqual(self.store.state(attempt), "retired")
        self.store.cleanup(attempt)
        self.assert_absent(attempt)

    def test_writer_applies_the_byte_limit_before_touching_the_file(self):
        attempt = self.store.reserve("job", lease=8)
        writer = self.start_writer(attempt)
        frame = b"x" * CHUNK_BYTES
        for _ in range(MAX_BYTES // CHUNK_BYTES):
            self.append(writer, frame)
        writer.stdin.write(b"X")
        writer.stdin.flush()
        writer.stdin.close()
        self.assertNotEqual(writer.wait(timeout=5), 0)
        self.assertEqual((self.volume / attempt).read_bytes(), frame * (MAX_BYTES // CHUNK_BYTES))
        with self.assertRaises(Refused):
            self.store.publish("job", attempt)
        self.store.revoke(attempt)
        self.store.cleanup(attempt)
        self.assert_absent(attempt)

    def test_revocation_stops_remaining_chunks_on_open_stream(self):
        attempt = self.store.reserve("job", lease=6)
        writer = self.start_writer(attempt)
        self.append(writer, b"before")
        self.store.revoke(attempt)
        writer.stdin.write(b"after")
        writer.stdin.flush()
        writer.stdin.close()
        self.assertNotEqual(writer.wait(timeout=5), 0)
        self.assertEqual((self.volume / attempt).read_bytes(), b"before")
        self.store.cleanup(attempt)
        self.assert_absent(attempt)

    def test_erasure_closes_an_open_writer_without_touching_another_subject(self):
        self.store.admit("other", "other", "session", lifetime=30)
        other = self.store.reserve("other", lease=6)
        self.seal(other, b"other")
        self.store.publish("other", other)
        attempt = self.store.reserve("job", lease=6)
        writer = self.start_writer(attempt)
        self.append(writer, b"partial")
        self.store.erase("subject")
        self.assert_absent(attempt)
        writer.stdin.write(b"late")
        writer.stdin.flush()
        writer.stdin.close()
        self.assertNotEqual(writer.wait(timeout=5), 0)
        self.assert_absent(attempt)
        self.assertEqual(self.store.download("other", "other", "session"), b"other")

    def test_lost_responses_and_single_use_winning_download(self):
        stale = self.store.reserve("job", lease=6)
        self.seal(stale, b"stale")
        self.store.revoke(stale)
        winner = self.store.reserve("job", lease=6)
        self.seal(winner, b"winner")
        with self.assertRaises(Refused):
            self.store.start_writer(winner)
        with self.assertRaises(Refused):
            self.store.publish("job", stale)
        self.assertEqual(self.store.publish("job", winner), winner)
        reopened = AttemptStore(self.ledger, self.volume)
        self.assertEqual(reopened.publish("job", winner), winner)
        for subject, session in [("other", "session"), ("subject", "other")]:
            with self.assertRaises(Refused):
                reopened.download("job", subject, session)

        def download():
            try:
                return reopened.download("job", "subject", "session")
            except Refused:
                return None

        with ThreadPoolExecutor(2) as readers:
            self.assertCountEqual(readers.map(lambda _: download(), range(2)), [b"winner", None])
        self.assertEqual(reopened.state(winner), "retired")
        reopened.cleanup(winner)
        reopened.cleanup(stale)
        self.assert_absent(winner)
        self.assert_absent(stale)

    def test_expiry_and_restore_use_authority_outside_byte_snapshot(self):
        self.store.admit("short", "subject", "session", lifetime=1.5)
        expired = self.store.reserve("short", lease=1.5)
        self.seal(expired, b"expired")
        self.store.publish("short", expired)
        with self.assertRaises(Refused):
            self.store.reissue("short", "other", "new-session")
        self.store.reissue("short", "subject", "new-session")
        active = self.store.reserve("job", lease=6)
        self.seal(active, b"active")
        self.store.publish("job", active)
        backup = self.root / "old-bytes"
        shutil.copytree(self.volume, backup)
        time.sleep(1.5)
        with self.assertRaises(Refused):
            self.store.download("short", "subject", "new-session")
        with self.assertRaises(Refused):
            self.store.reissue("short", "subject", "late-session")
        self.store.expire()
        self.assert_absent(expired)
        self.store.erase("subject")
        self.assert_absent(active)
        shutil.copytree(backup, self.volume, dirs_exist_ok=True)
        self.assertEqual((self.volume / active).read_bytes(), b"active")
        with self.assertRaises(Refused):
            AttemptStore(self.root / "missing-ledger.sqlite", self.volume)
        restored = AttemptStore(self.ledger, self.volume)
        with self.assertRaises(Refused):
            restored.download("job", "subject", "session")
        with self.assertRaises(Refused):
            restored.admit("new", "subject", "session", lifetime=30)
        restored.reconcile()
        self.assert_absent(expired)
        self.assert_absent(active)
        self.assertEqual(list(self.volume.iterdir()), [])

    def test_restore_with_untracked_bytes_is_unresolved(self):
        extra = self.volume / "untracked"
        extra.write_bytes(b"synthetic unknown archive")
        with self.assertRaises(Refused):
            self.store.reconcile()
        self.assertEqual(extra.read_bytes(), b"synthetic unknown archive")

    def test_reissue_changes_only_the_download_binding(self):
        attempt = self.store.reserve("job", lease=6)
        self.seal(attempt, b"winner")
        self.store.publish("job", attempt)
        self.store.reissue("job", "subject", "replacement")
        with self.assertRaises(Refused):
            self.store.download("job", "subject", "session")
        self.assertEqual(self.store.download("job", "subject", "replacement"), b"winner")
        with self.assertRaises(Refused):
            self.store.reissue("job", "subject", "another")


if __name__ == "__main__":
    unittest.main()
