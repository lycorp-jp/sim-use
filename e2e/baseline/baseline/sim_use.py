# SPDX-License-Identifier: Apache-2.0
"""The adapter for sim-use."""

from __future__ import annotations

import json
import os
import subprocess

from .contract import Adapter, Frame, ReadElement, TapResult
from .score import add_counts


class SimUse(Adapter):
    name = "sim-use"

    def __init__(self, device: str, options: dict[str, str]):
        super().__init__(device, options)
        self.binary = options.get("bin", "sim-use")
        #: "id" taps `#<id>`, which reads the screen again, where there is one.
        self.refs = options.get("refs", "alias")
        #: "no" adds `--no-wait` to each action.
        self.wait = options.get("wait", "yes") != "no"
        self._counts: list[dict] = []

    def _run(self, *arguments: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run([self.binary, *arguments], capture_output=True, text=True, timeout=120,
                              env={**os.environ, "SIM_USE_STATS": "1"})

    def _act(self, *arguments: str) -> subprocess.CompletedProcess[str]:
        done = self._run(*arguments, "--device", self.device, "--json", *([] if self.wait else ["--no-wait"]))
        self._count(done.stdout)
        return done

    def _count(self, output: str) -> None:
        """An error and an older sim-use have no counts."""
        try:
            stats = json.loads(output).get("stats")
        except (json.JSONDecodeError, AttributeError):
            return
        if stats:
            self._counts.append(stats)

    def take_counts(self) -> dict | None:
        taken, self._counts = self._counts, []
        return add_counts(taken) if taken else None

    def version(self) -> str:
        return self._run("--version").stdout.strip()

    def reset(self) -> None:
        self._run("daemon", "stop", "--device", self.device)

    def read(self) -> list[ReadElement]:
        done = self._run("ui", "--device", self.device, "--json", "--no-raw")
        if done.returncode != 0:
            raise RuntimeError(f"sim-use ui: exit {done.returncode}: {(done.stderr or done.stdout).strip()}")
        try:
            entries = json.loads(done.stdout)["data"]["entries"]
            self._count(done.stdout)
            if not isinstance(entries, list):
                raise TypeError("expected a list of entries")
            return [
                ReadElement(
                    name=entry["label"],
                    frame=Frame(**{key: entry["frame"][key] for key in ("x", "y", "width", "height")}),
                    id=entry.get("uniqueId") or entry.get("resource_id") or "",
                    role=entry["role"],
                    handle=f"@{entry['aliases']['at']}",
                )
                for entry in entries
            ]
        except (json.JSONDecodeError, KeyError, TypeError) as error:
            raise RuntimeError(f"sim-use ui: invalid response: {error}") from error

    def tap(self, element: ReadElement) -> TapResult:
        by_id = self.refs == "id" and element.id
        done = self._act("tap", f"#{element.id}" if by_id else str(element.handle))
        return TapResult(ok=done.returncode == 0, message=(done.stderr or done.stdout).strip(), ref="id" if by_id else "alias")

    def fill(self, element: ReadElement, text: str) -> TapResult:
        if not (tap := self.tap(element)).ok:
            return tap
        # `type` presses the keys of a US keyboard; the skill says to paste the rest.
        done = self._act("type" if text.isascii() else "paste", text)
        return TapResult(ok=done.returncode == 0, message=(done.stderr or done.stdout).strip())

    def close(self) -> None:
        self.reset()
