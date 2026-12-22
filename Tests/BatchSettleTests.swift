// SPDX-License-Identifier: Apache-2.0
import Testing
@testable import iOSSimBackend

@Suite("Batch: what is printed after the last step")
struct BatchSettleTests {
    @Test("a step that enters text makes the batch withhold the changed lines")
    func textSteps() {
        #expect(IOSSimBatchCommand.containsTextStep(["tap @1", "type 'hello'"]))
        #expect(IOSSimBatchCommand.containsTextStep(["paste 'hello'"]))
        #expect(IOSSimBatchCommand.containsTextStep(["key-sequence --keycodes 11,8"]))
        #expect(IOSSimBatchCommand.containsTextStep(["key 4"]))
        #expect(IOSSimBatchCommand.containsTextStep(["key-combo --modifier 227 --key 25"]))
        #expect(!IOSSimBatchCommand.containsTextStep(["tap @1", "swipe --start-x 1 --start-y 2 --end-x 3 --end-y 4", "button home"]))
    }
}
