# 027 — The first read of an Android WebView

| | |
| --- | --- |
| **Status** | Implemented, see [results](001-action.md) |
| **Anchor date** | 2026-12-25 |
| **Related** | [UI baseline](../016-ui-baseline/001-first-results.md), [Numbered targets](../017-alias-verification/000-plan.md) |

## Background

The Android baseline found both web inputs by position on a warm page.
On a new page it often found neither. The runner opens the page again
before each field operation so the keyboard cannot move the next target.

## Reproduction

Use an Android 16 emulator with the debug Playground and bridge 0.16.2.
Run the [web scene](../../../e2e/baseline/README.md) with the default daemon.

```sh
python3 e2e/baseline/run.py run --platform android --device "$ANDROID_SERIAL" \
  --bin .build/debug/sim-use --scene android-web-view --output web.json
```

To inspect the tree, open a fresh page with the baseline helper. From
`e2e/baseline`, run the following for each combination of the two delays.
Compare the WebView children in `data.raw` with `data.entries`.

```python
import os, subprocess, time
from baseline.android import AndroidEmulator
from baseline.web import WebPage

serial = os.environ["ANDROID_SERIAL"]
page = WebPage(AndroidEmulator(serial), "page.html")
try:
    page.open("baseline-web")
    for delay in (0, 0.2):  # First: 0, 1, 2 s. Second: 0, 0.2, 0.5 s.
        time.sleep(delay)
        subprocess.run(["sim-use", "ui", "--json", "--device", serial], check=True)
finally:
    page.close()
```

## Evidence and hypotheses

On 536c5f2 with WebView 133.0.6943.137, all nine first reads had one
visible entry. The raw WebView had no children. A second command showed
25 entries in 1/3, 3/3 and 2/3 trials at the three delays, respectively.
Waiting before the first request did not help. These small samples do
not establish a reliable delay.

The two EditText nodes each had an empty text and content description.
The HTML names Message and Search were in hintText. A control page with
only a placeholder also supplied hintText. Neither the label selector nor
the baseline name score can treat all hints as accessible names.

## Root cause

The first bridge response already lacked the subtree. The data cannot
distinguish a late framework update from a child that the bridge could
not retrieve. After expansion, the host retained the hint in JSON but
omitted it from the text that the agent sees.

## Decision

- Poll only for an explicit Android UI read that shows just one visible,
  childless WebView. Stop on a child, another screen or after three more
  reads, 200 ms apart. A truly empty page pays up to 600 ms plus reads.
- Publish the last observation as a unit, including its aliases. Keep
  action verification, settling, waiting and the baseline runner independent.
- Show the hint and the tap method for an unnamed web text field. Keep
  the label, selector behavior and native fields unchanged.

## Verification plan

Check the operation counts on 18 fresh pages, both Android web scenes,
numbered targets, native input, clipboard errors and waiting. Check the
page events separately for typing and pasting.
