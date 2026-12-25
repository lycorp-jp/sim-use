# 029 — Android paste verification

Both `paste` on an Android target and `android paste` throw the same
`TargetCapabilityError` during deferred argument resolution. This runs
before the daemon client reads stdin or a file and before the command
can take a screen snapshot. The Android command also serves as the
Linux top-level command. Direct execution and the public command helper
reject the operation too. The raw bridge protocol is unchanged.

The baseline continues to use paste for non-ASCII input. Only the
Unicode field's `(paste_unsupported)` refusal is expected. A missing
field, a timeout or the old clipboard write error remains visible as a
regression. The failed input still counts against the score.

## Verification

- Built on macOS. The Android paste and type tests, paste and type
  forwarder tests and initialization guards passed (49 tests).
- Ran `./scripts/test-runner-android.sh -t AndroidTypeTests/pasteReturnsClipboardHint`
  on a fresh Android 16 emulator without the bridge installed. This case
  covers both names. It must return the capability error and the type
  hint even when no bridge can answer. No APK was installed.
- Checked six command forms with and without the daemon enabled, each
  in text and JSON mode. All 24 exited 1 without echoing the input.
  Invalid stdin and a missing file produced the same refusal. The
  response used 137 bytes in text mode and 156 in JSON.
- All 93 offline baseline tests passed. The baseline adapter matched
  the live CLI error to the Unicode field. No live WebView score was
  collected for this host-only change.
