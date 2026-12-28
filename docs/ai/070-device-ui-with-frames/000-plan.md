# 070 — Read a physical device with positions

| | |
| --- | --- |
| **Status** | Implemented: `ui`, `tap` and `long-press` on an element by a real touch, `wait`, and the watch after an action. |
| **Anchor date** | 2026-12-27 |
| **Related** | [067](../067-device-input-helper/000-plan.md) |

## Background

Until now `ui` on a physical device used the accessibility audit service. That
service gives no positions, reads only apps that are signed for development, and
takes 6 s or more. The input at a point of [067](../067-device-input-helper/002-coordinate-input.md)
works in every app, but the point had to come from a screenshot.

Xcode 27 uses a second service of the device for its own tools:
`com.apple.accessibility.axAuditDaemon.remoteAXService`. It takes the same
requests that the simulator takes from `AXPTranslator`, for any app.

## Design

- `RemoteServiceDirectory` finds the service. The device has a directory of its
  services on the CoreDevice tunnel. `nettop -p remoted` shows the port of the
  directory, because no public tool gives it. The directory names its device:
  a read never uses the answers of a different one. `TranslatorService` keeps the
  port of the service, because an open directory stops the device for a while, see
  [002](002-actions.md#the-directory-of-the-services-stops-the-device).
- `TranslatorSession` sends the requests over DTX, the protocol of the audit
  service. An answer does not name its element. The answers come in the order of
  the requests.
- `FrameTreeReader` reads one level after the other, with 8 requests in flight.
- `IOSAccessibility` has the names of the attributes and the conversion of the
  values. The simulator uses the same code, so `ui` has the same format.
- `AXPTranslatorRequest` and `AXPTranslatorResponse` are classes of macOS. The
  decoder accepts only the classes that an answer can have.
- A hit test takes a point in the axes of the screen in portrait. The frames
  that the device returns are already in the present orientation. The keyboard
  of an iPad is an exception, see [004](004-turned-windows.md).

### The end of a session

A session must end with `clientNeedsAccessibility: false`, also after an error.
Without it the device goes on with its own dump of the screen, and the next
session gets no answer for more than 10 s.

### One more connection

The device sometimes closes a new connection before its first answer. Then the
read connects one more time, and `--json` has `deviceRead.reconnected: true`.
After the first answer it does not connect again: the read fails.

### An app without a frame

One time, the first read after a fresh install gave an app of 0 x 0 points without
its elements, and `ui` returned it as a success. The state did not come back in 8
new installs and after 12 minutes without a read, so its cause is not known. Now
such an app is read again, 8 times in 2 s, and then the command fails with
`device_read_failed`.

### An app without elements

On the Home Screen of an iPad (iPadOS 26.7.4) with the App Library in the Dock,
the device names `DockFolderViewService` as the app in front. This has a frame
but no elements, and the icons belong to another app. `ui` returned an empty
outline as a success. Now `ui` of the whole screen fails with `nothing_to_read`
when the read was complete and the app has no elements. `wait`, `scroll` and the
watch after an action still accept such a screen, because a page can be empty
while it loads. To read the icons is a later step.

### The older read

When the new read cannot start, `ui` uses the audit service, and the output has
the reason in the advisory `device_positions_unavailable`. This applies to
versions of iOS that were not verified (all but 26 and 27) and to a Mac that
does not have the classes above. `SIM_USE_DEVICE_READ=audit` always uses it;
`SIM_USE_DEVICE_READ=frames` also uses the new read on other versions.

## Tap on an element

`tap` with `#<id>`, a label, a value, a type or `--frame` uses one session for
these steps:

1. Read the screen, and select the element with the rules of the simulator. If a
   web page is not complete, select nothing (`web_page_incomplete`): the missing
   element can have the same name, and step 2 cannot tell that.
2. Ask the device which element is at the touch point.
3. Accept only the element, or a part of it, in the same process. If the point
   has a different element, send nothing (`target_not_at_point`). An element
   that `--value` selected must still have the value (`target_changed`).
   Two cases are below, under "Parts that a hit test does not name".
4. End the session, and send the touch with the input helper of
   [067](../067-device-input-helper/002-coordinate-input.md).

If the read or the helper is not available on this Mac or this version of iOS,
the element gets the accessibility action of the audit service, and the output
says so (`activated_without_touch`). A failure of the device, for example a
locked screen or a closed connection, does not cause this: the older service
finds the element again, and the screen can be different by then. `ui` only
reads, so it uses the older service also after such a failure. `ios-device tap` always uses the accessibility action.

`tap @N`, `wait` and the watch after an action are in [002](002-actions.md).

### Parts that a hit test does not name

Step 3 refused two controls that a person can tap. Measured on iPadOS 26.7.4
and iOS 27.

- **A button in a search bar.** When the bar is one element and its clear
  button another one, `ui` lists both, but a hit test on the button gives the
  bar. No attribute tells that they belong together. Accept a hit on an element
  with the trait `SearchField` or `TextEntry` for a `Button` that is completely
  in its frame, in the same process. The advisory `outer_control_at_point` names
  the element that the device gave. Other elements stay refused: the frames do
  not tell a button in an element from one behind it. If a button of a list is
  behind a search bar, the touch opens the keyboard and does nothing else.
- **A web checkbox or radio button.** Its frame includes its text, so its middle
  is on that text, or on a link in it. Try the start of the frame, where the box
  is, and touch there if the hit test gives the control. A page can hide the box
  and draw its own. Then accept a hit on text that is a part of the name and in
  the frame of the control. A link stays refused. Such a control has no children
  in a web page, so a link in its text is always beside it in the list.

A hit test on a web page does not notice the empty part of a cover: it gives
what is behind it. This is the same for all elements of a page. When text of the
cover is at the touch point, the tap is refused.

## Limits

- **Web content on iOS 27.2.1.** After a scroll, the elements of a web page are
  0.7 to 1.5 points below their place. The device itself reports it so. It did
  not occur on iPadOS 26.7.4. `ui` lists the positions as read: the difference
  is not the same for all elements, so there is no correction for a full page.
- **Elements of a web page that the device does not list.** `ui` corrects the
  list, see [001](001-web-pages.md).
- **Elements that an app hides** from accessibility are not found. The search of
  the simulator with many hit tests is not used here.

## Decisions

| Decision | Reason |
| --- | --- |
| Request the children one time (attribute 8, not also 9). | Both were equal in all 2405 elements that were recorded. |
| Do not use the dump that the device sends on its own. | It has no identifiers, which `#<id>` needs, and the device can send it two times. |
| Find the port with `nettop`. | `devicectl` does not show it. A scan of the ports takes longer and is not certain. |
| Keep the older read. | The new service is private and can change with a version of iOS. |
