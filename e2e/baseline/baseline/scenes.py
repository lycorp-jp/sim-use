# SPDX-License-Identifier: Apache-2.0
"""Reads scenes.json and decides what applies to a device."""

from __future__ import annotations

import json
from pathlib import Path


def load_scenes() -> list[dict]:
    return json.loads((Path(__file__).resolve().parents[1] / "scenes.json").read_text())


def runs_on(scene: dict, device: dict[str, str]) -> bool:
    """`devices` has the beginnings of the simulator types that a scene or a
    known problem is for, for example `iPad`. Without it, it is for all."""
    return any(device["type"].startswith(prefix) for prefix in scene.get("devices", [""]))


def known_on(scene: dict, device: dict[str, str]) -> dict[str, dict]:
    """The known problems of the scene that apply to `device`."""
    return {id: known for id, known in scene["known"].items()
            if runs_on(known, device) and device["runtime"].startswith(known.get("runtime", ""))}
