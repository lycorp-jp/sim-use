// SPDX-License-Identifier: Apache-2.0
@preconcurrency import FBControlCore
import FBSimulatorControl
import Foundation
import SimUseCore

/// The native framebuffer boundary. A capture attaches once; a later fold
/// or resize changes the end notice, not the source of subsequent frames.
struct NativeVideoCapture {
    enum Output {
        case recording(fps: Int)
        case h264(fps: Int)
        case bgra

        func configuration(quality: Int, scale: Double) -> VideoStreamConfiguration {
            switch self {
            case .recording(let fps):
                return .h264Capture(fps: fps, quality: quality, scale: scale, transport: .annexB)
            case .h264(let fps):
                return .h264Capture(fps: fps, quality: quality, scale: scale, transport: .mpegts)
            case .bgra:
                return VideoStreamConfiguration(
                    format: .bgra, framesPerSecond: nil, rateControl: .quality(Double(quality) / 100.0),
                    scaleFactor: scale, keyFrameRate: nil
                )
            }
        }
    }

    let stream: any FBVideoStream

    static func start(
        on simulator: Simulator, source: CaptureSource?, output: Output,
        quality: Int, scale: Double, to consumer: any DataConsumer
    ) async throws -> Self {
        let configuration = output.configuration(quality: quality, scale: scale)
        let stream: any FBVideoStream
        if let source {
            // This pin addresses framebuffer ports by their unrotated pixel size.
            stream = try await simulator.createStream(
                configuration: configuration,
                displayPixelWidth: source.pixelWidth,
                displayPixelHeight: source.pixelHeight,
                sourceCrop: source.crop,
                to: consumer
            )
        } else {
            stream = try await simulator.createStream(configuration: configuration, to: consumer)
        }
        return Self(stream: stream)
    }

    /// The muxer signals cancellation on failure. Do not let a secondary
    /// stop error hide that failure or prevent the writer from sealing the MP4.
    func runRecording(untilCancelled flag: CancellationFlag) async {
        await waitForStop(flag)
        try? await stream.stopStreaming()
    }

    func runStream(untilCancelled flag: CancellationFlag, onStopping: () -> Void) async throws {
        let failure = FirstErrorBox()
        let completion = Task { [stream] in
            do {
                try await stream.awaitCompletion()
            } catch is CancellationError where Task.isCancelled {
                // We cancelled the waiter because stop already failed.
                return
            } catch {
                FileHandle.standardError.write(Data("Stream terminated with error: \(error)\n".utf8))
                failure.set(error)
            }
            flag.cancel()
        }
        await waitForStop(flag)
        if let error = failure.first { throw error }
        onStopping()
        do {
            try await stream.stopStreaming()
        } catch {
            // A failed stop need not signal completion. Never wait for it here.
            let cause = failure.first ?? error
            completion.cancel()
            throw cause
        }
        await completion.value
        if let error = failure.first { throw error }
    }

    private func waitForStop(_ flag: CancellationFlag) async {
        while !Task.isCancelled && !flag.isCancelled() {
            try? await cancellableSleep(seconds: 0.1, flag: flag)
        }
    }
}
