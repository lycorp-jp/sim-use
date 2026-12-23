# SPDX-License-Identifier: Apache-2.0
"""Rotates an iOS simulator and waits until the app in front has turned.

The app reports its own interface orientation (`InterfaceReporter.swift` in
the Playground), so the result does not depend on what the command says. It
works without a scene, so other tests can use it on its own."""

from __future__ import annotations

import json
import subprocess
import time
from pathlib import Path

ORIENTATIONS = ("portrait", "landscape-left", "landscape-right", "portrait-upside-down")
#: The app reports the new orientation when the animation starts.
ANIMATION = 1.0


class RotationError(RuntimeError):
    """The app did not get the orientation."""


def rotate(device: str, orientation: str, *, bundle_id: str, sim_use: str = "sim-use", timeout: float = 10) -> None:
    """Rotates `device`. The app `bundle_id` must be in front.

    `orientation` is an interface orientation, as in `sim-use ios rotate`.
    `sim_use` only turns the device; it is not the tool under test. Returns at
    once when the app already has the orientation. Raises RotationError when
    the command fails or the app does not turn before `timeout` seconds. The
    caller turns the device back."""
    if orientation not in ORIENTATIONS:
        raise ValueError(f"unknown orientation {orientation!r}, expected one of {', '.join(ORIENTATIONS)}")
    report = _container(device, bundle_id) / "Documents/baseline/interface.json"
    if _orientation(report) == orientation:
        return
    done = subprocess.run(
        [sim_use, "ios", "rotate", orientation, "--device", device], capture_output=True, text=True, timeout=60)
    if done.returncode != 0:
        raise RotationError(f"sim-use ios rotate {orientation}: {(done.stderr or done.stdout).strip()}")
    deadline = time.monotonic() + timeout
    while (current := _orientation(report)) != orientation:
        if time.monotonic() > deadline:
            raise RotationError(f"the app is in {current or 'no known orientation'}, expected {orientation}")
        time.sleep(0.05)
    time.sleep(ANIMATION)


def _container(device: str, bundle_id: str) -> Path:
    done = subprocess.run(
        ["xcrun", "simctl", "get_app_container", device, bundle_id, "data"], capture_output=True, text=True, timeout=60)
    if done.returncode != 0:
        raise RotationError(f"no app {bundle_id} on {device}: {done.stderr.strip()}")
    return Path(done.stdout.strip())


def _orientation(report: Path) -> str | None:
    try:
        return json.loads(report.read_text())["orientation"]
    except FileNotFoundError:
        return None
