// SPDX-License-Identifier: Apache-2.0
package com.linecorp.simuse.devicebridge

import android.graphics.Rect
import com.linecorp.simuse.devicebridge.handler.TreeHandler
import com.linecorp.simuse.devicebridge.model.ElementNode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class ScrollActionsTest {

    private fun node(actions: List<String>) = ElementNode(
        resourceId = "", uniqueId = null, packageName = "app", className = "android.widget.ListView",
        text = "", contentDescription = "", hintText = null, stateDescription = null, boundsInScreen = Rect(),
        clickable = false, longClickable = false, scrollable = true, focusable = false, focused = false,
        enabled = true, checkable = false, checked = false, selected = false, password = false,
        visibleToUser = true, collectionInfo = null, collectionItemInfo = null, scrollActions = actions,
    )

    @Test
    fun namesTheScrollActionsAndSkipsTheOthers() {
        assertEquals(
            listOf("forward", "backward", "up", "down", "left", "right"),
            TreeHandler.scrollActionNames(
                listOf(
                    16, 0x1000, 0x2000, // click, forward, backward
                    android.R.id.accessibilityActionScrollUp, android.R.id.accessibilityActionScrollDown,
                    android.R.id.accessibilityActionScrollLeft, android.R.id.accessibilityActionScrollRight,
                )
            )
        )
        assertEquals(emptyList<String>(), TreeHandler.scrollActionNames(listOf(1, 2, 16)))
    }

    /** A client from before this field reads the tree without it. */
    @Test
    fun theFieldIsOnlySentWithActions() {
        assertEquals("[\"down\"]", node(listOf("down")).toJson().getJSONArray("scrollActions").toString())
        assertFalse(node(emptyList()).toJson().has("scrollActions"))
    }
}
