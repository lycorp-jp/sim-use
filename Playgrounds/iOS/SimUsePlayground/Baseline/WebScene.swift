// SPDX-License-Identifier: Apache-2.0
//
//  WebScene.swift
//  SimUsePlayground
//
//  Shows the page of e2e/baseline/web in a WKWebView. The page sends its own
//  answers to the runner, so this has nothing to record. With a frame in
//  BASELINE_WEB_FRAME (x,y,width,height), the view has that place on the screen.

import SwiftUI
import WebKit

struct BaselineWebScene: View {
    private let frame: [Double]? = {
        let values = ProcessInfo.processInfo.environment["BASELINE_WEB_FRAME"]?.split(separator: ",").compactMap { Double($0) }
        return values?.count == 4 ? values : nil
    }()

    var body: some View {
        if let frame {
            BaselineWebView()
                .frame(width: frame[2], height: frame[3])
                .position(x: frame[0] + frame[2] / 2, y: frame[1] + frame[3] / 2)
                .ignoresSafeArea()
        } else {
            BaselineWebView()
        }
    }
}

private struct BaselineWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        if let url = ProcessInfo.processInfo.environment["BASELINE_URL"].flatMap(URL.init) {
            view.load(URLRequest(url: url))
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}
