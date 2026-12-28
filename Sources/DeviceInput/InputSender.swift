// SPDX-License-Identifier: Apache-2.0
import DeviceInputProtocol
import FBDeviceHID
import Foundation

/// Sends one input, and refuses it when the device cannot take it now.
struct InputSender {
    let request: DeviceInputRequest
    /// Nil for a helper that ends after this input.
    var resident: ResidentInput?

    /// CoreDevice drops an input that is still on its way when the process ends.
    private static let deliveryTime = Duration.milliseconds(500)

    func send() async throws(DeviceInputFailure) -> (reply: DeviceInputReply, connection: DeviceState.Connection) {
        let udid = request.udid
        let lockState = Task { try await Self.deviceInfo("lockState", udid: udid) }
        let state = StateBox()
        // At the same time as the other queries, so that it does not add its time.
        let service = resident?.needsServiceCheck == true ? Task { try? await Self.servicePID(udid: udid) } : nil
        let hid = DeviceHIDCommands(udid: udid) { [request, resident] details, displays in
            let current = try DeviceState(details: details, displays: displays, lockState: try await lockState.value)
            if let refusal = current.refusal(of: request) { throw refusal }
            if let refusal = resident?.refusal(connection: current.connection, servicePID: await service?.value) { throw refusal }
            await state.set(current)
        }
        do {
            try await perform(with: hid)
        } catch let failure as DeviceInputFailure {
            throw failure
        } catch DeviceHIDError.inputMayHaveApplied(let cause) {
            throw .outcomeUnknown(cause.localizedDescription)
        } catch let error as DeviceHIDError {
            if case .liveUncertain = error { throw .outcomeUnknown(error.localizedDescription) }
            throw DeviceInputFailure(.inputFailed, "\(error.localizedDescription). No input was sent.")
        } catch {
            throw DeviceInputFailure(.inputFailed, "\(error.localizedDescription) No input was sent.")
        }
        guard let before = await state.value else { throw .outcomeUnknown("The state of the device was not checked.") }

        // An unplugged device can lose the input, and CoreDevice does not report it.
        async let delivery: Void? = try? Task.sleep(for: Self.deliveryTime)
        async let serviceAfter = try? Self.servicePID(udid: udid)
        let after = try? DeviceState.connection(details: await Self.deviceInfo("details", udid: udid))
        await delivery
        guard after == before.connection else {
            throw .outcomeUnknown("The connection to the device changed while the input was sent.")
        }
        // For a helper that ends now it is only for an advisory: without it, the input is still good.
        let servicePID = await serviceAfter
        if let loss = resident?.loss(servicePID: servicePID) { throw loss }
        return (DeviceInputReply(osVersion: before.osVersion, inputServicePID: servicePID), before.connection)
    }

    private func perform(with hid: DeviceHIDCommands) async throws {
        switch request.input {
        case .tap(let point, let hold):
            try await hid.touch(DeviceHIDTouchSequence([
                .down(x: point.x, y: point.y), .delay(hold ?? 0.05), .up(x: point.x, y: point.y),
            ]))
        case .swipe(let start, let end, let duration, let delta):
            // idb accepts 256 events: at most 125 steps of two events each.
            let distance = hypot(end.x - start.x, end.y - start.y)
            try await hid.touch(.swipe(
                start.x, yStart: start.y, xEnd: end.x, yEnd: end.y, delta: max(delta, distance / 125), duration: duration))
        case .pinch(let center, let radius, let scale, let duration):
            try await hid.touch(.pinch(x: center.x, y: center.y, scale: scale, duration: duration, radius: radius))
        case .keyboard(let keyboard):
            let events = keyboard.events.map { event -> DeviceHIDKeyEvent in
                switch event {
                case .down(let key): .down(key)
                case .up(let key): .up(key)
                case .delay(let milliseconds): .delay(Double(milliseconds) / 1000)
                }
            }
            try await hid.keys(DeviceHIDKeySequence(events))
        case .home:
            try await hid.button(.home)
        }
    }

    private actor StateBox {
        private(set) var value: DeviceState?
        func set(_ state: DeviceState) { value = state }
    }

    private static func servicePID(udid: String) async throws -> Int {
        guard let pid = try DeviceState.inputServicePID(processes: await deviceInfo("processes", udid: udid)) else {
            throw DeviceInputFailure(.deviceUnreadable, "The input service of the device does not run.")
        }
        return pid
    }

    private static func deviceInfo(_ name: String, udid: String) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(with: Result { try runDevicectl(name, udid: udid) })
            }
        }
    }

    private static func runDevicectl(_ name: String, udid: String) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["devicectl", "device", "info", name, "--device", udid, "--timeout", "10", "--quiet", "--json-output", "-"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw DeviceInputFailure(.deviceUnreadable, "`devicectl device info \(name)` failed with exit code \(process.terminationStatus).")
        }
        return data
    }
}
