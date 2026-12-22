#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Scores how completely, how correctly and how fast a tool reads a screen.

  run.py run --device UDID --bin .build/debug/sim-use --output new.json
  run.py compare old.json new.json
  run.py list
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import os
import platform
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

from baseline.compare import compare, differences  # noqa: E402
from baseline.contract import SCHEMA, Adapter  # noqa: E402
from baseline.device import IOSSimulator  # noqa: E402
from baseline.score import element_result, match, problems, summarize, triage  # noqa: E402
from baseline.sim_use import SimUse  # noqa: E402
from baseline.web import WebPage  # noqa: E402

#: How long a touch can take to arrive after the tool returned.
TAP_ARRIVAL = 1.5


def load_adapter(path: str | None) -> type[Adapter]:
    if path is None:
        return SimUse
    spec = importlib.util.spec_from_file_location("baseline_tool", path)
    if spec is None or spec.loader is None:
        raise SystemExit(f"cannot load {path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.Tool


def timed(call, samples: list[float]):
    start = time.perf_counter()
    result = call()
    samples.append((time.perf_counter() - start) * 1000)
    return result


def tap(device, tool: Adapter, read, target: str, samples: list[float], arrivals: list[float]) -> dict:
    def touches() -> list[dict]:
        return [event for event in device.events() if "value" not in event]

    seen = len(touches())
    started = time.time()
    result = timed(lambda: tool.tap(read), samples)
    deadline = time.monotonic() + TAP_ARRIVAL
    while not (events := touches()[seen:]) and time.monotonic() < deadline:
        time.sleep(0.02)
    received = [event.get("id") for event in events]
    hit = received == [target]
    if hit:
        arrivals.append((events[0]["time"] - started) * 1000)
    return {"reported": result.ok, "hit": hit, "received": received, "message": "" if hit else result.message}


def change(how: str, device, tool: Adapter, pending: list, timing: dict[str, list[float]]) -> list:
    """Moves the elements of the scene between the reading and the taps: with
    a tap of the tool ("tap:<id>"), or without a touch ("trigger"). Returns
    the elements that are left to tap."""
    before = device.answers()
    if how == "trigger":
        device.trigger()
    else:
        for item, element in pending:
            if how == f"tap:{item.truth.id}":
                element["tap"] = tap(device, tool, item.read, item.truth.id, timing["tap"], timing["tap_arrival"])
        pending = [(item, element) for item, element in pending if element["tap"] is None]
    device.wait_for_change(before)
    return pending


def fill(device, tool: Adapter, truth, element: dict, text: str, samples: list[float]) -> dict:
    """Enters `text`, and compares it with the value that the field has then."""
    def value() -> str:
        return next((e["value"] for e in reversed(device.events()) if e.get("id") == element["id"] and "value" in e), "")

    # The keyboard can move the page, so the place of the first reading is old.
    found = next((m.read for m in match(truth, tool.read())[0] if m.truth.id == element["id"]), None)
    if found is None:
        return {"reported": False, "expected": text, "value": value(), "message": "not found again"}
    result = timed(lambda: tool.fill(found, text), samples)
    deadline = time.monotonic() + TAP_ARRIVAL
    while value() != text and time.monotonic() < deadline:
        time.sleep(0.02)
    return {"reported": result.ok, "expected": text, "value": value(), "message": result.message}


def run_scene(scene: dict, device, tool: Adapter, reads: int, cold_reads: int) -> dict:
    truth = device.open(scene["screen"])
    timing: dict[str, list[float]] = {"read_cold": [], "read_warm": [], "tap": [], "tap_arrival": [], "fill": []}
    for _ in range(cold_reads):
        tool.reset()
        timed(tool.read, timing["read_cold"])
    reading = tool.read()
    # The clock in the status bar changes too; only the scene counts.
    def content(elements) -> set:
        return {(e.id, e.name, e.frame) for e in elements if truth.area.contains(e.frame.center)}
    first = content(reading)
    unstable = 0
    for _ in range(reads):
        reading = timed(tool.read, timing["read_warm"])
        unstable += content(reading) != first

    matches, extras = match(truth, reading)
    elements = [element_result(item) for item in matches]
    pending = [(item, element) for item, element in zip(matches, elements)
               if item.truth.tappable and item.read is not None and item.truth.expect == "listed"]
    if how := scene.get("before_taps"):
        pending = change(how, device, tool, pending, timing)
    for item, element in pending:
        element["tap"] = tap(device, tool, item.read, item.truth.id, timing["tap"], timing["tap_arrival"])
    for item, element in zip(matches, elements):
        if item.truth.input is not None and item.read is not None:
            element["input"] = fill(device, tool, truth, element, item.truth.input, timing["fill"])
    names = [f"{e.role} {e.name!r} {e.frame.x:g},{e.frame.y:g} {e.frame.width:g}x{e.frame.height:g}" for e in extras]
    area = [truth.area.x, truth.area.y, truth.area.width, truth.area.height]
    return {"id": scene["id"], "screen": list(truth.screen), "area": area, "unit": truth.unit, "elements": elements, "extras": names, "unstable_reads": unstable,
            "timing_ms": {k: [round(v, 1) for v in values] for k, values in timing.items()},
            "summary": summarize(elements, names, timing)}


def report(scene: dict, known: dict[str, dict]) -> bool:
    """Prints one scene. Returns False when it has a problem nobody recorded."""
    s = scene["summary"]
    print(f"\n{scene['id']}")
    print(f"  found {s['found']}/{s['expected']}, placed {s['placed']}, named {s['named']}; "
          f"taps {s['tap_hits']}/{s['tappable']}, false taps {s['false_taps']}, "
          f"wrong targets {s['wrong_targets']}" + (f"; inputs {s['input_hits']}/{s['inputs']}" if s["inputs"] else ""))
    print(f"  extras {s['extras']}, duplicates {s['duplicates']}, unwanted {s['unwanted']}, "
          f"largest frame error {s['frame_error_max']}, unstable reads {scene['unstable_reads']}")
    for name, ms in s["ms"].items():
        print(f"  {name:<12} median {ms['median']:>7} ms, p95 {ms['p95']:>7} ms ({ms['samples']})")
    clean = True
    for element in scene["elements"]:
        new, expected, fixed = triage(problems(element), known.get(element["id"]))
        why = known.get(element["id"], {}).get("why")
        if expected:
            print(f"  known    {element['id']}: {', '.join(expected)} ({why})")
        if fixed:
            print(f"  FIXED    {element['id']}: no longer {', '.join(fixed)}, update scenes.json ({why})")
        if new:
            clean = False
            print(f"  PROBLEM  {element['id']}: {', '.join(new)}")
    for extra in scene["extras"]:
        print(f"  extra    {extra}")
    return clean


def host() -> dict[str, str]:
    model = subprocess.run(["sysctl", "-n", "hw.model"], capture_output=True, text=True).stdout.strip()
    return {"model": model or platform.machine(), "os": platform.mac_ver()[0] or platform.release()}


def command_run(args: argparse.Namespace) -> int:
    scenes = [s for s in load_scenes() if s["platform"] == args.platform and (not args.scene or s["id"] in args.scene)]
    if not scenes:
        raise SystemExit("no scene matches")
    device = IOSSimulator(args.device)
    options = dict(option.split("=", 1) for option in args.tool_option)
    if args.bin:
        options["bin"] = args.bin
    tool = load_adapter(args.tool)(args.device, options)
    result = {
        "schema": SCHEMA, "created": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "tool": {"name": tool.name, "version": tool.version(), "options": options},
        "device": device.describe(), "host": host(), "load_average": round(os.getloadavg()[0], 1), "scenes": [],
    }
    print(f"{tool.name} {result['tool']['version']} on {result['device']}, load {result['load_average']}")
    if not result["device"]["language"].startswith("en"):
        print("note: the device is not in English; its input method can change the text that a tool types")
    clean = True
    try:
        for scene in scenes:
            source = WebPage(device) if scene.get("web") else device
            try:
                outcome = run_scene(scene, source, tool, args.reads, args.cold_reads)
            finally:
                if source is not device:
                    source.close()
            result["scenes"].append(outcome)
            clean = report(outcome, scene["known"] if args.tool is None else {}) and clean
    finally:
        tool.close()
        if args.output:
            Path(args.output).write_text(json.dumps(result, indent=1, ensure_ascii=False) + "\n")
    return 0 if clean else 1


def command_compare(args: argparse.Namespace) -> int:
    old, new = (json.loads(Path(path).read_text()) for path in (args.old, args.new))
    for line in differences(old, new):
        print(f"note: different {line}; its times are not compared")
    worse, better = compare(old, new)
    for line in better:
        print(f"better  {line}")
    for line in worse:
        print(f"WORSE   {line}")
    print(f"{len(worse)} worse, {len(better)} better")
    return 1 if worse else 0


def load_scenes() -> list[dict]:
    return json.loads((HERE / "scenes.json").read_text())


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    run = commands.add_parser("run", help="score a tool on the scenes")
    run.add_argument("--device", required=True, help="simulator UDID")
    run.add_argument("--platform", choices=["ios"], default="ios")
    run.add_argument("--scene", action="append", help="only this scene; repeat for more")
    run.add_argument("--bin", help="the sim-use to test (default: the one on PATH)")
    run.add_argument("--tool", help="Python file with the adapter of another tool")
    run.add_argument("--tool-option", action="append", default=[], metavar="KEY=VALUE")
    run.add_argument("--reads", type=int, default=10, help="warm reads to time")
    run.add_argument("--cold-reads", type=int, default=3)
    run.add_argument("--output", help="write the result here, for compare")
    run.set_defaults(action=command_run)
    diff = commands.add_parser("compare", help="show what changed; exit 1 when something is worse")
    diff.add_argument("old")
    diff.add_argument("new")
    diff.set_defaults(action=command_compare)
    listing = commands.add_parser("list", help="show the scenes")
    listing.set_defaults(action=lambda _: print("\n".join(s["id"] for s in load_scenes())) or 0)
    args = parser.parse_args()
    return args.action(args)


if __name__ == "__main__":
    sys.exit(main())
