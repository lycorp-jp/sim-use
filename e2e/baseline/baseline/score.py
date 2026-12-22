# SPDX-License-Identifier: Apache-2.0
"""Compares what a tool read with what the scene shows."""

from __future__ import annotations

from dataclasses import dataclass, field
from statistics import median

from .contract import ReadElement, Truth, TruthElement

#: Two frames that share less than this are not the same element.
SAME_ELEMENT = 0.5


@dataclass
class Match:
    truth: TruthElement
    read: ReadElement | None = None
    #: More readings of the same place, for example a wrapper of the element.
    duplicates: list[ReadElement] = field(default_factory=list)


def match(truth: Truth, reading: list[ReadElement]) -> tuple[list[Match], list[ReadElement]]:
    """Pairs each true element with at most one reading, the best pairs first.

    An id decides alone. Without one the frames must overlap, because a tool
    that reports the right name in the wrong place sends the tap there. Also
    returns the readings in the scene's area that belong to no element."""
    candidates = []
    for t, element in enumerate(truth.elements):
        for r, read in enumerate(reading):
            overlap = element.overlap(read.frame)
            same_id = bool(read.id) and read.id == element.id
            if same_id or overlap >= SAME_ELEMENT:
                candidates.append((same_id, read.name == element.name, overlap, -t, -r))
    matches = [Match(element) for element in truth.elements]
    used: set[int] = set()
    for *_, t, r in sorted(candidates, reverse=True):
        if matches[-t].read is None and -r not in used:
            matches[-t].read = reading[-r]
            used.add(-r)

    extras = []
    for r, read in enumerate(reading):
        if r in used or not truth.area.contains(read.frame.center):
            continue
        same_place = [m for m in matches if m.truth.overlap(read.frame) >= SAME_ELEMENT]
        if same_place:
            same_place[0].duplicates.append(read)
        elif not any(read.frame.contains(e.frame.center) for e in truth.elements):
            # A reading around other elements is their container, not an error.
            extras.append(read)
    return matches, extras


def element_result(item: Match) -> dict:
    read = item.read
    return {
        "id": item.truth.id,
        "expect": item.truth.expect,
        "tappable": item.truth.tappable,
        "tags": list(item.truth.tags),
        "found": read is not None,
        "placed": read is not None and item.truth.overlap(read.frame) >= SAME_ELEMENT,
        "named": read is not None and read.name == item.truth.name,
        "read_name": read.name if read else None,
        "frame_error": round(item.truth.error(read.frame), 2) if read else None,
        "duplicates": len(item.duplicates),
        "tap": None,
    }


def problems(element: dict) -> list[str]:
    """What is wrong with one element, as short codes. Empty when it is right."""
    if element["expect"] == "optional":
        return []
    if element["expect"] == "absent":
        return ["unwanted"] if element["found"] else []
    if not element["found"]:
        return ["missing"]
    found = []
    if not element["placed"]:
        found.append("misplaced")
    if not element["named"]:
        found.append("misnamed")
    if (tap := element["tap"]) and not tap["hit"]:
        if tap["received"]:
            found.append("wrong-target")
        else:
            # The tool must not report an action that did not happen.
            found.append("false-tap" if tap["reported"] else "tap-failed")
    return found


def summarize(elements: list[dict], extras: list[str], timing: dict[str, list[float]]) -> dict:
    listed = [e for e in elements if e["expect"] == "listed"]
    tapped = [e for e in listed if e["tappable"]]
    errors = [e["frame_error"] for e in listed if e["found"]]
    return {
        "expected": len(listed),
        "found": sum(e["found"] for e in listed),
        "placed": sum(e["placed"] for e in listed),
        "named": sum(e["named"] for e in listed),
        "extras": len(extras),
        "duplicates": sum(e["duplicates"] for e in elements),
        "unwanted": sum(e["found"] for e in elements if e["expect"] == "absent"),
        "frame_error_max": max(errors, default=None),
        "tappable": len(tapped),
        "tap_hits": sum(bool(e["tap"] and e["tap"]["hit"]) for e in tapped),
        "false_taps": sum("false-tap" in problems(e) for e in tapped),
        "wrong_targets": sum("wrong-target" in problems(e) for e in tapped),
        "ms": {name: spread(values) for name, values in timing.items() if values},
    }


def spread(values: list[float]) -> dict[str, float]:
    ordered = sorted(values)
    return {"median": round(median(ordered), 1),
            "p95": round(ordered[min(len(ordered) - 1, int(len(ordered) * 0.95))], 1),
            "samples": len(ordered)}
