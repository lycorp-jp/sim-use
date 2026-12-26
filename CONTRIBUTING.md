# Contributing to sim-use

Thanks for your interest in improving sim-use! This guide explains how to set
up a development environment, the conventions we follow, and the legal sign-off
every contribution needs.

By participating in this project you agree to abide by our
[Code of Conduct](CODE_OF_CONDUCT.md).

## Developer Certificate of Origin (DCO)

This project requires a [Developer Certificate of Origin](https://developercertificate.org/)
sign-off on every commit. The DCO is a lightweight way for contributors to
certify that they wrote, or otherwise have the right to submit, the code they
are contributing under the project's license (Apache License 2.0).

To sign off, add a `Signed-off-by` line to each commit message with your real
name and email address:

```
Signed-off-by: Jane Doe <jane.doe@example.com>
```

Git can add this automatically with the `-s` flag:

```bash
git commit -s -m "Fix tap selector disambiguation"
```

Alternatively, enable the bundled git hook so every commit is signed off
automatically — no need to remember `-s`:

```bash
git config core.hooksPath .githooks
```

Pull requests are checked by a DCO bot; commits missing a valid sign-off will
be flagged and must be amended (`git commit --amend -s`, or `git rebase
--signoff` for a series) before they can be merged.

All contributions are accepted under the terms of the [Apache License,
Version 2.0](LICENSE). You retain the copyright to your contribution; the
sign-off only certifies your right to submit it.

## Development environment

sim-use is a Swift package (`swift-tools-version:5.10`) targeting **macOS 14+**
and built with the **latest Xcode** toolchain. It drives the iOS Simulator
through static libraries built from [Meta's idb](https://github.com/facebook/idb),
and includes an optional Android backend whose device bridge is a separate
Gradle project under `bridge/`.

```bash
# Build the required static libraries and modules. They are not in git.
./scripts/build.sh dev

# Or use the Makefile shortcuts:
make build      # build the sim-use executable
make viewer     # build the bundled Viewer SPA (Tools/Viewer)
```

On macOS, `./scripts/build.sh verify-xcframeworks` checks the cached idb
inputs before a release build. Keep `build_products/XCFrameworks` (including
`idb-build.txt` and `libraries.txt`) and `build_products/PrivateHeaders`
together. The first directory keeps its CI cache name, but now contains
universal archives and toolchain-specific Swift and Clang modules. After an Xcode,
idb revision, patch or [input list](patches/idb/inputs.txt) change, run
`./scripts/build.sh dev` in a checkout with its own build directory. Do not
run it over a symlink to a shared cache. If the resolved header paths change,
use a fresh SwiftPM build directory to avoid stale Clang modules. See the
[idb upgrade checklist](docs/ai/006-xcode27-support/001-static-inputs.md).

The Android bridge APK and the Viewer SPA are build outputs, not source
artifacts — regenerate them locally with `scripts/build-bridge.sh` and
`scripts/build-viewer.sh` (or `make viewer`) when working on those surfaces.
`swift build` succeeds without them; the relevant commands print an actionable
"build it first" error if the artifact is missing.

See [`AGENTS.md`](AGENTS.md) for the design rules, the traps and the files that
must change together. `Package.swift` describes the modules.

## Testing

```bash
make test          # unit tests via swift test
make e2e           # both iOS + Android E2E in sequence (~20+ min; needs sim AND emulator)
make e2e-changed   # only the E2E suites that cover the files your branch changed
make e2e-ios       # iOS E2E against a booted simulator (~15 min for a full green run)
make e2e-android   # Android E2E against an emulator/device
```

For the full build-and-test harness (simulator setup, the SimUsePlayground app,
test-plan execution), use `./scripts/test-runner.sh` (run with `--help` for options
such as build-only / test-only modes and verbose output). The Android
counterpart is `./scripts/test-runner-android.sh`, driving the
`Playgrounds/Android` fixture app.

Agent-facing behavior (the bundled skill under `skills/sim-use/`) has its own
natural-language eval layer under `e2e/agent-evals/` — see its README. Run it
when you change skill prose or agent-visible output.

Please add or update tests for any behavior change, and make sure the suite
passes locally before opening a pull request.

## Coding conventions

- Match the style of the surrounding code; keep changes minimal and focused.
- Every new source file must carry an SPDX license header at the very top:
  ```swift
  // SPDX-License-Identifier: Apache-2.0
  ```
  (`#` comment form for shell/Gradle files, `//` for Swift/Kotlin/TypeScript.)
- Write clear commit messages. Use [Conventional Commits](https://www.conventionalcommits.org/)
  prefixes (`feat:`, `fix:`, `docs:`, `refactor:`, `test:`, `chore:`) where they fit.
- Keep cross-platform parity in mind: iOS and Android verbs aim to be
  behaviorally symmetric and share the same `--json` envelope shape.

## Submitting a pull request

1. Fork the repository and create a topic branch.
2. Make your change with tests, signed off per the DCO section above.
3. Run `make test` (and `make e2e-changed` if your change touches device
   behavior; it runs the E2E suites that cover the files you changed).
4. Open a pull request describing the motivation and the change. Link any
   related issue.

A maintainer will review your PR. Thanks for contributing!
