# 043 — Android accessibility settings after an APK update

## Outcome

On 2026-12-25, `AndroidDeviceController.waitForAccessibilityRegistration`
started checking both keys before each write attempt. It matches complete
component names in the colon-separated list. It quotes the list for the
device shell so a service name can contain a dollar sign. The bridge and
its protocol did not change.

## Verification

Four tests in `BridgeConnectionScopingTests` failed on the original code.
They cover enabled settings, each missing setting, and permission denial.
A fifth test reproduced the temporary switch change on the first revision.

After the fix, all 12 init tests and 8 install recovery tests passed.
On an API 36 emulator, three consecutive runs of `sim-use android init`
on an enabled bridge made no secure writes. An adb wrapper logged the
settings operations. The first run read both keys twice. The next two
read both keys once. Each run returned a working bridge and `android ping`
returned `pong`. The Android E2E test
`AndroidDescribeUITests/listAliasResolvesRow` read a list and tapped a
row after initialization.
