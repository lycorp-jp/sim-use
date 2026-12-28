// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore

/// Public entry point: the `sim-use android <sub>` namespace.
///
/// The unified top-level verbs (`describe-ui`, `tap`, `swipe`, …) route
/// to this backend internally based on UDID shape. The subcommands
/// registered here are the canonical Android-side implementations
/// each verb forwards into. Mirrors how iOSSimBackend lays out one
/// command per file under `Sources/iOSSimBackend/Verbs/`.
public struct AndroidCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "android",
        abstract: "Android-specific subcommands (init, describe-ui, devices, tap, …)",
        subcommands: [
            AndroidInitCommand.self,
            AndroidDevicesCommand.self,
            AndroidDescribeUICommand.self,
            AndroidPingCommand.self,
            AndroidTapCommand.self,
            AndroidSwipeCommand.self,
            AndroidTouchCommand.self,
            AndroidPasteCommand.self,
            AndroidKeyboardStateCommand.self,
            AndroidWaitCommand.self,
            AndroidGestureCommand.self,
            AndroidMultiTouchCommand.self,
            AndroidScrollCommand.self,
            AndroidButtonCommand.self,
            AndroidKeyCommand<KeyOptions>.self,
            AndroidKeyCommand<KeyComboOptions>.self,
            AndroidKeyCommand<KeySequenceOptions>.self,
            AndroidScreenshotCommand.self,
            AndroidLaunchCommand.self,
            AndroidTerminateCommand.self,
            AndroidInstallCommand.self,
        ] + videoSubcommands + [
            AndroidTypeCommand.self,
        ]
    )

    // Video capture muxes/encodes on the host through SimUseVideo
    // (AVFoundation), which the Linux build does not have.
    #if canImport(SimUseVideo)
    private static let videoSubcommands: [ParsableCommand.Type] = [
        AndroidRecordVideoCommand.self,
        AndroidStreamVideoCommand.self,
    ]
    #else
    private static let videoSubcommands: [ParsableCommand.Type] = []
    #endif

    public init() {}
}