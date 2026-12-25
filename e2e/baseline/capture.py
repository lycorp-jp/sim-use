#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Run a PNG and MP4 baseline on a dedicated simulator or emulator."""
from __future__ import annotations

import argparse
import json
import random
import subprocess
import sys
import time
from pathlib import Path

from baseline.capture import CONDITIONS, compare_capture, read_sample, freshness, video_score
from baseline.device import IOS_BUNDLE_ID, IOSSimulator
from baseline.score import spread
from run import host

RECORD_SECONDS = 5
ANDROID = 'com.linecorp.simuse.playground'


def command(*args: str) -> str:
    result = subprocess.run(args, text=True, capture_output=True, timeout=60)
    if result.returncode:
        raise RuntimeError(f'{args[0]}: {result.stderr or result.stdout}')
    return result.stdout.strip()


class Playground:
    def __init__(self, args):
        self.device = args.device
        self.ios = args.platform == 'ios'
        if self.ios:
            self.description = IOSSimulator(self.device).describe()
            root = command('xcrun', 'simctl', 'get_app_container', self.device, IOS_BUNDLE_ID, 'data')
            self.log = Path(root) / 'Documents/baseline/capture/frames.jsonl'
        else:
            if not self.device.startswith('emulator-') or self.adb('getprop', 'ro.kernel.qemu') != '1':
                raise RuntimeError('select an Android emulator')
            self.description = {'name': self.adb('getprop', 'ro.boot.qemu.avd_name'),
                                'runtime': self.adb('getprop', 'ro.build.version.sdk')}

    def adb(self, *args):
        return command('adb', '-s', self.device, 'shell', *args)

    def launch(self, run):
        if self.ios:
            command('xcrun', 'simctl', 'launch', '--terminate-running-process', self.device, IOS_BUNDLE_ID,
                    '--launch-arg', 'screen=baseline-capture', str(run))
        else:
            self.adb('am', 'start', '-S', '-W', '-n', ANDROID + '/.MainActivity',
                     '-e', 'screen', 'baseline-capture', '--ei', 'run', str(run))

    def frames(self, run):
        if self.ios:
            data = self.log.read_text() if self.log.exists() else ''
        else:
            data = self.adb('run-as', ANDROID, 'sh', '-c', "'cat files/frames.jsonl 2>/dev/null || true'")
        rows = []
        for line in data.splitlines():
            if line.endswith('}'):
                row = json.loads(line)
                if row['run'] == run:
                    rows.append(row)
        return rows

    def wait(self, run, orientation):
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            rows = self.frames(run)
            if len(rows) >= 6 and all(r['orientation'] == orientation for r in rows[-6:]):
                return rows[-1]
            time.sleep(.1)
        raise RuntimeError(f'no moving {orientation} grid; check the Playground installation and orientation')

    def clock(self):
        if self.ios:
            return 0, 0
        # The guest read must fall inside the host round trip. Use the
        # narrowest bound, not a round-trip estimate from the screenshot.
        samples = []
        for _ in range(3):
            start = time.time()
            stamp = self.adb('date', '+%s%3N')
            end = time.time()
            if not stamp.isdigit() or len(stamp) != 13 or end < start:
                return None
            samples.append((int(stamp) / 1000 - (start + end) / 2, (end - start) / 2 + .001))
        return min(samples, key=lambda sample: sample[1])


def record(args, path):
    with path.with_suffix('.log').open('w') as log:
        process = subprocess.Popen([args.bin, 'record-video', '--device', args.device, '--output', str(path)],
                                   stdout=log, stderr=log)
        try:
            process.wait(timeout=RECORD_SECONDS)
            raise RuntimeError(f'record-video stopped early; see {log.name}')
        except subprocess.TimeoutExpired:
            process.terminate()  # SIGTERM finalizes the MP4.
            if process.wait(timeout=20):
                raise RuntimeError(f'record-video failed; see {log.name}')
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()


def run(args):
    device = Playground(args)
    directory = args.output.with_suffix('.media')
    directory.mkdir(parents=True)  # Never score files from a previous run.
    shots = []
    # The grid is read from the raw panel. A version without the option always
    # gives that image.
    help_text = command(args.bin, 'screenshot', '--help')
    full = ['--full-resolution'] if '--full-resolution' in help_text else []
    turns = {'portrait': 0, 'landscape-left': 3, 'landscape-right': 1}[args.orientation] if device.ios else 0
    # A fresh code on each launch also catches a valid frame left over from
    # the previous launch, even when the frame numbers coincide.
    for run_id in random.sample(range(1, 65536), 3):
        device.launch(run_id)
        ready = device.wait(run_id, args.orientation)
        clock = device.clock()
        path = directory / f'{run_id}.png'
        start = time.time()
        tick = time.monotonic()
        command(args.bin, 'screenshot', '--device', args.device, '--output', str(path), *full)
        elapsed = time.monotonic() - tick
        end = time.time()
        rows = device.frames(run_id)
        shots.append({'run': run_id, 'start': start, 'end': end, 'clock': clock,
                      'ready_id': ready['id'], 'elapsed_ms': elapsed * 1000, 'draws': rows})
    movie = directory / 'recording.mp4'
    record(args, movie)
    draws = device.frames(run_id)
    (directory / 'frames.json').write_text(json.dumps({'shots': shots, 'movie': draws}))
    measurements = analyze(directory, shots, draws, ready['screen'], turns)
    result = {'schema': 1, 'platform': args.platform, 'orientation': args.orientation, 'screen': ready['screen'],
              'host': host(), 'device': device.description, 'version': command(args.bin, '--version'), **measurements}
    args.output.write_text(json.dumps(result, indent=2) + '\n')
    print(result['issues'], result['ms'], result['video'])
    return int(bool(result['issues']))


def analyze(directory, shots, draws, screen, turns):
    issues = set()
    paths = [directory / f"{shot['run']}.png" for shot in shots]
    movie = directory / 'recording.mp4'
    raw = command('xcrun', 'swift', str(Path(__file__).with_name('CaptureSamples.swift')), *map(str, paths), str(movie))
    samples = [json.loads(line) for line in raw.splitlines()]
    for sample, shot in zip(samples, shots):
        try:
            number = read_sample(sample, shot['run'], turns, screen)
            shot['id'] = number
            by_id = {row['id']: row for row in shot['draws']}
            if number not in by_id:
                raise ValueError('unknown')
            if number < shot['ready_id'] - 1:
                issues.add('png:stale')
            age = freshness(shot['start'], shot['end'], shot['clock'], by_id[number]['time'])
            if age is not None:
                shot['age_ms'] = age[0]
                shot['clock_error_ms'] = age[1]
        except ValueError as error:
            issues.add(f'png:{error}')
        del shot['draws']
    run_id = shots[-1]['run']
    ids, pts = [], []
    for sample in samples[len(shots):]:
        try:
            number = read_sample(sample, run_id, turns, screen)
        except ValueError as error:
            issues.add(f'mp4:{error}')
            continue
        ids.append(number)
        pts.append(sample['pts'])
    video = video_score({r['id']: r['uptime'] for r in draws}, ids, pts, RECORD_SECONDS)
    issues.update('mp4:' + issue for issue in video['issues'])
    if ids and min(ids) < shots[-1]['ready_id'] - 1:
        issues.add('mp4:stale')
    (directory / 'samples.json').write_text(json.dumps({'ids': ids, 'pts': pts}))
    ms = {'screenshot': spread([shot['elapsed_ms'] for shot in shots])}
    ages = [shot['age_ms'] for shot in shots if 'age_ms' in shot]
    if ages:
        ms['age_at_return'] = spread(ages)
    return {'shots': shots, 'video': video, 'issues': sorted(issues), 'ms': ms}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    capture = commands.add_parser('run')
    capture.add_argument('--platform', choices=['ios', 'android'], default='ios')
    capture.add_argument('--device', required=True)
    capture.add_argument('--bin', default='sim-use')
    capture.add_argument('--orientation', choices=['portrait', 'landscape-left', 'landscape-right'], default='portrait')
    capture.add_argument('--output', type=Path, required=True)
    diff = commands.add_parser('compare')
    diff.add_argument('old', type=Path)
    diff.add_argument('new', type=Path)
    args = parser.parse_args()
    if args.command == 'run':
        return run(args)
    old, new = (json.loads(p.read_text()) for p in (args.old, args.new))
    if any(old[k] != new[k] for k in CONDITIONS):
        print('Different conditions. Times are not comparable.')
    worse, better = compare_capture(old, new)
    for label, changes in [('WORSE', worse), ('better', better)]:
        for change in changes:
            print(label, change)
    for result in (old, new):
        v = result['video']
        print(f"{result['version']}: missed {len(v['missed'])}/{v['drawn']}, longest gap {v['max_gap_ms']} ms")
    return int(bool(worse))


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (RuntimeError, OSError, subprocess.TimeoutExpired) as error:
        sys.exit(str(error))
