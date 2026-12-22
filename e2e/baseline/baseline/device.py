# SPDX-License-Identifier: Apache-2.0
"""Opens a scene in the Playground and reads the answers it writes."""

from __future__ import annotations

import json
import subprocess
import time
from pathlib import Path

from .contract import Truth

IOS_BUNDLE_ID = "com.cameroncooke.SimUsePlayground"


class IOSSimulator:
    platform = "ios"

    def __init__(self, udid: str):
        self.udid = udid
        self._directory = Path()

    def _simctl(self, *arguments: str) -> str:
        done = subprocess.run(["xcrun", "simctl", *arguments], capture_output=True, text=True, timeout=90)
        if done.returncode != 0:
            raise RuntimeError(f"simctl {arguments[0]}: {done.stderr.strip()}")
        return done.stdout.strip()

    def describe(self) -> dict[str, str]:
        listing = json.loads(self._simctl("list", "devices", "--json"))["devices"]
        for runtime, devices in listing.items():
            for device in devices:
                if device["udid"] == self.udid:
                    return {"name": device["name"], "type": device["deviceTypeIdentifier"].rsplit(".", 1)[-1],
                            "runtime": runtime.rsplit(".", 1)[-1]}
        raise RuntimeError(f"no simulator {self.udid}")

    def open(self, screen: str, timeout: float = 30) -> Truth:
        container = Path(self._simctl("get_app_container", self.udid, IOS_BUNDLE_ID, "data"))
        self._directory = container / "Documents/baseline" / screen.removeprefix("baseline-")
        # Old answers must not pass for the ones of this launch.
        for name in ("truth.json", "events.jsonl"):
            (self._directory / name).unlink(missing_ok=True)
        self._simctl("launch", "--terminate-running-process", self.udid, IOS_BUNDLE_ID,
                     "--launch-arg", f"screen={screen}")
        path = self._directory / "truth.json"
        deadline = time.monotonic() + timeout
        previous = b""
        while time.monotonic() < deadline:
            # The scene writes again when its layout changes, so wait until
            # two readings in a row agree.
            current = path.read_bytes() if path.exists() else b""
            if current and current == previous:
                return Truth.load(path)
            previous = current
            time.sleep(0.5)
        raise RuntimeError(f"the Playground wrote no answers for {screen}; is this build of it installed?")

    def events(self) -> list[dict]:
        path = self._directory / "events.jsonl"
        if not path.exists():
            return []
        # A line without its newline is still being written.
        return [json.loads(line) for line in path.read_text().splitlines(keepends=True) if line.endswith("\n")]
