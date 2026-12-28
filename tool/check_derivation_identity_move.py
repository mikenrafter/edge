#!/usr/bin/env python3
"""Prove U01a's exception is a byte-identical move at a specific revision."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

BASE = "a685276fab4f76264a7cd9ba5d6c4f646525baf3"
ENGINE = "lib/compute/derivation_engine.dart"
IDENTITY = "lib/store/core/derivation_identity.dart"
IMPORT = b"import '../store/core/derivation_identity.dart';\n"
EXPORT = b"export '../store/core/derivation_identity.dart' show kAlgoVersion;\n"


def verify_move(original, identity, engine):
    lines = original.splitlines(keepends=True)
    block = b"".join(lines[100:2125])
    errors = []
    if identity != b"library;\n\n" + block:
        errors.append("identity differs from pinned lines 101-2125")
    if engine.count(IMPORT) != 1 or engine.count(EXPORT) != 1:
        errors.append("engine must import and re-export the identity exactly once")
    restored = engine.replace(IMPORT, b"", 1).replace(EXPORT, b"", 1)
    if restored != b"".join(lines[:100] + lines[2125:]):
        errors.append("engine differs beyond removal and the two identity directives")
    return errors, block


def git_file(revision, path):
    return subprocess.check_output(["git", "show", f"{revision}:{path}"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--revision", help="Audit this committed pure-move revision; default: working tree")
    args = parser.parse_args()
    try:
        original = git_file(BASE, ENGINE)
        read = (lambda path: git_file(args.revision, path)) if args.revision else lambda path: Path(path).read_bytes()
        errors, block = verify_move(original, read(IDENTITY), read(ENGINE))
    except (OSError, subprocess.CalledProcessError) as error:
        print(json.dumps({"pass": False, "error": str(error)}))
        return 1
    print(json.dumps({"pass": not errors, "base": BASE, "revision": args.revision or "working tree",
                      "moved_lines": len(block.splitlines()), "sha256": hashlib.sha256(block).hexdigest(),
                      "errors": errors}))
    return bool(errors)


if __name__ == "__main__":
    sys.exit(main())
