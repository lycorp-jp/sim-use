# 043 — Android accessibility settings after an APK update

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-25 |
| **Related** | #173, [registration after install](../012-android-bridge-discovery/005-registration-after-install.md) |

## Background

A ColorOS user enabled the bridge in Settings and got a reply to
`android ping`. The next `android init` failed because adb could not
write secure settings. The host wrote both keys after each APK install.

## Reproduction

On an API 36 emulator, install the bridge, check that it works, then
replace the same APK. Sample both settings without making any writes.

```sh
sim-use android init --device "$ANDROID_SERIAL"
sim-use android ping --device "$ANDROID_SERIAL"
adb -s "$ANDROID_SERIAL" install -r -g Sources/AndroidBackend/Resources/sim-use-device-bridge.apk
adb -s "$ANDROID_SERIAL" shell '
  for i in 1 2 3 4; do
    cut -d" " -f1 /proc/uptime
    settings get secure enabled_accessibility_services
    settings get secure accessibility_enabled
    sleep .15
  done'
```

## Evidence

| Device uptime (s) | Bridge in service list | Global switch |
| --- | --- | --- |
| 121.82 | yes | 0 |
| 122.00 | yes | 1 |
| 122.18 | yes | 1 |

## Hypotheses and root cause

Reading the settings before writing avoids both writes when the service
is active. A single read after an install can still find the global switch
off while Android binds the service. The switch came back on without a
write. The two samples do not establish an upper bound for this delay.

## Decision

Read both keys. If the bridge is present and only the switch is off,
poll for up to one second within the existing registration budget. This
allows several polls without delaying a first install or a healthy service.
Write only missing settings and preserve the other services. Keep the
existing recovery for a bridge that fails to start. On permission denial,
show how to enable the service manually.

## Open questions

The emulator permits secure writes. The denial was tested with a
substitute adb. The behavior on ColorOS still needs a device check.
