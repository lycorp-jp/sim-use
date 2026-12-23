// SPDX-License-Identifier: Apache-2.0
package com.linecorp.simuse.playground

import android.annotation.SuppressLint
import android.app.Activity
import android.net.Uri
import android.os.Bundle
import android.view.ViewGroup
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.core.view.doOnPreDraw
import java.io.File
import org.json.JSONArray
import org.json.JSONObject

/** The page reports CSS rectangles. Only the app knows the WebView's screen origin. */
class BaselineWebActivity : Activity() {
    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val port = intent.getIntExtra("port", 0)
        val launch = intent.getStringExtra("launch")
        if (port !in 1..65535 || launch.isNullOrEmpty()) {
            finish()
            return
        }
        setContentView(R.layout.activity_main)
        val web = WebView(this)
        findViewById<ViewGroup>(R.id.screen_container).addView(web)
        web.settings.apply {
            allowFileAccess = false
            allowContentAccess = false
            setSupportZoom(false)
            javaScriptEnabled = true
        }
        web.webViewClient = object : WebViewClient() {
            // The second iframe uses the other loopback name for a distinct origin.
            private fun allowed(url: Uri) = url.scheme == "http" && url.port == port &&
                (url.host == "localhost" || url.host == "127.0.0.1")

            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = !allowed(request.url)

            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? =
                if (allowed(request.url)) null else WebResourceResponse("text/plain", "utf-8", null)
        }
        web.doOnPreDraw {
            val origin = IntArray(2)
            web.getLocationOnScreen(origin)
            val layout = JSONObject().put("run", launch).put("origin", JSONArray(origin.toList()))
                .put("screen", JSONArray(listOf(web.rootView.width, web.rootView.height)))
            File(filesDir, "baseline").mkdirs()
            File(filesDir, "baseline/web.json").writeText(layout.toString())
            web.loadUrl("http://localhost:$port/")
        }
    }
}
