// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
@testable import SimUse
import Foundation
import SimUseCore
import Testing

@Suite("iOS Simulator app commands")
struct IOSSimAppCommandsTests {
    @Test("the reason of simctl comes without its headers and repeats")
    func reason() {
        #expect(Simctl.reason(in: """
        An error was encountered processing the command (domain=NSPOSIXErrorDomain, code=2):
        Simulator device failed to install the application.
        Unhandled error domain NSPOSIXErrorDomain, code 2
        Underlying error (domain=NSPOSIXErrorDomain, code=2):
        \tlstat of /x.app failed: No such file or directory
        \tUnhandled error domain NSPOSIXErrorDomain, code 2
        """) == "lstat of /x.app failed: No such file or directory")
        #expect(Simctl.reason(in: "xcrun: error: no simctl\n") == "xcrun: error: no simctl")
    }

    @Test("the runner gives the output, or the exit code with the reason")
    func run() throws {
        #expect(try Simctl.run(["echo hi"], executable: ["/bin/sh", "-c"]) == Data("hi\n".utf8))
        let failure = #expect(throws: Simctl.Failure.self) { try Simctl.run(["echo why >&2; exit 3"], executable: ["/bin/sh", "-c"]) }
        #expect(failure?.code == 3 && failure?.reason == "why")
        let slow = #expect(throws: Simctl.Failure.self) { try Simctl.run(["exec sleep 5"], timeout: 0.2, executable: ["/bin/sh", "-c"]) }
        #expect(slow?.reason.contains("The result is unknown") == true)
    }

    @Test("the pid is the last word of the launch output")
    func pid() {
        #expect(IOSSimApps.launchedPid(in: "com.example.app: 91207\n") == 91207)
        #expect(IOSSimApps.launchedPid(in: "") == nil)
    }

    @Test("the top level keeps the arguments of the app apart from its own options")
    func parsing() throws {
        let command = try #require(try SimUse.parseAsRoot(["launch", "a.b", "--restart", "--", "--device", "x"]) as? Launch)
        #expect(command.appArguments == ["--device", "x"] && command.restart)
    }

    @Test("the device that the client adds for the daemon stays in front of the arguments of the app")
    func injectedDevice() throws {
        let tail = DeviceResolver.injectingDeviceIfNeeded(["launch", "a.b", "--", "-x"], device: "U")
        let command = try #require(try SimUse.parseAsRoot(tail) as? Launch)
        #expect(command.appArguments == ["-x"])
    }
}
