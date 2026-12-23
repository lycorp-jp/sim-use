# SPDX-License-Identifier: Apache-2.0
"""The types that scenes, tools and the scorer share. README.md explains them."""

from __future__ import annotations

import json
from dataclasses import dataclass, field
from pathlib import Path

SCHEMA = 1
EXPECTATIONS = ("listed", "absent", "optional")


@dataclass(frozen=True)
class Frame:
    x: float
    y: float
    width: float
    height: float

    @property
    def center(self) -> tuple[float, float]:
        return self.x + self.width / 2, self.y + self.height / 2

    def contains(self, point: tuple[float, float]) -> bool:
        return (self.x <= point[0] <= self.x + self.width
                and self.y <= point[1] <= self.y + self.height)

    def overlap(self, other: "Frame") -> float:
        """Intersection over union: 1 for equal frames, 0 for separate ones."""
        width = min(self.x + self.width, other.x + other.width) - max(self.x, other.x)
        height = min(self.y + self.height, other.y + other.height) - max(self.y, other.y)
        if width <= 0 or height <= 0:
            return 0.0
        shared = width * height
        return shared / (self.width * self.height + other.width * other.height - shared)

    def error(self, other: "Frame") -> float:
        """The largest distance between two edges on the same side."""
        return max(abs(self.x - other.x), abs(self.y - other.y),
                   abs(self.x + self.width - other.x - other.width),
                   abs(self.y + self.height - other.y - other.height))


@dataclass(frozen=True)
class TruthElement:
    id: str
    name: str
    role: str
    frame: Frame
    expect: str = "listed"
    tappable: bool = False
    tags: tuple[str, ...] = ()
    #: The drawn part, when it is smaller than `frame` (an icon in a button
    #: with a larger touch area). A tool can report either one.
    visible: Frame | None = None
    #: The text to enter, for a field that the runner fills in.
    input: str | None = None

    def overlap(self, frame: Frame) -> float:
        return max(own.overlap(frame) for own in self._frames)

    def error(self, frame: Frame) -> float:
        return min(own.error(frame) for own in self._frames)

    @property
    def _frames(self) -> tuple[Frame, ...]:
        return (self.frame, self.visible) if self.visible else (self.frame,)


@dataclass(frozen=True)
class Truth:
    """What the scene shows, as the app under observation reported it."""

    scene: str
    unit: str
    screen: tuple[float, float]
    area: Frame
    elements: tuple[TruthElement, ...]

    @classmethod
    def load(cls, path: Path) -> "Truth":
        return cls.parse(json.loads(path.read_text()), str(path))

    @classmethod
    def parse(cls, data: dict, path: str) -> "Truth":
        if data.get("schema") != SCHEMA:
            raise ValueError(f"{path}: schema {data.get('schema')}, expected {SCHEMA}")
        elements = tuple(
            TruthElement(
                id=item["id"], name=item["name"], role=item["role"], frame=Frame(*item["frame"]),
                expect=item["expect"], tappable=item["tappable"], tags=tuple(item["tags"]),
                visible=Frame(*item["visible"]) if item.get("visible") else None, input=item.get("input"))
            for item in data["elements"])
        ids = [element.id for element in elements]
        if len(set(ids)) != len(ids):
            raise ValueError(f"{path}: element ids are not unique")
        if unknown := {element.expect for element in elements} - set(EXPECTATIONS):
            raise ValueError(f"{path}: unknown expectation {sorted(unknown)}")
        area = Frame(*data["area"])
        # A small device can push elements off the screen. Nobody can read
        # those, so they are not part of the answers.
        visible = tuple(element for element in elements if area.contains(element.frame.center))
        return cls(scene=data["scene"], unit=data["unit"], screen=tuple(data["screen"]), area=area, elements=visible)


@dataclass(frozen=True)
class ReadElement:
    """One element that a tool reported, in the unit of the scene."""

    name: str
    frame: Frame
    id: str = ""
    role: str = ""
    #: What the tool needs to tap this element again. Only its adapter reads it.
    handle: object = field(default=None, compare=False)


@dataclass(frozen=True)
class TapResult:
    """What the tool says about its action. The scene knows if it arrived."""

    ok: bool
    message: str = ""
    #: The kind of reference that the tool used, when it has more than one.
    ref: str = ""


class Adapter:
    """Connects one tool to the runner. Subclass it and see README.md."""

    #: Shown in reports.
    name = "tool"

    def __init__(self, device: str, options: dict[str, str]):
        self.device = device
        self.options = options

    def version(self) -> str:
        return "unknown"

    def reset(self) -> None:
        """Drops everything the tool keeps between commands (daemon, cache),
        so that the next `read` is a cold one."""

    def read(self) -> list[ReadElement]:
        """Reads the whole screen."""
        raise NotImplementedError

    def tap(self, element: ReadElement) -> TapResult:
        """Taps an element of the last `read`, the way the tool recommends."""
        raise NotImplementedError

    def fill(self, element: ReadElement, text: str) -> TapResult:
        """Enters a text in an empty field, the way the tool recommends."""
        return TapResult(ok=False, message="the tool cannot enter text")

    def take_counts(self) -> dict | None:
        """The operations of the commands since the last call, in the form of
        `SIM_USE_STATS`. None for a tool that does not count them."""
        return None

    def close(self) -> None:
        """Called once after the last scene."""
