// SPDX-License-Identifier: Apache-2.0
//
//  BaselineScene.swift
//  SimUsePlayground
//
//  Base for the scenes of e2e/baseline. A scene writes what it really shows
//  and which touches it really received to files that the runner reads. It
//  takes both from UIKit layout and touch handling, never from accessibility,
//  so the answers do not depend on the interface under test. The file format
//  is in e2e/baseline/README.md.

import notify
import SwiftUI
import UIKit

enum BaselineExpectation: String, Encodable {
    /// The element must be in the reading.
    case listed
    /// The element is hidden from accessibility on purpose and must not be.
    case absent
    /// Both are correct; the runner reports it but does not score it.
    case optional
}

/// Writes `Documents/baseline/<scene>/truth.json` and `events.jsonl`.
final class BaselineRecorder {
    struct Element: Encodable {
        let id: String
        let name: String
        let role: String
        let frame: [Double]
        /// The drawn part, when it is smaller than `frame`.
        let visible: [Double]?
        let expect: BaselineExpectation
        let tappable: Bool
        let tags: [String]
    }

    private struct Truth: Encodable {
        let schema = 1
        let scene: String
        let unit = "pt"
        let screen: [Double]
        let area: [Double]
        let elements: [Element]
    }

    private struct Event: Encodable {
        let id: String?
        let time: Double
    }

    private let scene: String
    private let directory: URL

    init(scene: String) {
        self.scene = scene
        directory = URL.documentsDirectory.appending(path: "baseline/\(scene)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func publish(screen: CGSize, area: CGRect, elements: [Element]) {
        let truth = Truth(
            scene: scene, screen: [screen.width, screen.height], area: area.values, elements: elements)
        let encoder = JSONEncoder()
        // The runner compares the files to see if the answers changed.
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(truth) else { return }
        try? data.write(to: directory.appending(path: "truth.json"), options: .atomic)
    }

    /// Records a touch. `id` is nil when no element of the scene received it.
    func record(id: String?) {
        let event = Event(id: id, time: Date().timeIntervalSince1970)
        guard var line = try? JSONEncoder().encode(event) else { return }
        line.append(0x0A)
        let url = directory.appending(path: "events.jsonl")
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else {
            try? line.write(to: url)
        }
    }
}

class BaselineSceneController: UIViewController, UIGestureRecognizerDelegate {
    private struct Registration {
        let view: UIView
        let visible: UIView?
        let id: String
        let name: String
        let role: String
        let expect: BaselineExpectation
        let tappable: Bool
        let tags: [String]
    }

    private let recorder: BaselineRecorder
    private var triggerToken: Int32?
    private var registrations: [Registration] = []

    init(scene: String) {
        recorder = BaselineRecorder(scene: scene)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let miss = UITapGestureRecognizer(target: self, action: #selector(backgroundTapped))
        miss.cancelsTouchesInView = false
        miss.delegate = self
        view.addGestureRecognizer(miss)
        buildScene()
    }

    /// Subclasses add their views here and register the ones to score.
    func buildScene() {}

    /// Adds `view` to the answers. A control also records its own touches.
    /// `visible` is the part of it that is drawn, when that is smaller.
    func register(
        _ view: UIView,
        visible: UIView? = nil,
        id: String,
        name: String,
        role: String,
        expect: BaselineExpectation = .listed,
        tags: [String] = []
    ) {
        let control = view as? UIControl
        control?.addAction(UIAction { [recorder] _ in recorder.record(id: id) }, for: .touchUpInside)
        registrations.append(Registration(
            view: view, visible: visible, id: id, name: name, role: role, expect: expect,
            tappable: control != nil, tags: tags))
    }

    /// Runs `action` when the runner posts the scene's trigger, so that the
    /// screen changes without a touch that the tool under test can notice.
    /// The action must publish the new answers.
    func onTrigger(_ action: @escaping () -> Void) {
        var token: Int32 = 0
        notify_register_dispatch("com.cameroncooke.SimUsePlayground.baseline", &token, .main) { _ in action() }
        triggerToken = token
    }

    deinit {
        if let triggerToken { notify_cancel(triggerToken) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        publish()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Before the first appearance the push transition still moves the view.
        if view.window != nil, transitionCoordinator == nil { publish() }
    }

    func publish() {
        guard let screen = view.window?.windowScene?.screen else { return }
        let space = screen.coordinateSpace
        recorder.publish(
            screen: screen.bounds.size,
            area: view.convert(view.bounds.inset(by: view.safeAreaInsets), to: space),
            elements: registrations.map { item in
                BaselineRecorder.Element(
                    id: item.id, name: item.name, role: item.role,
                    frame: item.view.convert(item.view.bounds, to: space).values,
                    visible: item.visible.map { $0.convert($0.bounds, to: space).values },
                    expect: item.expect, tappable: item.tappable, tags: item.tags)
            })
    }

    @objc private func backgroundTapped() { recorder.record(id: nil) }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(touch.view is UIControl)
    }
}

/// Hosts a baseline scene in the Playground's navigation.
struct BaselineSceneView: UIViewControllerRepresentable {
    let make: () -> BaselineSceneController

    func makeUIViewController(context: Context) -> BaselineSceneController { make() }
    func updateUIViewController(_ controller: BaselineSceneController, context: Context) {}
}

private extension CGRect {
    var values: [Double] { [minX, minY, width, height] }
}
