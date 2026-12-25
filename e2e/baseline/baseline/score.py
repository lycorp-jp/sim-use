# SPDX-License-Identifier: Apache-2.0
"""Compares what a tool read with what the scene shows."""

from __future__ import annotations

from dataclasses import dataclass, field
from statistics import median

from .contract import ReadElement, Truth, TruthElement

#: Two frames that share less than this are not the same element.
SAME_ELEMENT = 0.5
#: The problems that only filling a field can show.
INPUT_PROBLEMS = frozenset({"wrong-text", "input-failed", "missing-before-input"})


@dataclass
class Match:
    truth: TruthElement
    read: ReadElement | None = None
    #: More readings of the same place, for example a wrapper of the element.
    duplicates: list[ReadElement] = field(default_factory=list)


def match(truth: Truth, reading: list[ReadElement]) -> tuple[list[Match], list[ReadElement]]:
    """Pairs each true element with at most one reading, the best pairs first.

    An id of the scene decides alone. Without one the frames must overlap,
    because a tool that reports the right name in the wrong place sends the
    tap there. Also returns the readings in the scene's area that belong to
    no element."""
    ids = {element.id for element in truth.elements}
    candidates = []
    for t, element in enumerate(truth.elements):
        for r, read in enumerate(reading):
            overlap = element.overlap(read.frame)
            same_id = read.id == element.id
            if same_id or (read.id not in ids and overlap >= SAME_ELEMENT and not covered(truth, element, read)):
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
        same = [m for m in matches if m.truth.id == read.id] or [
            m for m in matches
            if m.truth.overlap(read.frame) >= SAME_ELEMENT and not covered(truth, m.truth, read)]
        if same:
            same[0].duplicates.append(read)
        elif not any(read.frame.contains(e.frame.center) for e in truth.elements):
            # A reading around other elements is their container, not an error.
            extras.append(read)
    return matches, extras


def covered(truth: Truth, element: TruthElement, read: ReadElement) -> bool:
    """True when `element` is hidden and something in front of it explains the
    reading as well: a listed element, or a part of the system such as a key of
    the keyboard. A place alone does not show that a tool saw the layer behind;
    the name of that layer does."""
    if element.expect != "absent":
        return False
    if read.name and read.name != element.name:
        return True
    front = [e for e in truth.elements if e.expect == "listed" and e.overlap(read.frame) >= SAME_ELEMENT]
    return bool(front) and (read.name != element.name or any(e.name == read.name for e in front))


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
        "input": None,
        "input_skipped": False,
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
    if element.get("untested"):
        found.append("untested")
    if (tap := element["tap"]) and not tap["hit"]:
        # A touch on the background has no id, so no element received it.
        if tap.get("field_found") is False:
            found.append("missing-before-tap")
        elif any(tap["received"]):
            found.append("wrong-target")
        else:
            # The tool must not report an action that did not happen.
            found.append("false-tap" if tap["reported"] else "tap-failed")
    if tap and tap.get("read_problem"):
        found.append(tap["read_problem"])
    if (entry := element.get("input")) and entry["value"] != entry["expected"]:
        if entry.get("field_found") is False:
            found.append("missing-before-input")
        else:
            found.append("wrong-text" if entry["reported"] else "input-failed")
    return found


def untested_codes(element: dict) -> frozenset[str]:
    """The codes that say nothing about this element when they are absent,
    because the runner did not test for them."""
    return INPUT_PROBLEMS if element.get("input_skipped") else frozenset()


def applicable(known: dict | None, element: dict) -> dict | None:
    """Restrict known problems to the matching reference and input error."""
    if known is None or ("ref" in known and known["ref"] != (element["tap"] or {}).get("ref")):
        return None
    # A different command failure must not hide behind a known input failure.
    entry = element.get("input")
    if (entry and not entry["reported"] and "input_error" in known
            and known["input_error"] not in entry.get("message", "")):
        return {**known, "problems": [code for code in known["problems"] if code != "input-failed"]}
    return known


def triage(codes: list[str], known: dict | None, unknown: frozenset[str] = frozenset()) -> tuple[list[str], list[str], list[str]]:
    """Splits the problems of an element into (new, known, no longer there).
    An entry in scenes.json covers only the codes that it names. The codes of
    a `sometimes` entry and the `unknown` codes can be absent without being fixed."""
    expected = known["problems"] if known else []
    sometimes = known is not None and known.get("sometimes", False)
    return ([c for c in codes if c not in expected], [c for c in codes if c in expected],
            [c for c in expected if c not in codes and c not in unknown and not sometimes])


def summarize(elements: list[dict], extras: list[str], timing: dict[str, list[float]],
              counts: dict[str, list[list[dict]]] | None = None) -> dict:
    listed = [e for e in elements if e["expect"] == "listed"]
    tapped = [e for e in listed if e["tappable"]]
    optional = [e for e in elements if e["expect"] == "optional"]
    errors = [e["frame_error"] for e in listed if e["found"]]
    return {
        "expected": len(listed),
        "found": sum(e["found"] for e in listed),
        "placed": sum(e["placed"] for e in listed),
        "named": sum(e["named"] for e in listed),
        "extras": len(extras),
        "duplicates": sum(e["duplicates"] for e in elements),
        "unwanted": sum(e["found"] for e in elements if e["expect"] == "absent"),
        "optional": len(optional),
        "optional_found": sum(e["found"] for e in optional),
        "frame_error_max": max(errors, default=None),
        "tappable": len(tapped),
        "tap_hits": sum(bool(e["tap"] and e["tap"]["hit"]) for e in tapped),
        "false_taps": sum("false-tap" in problems(e) for e in tapped),
        "wrong_targets": sum("wrong-target" in problems(e) for e in tapped),
        "inputs": sum(e["input"] is not None for e in listed),
        "input_hits": sum(bool(e["input"]) and e["input"]["value"] == e["input"]["expected"] for e in listed),
        "ms": {name: spread(values) for name, values in timing.items() if values},
        "counts": {name: average_counts(values) for name, values in (counts or {}).items() if values},
    }


def average_counts(samples: list[list[dict]]) -> dict:
    """The mean operations of one sample. A sample can have several commands,
    for example the tap and the typing of one input. The mean also shows a
    change in only one of the samples."""
    total: dict = {}
    ends: dict[str, int] = {}
    for report in (command for sample in samples for command in sample):
        for part in ("action", "settle"):
            if part in report:
                sums = total.setdefault(part, {})
                for name, value in report[part].items():
                    sums[name] = sums.get(name, 0) + value
        if end := report.get("settleEnd"):
            ends[end] = ends.get(end, 0) + 1
    result = {part: {name: round(value / len(samples), 2) for name, value in sums.items()}
              for part, sums in total.items()}
    return {**result, "settle_ends": ends, "samples": len(samples)}


def spread(values: list[float]) -> dict[str, float]:
    ordered = sorted(values)
    return {"median": round(median(ordered), 1),
            "p95": round(ordered[min(len(ordered) - 1, int(len(ordered) * 0.95))], 1),
            "samples": len(ordered)}
