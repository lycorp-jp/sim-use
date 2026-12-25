# 035 — `tap --expect`: Design

| | |
| --- | --- |
| **Status** | Implemented; merge pending |
| **Anchor date** | 2026-12-25 |
| **Primary PRs** | (this PR) |
| **Related** | [018-wait-verb](../018-wait-verb/000-design.md), [019-action-settle](../019-action-settle/000-design.md), [017-alias-verification](../017-alias-verification/000-plan.md) |

## Background

An agent that taps "Place order" wants to know if the order was placed. An
action says what changed on the screen (019), but not if this is the result
that the agent wanted. When the result is late, the agent needs three commands:
`tap`, `wait`, `ui`. Two mistakes are easy there:

- The text was on the screen before the tap. `wait` finds it at once, and a tap
  that did nothing looks like a success.
- The result does not come, and the agent sends the tap again. When the first
  tap did work, there are now two orders.

Other tools, read on 2026-12-25: agent-device (`4cab5fd`), XCUITest, Maestro,
Playwright and Cypress check the result in a separate step. The device tool for
agents in Xcode 27 tells the agent to repeat an interaction that had no visible
effect, and Maestro has the option `retryTapIfNoChange`.

## Design

```sh
sim-use tap @7 --expect "Order placed"
sim-use tap --label "Order 1024" --expect-gone "New order"
```

`--expect` names an element that must appear, `--expect-gone` one that must go
away. `--expect-id` and `--expect-label-contains` are other forms of
`--expect`. With both kinds, both must hold. `--expect-timeout` is 5 s, as in
`wait`.

| Result | Exit code | Sent | Output |
| --- | --- | --- | --- |
| Confirmed | 0 | once | `confirmed:` lines, then what changed |
| Not seen in time | 1 | once | what changed, then the error |
| Unknown: the screen, or a necessary deeper tree, could not be read | 1 | once | the error |
| The expectation cannot prove anything | 1 | **no** | the error |

The tap is never sent again.

### The read before the tap

An element that is already there cannot confirm the tap, and one that is not
there cannot go away. So the command reads the screen before the tap and
refuses such an expectation. That read must be of the screen that gets the tap:

- `--pre-delay` is over before the read.
- On iOS, a selector and `#<id>` use the read that found the target. With
  `--wait-timeout` it is the last one of these reads. There is no additional
  read.
- `@N`, `#N` and coordinates need one additional read. It comes before the check
  of the target (017), so that check stays the last step before the tap. Android
  always does it this way.

The read does not write the alias cache. The number of the caller names the
same element as before, also when another element took its place.

### Elements of a deep read

Some elements are only in the deeper tree (023). A read that did not get that
tree cannot show that such an element was absent before the tap, or that it
went away after the tap. This is so for a deep read that failed, and also for
`auto` on a page without a sign of that tree: the sign can come from another
element than the one that the caller named. The result is then "unknown" and not
"confirmed". Two things keep this rare:

- When the element of `--expect-gone` is in the deeper tree, the reads after the
  tap always get that tree.
- `--deep-read` is for the reads before and after the tap when a result is named.
  With `on`, an element of the deeper tree can also be confirmed as new on a page
  change from a page without a sign.

### The reads after the tap

`ActionSettle` gives each of its reads to an `ExpectationWatch`. When the screen
is at rest and the result is not there, it continues to read until the timeout.

- `--expect` is met when **one** read has the element. A short message can be
  gone on the next read.
- `--expect-gone` must hold on the **last** read. An element can come back.
- A read that starts after the timeout confirms nothing, as in `wait`. It can
  still show that an element came back.
- After the result came, the screen gets up to 3 s to come to rest. A screen
  that does not rest is still a success, but gives no numbers.
- The numbers and the changed lines come from the last read, as in 019.

For a page change, `--expect-gone` is the better one. In the measurements of
019 with page animations of 2.5 s and 4 s, waiting for an element of the new
page ended in a mix of both pages in 12 of 12 runs, and waiting for the old
element to go away gave the new page in 12 of 12. The title of the old page is
a bad choice: it often becomes the back button of the new page.

### How a failure gets to the caller

The tap ran, so "not seen" and "unknown" are results and not errors of the
command. They go through the daemon as `data`, with the changed lines and the
crash advisory, and the client makes the failure of them
(`ActionFailureProviding`). A refusal is an error of the daemon with the new
field `sent`.

The JSON of these failures has `sent`, and `settle` when the screen was watched:

```json
{"ok":false,"error":"…","hint":"…","sent":true,"settle":{…}}
```

All new fields are absent when no result was named, so the output of a tap
without the options does not change.

## Decisions

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| Names `--expect` / `--expect-gone` | `--then` / `--then-gone` | "Then" does not say that a missing result is a failure. |
| Exit code 1 when the result did not come | 0 with a line in the output | With `&&` the next command must not run on an unconfirmed result. The error starts with "The action was sent once". |
| No tap when the expectation cannot prove anything | Tap, then report "not provable" | The caller can correct the option and nothing happened yet. |
| A usage error with `--no-wait` | Ignore one of them | They are opposites. |
| Only `tap` | All actions | The logic is in `SimUseCore` and the option group can be added to other actions when there is a need. |
| Physical iOS refuses | Read once after the tap | One read takes seconds there. |
| Not in `ios batch` steps | Watch after each step | A batch merges its events and has one report at its end. |

## Verification

- `ActionExpectationTests` runs on a fake clock: the four results, a short
  message, a late result, a screen that does not rest, an animation that lists
  both pages, an element that comes back, read failures, deep elements, options
  and the JSON.
- `TapExpectTests` (iPhone 17, iOS 27.2) and `AndroidTapTests` (API 36) compare
  the result with the number of taps that the app counted. One case lets two
  buttons with the same name trade places between `ui` and `tap @N --expect`:
  the app got one touch, on the original button. After the button was gone, it
  got none.
- `TapTests` and `ActionSettleTests` pass without a change.

## Amendments

- 2026-12-25: After a refusal, the client sent the request again to a new
  daemon and left the old daemon behind. It took the refusal for a request that
  did not reach the daemon. The refusal now goes to the caller as it is, and the
  client sends a request again only when the connection or the write failed.
  The tests now also compare the process ID of the daemon and the number of
  requests that it received.
