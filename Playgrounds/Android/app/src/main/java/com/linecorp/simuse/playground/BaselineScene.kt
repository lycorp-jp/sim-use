// SPDX-License-Identifier: Apache-2.0
package com.linecorp.simuse.playground

import android.app.Activity
import android.app.Dialog
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.ColorDrawable
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.PopupWindow
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.view.doOnPreDraw
import java.io.File
import kotlin.math.roundToInt
import org.json.JSONArray
import org.json.JSONObject

/** Record the app's layout and callbacks, not the accessibility tree under test. */
class BaselineScene(
    private val activity: Activity,
    private val screen: String,
    private val launch: String,
) {
    private val root = FrameLayout(activity)
    private val directory = File(activity.filesDir, "baseline").apply { mkdirs() }
    private val events = File(directory, "events.jsonl").apply { writeText("") }
    private val targets = mutableListOf<Target>()

    private data class Target(val view: View, val id: String, val name: String, val expect: String, val tags: List<String>)

    private fun dp(value: Int) = (activity.resources.displayMetrics.density * value).roundToInt()

    private fun View.bounds(): Rect {
        val pos = IntArray(2)
        getLocationOnScreen(pos)
        return Rect(pos[0], pos[1], pos[0] + width, pos[1] + height)
    }

    private fun Rect.frame() = JSONArray(listOf(left, top, width(), height()))

    private fun track(view: View, id: String, name: String, expect: String = "listed",
                      tags: List<String> = emptyList(), onTap: (() -> Unit)? = null) {
        targets.add(Target(view, id, name, expect, tags))
        if (onTap != null) view.setOnClickListener {
            val event = JSONObject().put("run", launch).put("id", id).put("time", System.currentTimeMillis() / 1000.0)
            events.appendText("$event\n")
            onTap()
        }
    }

    private fun publish() {
        val area = root.bounds()
        val elements = JSONArray()
        for ((view, id, name, expect, tags) in targets) {
            val frame = view.bounds()
            if (!area.contains(frame.centerX(), frame.centerY())) continue
            elements.put(JSONObject().put("id", id).put("name", name).put("role", view.javaClass.simpleName)
                .put("frame", frame.frame()).put("expect", expect).put("tags", JSONArray(tags))
                .put("tappable", view.hasOnClickListeners() && expect == "listed"))
        }
        val truth = JSONObject().put("run", launch).put("schema", 1).put("scene", screen).put("unit", "px")
            .put("screen", JSONArray(listOf(root.rootView.width, root.rootView.height)))
            .put("area", area.frame()).put("elements", elements)
        val temp = File(directory, "truth.tmp")
        temp.writeText(truth.toString())
        check(temp.renameTo(File(directory, "truth.json")))
    }

    fun show(container: ViewGroup) {
        container.removeAllViews()
        container.addView(root)
        when (screen) {
            "baseline-icons" -> icons()
            "baseline-transition" -> transition()
            "baseline-dialog", "baseline-sheet", "baseline-dropdown" -> overlay()
            "baseline-keyboard" -> keyboard()
            "baseline-static", "baseline-animated", "baseline-hidden" -> rows()
        }
    }

    private fun button(label: String) = Button(activity).apply {
        isAllCaps = false
        text = label
    }

    private fun transition() {
        val next = button("Open details")
        root.addView(next, FrameLayout.LayoutParams(dp(180), dp(56), Gravity.CENTER))
        track(next, "open", next.text.toString()) {
            targets.clear()
            root.removeAllViews()
            val details = TextView(activity).apply { text = "Details loaded"; gravity = Gravity.CENTER }
            root.addView(details, FrameLayout.LayoutParams(dp(180), dp(56), Gravity.CENTER))
            track(details, "details", details.text.toString())
            details.doOnPreDraw { publish() }
        }
        root.doOnPreDraw { publish() }
    }

    private fun icons() {
        val column = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
        root.addView(column, FrameLayout.LayoutParams(-2, -2, Gravity.CENTER))
        for (size in listOf(8, 12, 16, 24, 32, 44)) {
            val row = LinearLayout(activity).apply { gravity = Gravity.CENTER_VERTICAL }
            column.addView(row, LinearLayout.LayoutParams(-2, dp(48)))
            for ((index, name) in listOf("Star $size", "Save", "Save", "").withIndex()) {
                val icon = ImageButton(activity).apply {
                    setBackgroundColor(Color.DKGRAY)
                    setPadding(0, 0, 0, 0)
                    setImageResource(android.R.drawable.star_big_on)
                    scaleType = ImageView.ScaleType.FIT_CENTER
                    if (name.isNotEmpty()) contentDescription = name
                }
                row.addView(icon, LinearLayout.LayoutParams(dp(size), dp(size)).apply { marginStart = dp(2) })
                track(icon, "icon-$size-$index", name, tags = listOf("${size}dp", "image")) {}
            }
        }
        root.doOnPreDraw { publish() }
    }

    private fun overlay() {
        val back = button("Behind")
        val front = button("Choose")
        val gravity = if (screen == "baseline-sheet") Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL else Gravity.CENTER
        root.addView(back, FrameLayout.LayoutParams(dp(120), dp(48), gravity))
        track(back, "behind", "Behind", "absent") {}
        track(front, "choose", "Choose") {}
        root.doOnPreDraw {
            if (screen == "baseline-dropdown") {
                val anchor = TextView(activity).apply { text = "Options"; this.gravity = Gravity.CENTER }
                root.addView(anchor, FrameLayout.LayoutParams(dp(200), dp(40)).apply {
                    leftMargin = (root.width - dp(200)) / 2
                    topMargin = back.top - dp(40)
                })
                track(anchor, "anchor", "Options", "optional")
                anchor.doOnPreDraw {
                    PopupWindow(front, dp(200), dp(72), true).showAsDropDown(anchor)
                }
            } else {
                Dialog(activity).apply {
                    requestWindowFeature(android.view.Window.FEATURE_NO_TITLE)
                    setContentView(front)
                    window!!.apply {
                        setBackgroundDrawable(ColorDrawable(Color.WHITE))
                        setGravity(gravity)
                        setLayout(if (screen == "baseline-sheet") -1 else dp(240), dp(128))
                    }
                    show()
                }
            }
            // A floating window has its own origin. Only publish an answer if
            // the platform placed it over the entire background control.
            front.doOnPreDraw {
                if (front.bounds().contains(back.bounds())) publish()
            }
        }
    }

    private fun keyboard() {
        // Keep the covered control in the layout instead of moving it above the IME.
        activity.window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING)
        val field = EditText(activity).apply { setText("Search"); isSingleLine = true }
        val behind = button("Under keyboard")
        val above = button("Above keyboard")
        root.addView(field, FrameLayout.LayoutParams(dp(200), dp(56), Gravity.TOP))
        root.addView(above, FrameLayout.LayoutParams(dp(200), dp(56), Gravity.TOP).apply { topMargin = dp(60) })
        root.addView(behind, FrameLayout.LayoutParams(dp(200), dp(56), Gravity.BOTTOM))
        track(field, "field", "Search")
        track(behind, "under", "Under keyboard", "absent") {}
        track(above, "above", "Above keyboard") {}
        val ime = WindowInsets.Type.ime()
        // The parent fits system windows, so its children can receive consumed
        // insets. Read the original window insets after the keyboard moves.
        root.viewTreeObserver.addOnGlobalLayoutListener {
            val insets = root.rootWindowInsets ?: return@addOnGlobalLayoutListener
            val top = root.rootView.height - insets.getInsets(ime).bottom
            if (insets.isVisible(ime) && behind.bounds().top >= top && above.bounds().bottom <= top) publish()
        }
        field.requestFocus()
        field.doOnPreDraw { field.windowInsetsController?.show(ime) }
    }

    private fun rows() {
        val list = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
        val scroll = ScrollView(activity).apply { addView(list) }
        root.addView(scroll, FrameLayout.LayoutParams(-1, -1).apply { topMargin = dp(48) })
        repeat(250) { i ->
            val row = LinearLayout(activity)
            list.addView(row, LinearLayout.LayoutParams(-1, dp(52)))
            val image = ImageView(activity).apply {
                setImageResource(android.R.drawable.star_big_on)
                contentDescription = "Star $i"
            }
            row.addView(image, dp(44), dp(44))
            track(image, "star-$i", "Star $i")
            for (label in listOf("Row", "Value")) {
                val text = TextView(activity).apply { this.text = "$label $i" }
                row.addView(text, dp(100), dp(44))
                track(text, "$label-$i", "$label $i")
            }
        }
        val spinner = ProgressBar(activity).apply {
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            if (screen == "baseline-static") visibility = View.INVISIBLE
        }
        root.addView(spinner, dp(44), dp(44))
        if (screen == "baseline-hidden") {
            val hidden = LinearLayout(activity).apply { visibility = View.INVISIBLE; orientation = LinearLayout.VERTICAL }
            root.addView(hidden)
            repeat(650) { i ->
                val text = TextView(activity).apply { this.text = "Hidden $i" }
                hidden.addView(text, dp(200), dp(24))
                track(text, "hidden-$i", "Hidden $i", "absent")
            }
        }
        root.doOnPreDraw { publish() }
    }
}
