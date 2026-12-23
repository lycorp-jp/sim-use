// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import FBSimulatorControl
import Foundation
import Testing

// `type` sends its key events in composites, one send per chunk, so the
// per-send stabilization delay is paid once per chunk and not once per
// key event. No simulator needed.
@Suite("Type chunking")
struct TypeChunkingTests {
    private func events(_ count: Int) -> [FBSimulatorHIDEvent] {
        (0..<count).map { .keyboard(direction: $0 % 2 == 0 ? .down : .up, keyCode: 4) }
    }

    private func size(_ event: FBSimulatorHIDEvent) -> Int {
        if case .composite(let events) = event { return events.count }
        return 1
    }

    @Test("Events keep their order and fill chunks of the given size")
    func chunkSizes() {
        let chunks = TextToHIDEvents.chunked(events(450), size: 200)
        #expect(chunks.map(size) == [200, 200, 50])
    }

    @Test("A chunk of one event is sent as that event")
    func singleEvent() {
        let chunks = TextToHIDEvents.chunked(events(201), size: 200)
        #expect(chunks.count == 2)
        if case .composite = chunks[1] {
            Issue.record("a single event must not be wrapped in a composite")
        }
    }

    @Test("No events, no sends; a size below 1 counts as 1")
    func edges() {
        #expect(TextToHIDEvents.chunked([]).isEmpty)
        #expect(TextToHIDEvents.chunked(events(3), size: 0).count == 3)
    }

    @Test("A composite holding a key event counts as keyboard input")
    func containsKeyboard() {
        #expect(FBSimulatorHIDEvent.composite(events(2)).containsKeyboard)
        #expect(!FBSimulatorHIDEvent.delay(0.1).containsKeyboard)
    }

    @Test("`Hello World` is 26 key events, sent at once by default")
    func helloWorld() throws {
        let keys = try TextToHIDEvents.convertTextToHIDEvents("Hello World")
        #expect(keys.count == 26)
        #expect(TextToHIDEvents.chunked(keys).map(size) == [26])
    }
}
