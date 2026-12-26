// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import Foundation

/// How both builds run the root command and report a wrong command line.
public enum CommandLineEntry {
    /// `AsyncParsableCommand.main()`, plus the `--json` envelope for errors
    /// of the parser and of `validate()`. Those come before `run()`, which
    /// writes the envelope of all later errors.
    public static func run<Root: AsyncParsableCommand>(_: Root.Type) async {
        var command: ParsableCommand
        do {
            command = try Root.parseAsRoot()
        } catch {
            // `--help` and `--version` are thrown too, and stay plain text.
            if Root.exitCode(for: error) != .success {
                // The width of the terminal must not break lines in JSON.
                writeEnvelope(UsageError(text: Root.fullMessage(for: error, columns: 100_000), message: Root.message(for: error)))
            }
            Root.exit(withError: error)
        }
        do {
            if var asyncCommand = command as? AsyncParsableCommand {
                try await asyncCommand.run()
            } else {
                try command.run()
            }
        } catch {
            Root.exit(withError: error)
        }
    }

    /// Ends the process for a mistake that is found before the parser runs.
    public static func exit(usageError text: String) -> Never {
        writeEnvelope(UsageError(text: text))
        OutputStreamWriter.write(text, to: .standardError)
        Darwin.exit(ExitCode.validationFailure.rawValue)
    }

    private static func writeEnvelope(_ error: UsageError) {
        guard UsageError.wantsJSON(CommandLine.arguments.dropFirst()) else { return }
        JSONEnvelopeWriter.writeError(error)
    }
}
