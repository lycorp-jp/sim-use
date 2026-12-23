# SPDX-License-Identifier: Apache-2.0
"""Serves the web scene and turns the answers of the page into screen frames.

The page knows its layout only relative to its own viewport, and Safari does
not say where that is on the screen. The page draws a square of a color that
nothing else has, and this finds it in a screenshot."""

from __future__ import annotations

import json
import struct
import subprocess
import tempfile
import threading
import time
from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from .contract import SCHEMA, Truth

PAGES = Path(__file__).resolve().parents[1] / "web"
TYPES = {".html": "text/html; charset=utf-8", ".js": "text/javascript", ".svg": "image/svg+xml"}


def page_file(request: str, page: str) -> Path | None:
    """Android opens the root. Other requests name a file in the same directory."""
    path = PAGES / (request.split("?")[0].lstrip("/") or page)
    return path if path.parent == PAGES and path.is_file() else None


class PageServer:
    """The files of the page, and what the page sent."""

    def __init__(self, page: str):
        self.truth: dict | None = None
        self.log: list[dict] = []
        server = self

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                path = page_file(self.path, page)
                if path is None:
                    return self.send_error(404)
                body = path.read_bytes()
                self.send_response(200)
                self.send_header("Content-Type", TYPES[path.suffix])
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                self.wfile.write(body)

            def do_POST(self):
                data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                if self.path == "/truth":
                    server.truth = data
                else:
                    server.log.append(data)
                self.send_response(204)
                self.end_headers()

            def log_message(self, *_):
                pass

        self._http = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.port = self._http.server_port
        self.url = f"http://localhost:{self.port}/"
        threading.Thread(target=self._http.serve_forever, daemon=True).start()

    def wait_for_truth(self, timeout: float = 30) -> dict:
        """The answers, when they did not change for half a second."""
        deadline = time.monotonic() + timeout
        previous = None
        while time.monotonic() < deadline:
            if self.truth is not None and self.truth == previous:
                return self.truth
            previous = self.truth
            time.sleep(0.5)
        raise RuntimeError(f"the page at {self.url} sent no answers")

    def close(self) -> None:
        self._http.shutdown()
        self._http.server_close()


class WebPage:
    """A web scene on a device, with the same interface as the device has for
    its own scenes. `screen` is "safari" or a screen of the Playground, which
    gets the address in BASELINE_URL on iOS or the loopback port on Android.
    `page` is a file in `web/`."""

    def __init__(self, device, page: str):
        if not (PAGES / page).is_file():
            raise ValueError(f"no page {page} in {PAGES}")
        self.device = device
        self.platform = device.platform
        self.resources = ExitStack()
        self.page = page
        self.server: PageServer | None = None

    def turn(self, orientation: str) -> None:
        self.device.turn(orientation)

    def open(self, screen: str) -> Truth:
        # A new address, so that nothing from the page before can arrive.
        self.close()
        self.server = PageServer(self.page)
        self.resources.callback(self.server.close)
        if self.platform == "android":
            try:
                self.resources.enter_context(self.device.webview(self.server.port))
                page = self.server.wait_for_truth()
                layout = self.device.web_layout()
                return place_at(page, layout["origin"], layout["screen"], self.device.unit, page["ratio"])
            except BaseException:
                self.close()
                raise
        url = self.server.url + self.page
        if screen == "safari":
            self.device.open_url(url)
        else:
            self.device.launch(screen, {"BASELINE_URL": url})
        page = self.server.wait_for_truth()
        time.sleep(1)  # The browser can still move the page while its bars appear.
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "screen.png"
            self.device.screenshot(path)
            return place(page, *find_marker(path), self.device.unit)

    def events(self) -> list[dict]:
        return list(self.server.log)

    def close(self) -> None:
        self.resources.close()


def place(page: dict, square: tuple[float, float, float], screen: tuple[int, int], unit: str) -> Truth:
    """Moves the answers of the page to the screen. `square` is the place and
    the width of the marker in pixels, `screen` the size in pixels."""
    left, top, width = square
    pixels = width / page["marker"]
    if abs(pixels / page["ratio"] - 1) > 0.02:
        raise RuntimeError(f"the page is zoomed: {pixels:.2f} pixels for each CSS pixel, expected {page['ratio']}; "
                           "set the page zoom of the browser to 100%")
    return place_at(page, (left, top), screen, unit, pixels)


def place_at(page: dict, origin: tuple[float, float], screen: tuple[int, int], unit: str, pixels: float) -> Truth:
    """Translate CSS rectangles from a viewport origin in screen pixels."""
    left, top = origin
    scale = 1.0 if unit == "pt" else pixels

    def frame(values: list[float]) -> list[float]:
        x, y, w, h = values
        return [round(v, 2) for v in ((left / pixels + x) * scale, (top / pixels + y) * scale, w * scale, h * scale)]

    return Truth.parse({
        "schema": SCHEMA, "scene": "web", "unit": unit,
        "screen": [round(side / pixels * scale, 2) for side in screen], "area": frame(page["area"]),
        "elements": [{**element, "frame": frame(element["frame"])} for element in page["elements"]],
    }, "web")


def find_marker(png: Path) -> tuple[tuple[float, float, float], tuple[int, int]]:
    """The marker as (left, top, width) and the size of the picture, in pixels."""
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "screen.bmp"
        subprocess.run(["sips", "-s", "format", "bmp", str(png), "--out", str(path)], check=True, capture_output=True)
        data = path.read_bytes()
    start, = struct.unpack_from("<I", data, 10)
    width, height, _, depth = struct.unpack_from("<iiHH", data, 18)
    step, row = depth // 8, (width * depth + 31) // 32 * 4
    upward = height > 0
    height = abs(height)

    def marked(x: int, y: int) -> bool:
        blue, green, red = data[(at := start + (height - 1 - y if upward else y) * row + x * step):at + 3]
        # A wide-color screenshot changes the values a little.
        return red > 200 and green < 90 and blue > 200

    for y in range(0, height, 8):
        for x in range(0, width, 8):
            if marked(x, y):
                left = right = x
                while left > 0 and marked(left - 1, y):
                    left -= 1
                while right + 1 < width and marked(right + 1, y):
                    right += 1
                top = y
                while top > 0 and marked(x, top - 1):
                    top -= 1
                return (left, top, right + 1 - left), (width, height)
    raise RuntimeError("the marker of the page is not on the screen; is something in front of the page?")
