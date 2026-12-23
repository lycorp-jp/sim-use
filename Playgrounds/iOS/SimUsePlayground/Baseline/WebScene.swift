// SPDX-License-Identifier: Apache-2.0
//
//  WebScene.swift
//  SimUsePlayground
//
//  Shows the page of e2e/baseline/web in a WKWebView. The page sends its own
//  answers to the runner, so this has nothing to record.

import SwiftUI
import WebKit

struct BaselineWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        if let url = ProcessInfo.processInfo.environment["BASELINE_URL"].flatMap(URL.init) {
            view.load(URLRequest(url: url))
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}
