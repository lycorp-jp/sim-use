# SPDX-License-Identifier: Apache-2.0
"""Check the staged skill against the source and record its release receipt."""

import hashlib
import json
from pathlib import Path
import sys


def digest(root: Path) -> str:
    # Match SkillTree.swift, including the separator and raw per-file hashes.
    if not (root / "SKILL.md").is_file() or root.is_symlink():
        raise SystemExit(f"Missing or linked skill at {root}")
    result = hashlib.sha256()
    for file in sorted(root.rglob("*"), key=lambda p: p.relative_to(root).as_posix()):
        path = file.relative_to(root)
        if "__pycache__" in path.parts or file.name.endswith(".pyc"):
            continue
        if file.is_symlink():
            raise SystemExit(f"Unexpected link in skill: {file}")
        if file.is_dir():
            continue
        if not file.is_file():
            raise SystemExit(f"Unexpected entry in skill: {file}")
        result.update(path.as_posix().encode("utf-8") + b"\0")
        result.update(hashlib.sha256(file.read_bytes()).digest())
    return result.hexdigest()


if __name__ == "__main__":
    version, source, staged = sys.argv[1:]
    expected = digest(Path(source))
    if digest(Path(staged) / "sim-use") != expected:
        raise SystemExit("Staged skill differs from the release source")
    receipt = {"version": version, "digest": expected}
    (Path(staged) / "release.json").write_text(json.dumps(receipt), encoding="utf-8")
