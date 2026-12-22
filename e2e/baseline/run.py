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
from baseline.scenes import known_on, load_scenes, runs_on  # noqa: E402
from baseline.score import element_result, match, problems, summarize, triage  # noqa: E402
from baseline.sim_use import SimUse  # noqa: E402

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
    seen = len(device.events())
    started = time.time()
    result = timed(lambda: tool.tap(read), samples)
    deadline = time.monotonic() + TAP_ARRIVAL
    while not (events := device.events()[seen:]) and time.monotonic() < deadline:
        time.sleep(0.02)
    received = [event.get("id") for event in events]
    hit = received == [target]
    if hit:
        arrivals.append((events[0]["time"] - started) * 1000)
    return {"reported": result.ok, "hit": hit, "received": received, "message": "" if hit else result.message}


def tap_found(device, tool: Adapter, found: dict, target: str, timing: dict[str, list[float]]) -> dict:
    if (read := found.get(target)) is None:
        return {"reported": False, "hit": False, "received": [], "message": "not in this reading"}
    return tap(device, tool, read, target, timing["tap"], timing["tap_arrival"])


def fresh_reading(scene: dict, device, tool: Adapter) -> dict:
    """Opens the scene again. Returns what the tool reads now for each element."""
    return {m.truth.id: m.read for m in match(device.open(scene["screen"]), tool.read())[0]}


def run_scene(scene: dict, device, tool: Adapter, reads: int, cold_reads: int) -> dict:
    device.turn(scene.get("orientation", "portrait"))
    truth = device.open(scene["screen"])
    timing: dict[str, list[float]] = {"read_cold": [], "read_warm": [], "tap": [], "tap_arrival": []}
    for _ in range(cold_reads):
        tool.reset()
        timed(tool.read, timing["read_cold"])
    reading = tool.read()
    first = {(e.id, e.name, e.frame) for e in reading}
    unstable = 0
    for _ in range(reads):
        reading = timed(tool.read, timing["read_warm"])
        unstable += {(e.id, e.name, e.frame) for e in reading} != first

    matches, extras = match(truth, reading)
    elements = [element_result(item) for item in matches]
    for item, element in zip(matches, elements):
        if item.truth.tappable and item.read is not None and item.truth.expect == "listed":
            found = fresh_reading(scene, device, tool) if scene.get("reopen") else {item.truth.id: item.read}
            element["tap"] = tap_found(device, tool, found, item.truth.id, timing)
    names = [f"{e.role} {e.name!r} {e.frame.x:g},{e.frame.y:g} {e.frame.width:g}x{e.frame.height:g}" for e in extras]
    area = [truth.area.x, truth.area.y, truth.area.width, truth.area.height]
    return {"id": scene["id"], "orientation": scene.get("orientation", "portrait"), "screen": list(truth.screen),
            "area": area, "unit": truth.unit, "elements": elements, "extras": names, "unstable_reads": unstable,
            "timing_ms": {k: [round(v, 1) for v in values] for k, values in timing.items()},
            "summary": summarize(elements, names, timing)}


def report(scene: dict, known: dict[str, dict]) -> bool:
    """Prints one scene. Returns False when it has a problem nobody recorded."""
    s = scene["summary"]
    print(f"\n{scene['id']}")
    print(f"  found {s['found']}/{s['expected']}, placed {s['placed']}, named {s['named']}; "
          f"taps {s['tap_hits']}/{s['tappable']}, false taps {s['false_taps']}, "
          f"wrong targets {s['wrong_targets']}")
    print(f"  extras {s['extras']}, duplicates {s['duplicates']}, unwanted {s['unwanted']}, "
          f"largest frame error {s['frame_error_max']}, unstable reads {scene['unstable_reads']}")
    if s["optional"]:
        print(f"  not scored: found {s['optional_found']}/{s['optional']} optional elements")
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
    for extra in scene["extras"][:10]:
        print(f"  extra    {extra}")
    if len(scene["extras"]) > 10:
        print(f"  extra    and {len(scene['extras']) - 10} more, see --output")
    return clean


def host() -> dict[str, str]:
    model = subprocess.run(["sysctl", "-n", "hw.model"], capture_output=True, text=True).stdout.strip()
    return {"model": model or platform.machine(), "os": platform.mac_ver()[0] or platform.release()}


def command_run(args: argparse.Namespace) -> int:
    scenes = [s for s in load_scenes() if s["platform"] == args.platform and (not args.scene or s["id"] in args.scene)]
    if not scenes:
        raise SystemExit("no scene matches")
    device = IOSSimulator(args.device, sim_use=args.bin or "sim-use")
    about = device.describe()
    skipped = [s for s in scenes if not runs_on(s, about)]
    scenes = [s for s in scenes if s not in skipped]
    for scene in skipped:
        print(f"skip {scene['id']}: only for {', '.join(scene['devices'])}, this is {about['type']}")
    if not scenes:
        raise SystemExit("no scene is for this device")
    options = dict(option.split("=", 1) for option in args.tool_option)
    if args.bin:
        options["bin"] = args.bin
    tool = load_adapter(args.tool)(args.device, options)
    result = {
        "schema": SCHEMA, "created": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "tool": {"name": tool.name, "version": tool.version(), "options": options},
        "device": about, "host": host(), "load_average": round(os.getloadavg()[0], 1), "scenes": [],
    }
    print(f"{tool.name} {result['tool']['version']} on {result['device']}, load {result['load_average']}")
    clean = True
    try:
        for scene in scenes:
            outcome = run_scene(scene, device, tool, args.reads, args.cold_reads)
            result["scenes"].append(outcome)
            clean = report(outcome, known_on(scene, about) if args.tool is None else {}) and clean
    finally:
        tool.close()
        if args.output:
            Path(args.output).write_text(json.dumps(result, indent=1, ensure_ascii=False) + "\n")
        device.turn("portrait")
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
