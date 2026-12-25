// SPDX-License-Identifier: Apache-2.0
@preconcurrency import FBControlCore
import CoreImage
import CoreVideo
import FBVideoCore
import FBSimulatorControl
import FBSimulatorVideo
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

    let stream: any VideoStreamOperation

    static func start(
        on simulator: Simulator, source: CaptureSource?, output: Output,
        quality: Int, scale: Double, to consumer: any DataConsumer
    ) async throws -> Self {
        let settings = output.configuration(quality: quality, scale: scale)
        let configuration = VideoStreamConfiguration(
            format: settings.format, encodeOptions: settings.encodeOptions,
            display: source.map { .display(uniqueID: $0.displayUniqueID) } ?? .main
        )
        let framebuffer = try await simulator.framebuffer.connect(display: configuration.display)
        let stream = SimulatorVideoStream(framebuffer: framebuffer, configuration: configuration, logger: simulator.logger)
        let crop = try source?.crop.map(NativeFrameCrop.init)
        try await stream.startNativeCapture(to: consumer) { frame in
            try crop?.apply(to: frame) ?? frame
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

/// Resize Mode draws the scene at the top left of a much larger surface.
/// Crop before either scaler sees the frame. A missing buffer must not leak
/// a full desktop-sized frame into a stream with fixed dimensions.
// Core Video pools and CIContext can be used from multiple threads. The stream
// actor serializes calls and each call leases a separate output buffer.
struct NativeFrameCrop: @unchecked Sendable {
    private let rect: CGRect
    private let context = CIContext()
    private let pool: CVPixelBufferPool

    init(_ rect: CGRect) throws {
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(rect.width),
            kCVPixelBufferHeightKey as String: Int(rect.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        var pool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess, let pool else {
            throw CLIError(errorDescription: "Could not allocate the Resize Mode video buffer pool.")
        }
        self.rect = rect
        self.pool = pool
    }

    func apply(to frame: CVPixelBuffer) throws -> CVPixelBuffer {
        var result: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &result) == kCVReturnSuccess, let result else {
            throw CLIError(errorDescription: "Could not allocate a Resize Mode video frame.")
        }
        let image = CIImage(cvPixelBuffer: frame)
        let origin = CGPoint(x: rect.minX, y: image.extent.height - rect.maxY)
        let region = CGRect(origin: origin, size: rect.size)
        guard image.extent.contains(region) else {
            throw CLIError(errorDescription: "The Resize Mode scene extends beyond its display. Check the window size and try again.")
        }
        let crop = image.cropped(to: region).transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
        context.render(crop, to: result)
        return result
    }
}
