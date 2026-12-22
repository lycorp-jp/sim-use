# SPDX-License-Identifier: Apache-2.0
"""Unit tests of the scorer; they need no device. `make test` runs them."""

from __future__ import annotations

import copy
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from baseline.compare import compare, differences  # noqa: E402
from baseline.contract import Adapter, Frame, ReadElement, TapResult, Truth, TruthElement  # noqa: E402
from baseline.rotate import RotationError, rotate  # noqa: E402
from baseline.scenes import known_on, load_scenes, runs_on  # noqa: E402
from baseline.score import element_result, match, problems, summarize, triage  # noqa: E402
import run  # noqa: E402

#: No touch of these tests arrives late.
run.TAP_ARRIVAL = 0.02

AREA = Frame(0, 0, 400, 800)


def truth(*elements: TruthElement) -> Truth:
    return Truth(scene="s", unit="pt", screen=(400, 800), area=AREA, elements=elements)


def icon(id: str = "a", x: float = 10, size: float = 12, **more) -> TruthElement:
    return TruthElement(id=id, name=id.upper(), role="button", frame=Frame(x, 10, size, size), **more)


class MatchTests(unittest.TestCase):
    def test_the_frame_identifies_an_element_without_id(self):
        [found], extras = match(truth(icon()), [ReadElement("A", Frame(10, 10, 12, 12))])
        self.assertEqual(problems(element_result(found)), [])
        self.assertEqual(extras, [])

    def test_the_right_name_in_the_wrong_place_is_missing(self):
        [found], extras = match(truth(icon()), [ReadElement("A", Frame(200, 10, 12, 12))])
        self.assertEqual(problems(element_result(found)), ["missing"])
        self.assertEqual(len(extras), 1)

    def test_the_right_id_in_the_wrong_place_is_misplaced(self):
        [found], _ = match(truth(icon()), [ReadElement("A", Frame(200, 10, 12, 12), id="a")])
        self.assertEqual(problems(element_result(found)), ["misplaced"])

    def test_a_wrapper_with_the_same_frame_is_a_duplicate(self):
        reading = [ReadElement("", Frame(10, 10, 12, 12), role="Group"), ReadElement("A", Frame(10, 10, 12, 12))]
        [found], extras = match(truth(icon()), reading)
        self.assertEqual(found.read.name, "A")
        self.assertEqual((len(found.duplicates), extras), (1, []))

    def test_a_container_and_an_element_outside_the_area_are_no_extras(self):
        reading = [ReadElement("", Frame(0, 0, 300, 100)), ReadElement("Back", Frame(0, 900, 40, 40))]
        self.assertEqual(match(truth(icon()), reading)[1], [])

    def test_a_tool_can_report_the_drawn_part_or_the_touch_area(self):
        button = icon(size=44, visible=Frame(26, 26, 12, 12))
        for frame in (Frame(10, 10, 44, 44), Frame(26, 26, 12, 12)):
            [found], extras = match(truth(button), [ReadElement("A", frame)])
            self.assertEqual((problems(element_result(found)), extras), ([], []))
            self.assertEqual(element_result(found)["frame_error"], 0)

    def test_one_reading_does_not_count_for_two_elements(self):
        pair = truth(icon("a", 10), icon("b", 12))
        found = [m for m in match(pair, [ReadElement("B", Frame(12, 10, 12, 12))])[0] if m.read]
        self.assertEqual([m.truth.id for m in found], ["b"])

    def test_a_second_reading_of_the_front_layer_is_not_the_hidden_one(self):
        layers = truth(icon("back", expect="absent"), icon("front"))
        for id in ("front", ""):
            front = ReadElement("FRONT", Frame(10, 10, 12, 12), id=id)
            (back, found), extras = match(layers, [front, front])
            self.assertEqual(problems(element_result(back)), [])
            self.assertEqual((len(back.duplicates), len(found.duplicates), extras), (0, 1, []))

    def test_a_hidden_layer_is_recognized_by_its_id_or_its_name(self):
        layers = truth(icon("back", expect="absent"), icon("front"))
        for id in ("back", ""):
            back = match(layers, [ReadElement("FRONT", Frame(10, 10, 12, 12)),
                                  ReadElement("BACK", Frame(10, 10, 12, 12), id=id)])[0][0]
            self.assertEqual(problems(element_result(back)), ["unwanted"])


class ProblemTests(unittest.TestCase):
    def result(self, **more) -> dict:
        element = icon(tappable=True, **more)
        [found], _ = match(truth(element), [ReadElement("A", element.frame)])
        return element_result(found)

    def test_a_tap_that_only_the_tool_saw_is_a_false_tap(self):
        element = self.result()
        element["tap"] = {"reported": True, "hit": False, "received": []}
        self.assertEqual(problems(element), ["false-tap"])
        element["tap"] = {"reported": False, "hit": False, "received": []}
        self.assertEqual(problems(element), ["tap-failed"])

    def test_a_tap_on_another_element_is_a_wrong_target(self):
        element = self.result()
        element["tap"] = {"reported": True, "hit": False, "received": ["b"]}
        self.assertEqual(problems(element), ["wrong-target"])

    def test_a_tap_on_the_background_reached_no_element(self):
        element = self.result()
        for reported, code in ((True, "false-tap"), (False, "tap-failed")):
            element["tap"] = {"reported": reported, "hit": False, "received": [None]}
            self.assertEqual(problems(element), [code])
        element["tap"] = {"reported": True, "hit": False, "received": [None, "b"]}
        self.assertEqual(problems(element), ["wrong-target"])

    def test_a_known_problem_covers_only_its_codes(self):
        known = {"problems": ["missing"], "why": "#1"}
        self.assertEqual(triage(["missing"], known), ([], ["missing"], []))
        self.assertEqual(triage([], known), ([], [], ["missing"]))
        self.assertEqual(triage(["wrong-target"], known), (["wrong-target"], [], ["missing"]))
        self.assertEqual(triage(["missing"], None), (["missing"], [], []))

    def test_a_problem_that_occurs_sometimes_is_not_fixed_when_it_is_absent(self):
        known = {"problems": ["false-tap"], "why": "limit", "sometimes": True}
        self.assertEqual(triage([], known), ([], [], []))
        self.assertEqual(triage(["false-tap"], known), ([], ["false-tap"], []))
        self.assertEqual(triage(["missing"], known), (["missing"], [], []))

    def test_expectations(self):
        self.assertEqual(problems(self.result(expect="absent")), ["unwanted"])
        self.assertEqual(problems(self.result(expect="optional")), [])


class CompareTests(unittest.TestCase):
    def setUp(self):
        [found], _ = match(truth(icon()), [ReadElement("A", Frame(10, 10, 12, 12))])
        elements = [element_result(found)]
        summary = summarize(elements, [], {"read_warm": [100, 101, 110]})
        self.old = {"host": "h", "device": "d", "scenes": [{
            "id": "s", "orientation": "portrait", "screen": [400, 800], "area": [0, 0, 400, 800], "unit": "pt", "elements": elements, "summary": summary}]}
        self.new = copy.deepcopy(self.old)

    def test_equal_results(self):
        self.assertEqual(compare(self.old, self.new), ([], []))

    def test_a_lost_element_is_worse_and_the_reverse_is_better(self):
        self.new["scenes"][0]["elements"][0]["found"] = False
        self.assertEqual(compare(self.old, self.new), (["s/a: missing"], []))
        self.assertEqual(compare(self.new, self.old), ([], ["s/a: no longer missing"]))

    def test_time(self):
        self.new["scenes"][0]["summary"]["ms"]["read_warm"]["median"] = 115
        self.assertEqual(compare(self.old, self.new), ([], []))
        self.new["scenes"][0]["summary"]["ms"]["read_warm"]["median"] = 150
        self.assertEqual(len(compare(self.old, self.new)[0]), 1)

    def test_times_need_the_same_machine_device_and_screen(self):
        self.new["scenes"][0]["summary"]["ms"]["read_warm"]["median"] = 250
        self.new["scenes"][0]["elements"][0]["found"] = False
        for change in ({"host": "x"}, {"device": "x"},
                       {"scenes": [{**self.new["scenes"][0], "screen": [800, 400]}]}):
            new = {**self.new, **change}
            self.assertEqual(compare(self.old, new)[0], ["s/a: missing"])
            self.assertEqual(len(differences(self.old, new)), 1)

    def test_a_scene_that_was_not_run_is_worse(self):
        self.assertEqual(len(compare(self.old, {**self.old, "scenes": []})[0]), 1)


class FileTests(unittest.TestCase):
    def test_truth_drops_elements_that_are_off_the_screen(self):
        item = {"id": "a", "name": "A", "role": "button", "expect": "listed", "tappable": True, "tags": []}
        data = {"schema": 1, "scene": "s", "unit": "pt", "screen": [400, 800], "area": [0, 0, 400, 800],
                "elements": [{**item, "frame": [0, 0, 10, 10]}, {**item, "id": "b", "frame": [0, 900, 10, 10]}]}
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "truth.json"
            path.write_text(json.dumps(data))
            self.assertEqual([e.id for e in Truth.load(path).elements], ["a"])

    def test_scenes(self):
        scenes = json.loads((ROOT / "scenes.json").read_text())
        self.assertEqual(len({scene["id"] for scene in scenes}), len(scenes))
        for known in (entry for scene in scenes for entry in scene["known"].values()):
            self.assertTrue(known["problems"] and known["why"])


class SceneTests(unittest.TestCase):
    PHONE = {"type": "iPhone-17", "runtime": "iOS-27-2"}
    PAD = {"type": "iPad-mini-A17-Pro", "runtime": "iOS-26-5"}

    def test_a_scene_can_be_for_some_devices_only(self):
        self.assertTrue(runs_on({}, self.PHONE))
        self.assertFalse(runs_on({"devices": ["iPad"]}, self.PHONE))
        self.assertTrue(runs_on({"devices": ["iPhone-Duo", "iPad"]}, self.PAD))

    def test_a_known_problem_can_be_for_one_runtime_only(self):
        scene = {"known": {"a": {"problems": ["missing"], "why": "x"},
                           "b": {"problems": ["missing"], "why": "y", "runtime": "iOS-26"}}}
        self.assertEqual(list(known_on(scene, self.PHONE)), ["a"])
        self.assertEqual(list(known_on(scene, self.PAD)), ["a", "b"])

    def test_a_known_problem_can_be_limited_to_a_device(self):
        scene = {"known": {"a": {"problems": ["unwanted"], "why": "x", "devices": ["iPad"]}}}
        self.assertEqual(list(known_on(scene, self.PHONE)), [])
        self.assertEqual(list(known_on(scene, self.PAD)), ["a"])

    def test_the_ids_in_scenes_json_are_unique(self):
        ids = [scene["id"] for scene in load_scenes()]
        self.assertEqual(len(set(ids)), len(ids))


class MenuDevice:
    """Three items that any touch closes."""

    def turn(self, _: str) -> None:
        pass

    def open(self, _: str) -> Truth:
        self.is_open, self.log = True, []
        return truth(*(icon(id, 10 + 20 * n, tappable=True) for n, id in enumerate("abc")))

    def events(self) -> list[dict]:
        return self.log

    def touch(self, id: str | None) -> None:
        self.log.append({"id": id, "time": 0} if self.is_open and id else {"time": 0})
        self.is_open = False


class ReopenTests(unittest.TestCase):
    def score(self, **scene) -> dict[str, list[str]]:
        """A tool that misses the first item and hits the others."""
        device = MenuDevice()

        class Tool(Adapter):
            def read(self):
                return [ReadElement(id.upper(), Frame(10 + 20 * n, 10, 12, 12), id=id)
                        for n, id in enumerate("abc") if device.is_open]

            def tap(self, element):
                device.touch(None if element.id == "a" else element.id)
                return TapResult(ok=True)

        result = run.run_scene({"id": "s", "screen": "s", **scene}, device, Tool("", {}), reads=1, cold_reads=1)
        return {e["id"]: problems(e) for e in result["elements"]}

    def test_a_missed_tap_does_not_change_the_next_result(self):
        self.assertEqual(self.score(reopen=True), {"a": ["false-tap"], "b": [], "c": []})

    def test_without_reopen_the_first_touch_closes_the_menu_for_the_others(self):
        self.assertEqual(self.score(), {"a": ["false-tap"], "b": ["false-tap"], "c": ["false-tap"]})


class RotateTests(unittest.TestCase):
    """`rotate` believes the app, not the command."""

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.container = Path(directory.name)
        (self.container / "Documents/baseline").mkdir(parents=True)
        self.replace("ANIMATION", 0)
        self.replace("_container", return_value=self.container)

    def replace(self, name: str, *new, **mock):
        patcher = patch(f"baseline.rotate.{name}", *new, **mock)
        self.addCleanup(patcher.stop)
        return patcher.start()

    def app_reports(self, orientation: str) -> None:
        (self.container / "Documents/baseline/interface.json").write_text(json.dumps({"orientation": orientation}))

    def run_command(self, exit_code: int = 0, then: str | None = None):
        def command(*_, **__):
            if then:
                self.app_reports(then)
            return subprocess.CompletedProcess([], exit_code, "", "no such device")
        return self.replace("subprocess.run", side_effect=command)

    def test_it_returns_when_the_app_has_turned(self):
        self.app_reports("portrait")
        command = self.run_command(then="landscape-left")
        rotate("U", "landscape-left", bundle_id="b", timeout=0)
        self.assertEqual(command.call_count, 1)

    def test_a_success_without_a_turn_is_an_error(self):
        self.app_reports("portrait")
        self.run_command()
        with self.assertRaisesRegex(RotationError, "the app is in portrait"):
            rotate("U", "landscape-left", bundle_id="b", timeout=0)

    def test_a_failed_command_is_an_error(self):
        self.run_command(exit_code=1)
        with self.assertRaisesRegex(RotationError, "no such device"):
            rotate("U", "landscape-left", bundle_id="b", timeout=0)

    def test_the_right_orientation_needs_no_command(self):
        self.app_reports("landscape-left")
        command = self.run_command()
        rotate("U", "landscape-left", bundle_id="b")
        self.assertEqual(command.call_count, 0)


if __name__ == "__main__":
    unittest.main()
