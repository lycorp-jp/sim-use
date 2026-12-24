// SPDX-License-Identifier: Apache-2.0
import FBControlCore
import FBSimulatorControl
import Foundation
import ObjectiveC

/// Gives each accessibility read its own store of platform elements.
///
/// Apple's translation framework keeps each platform element it makes in one
/// dictionary of a process-wide translator, by element id only. A later read
/// gets the same object back, and the object keeps the role that an earlier
/// read got. So a process that reads more than one time, such as the daemon,
/// can report the role that an element had before.
///
/// The framework asks its translator for the dictionary each time it needs it.
/// During a read, the answer is the dictionary of that read.
///
/// Child tasks of a read get the same dictionary, and it has no lock. Hit-tests
/// that run at the same time in one read would need a store each.
enum PlatformElementStore {
    @TaskLocal private static var current: Elements?

    private final class Elements: @unchecked Sendable {
        let byID = NSMutableDictionary()
    }

    /// Runs one read. No element of an earlier read is visible to it, and the
    /// elements it makes are released after it. A read inside another one, such
    /// as a hit-test that completes a tree, uses the store of the outer read,
    /// unless `isNew` asks for one of its own.
    static func withStore<T>(
        isNew: Bool = false,
        isolation: isolated (any Actor)? = #isolation,
        _ read: () async throws -> T
    ) async rethrows -> T {
        guard isInstalled, isNew || current == nil else { return try await read() }
        return try await $current.withValue(Elements(), operation: read)
    }

    private static let translatorClassName = "AXPTranslator_macOS"
    private static let getterName = "fakeElementCache"

    /// False when this macOS has no such translator. Reads then share elements,
    /// as they do without this type.
    static let isInstalled: Bool = {
        try? FBSimulatorControlFrameworkLoader.accessibilityFrameworks.loadPrivateFrameworks(nil)
        let getter = NSSelectorFromString(getterName)
        guard let translator = NSClassFromString(translatorClassName),
              let method = class_getInstanceMethod(translator, getter) else { return false }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        let original = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        let replacement: @convention(block) (AnyObject) -> AnyObject? = { translator in
            // The framework calls this on the thread of the read, so the task-local value is that of the read.
            current?.byID ?? original(translator, getter)?.takeUnretainedValue()
        }
        // The method can belong to a superclass, which other translators use too.
        class_replaceMethod(translator, getter, imp_implementationWithBlock(replacement), method_getTypeEncoding(method))
        return true
    }()
}
