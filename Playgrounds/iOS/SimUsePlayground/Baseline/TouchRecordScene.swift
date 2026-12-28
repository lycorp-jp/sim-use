// SPDX-License-Identifier: Apache-2.0
//
//  TouchRecordScene.swift
//  SimUsePlayground
//
//  Records where and when touches and keys really arrive, for the E2E tests on
//  a physical device (scripts/test-runner-device.sh). In
//  `Documents/baseline/touch-record`, touches go to `touches.jsonl`, in points
//  of the screen, and keys to `keys.jsonl`.

import UIKit

final class TouchRecordSceneController: BaselineSceneController {
    private let log = RecordLog(file: "touches.jsonl")

    override func buildScene() {
        // The device must not lock itself during a long run.
        UIApplication.shared.isIdleTimerDisabled = true

        let surface = TouchRecordView(log: log)
        surface.frame = view.bounds
        surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(surface)

        // A test finds this square by its color in a screenshot. It is not in
        // the middle, so a wrong orientation gives a wrong place.
        let mark = UIView()
        mark.backgroundColor = UIColor(red: 1, green: 0, blue: 1, alpha: 1)
        mark.isUserInteractionEnabled = false

        let button = UIButton(type: .system)
        button.setTitle("Record me", for: .normal)
        button.accessibilityIdentifier = "record-me"

        for item in [mark, button] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
        NSLayoutConstraint.activate([
            mark.widthAnchor.constraint(equalToConstant: 30),
            mark.heightAnchor.constraint(equalToConstant: 30),
            mark.centerXAnchor.constraint(equalTo: view.leadingAnchor, constant: 97),
            mark.centerYAnchor.constraint(equalTo: view.bottomAnchor, constant: -153),
            button.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            button.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
        ])
        register(mark, id: "mark", name: "", role: "Other", expect: .optional)
        register(button, id: "record-me", name: "Record me", role: "Button")

        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [log] _ in log.append(TouchEntry(phase: "background", x: 0, y: 0, time: ProcessInfo.processInfo.systemUptime)) }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.publish() }
    }
}

private struct TouchEntry: Encodable {
    let phase: String
    let x: Double
    let y: Double
    let time: Double
}

private struct KeyEntry: Encodable {
    let phase: String
    let usage: Int
    let time: Double
}

private final class RecordLog {
    private let file: FileHandle?

    /// Each launch starts with an empty file.
    init(file name: String) {
        let directory = URL.documentsDirectory.appending(path: "baseline/touch-record")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: name)
        try? Data().write(to: url)
        file = try? FileHandle(forWritingTo: url)
    }

    func append(_ entry: some Encodable) {
        guard var line = try? JSONEncoder().encode(entry) else { return }
        line.append(0x0A)
        try? file?.write(contentsOf: line)
    }
}

private final class TouchRecordView: UIView {
    private let log: RecordLog
    private let keys = RecordLog(file: "keys.jsonl")

    init(log: RecordLog) {
        self.log = log
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var canBecomeFirstResponder: Bool { true }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        becomeFirstResponder()
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) { record(presses, "down") }
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) { record(presses, "up") }
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) { record(presses, "cancel") }

    private func record(_ presses: Set<UIPress>, _ phase: String) {
        for press in presses {
            keys.append(KeyEntry(phase: phase, usage: press.key?.keyCode.rawValue ?? 0, time: press.timestamp))
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { record(touches, "down") }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { record(touches, "move") }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { record(touches, "up") }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { record(touches, "cancel") }

    private func record(_ touches: Set<UITouch>, _ phase: String) {
        guard let window, let screen = window.windowScene?.screen else { return }
        for touch in touches {
            let point = window.convert(touch.preciseLocation(in: window), to: screen.coordinateSpace)
            log.append(TouchEntry(phase: phase, x: point.x, y: point.y, time: touch.timestamp))
        }
    }
}
