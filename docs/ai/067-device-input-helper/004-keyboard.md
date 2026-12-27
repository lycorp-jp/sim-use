# 067.004 — Text input on a physical device

## Context

The device accepts key sequences. However, the initializer that takes a UDID
in the idb patch installs the review of the device state only for touches and
buttons. A keyboard sequence must pass the same review before its first key.
The review checks the cable, lock and identity of the service. The result of
a send says nothing about the text that the app received.

## Plan

- Use the input helper of 003. One request carries all keys, including the
  releases. Check the limit before the first key. Do not put text in the
  argument list of the helper or in a diagnostic.
- Use the reader of [070](../070-device-ui-with-frames/000-plan.md) to find
  the one enabled text entry that is editing. The software keyboard is not
  evidence of a particular target. Read again after the send, except with
  `--no-wait`. Never send again to correct a difference.
- Use `devicectl device pasteboard copy` with standard input, then Command-V.
  The command changes the clipboard. Do not get or restore the old content.
  Do not accept a permission alert on behalf of the caller.
- Keep the older audit commands, simulator and Android behavior unchanged.

## Evidence and decisions

With the Playground on iPadOS 26.7.4, the same `paste-test` field had both
`TextEntry` and `IsEditing`, lost only `IsEditing` when the decoy button took
focus, and had both again after a tap. On a local web page with an input,
a text area and a password field, only the last field tapped had `IsEditing`.
The native and web password fields also had `SecureTextField`. Never compare
or print their values. Use the unabridged values, not the outline, for the
other fields. The tree does not give the selection.

## Verification plan

Check the limits, privacy, focus changes and comparison with unit tests.
Use the device runner to check input against the Playground, not just the
status of the helper. Check the lock, input method and paste prompt separately.
