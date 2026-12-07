"""Time native build stages and reuse verified Swift compiler outputs."""

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time

from native_candidate import digest, directory_lock, fingerprint, write_json


def compile_key(command, run):
    # Compiler arguments are relative to the copied build inputs. The engine
    # archive contains the exact Rust code this Swift target will link.
    paths = [Path(arg) for arg in command if arg.endswith(".swift")]
    paths.extend(sorted(Path("engine").iterdir()))
    return fingerprint({
        "command": command,
        "toolchain": digest(run / "toolchain.txt"),
        "inputs": {str(path): digest(path) for path in paths},
        "environment": {name: os.environ[name] for name in ("PATH", "DEVELOPER_DIR", "TOOLCHAINS")
                        if name in os.environ},
    })


def custom_compiler_environment():
    return any(name.startswith(("SWIFT_", "CLANG_", "DYLD_", "CCC_", "LD_", "RC_"))
               or name in ("CPATH", "C_INCLUDE_PATH", "CPLUS_INCLUDE_PATH", "LIBRARY_PATH",
                           "OBJC_INCLUDE_PATH", "OBJCPLUS_INCLUDE_PATH", "COMPILER_PATH")
               for name in os.environ)


def restore(cache, key, output):
    binary, metadata = cache / "output", cache / "key.json"
    try:
        with directory_lock(cache):
            if binary.is_symlink() or metadata.is_symlink():
                return False
            entry = json.loads(metadata.read_text())
            if entry["key"] != key or digest(binary) != entry["sha256"]:
                return False
            shutil.copy2(binary, output)
            if digest(output) == entry["sha256"] and os.access(output, os.X_OK):
                return True
    except (KeyError, TypeError, OSError, ValueError):
        return False
    return False


def store(cache, key, output):
    # Temporary copies stay in the run's owned workspace. Publication is
    # serialized only for this stage and completes before releasing its lock.
    pending = output.with_suffix(".cache-pending")
    try:
        cache.mkdir(parents=True, exist_ok=True)
        with directory_lock(cache):
            shutil.copy2(output, pending)
            pending.replace(cache / "output")
            write_json(cache / "key.json", {"key": key, "sha256": digest(output)})
    except (OSError, ValueError) as error:
        print(f"Swift build cache unavailable: {error}", file=sys.stderr)
    finally:
        pending.unlink(missing_ok=True)


def main():
    separator = sys.argv.index("--")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", type=Path)
    parser.add_argument("stage")
    parser.add_argument("--output", type=Path)
    parser.add_argument("--cache", type=Path)
    args = parser.parse_args(sys.argv[1:separator])
    command = sys.argv[separator + 1:]
    start = time.monotonic()
    status = "failed"
    reuse = None
    try:
        if args.output is not None:
            cache = args.cache if not custom_compiler_environment() else None
            reuse = "disabled"
            if cache:
                key = compile_key(command, args.run)
                reuse = "hit" if restore(cache, key, args.output) else "miss"
            if reuse != "hit":
                subprocess.run([*command, "-o", str(args.output)], check=True)
                if cache:
                    store(cache, key, args.output)
        else:
            subprocess.run(command, check=True)
        status = "passed"
    except subprocess.CalledProcessError as error:
        return error.returncode
    finally:
        row = {"stage": args.stage, "seconds": round(time.monotonic() - start, 3), "status": status}
        if reuse is not None:
            row["compile_cache"] = reuse
        with (args.run / "timings.jsonl").open("a") as log:
            log.write(json.dumps(row) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
