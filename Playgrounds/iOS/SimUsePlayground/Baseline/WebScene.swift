// SPDX-License-Identifier: Apache-2.0
//
//  WebScene.swift
//  SimUsePlayground
//
//  Shows the page of e2e/baseline/web in a WKWebView. The page sends its own
//  answers to the runner, so this has nothing to record. With a frame in
//  BASELINE_WEB_FRAME (x,y,width,height), the view has that place on the screen.
//  More frames, with a semicolon between them, show the page in more views. The
//  fragment of the URL is the number of the view.

import SwiftUI
import WebKit

struct BaselineWebScene: View {
    private let frames: [[Double]] = (ProcessInfo.processInfo.environment["BASELINE_WEB_FRAME"] ?? "")
        .split(separator: ";").map { $0.split(separator: ",").compactMap { Double($0) } }.filter { $0.count == 4 }

    var body: some View {
        if frames.isEmpty {
            BaselineWebView(number: nil)
        } else {
            ZStack {
                ForEach(frames.indices, id: \.self) { index in
                    let frame = frames[index]
                    BaselineWebView(number: index)
                        .frame(width: frame[2], height: frame[3])
                        .position(x: frame[0] + frame[2] / 2, y: frame[1] + frame[3] / 2)
                }
            }
            .ignoresSafeArea()
        }
    }
}

private struct BaselineWebView: UIViewRepresentable {
    let number: Int?

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        // The page starts at the top of a given frame, also below the status bar.
        if number != nil { view.scrollView.contentInsetAdjustmentBehavior = .never }
        if let url = ProcessInfo.processInfo.environment["BASELINE_URL"].flatMap({ URL(string: $0 + (number.map { "#\($0)" } ?? "")) }) {
            view.load(URLRequest(url: url))
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}
