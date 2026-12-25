# SPDX-License-Identifier: Apache-2.0
"""Unit tests of the scorer; they need no device. `make test` runs them."""

from __future__ import annotations

import copy
import json
import subprocess
import sys
import tempfile
import time
import unittest
import unittest.mock
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from baseline.compare import changed_times, compare, differences  # noqa: E402
from baseline.contract import Adapter, Frame, ReadElement, TapResult, Truth, TruthElement  # noqa: E402
from baseline.device import IOSSimulator  # noqa: E402
from baseline.rotate import RotationError, rotate  # noqa: E402
from baseline.scenes import known_on, load_scenes, runs_on  # noqa: E402
from baseline.score import applicable, average_counts, element_result, match, problems, summarize, triage, untested_codes  # noqa: E402
from baseline.sim_use import SimUse  # noqa: E402
from baseline.web import place  # noqa: E402
import run  # noqa: E402
from run import run_scene  # noqa: E402

#: No touch of these tests arrives late.
run.TAP_ARRIVAL, run.INPUT_ARRIVAL, run.VALUE_SETTLES = 0.02, 0.02, 0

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

    def test_a_key_of_the_keyboard_is_not_the_hidden_element_behind_it(self):
        [back], _ = match(truth(icon("back", expect="absent")), [ReadElement("I", Frame(10, 10, 12, 12))])
        self.assertEqual(problems(element_result(back)), [])


class SoftwareKeyboardTests(unittest.TestCase):
    """The setting stays in the simulator, so only a scene that needs it changes it."""

    def setting_changes(self, **scene) -> list[tuple]:
        device = IOSSimulator("UDID")
        tool = Adapter("", {})
        with patch.object(tool, "read", return_value=[]), \
                patch.object(device, "_simctl") as simctl, patch.object(device, "turn"), \
                patch.object(device, "_container", return_value=Path("/nonexistent")), \
                patch.object(device, "_answers", return_value=truth()), patch.object(device, "events", return_value=[]):
            run.run_scene({"id": "s", "screen": "s", **scene}, device, tool, reads=0, cold_reads=0)
        self.assertIn("launch", [call.args[0] for call in simctl.call_args_list])
        return [call.args[-3:] for call in simctl.call_args_list if "defaults" in call.args]

    def test_a_scene_with_the_software_keyboard_turns_it_on(self):
        self.assertEqual(self.setting_changes(software_keyboard=True),
                         [("AutomaticMinimizationEnabled", "-bool", "false")])

    def test_another_scene_leaves_the_setting_alone(self):
        self.assertEqual(self.setting_changes(), [])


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

    def test_input(self):
        element = self.result()
        for reported, value, code in ((True, "é", []), (True, "e", ["wrong-text"]), (False, "", ["input-failed"])):
            element["input"] = {"reported": reported, "value": value, "expected": "é"}
            self.assertEqual(problems(element), code)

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

    def test_a_skipped_input_is_neither_better_nor_worse(self):
        element = self.new["scenes"][0]["elements"][0]
        self.old["scenes"][0]["elements"][0]["input"] = {"reported": False, "value": "", "expected": "a"}
        self.assertEqual(compare(self.old, self.new), ([], ["s/a: no longer input-failed"]))
        element["input_skipped"] = True
        self.assertEqual(compare(self.old, self.new), ([], []))
        self.assertEqual(compare(self.new, self.old), ([], []))
        element["found"] = False
        self.assertEqual(compare(self.old, self.new), (["s/a: missing"], []))

    def test_skipping_input_does_not_hide_a_missing_tap_target(self):
        before = self.old["scenes"][0]["elements"][0]
        before["input"] = {"field_found": False, "reported": False, "expected": "a", "value": ""}
        after = self.new["scenes"][0]["elements"][0]
        after["input_skipped"] = True
        after["tap"] = {"field_found": False, "hit": False, "received": []}
        self.assertEqual(compare(self.old, self.new), (["s/a: missing-before-tap"], []))
        self.assertEqual(compare(self.new, self.old), ([], ["s/a: no longer missing-before-tap"]))
        known = {"problems": ["missing-before-input", "missing-before-tap"]}
        self.assertEqual(triage(problems(after), known, untested_codes(after)), ([], ["missing-before-tap"], []))

    def test_a_time_is_shown_and_is_never_worse(self):
        self.new["scenes"][0]["summary"]["ms"]["read_warm"]["median"] = 115
        self.assertEqual(changed_times(self.old, self.new), [])
        self.new["scenes"][0]["summary"]["ms"]["read_warm"]["median"] = 150
        self.assertEqual(changed_times(self.old, self.new), ["s: read_warm 101 -> 150 ms"])
        self.assertEqual(compare(self.old, self.new), ([], []))

    def test_times_need_the_same_machine_device_and_screen(self):
        self.new["scenes"][0]["summary"]["ms"]["read_warm"]["median"] = 250
        self.new["scenes"][0]["elements"][0]["found"] = False
        for change in ({"host": "x"}, {"device": "x"},
                       {"scenes": [{**self.new["scenes"][0], "screen": [800, 400]}]}):
            new = {**self.new, **change}
            self.assertEqual(changed_times(self.old, new), [])
            self.assertEqual(compare(self.old, new)[0], ["s/a: missing"])
            self.assertEqual(len(differences(self.old, new)), 1)

    def count(self, result: dict, *reports: dict) -> None:
        result["scenes"][0]["counts"] = {"tap": [[r] for r in reports]}

    def test_more_operations_are_worse_on_any_machine(self):
        self.count(self.old, {"action": {"pointReads": 3, "polls": 0}}, {"action": {"pointReads": 3, "polls": 0}})
        self.count(self.new, {"action": {"pointReads": 3, "polls": 0}}, {"action": {"pointReads": 5, "polls": 0}})
        self.new["host"] = "x"
        self.assertEqual(compare(self.old, self.new), (["s: tap pointReads 3 -> 5 in 1 command"], []))
        self.assertEqual(compare(self.new, self.old), ([], ["s: tap pointReads 5 -> 3 in 1 command"]))

    def test_what_depends_on_the_speed_of_the_machine_is_not_compared(self):
        still = {"pointReads": 3, "polls": 0}
        self.count(self.old, {"action": still, "settle": {"treeReads": 2}, "settleEnd": "settled"})
        self.count(self.new, {"action": still, "settle": {"treeReads": 9}, "settleEnd": "limit"})
        self.assertEqual(compare(self.old, self.new), ([], []))
        self.count(self.new, {"action": {"pointReads": 9, "polls": 4}})
        self.assertEqual(compare(self.old, self.new), ([], []))
        self.count(self.new, {"action": {"pointReads": 9, "polls": 0}}, {"action": still})
        self.assertEqual(compare(self.old, self.new), ([], []))

    def test_one_command_that_polls_does_not_hide_the_others(self):
        polls, still = {"pointReads": 3, "polls": 1}, {"pointReads": 3, "polls": 0}
        self.count(self.old, {"action": polls}, {"action": still})
        self.count(self.new, {"action": {**polls, "pointReads": 90}}, {"action": {**still, "pointReads": 4}})
        self.assertEqual(compare(self.old, self.new)[0], ["s: tap pointReads 3 -> 4 in 1 command"])

    def test_one_query_more_in_a_long_search_is_noise(self):
        self.count(self.old, {"action": {"pointReads": 121}})
        self.count(self.new, {"action": {"pointReads": 122}})
        self.assertEqual(compare(self.old, self.new), ([], []))

    def test_a_saving_does_not_hide_a_command_that_needs_more(self):
        def reads(*values: int) -> list[dict]:
            return [{"action": {"pointReads": value}} for value in values]
        self.count(self.old, *reads(120, 120, 120))
        self.count(self.new, *reads(123, 118, 118))
        self.assertEqual(compare(self.old, self.new), (["s: tap pointReads 120 -> 123 in 1 command"], []))
        self.count(self.new, *reads(125, 115, 120))
        self.assertEqual(compare(self.old, self.new), (["s: tap pointReads 120 -> 125 in 1 command"],
                                                       ["s: tap pointReads 120 -> 115 in 1 command"]))

    def test_a_paste_that_polls_does_not_hide_the_tap_before_it(self):
        paste = {"action": {"inputSends": 2, "waitMs": 300, "polls": 3}}
        for result, tap in ((self.old, {"inputSends": 1, "waitMs": 50}), (self.new, {"inputSends": 2, "waitMs": 100})):
            result["scenes"][0]["counts"] = {"fill": [[{"action": tap}, paste]]}
        self.assertEqual(compare(self.old, self.new)[0], ["s: fill inputSends 1 -> 2 in 1 command",
                                                          "s: fill waitMs 50 -> 100 in 1 command"])

    def test_a_result_without_counts_can_be_compared(self):
        self.count(self.new, {"action": {"pointReads": 3, "polls": 0}})
        self.assertEqual(compare(self.old, self.new), ([], []))

    def test_a_scene_that_was_not_run_is_worse(self):
        self.assertEqual(len(compare(self.old, {**self.old, "scenes": []})[0]), 1)


class ReorderingDevice:
    """Two buttons that trade places on a trigger or on a tap on the third."""

    def turn(self, _: str) -> None:
        pass

    def open(self, _: str) -> Truth:
        self.order, self.log = ["a", "b", "swap"], []
        return truth(*(icon(id, 10 + 20 * n, tappable=True) for n, id in enumerate(self.order)))

    def events(self) -> list[dict]:
        return self.log

    def answers(self) -> bytes:
        return "".join(self.order).encode()

    def trigger(self) -> None:
        self.order[:2] = reversed(self.order[:2])

    def wait_for_change(self, before: bytes) -> None:
        assert self.answers() != before

    def touch(self, id: str) -> None:
        self.log.append({"id": id, "time": 0})
        if id == "swap":
            self.trigger()


class ReorderTests(unittest.TestCase):
    def score(self, how: str, aim=None, hidden: str = "") -> dict[str, list[str]]:
        """`aim` returns the button that a tap reaches, or None for a refusal.
        By default it is the one at the place of the reading."""
        device = ReorderingDevice()

        class Tool(Adapter):
            def read(self):
                self.taps = 0
                return [ReadElement(id.upper(), Frame(10 + 20 * n, 10, 12, 12), id=id)
                        for n, id in enumerate(device.order) if id != hidden]

            def tap(self, element):
                self.taps += 1
                place = device.order[int((element.frame.x - 10) / 20)]
                if (id := aim(self, element.id, place) if aim else place) is not None:
                    device.touch(id)
                return TapResult(ok=id is not None)

        scene = {"id": "s", "screen": "s", "before_taps": how}
        result = run_scene(scene, device, Tool("", {}), reads=1, cold_reads=1)
        return {e["id"]: problems(e) for e in result["elements"]}

    def test_a_reference_to_the_old_place_taps_the_other_button(self):
        self.assertEqual(self.score("tap:swap"), {"a": ["wrong-target"], "b": ["wrong-target"], "swap": []})
        self.assertEqual(self.score("trigger"), {"a": ["wrong-target"], "b": ["wrong-target"], "swap": []})

    def test_a_tool_that_finds_the_button_again_is_right(self):
        for how in ("trigger", "tap:swap"):
            self.assertEqual(self.score(how, lambda _, id, place: id), {"a": [], "b": [], "swap": []})

    def test_a_tool_that_drops_its_references_after_a_tap(self):
        def aim(tool, _, place):
            return place if tool.taps == 1 else None
        # It cannot know about the change from outside, so each old place shows.
        self.assertEqual(self.score("trigger", aim), {"a": ["wrong-target"], "b": ["wrong-target"], "swap": []})
        self.assertEqual(self.score("tap:swap", aim), {"a": ["tap-failed"], "b": ["tap-failed"], "swap": []})

    def test_a_change_that_did_not_happen_leaves_the_others_untested(self):
        untested = {"a": ["untested"], "b": ["untested"]}
        self.assertEqual(self.score("tap:swap", hidden="swap"), {**untested, "swap": ["missing"]})
        self.assertEqual(self.score("tap:swap", lambda *_: None), {**untested, "swap": ["tap-failed"]})
        self.assertEqual(self.score("tap:swap", lambda *_: "a"), {**untested, "swap": ["wrong-target"]})

    def test_a_known_problem_of_one_kind_of_reference(self):
        entry = {"problems": ["wrong-target"], "ref": "alias", "why": "-"}
        self.assertEqual(applicable(entry, {"tap": {"ref": "alias"}}), entry)
        self.assertIsNone(applicable(entry, {"tap": {"ref": "id"}}))
        self.assertIsNone(applicable(entry, {"tap": None}))
        self.assertIsNone(applicable(None, {"tap": None}))


class AndroidTests(unittest.TestCase):
    def test_android_preserves_manual_rotation_and_reports_the_screen_shape(self):
        from baseline.android import AndroidEmulator
        device = AndroidEmulator("emulator-5554")
        tool = unittest.mock.Mock()
        tool.take_counts.return_value = []
        tool.read.return_value = []
        scene = {"id": "s", "screen": "s", "platform": "android"}
        for screen, expected in (((800, 400), "landscape"), ((400, 800), "portrait")):
            device.open = unittest.mock.Mock(return_value=Truth("s", "px", screen, AREA, ()))
            result = run.run_scene(scene, device, tool, reads=0, cold_reads=0)
            self.assertEqual(result["orientation"], expected)

    def test_an_old_launch_or_the_wrong_units_cannot_supply_answers(self):
        from baseline.android import AndroidEmulator
        device = AndroidEmulator("emulator-5554")
        data = {"schema": 1, "scene": "baseline-test", "unit": "px", "screen": [100, 200],
                "area": [0, 0, 100, 200], "elements": []}
        with unittest.mock.patch.object(device, "shell", return_value="1"), unittest.mock.patch.object(device, "answers") as answers:
            answers.return_value = json.dumps(dict(data, run="old")).encode()
            with self.assertRaisesRegex(RuntimeError, "answers"):
                device.open("baseline-test", timeout=.05)
            answers.side_effect = lambda: json.dumps(dict(data, run=device.run, unit="pt")).encode()
            with self.assertRaisesRegex(ValueError, "px"):
                device.open("baseline-test", timeout=1)

    def test_an_empty_scene_cannot_pass(self):
        from baseline.android import AndroidEmulator
        device = AndroidEmulator("emulator-5554")
        device.screen, device.run = "baseline-icons", "now"
        data = {"schema": 1, "run": "now", "scene": device.screen, "unit": "px", "screen": [100, 200],
                "area": [0, 0, 100, 200], "elements": []}
        with unittest.mock.patch.object(device, "answers", return_value=json.dumps(data).encode()):
            with self.assertRaisesRegex(ValueError, "no visible"):
                device.wait_for_change(b"", timeout=1)

    def test_emulator_only_and_complete_events(self):
        from baseline.android import AndroidEmulator
        with self.assertRaises(ValueError):
            AndroidEmulator("physical")
        device = AndroidEmulator("emulator-5554")
        device.run = "new"
        with unittest.mock.patch.object(device, "shell", return_value='{"run":"old","id":"b"}\n{"run":"new","id":"a"}\n{"id":'):
            self.assertEqual([e["id"] for e in device.events()], ["a"])


class FirstReadTests(unittest.TestCase):
    def measure(self, names, received="a", changed=True, old="A", invalid=None, recovery=()):
        calls = []

        class Device:
            platform = "android"

            def open(self, screen):
                return truth(icon("a", tappable=True))

            def events(self):
                calls.append("events")
                return [{"id": received, "time": 0}] if "tap" in calls else []

            def answers(self):
                calls.append("answers")
                return b"before"

            def wait_for_change(self, before):
                calls.append("wait")
                return truth(icon("b")) if changed else None

        class Tool(Adapter):
            def read(self):
                calls.append("read")
                if "tap" not in calls:
                    return [ReadElement(old, icon().frame, id="shared")]
                if "wait" in calls:
                    if recovery is None:
                        raise RuntimeError("recovery failed")
                    return [ReadElement(name, icon(x=x).frame) for name, x in recovery]
                if invalid is not None:
                    adapter = run.SimUse("", {})
                    with unittest.mock.patch.object(adapter, "_run", return_value=unittest.mock.Mock(returncode=0, stdout=invalid)):
                        return adapter.read()
                if names is None:
                    raise RuntimeError("read failed")
                return [ReadElement(n, icon(x=x).frame, id="shared") for n, x in zip(names, [10, 10, 100])]

            def tap(self, element):
                calls.append("tap")
                return TapResult(True, "Sent")

        scene = {"id": "s", "screen": "s", "platform": "android", "read_after_tap": "a"}
        result = run.run_scene(scene, Device(), Tool("", {}), reads=0, cold_reads=0)
        self.assertEqual(calls[calls.index("tap"):][:2], ["tap", "read"])
        verify = names == [] and received == "a" and changed
        self.assertEqual(calls.count("read"), 3 if verify else 2)
        self.assertNotIn("tap_arrival", result["summary"]["ms"])
        element = result["elements"][0]
        self.assertEqual(element["tap"]["message"], "Sent")
        if invalid is not None:
            self.assertIn("sim-use ui", element["tap"]["read_error"])
        elif names is None:
            self.assertEqual(element["tap"]["read_error"], "read failed")
        else:
            self.assertEqual([e["name"] for e in element["tap"]["first_read"]], names)
        if verify:
            self.assertEqual(calls[-2:], ["wait", "read"])
            if recovery is None:
                self.assertEqual(element["tap"]["recovery_error"], "recovery failed")
            else:
                self.assertEqual([e["name"] for e in element["tap"]["recovery_read"]], [n for n, _ in recovery])
        return problems(element)

    def test_only_an_empty_read_that_recovers_is_known(self):
        known = next(s for s in run.load_scenes() if s["id"] == "android-transition")["known"]["open"]
        codes = self.measure([], recovery=[("B", 10)])
        self.assertEqual(codes, ["empty-after-tap"])
        self.assertEqual(triage(codes, known), ([], codes, []))
        for recovery in ([], [("A", 10)], [("A", 10), ("B", 10)], [("B", 100)], None):
            with self.subTest(recovery=recovery):
                codes = self.measure([], recovery=recovery)
                self.assertEqual(codes, ["missing-after-tap"])
                self.assertEqual(triage(codes, known), (codes, [], []))
        self.assertEqual(self.measure(["unrelated"]), ["missing-after-tap"])
        self.assertEqual(self.measure([], received="other"), ["wrong-target"])
        self.assertEqual(self.measure([], changed=False), ["no-transition"])

    def test_first_read_is_not_replaced_by_a_retry(self):
        self.assertEqual(self.measure(["B"]), [])
        self.assertEqual(self.measure(["A"]), ["stale-read"])
        self.assertEqual(self.measure(["A", "B"]), ["stale-read"])
        self.assertEqual(self.measure([]), ["missing-after-tap"])

    def test_only_the_old_answer_at_its_old_location_is_stale(self):
        self.assertEqual(self.measure(["B", ""], old=""), ["misnamed"])
        self.assertEqual(self.measure(["B", "A"], old=""), ["misnamed", "stale-read"])
        self.assertEqual(self.measure(["B", "", "A"]), [])

    def test_malformed_first_read_retains_the_receipt(self):
        for invalid in ("", "{}", '{"data":{"entries":[{}]}}', '{"data":{"entries":null}}',
                        '{"data":{"entries":{}}}'):
            with self.subTest(invalid=invalid):
                self.assertEqual(self.measure(None, invalid=invalid), ["read-failed"])

    def test_an_intermittent_stale_read_is_not_fixed_in_one_run(self):
        known = next(s for s in run.load_scenes() if s["id"] == "android-transition")["known"]["open"]
        self.assertEqual(triage([], known), ([], [], []))
        self.assertEqual(triage(["stale-read"], known), ([], ["stale-read"], []))
        for failure in ("read-failed", "wrong-target"):
            self.assertEqual(triage([failure], known), ([failure], [], []))

    def test_read_error_does_not_lose_the_tap_result(self):
        self.assertEqual(self.measure(None), ["read-failed"])

    def test_check_arrival_before_blame(self):
        self.assertEqual(self.measure(["A"], received="other"), ["wrong-target"])
        self.assertEqual(self.measure(["A"], changed=False), ["no-transition"])


class WebSceneTests(unittest.TestCase):
    def test_android_serves_the_selected_page_at_the_loopback_root(self):
        from baseline.web import PAGES, page_file
        scenes = {s["id"]: s["web"] for s in load_scenes() if s["platform"] == "android" and "web" in s}
        for scene, page in (("android-web-view", "page.html"), ("android-web-view-icons", "icons.html")):
            with self.subTest(scene=scene):
                self.assertEqual(page_file("/", scenes[scene]), PAGES / page)
                self.assertEqual(page_file("/scene.js?test", scenes[scene]), PAGES / "scene.js")
                self.assertIsNone(page_file("/../run.py", scenes[scene]))


class AndroidWebTests(unittest.TestCase):
    def setUp(self):
        from baseline.android import AndroidEmulator
        from baseline.web import WebPage
        self.device = AndroidEmulator("emulator-5554")
        self.web = WebPage(self.device, "page.html")
        self.addCleanup(self.web.close)
        patch = unittest.mock.patch("baseline.web.PageServer")
        self.page_server = patch.start()
        self.server = self.page_server.return_value
        self.addCleanup(patch.stop)
        self.server.port = 23456
        self.server.wait_for_truth.return_value = {
            "ratio": 2.625, "area": [0, 0, 340, 400], "elements": [
                {"id": "web", "name": "Web", "role": "button", "frame": [8, 16, 20, 12],
                 "expect": "listed", "tappable": True, "tags": ["web"]}]}
        self.calls = unittest.mock.Mock()
        self.device.reverse = self.calls.reverse
        self.device.shell = self.calls.shell
        self.device.shell.return_value = "1"

    def test_app_origin_and_css_ratio_need_no_screenshot(self):
        self.device._file = lambda _: json.dumps({"run": self.device.run, "origin": [11, 63], "screen": [1080, 2400]})
        answer = self.web.open("baseline-web")
        self.page_server.assert_called_once_with("page.html")
        self.assertEqual(answer.elements[0].frame, Frame(32, 105, 52.5, 31.5))
        self.assertEqual(answer.screen, (1080, 2400))
        self.assertEqual((answer.unit, self.web.platform), ("px", "android"))
        self.web.close()
        self.web.close()
        self.assertEqual(self.device.reverse.call_args_list, [
            unittest.mock.call("--no-rebind", "tcp:23456", "tcp:23456"), unittest.mock.call("--remove", "tcp:23456")])

    def test_stop_requests_before_removing_a_live_mapping(self):
        with self.device.webview(23456):
            pass
        self.assertEqual(self.calls.mock_calls[-2:], [
            unittest.mock.call.shell("am", "force-stop", "com.linecorp.simuse.playground"),
            unittest.mock.call.reverse("--remove", "tcp:23456")])

    def test_failed_launch_cleans_up_its_own_forward(self):
        self.device.shell.side_effect = ["1", RuntimeError("launch failed"), ""]
        with self.assertRaisesRegex(RuntimeError, "launch failed"):
            self.web.open("baseline-web")
        self.device.reverse.assert_called_with("--remove", "tcp:23456")
        self.server.close.assert_called_once()

    def test_failed_binding_removes_no_forward(self):
        self.device.reverse.side_effect = RuntimeError("bind failed")
        with self.assertRaisesRegex(RuntimeError, "bind failed"):
            self.web.open("baseline-web")
        self.assertEqual(self.device.reverse.call_count, 1)

    def test_reject_layout_from_previous_launch(self):
        self.device._file = lambda _: '{"run":"old"}'
        with self.assertRaisesRegex(RuntimeError, "layout"):
            self.web.open("baseline-web")
        self.device.reverse.assert_called_with("--remove", "tcp:23456")


class WebTests(unittest.TestCase):
    def test_the_marker_places_the_page_on_the_screen(self):
        element = {"id": "a", "name": "A", "role": "button", "expect": "listed", "tappable": True, "tags": [],
                   "input": None, "frame": [10, 20, 30, 40]}
        page = {"marker": 24, "ratio": 3, "area": [0, 0, 300, 400], "elements": [element]}
        in_points = place(page, (0, 186, 72), (1206, 2622), "pt")
        self.assertEqual((in_points.screen, in_points.elements[0].frame), ((402, 874), Frame(10, 82, 30, 40)))
        in_pixels = place(page, (0, 186, 72), (1206, 2622), "px")
        self.assertEqual((in_pixels.screen, in_pixels.elements[0].frame), ((1206, 2622), Frame(30, 246, 90, 120)))
        with self.assertRaisesRegex(RuntimeError, "zoom"):
            place({**page, "ratio": 2}, (0, 186, 72), (1206, 2622), "pt")


class FormDevice:
    """Two fields without identifiers. The keyboard moves the page."""

    def __init__(self, events=None, texts="éé"):
        self.texts = texts
        self.events_of_fill = events or (lambda id, text: [{"id": id, "value": text, "seq": 1, "time": 0}])

    def turn(self, _: str) -> None:
        pass

    def open(self, _: str) -> Truth:
        self.shift, self.log = 0, []
        return truth(*(icon(id, 10 + 60 * n, tappable=True, input=self.texts[n]) for n, id in enumerate("ab")))

    def events(self) -> list[dict]:
        return self.log


class InputTests(unittest.TestCase):
    def score(self, device: FormDevice) -> dict[str, list[str]]:
        class Tool(Adapter):
            def read(self):
                return [ReadElement(id.upper(), Frame(10 + 60 * n, 10 + device.shift, 12, 12)) for n, id in enumerate("ab")]

            def tap(self, element):
                hit = element.frame.y == 10 + device.shift
                device.log.append({"id": element.name.lower(), "time": 0} if hit else {"time": 0})
                device.shift = 60
                return TapResult(ok=True)

            def fill(self, element, text):
                result = self.tap(element)
                device.log += device.events_of_fill(element.name.lower(), text)
                return result

        result = run_scene({"id": "s", "screen": "s"}, device, Tool("", {}), reads=1, cold_reads=1)
        return {e["id"]: problems(e) for e in result["elements"]}

    def test_missing_fields_on_fresh_pages_are_regressions(self):
        scene = next(s for s in run.load_scenes() if s["id"] == "android-web-view")
        fields = [ReadElement(id.upper(), Frame(10 + 60 * n, 10, 12, 12)) for n, id in enumerate("ab")]
        tool = unittest.mock.Mock()
        tool.take_counts.return_value = []
        # Both fields on the initial read. Only B for each tap and only A for each fill.
        tool.read.side_effect = [fields, fields[1:], fields[1:], fields[:1], fields[:1]]
        tool.tap.return_value = tool.fill.return_value = TapResult(ok=False, message="command failed")
        a, b = run_scene(scene, FormDevice(), tool, reads=0, cold_reads=0)["elements"]
        self.assertEqual(tool.read.call_count, 5)
        self.assertEqual((tool.tap.call_count, tool.fill.call_count), (1, 1))
        for item, field, failures in (
            (a, "ascii-input", ["missing-before-tap", "input-failed"]),
            (b, "unicode-input", ["tap-failed", "missing-before-input"]),
        ):
            entry = scene["known"][field]
            self.assertEqual(triage(problems(item), applicable(entry, item))[:2], (failures, []))
            # A result from before the fresh-read flags must not hide a command failure.
            for action in ("tap", "input"):
                item[action].pop("field_found", None)
            self.assertEqual(problems(item), ["tap-failed", "input-failed"])

    def test_only_the_unsupported_unicode_paste_is_known(self):
        scene = next(s for s in load_scenes() if s["id"] == "android-web-view")
        for field, message, new in (
            ("unicode-input", "clipboard untouched (paste_unsupported).", []),
            ("unicode-input", "Bridge error (paste_unsupported): rejected", ["input-failed"]),
            ("unicode-input", "Bridge error (clipboard_write_failed): denied", ["input-failed"]),
            ("unicode-input", "timed out", ["input-failed"]),
            ("ascii-input", "clipboard untouched (paste_unsupported).", ["input-failed"]),
        ):
            item = {"tap": None, "input": {"reported": False, "message": message}}
            entry = applicable(scene["known"][field], item)
            codes = ["misnamed", "input-failed"]
            self.assertEqual(triage(codes, entry), (new, ["misnamed"] if new else codes, []))

    def test_the_keyboard_moves_the_page(self):
        self.assertEqual(self.score(FormDevice()), {"a": [], "b": []})

    def test_the_last_value_counts_not_the_last_event(self):
        def events(*values):
            return FormDevice(lambda id, _: [{"id": id, "value": v, "seq": seq, "time": 0} for seq, v in values])
        self.assertEqual(self.score(events((2, "é"), (1, "e"))), {"a": [], "b": []})
        self.assertEqual(self.score(events((2, "éx"), (1, "é"))), {"a": ["wrong-text"], "b": ["wrong-text"]})
        self.assertEqual(self.score(events()), {"a": ["wrong-text"], "b": ["wrong-text"]})

    def test_the_expected_value_has_to_stay(self):
        # (seconds after the fill, value); the arrival budget is 0.2 s.
        for changes, code in (([(0, "é"), (0.1, "éx")], ["wrong-text"]),
                              ([(0.15, "é"), (0.3, "éx")], ["wrong-text"]),
                              ([(0.15, "é")], [])):
            device = FormDevice(lambda *_: [])

            def events(id, _):
                filled = time.monotonic()
                device.events = lambda: device.log + [
                    {"id": id, "value": value, "seq": seq, "time": 0}
                    for seq, (delay, value) in enumerate(changes) if time.monotonic() - filled >= delay]
                return []
            device.events_of_fill = events
            with unittest.mock.patch.multiple(run, INPUT_ARRIVAL=0.2, VALUE_SETTLES=0.25):
                self.assertEqual(self.score(device), {"a": code, "b": code})

    def test_an_ascii_text_is_skipped_when_the_input_method_can_change_it(self):
        tool = unittest.mock.Mock(spec=Adapter)
        tool.take_counts.return_value = []
        tool.read.return_value = [ReadElement("A", Frame(10, 10, 12, 12)), ReadElement("B", Frame(70, 10, 12, 12))]
        tool.tap.return_value = tool.fill.return_value = TapResult(ok=True)
        result = run_scene({"id": "s", "screen": "s"}, FormDevice(texts="éb"), tool, reads=1, cold_reads=1, typing=False)
        self.assertEqual([call.args[1] for call in tool.fill.call_args_list], ["é"])
        filled, skipped = result["elements"]
        self.assertEqual((filled["input_skipped"], skipped["input_skipped"]), (False, True))
        self.assertIsNone(skipped["input"])
        self.assertEqual(problems(skipped), ["false-tap"])

    def test_a_field_that_was_not_read_is_skipped_too(self):
        tool = unittest.mock.Mock(spec=Adapter)
        tool.take_counts.return_value = []
        tool.read.return_value = []
        result = run_scene({"id": "s", "screen": "s"}, FormDevice(texts="éb"), tool, reads=1, cold_reads=1, typing=False)
        self.assertEqual([(problems(e), e["input_skipped"]) for e in result["elements"]],
                         [(["missing"], False), (["missing"], True)])

    def test_only_ios_presses_keys(self):
        self.assertTrue(run.types_exactly("ios", "en-US"))
        self.assertFalse(run.types_exactly("ios", "ja-JP"))
        self.assertTrue(run.types_exactly("android", "ja-JP"))

    def test_a_skipped_input_is_not_fixed(self):
        known = {"problems": ["input-failed", "missing"], "why": "x"}
        skipped = untested_codes({"input_skipped": True})
        self.assertEqual(triage([], known, skipped), ([], [], ["missing"]))
        self.assertEqual(triage([], known, untested_codes({})), ([], [], ["input-failed", "missing"]))

    def test_a_result_from_before_the_inputs_can_be_compared(self):
        element = element_result(match(truth(icon()), [ReadElement("A", Frame(10, 10, 12, 12))])[0][0])
        del element["input"]
        self.assertEqual(problems(element), [])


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


class CountTests(unittest.TestCase):
    def test_the_summary_has_the_mean_and_every_end(self):
        samples = [[{"action": {"pointReads": 2}, "settleEnd": "settled"}],
                   [{"action": {"pointReads": 1}, "settleEnd": "settled"},
                    {"action": {"pointReads": 2}, "settle": {"treeReads": 3}, "settleEnd": "limit"}]]
        self.assertEqual(average_counts(samples), {"action": {"pointReads": 2.5}, "settle": {"treeReads": 1.5},
                                                   "samples": 2, "settle_ends": {"settled": 2, "limit": 1}})

    def tool(self, *outputs: str, **options) -> SimUse:
        done = [subprocess.CompletedProcess([], 0, output, "") for output in outputs]
        self.command = patch("baseline.sim_use.subprocess.run", side_effect=done).start()
        self.addCleanup(patch.stopall)
        return SimUse("U", options)

    def test_an_input_keeps_its_commands_apart(self):
        tap = '{"ok":true,"stats":{"action":{"inputEvents":2},"settle":{"treeReads":2},"settleEnd":"settled"}}'
        text = '{"ok":true,"stats":{"action":{"inputEvents":6},"settle":{"treeReads":3},"settleEnd":"limit"}}'
        tool = self.tool(tap, text)
        self.assertTrue(tool.fill(ReadElement("A", Frame(0, 0, 1, 1), handle="@1"), "abc").ok)
        self.assertEqual(tool.take_counts(), [json.loads(output)["stats"] for output in (tap, text)])
        self.assertEqual(tool.take_counts(), [])
        self.assertEqual(self.command.call_args.kwargs["env"]["SIM_USE_STATS"], "1")

    def test_an_older_version_has_no_counts(self):
        tool = self.tool('{"ok":true,"data":{}}', "Error: no")
        for _ in range(2):
            tool.tap(ReadElement("A", Frame(0, 0, 1, 1), handle="@1"))
        self.assertEqual(tool.take_counts(), [])

    def test_no_wait_is_an_option(self):
        self.tool("{}", wait="no").tap(ReadElement("A", Frame(0, 0, 1, 1), handle="@1"))
        self.assertIn("--no-wait", self.command.call_args.args[0])

    def test_commands_that_nobody_measures_do_not_count(self):
        tool = self.tool(*['{"stats":{"action":{"treeReads":1}}}'] * 2)
        tool._act("tap", "@1")
        samples = run.Samples()
        run.measured(tool, lambda: tool._act("tap", "@1"), "tap", samples)
        self.assertEqual(samples.counts, {"tap": [[{"action": {"treeReads": 1}}]]})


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
