# Linux subprocess output and pipe hangups

## Reproduction

The [Linux job](https://github.com/lycorp-jp/sim-use/actions/runs/51551336646/job/159323883898)
failed on x86-64. The same Swift 6.3.3 image on arm64 Linux reproduced the
failure on `54dee7a`. Run the XCTest binary in a fresh process per attempt.

```sh
swift build --build-tests
.build/debug/SimUsePackageTests.xctest AndroidBackendTests.AdbRunnerTests/testRunKeepsTheOutputOfAShortCommand
```

Each invocation runs the production `Adb.run` 3,000 times using `/bin/echo`.
The test increases the number of opportunities for a race that can occur
within a single pipe. A real adb subprocess can also write and exit before
the reader sees its last bytes.

## Evidence

In 230 runs, seven trapped in `_dispatch_source_refs_finalize_unregistration`
and one crashed in `_dispatch_event_loop_drain`. Removing the detach at EOF
left three crashes in 90 runs, including the same trap. Two application
calls to detach are unnecessary for the failure.

- [FileHandle](https://github.com/swiftlang/swift-corelibs-foundation/blob/swift-6.3.3-RELEASE/Sources/Foundation/FileHandle.swift#L169-L192)
  serializes removal of the readability source under a lock.
- [The Linux event loop](https://github.com/swiftlang/swift-corelibs-libdispatch/blob/swift-6.3.3-RELEASE/src/event/event_epoll.c#L556-L617)
  can deliver readability and hangup for the same pipe in one pass.
  Readability wakes the target queue. The manager then marks the source for
  deletion before merging the hangup. The arm64 return address in the
  failing event loop is the call to merge that hangup.
- [Source invocation](https://github.com/swiftlang/swift-corelibs-libdispatch/blob/swift-6.3.3-RELEASE/src/source.c#L782-L791)
  can observe that flag and unregister the source while the manager is
  still delivering the hangup. [Event merging](https://github.com/swiftlang/swift-corelibs-libdispatch/blob/swift-6.3.3-RELEASE/src/source.c#L1101-L1119)
  then sees an unregistered source and tries to finalize it again.
  The [double-finalization trap](https://github.com/swiftlang/swift-corelibs-libdispatch/blob/swift-6.3.3-RELEASE/src/source.c#L591-L603)
  saw flags `0x80400001` in CI and locally, with `DSF_DELETED` set and
  `DSF_CANCELED` clear.

The explicit read source alone still trapped once in 70 attempts with
the duplicate writer disabled. Keeping the writer through cancellation
gave 230 passes in 230 attempts. A separate regression test checks the
order directly with `poll`, including release on the launch failure path.

## Decision

On Linux, give the read source a close-on-exec duplicate of the pipe
writer. Foundation closes the parent's original writer on spawn. The
duplicate prevents hangup until the cancellation handler runs, after
dispatch stops monitoring the pipe. Keep the reader alive until then too.
A failed launch can skip `finish()`, so deinitialization must also cancel.

Completion still follows the process exit or timeout. The final drain
must stay nonblocking because a writer is deliberately open. Waiting for
EOF here would also hang on a writer inherited by a grandchild. Keep the
Linux `waitUntilExit()` from #224 for the separate process-lifetime issue.

Each active stream uses one extra file descriptor. If duplication fails
(for example, at the descriptor limit), the reader still drains large
writes so the child can make progress. In that case the original hangup
race remains possible.
