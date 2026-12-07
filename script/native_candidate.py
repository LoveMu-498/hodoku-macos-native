"""Source and bundle identity shared by the native build, window QA and installer."""

from contextlib import contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import stat
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
APP = "HoDoKu Native.app"
EXECUTABLE = "Contents/MacOS/HoDoKuNative"
BOARD_TESTS = tuple(f"native/board/Tests/{name}.swift" for name in (
    "CombinedChecks", "BoardChecks", "ToolChecks", "InkReasoningChecks", "ChainToolChecks",
    "AnnotationOverlayChecks", "ReplayRecordingChecks", "ReplayWorkbenchChecks", "NativeStorageChecks",
    "WorkspaceChecks", "WorkspaceSharingChecks", "FilterOptionsChecks",
    "HeldHypothesisDraftChecks", "HypothesisLedgerChecks",
))
BUILD_FILES = (
    "COPYING", "UPSTREAM.md", "THIRD_PARTY_NOTICES.md", "src/version.properties",
    "script/build_native_candidate.sh", "script/prepare_native_rust.sh",
    "script/native_candidate.py", "script/native_build_step.py", "script/audit_macos_bundle.py",
    "native/app/audit.py", "native/app/Info.plist", "native/app/Artwork/AppIcon.swift",
    "native/app/Sources/*.swift", "native/app/Tests/CountChecks.swift",
    "native/app/Resources/training-names.json", "native/app/Resources/Swift-LICENSE.txt", "native/app/Resources/puzzles.tsv",
    "native/app/Resources/*.lproj/Localizable.strings", "native/board/Sources/*.swift",
    "native/board/Tests/ChainToolJava.tsv", "native/board/Tests/HintPerformanceCases.tsv",
    "native/board/verification/ink-java.tsv", "native/board/verification/als-xz-position.txt",
    "native/engine/Cargo.toml", "native/engine/Cargo.lock", "native/engine/include/*",
    "native/engine/src/**/*.rs", "native/engine/src/phase5/default-rules.txt",
    "native/engine/tests/*.rs", "native/engine/verification/java-recorded.jsonl",
    "docs/replay-protocol/fixtures/m2/all-content.hrep.b64",
    "docs/replay-protocol/fixtures/m2/noncanonical.hrep.b64",
    *BOARD_TESTS,
)


def digest(path):
    hashed = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            hashed.update(block)
    return hashed.hexdigest()


def fingerprint(files):
    return hashlib.sha256(json.dumps(files, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def bundle_files(app):
    if app.is_symlink() or not app.is_dir():
        raise ValueError(f"Expected a real application directory: {app}")
    contents = app / "Contents"
    if contents.is_symlink() or not contents.is_dir() or set(app.iterdir()) != {contents}:
        raise ValueError(f"Invalid bundle layout: {app}")
    files = {}
    for entry in contents.rglob("*"):
        mode = entry.lstat().st_mode
        if stat.S_ISREG(mode):
            files[entry.relative_to(app).as_posix()] = digest(entry)
        elif not stat.S_ISDIR(mode):
            raise ValueError(f"Unexpected bundle entry: {entry}")
    if EXECUTABLE not in files:
        raise ValueError(f"Invalid bundle layout: {app}")
    return files


def write_json(path, value):
    pending = path.with_suffix(".pending")
    pending.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")
    pending.replace(path)


@contextmanager
def directory_lock(directory, shared=False):
    fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        try:
            fcntl.flock(fd, (fcntl.LOCK_SH if shared else fcntl.LOCK_EX) | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise ValueError(f"Another installation or verification is using {directory}") from error
        yield
    finally:
        os.close(fd)


def source_files(root):
    paths = set()
    for pattern in BUILD_FILES:
        matches = list(root.glob(pattern))
        if not matches:
            raise ValueError(f"Missing build input: {pattern}")
        paths.update(matches)
    return {path.relative_to(root).as_posix(): digest(path) for path in sorted(paths)}


def record_sources(root, run):
    files = source_files(root)
    git = None
    if (root / ".git").exists():
        base = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, text=True).strip()
        status = subprocess.check_output(
            ["git", "status", "--porcelain", "--untracked-files=all", "--", *files], cwd=root, text=True
        )
        git = {"base": base, "build_inputs_modified": bool(status.strip())}
    write_json(run / "source-inputs.json", {"files": files, "git": git})


def check_sources(root, recorded):
    current = source_files(root)
    changed = sorted(name for name in current.keys() | recorded.keys() if current.get(name) != recorded.get(name))
    if changed:
        raise ValueError("Build inputs changed: " + ", ".join(changed))


def finish_build(root, run, deployment):
    sources = json.loads((run / "source-inputs.json").read_text())
    check_sources(root, sources["files"])
    files = bundle_files(run / APP)
    (run / "SHA256SUMS").write_text("".join(f"{value}  {name}\n" for name, value in sorted(files.items())))
    write_json(run / "candidate.json", {
        "bundle_sha256": fingerprint(files), "files": files, "minimum_macos": deployment,
        "sources": sources,
    })


if __name__ == "__main__":
    if sys.argv[1] == "board-tests":
        print("\n".join(BOARD_TESTS))
    elif sys.argv[1] == "start":
        record_sources(ROOT, Path(sys.argv[2]))
    elif sys.argv[1] == "finish":
        finish_build(ROOT, Path(sys.argv[2]), sys.argv[3])
    else:
        sys.exit("Expected board-tests, start or finish")
