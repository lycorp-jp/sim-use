# 046 — `launch` printed the screen of the app before

| | |
| --- | --- |
| **Status** | Implemented, in review |
| **Anchor date** | 2026-12-25 |
| **Related** | [037 Launch, terminate and install an app](../037-app-commands/000-plan.md) |

## Problem

The first launch of an app could print another screen and call it settled. On
an iPhone 17 Pro simulator (iOS 27.2) with the daemon, four apps were launched
for the first time, one after the other:

| Launched app | The screen that `launch` printed |
| --- | --- |
| Kingfisher Demo | Home screen without its icons |
| Croc 24 | Kingfisher Demo |
| Glyphon | Croc 24 |
| Prowl Mirror | Glyphon, with most elements gone |

A `ui` directly after that still read the app before, also when a screenshot
showed the launch screen of the new one.

## Cause

`simctl launch` returns when the process starts. In a trace on iOS 26.5 the app
before was still in front 1.2 s later. A first launch, a restart or a busy Mac
makes that several seconds. Its screen does not move, so it was at rest for the
quiet time and passed for the first screen. `launch` checked that the process
lives, and not which app is in front.

The header of `ui` names the app that the accessibility service has in front.
It was correct for the elements below it, so `ui` itself does not change here.

## Fix

The first read after a launch counts only when it shows the launched app: the
same bundle id or process on the simulator, the same package on Android. Until
then the screen is read again every 0.25 s, for at most 10 s on the simulator
and 2 s on Android. The time to come to rest starts after that. An app that is
in front at once costs no read more.

- **The app does not come to the front.** The output says that the launch was
  sent and names the app that is in front. It does not say that the screen
  settled. JSON has `otherAppInFront`. The exit code stays 0, because the
  process runs.
- **An alert of the system.** After the app, it is the first screen, as before.
  Before the app (iOS 27.2), it ends the wait, because it stays until somebody
  answers it. SpringBoard owns the home screen too: the identifier of an icon is
  its label, and that of a button in an alert is not.
- **Android.** `am start -W` returns after the first screen was drawn, so the
  wrong screen did not occur in 9 launches with the old version. Another package
  in front is mostly one that the app opened, such as the sign-in of Google
  Calendar. That is why the limit is short there.
- **The process exits during the wait.** The wait ends, and `launch` fails as
  before.

## Alternatives

- **Wait longer for a screen at rest.** The app before can rest for any time,
  and each launch would be slower.
- **Fail when another app is in front.** An alert that asks for a permission
  belongs to the system, and the launch did succeed then.

## Results

iPhone 17 simulator, iOS 27.2, with the daemon. Kingfisher Demo, Croc 24,
Glyphon and Prowl Mirror: each launched for the first time from Settings, then
when already in front, with `--restart`, and for the first time from the home
screen.

| | Before | After |
| --- | --- | --- |
| Launches that listed another app or the home screen | 7 of 16 (2 more gave no screen, the Mac was busy) | 0 of 16 |
| Croc 24 for the first time with Kingfisher Demo in front, wrong screen | not measured | 0 of 4 |

- `ui` directly after `launch` showed the launched app in all 20 cases after the
  fix. Before, it showed Settings once.
- On iOS 26.5 (8 launches each), no launch listed a wrong screen, before or after.
- An app that hangs before its first screen: 11 to 12 s, and the app in front is
  named. Before, Settings was listed as settled after 2.4 s.
- An app that exits at the start: exit code 1 after 4 s, as before.
- Maps with its location alert: `launch` returns when the alert is there, which
  is 5 to 8 s after the start. Before, it returned after 3 s with Settings.
