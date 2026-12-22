# SPDX-License-Identifier: Apache-2.0
"""Unit tests of the scorer; they need no device. `make test` runs them."""

from __future__ import annotations

import copy
import json
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from baseline.compare import compare  # noqa: E402
from baseline.contract import Frame, ReadElement, Truth, TruthElement  # noqa: E402
from baseline.score import element_result, match, problems, summarize  # noqa: E402

AREA = Frame(0, 0, 400, 800)


def truth(*elements: TruthElement) -> Truth:
    return Truth(scene="s", unit="pt", area=AREA, elements=elements)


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

    def test_expectations(self):
        self.assertEqual(problems(self.result(expect="absent")), ["unwanted"])
        self.assertEqual(problems(self.result(expect="optional")), [])


class CompareTests(unittest.TestCase):
    def setUp(self):
        [found], _ = match(truth(icon()), [ReadElement("A", Frame(10, 10, 12, 12))])
        elements = [element_result(found)]
        summary = summarize(elements, [], {"read_warm": [100, 101, 110]})
        self.old = {"scenes": [{"id": "s", "elements": elements, "summary": summary}]}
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

    def test_a_scene_that_was_not_run_is_worse(self):
        self.assertEqual(len(compare(self.old, {"scenes": []})[0]), 1)


class FileTests(unittest.TestCase):
    def test_truth_drops_elements_that_are_off_the_screen(self):
        item = {"id": "a", "name": "A", "role": "button", "expect": "listed", "tappable": True, "tags": []}
        data = {"schema": 1, "scene": "s", "unit": "pt", "screen": [400, 800], "area": [0, 0, 400, 800],
                "elements": [{**item, "frame": [0, 0, 10, 10]}, {**item, "id": "b", "frame": [0, 900, 10, 10]}]}
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "truth.json"
            path.write_text(json.dumps(data))
            self.assertEqual([e.id for e in Truth.load(path).elements], ["a"])

    def test_scene_ids_are_unique(self):
        ids = [scene["id"] for scene in json.loads((ROOT / "scenes.json").read_text())]
        self.assertEqual(len(set(ids)), len(ids))


if __name__ == "__main__":
    unittest.main()
