# SPDX-License-Identifier: Apache-2.0
"""Finds what changed between two result files."""

from __future__ import annotations

from .score import problems, untested_codes

#: A median must grow by this factor, and also pass the old p95, to be shown
#: as slower. Smaller changes are in the noise of a simulator.
SLOWER = 1.2
#: The search on a web page can need one query more or less for the same
#: screen, for example 121 and 122.
NOISE = 0.02
#: The conditions of a whole run.
MACHINE = ("host", "device")


def compare(old: dict, new: dict) -> tuple[list[str], list[str]]:
    """Returns (worse, better), one line for each change. The operations
    count and the times do not, see `changed_times`."""
    worse: list[str] = []
    better: list[str] = []
    before = {scene["id"]: scene for scene in old["scenes"]}
    after = {scene["id"]: scene for scene in new["scenes"]}
    for scene_id in before.keys() - after.keys():
        worse.append(f"{scene_id}: not in the new result")
    for scene_id in sorted(before.keys() & after.keys()):
        a, b = before[scene_id], after[scene_id]
        olds = {element["id"]: element for element in a["elements"]}
        news = {element["id"]: element for element in b["elements"]}
        for element_id in olds.keys() ^ news.keys():
            worse.append(f"{scene_id}/{element_id}: only in one result, so the scenes differ")
        for element_id in sorted(olds.keys() & news.keys()):
            was, now = set(problems(olds[element_id])), set(problems(news[element_id]))
            unknown = untested_codes(olds[element_id]) | untested_codes(news[element_id])
            if gone := was - now - unknown:
                better.append(f"{scene_id}/{element_id}: no longer {', '.join(sorted(gone))}")
            if added := now - was - unknown:
                worse.append(f"{scene_id}/{element_id}: {', '.join(sorted(added))}")
        for key in ("extras", "duplicates"):
            x, y = a["summary"][key], b["summary"][key]
            if x != y:
                (worse if y > x else better).append(f"{scene_id}: {key} {x} -> {y}")
        if screen(a) != screen(b):
            continue
        for name in sorted(counts_of(a).keys() & counts_of(b).keys()):
            for operation, m, n, times in changed_operations(counts_of(a)[name], counts_of(b)[name]):
                (worse if n > m else better).append(f"{scene_id}: {name} {operation} {m:g} -> {n:g} in {times} command{'s' * (times > 1)}")
    return worse, better


def counts_of(scene: dict) -> dict[str, list[list[dict]]]:
    """Empty for a tool without counts and for a result from before them."""
    return scene.get("counts", {})


def changed_operations(old: list[list[dict]], new: list[list[dict]]) -> list[tuple[str, float, float, int]]:
    """(operation, old total, new total, number of commands) for the commands
    that need more, and again for those that need less, so that one cannot hide
    the other. Compares command by command, so another number of commands says
    nothing. A command that polls depends on the speed of the machine."""
    if len(old) != len(new):
        return []
    pairs = [(x["action"], y["action"])
             for before, after in zip(old, new) if len(before) == len(after)
             for x, y in zip(before, after)
             if not x["action"].get("polls") and not y["action"].get("polls")]
    changes = []
    for operation in sorted({key for pair in pairs for part in pair for key in part}):
        values = [(x.get(operation, 0), y.get(operation, 0)) for x, y in pairs]
        changed = [(m, n) for m, n in values if abs(n - m) > m * NOISE]
        for some in ([v for v in changed if v[1] > v[0]], [v for v in changed if v[1] < v[0]]):
            if some:
                changes.append((operation, sum(m for m, _ in some), sum(n for _, n in some), len(some)))
    return changes


def changed_times(old: dict, new: dict) -> list[str]:
    """For information: a time also depends on the load of the machine."""
    if any(old[key] != new[key] for key in MACHINE):
        return []
    lines = []
    after = {scene["id"]: scene for scene in new["scenes"]}
    for a in old["scenes"]:
        b = after.get(a["id"])
        if b is None or screen(a) != screen(b):
            continue
        for name in sorted(a["summary"]["ms"].keys() & b["summary"]["ms"].keys()):
            x, y = a["summary"]["ms"][name], b["summary"]["ms"][name]
            slower = y["median"] > x["median"] * SLOWER and y["median"] > x["p95"]
            faster = x["median"] > y["median"] * SLOWER and x["median"] > y["p95"]
            if slower or faster:
                lines.append(f"{a['id']}: {name} {x['median']} -> {y['median']} ms")
    return lines


def differences(old: dict, new: dict) -> list[str]:
    """Conditions that make the times of two results not comparable."""
    lines = [f"{key}: {old[key]} / {new[key]}" for key in MACHINE if old[key] != new[key]]
    after = {scene["id"]: scene for scene in new["scenes"]}
    for a in old["scenes"]:
        b = after.get(a["id"])
        if b and screen(a) != screen(b):
            lines.append(f"screen of {a['id']}: {screen(a)} / {screen(b)}")
    return lines


def screen(scene: dict) -> dict:
    """The part of the conditions that a rotation or a window size changes."""
    return {"orientation": scene.get("orientation", "portrait"), **{key: scene[key] for key in ("screen", "area", "unit")}}
