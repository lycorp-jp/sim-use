# SPDX-License-Identifier: Apache-2.0
"""Finds what changed between two result files."""

from __future__ import annotations

from .score import problems, untested_codes

#: A median must grow by this factor, and also pass the old p95, to count as
#: slower. Smaller changes are in the noise of a simulator.
SLOWER = 1.2
#: The conditions of a whole run.
MACHINE = ("host", "device")


def compare(old: dict, new: dict) -> tuple[list[str], list[str]]:
    """Returns (worse, better), one line for each change. Compares times only
    when the conditions were the same."""
    same_machine = all(old[key] == new[key] for key in MACHINE)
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
        if not same_machine or screen(a) != screen(b):
            continue
        for name in sorted(a["summary"]["ms"].keys() & b["summary"]["ms"].keys()):
            x, y = a["summary"]["ms"][name], b["summary"]["ms"][name]
            line = f"{scene_id}: {name} {x['median']} -> {y['median']} ms"
            if y["median"] > x["median"] * SLOWER and y["median"] > x["p95"]:
                worse.append(line)
            elif x["median"] > y["median"] * SLOWER and x["median"] > y["p95"]:
                better.append(line)
    return worse, better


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
