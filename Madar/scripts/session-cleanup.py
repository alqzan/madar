#!/usr/bin/env python3
"""Keep build scratch private to a session and remove it after the session ends."""

import argparse
import contextlib
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import signal
import stat
import subprocess
import sys
import time
import uuid


ROOT = Path(__file__).resolve().parents[2]
ID_PATTERN = re.compile(r"[A-Za-z0-9_-]{1,128}\Z")
EVIDENCE_SUFFIXES = (".xcresult", ".xcarchive", ".dSYM", ".ipa")


def valid_id(value):
    return isinstance(value, str) and bool(ID_PATTERN.fullmatch(value))


def raise_walk_error(error):
    raise error


def run_process(argv, grace=5):
    """Keep the session lock until the command and its process group have stopped."""
    process = subprocess.Popen(argv, start_new_session=True)
    previous = {}
    completed = False

    def interrupted(signum, _frame):
        raise SystemExit(128 + signum)

    try:
        for signum in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            previous[signum] = signal.signal(signum, interrupted)
        result = process.wait()
        completed = result == 0
        return result
    finally:
        if not completed:
            try:
                os.killpg(process.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            deadline = time.monotonic() + grace
            while time.monotonic() < deadline:
                process.poll()
                try:
                    os.killpg(process.pid, 0)
                except ProcessLookupError:
                    break
                time.sleep(0.05)
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            process.wait()
        for signum, handler in previous.items():
            signal.signal(signum, handler)


def real_directory(path, parent):
    """Create directories below a known root without following symlinks."""
    relative = path.relative_to(parent)
    current = parent
    for part in relative.parts:
        current = current / part
        try:
            current.mkdir(mode=0o700)
        except FileExistsError:
            pass
        if current.is_symlink() or not current.is_dir() or current.resolve() != current:
            raise ValueError(f"Unsafe directory: {current}")
    return path


@contextlib.contextmanager
def locked(path, operation):
    fd = os.open(path, os.O_RDWR | os.O_CREAT | getattr(os, "O_NOFOLLOW", 0), 0o600)
    try:
        fcntl.flock(fd, operation)
        yield
    finally:
        os.close(fd)


class SessionStore:
    def __init__(self, root):
        self.root = root.resolve()
        self.base = self.root / "Madar/Artifacts/SessionScratch"
        self.evidence = self.root / "Madar/Artifacts/SessionEvidence"
        self.dependencies = self.root / "Madar/Artifacts/SessionDependencies"

    def directory(self, session, create=False):
        if not valid_id(session):
            raise ValueError("Invalid session ID")
        path = self.base / session
        if create:
            real_directory(self.base, self.root)
            try:
                path.mkdir(mode=0o700)
            except FileExistsError:
                pass
            else:
                marker = {"version": 1, "session": session, "root": str(self.root)}
                with (path / "owner.json").open("x") as output:
                    json.dump(marker, output)
        if not path.exists():
            return None
        if path.is_symlink() or path.resolve() != path or not path.is_dir():
            raise ValueError("Unsafe session directory")
        marker = path / "owner.json"
        info = marker.lstat()
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
            raise ValueError("Invalid session marker")
        if json.loads(marker.read_text()) != {"version": 1, "session": session, "root": str(self.root)}:
            raise ValueError("Session belongs to another workspace")
        return path

    def start(self, session):
        path = self.directory(session, create=True)
        if (path / "closed").exists():
            with locked(path / "session.lock", fcntl.LOCK_EX | fcntl.LOCK_NB):
                was_cleaned = (path / "cleaned").exists()
                (path / "closed").unlink(missing_ok=True)
                (path / "cleaned").unlink(missing_ok=True)
                (path / "blocked").unlink(missing_ok=True)
                if was_cleaned:
                    (path / "failed").unlink(missing_ok=True)
        return path

    def log(self, session, action, **details):
        folder = real_directory(self.evidence / session, self.root)
        entry = {"time": int(time.time()), "action": action, **details}
        with (folder / "cleanup.jsonl").open("a") as output:
            output.write(json.dumps(entry, ensure_ascii=False) + "\n")

    def spawn_cleanup(self, session):
        subprocess.Popen(
            [sys.executable, str(Path(__file__).resolve()), "worker", session],
            cwd=self.root, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True,
        )

    def end(self, session):
        path = self.directory(session)
        if path is None:
            return
        (path / "closed").touch(exist_ok=True)
        self.spawn_cleanup(session)

    def retry_closed(self):
        if not self.base.is_dir() or self.base.is_symlink():
            return
        for candidate in self.base.iterdir():
            if not valid_id(candidate.name) or candidate.is_symlink():
                continue
            try:
                path = self.directory(candidate.name)
                if path and (path / "closed").exists() and not any(
                    (path / name).exists() for name in ("cleaned", "blocked")
                ):
                    self.spawn_cleanup(candidate.name)
            except (OSError, ValueError, json.JSONDecodeError):
                continue

    @staticmethod
    def checkouts_are_clean(target):
        locations = []
        if (target / "SourcePackages/checkouts").is_dir():
            locations.append(target / "SourcePackages/checkouts")
        if target.name == "swift":
            locations.extend(target.glob("*/checkouts"))
        for location in locations:
            for checkout in location.iterdir():
                git_dir = checkout / ".git"
                if not git_dir.is_dir() or git_dir.is_symlink():
                    return False
                alternates = git_dir / "objects/info/alternates"
                if alternates.exists():
                    for line in alternates.read_text().splitlines():
                        if not line.strip():
                            continue
                        alternate = Path(line)
                        if not alternate.is_absolute():
                            alternate = git_dir / "objects" / alternate
                        if not alternate.exists() or not alternate.resolve().is_relative_to(target.resolve()):
                            return False
                for args in (
                    ["status", "--porcelain", "--untracked-files=all", "--ignored=matching"],
                    ["for-each-ref", "--contains=HEAD", "--format=%(refname)", "refs/remotes", "refs/tags"],
                ):
                    result = subprocess.run(
                        ["git", "-C", str(checkout), *args], capture_output=True,
                        text=True, timeout=20, check=False,
                    )
                    if result.returncode or (bool(result.stdout.strip()) != (args[0] == "for-each-ref")):
                        return False
                local = subprocess.run(
                    ["git", "-C", str(checkout), "for-each-ref", "--format=%(objectname)", "refs/heads", "refs/stash"],
                    capture_output=True, text=True, timeout=20, check=False,
                )
                if local.returncode:
                    return False
                for revision in local.stdout.splitlines():
                    remote = subprocess.run(
                        ["git", "-C", str(checkout), "for-each-ref", "--contains=" + revision,
                         "--format=%(refname)", "refs/remotes", "refs/tags"],
                        capture_output=True, text=True, timeout=20, check=False,
                    )
                    if remote.returncode or not remote.stdout.strip():
                        return False
        return True

    def preserve(self, session, source, relative, reason):
        destination = real_directory(self.evidence / session / "recovered" / relative.parent, self.root) / relative.name
        if os.path.lexists(destination):
            destination = destination.with_name(destination.name + "." + uuid.uuid4().hex)
        source.rename(destination)
        self.log(session, "preserved", path=str(destination.relative_to(self.root)), reason=reason)

    def clean(self, session):
        path = self.directory(session)
        if path is None:
            return
        try:
            with locked(path / "session.lock", fcntl.LOCK_EX | fcntl.LOCK_NB):
                if not (path / "closed").exists() or (path / "cleaned").exists():
                    return
                data = path / "data"
                if data.is_symlink() or (data.exists() and data.resolve() != data):
                    self.log(session, "skipped", reason="unsafe data directory")
                    return
                handles = subprocess.run(
                    ["lsof", "-nP", "-F", "n"], capture_output=True, text=True, timeout=15,
                )
                if handles.returncode != 0 or any(
                    line.startswith("n" + str(data) + "/") for line in handles.stdout.splitlines()
                ):
                    self.log(session, "skipped", reason="open files or lsof unavailable")
                    return
                if data.exists():
                    skipped = False
                    for target in list(data.iterdir()):
                        if target.is_symlink() or target.resolve() != target:
                            self.log(session, "skipped", reason="symlink", path=str(target))
                            return
                        if target.name not in ("DerivedData", "swift") or not target.is_dir():
                            self.log(session, "skipped", reason="unrecognized output", path=str(target))
                            skipped = True
                            continue
                        if (path / "failed").exists() or not self.checkouts_are_clean(target):
                            self.log(session, "skipped", reason="failed build or modified dependency", path=str(target))
                            skipped = True
                            continue
                        valuable = []
                        dependency_evidence = False
                        for current, dirs, files in os.walk(target, followlinks=False, onerror=raise_walk_error):
                            for name in dirs[:]:
                                item = Path(current) / name
                                if item.is_symlink():
                                    dirs.remove(name)
                                elif name.endswith(EVIDENCE_SUFFIXES):
                                    valuable.append(item)
                                    dirs.remove(name)
                                    if any(part in ("SourcePackages", "checkouts", "repositories") for part in item.relative_to(target).parts):
                                        dependency_evidence = True
                            dirs[:] = [name for name in dirs if name != ".git"]
                            valuable.extend(Path(current) / name for name in files if name.endswith(EVIDENCE_SUFFIXES))
                            if any(name.endswith(EVIDENCE_SUFFIXES) for name in files) and any(
                                part in ("SourcePackages", "checkouts", "repositories")
                                for part in Path(current).relative_to(target).parts
                            ):
                                dependency_evidence = True
                        if dependency_evidence:
                            self.log(session, "skipped", reason="evidence inside dependency checkout", path=str(target))
                            skipped = True
                            continue
                        for item in valuable:
                            self.preserve(session, item, item.relative_to(path), "test or release evidence")
                        shutil.rmtree(target)
                        self.log(session, "removed", path=str(target.relative_to(self.root)))
                    if skipped:
                        (path / "blocked").touch(exist_ok=True)
                        return
                (path / "blocked").unlink(missing_ok=True)
                (path / "cleaned").touch(exist_ok=True)
                self.log(session, "finished")
        except BlockingIOError:
            self.log(session, "skipped", reason="session command still running")

    def run(self, session, command):
        path = self.directory(session, create=True)
        try:
            return self.run_locked(session, command, path)
        finally:
            if (path / "closed").exists():
                self.spawn_cleanup(session)

    def run_locked(self, session, command, path):
        if not command:
            raise ValueError("Missing command")
        with locked(path / "session.lock", fcntl.LOCK_SH):
            with locked(path / "build.lock", fcntl.LOCK_EX):
                if (path / "closed").exists():
                    raise ValueError("Session has ended")
                data = real_directory(path / "data", self.root)
                argv = list(command)
                executable = Path(argv[0]).name
                shared_lock = contextlib.nullcontext()
                if executable == "xcodebuild":
                    forbidden = ("-derivedDataPath", "-clonedSourcePackagesDirPath", "-archivePath", "-exportPath", "-exportArchive")
                    if any(arg.split("=")[0] in forbidden or arg in ("archive", "exportArchive") for arg in argv[1:]):
                        raise ValueError("Use the normal release flow for archives and explicit build paths")
                    if not any(arg in ("build", "test", "build-for-testing", "test-without-building") for arg in argv[1:]):
                        raise ValueError("Expected an xcodebuild build or test action")
                    dependencies = real_directory(self.dependencies, self.root)
                    shared_lock = locked(dependencies / "xcodebuild.lock", fcntl.LOCK_EX)
                    argv[1:1] = ["-derivedDataPath", str(data / "DerivedData"),
                                 "-clonedSourcePackagesDirPath", str(dependencies / "SourcePackages")]
                    if any(arg in ("test", "test-without-building") for arg in argv) and not any(
                        arg.split("=")[0] == "-resultBundlePath" for arg in argv
                    ):
                        results = real_directory(self.evidence / session, self.root)
                        name = time.strftime("%Y%m%d-%H%M%S") + "-" + uuid.uuid4().hex[:8] + ".xcresult"
                        argv[1:1] = ["-resultBundlePath", str(results / name)]
                elif executable == "swift" and len(argv) > 1 and argv[1] in ("build", "test"):
                    if any(arg.split("=")[0] == "--scratch-path" for arg in argv):
                        raise ValueError("Omit --scratch-path when using the session wrapper")
                    package = Path.cwd()
                    for index, arg in enumerate(argv[2:], 2):
                        if arg == "--package-path" and index + 1 < len(argv):
                            package = Path(argv[index + 1]).resolve()
                        elif arg.startswith("--package-path="):
                            package = Path(arg.split("=", 1)[1]).resolve()
                    key = hashlib.sha256(os.fsencode(str(package))).hexdigest()[:16]
                    argv[2:2] = ["--scratch-path", str(data / "swift" / key)]
                else:
                    raise ValueError("Only xcodebuild and swift build/test are supported")
                try:
                    with shared_lock:
                        if (path / "closed").exists():
                            raise ValueError("Session has ended")
                        result = run_process(argv)
                except BaseException:
                    (path / "failed").touch(exist_ok=True)
                    raise
                if result:
                    (path / "failed").touch(exist_ok=True)
        return result

    def hold(self, session, command):
        if not command:
            raise ValueError("Missing command")
        path = self.directory(session, create=True)
        try:
            with locked(path / "session.lock", fcntl.LOCK_SH):
                if (path / "closed").exists():
                    raise ValueError("Session has ended")
                return run_process(command, grace=20)
        finally:
            if (path / "closed").exists():
                self.spawn_cleanup(session)


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="action", required=True)
    hook = sub.add_parser("hook")
    hook.add_argument("event", choices=("start", "end"))
    hook.add_argument("client", choices=("codex", "claude"))
    worker = sub.add_parser("worker")
    worker.add_argument("session")
    run = sub.add_parser("run")
    run.add_argument("--session", default=os.environ.get("MADAR_SESSION_ID")
                     or os.environ.get("CODEX_SESSION_ID") or os.environ.get("CODEX_THREAD_ID"))
    run.add_argument("command", nargs=argparse.REMAINDER)
    hold = sub.add_parser("hold")
    hold.add_argument("--session", required=True)
    hold.add_argument("command", nargs=argparse.REMAINDER)
    path_parser = sub.add_parser("xcode-path")
    path_parser.add_argument("--session", required=True)
    args = parser.parse_args()
    store = SessionStore(ROOT)
    if args.action == "hook":
        payload = json.load(sys.stdin)
        cwd = payload.get("cwd")
        session = payload.get("session_id")
        if not cwd or not valid_id(session) or not Path(cwd).resolve().is_relative_to(ROOT):
            return 0
        if args.event == "start":
            try:
                store.start(session)
            except BlockingIOError:
                return 0
            store.retry_closed()
            if args.client == "claude" and os.environ.get("CLAUDE_ENV_FILE"):
                with open(os.environ["CLAUDE_ENV_FILE"], "a") as output:
                    output.write("export MADAR_SESSION_ID=" + shlex.quote(session) + "\n")
            event = "SessionStart"
            context = (
                "Use the Madar session build wrapper for xcodebuild and swift build/test. "
                f"Run python3 {shlex.quote(str(Path(__file__).resolve()))} run --session {session} -- "
                "followed by the build command. Omit -derivedDataPath and --scratch-path. "
                "The session hook cleans successful generated builds and keeps test/release evidence."
            )
            print(json.dumps({"hookSpecificOutput": {"hookEventName": event, "additionalContext": context}}))
        else:
            store.end(session)
        return 0
    if args.action == "worker":
        try:
            store.clean(args.session)
        except Exception as exc:
            if valid_id(args.session):
                store.log(args.session, "error", reason=str(exc))
        return 0
    if args.action == "xcode-path":
        path = store.directory(args.session, create=True)
        if (path / "closed").exists():
            raise ValueError("Session has ended")
        print(real_directory(path / "data/DerivedData", ROOT))
        return 0
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if args.action == "hold":
        if not Path.cwd().resolve().is_relative_to(ROOT):
            raise ValueError("A workspace session is required")
        return store.hold(args.session, command)
    if not args.session or not Path.cwd().resolve().is_relative_to(ROOT):
        raise ValueError("A workspace session is required")
    return store.run(args.session, command)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, json.JSONDecodeError, subprocess.SubprocessError) as error:
        print(f"session-cleanup: {error}", file=sys.stderr)
        sys.exit(1)
