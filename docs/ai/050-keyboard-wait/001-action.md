# 050 — Count accessibility reads against the keyboard wait

[HIDInteractor](../../../Sources/iOSSimBackend/HID/HIDInteractor.swift)
checks the time remaining before each pause and again before starting
a read. A read already in progress can finish after the deadline.
If the keyboard disappears earlier, input starts immediately.
The command still checks delivery before changing the keyboard setting
and sends the requested keys once.

[HardwareKeyboardPreparationTests](../../../Tests/HardwareKeyboardPreparationTests.swift)
uses a simulated clock to cover a late wakeup and a read that takes
the entire budget. Both tests failed with the previous polling loop.

## Simulator checks

Both simulators ran iOS 27.2. Each trial started with a focused, empty
address field and a full software keyboard. The release CLI used a
running daemon. The iPad used `Hello World@1` and the iPhone used
`Demo.Invalid!` with the English keyboard. The Pinyin trials used
`demo.invalid`. All three strings matched the corresponding field
in all three runs before and after the change.

Each cell lists three runs in seconds. The CLI total includes time for
the screen to settle. Log output can arrive in batches. Stage times are approximate intervals between
daemon log messages. The second original iPad run reported that the
screen was still changing. The next read confirmed the text.

| Simulator | Stage | Before | After |
| --- | --- | --- | --- |
| iPad mini | CLI | 9.30, 16.67, 8.89 | 3.01, 3.24, 3.97 |
| iPad mini | Initial read | 0.08, 0.07, 0.21 | 0.15, 0.04, 0.19 |
| iPad mini | Connect and wait | 7.25, 11.97, 6.69 | 1.01, 1.12, 1.02 |
| iPad mini | Send keys | 0.87, 0.66, 0.81 | 0.78, 1.08, 1.36 |
| iPhone 17 Pro | CLI | 11.24, 11.48, 10.99 | 3.38, 3.58, 3.16 |
| iPhone 17 Pro | Initial read | 0.18, 0.38, 0.50 | 0.15, 0.08, <0.01 |
| iPhone 17 Pro | Connect and wait | 8.65, 8.88, 8.58 | 0.94, 1.06, 1.03 |
| iPhone 17 Pro | Send keys | 0.86, 0.76, 0.72 | 0.98, 1.20, 0.82 |
| iPad mini, Pinyin | CLI | 9.57, 11.01, 11.48 | 3.40, 3.51, 3.51 |

With Pinyin, an additional `Hello World@1` check yielded
`HelloWorld@` both before and after this change. The existing loss
of the space and final digit remains unresolved.
