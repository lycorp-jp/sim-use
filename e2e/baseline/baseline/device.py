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
from .rotate import rotate

IOS_BUNDLE_ID = "com.cameroncooke.SimUsePlayground"
#: The scene changes when it receives this Darwin notification.
IOS_TRIGGER = f"{IOS_BUNDLE_ID}.baseline"


class IOSSimulator:
    platform = "ios"
    unit = "pt"

    def __init__(self, udid: str, sim_use: str = "sim-use"):
        self.udid = udid
        self.sim_use = sim_use
        self._orientation: str | None = None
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

    def turn(self, orientation: str) -> None:
        """Turns the device before a scene opens, so that the scene is laid
        out once, in its final size."""
        if orientation == self._orientation:
            return
        report = self._container() / "Documents/baseline/interface.json"
        report.unlink(missing_ok=True)
        self.launch()
        deadline = time.monotonic() + 30
        while not report.exists():
            if time.monotonic() > deadline:
                raise RuntimeError("the Playground does not report its orientation; is this build of it installed?")
            time.sleep(0.1)
        rotate(self.udid, orientation, bundle_id=IOS_BUNDLE_ID, sim_use=self.sim_use)
        self._orientation = orientation

    def _container(self) -> Path:
        return Path(self._simctl("get_app_container", self.udid, IOS_BUNDLE_ID, "data"))

    def open(self, screen: str, timeout: float = 30) -> Truth:
        self._directory = self._container() / "Documents/baseline" / screen.removeprefix("baseline-")
        # Old answers must not pass for the ones of this launch.
        for name in ("truth.json", "events.jsonl"):
            (self._directory / name).unlink(missing_ok=True)
        self.launch(screen)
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

    def allow_software_keyboard(self) -> None:
        """iOS hides the software keyboard after a tool typed with hardware
        key events, and keeps that also after a restart of the device."""
        self._simctl("spawn", self.udid, "defaults", "write", "com.apple.keyboard.preferences",
                     "AutomaticMinimizationEnabled", "-bool", "false")

    def launch(self, screen: str | None = None, environment: dict[str, str] | None = None) -> None:
        arguments = ("--launch-arg", f"screen={screen}") if screen else ()
        self._simctl("launch", "--terminate-running-process", self.udid, IOS_BUNDLE_ID, *arguments,
                     environment={f"SIMCTL_CHILD_{k}": v for k, v in (environment or {}).items()})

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
