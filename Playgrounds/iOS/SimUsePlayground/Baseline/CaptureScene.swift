// SPDX-License-Identifier: Apache-2.0
import UIKit

final class CaptureSceneController: BaselineSceneController {
    override func buildScene() {
        let grid = CaptureGrid(frame: view.bounds)
        grid.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(grid)
    }
}

/// See e2e/baseline/README.md for the grid shared with the Android Playground.
private final class CaptureGrid: UIView {
    private let run = Int(ProcessInfo.processInfo.arguments.last ?? "") ?? 0
    private var frameID = 0
    private var log: FileHandle?
    private var timer: Timer?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        timer?.invalidate()
        guard window != nil else { return }
        if log == nil {
            let url = URL.documentsDirectory.appending(path: "baseline/capture/frames.jsonl")
            try? Data().write(to: url, options: .atomic)
            log = try? FileHandle(forWritingTo: url)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            guard let self, self.frameID < 900 else { timer.invalidate(); return }
            self.setNeedsDisplay()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let scene = window?.windowScene else { return }
        let orientation: String
        switch scene.interfaceOrientation {
        case .portrait: orientation = "portrait"
        case .landscapeLeft: orientation = "landscape-left"
        case .landscapeRight: orientation = "landscape-right"
        default: return
        }
        let screen = scene.screen.coordinateSpace
        let size = screen.bounds.size
        func cell(_ x: Int, _ y: Int, _ color: UIColor) {
            let box = CGRect(x: (0.15 + 0.07 * CGFloat(x)) * size.width,
                             y: (0.15 + 0.07 * CGFloat(y)) * size.height,
                             width: 0.07 * size.width, height: 0.07 * size.height)
            color.setFill()
            UIRectFill(convert(box, from: screen))
        }
        UIColor.darkGray.setFill()
        UIRectFill(bounds)
        cell(0, 0, .red); cell(9, 0, .green)
        cell(0, 9, .blue); cell(9, 9, .yellow)
        frameID += 1
        let word = run << 16 | frameID
        for bit in 0..<32 {
            let high = word & (1 << (31 - bit)) != 0
            cell(1 + bit % 8, 1 + bit / 8, high ? .white : .black)
            cell(1 + bit % 8, 5 + bit / 8, high ? .black : .white)
        }
        let sample: [String: Any] = ["run": run, "id": frameID, "orientation": orientation,
                                     "screen": [size.width, size.height], "time": Date().timeIntervalSince1970,
                                     "uptime": ProcessInfo.processInfo.systemUptime]
        if var line = try? JSONSerialization.data(withJSONObject: sample) {
            line.append(10)
            try? log?.write(contentsOf: line)
        }
    }
}
