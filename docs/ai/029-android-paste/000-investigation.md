# 029 — Android paste

| | |
| --- | --- |
| **Status** | Implemented, see [verification](001-action.md) |
| **Anchor date** | 2026-12-25 |
| **Related** | [Android WebView results](../027-android-webview/001-action.md), [UI baseline](../016-ui-baseline/000-plan.md) |

## Reproduction and evidence

On Google APIs arm64 emulators running Android 14, 15 and 16, focus an
empty Playground text field and paste a unique marker. Repeat in the
WebView with ASCII, Chinese and emoji. Bridge 0.16.2 reported
`clipboard_write_failed` and left the field empty in all 18 cases.
On these isolated test devices, a subsequent system paste key delivered
the new marker in every case. ClipboardService denied the bridge's read
because the Playground held focus.

## Decision

[Android limits clipboard reads](https://developer.android.com/about/versions/10/privacy/changes#clipboard-data)
since Android 10. The bridge requires Android 11 or later. It can change
the clipboard before it discovers that it cannot verify the contents.
Checking the OS version would not provide a supported fallback.

Skipping verification let an experimental bridge paste into native and
web inputs. When the clipboard held a stale marker, both apps received
it before a field check could detect the mistake. A password field is
unsuitable for that check. Clearing the clipboard can erase a newer copy.

Reject Android paste on the host before dispatch. Keep the command for
scripts and return a capability error with a `type` hint. Do not send a
paste request or silently substitute text entry. Leave the APK, wire
protocol and iOS behavior unchanged.

## Verification plan

Check both command paths, JSON and text errors, the Android input E2E,
the iOS forwarder tests and the baseline's known failure. Verify that an
unavailable bridge and an unreadable input file do not mask the refusal.
