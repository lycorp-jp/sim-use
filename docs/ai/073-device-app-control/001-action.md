# 073.001 — App control on a physical device

## What changed

`DeviceApps` reads the connection and lock state before it uses CoreDevice.
The app list gives bundle IDs and directories. The process list gives file
URLs and PIDs. Use the parent of the executable, not its name or a prefix.
Normalize `/private/var/` and `/var/` on the device, not with host symlinks.
Processes with no executable URL cannot be attributed to an app.

`terminate` checks the PID and executable again before the request. This
narrows but cannot close the race: the command takes only a PID. It sends no
second signal. An installed app with no process is already stopped.

`launch` compares the new PID with the old one. The wait for a screen uses
`Session.appPID` to check which app is in front. It gives the target half of
the three-second budget to appear before it accepts another app's screen.
A read that does not settle cannot publish numbers. The last check for an
exit is a process query, not another launch.

`install` reads the bundle ID and version from the local app. A successful
reply must include this ID in the list of installed apps. The result says
that installation stopped the old process only if a second read confirms it.

## Verification

- `make build` and `make test` passed with Xcode 27.2. The tests include
  a changed PID, a reply lost after termination, and a failed lock query
  whose result still says the device is unlocked.
- With the signed Playground on iPadOS 26.7.4 and iOS 27.2.1 over USB, checked
  installation, launch, activation without a restart, restart with arguments,
  process state, termination and termination a second time.
- On the iPad, two of the first three restarts gave a numbered screen. One
  during a build gave `not_settled`, with no numbers. A separate query found
  the new PID. After the build, three more restarts gave numbered screens.

## Limits

These commands do not install a runner, sign the app or enable the device
daemon. Xcode and the device decide which apps the caller can manage.

## An incomplete process record

The list of apps omits processes without an executable URL. After a launch
or a stop, check the known PID in the original process list instead. If the
PID is present but its app is unknown, report neither a crash nor a successful
stop. A later read can confirm the exit without a second termination request.
