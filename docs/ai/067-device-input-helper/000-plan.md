# 067 — Input helper for physical devices: Plan

| | |
| --- | --- |
| **Status** | In progress |
| **Anchor date** | 2026-12-26 |
| **Related** | [007-physical-ios-device-backend](../007-physical-ios-device-backend/000-design.md) |

## Background

On a physical iPhone or iPad, sim-use sends an action to an accessibility
element (007). It cannot touch a point, swipe, or press a hardware button. idb
now has a module for this, `FBDeviceHID`. It uses the private `CoreDevice`
framework that Xcode installs.

This entry covers the build and the package only. No command uses the helper
yet, so the behavior of sim-use does not change.

## Goals

- Build `FBDeviceHID` into a program of its own, `sim-use-device-input`, and
  install it beside `sim-use`.
- Permit an iPad. idb accepts only an iPhone.
- Find the minimum Xcode, and test it in CI.

**Non-goals:** the commands that use the helper, how sim-use finds it, and the
message for a Mac that cannot use it. They come with the first command.

## Design

### The program

`sim-use-device-input <sim-use version> <command>` writes one JSON object to
stdout (`Sources/DeviceInput/main.swift`).

| Command | Result |
| --- | --- |
| `version` | The two programs come from the same build. |
| `check` | This Mac can send input to a physical device, or the reason that it cannot. |

| Exit code | `code` | Meaning |
| --- | --- | --- |
| 0 | | OK |
| 1 | `unsupported_host` | Not Apple silicon, macOS is older than 26.6, or CoreDevice is older than 651.13.5 |
| 64 | `usage` | Wrong arguments |
| 78 | `version_mismatch` | The caller has a different version. The helper does nothing else. |

It is not a public interface. The caller must give its version, thus the
request format can change in each release. The version comes from the module
`DeviceInputProtocol`. The helper uses it now. The first command that starts
the helper must use it too. `VERSION` of another target is not
sufficient: an incremental build of one target updates only that one, and the
programs of one build then refuse each other.

### Build and package

- `patches/idb/inputs.txt` has the scheme `FBDeviceHID` and the new policy
  `helper-weak-link` for `CoreDevice`. Only the target `DeviceInput` gets that
  link flag.
- `scripts/build.sh executable` builds the helper for arm64 only and removes
  its local symbols. Signing, the archive, the formula and the install check
  handle the two programs.
- The archive is the same for all Macs. The formula installs the helper only on
  Apple silicon, so an installation on an Intel Mac has only `sim-use`.
- `verify-stage` fails when `sim-use` links CoreDevice.

### iPad

`patches/idb/device-hid.patch` permits an iPad. Its panel is mounted sideways:
`nativeOrientation` is `rot270` and the bounds are landscape, but the digitizer
is portrait. `normalize` turns the point for each of the four rotations. Only
the two measured combinations pass: an iPhone with `rot0` and an iPad with
`rot270`. All others are refused, because a wrong guess touches a wrong place.

### The version of CoreDevice

A Mac has one CoreDevice, in `/Library/Developer/PrivateFrameworks`. An Xcode
installs it at its first launch. `xcode-select` does not change it. The
requirement is thus "an Xcode of at least this version was started on this
Mac", not "this Xcode is selected".

`check` on hosted runners, with the package `XcodeSystemResources.pkg` of each
Xcode (2026-12-26). Each time, the complete directory was removed first:

| Runner | Xcode | CoreDevice | `check` |
| --- | --- | --- | --- |
| macOS 26.7.3 | none | none | refused, exit 1 |
| macOS 26.7.3 | 26.0.1 to 26.6 (7 versions) | 477.30 to 518.33 | refused, exit 1 |
| macOS 27.0.1 | none | none | refused, exit 1 |
| macOS 27.0.1 | 27.0 | 642.16 | refused, exit 1 |
| macOS 27.0.1 | **27.1** | **651.13.5** | OK |
| macOS 27.0.1 | 27.2 | 651.32 | OK |
| macOS 27.0.1 | 27.3 RC | 699.4 | OK |

The minimum is thus Xcode 27.1. Not tested: Xcode 27.1 or later on macOS 26.

The package does not replace a newer framework. When only `CoreDevice.framework`
is removed, an older one comes beside a newer `CoreDeviceUtilities.framework`,
and dyld stops the helper before `main` (signal 6, no JSON). An unusual Mac can
be in this state, so the caller must handle a helper that ends without a reply.

## Decisions

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| A separate program | Link into `sim-use`; delay the load with `-delay_library` | Linked into `sim-use`, CoreDevice loads at each start: 39.0 ms, not 19.7 ms, also for a user with only simulators. `ld` refuses `-delay_library`, because Swift type descriptors refer to the framework. |
| arm64 only | A universal helper | `FBDeviceHID` refuses an Intel Mac. The second half would only add size. |
| Compare the versions first | A protocol number | The two programs are always installed together. An equal version is the simplest rule that finds a mixed installation. |
| Refuse panels that are not measured | Calculate all rotations | There is no way to see a wrong touch from the Mac. |

## Verification plan

- `make test`, with `DeviceInputHelperTests` and `ReleaseScriptTests` (an Intel
  installation, a missing helper, a helper of a different version).
- `scripts/build.sh dev` and the two programs with Xcode 26.6 and 27.2.
- `scripts/local-release.sh --verify-brew-install`, and `check` from the package.
- The start time of `sim-use` before and after.
- CI: `version` on macOS 26, and `check` with the oldest and the newest
  supported CoreDevice of Xcode 27.

## Amendments

- 2026-12-26: [Input at a point](002-coordinate-input.md), the first commands that
  use the helper.
- 2026-12-27: [Helper that stays](003-resident-helper.md), one process for many inputs.
- 2026-12-27: [Keyboard](004-keyboard.md), text input and verification.
