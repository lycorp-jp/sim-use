// SPDX-License-Identifier: Apache-2.0
@preconcurrency import FBControlCore
@testable import iOSSimBackend
import SimUseCore
import Testing

@Suite("Native video capture")
struct NativeVideoCaptureTests {
    @Test("the encoder is shared, but only stdout carries MPEG-TS timestamps")
    func formats() {
        let file = NativeVideoCapture.Output.recording(fps: 24).configuration(quality: 75, scale: 0.5)
        let pipe = NativeVideoCapture.Output.h264(fps: 24).configuration(quality: 75, scale: 0.5)
        #expect(file.format == .compressedVideo(withCodec: .h264, transport: .annexB))
        #expect(pipe.format == .compressedVideo(withCodec: .h264, transport: .mpegts))
        for config in [file, pipe] {
            #expect(config.framesPerSecond == 24)
            #expect(config.rateControl == .quality(0.75))
            #expect(config.scaleFactor == 0.5)
            #expect(config.keyFrameRate == 2)
        }
        let raw = NativeVideoCapture.Output.bgra.configuration(quality: 75, scale: 0.5)
        #expect(raw.format == .bgra)
        #expect(raw.framesPerSecond == nil)
        #expect(raw.scaleFactor == 0.5)
    }

    private enum Failure: Error { case completion, stop }

    private actor Stream: FBVideoStream {
        private(set) var stops = 0
        private let failOnCompletion: Bool
        private var waiter: CheckedContinuation<Void, Never>?

        init(failOnCompletion: Bool = true) {
            self.failOnCompletion = failOnCompletion
        }

        nonisolated func startStreaming(_ consumer: any FBDataConsumer) async throws {}
        func stopStreaming() async throws {
            stops += 1
            if failOnCompletion { throw Failure.stop }
            waiter?.resume()
        }
        func awaitCompletion() async throws {
            if failOnCompletion { throw Failure.completion }
            if stops == 0 { await withCheckedContinuation { waiter = $0 } }
        }
    }

    @Test("a cancelled recording attempts stop but still lets the muxer finish")
    func recordingStop() async {
        let stream = Stream()
        let flag = CancellationFlag()
        flag.cancel()
        await NativeVideoCapture(stream: stream).runRecording(untilCancelled: flag)
        #expect(await stream.stops == 1)
    }

    @Test("a closed pipe stops the stream once and joins its completion")
    func closedPipe() async throws {
        let stream = Stream(failOnCompletion: false)
        let flag = CancellationFlag()
        flag.cancel()
        var notified = false
        try await NativeVideoCapture(stream: stream).runStream(untilCancelled: flag) {
            notified = true
        }
        #expect(notified)
        #expect(await stream.stops == 1)
    }

    @Test("a failed stream reports the first failure and does not stop a dead stream")
    func failedStream() async {
        let stream = Stream()
        await #expect(throws: Failure.completion) {
            try await NativeVideoCapture(stream: stream).runStream(untilCancelled: CancellationFlag()) {
                Issue.record("unexpected stop")
            }
        }
        #expect(await stream.stops == 0)
    }

    /// Start the stop path only after the completion task is running. The
    /// negative case deliberately never gets a completion signal from stop.
    private actor StoppingStream: FBVideoStream {
        let flag = CancellationFlag()
        private let stopFails: Bool
        private let stopped = AsyncStream<Void>.makeStream()
        private(set) var exited = false

        init(stopFails: Bool) { self.stopFails = stopFails }

        nonisolated func startStreaming(_ consumer: any FBDataConsumer) async throws {}

        func awaitCompletion() async throws {
            defer { exited = true }
            flag.cancel()
            for await _ in stopped.stream {}
            try Task.checkCancellation()
            throw Failure.completion
        }

        func stopStreaming() async throws {
            if stopFails { throw Failure.stop }
            stopped.continuation.finish()
        }
    }

    @Test("a failed stop cancels the pending completion waiter", .timeLimit(.minutes(1)))
    func failedStop() async throws {
        let stream = StoppingStream(stopFails: true)
        await #expect(throws: Failure.stop) {
            try await NativeVideoCapture(stream: stream).runStream(untilCancelled: stream.flag) {}
        }
        let deadline = ContinuousClock.now + .seconds(2)
        while await !stream.exited && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await stream.exited)
    }

    @Test("a completion error after a successful stop reaches the caller", .timeLimit(.minutes(1)))
    func failedCompletionAfterStop() async {
        let stream = StoppingStream(stopFails: false)
        await #expect(throws: Failure.completion) {
            try await NativeVideoCapture(stream: stream).runStream(untilCancelled: stream.flag) {}
        }
        #expect(await stream.exited)
    }
}
