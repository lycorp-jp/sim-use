# SPDX-License-Identifier: Apache-2.0
"""Score the pixels in a capture against the Playground's draw log."""
from __future__ import annotations

from .compare import SLOWER


def read_sample(sample: dict, run: int, turns: int, screen: list[float]) -> int:
    # Normalized cell positions alone would accept a stretched image. Allow
    # rounding to even H.264 dimensions and the simulator's display scaling.
    w, h = sample['size']
    width, height = screen[::-1] if turns % 2 else screen
    if abs((w / h) / (width / height) - 1) > .01:
        raise ValueError('aspect')
    return decode(sample['grid'], run, turns)


def decode(grid, run: int, turns: int) -> int:
    """Undo only the expected clockwise quarter turns, not the observed ones."""
    for _ in range(turns):
        grid = list(zip(*grid))[::-1]
    corners = [grid[0][0], grid[0][-1], grid[-1][0], grid[-1][-1]]
    colors = [(255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 0)]
    for actual, expected in zip(corners, colors):
        if any(abs(a - b) > 80 for a, b in zip(actual, expected)):
            raise ValueError('corners')
    # The second half is the inverse of the first. Reject intermediate
    # levels and partial draws instead of scoring a corrupt ID as a gap.
    word = 0
    for y in range(1, 5):
        for x in range(1, 9):
            value, inverse = grid[y][x], grid[y + 4][x]
            high = min(value) >= 175 and max(inverse) <= 80
            if not high and not (max(value) <= 80 and min(inverse) >= 175):
                raise ValueError('code')
            word = (word << 1) | high
    if word >> 16 != run:
        raise ValueError('stale')
    return word & 0xffff


def video_score(drawn: dict[int, float], frames: list[int], pts: list[float],
                requested: float | None = None) -> dict:
    issues = []
    seen = set(frames)
    if len(seen) < 2:
        issues.append('frozen')
    if any(b < a for a, b in zip(frames, frames[1:])):
        issues.append('reversed')
    if seen.difference(drawn):
        issues.append('unknown')
    if any(b <= a for a, b in zip(pts, pts[1:])):
        issues.append('timeline')
    first, last = min(seen, default=0), max(seen, default=-1)
    window = [i for i in drawn if first <= i <= last]
    # Android can append a copy of the last frame to end the file. Measure
    # intervals between changes only, not the trailing hold.
    changes = [t for i, t in enumerate(pts) if i == 0 or frames[i] != frames[i-1]]
    longest = max((b - a for a, b in zip(changes, changes[1:])), default=0)
    duration = pts[-1] - pts[0] if pts else 0
    # Include start-up slack. A short fragment, or two moving frames followed
    # by seconds of a held picture, must not look like a perfect capture.
    if requested and not requested / 2 <= duration <= requested * 1.5:
        issues.append('duration')
    # A long PTS interval can separate two pictures the app drew only
    # 100 ms apart. Compare spans, not timestamps from different clocks.
    draw_span = drawn[last] - drawn[first] if first in drawn and last in drawn else 0
    if changes and min(changes[-1] - changes[0], draw_span) < duration / 2:
        issues.append('stalled')
    return {'issues': issues, 'drawn': len(window), 'missed': sorted(set(window) - seen),
            'samples': len(frames), 'repeated': sum(a == b for a, b in zip(frames, frames[1:])),
            'max_gap_ms': round(longest * 1000, 1), 'duration_s': round(duration, 3),
            'draw_span_s': round(draw_span, 3)}


def freshness(start: float, end: float, clock: tuple[float, float] | None, draw: float):
    """Age at command return and clock uncertainty in ms, not encoder latency."""
    if clock is None:
        return None
    offset, error = clock
    if error > .025 or end < start or draw > end + offset + error:
        return None
    return round((end + offset - draw) * 1000, 1), round(error * 1000, 1)


CONDITIONS = ('platform', 'host', 'device', 'screen', 'orientation')


def compare_capture(old: dict, new: dict) -> tuple[list[str], list[str]]:
    worse = sorted(set(new['issues']) - set(old['issues']))
    better = sorted(set(old['issues']) - set(new['issues']))
    if all(old[k] == new[k] for k in CONDITIONS):
        for name in old['ms'].keys() & new['ms'].keys():
            if name == 'age_at_return' and old['platform'] == 'android':
                continue  # Clock probe error can exceed the difference between runs.
            a, b = old['ms'][name], new['ms'][name]
            line = f"{name}: {a['median']} -> {b['median']} ms"
            if b['median'] > max(a['median'] * SLOWER, a['p95']):
                worse.append(line)
            elif a['median'] > max(b['median'] * SLOWER, b['p95']):
                better.append(line)
    return worse, better
