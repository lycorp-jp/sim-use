// SPDX-License-Identifier: Apache-2.0
import DeviceInputProtocol
import Foundation
import Testing

/// The rules for a helper process that stays. The device itself is covered by
/// IOSDeviceInputE2ETests.
@Suite("Resident input helper: when a process can send")
struct ResidentInputTests {
    private func connection(_ address: String) throws -> DeviceState.Connection {
        try DeviceState.connection(details: Data(#"""
        {"result":{"properties":{"connection":{"transportType":"wired","tunnelIPAddressString":"\#(address)"},
        "hardware":{"deviceType":"iPad"},"software":{"osVersionNumber":{"stringValue":"26.7.4"}}}}}
        """#.utf8))
    }

    private func used() throws -> ResidentInput {
        var resident = ResidentInput()
        _ = resident.succeeded(connection: try connection("a"), servicePID: 7, pid: 1)
        return resident
    }

    @Test("only the first input makes the service slower")
    func firstInput() throws {
        var resident = ResidentInput()
        #expect(!resident.needsServiceCheck)
        // The service starts on demand, so it is normal that it does not run.
        #expect(resident.refusal(connection: try connection("a"), servicePID: nil) == nil)
        #expect(resident.loss(servicePID: 7) == nil)
        let first = resident.succeeded(connection: try connection("a"), servicePID: 7, pid: 1)
        #expect(first == .init(pid: 1, isFirstInput: true, isReusable: true))
        #expect(resident.needsServiceCheck)
        #expect(resident.refusal(connection: try connection("a"), servicePID: 7) == nil)
        #expect(resident.succeeded(connection: try connection("a"), servicePID: 7, pid: 1)
            == .init(pid: 1, isFirstInput: false, isReusable: true))
    }

    @Test("a service that started again or stopped is found before the input", arguments: [8, nil])
    func restartedService(pid: Int?) throws {
        var resident = try used()
        let refusal = try #require(resident.refusal(connection: try connection("a"), servicePID: pid))
        #expect(refusal.code == .helperOutdated)
        #expect(!resident.failed(refusal, pid: 1).isReusable)
        // For another command that still reaches this process.
        #expect(resident.refusal(connection: try connection("a"), servicePID: 7)?.code == .helperOutdated)
    }

    @Test("a cable that was connected again needs a new process")
    func otherConnection() throws {
        #expect(try connection("a").tunnelAddress == "a")
        #expect(try used().refusal(connection: try connection("b"), servicePID: 7)?.code == .helperOutdated)
    }

    @Test("a service that stops during the input leaves the result unknown", arguments: [8, nil])
    func lossDuringInput(pid: Int?) throws {
        var resident = try used()
        let loss = try #require(resident.loss(servicePID: pid))
        #expect(loss.code == .outcomeUnknown)
        #expect(!resident.failed(loss, pid: 1).isReusable)
        #expect(try used().loss(servicePID: 7) == nil)
    }

    @Test("a refusal by the device keeps the process, but only after it was useful")
    func refusalByDevice() throws {
        let locked = DeviceInputFailure(.deviceLocked, "locked")
        var resident = try used()
        #expect(resident.failed(locked, pid: 1).isReusable)
        #expect(resident.refusal(connection: try connection("a"), servicePID: 7) == nil)
        var unused = ResidentInput()
        #expect(!unused.failed(locked, pid: 1).isReusable)
    }

    @Test("the first input must start the service")
    func serviceDidNotStart() throws {
        var resident = ResidentInput()
        let loss = try #require(resident.loss(servicePID: nil))
        #expect(loss.code == .outcomeUnknown)
        #expect(!resident.failed(loss, pid: 1).isReusable)
    }
}
