# SPDX-License-Identifier: Apache-2.0
"""Read answers from the debug Android Playground, independently of the tool."""
from __future__ import annotations

import json
import re
import subprocess
import time
import uuid
from contextlib import contextmanager

from .contract import Truth

PACKAGE = "com.linecorp.simuse.playground"


class AndroidEmulator:
    platform = "android"
    unit = "px"

    def __init__(self, serial: str):
        if not re.fullmatch(r"emulator-\d+", serial):
            raise ValueError("use an Android emulator serial")
        self.serial = serial

    def shell(self, *args: str) -> str:
        done = subprocess.run(["adb", "-s", self.serial, "shell", *args], text=True, capture_output=True, timeout=60)
        if done.returncode:
            raise RuntimeError(f"adb {args[0]}: {(done.stderr or done.stdout).strip()}")
        return done.stdout

    def describe(self) -> dict[str, str]:
        def prop(key):
            return self.shell("getprop", key).strip()
        return {"name": prop("ro.boot.qemu.avd_name"), "type": prop("ro.product.model"),
                "runtime": prop("ro.build.fingerprint"), "language": prop("persist.sys.locale") or prop("ro.product.locale"),
                "density": self.shell("wm", "density").strip()}

    def open(self, screen: str, timeout: float = 30) -> Truth:
        if self.shell("getprop", "ro.kernel.qemu").strip() != "1" or not re.fullmatch(r"baseline-[a-z-]+", screen):
            raise ValueError("expected a baseline scene on an emulator")
        self.screen = screen
        self.run = uuid.uuid4().hex
        self.shell("am", "start", "-S", "-W", "-n", f"{PACKAGE}/.MainActivity", "-e", "screen", screen,
                   "-e", "launch", self.run)
        truth = self.wait_for_change(b"", timeout)
        if not truth:
            raise RuntimeError(f"no answers for {screen}; check the debug Playground and keyboard settings")
        return truth

    def reverse(self, *args: str) -> None:
        done = subprocess.run(["adb", "-s", self.serial, "reverse", *args], text=True, capture_output=True, timeout=30)
        if done.returncode:
            raise RuntimeError(f"adb reverse: {done.stderr.strip()}")

    @contextmanager
    def webview(self, port: int):
        if self.shell("getprop", "ro.kernel.qemu").strip() != "1":
            raise ValueError("use an Android emulator")
        # Repeated tcp:0 mappings can terminate the adb 37 server. Use the
        # port the host allocated, and fail rather than replace a listener.
        self.reverse("--no-rebind", f"tcp:{port}", f"tcp:{port}")
        try:
            self.run = uuid.uuid4().hex
            self.shell("am", "start", "-S", "-W", "-n", f"{PACKAGE}/.BaselineWebActivity",
                       "--ei", "port", str(port), "-e", "launch", self.run)
            yield
        finally:
            # Stop the WebView before revoking the mapping.
            try:
                self.shell("am", "force-stop", PACKAGE)
            finally:
                self.reverse("--remove", f"tcp:{port}")

    def web_layout(self) -> dict:
        layout = json.loads(self._file("web.json") or "{}")
        if layout.get("run") != self.run:
            raise RuntimeError("no WebView layout for this launch")
        return layout

    def _file(self, name: str) -> str:
        path = f"files/baseline/{name}"
        return self.shell("run-as", PACKAGE, "sh", "-c", f"'if test -f {path}; then cat {path}; fi'")

    def answers(self) -> bytes:
        return self._file("truth.json").encode()

    def wait_for_change(self, before: bytes, timeout: float = 5) -> Truth | None:
        deadline = time.monotonic() + timeout
        previous = b""
        while time.monotonic() < deadline:
            current = self.answers()
            if current and current != before and current == previous:
                data = json.loads(current)
                if data.get("run") == self.run and data["scene"] == self.screen:
                    if data["unit"] != self.unit:
                        raise ValueError("Android frames must use px")
                    truth = Truth.parse(data, self.screen)
                    if not any(e.expect == "listed" for e in truth.elements):
                        raise ValueError(f"{self.screen}: no visible targets")
                    return truth
            previous = current
            time.sleep(.2)
        return None

    def events(self) -> list[dict]:
        lines = self._file("events.jsonl").splitlines(keepends=True)
        return [event for line in lines if line.endswith("\n") and (event := json.loads(line))["run"] == self.run]
