"""Unit tests for importer.py. Run with tests/run-unit.sh (in a container)."""
import os
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

import importer

FUTURE = 10_000  # seconds: a "now" this far ahead makes every file old enough


def touch(path: Path, data: bytes = b"x") -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return path


class Base(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        self.inbox = self.root / "inbox_music"
        self.inbox.mkdir()
        # No real beet command in unit tests.
        patcher = mock.patch.object(importer.subprocess, "run",
                                    return_value=subprocess.CompletedProcess([], 0))
        patcher.start()
        self.addCleanup(patcher.stop)

    def tearDown(self):
        self._tmp.cleanup()


class ParseDuration(unittest.TestCase):
    def test_parse_duration(self):
        self.assertEqual(importer.parse_duration("90"), 90)
        self.assertEqual(importer.parse_duration("30s"), 30)
        self.assertEqual(importer.parse_duration("2m"), 120)
        self.assertEqual(importer.parse_duration("1h"), 3600)
        for bad in ("2x", "", "m", "-5s"):
            with self.assertRaises(ValueError, msg=bad):
                importer.parse_duration(bad)


class Ready(Base):
    def test_old_file_ready(self):
        f = touch(self.inbox / "song.mp3")
        ready = importer.ready_entries(self.inbox, time.time() + FUTURE, 120)
        self.assertEqual(ready, [f])

    def test_new_file_not_ready(self):
        touch(self.inbox / "song.mp3")
        self.assertEqual(importer.ready_entries(self.inbox, time.time(), 120), [])

    def test_old_mtime_new_ctime_not_ready(self):
        # A copy tool that sets the source's old date: mtime is old, ctime is now.
        f = touch(self.inbox / "song.mp3")
        old = time.time() - 10 * 365 * 86400
        os.utime(f, (old, old))
        self.assertLess(f.stat().st_mtime, time.time() - 1000)
        self.assertEqual(importer.ready_entries(self.inbox, time.time(), 120), [])

    def test_folder_waits_for_newest_file(self):
        album = self.inbox / "Album"
        touch(album / "01.mp3")
        touch(album / "CD2" / "deep" / "02.mp3")
        now = time.time()
        # Pretend the first file is old: the nested one is still fresh.
        self.assertEqual(importer.ready_entries(self.inbox, now, 120), [])
        self.assertEqual(importer.ready_entries(self.inbox, now + FUTURE, 120), [album])

    def test_last_change_is_newest_inside_folder(self):
        album = self.inbox / "Album"
        f = touch(album / "sub" / "01.mp3")
        self.assertGreaterEqual(importer.last_change(album), f.stat().st_ctime)

    def test_skips_hidden_tagging_not_imported_and_empty_dirs(self):
        touch(self.inbox / ".hidden.mp3")
        touch(self.inbox / "tagging" / "b" / "x.mp3")
        touch(self.inbox / "not_imported" / "b" / "y.flac")
        (self.inbox / "empty" / "sub").mkdir(parents=True)
        keep = touch(self.inbox / "ok.mp3")
        ready = importer.ready_entries(self.inbox, time.time() + FUTURE, 120)
        self.assertEqual(ready, [keep])

    def test_sorted_by_name(self):
        b = touch(self.inbox / "b.mp3")
        a = touch(self.inbox / "a" / "1.mp3").parent
        ready = importer.ready_entries(self.inbox, time.time() + FUTURE, 120)
        self.assertEqual(ready, [a, b])


class Batch(Base):
    def test_make_batch_splits_singles_and_albums(self):
        song = touch(self.inbox / "song.mp3")
        album = self.inbox / "Album"
        touch(album / "01.mp3")
        now = time.mktime((2026, 12, 25, 10, 30, 5, 0, 0, -1))
        batch = importer.make_batch(self.inbox, [song, album], now)
        self.assertEqual(batch, self.inbox / "tagging" / "20261225-103005")
        self.assertTrue((batch / "singles" / "song.mp3").is_file())
        self.assertTrue((batch / "albums" / "Album" / "01.mp3").is_file())
        self.assertFalse(song.exists())
        self.assertFalse(album.exists())

    def test_make_batch_name_collision(self):
        now = time.time()
        first = importer.make_batch(self.inbox, [touch(self.inbox / "a.mp3")], now)
        second = importer.make_batch(self.inbox, [touch(self.inbox / "b.mp3")], now)
        self.assertNotEqual(first, second)
        self.assertEqual(second.name, first.name + "-2")
        self.assertEqual(sorted(p.name for p in (first / "singles").iterdir()), ["a.mp3"])
        self.assertEqual(sorted(p.name for p in (second / "singles").iterdir()), ["b.mp3"])


    def test_make_batch_continues_after_failed_move(self):
        # One entry that can't be moved must not block the ones after it.
        bad = touch(self.inbox / "a_bad" / "1.mp3").parent
        good = touch(self.inbox / "b_good.mp3")
        real_rename = os.rename

        def rename(src, dst):
            if Path(src) == bad:
                raise PermissionError(13, "Permission denied", str(src))
            real_rename(src, dst)

        with mock.patch.object(importer.os, "rename", side_effect=rename):
            batch = importer.make_batch(self.inbox, [bad, good], time.time())
        self.assertTrue((batch / "singles" / "b_good.mp3").is_file())
        self.assertTrue(bad.is_dir(), "the bad entry stays in the inbox")


class Sweep(Base):
    def setUp(self):
        super().setUp()
        self.batch = self.inbox / "tagging" / "b1"
        self.dest = self.inbox / "not_imported" / "b1"

    def test_is_mp3_and_is_junk(self):
        self.assertTrue(importer.is_mp3("a.MP3"))
        self.assertFalse(importer.is_mp3("a.flac"))
        for junk in ("cover.JPG", "x.nfo", "l.m3u8", "c.cue", "rip.log", "s.sfv",
                     ".DS_Store", "Thumbs.db", "desktop.ini", "._song.mp3", "a.webp"):
            self.assertTrue(importer.is_junk(junk), junk)
        for keep in ("song.mp3", "booklet.pdf", "a.flac", "music.zip"):
            self.assertFalse(importer.is_junk(keep), keep)

    def test_sweep_keep_mp3_moves_other_audio(self):
        touch(self.batch / "albums" / "A" / "a.mp3")
        touch(self.batch / "albums" / "A" / "b.flac")
        touch(self.batch / "albums" / "A" / "cover.jpg")
        importer.sweep(self.batch, self.dest, keep_mp3=True)
        self.assertTrue((self.batch / "albums" / "A" / "a.mp3").is_file())
        self.assertTrue((self.batch / "albums" / "A" / "cover.jpg").is_file())
        self.assertFalse((self.batch / "albums" / "A" / "b.flac").exists())
        self.assertTrue((self.dest / "albums" / "A" / "b.flac").is_file())

    def test_sweep_keep_mp3_creates_no_dest_when_nothing_moved(self):
        touch(self.batch / "singles" / "a.mp3")
        importer.sweep(self.batch, self.dest, keep_mp3=True)
        self.assertFalse(self.dest.exists())

    def test_sweep_final_deletes_junk_moves_rest(self):
        touch(self.batch / "albums" / "A" / "x.mp3")
        touch(self.batch / "albums" / "A" / "cover.jpg")
        touch(self.batch / "albums" / "A" / "notes.nfo")
        touch(self.batch / "albums" / "A" / "._x.mp3")
        touch(self.batch / "albums" / "A" / "booklet.pdf")
        (self.batch / "albums" / "A" / "sub" / "empty").mkdir(parents=True)
        importer.sweep(self.batch, self.dest, keep_mp3=False)
        self.assertTrue((self.dest / "albums" / "A" / "x.mp3").is_file())
        self.assertTrue((self.dest / "albums" / "A" / "booklet.pdf").is_file())
        self.assertFalse((self.dest / "albums" / "A" / "cover.jpg").exists())
        self.assertFalse((self.dest / "albums" / "A" / "notes.nfo").exists())
        left = [p for p in self.batch.rglob("*")]
        self.assertEqual(left, [], "batch should hold nothing")
        self.assertTrue(self.batch.is_dir(), "the batch folder itself is kept")

    def test_sweep_odd_names(self):
        touch(self.batch / "singles" / 'Señor "Ñu" 01.MP3')
        touch(self.batch / "singles" / "it's here.mp3")
        importer.sweep(self.batch, self.dest, keep_mp3=True)
        self.assertFalse(self.dest.exists())
        importer.sweep(self.batch, self.dest, keep_mp3=False)
        self.assertTrue((self.dest / "singles" / 'Señor "Ñu" 01.MP3').is_file())
        self.assertTrue((self.dest / "singles" / "it's here.mp3").is_file())


class Process(Base):
    def test_process_batch_calls_beets(self):
        batch = self.inbox / "tagging" / "b1"
        touch(batch / "singles" / "s.mp3")
        touch(batch / "albums" / "A" / "1.mp3")
        calls = []
        with mock.patch.object(importer, "forget"), \
                mock.patch.object(importer, "run_beets", side_effect=lambda a: calls.append(a) or 0):
            importer.process_batch(batch, self.inbox / "not_imported" / "b1")
        self.assertEqual(calls, [["-s", str(batch / "singles")], [str(batch / "albums")]])
        self.assertFalse(batch.exists())

    def test_process_batch_forgets_batch_before_import(self):
        # Entries a killed import left in the library would make beets skip
        # the batch as a duplicate: they are removed (not the files) first.
        batch = self.inbox / "tagging" / "b1"
        touch(batch / "albums" / "A" / "1.mp3")
        order = []
        with mock.patch.object(importer, "forget", side_effect=lambda b: order.append(("forget", b))), \
                mock.patch.object(importer, "run_beets", side_effect=lambda a: order.append(("import", a)) or 0):
            importer.process_batch(batch, self.inbox / "not_imported" / "b1")
        self.assertEqual(order[0], ("forget", batch))
        self.assertEqual(order[1][0], "import")

    def test_forget_removes_albums_and_items_under_batch(self):
        batch = self.inbox / "tagging" / "b 1"
        with mock.patch.object(importer.subprocess, "run") as run:
            importer.forget(batch)
        cmds = [c.args[0] for c in run.call_args_list]
        self.assertEqual(cmds, [["beet", "remove", "-f", "-a", f"path:{batch}"],
                                ["beet", "remove", "-f", f"path:{batch}"]])

    def test_process_batch_skips_empty_side(self):
        batch = self.inbox / "tagging" / "b1"
        touch(batch / "albums" / "A" / "1.mp3")
        touch(batch / "singles" / "x.flac")  # moved out before import: no singles left
        calls = []
        with mock.patch.object(importer, "forget"), \
                mock.patch.object(importer, "run_beets", side_effect=lambda a: calls.append(a) or 0):
            importer.process_batch(batch, self.inbox / "not_imported" / "b1")
        self.assertEqual(calls, [[str(batch / "albums")]])
        self.assertTrue((self.inbox / "not_imported" / "b1" / "singles" / "x.flac").is_file())


    def test_process_batch_makes_files_664_before_import(self):
        # A file copied with mode 600 must end up readable by Navidrome.
        batch = self.inbox / "tagging" / "b1"
        f = touch(batch / "singles" / "s.mp3")
        f.chmod(0o600)
        modes = []
        with mock.patch.object(importer, "run_beets",
                               side_effect=lambda a: modes.append(f.stat().st_mode & 0o7777) or 0):
            importer.process_batch(batch, self.inbox / "not_imported" / "b1")
        self.assertEqual(modes, [0o664])


class CheckOnce(Base):
    def test_check_once_offline_takes_nothing(self):
        touch(self.inbox / "a.mp3")
        with mock.patch.object(importer, "run_beets") as rb:
            importer.check_once(self.inbox, 120, now=time.time() + FUTURE,
                                online_fn=lambda urls: False)
        rb.assert_not_called()
        self.assertTrue((self.inbox / "a.mp3").is_file())
        self.assertFalse((self.inbox / "tagging").exists())

    def test_check_once_recovers_before_new(self):
        touch(self.inbox / "tagging" / "20200101-000000" / "albums" / "Old" / "1.mp3")
        touch(self.inbox / "new.mp3")
        calls = []
        with mock.patch.object(importer, "run_beets", side_effect=lambda a: calls.append(a) or 0):
            importer.check_once(self.inbox, 120, now=time.time() + FUTURE,
                                online_fn=lambda urls: True)
        self.assertEqual(len(calls), 2)
        self.assertIn("20200101-000000", calls[0][0])
        self.assertEqual(calls[1][0], "-s")
        self.assertEqual(list((self.inbox / "tagging").iterdir()), [])

    def test_check_once_failed_batch_does_not_block_new(self):
        # An unfinished batch that keeps failing must not stop new imports.
        old = touch(self.inbox / "tagging" / "20200101-000000" / "albums" / "Old" / "1.mp3").parent
        touch(self.inbox / "new.mp3")
        real = importer.process_batch
        calls = []

        def flaky(batch, not_imported):
            calls.append(batch.name)
            if batch.name == "20200101-000000":
                raise PermissionError(13, "Permission denied", str(old))
            real(batch, not_imported)

        with mock.patch.object(importer, "process_batch", side_effect=flaky), \
                mock.patch.object(importer, "run_beets", return_value=0):
            importer.check_once(self.inbox, 120, now=time.time() + FUTURE,
                                online_fn=lambda urls: True)
        self.assertEqual(len(calls), 2)
        self.assertFalse((self.inbox / "new.mp3").exists())

    def test_check_once_missing_inbox(self):
        with mock.patch.object(importer, "run_beets") as rb:
            importer.check_once(self.root / "nope", 120, online_fn=lambda urls: True)
        rb.assert_not_called()


class Stop(Base):
    def test_sigterm_while_waiting_exits_quickly(self):
        # docker stop sends SIGTERM to PID 1: between checks, exit at once.
        env = dict(os.environ, INBOX_DIR=str(self.inbox), CHECK_INTERVAL="1h",
                   LOCK_FILE=str(self.root / "lock"))
        proc = subprocess.Popen([sys.executable, importer.__file__], env=env,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        deadline = time.time() + 30
        out = ""
        while "offline" not in out and time.time() < deadline:  # tests run without network
            out += proc.stdout.readline()
        start = time.time()
        proc.send_signal(signal.SIGTERM)
        rc = proc.wait(timeout=10)
        self.assertLess(time.time() - start, 3)
        self.assertEqual(rc, 0)


if __name__ == "__main__":
    unittest.main()
