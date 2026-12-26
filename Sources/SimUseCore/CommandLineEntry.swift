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
                writeEnvelope(isUsage(error, of: Root.self)
                    ? usageError(error, of: Root.self)
                    : CLIError(errorDescription: Root.message(for: error)))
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

    private static func writeEnvelope(_ error: @autoclosure () -> Error) {
        guard UsageError.wantsJSON(CommandLine.arguments.dropFirst()) else { return }
        JSONEnvelopeWriter.writeError(error())
    }

    /// False for a `validate()` that looks for the device and finds none:
    /// the command line is right, and the exit code is not the one for usage.
    private static func isUsage<Root: ParsableCommand>(_ error: Error, of _: Root.Type) -> Bool {
        Root.exitCode(for: error) == .validationFailure
    }

    /// The parser stops at a `--json` that the root or a namespace does not
    /// have, also when the real mistake is another one, such as a command
    /// that does not exist. Then parse again to find what to correct.
    private static func usageError<Root: ParsableCommand>(_ error: Error, of _: Root.Type) -> UsageError {
        func describe(_ error: Error) -> UsageError {
            // The width of the terminal must not break lines in JSON.
            UsageError(text: Root.fullMessage(for: error, columns: 100_000), message: Root.message(for: error))
        }
        func rejectsJSON(_ error: Error) -> Bool {
            Root.message(for: error).hasPrefix("Unknown option '--json'")
        }
        guard rejectsJSON(error) else { return describe(error) }

        let arguments = CommandLine.arguments.dropFirst()
        let command = arguments.prefix { $0 != "--" }.filter { $0 != "--json" }
        let values = arguments.drop { $0 != "--" }
        do {
            _ = try Root.parseAsRoot(command + ["--json"] + values)
            return UsageError(message: "`--json` must come after the command.", hint: "For example: `sim-use ui --json`.")
        } catch where !rejectsJSON(error) && isUsage(error, of: Root.self) {
            return describe(error)
        } catch {}
        do {
            let parsed = try Root.parseAsRoot(command + values)
            if !type(of: parsed).configuration.subcommands.isEmpty {
                return UsageError(message: "`--json` needs a command.", hint: describe(error).hint)
            }
        } catch where isUsage(error, of: Root.self) {
            return describe(error)
        } catch {}
        // The command does not have the flag.
        return describe(error)
    }
}
