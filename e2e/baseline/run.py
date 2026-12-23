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

from baseline.android import AndroidEmulator  # noqa: E402
from baseline.compare import changed_times, compare, differences  # noqa: E402
from baseline.contract import SCHEMA, Adapter, ReadElement, Truth, TruthElement  # noqa: E402
from baseline.device import IOSSimulator  # noqa: E402
from baseline.scenes import known_on, load_scenes, runs_on  # noqa: E402
from baseline.score import SAME_ELEMENT, applicable, element_result, match, problems, summarize, triage, untested_codes  # noqa: E402
from baseline.sim_use import SimUse  # noqa: E402
from baseline.web import WebPage  # noqa: E402

#: How long a touch can take to arrive after the tool returned. A touch that
#: arrives later counts for the next tap, so this is long enough for a busy
#: machine. Only a tap that nothing receives waits this long.
TAP_ARRIVAL = 8
#: The same for the text of a field. Each field has a new scene, so a late text
#: cannot count for the next one.
INPUT_ARRIVAL = 1.5
#: How long the correct text must stay in a field.
VALUE_SETTLES = 0.5


def load_adapter(path: str | None) -> type[Adapter]:
    if path is None:
        return SimUse
    spec = importlib.util.spec_from_file_location("baseline_tool", path)
    if spec is None or spec.loader is None:
        raise SystemExit(f"cannot load {path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.Tool


class Samples(dict):
    """The times of each step in ms, and in `counts` the operations of each
    command in it."""

    def __init__(self):
        super().__init__({"read_cold": [], "read_warm": [], "tap": [], "tap_arrival": [], "fill": []})
        self.counts: dict[str, list[list[dict]]] = {}


def measured(tool: Adapter, call, name: str, samples: Samples):
    tool.take_counts()  # Commands that nobody measures, for example to open the scene again.
    start = time.perf_counter()
    result = call()
    samples.setdefault(name, []).append((time.perf_counter() - start) * 1000)
    if counts := tool.take_counts():
        samples.counts.setdefault(name, []).append(counts)
    return result


def snapshot(reading: list[ReadElement]) -> list[dict]:
    return [{"id": e.id, "name": e.name, "frame": vars(e.frame), "role": e.role} for e in reading]


def transition_problem(old: TruthElement, after: Truth, reading: list[ReadElement]) -> str | None:
    if old.name and any(e.name == old.name and old.overlap(e.frame) >= SAME_ELEMENT for e in reading):
        return "stale-read"
    if not after.elements or any(not m.read or m.read.name != m.truth.name or
                                 m.truth.overlap(m.read.frame) < SAME_ELEMENT for m in match(after, reading)[0]):
        return "missing-after-tap"
    return None


def tap(device, tool: Adapter, read, target: str, timing: Samples,
        *, transition: TruthElement | None = None) -> dict:
    def touches() -> list[dict]:
        return [event for event in device.events() if "value" not in event]

    before = device.answers() if transition is not None else None
    seen = len(touches())
    started = time.time()
    result = measured(tool, lambda: tool.tap(read), "tap", timing)
    # Even one adb round trip here can hide a stale snapshot.
    first, read_error = None, None
    if transition is not None:
        try:
            first = measured(tool, tool.read, "first_read", timing)
        except (RuntimeError, subprocess.TimeoutExpired) as error:
            read_error = str(error)
    deadline = time.monotonic() + TAP_ARRIVAL
    while not (events := touches()[seen:]) and time.monotonic() < deadline:
        time.sleep(0.02)
    received = [event.get("id") for event in events]
    hit = received == [target]
    if hit and getattr(device, "platform", None) != "android":
        timing["tap_arrival"].append((events[0]["time"] - started) * 1000)
    outcome = {"reported": result.ok, "hit": hit, "received": received, "ref": result.ref,
               "message": result.message if not hit or transition is not None else ""}
    if read_error is not None:
        outcome.update(read_problem="read-failed", read_error=read_error)
    if first is None or transition is None:
        return outcome
    outcome["first_read"] = snapshot(first)
    if not hit:
        return outcome
    after = device.wait_for_change(before)
    if not after:
        outcome["read_problem"] = "no-transition"
        return outcome
    if problem := transition_problem(transition, after, first):
        outcome["read_problem"] = problem

    # Never replace the scored read. Check only whether an empty snapshot was temporary.
    if not first:
        try:
            recovery = measured(tool, tool.read, "recovery_read", timing)
        except (RuntimeError, subprocess.TimeoutExpired) as error:
            outcome["recovery_error"] = str(error)
        else:
            outcome["recovery_read"] = snapshot(recovery)
            if transition_problem(transition, after, recovery) is None:
                outcome["read_problem"] = "empty-after-tap"
    return outcome


def tap_after_change(how: str, scene: dict, device, tool: Adapter, elements: list[dict], timing: Samples) -> None:
    """Taps each element with a reference from before the scene changed. The
    change is a tap of the tool ("tap:<id>") or comes without one ("trigger").
    Each element gets a new scene and a new reading, because the tool can drop
    its references at its own first tap."""
    control = how.removeprefix("tap:") if how.startswith("tap:") else None
    for element in sorted(elements, key=lambda e: e["id"] != control):
        found = fresh_reading(scene, device, tool)
        before = device.answers()
        if control is None:
            device.trigger()
        else:
            first = tap_found(device, tool, found, control, timing)
            if element["id"] == control:
                element["tap"] = first
                continue
            if not first["hit"]:
                element["untested"] = first  # Shows if that tap was refused or went elsewhere.
                continue
        device.wait_for_change(before)
        element["tap"] = tap_found(device, tool, found, element["id"], timing)


def tap_found(device, tool: Adapter, found: dict, target: str, timing: Samples,
              *, transition: TruthElement | None = None) -> dict:
    if (read := found.get(target)) is None:
        return {"reported": False, "hit": False, "received": [], "ref": "", "message": "not in this reading"}
    return tap(device, tool, read, target, timing, transition=transition)


def fresh_reading(scene: dict, device, tool: Adapter) -> dict:
    """Opens the scene again. Returns what the tool reads now for each element."""
    return {m.truth.id: m.read for m in match(device.open(scene["screen"]), tool.read())[0]}


def fill(device, tool: Adapter, read, element, timing: Samples) -> dict:
    """Enters the text of `element` in a field of a new scene, and compares it
    with the value that the field has when it stops changing."""
    if read is None:
        return {"reported": False, "expected": element.input, "value": "", "message": "not in this reading"}

    def value() -> str:
        # Two events can arrive in the wrong order, so the app numbers them.
        values = [(e.get("seq", n), e["value"]) for n, e in enumerate(device.events())
                  if e.get("id") == element.id and "value" in e]
        return max(values)[1] if values else ""

    result = measured(tool, lambda: tool.fill(read, element.input), "fill", timing)
    since = time.monotonic()
    arrival, last = since + INPUT_ARRIVAL, value()
    # The expected text has to stay, also when it arrives at the last moment.
    while time.monotonic() < (since + VALUE_SETTLES if last == element.input else arrival):
        time.sleep(0.02)
        if (current := value()) != last:
            last, since = current, time.monotonic()
    return {"reported": result.ok, "expected": element.input, "value": last, "message": result.message}


def run_scene(scene: dict, device, tool: Adapter, reads: int, cold_reads: int, *, typing: bool = True) -> dict:
    """`typing` is False when the input method of the device changes the text
    of key presses. Fields with an ASCII text are then not filled."""
    android = scene.get("platform") == "android"
    orientation = scene.get("orientation", "portrait")
    if not android:
        device.turn(orientation)
        if scene.get("software_keyboard"):
            device.allow_software_keyboard()
    truth = device.open(scene["screen"])
    if android:
        # Android scenes keep the rotation that the caller set.
        orientation = "landscape" if truth.screen[0] > truth.screen[1] else "portrait"
    timing = Samples()
    for _ in range(cold_reads):
        tool.reset()
        measured(tool, tool.read, "read_cold", timing)
    reading = tool.read()
    # The clock in the status bar changes too; only the scene counts.
    def content(elements) -> set:
        return {(e.id, e.name, e.frame) for e in elements if truth.area.contains(e.frame.center)}
    first = content(reading)
    unstable = 0
    for _ in range(reads):
        reading = measured(tool, tool.read, "read_warm", timing)
        unstable += content(reading) != first

    matches, extras = match(truth, reading)
    elements = [element_result(item) for item in matches]
    pending = [(item, element) for item, element in zip(matches, elements)
               if item.truth.tappable and item.read is not None and item.truth.expect == "listed"]
    if how := scene.get("before_taps"):
        tap_after_change(how, scene, device, tool, [element for _, element in pending], timing)
    else:
        for item, element in pending:
            # The keyboard of the field before can move the page.
            reopen = scene.get("reopen") or item.truth.input is not None
            found = fresh_reading(scene, device, tool) if reopen else {item.truth.id: item.read}
            transition = item.truth if scene.get("read_after_tap") == item.truth.id else None
            element["tap"] = tap_found(device, tool, found, item.truth.id, timing, transition=transition)
            if item.truth.input is not None:
                element["tap"]["field_found"] = found.get(item.truth.id) is not None
        for item, element in zip(matches, elements):
            if item.truth.input is None:
                continue
            element["input_skipped"] = item.truth.input.isascii() and not typing
            if item.read is not None and not element["input_skipped"]:
                found = fresh_reading(scene, device, tool)
                field = found.get(item.truth.id)
                element["input"] = fill(device, tool, field, item.truth, timing)
                element["input"]["field_found"] = field is not None
    names = [f"{e.role} {e.name!r} {e.frame.x:g},{e.frame.y:g} {e.frame.width:g}x{e.frame.height:g}" for e in extras]
    area = [truth.area.x, truth.area.y, truth.area.width, truth.area.height]
    return {"id": scene["id"], "orientation": orientation, "screen": list(truth.screen),
            "area": area, "unit": truth.unit, "elements": elements, "extras": names, "unstable_reads": unstable,
            "timing_ms": {k: [round(v, 1) for v in values] for k, values in timing.items()},
            "counts": timing.counts, "summary": summarize(elements, names, timing, timing.counts)}


def describe_counts(counts: dict) -> str:
    parts = [f"{part}: " + (", ".join(f"{value:g} {name}" for name, value in counts[part].items() if value) or "nothing")
             for part in ("action", "settle") if part in counts]
    ends = ", ".join(f"{times}x {end}" for end, times in counts["settle_ends"].items())
    return "; ".join(parts) + (f" ({ends})" if ends else "")


def report(scene: dict, known: dict[str, dict]) -> bool:
    """Prints one scene. Returns False when it has a problem nobody recorded."""
    s = scene["summary"]
    print(f"\n{scene['id']}")
    print(f"  found {s['found']}/{s['expected']}, placed {s['placed']}, named {s['named']}; "
          f"taps {s['tap_hits']}/{s['tappable']}, false taps {s['false_taps']}, "
          f"wrong targets {s['wrong_targets']}" + (f"; inputs {s['input_hits']}/{s['inputs']}" if s["inputs"] else ""))
    print(f"  extras {s['extras']}, duplicates {s['duplicates']}, unwanted {s['unwanted']}, "
          f"largest frame error {s['frame_error_max']}, unstable reads {scene['unstable_reads']}")
    if s["optional"]:
        print(f"  not scored: found {s['optional_found']}/{s['optional']} optional elements")
    for name, ms in s["ms"].items():
        print(f"  {name:<12} median {ms['median']:>7} ms, p95 {ms['p95']:>7} ms ({ms['samples']})")
    for name, counts in s["counts"].items():
        print(f"  {name:<12} {describe_counts(counts)}")
    clean = True
    for element in scene["elements"]:
        entry = applicable(known.get(element["id"]), element)
        new, expected, fixed = triage(problems(element), entry, untested_codes(element))
        why = (entry or {}).get("why")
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


def types_exactly(platform_name: str, language: str) -> bool:
    """False when an input method can change the text that a tool types. On iOS
    typing presses keys. On Android sim-use sets the text of the field."""
    return platform_name != "ios" or language.startswith("en")


def host() -> dict[str, str]:
    model = subprocess.run(["sysctl", "-n", "hw.model"], capture_output=True, text=True).stdout.strip()
    return {"model": model or platform.machine(), "os": platform.mac_ver()[0] or platform.release()}


def command_run(args: argparse.Namespace) -> int:
    scenes = [s for s in load_scenes() if s["platform"] == args.platform and (not args.scene or s["id"] in args.scene)]
    if not scenes:
        raise SystemExit("no scene matches")
    if args.platform == "android":
        device = AndroidEmulator(args.device)
    else:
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
    typing = types_exactly(args.platform, about["language"])
    if not typing:
        print("note: the device is not in English, so its input method can change typed text; "
              "fields with an ASCII text are skipped")
    clean = True
    try:
        for scene in scenes:
            source = WebPage(device, scene["web"]) if "web" in scene else device
            try:
                outcome = run_scene(scene, source, tool, args.reads, args.cold_reads, typing=typing)
            finally:
                if source is not device:
                    source.close()
            result["scenes"].append(outcome)
            clean = report(outcome, known_on(scene, about) if args.tool is None else {}) and clean
    finally:
        tool.close()
        if args.output:
            Path(args.output).write_text(json.dumps(result, indent=1, ensure_ascii=False) + "\n")
        if args.platform == "ios":
            device.turn("portrait")
    return 0 if clean else 1


def command_compare(args: argparse.Namespace) -> int:
    old, new = (json.loads(Path(path).read_text()) for path in (args.old, args.new))
    for line in differences(old, new):
        print(f"note: different {line}; its times are not compared")
    worse, better = compare(old, new)
    for line in changed_times(old, new):
        print(f"time    {line}")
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
    run.add_argument("--device", required=True, help="simulator UDID or emulator serial")
    run.add_argument("--platform", choices=["ios", "android"], default="ios")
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
