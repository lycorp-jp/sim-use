// SPDX-License-Identifier: Apache-2.0
import Foundation
@testable import iOSSimBackend
import Testing

/// Uses the translation framework of the host and no simulator.
@Suite("Platform element store")
struct PlatformElementStoreTests {
    /// The dictionary that the framework gets when it looks for an element.
    private func frameworkStore() throws -> NSMutableDictionary {
        try #require(PlatformElementStore.isInstalled)
        let translator = try #require(NSClassFromString("AXPTranslator_macOS") as? NSObject.Type)
        let shared = try #require(translator.perform(NSSelectorFromString("sharedInstance"))?.takeUnretainedValue() as? NSObject)
        return try #require(shared.value(forKey: "fakeElementCache") as? NSMutableDictionary)
    }

    @Test("a read does not see the elements of an earlier read")
    func separateReads() async throws {
        try await PlatformElementStore.withStore {
            try frameworkStore()["id"] = "element"
            await Task.yield()
            try #expect(frameworkStore()["id"] as? String == "element")
        }
        try await PlatformElementStore.withStore {
            try #expect(frameworkStore().count == 0)
        }
    }

    @Test("a hit-test inside a read shares the elements of that read")
    func nestedRead() async throws {
        try await PlatformElementStore.withStore {
            try frameworkStore()["id"] = "element"
            try await PlatformElementStore.withStore {
                try #expect(frameworkStore()["id"] as? String == "element")
            }
        }
    }

    @Test("two reads that overlap each keep their own elements")
    func overlappingReads() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for read in 0..<8 {
                group.addTask {
                    try await PlatformElementStore.withStore {
                        for _ in 0..<50 {
                            try frameworkStore()["id"] = read
                            await Task.yield()
                            try #expect(frameworkStore()["id"] as? Int == read)
                        }
                    }
                }
            }
            try await group.waitForAll()
        }
    }

    @Test("outside a read, the framework keeps its own store")
    func outsideRead() async throws {
        let store = try frameworkStore()
        try await PlatformElementStore.withStore {
            try #expect(frameworkStore() !== store)
        }
        try #expect(frameworkStore() === store)
    }
}
