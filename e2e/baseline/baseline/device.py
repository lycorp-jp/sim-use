# SPDX-License-Identifier: Apache-2.0
"""Opens a scene in the Playground and reads the answers it writes."""

from __future__ import annotations

import json
import os
import re
import subprocess
import time
from pathlib import Path

from .contract import Truth

IOS_BUNDLE_ID = "com.cameroncooke.SimUsePlayground"
#: The scene changes when it receives this Darwin notification.
IOS_TRIGGER = f"{IOS_BUNDLE_ID}.baseline"


class IOSSimulator:
    platform = "ios"
    unit = "pt"

    def __init__(self, udid: str):
        self.udid = udid
        self._directory = Path()

    def _simctl(self, *arguments: str, environment: dict[str, str] | None = None) -> str:
        done = subprocess.run(["xcrun", "simctl", *arguments], capture_output=True, text=True, timeout=90,
                              env={**os.environ, **(environment or {})})
        if done.returncode != 0:
            raise RuntimeError(f"simctl {arguments[0]}: {done.stderr.strip()}")
        return done.stdout.strip()

    def describe(self) -> dict[str, str]:
        listing = json.loads(self._simctl("list", "devices", "--json"))["devices"]
        for runtime, devices in listing.items():
            for device in devices:
                if device["udid"] == self.udid:
                    return {"name": device["name"], "type": device["deviceTypeIdentifier"].rsplit(".", 1)[-1],
                            "runtime": runtime.rsplit(".", 1)[-1], "language": self._language()}
        raise RuntimeError(f"no simulator {self.udid}")

    def _language(self) -> str:
        done = subprocess.run(["xcrun", "simctl", "spawn", self.udid, "defaults", "read", "-g", "AppleLanguages"],
                              capture_output=True, text=True, timeout=30)
        return next(iter(re.findall(r"[\w-]+", done.stdout)), "unknown")

    def open(self, screen: str, timeout: float = 30) -> Truth:
        container = Path(self._simctl("get_app_container", self.udid, IOS_BUNDLE_ID, "data"))
        self._directory = container / "Documents/baseline" / screen.removeprefix("baseline-")
        # Old answers must not pass for the ones of this launch.
        for name in ("truth.json", "events.jsonl"):
            (self._directory / name).unlink(missing_ok=True)
        self.launch(screen, {})
        return self._answers(screen, b"", timeout)

    def trigger(self) -> None:
        """Changes the scene without a touch."""
        self._simctl("spawn", self.udid, "notifyutil", "-p", IOS_TRIGGER)

    def answers(self) -> bytes:
        return (self._directory / "truth.json").read_bytes()

    def wait_for_change(self, before: bytes, timeout: float = 5) -> Truth:
        """Waits until the scene wrote other answers than `before`."""
        return self._answers(self._directory.name, before, timeout)

    def _answers(self, screen: str, before: bytes, timeout: float) -> Truth:
        path = self._directory / "truth.json"
        deadline = time.monotonic() + timeout
        previous = b""
        while time.monotonic() < deadline:
            # The scene writes again when its layout changes, so wait until
            # two readings in a row agree.
            current = path.read_bytes() if path.exists() else b""
            if current != before and current == previous:
                return Truth.load(path)
            previous = current
            time.sleep(0.5)
        raise RuntimeError(f"the Playground wrote no {'new ' if before else ''}answers for {screen}; "
                           "is this build of it installed?")

    def launch(self, screen: str, environment: dict[str, str]) -> None:
        self._simctl("launch", "--terminate-running-process", self.udid, IOS_BUNDLE_ID, "--launch-arg",
                     f"screen={screen}", environment={f"SIMCTL_CHILD_{k}": v for k, v in environment.items()})

    def open_url(self, url: str) -> None:
        subprocess.run(["xcrun", "simctl", "terminate", self.udid, "com.apple.mobilesafari"], capture_output=True)
        self._simctl("openurl", self.udid, url)

    def screenshot(self, path: Path) -> None:
        self._simctl("io", self.udid, "screenshot", str(path))

    def events(self) -> list[dict]:
        path = self._directory / "events.jsonl"
        if not path.exists():
            return []
        # A line without its newline is still being written.
        return [json.loads(line) for line in path.read_text().splitlines(keepends=True) if line.endswith("\n")]
