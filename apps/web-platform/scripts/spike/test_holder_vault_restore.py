"""Disposable ciphertext restore and deletion tests for known POSIX copies."""

import multiprocessing
import os
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch

from holder_vault_restore import Refused, VaultRestoreFixture


def hold_reader(root, operation, ready, release):
    with VaultRestoreFixture(root, operation).open_copy("live") as copy:
        if copy.read(1):
            ready.set()
        if not release.wait(8):
            raise RuntimeError("reader release timed out")


def erase(root, operation):
    VaultRestoreFixture(root, operation).erase()
    os._exit(73)


class VaultRestoreTest(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory(prefix="holder-vault-restore-")))
        self.vault, self.custody = VaultRestoreFixture.initialize(self.root)
        self.snapshot = self.root / "quarantine" / "receipt"
        self.backup = self.root / "backup" / "receipt"
        self.live = self.root / "live" / "receipt"
        self.observer = VaultRestoreFixture(self.root, self.vault.operation)

    def restore_bytes(self):
        shutil.copyfile(self.backup, self.snapshot)
        self.snapshot.chmod(0o600)

    def test_authorized_restore_and_retired_replay(self):
        self.restore_bytes()
        self.vault.register_restore()
        self.assertTrue(self.custody.verify_receipt(self.vault, "quarantine"))
        self.assertNotEqual(self.snapshot.read_bytes(), self.custody.fixture_payload)
        # Simulate reattaching a stale volume with previously verified bytes.
        restored = self.snapshot.read_bytes()
        self.vault.tombstone()
        self.vault.erase()
        self.assertTrue(self.observer.verify_registered_absence())
        self.snapshot.write_bytes(restored)
        self.snapshot.chmod(0o600)
        with self.assertRaisesRegex(Refused, "already retired"):
            self.custody.verify_receipt(self.vault, "quarantine")
        with self.assertRaises(Refused):
            self.observer.verify_registered_absence()
        self.vault.register_restore()
        self.vault.erase()
        self.assertTrue(self.observer.verify_registered_absence())

    def test_tombstone_persists_while_existing_process_holds_reader(self):
        ctx = multiprocessing.get_context("spawn")
        ready, release = ctx.Event(), ctx.Event()
        child = ctx.Process(target=hold_reader, args=(self.root, self.vault.operation, ready, release))
        child.start()
        try:
            self.assertTrue(ready.wait(5))
            self.vault.tombstone()
            with self.assertRaisesRegex(Refused, "already retired"):
                self.custody.verify_receipt(self.vault, "backup")
            with self.assertRaisesRegex(Refused, "reader or cleanup active"):
                self.vault.erase()
            with self.assertRaisesRegex(Refused, "reader or cleanup active"):
                self.observer.verify_registered_absence()
            self.assertTrue(self.live.exists())
        finally:
            release.set()
            child.join(5)
            if child.is_alive():
                child.kill()
                child.join(5)
        self.assertEqual(child.exitcode, 0)
        self.vault.erase()
        self.assertTrue(self.observer.verify_registered_absence())

    def test_lost_delete_response_is_recoverable_by_fresh_readback(self):
        self.vault.tombstone()
        ctx = multiprocessing.get_context("spawn")
        child = ctx.Process(target=erase, args=(self.root, self.vault.operation))
        child.start()
        child.join(5)
        if child.is_alive():
            child.kill()
            child.join(5)
            self.fail("fixture cleanup process timed out")
        self.assertEqual(child.exitcode, 73)
        self.assertTrue(self.observer.verify_registered_absence())

    def test_unavailable_authority_never_becomes_absence(self):
        self.vault.tombstone()
        self.vault.erase()
        ledger = self.root / "authority" / "journal.sqlite"
        ledger.rename(ledger.with_name("unavailable.sqlite"))
        with self.assertRaisesRegex(Refused, "authority unavailable"):
            self.observer.verify_registered_absence()

    def test_wrong_volume_or_unknown_copy_fails_before_deleting_any_other(self):
        self.vault.tombstone()
        self.snapshot.write_bytes(b"unrelated synthetic bytes")
        self.snapshot.chmod(0o600)
        with self.assertRaisesRegex(Refused, "ciphertext identity changed"):
            self.vault.register_restore()
        with self.assertRaisesRegex(Refused, "unregistered copy"):
            self.vault.erase()
        self.assertTrue(self.live.exists())
        self.snapshot.unlink()
        self.snapshot.parent.rename(self.root / "displaced-quarantine")
        self.snapshot.parent.mkdir(mode=0o700)
        with self.assertRaisesRegex(Refused, "volume identity changed"):
            self.vault.erase()
        self.assertTrue(self.backup.exists())

    def test_partial_unlink_is_incomplete_and_can_retry(self):
        self.vault.tombstone()
        real_unlink = os.unlink
        seen = 0

        def failing_unlink(name, *, dir_fd):
            nonlocal seen
            seen += 1
            if seen == 2:
                raise OSError("synthetic deletion failure")
            return real_unlink(name, dir_fd=dir_fd)

        with patch("holder_vault_restore.os.unlink", side_effect=failing_unlink):
            with self.assertRaisesRegex(Refused, "deletion unavailable"):
                self.vault.erase()
        self.assertEqual(seen, 2)
        self.assertFalse(self.observer.verify_registered_absence())
        self.vault.erase()
        self.assertTrue(self.observer.verify_registered_absence())

    def test_empty_directories_with_failed_sync_do_not_verify(self):
        self.vault.tombstone()
        self.vault.erase()
        with patch("holder_vault_restore.os.fsync", side_effect=OSError("synthetic sync failure")):
            with self.assertRaisesRegex(Refused, "verification unavailable"):
                self.observer.verify_registered_absence()
        self.assertTrue(self.observer.verify_registered_absence())

    def test_absent_names_do_not_describe_out_of_protocol_file_handles(self):
        # A raw open by the same OS user bypasses the cooperative reader lock.
        with self.live.open("rb") as uncontrolled:
            self.vault.tombstone()
            self.vault.erase()
            self.assertTrue(self.observer.verify_registered_absence())
            self.assertTrue(uncontrolled.read(1))

    def test_hardlinks_keep_retirement_unresolved(self):
        hardlink = self.root / "outside-copy"
        os.link(self.backup, hardlink)
        self.vault.tombstone()
        with self.assertRaisesRegex(Refused, "unsafe fixture file"):
            self.vault.erase()
        self.assertTrue(self.live.exists())
        hardlink.unlink()
        self.vault.erase()
        self.assertTrue(self.observer.verify_registered_absence())

    def test_erase_requires_durable_retirement(self):
        with self.assertRaisesRegex(Refused, "retirement required"):
            self.vault.erase()
        with self.assertRaisesRegex(Refused, "retirement required"):
            self.observer.verify_registered_absence()
        self.assertTrue(self.custody.verify_receipt(self.vault, "live"))

    def test_nonregular_copy_refuses_without_waiting_or_affecting_live_data(self):
        os.mkfifo(self.snapshot, 0o600)
        self.vault.tombstone()
        with self.assertRaisesRegex(Refused, "unsafe fixture file"):
            self.vault.erase()
        self.assertTrue(self.live.exists())


if __name__ == "__main__":
    unittest.main()
