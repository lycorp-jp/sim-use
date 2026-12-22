# 012.005 — Registration lost after an install

## Context

`android init` sometimes failed on an API 36 emulator with
`Bridge server is stopped; timed out waiting for startup`. It failed in about
2 of 60 runs. Later `ui` commands also failed until the next `init`.

A log of `enabled_accessibility_services` during a failed run showed this
order:

1. `adb install -r` returned, and `init` wrote the setting.
2. `init` read the setting back. The bridge service was there.
3. About 0.1 seconds later, the setting was `null`.

From this order we conclude that AccessibilityManagerService processes the
package change asynchronously. It can remove the service of the changed
package after `init` has read the setting back. Android then never starts the
service, so no wait for the bridge can succeed. The loop from the original registration fix stops at the first
correct read, so it does not see this.

## Decision

When the bridge does not start, `init` reads the settings again. If the
service is gone, `init` registers it again, turns the bridge on again, and
waits again.

- All registrations share the existing 10-second limit. The last connection
  keeps its own three-second limit, so the longest wait does not change.
- If the service is still registered, `init` reports the failure at once, as
  before. A bridge that cannot start does not cause more waits.
- `init` repeats only after a connection failure. It reports a failure that the
  bridge itself gave, such as occupied ports or a different protocol version,
  even when the service is also gone.

Alternatives not chosen:

- A fixed delay after the install. It slows each `init`, and no value is safe
  on a slow host.
- Several correct reads before `init` continues. It has the same problem: the
  package change has no known time limit.

## Result

Unit tests with a synthetic adb cover these paths: Android removes the service
once, Android removes it each time until the limit, the service stays
registered but does not start, and the bridge reports a failure.

On the emulator, a script removed the setting 0.1 seconds after `init` wrote
it. Without the change, 2 of 3 runs failed with the reported error. With the
change, 5 of 5 runs passed. `make build` and `make test` passed.
