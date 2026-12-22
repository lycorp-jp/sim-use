# SPDX-License-Identifier: Apache-2.0
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from baseline.capture import decode, video_score, freshness, compare_capture


def grid(number=1, run=17):
    pixels = [[(24, 24, 24)] * 10 for _ in range(10)]
    pixels[0][0], pixels[0][9] = (212, 12, 16), (19, 219, 30)
    pixels[9][0], pixels[9][9] = (20, 12, 240), (242, 230, 12)
    for i, bit in enumerate(f'{run:016b}{number:016b}'):
        x, y = 1 + i % 8, 1 + i // 8
        pixels[y][x] = (230 if bit == '1' else 23,) * 3
        pixels[y + 4][x] = (23 if bit == '1' else 230,) * 3
    return pixels


class CaptureTests(unittest.TestCase):
    def test_orientation(self):
        screen = grid(514)
        self.assertEqual(decode(screen, 17, 0), 514)
        clockwise = list(zip(*screen[::-1]))
        self.assertEqual(decode(clockwise, 17, 1), 514)
        for wrong in [clockwise, screen[::-1], [[(0, 0, 0)] * 10] * 10]:
            with self.assertRaises(ValueError):
                decode(wrong, 17, 0)

    def test_old_and_corrupt(self):
        with self.assertRaisesRegex(ValueError, 'stale'):
            decode(grid(run=18), 17, 0)
        pixels = grid()
        pixels[1][1] = pixels[5][1]
        with self.assertRaisesRegex(ValueError, 'code'):
            decode(pixels, 17, 0)

    def test_only_drawn_frames_inside_the_observed_interval_count(self):
        result = video_score({i: i / 10 for i in (1, 2, 4, 5, 6, 7)}, [2, 2, 4, 6, 6], [0, .05, .19, .3, .4])
        self.assertEqual(result['missed'], [5])
        self.assertEqual(result['drawn'], 4)
        self.assertEqual(result['repeated'], 2)
        self.assertEqual(result['issues'], [])

    def test_video_errors(self):
        for numbers, pts, error in [([], [], 'frozen'), ([1], [0], 'frozen'),
                                    ([2, 2], [0, .1], 'frozen'), ([2, 1], [0, .2], 'reversed'),
                                    ([1, 3], [0, .1], 'unknown'), ([1, 2], [0, 0], 'timeline')]:
            self.assertIn(error, video_score({1: 0, 2: .1}, numbers, pts)['issues'])

    def test_timeline_must_cover_the_recording_and_show_motion(self):
        # A single final hold does not count as loss or extend the motion.
        short = video_score({1: 0, 2: .1}, [1, 2, 2], [0, .1, 4.9], 5)
        self.assertIn('stalled', short['issues'])
        self.assertIn('duration', video_score({1: 0, 2: .1}, [1, 2], [0, .1], 5)['issues'])
        self.assertFalse(video_score({1: 0, 2: 2, 3: 4}, [1, 2, 3, 3], [0, 2, 4, 4.5], 5)['issues'])

    def test_sample_size_and_orientation_are_independent_checks(self):
        from baseline.capture import read_sample
        self.assertEqual(read_sample({'size': [400, 900], 'grid': grid()}, 17, 0, [200, 450]), 1)
        with self.assertRaisesRegex(ValueError, 'aspect'):
            read_sample({'size': [900, 400], 'grid': grid()}, 17, 0, [200, 450])
        with self.assertRaisesRegex(ValueError, 'corners'):
            read_sample({'size': [400, 900], 'grid': grid()}, 17, 1, [450, 200])

    def test_pts_alone_cannot_prove_motion(self):
        draws = {i: i / 10 for i in range(6, 60)}
        stalled = video_score(draws, [6, 6, 6, 7, 7], [0, .1, 3.6, 4.8, 4.99], 5)
        self.assertIn('stalled', stalled['issues'])
        sparse = video_score(draws, [6, 9, 54, 54], [0, .3, 4.8, 4.99], 5)
        self.assertFalse(sparse['issues'])
        self.assertEqual(sparse['drawn'], 49)

    def test_android_age_is_not_a_timing_gate(self):
        old = {'platform': 'android', 'orientation': 'portrait', 'host': {}, 'device': {},
               'screen': [1080, 2400], 'issues': [], 'ms': {'age_at_return': {'median': 31, 'p95': 31}}}
        new = dict(old, ms={'age_at_return': {'median': 69, 'p95': 69}})
        self.assertEqual(compare_capture(old, new), ([], []))
        old['ms']['screenshot'] = {'median': 31, 'p95': 31}
        new['ms']['screenshot'] = {'median': 69, 'p95': 69}
        self.assertEqual(compare_capture(old, new)[0], ['screenshot: 31 -> 69 ms'])

    def test_clock_bound(self):
        self.assertEqual(freshness(10, 10.1, (2, .005), 12.03), (70, 5))
        self.assertIsNone(freshness(10, 10.1, (2, .5), 12.03))
        self.assertIsNone(freshness(10, 10.1, None, 12.03))

    def test_no_timing_comparison_across_orientations(self):
        a = {'orientation': 'portrait', 'issues': [], 'ms': {'screenshot': {'median': 5, 'p95': 6}},
             'host': {}, 'device': {}, 'screen': [100, 200], 'platform': 'ios'}
        b = dict(a, orientation='landscape-left', ms={'screenshot': {'median': 40, 'p95': 50}})
        self.assertFalse(compare_capture(a, b)[0])
        self.assertTrue(compare_capture(a, dict(b, orientation='portrait'))[0])
        self.assertTrue(compare_capture(a, dict(b, issues=['frozen']))[0])


if __name__ == '__main__':
    unittest.main()
