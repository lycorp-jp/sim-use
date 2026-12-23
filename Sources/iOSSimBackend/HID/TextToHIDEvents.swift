// SPDX-License-Identifier: Apache-2.0
import Foundation
import FBControlCore
import FBSimulatorControl

// MARK: - Text to HID Events Converter
public struct TextToHIDEvents {
    
    // MARK: - Error Types
    public enum TextConversionError: Error, LocalizedError {
        case unsupportedCharacter(Character)
        
        public var errorDescription: String? {
            switch self {
            case .unsupportedCharacter:
                return "Input contains a character that the US keyboard cannot type. Use `paste` for this text."
            }
        }
    }
    
    // MARK: - Simple Key Event Creation
    
    /// Creates key events for a character that doesn't require shift
    private static func simpleKeyEvent(keyCode: Int) -> [FBSimulatorHIDEvent] {
        return [
            .keyboard(direction: .down, keyCode: UInt32(keyCode)),
            .keyboard(direction: .up, keyCode: UInt32(keyCode))
        ]
    }
    
    /// Creates key events for a character that requires shift
    private static func shiftedKeyEvent(keyCode: Int) -> [FBSimulatorHIDEvent] {
        return [
            .keyboard(direction: .down, keyCode: 225),          // Left Shift key down
            .keyboard(direction: .down, keyCode: UInt32(keyCode)),  // Target key down
            .keyboard(direction: .up, keyCode: UInt32(keyCode)),    // Target key up
            .keyboard(direction: .up, keyCode: 225)             // Left Shift key up
        ]
    }
    
    // MARK: - Character to HID Event Mapping
    
    /// Converts a single character to its corresponding HID events
    private static func eventsForCharacter(_ character: Character) throws -> [FBSimulatorHIDEvent] {
        let charString = String(character)
        let keyEvent = KeyEvent.keyCodeForString(charString)
        
        // Check if character is supported
        guard keyEvent.keyCode != 0 else {
            throw TextConversionError.unsupportedCharacter(character)
        }
        
        if keyEvent.shift {
            return shiftedKeyEvent(keyCode: keyEvent.keyCode)
        } else {
            return simpleKeyEvent(keyCode: keyEvent.keyCode)
        }
    }
    
    // MARK: - Public API

    /// Key events sent in one HID send when text is typed. Shared by
    /// `type` and the default of `batch --type-chunk-size`.
    public static let defaultChunkSize = 200

    /// Groups key events into composites of at most `size` events, in order.
    public static func chunked(_ events: [FBSimulatorHIDEvent], size: Int = defaultChunkSize) -> [FBSimulatorHIDEvent] {
        let size = max(1, size)
        return stride(from: 0, to: events.count, by: size).map { start in
            let chunk = Array(events[start..<min(start + size, events.count)])
            return chunk.count == 1 ? chunk[0] : .composite(chunk)
        }
    }
    
    /// Validates that a text string can be converted to HID events
    /// - Parameter text: The text string to validate
    /// - Returns: true if all characters are supported, false otherwise
    public static func validateText(_ text: String) -> Bool {
        for character in text {
            let charString = String(character)
            let keyEvent = KeyEvent.keyCodeForString(charString)
            if keyEvent.keyCode == 0 {
                return false
            }
        }
        return true
    }
    
    /// Converts a text string to a sequence of HID events
    /// - Parameter text: The text string to convert
    /// - Returns: An array of FBSimulatorHIDEvent objects representing the key presses
    /// - Throws: TextConversionError.unsupportedCharacter if any character is not supported
    /// One event per character: the key press, with its Shift when it
    /// needs one, as a single composite.
    public static func keystrokes(for text: String) throws -> [FBSimulatorHIDEvent] {
        try text.map { .composite(try eventsForCharacter($0)) }
    }

    public static func convertTextToHIDEvents(_ text: String) throws -> [FBSimulatorHIDEvent] {
        var events: [FBSimulatorHIDEvent] = []
        
        for character in text {
            let characterEvents = try eventsForCharacter(character)
            events.append(contentsOf: characterEvents)
        }
        
        return events
    }
} 