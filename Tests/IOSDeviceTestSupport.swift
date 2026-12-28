// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import DeviceInputProtocol
import Foundation
import ImageIO
import Testing

/// E2E on a physical iPhone or iPad is opt-in: scripts/test-runner-device.sh
/// sets these variables. `make test` never touches a device.
let isDeviceE2EEnabled = ProcessInfo.processInfo.environment["SIM_USE_E2E_DEVICE"] == "1"
/// The script sets it to the UDID of the iPad after a person confirmed the restart.
let isDeviceRestartAllowed: Bool = {
    let environment = ProcessInfo.processInfo.environment
    guard let confirmed = environment["SIM_USE_E2E_DEVICE_RESTART"], !confirmed.isEmpty else { return false }
    return confirmed == environment["DEVICE_UDID"]
}()
let isManualDeviceE2EEnabled = ProcessInfo.processInfo.environment["SIM_USE_E2E_DEVICE_MANUAL"] == "1"

extension Trait where Self == ConditionTrait {
    /// An iPhone refuses to be turned by a command: `--manual` covers it.
    static var needsTurnByCommand: Self {
        .enabled(if: IOSDeviceE2E.isPad, "Only an iPad can be turned by a command.")
    }
}

/// Physical device under test. What arrived comes from the files that the
/// Playground writes, never from sim-use.
enum IOSDeviceE2E {
    static let isPad = ProcessInfo.processInfo.environment["SIM_USE_E2E_DEVICE_TYPE"] == "iPad"
    struct Touch: Decodable {
        let phase: String
        let x: Double
        let y: Double
        let time: Double

        var point: CGPoint { CGPoint(x: x, y: y) }
    }

    struct Key: Decodable {
        let phase: String
        let usage: Int
        let time: Double
    }

    struct Interface: Decodable {
        let orientation: String
        let size: [Double]
    }

    struct Scene: Decodable {
        struct Element: Decodable {
            let id: String
            let name: String
            let frame: [Double]
            let visible: [Double]?
            let expect: String
            let tags: [String]

            var center: CGPoint { CGPoint(x: frame[0] + frame[2] / 2, y: frame[1] + frame[3] / 2) }
        }
        let screen: [Double]
        let elements: [Element]
    }

    struct Failure: Decodable {
        let ok: Bool
        let error: String
        let code: String?
    }

    /// Orientations of the device, as devicectl names them.
    enum Orientation: String, CaseIterable, CustomTestStringConvertible {
        case portrait, landscapeLeft, portraitUpsideDown, landscapeRight

        /// What the Playground reports. UIKit names the landscape orientations
        /// of an interface the other way round than those of a device.
        var interfaceName: String {
            switch self {
            case .portrait: "portrait"
            case .landscapeLeft: "landscape-right"
            case .portraitUpsideDown: "portrait-upside-down"
            case .landscapeRight: "landscape-left"
            }
        }

        static let turned = allCases.filter { $0 != .portrait }

        var next: Self {
            let all = Self.allCases
            return all[(all.firstIndex(of: self)! + 1) % 4]
        }

        var opposite: Self { next.next }

        var testDescription: String { rawValue }
    }

    static let folder = "Documents/baseline"

    // MARK: Environment

    static func variable(_ name: String) throws -> String {
        guard let value = ProcessInfo.processInfo.environment[name], !value.isEmpty else {
            throw TestError.commandError("\(name) is not set. Run scripts/test-runner-device.sh.")
        }
        return value
    }

    // MARK: Commands

    @discardableResult
    static func devicectl(_ arguments: String) async throws -> String {
        try await CommandRunner.run(
            "xcrun devicectl \(arguments) --device '\(try variable("DEVICE_UDID"))' --timeout 30 --quiet", timeout: 60).output
    }

    @discardableResult
    static func run(_ command: String, environment: String = "") async throws -> String {
        try await CommandRunner.run(
            "\(environment) '\(try TestHelpers.getSimUsePath())' \(command) --device '\(try variable("DEVICE_UDID"))'", timeout: 60).output
    }

    /// Runs a command that must be refused, and returns its `--json` error.
    static func refusal(_ command: String) async throws -> Failure {
        let result = try await CommandRunner.run(
            "'\(try TestHelpers.getSimUsePath())' \(command) --json --device '\(try variable("DEVICE_UDID"))' 2>/dev/null",
            allowFailure: true, timeout: 90)
        try #require(result.exitCode != 0, "not refused: \(result.output)")
        return try JSONDecoder().decode(Failure.self, from: Data(result.output.utf8))
    }

    /// Every helper process that stays for the device, also one that lost its socket.
    static func helperPIDs() async throws -> [pid_t] {
        try await CommandRunner.run(
            "pgrep -f '[s]im-use-device-input .* serve \(try variable("DEVICE_UDID"))'", allowFailure: true)
            .output.split(separator: "\n").compactMap { pid_t($0) }
    }

    static func inputServicePID() async throws -> Int? {
        try DeviceState.inputServicePID(processes: Data(try await devicectl("device info processes --json-output -").utf8))
    }

    // MARK: Playground

    /// Opens the scene that records touches. The record starts empty.
    static func launch() async throws {
        try await launch("touch-record")
        try await waitUntil("the touch scene is open") { try await touches().isEmpty }
    }

    /// Opens a scene of e2e/baseline, and waits until it has its layout.
    static func launch(_ name: String) async throws {
        try await open("\(try variable("SIM_USE_E2E_DEVICE_BUNDLE")) --launch-arg screen=baseline-\(name)")
        try await Task.sleep(for: .seconds(1.5))
        _ = try await scene(name)
    }

    /// Opens `html` in a web view at each `frame`, which is `[x, y, width, height]` on the screen.
    /// The fragment of the URL has the number of the view.
    static func launch(web html: String, frame: [Double]...) async throws {
        let environment = [
            "BASELINE_URL": "data:text/html;base64,\(Data(html.utf8).base64EncodedString())",
            "BASELINE_WEB_FRAME": frame.map { $0.map { "\($0)" }.joined(separator: ",") }.joined(separator: ";"),
        ]
        try await open("\(try variable("SIM_USE_E2E_DEVICE_BUNDLE")) --launch-arg screen=baseline-web", environment: environment)
    }

    /// `app` is a bundle identifier and the arguments for the app.
    static func open(_ app: String, environment: [String: String] = [:]) async throws {
        let variables = environment.isEmpty ? "" : "--environment-variables '\(String(decoding: try JSONEncoder().encode(environment), as: UTF8.self))'"
        _ = try await CommandRunner.run("""
        xcrun devicectl device process launch --terminate-existing --quiet --timeout 30 \
        \(variables) --device '\(try variable("DEVICE_UDID"))' -- \(app)
        """, timeout: 60)
    }

    private static func file(_ path: String) async throws -> Data {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("device-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: copy) }
        try await devicectl("""
        device copy from --domain-type appDataContainer \
        --domain-identifier \(try variable("SIM_USE_E2E_DEVICE_BUNDLE")) \
        --source \(folder)/\(path) --destination '\(copy.path)'
        """)
        return try Data(contentsOf: copy)
    }

    static func lines<T: Decodable>(_ type: T.Type, _ path: String) async throws -> [T] {
        try await file(path).split(separator: 0x0A).map { try JSONDecoder().decode(type, from: $0) }
    }

    /// After a fast restart, iPadOS sometimes shows the app but gives it no touch.
    /// The device then finds nothing at the button. It also occurred without a
    /// use of sim-use before, so a test of points opens the app again, once.
    static func openAgainWithoutTouches() async throws {
        func hasTouches() async throws -> Bool {
            let button = try #require(try await scene().elements.first { $0.id == "record-me" }).frame
            let point = "\(button[0] + button[2] / 2),\(button[1] + button[3] / 2)"
            let result = try await CommandRunner.run(
                "'\(try TestHelpers.getSimUsePath())' ui --point \(point) --json --device '\(try variable("DEVICE_UDID"))' 2>/dev/null",
                allowFailure: true, timeout: 60)
            guard result.exitCode != 0 else {
                try #require(result.output.contains("\"record-me\""), "not the button at \(point): \(result.output)")
                return true
            }
            // Each other error, such as an old orientation, is a failure of the test.
            let failure = try JSONDecoder().decode(Failure.self, from: Data(result.output.utf8))
            try #require(failure.code == "nothing_to_read", "\(result.output)")
            return false
        }
        guard try await !hasTouches() else { return }
        let orientation = try await interface().orientation
        print("The Playground got no touches, and was opened again.")
        try await launch()
        try #require(try await interface().orientation == orientation)
        try #require(try await hasTouches(), "The Playground gets no touches, also after a new launch.")
    }

    static func touches() async throws -> [Touch] { try await lines(Touch.self, "touch-record/touches.jsonl") }

    static func keys() async throws -> [Key] { try await lines(Key.self, "touch-record/keys.jsonl") }

    /// The controls of a scene that received a touch, and nil for a touch on
    /// its background. Also those of earlier launches.
    static func received(_ scene: String) async throws -> [String?] {
        struct Event: Decodable { let id: String? }
        // The file comes with the first event.
        return ((try? await lines(Event.self, "\(scene)/events.jsonl")) ?? []).map(\.id)
    }

    /// Taps the button of the scene that `launch()` opens, by its identifier.
    static func expectTapOnButton() async throws {
        let before = try await received("touch-record").count
        try await run("tap '#record-me'")
        try await waitUntil("the button receives the tap") { try await received("touch-record").count > before }
    }

    /// Each tap must arrive as a press and a release at its point. A failure
    /// shows every phase, so a cancelled touch differs from a lost release.
    static func requireTaps(at points: [CGPoint]) async throws {
        let touches = try await touches()
        let phases = touches.map { "\($0.phase) (\($0.x), \($0.y))" }.joined(separator: ", ")
        let ends = touches.filter { ["down", "up", "cancel"].contains($0.phase) }
        try #require(ends.map(\.phase) == points.flatMap { _ in ["down", "up"] }, "\(phases)")
        for (index, touch) in ends.enumerated() {
            #expect(touch.point.error(to: points[index / 2]) <= 1, "\(phases)")
        }
    }

    static func interface() async throws -> Interface {
        try JSONDecoder().decode(Interface.self, from: try await file("interface.json"))
    }

    /// The places of the elements, after the scene has the size of the screen.
    static func scene(_ name: String = "touch-record") async throws -> Scene {
        try await waitUntil("the scene has its layout") {
            let scene = try JSONDecoder().decode(Scene.self, from: try await file("\(name)/truth.json"))
            return try await interface().size == scene.screen
        }
        return try JSONDecoder().decode(Scene.self, from: try await file("\(name)/truth.json"))
    }

    // MARK: Orientation

    /// After half a turn an iPad often keeps the old orientation of its display,
    /// so this turns two times by a quarter, but not when a test needs the half turn.
    static func turn(to orientation: Orientation, atOnce: Bool = false) async throws {
        if !atOnce, let start = try? await interface().orientation, start == orientation.opposite.interfaceName {
            try await turn(to: orientation.next)
        }
        try await devicectl("device orientation set \(orientation.rawValue)")
        try await waitUntil("the Playground is in \(orientation.rawValue)") {
            try await interface().orientation == orientation.interfaceName
        }
        // The end of the rotation animation.
        try await Task.sleep(for: .seconds(1))
        guard !atOnce, try await !hasCorrectDisplay() else { return }
        // The display stayed behind, and each point would be refused.
        try await devicectl("device orientation set faceUp")
        try await waitUntil("the display follows the Playground") { try await hasCorrectDisplay() }
    }

    /// Compares the size of the display with that of the Playground.
    static func hasCorrectDisplay() async throws -> Bool {
        func info(_ name: String) async throws -> Data { Data(try await devicectl("device info \(name) --json-output -").utf8) }
        let state = try await DeviceState(details: info("details"), displays: info("displays"), lockState: info("lockState"))
        let size = try await interface().size
        return state.screen?.isCertain(appSize: DeviceSize(width: size[0], height: size[1])) == true
    }

    // MARK: Waiting

    static func waitUntil(
        _ what: String, timeout: Double = 15, _ condition: () async throws -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        var lastError: (any Error)?
        repeat {
            do {
                if try await condition() { return }
            } catch {
                lastError = error
            }
            try await Task.sleep(for: .milliseconds(300))
        } while Date() < deadline
        throw TestError.unexpectedState("Timed out: \(what). \(lastError.map { "\($0)" } ?? "")")
    }
}

extension CGPoint {
    /// The larger of the two axis distances.
    func error(to other: CGPoint) -> Double { max(abs(x - other.x), abs(y - other.y)) }
}

/// The middle of the pixels of one color, as somebody who looks at a
/// screenshot finds it.
struct ScreenshotMark {
    let center: CGPoint
    let imageSize: CGSize

    init(magentaIn path: String) throws {
        let source = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let (width, height) = (image.width, image.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var (minX, minY, maxX, maxY) = (Int.max, Int.max, Int.min, Int.min)
        for y in 0..<height {
            for x in 0..<width {
                let index = (y * width + x) * 4
                guard pixels[index] > 230, pixels[index + 1] < 60, pixels[index + 2] > 230 else { continue }
                (minX, maxX) = (min(minX, x), max(maxX, x))
                (minY, maxY) = (min(minY, y), max(maxY, y))
            }
        }
        try #require(minX <= maxX, "the mark is not in the screenshot")
        center = CGPoint(x: Double(minX + maxX + 1) / 2, y: Double(minY + maxY + 1) / 2)
        imageSize = CGSize(width: width, height: height)
    }
}
