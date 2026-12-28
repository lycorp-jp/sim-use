// SPDX-License-Identifier: Apache-2.0
import DeviceInputProtocol
import Foundation
import iOSDeviceBackend
import iOSSimBackend
import SimUseCore

struct TextCommandResult: Codable, CommandAdvisoryProviding {
    var settle: ActionObservation?
    var verification: TextVerification?
    var commandAdvisory: CommandAdvisory?
    enum CodingKeys: CodingKey { case settle, verification }

    var output: CommandOutput {
        if let verification { return .line(verification.message) }
        return CommandOutput.empty.adding(settle)
    }
}

struct DeviceText {
    /// Only a paste permission prompt needs a read of all elements.
    typealias Read = (_ allElements: Bool) async throws -> DeviceTextScreen
    let read: Read
    let stage: (String) async throws -> Void
    let send: (DeviceKeyboard) async throws -> CommandAdvisory?

    static func sequences(_ text: String) throws -> [DeviceKeyboard] {
        guard !text.isEmpty else { throw CLIError(errorDescription: "No text to type. Nothing was sent.") }
        guard text.utf8.count <= 1024 else {
            throw CLIError(errorDescription: "Type at most 1024 printable ASCII characters. Nothing was sent. Use `paste` for longer text.")
        }
        var batches = [DeviceKeyboard]()
        var keys = [DeviceKeyboard.Key]()
        var remaining = DeviceKeyboard.capacity
        for character in text {
            let key = KeyEvent.keyCodeForString(String(character))
            guard let byte = character.asciiValue, (32...126).contains(byte), key.keyCode != 0 else {
                throw CLIError(errorDescription: "Only printable US ASCII can be typed. Nothing was sent. Use `paste` for other text.")
            }
            let cost = key.shift ? 2 : 1
            if cost > remaining {
                batches.append(.type(keys))
                keys = []
                remaining = DeviceKeyboard.capacity
            }
            remaining -= cost
            keys.append(.init(usage: UInt32(key.keyCode), shift: key.shift))
        }
        return batches + [.type(keys)]
    }
}

extension DeviceText {
    static func screen(_ udid: String, verb: String, allElements: Bool) async throws -> DeviceTextScreen {
        do {
            return try await DeviceScreenReader.withScreen(of: udid) { screen in
                try await screen.session { session in
                    let focused = try await session.editingField().map {
                        DeviceTextScreen.Focused(
                            app: $0.app, element: try JSONDecoder().decode(AccessibilityElement.self, from: $0.element),
                            identity: $0.identity, isEmpty: $0.isEmpty)
                    }
                    guard focused == nil || allElements else { return DeviceTextScreen(roots: [], focused: focused) }
                    let snapshot = try await session.snapshot()
                    guard focused != nil || snapshot.isComplete else {
                        throw DeviceTextFailure("web_page_incomplete", "The web page could not be read completely. Nothing was sent.", "Check the page with `sim-use ui`.")
                    }
                    return DeviceTextScreen(
                        roots: try JSONDecoder().decode([AccessibilityElement].self, from: snapshot.elements), focused: focused)
                }
            }
        } catch let error as DeviceScreenReader.Unavailable {
            throw TargetCapabilityError.physicalIOS(verb: verb, reason: "The device cannot be read with positions. \(error.reason). Nothing was sent.",
                                                     alternative: "Check the connection and run `sim-use ui` with the frame reader.")
        }
    }

    static func run(_ text: String, udid: String, paste: Bool, noWait: Bool) async throws -> TextCommandResult {
        let lock = paste ? try await PasteboardLock.acquire() : nil
        defer { withExtendedLifetime(lock) {} }
        let input = DeviceText(
            read: { try await screen(udid, verb: paste ? "paste" : "type", allElements: $0) },
            stage: { try await SimulatorPasteboard.stageOnDevice($0, udid: udid) },
            send: { try await IOSDeviceInput.send(.keyboard($0), udid: udid) })
        return try await input.perform(text, paste: paste, noWait: noWait)
    }

    func perform(_ text: String, paste: Bool, noWait: Bool) async throws -> TextCommandResult {
        guard !text.isEmpty else { throw CLIError(errorDescription: "No text was supplied. Nothing was sent.") }
        let batches = paste ? [DeviceKeyboard.paste] : try Self.sequences(text)
        let target = try await read(false).field()
        if paste { try await stage(text) }
        var advisories = [CommandAdvisory]()
        for (index, batch) in batches.enumerated() {
            do {
                try Task.checkCancellation()
                if let advisory = try await send(batch), !advisories.contains(advisory) { advisories.append(advisory) }
            } catch {
                // A refusal of a later batch is not a refusal of the whole text.
                if index == 0, let error = error as? IOSDeviceInputError, error.code != "outcome_unknown" { throw error }
                let after = try? await readBack(allElements: false)
                let count = after.flatMap { target.prefixCount($0, text: text) }
                let progress = count.map { "The field shows an insertion of \($0) characters." } ?? "The number of characters inserted is unknown."
                throw DeviceTextFailure("outcome_unknown", "Stopped at sequence \(index + 1) of \(batches.count). \(progress)")
            }
        }
        var result = TextCommandResult(verification: .skipped, commandAdvisory: CommandAdvisory.merged(advisories))
        guard !noWait else { return result }
        let after: DeviceTextScreen?
        do { after = try await readBack(allElements: paste) } catch {
            // A read error can say 'nothing was sent'. That is no longer true.
            throw DeviceTextFailure("outcome_unknown", "Input sent, but the screen could not be read afterwards.")
        }
        if let after { result.verification = try target.verify(after, text: text, paste: paste) }
        else { result.verification = .timeout }
        return result
    }

    /// The device can stop responding during a read. Do not wait for a
    /// blocked service call to finish when the verification deadline passes.
    func readBack(allElements: Bool, limit: Duration = .seconds(5)) async throws -> DeviceTextScreen? {
        let (stream, result) = AsyncThrowingStream<DeviceTextScreen, Error>.makeStream()
        let reader = Task {
            do { result.yield(try await read(allElements)); result.finish() }
            catch { result.finish(throwing: error) }
        }
        let timer = Task { try await Task.sleep(for: limit); result.finish() }
        defer { timer.cancel(); reader.cancel() }
        var iterator = stream.makeAsyncIterator()
        return try await iterator.next()
    }
}
