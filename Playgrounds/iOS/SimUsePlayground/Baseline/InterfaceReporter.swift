// SPDX-License-Identifier: Apache-2.0
//
//  InterfaceReporter.swift
//  SimUsePlayground
//
//  Writes the interface orientation that the app really has to
//  `Documents/baseline/interface.json`: once at launch and again after each
//  rotation. e2e/baseline/baseline/rotate.py waits for it.

import UIKit

@MainActor
final class InterfaceReporter {
    static let shared = InterfaceReporter()

    private struct Report: Encodable {
        let orientation: String
        let size: [Double]
        let time: Double
    }

    private var observation: NSKeyValueObservation?

    /// Call it when the app has a window scene. Later calls do nothing.
    func start() {
        guard observation == nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return }
        observation = scene.observe(\.effectiveGeometry, options: [.initial]) { scene, _ in
            MainActor.assumeIsolated { Self.write(scene) }
        }
    }

    private static func write(_ scene: UIWindowScene) {
        let size = scene.coordinateSpace.bounds.size
        let report = Report(
            orientation: scene.effectiveGeometry.interfaceOrientation.reportName, size: [size.width, size.height],
            time: Date().timeIntervalSince1970)
        let directory = URL.documentsDirectory.appending(path: "baseline")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(report) else { return }
        try? data.write(to: directory.appending(path: "interface.json"), options: .atomic)
    }
}

private extension UIInterfaceOrientation {
    /// The names that `sim-use ios rotate` and the header of `ui` use.
    var reportName: String {
        switch self {
        case .portrait: "portrait"
        case .portraitUpsideDown: "portrait-upside-down"
        case .landscapeLeft: "landscape-left"
        case .landscapeRight: "landscape-right"
        default: "unknown"
        }
    }
}
