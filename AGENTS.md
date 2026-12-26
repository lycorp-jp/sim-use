# Working on sim-use

sim-use is a CLI that AI agents use to see and operate iOS Simulators, Android devices and emulators, and physical iPhones and iPads. The caller often has no other view of the screen. So sim-use must not report an action that did not happen, must not repeat an action that possibly happened, and must say in each error what the caller can do next.

This file has what the code does not show. The modules are in `Package.swift` and `make help` lists the build and test targets; `sim-use --help` lists the CLI commands. The reasons behind each design are in `docs/ai/`: before you change an area, find its entry in `docs/ai/README.md` and read it. `CONTRIBUTING.md` has the commit and file rules; each commit needs a DCO sign-off (`git commit -s`).

## Design rules

- **Report an unknown outcome; do not retry it.** When a request possibly reached the device, return an error that tells the caller to look at the screen. Retry only when you know that the action did not run (`docs/ai/001`, `docs/ai/012`).
- **Wait for a state, with a deadline.** Android and the simulators apply changes asynchronously, so a value that you read back can change a moment later. A fixed delay is too short on a slow machine and wastes time on a fast one (`docs/ai/012`, `docs/ai/015`).
- **Keep iOS and Android symmetric where they do the same thing.** Shared options and common `--json` fields are the same at the top level, under `ios` and under `android`. Options for one platform, such as `android type --clear`, are intentional: keep them, and say in the help which platform they are for. Put shared options in one `OptionGroup`, because copies drift apart (`docs/ai/004`).
- **Keep the platform boundaries.** `SimUseCore` and `AndroidBackend` also build on Linux. `SimUseVideo` serves both platforms, so it uses neither the FB* frameworks nor adb.

## Traps

- **Success from the simulator is not proof.** The input path has no acknowledgment from the app, so a tap can exit with 0 and do nothing. Read the screen again to confirm an effect, in tests and when you try a change.
- **Keep simulator input on the per-device daemon by default.** For stdin or a file, read it in the client and forward the content. An explicit `SIM_USE_NO_DAEMON=1` can send directly after negotiation. Do not skip the DTUHID handshake or drain, guess the transport from a process list or replay an uncertain send (`docs/ai/006-xcode27-support/002-static-libraries.md`).
- **The daemon can run old code.** Two builds of the same commit report the same version, so the daemon of the old build stays. Run `.build/debug/sim-use daemon stop --device <id>` before you try a new build. `--all` also stops the sessions of other work on the machine.
- **Portrait hides coordinate errors.** On iOS, accessibility frames rotate with the app, but touch input and screenshots use the native portrait screen. Test each change to coordinates in landscape too (`docs/ai/002`).
- **A skipped E2E suite looks green.** `swift test --filter TapTests` skips the suite, prints "passed" and exits with 0, because the E2E variables are not set. Use the runners below.
- **Child process output can lose its end.** Use `StreamCollector`, which returns all that the child wrote before it exited.
- **Some directories are generated.** Edit `skills/sim-use/`, not `Sources/SimUse/Resources/skills/`. Change idb with a patch in `patches/idb/`, because `scripts/build.sh` resets `idb_checkout/`.

## What must change together

- **Command or option:** `README.md` and `skills/sim-use/`. If the skill then needs a newer CLI, also raise `MINIMUM_SIM_USE_VERSION` in `skills/sim-use/scripts/preflight.py` and extend `PreflightScriptTests`.
- **Bridge APK (`bridge/`):** raise `versionCode` and `versionName` for each APK change. Raise `PROTOCOL_VERSION` and `BridgeClient.expectedProtocolVersion` together, and only when the change breaks the wire format.
- **E2E suite:** add it to the list in `scripts/test-runner.sh` or `scripts/test-runner-android.sh`, and to the table in `scripts/e2e-changed.sh` with a case in `Tests/E2EChangedPlanTests.swift`. A new verb needs the same table entry. The runners do not find new suites, and nothing reports a missing one.
- **Large feature, contract change or difficult root cause:** a record in `docs/ai/`, started before the code. The `write-ai-docs` skill has the procedure.
- **Changelog:** leave `CHANGELOG.md` alone in a pull request. The release writes it from the merged pull requests, so describe the effect on users in the pull request body.

## Build

Use `make build` and `make test`. They first copy `skills/sim-use/` into the package; a plain `swift build` passes with an old or missing copy. Two inputs are not in git:

- `build_products/` (the idb frameworks): `./scripts/build.sh dev` makes it, in about 30 minutes. It works only with the Xcode version that built it. A second worktree can link to an existing copy; do not run `build.sh dev` or `build.sh clean` there, because they replace the link.
- The bridge APK: `./scripts/build-bridge.sh` makes it. Without it the build passes, but `android init` fails. Run it again after each change in `bridge/`. `bridge/README.md` lists the necessary tools.

## Test

A change is ready when `make test` passes and you saw the changed behavior on a simulator or an emulator. CI has no device, so only a local run can find a device problem.

```bash
make e2e-changed                                   # E2E suites for the files you changed; ARGS=--print shows them
./scripts/test-runner.sh TapTests                  # one iOS suite, or Suite/test
./scripts/test-runner-android.sh AndroidTapTests   # one Android suite
```

- The full suites (`make e2e`) take more than half an hour, so they are for a release.
- The runners select a default device. If more than one is open, set `SIMULATOR_UDID` or `ANDROID_SERIAL` to the one that you started. Do only one E2E run at a time on a machine.
- Some E2E tests fail only in a long run or on a busy machine. Before you connect a failure to your change, run the test alone, and run it on `main`.
- For an intermittent bug, find a way to make it occur, then compare the number of failures before and after the fix. One pass proves nothing.
- For Android video, start the emulator with `-no-window`. When its window is hidden, `screenrecord` gives almost no frames, and the E2E suites cannot find this (`docs/ai/005`).

These commands have effects outside the repository, so run them only when the user asked for that effect:

- `make e2e-matrix` quits Device Hub and shuts down all open simulators.
- `scripts/dev-install.sh` replaces the `sim-use` on `PATH`.
- `make eval` costs API money.
- A command on a physical device operates a phone that a person uses.
