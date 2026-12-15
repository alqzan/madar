import fcntl
import importlib.util
import json
import os
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch


SCRIPT = Path(__file__).resolve().parents[1] / "session-cleanup.py"
SPEC = importlib.util.spec_from_file_location("session_cleanup", SCRIPT)
cleanup = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(cleanup)


class SessionCleanupTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.store = cleanup.SessionStore(self.root)
        self.session = self.store.start("session-one")
        self.data = self.session / "data"
        self.data.mkdir()

    def close_and_clean(self):
        (self.session / "closed").touch()
        result = SimpleNamespace(returncode=0, stdout="")
        with patch.object(cleanup.subprocess, "run", return_value=result):
            self.store.clean("session-one")

    def test_removes_only_owned_output_and_preserves_evidence(self):
        derived = self.data / "DerivedData"
        (derived / "Build").mkdir(parents=True)
        (derived / "Build/object.o").write_bytes(b"generated")
        (derived / "Logs/Test/one.xcresult").mkdir(parents=True)
        (derived / "Logs/Test/one.xcresult/result").write_text("evidence")
        other = self.store.start("session-two") / "data/DerivedData"
        other.mkdir(parents=True)
        outside = self.root / "outside"
        outside.write_text("keep")
        (derived / "Build/link").symlink_to(outside)
        self.close_and_clean()

        evidence = self.store.evidence / "session-one/recovered"
        self.assertFalse(derived.exists())
        self.assertTrue((evidence / "data/DerivedData/Logs/Test/one.xcresult/result").is_file())
        self.assertTrue(other.is_dir())
        self.assertEqual(outside.read_text(), "keep")
        self.assertTrue((self.session / "cleaned").exists())

    def test_failed_build_is_preserved(self):
        (self.data / "swift").mkdir()
        (self.data / "swift/diagnostic").write_text("failure")
        (self.session / "failed").touch()
        self.close_and_clean()
        self.assertEqual((self.data / "swift/diagnostic").read_text(), "failure")
        self.assertFalse((self.session / "cleaned").exists())

    def test_unknown_output_and_evidence_in_noindex_are_kept(self):
        (self.data / "unknown.txt").write_text("keep")
        (self.data / "DerivedData/Intermediates.noindex/archive.dSYM").mkdir(parents=True)
        (self.data / "DerivedData/Intermediates.noindex/archive.dSYM/symbol").write_text("keep")
        self.close_and_clean()
        saved = self.store.evidence / "session-one/recovered/data/DerivedData/Intermediates.noindex/archive.dSYM/symbol"
        self.assertEqual(saved.read_text(), "keep")
        self.assertEqual((self.data / "unknown.txt").read_text(), "keep")
        self.assertFalse((self.session / "cleaned").exists())

    def test_running_command_blocks_cleanup(self):
        (self.data / "DerivedData").mkdir()
        with cleanup.locked(self.session / "session.lock", fcntl.LOCK_SH):
            self.close_and_clean()
        self.assertTrue((self.data / "DerivedData").is_dir())
        self.assertFalse((self.session / "cleaned").exists())

    def test_open_files_and_unsafe_directories_are_skipped(self):
        derived = self.data / "DerivedData"
        derived.mkdir()
        (self.session / "closed").touch()
        result = SimpleNamespace(returncode=0, stdout="n" + str(derived / "file") + "\n")
        with patch.object(cleanup.subprocess, "run", return_value=result):
            self.store.clean("session-one")
        self.assertTrue(derived.is_dir())
        self.assertFalse((self.session / "cleaned").exists())
        with self.assertRaises(ValueError):
            self.store.start("../escape")

    def test_modified_dependency_is_preserved(self):
        checkout = self.data / "DerivedData/SourcePackages/checkouts/package"
        checkout.mkdir(parents=True)
        (checkout / ".git").mkdir()
        result = SimpleNamespace(returncode=0, stdout=" M source.swift\n")
        with patch.object(cleanup.subprocess, "run", return_value=result):
            self.assertFalse(self.store.checkouts_are_clean(self.data / "DerivedData"))

    def test_alternates_must_stay_inside_the_same_scratch(self):
        target = self.data / "swift"
        checkout = target / "package/checkouts/example"
        alternates = checkout / ".git/objects/info/alternates"
        alternates.parent.mkdir(parents=True)
        objects = target / "package/repositories/example/objects"
        objects.mkdir(parents=True)
        alternates.write_text(str(objects) + "\n")

        def git_result(command, **_kwargs):
            args = command[3:]
            output = "refs/remotes/origin/main\n" if args[0] == "for-each-ref" and "--contains=HEAD" in args else ""
            return SimpleNamespace(returncode=0, stdout=output)

        with patch.object(cleanup.subprocess, "run", side_effect=git_result):
            self.assertTrue(self.store.checkouts_are_clean(target))
            alternates.write_text(str(self.root) + "\n")
            self.assertFalse(self.store.checkouts_are_clean(target))

    def test_wrapper_routes_builds_and_retains_test_results(self):
        with patch.object(cleanup, "run_process", return_value=0) as run:
            self.assertEqual(self.store.run("session-one", ["xcodebuild", "test"]), 0)
            args = run.call_args.args[0]
            self.assertIn(str(self.data / "DerivedData"), args)
            self.assertIn(str(self.store.dependencies / "SourcePackages"), args)
            self.assertIn("-resultBundlePath", args)
            self.assertTrue(args[args.index("-resultBundlePath") + 1].startswith(str(self.store.evidence)))
            self.assertEqual(self.store.run("session-one", ["swift", "test"]), 0)
            self.assertIn("--scratch-path", run.call_args.args[0])
            with self.assertRaises(ValueError):
                self.store.run("session-one", ["xcodebuild", "archive"])
            with self.assertRaises(ValueError):
                self.store.run("session-one", ["swift", "test", "--scratch-path", "/tmp/other"])

    def test_resume_reopens_and_closed_session_cannot_run(self):
        (self.session / "closed").touch()
        (self.session / "cleaned").touch()
        (self.session / "failed").touch()
        with patch.object(self.store, "spawn_cleanup") as spawn:
            with self.assertRaises(ValueError):
                self.store.run("session-one", ["swift", "test"])
            spawn.assert_called_once_with("session-one")
        self.store.start("session-one")
        self.assertFalse((self.session / "closed").exists())
        self.assertFalse((self.session / "cleaned").exists())
        self.assertFalse((self.session / "failed").exists())

    def test_resume_keeps_failure_when_cleanup_was_skipped(self):
        (self.session / "closed").touch()
        (self.session / "failed").touch()
        self.store.start("session-one")
        self.assertTrue((self.session / "failed").exists())

    def test_marker_and_symlink_are_not_trusted(self):
        marker = self.session / "owner.json"
        marker.write_text(json.dumps({"version": 1, "session": "other", "root": str(self.root)}))
        with self.assertRaises(ValueError):
            self.store.directory("session-one")
        marker.unlink()
        marker.symlink_to(self.root / "elsewhere")
        with self.assertRaises(ValueError):
            self.store.directory("session-one")


if __name__ == "__main__":
    unittest.main()
