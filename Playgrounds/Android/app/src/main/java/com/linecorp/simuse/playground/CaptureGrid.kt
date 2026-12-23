// SPDX-License-Identifier: Apache-2.0
package com.linecorp.simuse.playground

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.os.SystemClock
import android.view.Surface
import android.view.View
import java.io.File
import org.json.JSONArray
import org.json.JSONObject

/** See e2e/baseline/README.md for the grid shared with the iOS Playground. */
class CaptureGrid(context: Context, private val run: Int) : View(context) {
    private val paint = Paint()
    private var frameID = 0
    private val log = File(context.filesDir, "frames.jsonl").apply { writeText("") }

    override fun onDraw(canvas: Canvas) {
        val orientation = when (display.rotation) {
            Surface.ROTATION_0 -> "portrait"
            Surface.ROTATION_90 -> "landscape-left"
            Surface.ROTATION_270 -> "landscape-right"
            else -> return
        }
        val origin = IntArray(2)
        getLocationOnScreen(origin)
        val w = rootView.width
        val h = rootView.height
        fun cell(x: Int, y: Int, color: Int) {
            val left = (0.15f + 0.07f * x) * w - origin[0]
            val top = (0.15f + 0.07f * y) * h - origin[1]
            paint.color = color
            canvas.drawRect(left, top, left + 0.07f * w, top + 0.07f * h, paint)
        }
        canvas.drawColor(Color.DKGRAY)
        cell(0, 0, Color.RED)
        cell(9, 0, Color.GREEN)
        cell(0, 9, Color.BLUE)
        cell(9, 9, Color.YELLOW)
        frameID++
        val word = (run shl 16) or frameID
        for (bit in 0 until 32) {
            val high = word and (1 shl (31 - bit)) != 0
            cell(1 + bit % 8, 1 + bit / 8, if (high) Color.WHITE else Color.BLACK)
            cell(1 + bit % 8, 5 + bit / 8, if (high) Color.BLACK else Color.WHITE)
        }
        val sample = JSONObject().put("run", run).put("id", frameID).put("orientation", orientation)
            .put("screen", JSONArray(listOf(w, h))).put("time", System.currentTimeMillis() / 1000.0)
            .put("uptime", SystemClock.elapsedRealtime() / 1000.0)
        log.appendText("$sample\n")
        if (frameID < 900) postInvalidateDelayed(100)
    }
}
