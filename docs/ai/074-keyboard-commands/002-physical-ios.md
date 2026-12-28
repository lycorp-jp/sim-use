# 002 — Keys on a physical iOS device

2026-12-28

## Change

`key`, `key-combo` and `key-sequence` send HID usages to a physical device
with the input helper of [067](../067-device-input-helper/004-keyboard.md).
The device takes the usages without a translation. As on the other
platforms, the commands return after the input and do not read the screen.

`PhysicalKeyboard` checks the whole action first, and then makes requests of
the new recipe `DeviceKeyboard.press`.

## Limits

idb takes at most 256 events in one input, and all holds and pauses together
must be shorter than 5 s.

- `key --duration` must be shorter than 5 s (10 s on a simulator).
- A sequence that is too long is sent in parts: 42 keys in a part with the
  delay of 0.1 s, and 64 without a delay. A part starts after the previous
  one was confirmed, so the pause between two parts is more than 1 s longer
  than `--delay`.
- When a part after the first one fails, the command stops with
  `outcome_unknown` and says how many keys were sent before. Nothing is sent
  again.
- `key-combo` takes the modifiers 224–231, as on Android.

## No guard presses

`type` presses Shift alone before and after the text, because a key at an end
of the sequence could be lost. A command for one key must not send another
key, and the guards would also use a part of the 5 s. So `press` has none.

Measured on an iPhone 15 Pro Max (iOS 27.2.1): 8 of 8 single keys with 50 ms,
16 of 16 single letters in a text field (20 ms and 50 ms), three times all 26
letters of one sequence, and 62 keys of one sequence arrived. In the device
tests, a hold of 4.9 s was exact within 0.1 s, and the longest pause between
two parts was 1.7 s.

On an iPad Pro 11 (iPadOS 26.7.4), the device tests and the checks in the text
field gave the same result, with no lost key.
