# docs/ai — design and decision records

This directory records how sim-use is built and why. Each numbered folder holds
one topic: the plan or investigation that came before the work, and the
decisions and results that came after it. Humans and agents read it to answer
"why is it built this way?" without a search through git history.

sim-use uses AI-docs-driven development: a substantial change starts with a
record here, and a decision is written down when it is made. The rules are in
the `write-ai-docs` skill (`.agents/skills/write-ai-docs/SKILL.md`).

## Structure

```
docs/ai/NNN-<slug>/
  000-plan.md            # before the work: background, goals, approach, alternatives
                         # (000-investigation.md when the work starts as a root-cause hunt,
                         #  000-design.md for a backfilled or design-only record)
  001-action.md          # after the work: what shipped, PRs, deviations from the plan
  002-<topic>.md         # amendments: follow-up work, review rounds, corrections
                         # (a design or investigation record that already holds its outcome
                         #  has no action log; its amendments start at 001)
  <name>.md              # no number = living document (guide, runbook, contract), kept current
```

- Numbers are three digits, in the order the topics started, and are never
  reused.
- A numbered file records what was true when it was written. When a later
  finding makes it wrong, add a dated note at the top or in **Amendments**
  that says what changed and where. Do not silently rewrite history.
- A file without a number is a living document. Update it in place when the
  behavior it describes changes.
- `README.md`, `AGENTS.md` and `skills/sim-use/` describe current behavior for
  users and agents. History and decisions go here.

## Index

| # | Entry | Anchor | Topic |
| --- | --- | --- | --- |
| 001 | [daemon-and-hid-lifecycle](001-daemon-and-hid-lifecycle/000-design.md) | 2026-06-05 | Per-device daemon: no double delivery, idle timer, boot-identity and transport-window gates on HID reuse, version and connection-identity gates. Amendment: [HID from short-lived processes on dtuhidd](001-daemon-and-hid-lifecycle/001-dtuhidd-short-lived-clients.md) (#154), [batch retry policy](011-device-hub-paste/005-batch-retry-policy.md) (#172), [no-daemon DTUHID refusal](001-daemon-and-hid-lifecycle/002-no-daemon-dtuhid-refusal.md) (#175), [concurrent dtuhidd peer](001-daemon-and-hid-lifecycle/003-dtuhidd-concurrent-peer.md), [silent client](001-daemon-and-hid-lifecycle/004-silent-client.md) |
| 002 | [ios-orientation-self-calibration](002-ios-orientation-self-calibration/000-design.md) | 2026-07-08 | AX-to-HID coordinate calibration for rotated simulators (#34, #38; downscaled devices #90, #92). Amendment: [gesture presets and `--coordinate-space`](002-ios-orientation-self-calibration/001-gesture-presets-and-coordinate-space.md) (#73, #74, #144) |
| 003 | [e2e-confidence-suite](003-e2e-confidence-suite/000-design.md) | 2026-07-11 | Layered E2E and agent-eval suites, gating model, pre-release checklist |
| 004 | [tap-optiongroup-consolidation](004-tap-optiongroup-consolidation/000-plan.md) | 2026-07-13 | Shared OptionGroups for the tap family; no more field-by-field forwarder copies |
| 005 | [video-capture-stack](005-video-capture-stack/000-design.md) | 2026-07-17 | H.264 capture for `record-video` and `stream-video`, the `SimUseVideo` boundary, MPEG-TS, the stdout sink, GIF export |
| 006 | [xcode27-support](006-xcode27-support/000-investigation.md) | 2026-07-22 | Xcode 27 / dtuhidd investigation, SimulatorKit path fix, idb bump migration. [Static inputs and upgrade checks](006-xcode27-support/001-static-inputs.md) · [Static libraries](006-xcode27-support/002-static-libraries.md) |
| 007 | [physical-ios-device-backend](007-physical-ios-device-backend/000-design.md) | 2026-08-10 | Physical iPhones and iPads over the accessibility audit daemon, devicectl screenshots, capability model, top-level routing |
| 008 | [linux-android-build](008-linux-android-build/000-design.md) | 2026-09-11 | Android-only Linux build, remote adb servers, connection-scoped daemon. Living guide: [linux-guide.md](008-linux-android-build/linux-guide.md) |
| 009 | [resizable-app-session](009-resizable-app-session/000-investigation.md) | 2026-10-09 | Xcode 27 Resize Mode: root cause, tier-1 guard (#150). Amendment: [touch and AX routing](009-resizable-app-session/001-touch-routing.md) |
| 010 | [display-routing](010-display-routing/000-plan.md) | 2026-10-16 | Route touch, AX, screenshots and video to the display that hosts the app (iPhone Duo inner display, Resize Mode #143); fold and rotate verbs; UI-space explicit coordinates; side-bar outline regions; Device Hub closed. Amendment: [overflowing content frames](010-display-routing/002-side-bar-content-overflow.md), [readable display names](010-display-routing/003-readable-display-names.md), [remove the wide-content gate](010-display-routing/004-remove-wide-content-gate.md), [cover screenshots](010-display-routing/005-cover-screenshot.md), [transient fold black screen](010-display-routing/006-transient-fold-black-screen.md), [Duo touch needs DTUHID](010-display-routing/007-duo-cover-indigo-touch.md), [Resize Mode discovery](010-display-routing/008-resize-discovery.md) |
| 011 | [device-hub-paste](011-device-hub-paste/000-investigation.md) | 2026-10-20 | CoreDevice ownership and verified simctl/CoreDevice staging; caret-preserving native-menu delivery, strict replacement and batch parity (#153). [Source review](011-device-hub-paste/source-review.md), [implementation plan](011-device-hub-paste/001-implementation-plan.md), [verified action log](011-device-hub-paste/002-action.md), [review hardening](011-device-hub-paste/003-review-hardening.md), [menu presence proof](011-device-hub-paste/004-menu-presence-proof.md), [batch retry policy](011-device-hub-paste/005-batch-retry-policy.md), [modal menu provenance](011-device-hub-paste/006-modal-menu-provenance.md), [web fields](011-device-hub-paste/007-web-fields.md) |
| 012 | [android-bridge-discovery](012-android-bridge-discovery/000-plan.md) | 2026-11-12 | Loopback port fallback, additive shell discovery, cold/failure recovery, safe action retries, and session generations (#185, #189). [Verification](012-android-bridge-discovery/001-action.md), [reproduction](012-android-bridge-discovery/reproduction.md), [review hardening](012-android-bridge-discovery/002-review-hardening.md), [shared session transitions](012-android-bridge-discovery/003-shared-session-lock.md), [IPv6 serials](012-android-bridge-discovery/004-ipv6-session-paths.md), [registration after an install](012-android-bridge-discovery/005-registration-after-install.md) |
| 013 | [type-stdin](013-type-stdin/000-plan.md) | 2026-11-18 | Exact UTF-8 stdin and private type diagnostics. |
| 015 | [android-type-focus-wait](015-android-type-focus-wait/000-investigation.md) | 2026-12-22 | Android `type` right after a tap: the bridge reports no focus and a refused write apart, and the CLI waits for the field. |
| 016 | [ui-baseline](016-ui-baseline/000-plan.md) | 2026-12-23 | Scored scenes for reading and tapping the screen, with answers from the app itself, and a comparison of two builds or tools. [First results](016-ui-baseline/001-first-results.md) |
| 017 | [alias-verification](017-alias-verification/000-plan.md) | 2026-12-23 | Verify numbered tap and long-press targets against the live UI. |
| 018 | [wait-verb](018-wait-verb/000-design.md) | 2026-12-23 | `wait`: read the screen until an element appears or goes away, or until the screen stops changing; one matcher and one loop for both platforms, no bridge change. |
| 019 | [action-settle](019-action-settle/000-design.md) | 2026-12-23 | Actions wait until the screen stops changing and print what differs from the last `ui`; five outcomes tell sent, seen and unknown apart; `--no-wait` for the old behaviour. |
| 020 | [tap-activation-point](020-tap-activation-point/000-investigation.md) | 2026-12-23 | A tap touches the activation point of an element and holds for 30 ms, so that a switch row turns its switch. |
| 021 | [platform-element-store](021-platform-element-store/000-investigation.md) | 2026-12-24 | The daemon kept the role that an element had when it was first read; each read now gets its own platform elements. |
| 022 | [batch-target-rest](022-batch-target-rest/000-investigation.md) | 2026-12-24 | A batch tap by name waits until its target stays at one place, so it does not hit the old page or a sheet that takes no touch yet. |
| 023 | [deep-read](023-deep-read/000-design.md) | 2026-12-24 | `ui` also reads the deeper tree that an app gives to a test client when the normal tree shows a sign that it has more, such as a map or a date picker; `--deep-read auto\|on\|off`. |
| 024 | [tree-cycles](024-tree-cycles/000-investigation.md) | 2026-12-24 | `ui` crashed while Control Center was open, because an element was its own child; the walk skips a child that is above itself. |
| 025 | [skill-updates](025-skill-updates/000-plan.md) | 2026-12-25 | Refresh unmodified user copies of the bundled skill on a release upgrade. [Verification](025-skill-updates/001-action.md), [release integrity](025-skill-updates/002-release-integrity.md) |
| 026 | [screenshot-points](026-screenshot-points/000-plan.md) | 2026-12-25 | An iOS Simulator screenshot has the size and the orientation of the `ui` coordinates; `--full-resolution` gives the raw image. |
| 027 | [android-webview](027-android-webview/000-investigation.md) | 2026-12-25 | Read a fresh Android WebView and show hints on unnamed web inputs. |
| 028 | [web-visible-elements](028-web-visible-elements/000-plan.md) | 2026-12-25 | `ui` completes a web page with the small controls that the hit-test search missed, from the list of visible elements that iOS keeps. |
| 029 | [android-paste](029-android-paste/000-investigation.md) | 2026-12-25 | Reject Android paste before it can change the clipboard. |
| 030 | [accessibility-tree-reader](030-accessibility-tree-reader/000-plan.md) | 2026-12-25 | sim-use sends its own accessibility requests to a simulator, without idb and the Mac elements of the framework; five idb patches are gone, and a request without an answer fails the read. |
| 031 | [cut-off-elements](031-cut-off-elements/000-plan.md) | 2026-12-25 | `ui` leaves out the rows that a panel cuts off and that a touch does not reach, and says how many. |
| 032 | [rounded-share-sheet](032-rounded-share-sheet/000-investigation.md) | 2026-12-25 | Locate share sheet actions when a hit-test crosses the rounded corners. |
| 034 | [scroll-until](034-scroll-until/000-plan.md) | 2026-12-25 | Scroll once or until a target appears on iOS Simulator and Android. |
| 035 | [tap-expect](035-tap-expect/000-design.md) | 2026-12-25 | `tap --expect` and `--expect-gone`: one command sends one tap and confirms its result, and sends nothing when the screen already shows it. |
| 037 | [app-commands](037-app-commands/000-plan.md) | 2026-12-25 | `launch`, `terminate` and `install` for the simulator and Android: the launch gives the first screen, and an app that sim-use stops is not reported as a crash. |
| 039 | [web-page-lost-after-scroll](039-web-page-lost-after-scroll/000-investigation.md) | 2026-12-25 | Keep the elements of a web page when the one that is checked is covered or moves. |
| 040 | [panel-edge-rows](040-panel-edge-rows/000-investigation.md) | 2026-12-25 | Check the outer rows of a clipped column on a simulator sheet. |
| 041 | [scroll-timeout](041-scroll-timeout/000-plan.md) | 2026-12-25 | Use the remaining search time to confirm each scroll. |
| 042 | [android-list-labels](042-android-list-labels/000-plan.md) | 2026-12-25 | Show passive labels on their Android list row in text UI output. |
| 043 | [android-init-settings](043-android-init-settings/000-investigation.md) | 2026-12-25 | Preserve enabled accessibility services and wait for Android to restore the global switch after an APK update. |
| 045 | [safari-collapsed-bar](045-safari-collapsed-bar/000-investigation.md) | 2026-12-26 | Leave out the web elements that the collapsed address bar of Safari covers, and those under the collapsed toolbar of `SFSafariViewController`. |
| 046 | [launch-front-app](046-launch-front-app/000-investigation.md) | 2026-12-25 | Wait for the launched app to come to the front before its first screen is read. |
| 047 | [preflight-recovery](047-preflight-recovery/000-plan.md) | 2026-12-25 | Limit preflight recovery to the selected device and show UI errors. |
| 048 | [covered-targets](048-covered-targets/000-plan.md) | 2026-12-25 | Refuse a numbered tap that another control in front would get, and do not list such elements. |
| 050 | [keyboard-wait](050-keyboard-wait/000-plan.md) | 2026-12-25 | Include keyboard reads in the wait after connecting a hardware keyboard. |
| 051 | [sheet-toolbar](051-sheet-toolbar/000-investigation.md) | 2026-12-25 | Recover missing buttons and the title in a sheet toolbar (#187). |
| 052 | [scroll-columns](052-scroll-columns/000-plan.md) | 2026-12-26 | On a wide page with panes side by side, `scroll` swipes the pane that repeats, or asks which one. |
| 053 | [landscape-input-view](053-landscape-input-view/000-plan.md) | 2026-12-26 | Verify landscape coordinates for custom input views on iPad (#192). [Verification](053-landscape-input-view/001-action.md) |
| 054 | [unnamed-remote-icons](054-unnamed-remote-icons/000-investigation.md) | 2026-12-26 | Do not say that elements have no place on the screen when only a small unnamed icon of another process lost its frame. |
| 055 | [more-below](055-more-below/000-plan.md) | 2026-12-26 | Say at the end of `ui` on Android that a list or page goes on below the screen. |
| 056 | [status-bar](056-status-bar/000-plan.md) | 2026-12-26 | Group passive iOS Simulator status items in text output. |
| 057 | [process-reminders](057-process-reminders/000-plan.md) | 2026-12-25 | Keep the first report of an app exit, but do not repeat a warning while the caller works in another app. |
| 058 | [landscape-alert](058-landscape-alert/000-plan.md) | 2026-12-26 | Put the elements of a system alert at their visible place on a landscape screen. |
| 059 | [orientation-from-simctl](059-orientation-from-simctl/000-plan.md) | 2026-12-26 | Ask simctl for the orientation when hit-tests and CoreDevice cannot give it. |
| 060 | [duo-landscape-alert](060-duo-landscape-alert/000-plan.md) | 2026-12-26 | Put the elements of a system alert at their visible place on the open iPhone Duo in landscape. |
| 061 | [duo-unturned-tree](061-duo-unturned-tree/000-plan.md) | 2026-12-26 | Put the elements of the home screen and other system screens at their visible place on the open iPhone Duo in landscape. |
| 062 | [off-screen-tap](062-off-screen-tap/000-plan.md) | 2026-12-26 | Refuse a tap on an element whose tap point is outside the screen, and say how to scroll to it. |
| 063 | [side-toolbar-taps](063-side-toolbar-taps/000-investigation.md) | 2026-12-26 | Report an uncertain web tap when the address bar opens beside a vertical toolbar. |
| 065 | [ios-more-below](065-ios-more-below/000-plan.md) | 2026-12-26 | Say at the end of `ui` on an iOS Simulator that a list goes on below the screen. |
| 066 | [json-usage-errors](066-json-usage-errors/000-plan.md) | 2026-12-26 | Give a wrong command line a `--json` envelope too (#125). |
| 067 | [device-input-helper](067-device-input-helper/000-plan.md) | 2026-12-26 | Build and install a separate program that sends touch and button input to a physical iPhone or iPad. [Input at a point](067-device-input-helper/002-coordinate-input.md) · [Helper that stays](067-device-input-helper/003-resident-helper.md) · [Old orientation](067-device-input-helper/005-stale-orientation.md) · [Field that gets the keys](067-device-input-helper/006-editing-field.md) |
| 068 | [web-link-placement](068-web-link-placement/000-plan.md) | 2026-12-26 | Check the position of a web link after a scroll before sending a tap. |
| 069 | [web-link-interior](069-web-link-interior/000-plan.md) | 2026-12-27 | Verify a reachable point inside a web link when its centre has no hit. |
| 070 | [device-ui-with-frames](070-device-ui-with-frames/000-plan.md) | 2026-12-27 | Read the elements of any app on a physical device with their positions. |
| 071 | [android-popup-page](071-android-popup-page/000-investigation.md) | 2026-12-28 | List the page together with an Android popup that lets touches through. |
| 072 | [android-screen-state](072-android-screen-state/000-investigation.md) | 2026-12-28 | Distinguish a sleeping device from an interactive Android lock screen. |
| 073 | [device-app-control](073-device-app-control/000-plan.md) | 2026-12-28 | Launch, stop, install and list running apps on a physical iPhone or iPad. |
| 074 | [keyboard-commands](074-keyboard-commands/000-plan.md) | 2026-12-28 | Use USB HID keyboard codes on the iOS Simulator and Android. |

## History

On 2026-10-14 the entries were numbered by the date their topic started.
`002`, `003`, `004`, `006` and `009` were first written as
`docs/ai/xxxx-<slug>/README.md`. `008` combines the former `docs/linux.md`
(now [linux-guide.md](008-linux-android-build/linux-guide.md)) with a design
record backfilled from #141 and #147. `001`, `005`, `007` and the amendment
`002/001` were backfilled on the same day from pull requests, issues, the code
and `CHANGELOG.md`; each backfilled file says so at the top.
