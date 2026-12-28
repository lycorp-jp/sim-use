// SPDX-License-Identifier: Apache-2.0
import DeviceInputProtocol
import Foundation
import SimUseCore

/// Coordinate and button input for physical devices, by the program
/// `sim-use-device-input`. One process of it stays for each device, because
/// each new one makes the input service of the device slower.
/// Work record: docs/ai/067-device-input-helper/003-resident-helper.md
public enum IOSDeviceInput {
    /// The input module takes only a shorter input.
    public static let maximumDuration = 5.0

    /// The versions of iOS on which the place of an input was measured.
    static let verifiedVersions: Set<String> = ["26", "27"]

    /// Returns an advisory when the input can be wrong although it was sent.
    public static func send(_ input: DeviceInputRequest.Input, udid: String) async throws -> CommandAdvisory? {
        guard isAppleSilicon else {
            throw IOSDeviceInputError(DeviceInputFailure(
                .unsupportedHost, "Input for a physical device needs a Mac with Apple silicon."))
        }
        let helper = Bundle.main.executableURL?.resolvingSymlinksInPath()
            .deletingLastPathComponent().appendingPathComponent("sim-use-device-input")
        let isResident = ProcessInfo.processInfo.environment["SIM_USE_NO_DAEMON"] != "1"
        return try await confirmed(DeviceInputRequest(udid: udid, input: input), appSize: {
            try await DeviceScreenReader.frontAppSize(of: udid)
        }, send: {
            try await send($0, helper: helper, residentDirectory: isResident ? DaemonPaths.defaultBaseDirectory : nil)
        })
    }

    /// The helper cannot read the app in front, and only an uncertain orientation needs it.
    static func confirmed(
        _ request: DeviceInputRequest, appSize: () async throws -> DeviceSize,
        send: (DeviceInputRequest) async throws -> CommandAdvisory?
    ) async throws -> CommandAdvisory? {
        do {
            return try await send(request)
        } catch let error as IOSDeviceInputError where error.failure.code == .orientationUnconfirmed {
            var request = request
            do {
                request.frontAppSize = try await appSize()
            } catch {
                throw withoutAppSize(error)
            }
            return try await send(request)
        }
    }

    /// Nothing was sent. An error that a turn does not repair keeps its code and hint.
    private static func withoutAppSize(_ error: Error) -> Error {
        let unavailable = error as? DeviceScreenReader.Unavailable
        let read = unavailable?.isFault == true ? unavailable?.failure : error as? DeviceReadError
        if let read, let code = DeviceInputFailure.Code(rawValue: read.code) {
            return IOSDeviceInputError(DeviceInputFailure(code, read.errorDescription ?? "", hint: read.hint))
        }
        guard unavailable != nil || read != nil else { return error }
        return IOSDeviceInputError(.staleOrientation(
            "The reported orientation of the screen can be old, and the size of the app in front could not be read"))
    }

    /// - Parameter residentDirectory: The place of the socket of the helper that
    ///   stays. Nil starts a helper for this input only.
    /// - Parameter startTimeout: The time that this helper has to start. After
    ///   it, a helper for one input sends the input.
    static func send(
        _ request: DeviceInputRequest, helper: URL?, timeout: Duration = .seconds(60),
        residentDirectory: URL? = nil, startTimeout: Duration = .seconds(5), home: URL = OutlineCache.homeDirectory
    ) async throws -> CommandAdvisory? {
        guard let helper, FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw IOSDeviceInputError(DeviceInputFailure(
                .helperMissing, "sim-use-device-input is not beside sim-use.", hint: reinstallHint))
        }
        let json = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        if let residentDirectory {
            let resident = ResidentHelper(udid: request.udid, helper: helper, directory: residentDirectory, startTimeout: startTimeout)
            if let reply = try await resident.send(json, timeout: timeout) {
                return try advisory(for: reply, udid: request.udid, home: home)
            }
            // It could not start, and nothing was sent.
        }
        let result = try await run(helper, request: Data(json.utf8), timeout: timeout)
        let reply = try? JSONDecoder().decode(DeviceInputReply.self, from: result.output)
        if let failure = reply?.failure { throw IOSDeviceInputError(failure) }
        // Only a complete confirmation is a success. The helper of another
        // build can give a different answer, and dyld stops the helper when the
        // frameworks of two Xcodes are mixed.
        guard let reply, result.isSuccess, reply.isConfirmation else {
            throw IOSDeviceInputError(.outcomeUnknown(
                "sim-use-device-input did not confirm the input (\(result.ending)). Run `\(helper.path) \(DeviceInputProtocol.version) check` to test this Mac."))
        }
        return try advisory(for: reply, udid: request.udid, home: home)
    }

    private static func advisory(for reply: DeviceInputReply, udid: String, home: URL) throws -> CommandAdvisory? {
        if let failure = reply.failure { throw IOSDeviceInputError(failure) }
        guard reply.isConfirmation, let osVersion = reply.osVersion else {
            throw IOSDeviceInputError(.outcomeUnknown("sim-use-device-input did not confirm the input."))
        }
        // The input was sent, so a count that cannot be stored must not fail the command.
        let use = reply.inputServicePID.flatMap {
            try? InputServiceUse.record(pid: $0, isNewHelper: reply.resident?.isFirstInput ?? true, udid: udid, home: home)
        }
        return CommandAdvisory.merged([use?.advisory(udid: udid), unverifiedVersion(osVersion)].compactMap { $0 })
    }

    private static func unverifiedVersion(_ version: String) -> CommandAdvisory? {
        guard !verifiedVersions.contains(version.components(separatedBy: ".")[0]) else { return nil }
        return CommandAdvisory(
            kind: .unverifiedOSVersion,
            message: "Input was not verified on iOS \(version). Check that it arrived at the correct place.")
    }

    fileprivate static let reinstallHint = """
    Install sim-use again, for example with `brew reinstall sim-use`, or extract the complete release archive again.
    """

    /// True also for an Intel build that Rosetta runs.
    private static var isAppleSilicon: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }

    private static func run(
        _ executable: URL, request: Data, timeout: Duration
    ) async throws -> (output: Data, isSuccess: Bool, ending: String) {
        let process = Process()
        process.executableURL = executable
        process.arguments = [DeviceInputProtocol.version, "send", "-"]
        // A sequence of key codes discloses the text just as an argument would.
        // Fill a small pipe before launch so an early exit cannot raise SIGPIPE.
        guard request.count <= 4096 else {
            throw IOSDeviceInputError(DeviceInputFailure(.usage, "The input request is too large. Nothing was sent."))
        }
        let input = Pipe()
        try input.fileHandleForWriting.write(contentsOf: request)
        try input.fileHandleForWriting.close()
        process.standardInput = input.fileHandleForReading
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // `waitUntilExit()` can wait forever when another thread started the process.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()
        let deadline = Task {
            try await Task.sleep(for: timeout)
            process.terminate()
        }
        defer { deadline.cancel() }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let data = output.fileHandleForReading.readDataToEndOfFile()
                exited.wait()
                let (isSignal, status) = (process.terminationReason == .uncaughtSignal, process.terminationStatus)
                continuation.resume(returning: (data, !isSignal && status == 0, "\(isSignal ? "signal" : "exit code") \(status)"))
            }
        }
    }
}

private extension DeviceInputReply {
    var isConfirmation: Bool { ok && version == DeviceInputProtocol.version && osVersion != nil }
}

public struct IOSDeviceInputError: LocalizedError, HintProviding, CodeProviding {
    let failure: DeviceInputFailure

    init(_ failure: DeviceInputFailure) { self.failure = failure }

    /// This Mac or this installation cannot send any input. Nothing was sent.
    public var isHostUnable: Bool {
        [.unsupportedHost, .helperMissing, .versionMismatch].contains(failure.code)
    }

    /// The device possibly got the input, or a part of it.
    public var isOutcomeUnknown: Bool { failure.code == .outcomeUnknown }

    public var errorDescription: String? { failure.message }

    public var hint: String? {
        failure.code == .versionMismatch ? IOSDeviceInput.reinstallHint : failure.hint
    }

    public var code: String { failure.code.rawValue }
}
