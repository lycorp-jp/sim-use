// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import SimUseCore

package struct AndroidKeyCommand<Keys: HIDKeyOptions>: SimUseExecutableCommand {
    package static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: Keys.verb, abstract: Keys.summary)
    }

    @OptionGroup var keys: Keys
    @OptionGroup var device: AndroidDeviceOptions
    @OptionGroup var json: JSONOutputOptions

    package init() {}
    package var jsonOutput: Bool { json.enabled }
    package var simulatorUDIDForDaemon: String? { device.resolved }
    package var daemonAllowsTransientRetry: Bool { false }

    package func validate() throws {
        _ = try keys.action
    }

    package mutating func resolveDeferredArguments() throws {
        try device.resolve()
        try AndroidCommandDeviceValidation.requireAndroid(serial: device.resolved, verb: Keys.verb)
    }

    package struct ExecutionResult: Codable {}
    package func format(_ result: ExecutionResult) -> CommandOutput { .empty }

    package func execute() async throws -> ExecutionResult {
        try await AndroidKeyboard.send(keys.action, serial: device.resolved)
        return ExecutionResult()
    }
}
