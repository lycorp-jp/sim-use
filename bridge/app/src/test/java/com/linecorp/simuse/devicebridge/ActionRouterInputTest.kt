// SPDX-License-Identifier: Apache-2.0
package com.linecorp.simuse.devicebridge

import android.accessibilityservice.AccessibilityService
import android.util.Base64
import android.view.WindowManager
import android.view.accessibility.AccessibilityNodeInfo
import com.linecorp.simuse.devicebridge.config.AuthManager
import com.linecorp.simuse.devicebridge.server.ActionRouter
import io.mockk.every
import io.mockk.mockk
import io.mockk.mockkStatic
import io.mockk.unmockkStatic
import io.mockk.verify
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test

/**
 * `/keyboard/input` failure codes. Clients retry `no_focused_input`
 * (a just-tapped field takes focus a moment later), so that code must
 * only be returned when no field was touched. A focused node that
 * refuses `ACTION_SET_TEXT` is `input_rejected`.
 */
class ActionRouterInputTest {

    private val token = "test-token-1234"
    private lateinit var authManager: AuthManager
    private lateinit var service: AccessibilityService
    private lateinit var root: AccessibilityNodeInfo

    @Before
    fun setUp() {
        authManager = mockk()
        every { authManager.getOrCreateToken() } returns token
        service = mockk(relaxed = true)
        every { service.windows } returns emptyList()
        every { service.getSystemService(any()) } returns mockk<WindowManager>(relaxed = true)
        root = mockk(relaxed = true)
        every { service.rootInActiveWindow } returns root
        // android.util.Base64 is an SDK stub on the JVM (returns null),
        // so bridge it to java.util.Base64 for a real decode.
        mockkStatic(Base64::class)
        every { Base64.decode(any<String>(), any()) } answers {
            java.util.Base64.getDecoder().decode(firstArg<String>())
        }
    }

    @After
    fun tearDown() {
        unmockkStatic(Base64::class)
    }

    private fun postInput(): Pair<Int, JSONObject> {
        val router = ActionRouter(serviceProvider = { service }, authManager = authManager)
        val b64 = java.util.Base64.getEncoder().encodeToString("hello".toByteArray())
        val resp = router.route(
            "POST",
            "/keyboard/input",
            mapOf("base64_text" to b64),
            mapOf("authorization" to "Bearer $token"),
        )
        return resp.statusCode to JSONObject(resp.body)
    }

    private fun focusedNode(acceptsText: Boolean, editable: Boolean = true): AccessibilityNodeInfo {
        val focused = mockk<AccessibilityNodeInfo>(relaxed = true)
        every { focused.isEditable } returns editable
        every { focused.actionList } returns emptyList()
        every { focused.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, any()) } returns acceptsText
        every { root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) } returns focused
        return focused
    }

    @Test
    fun noFocusedNodeReportsNoFocusedInputWithoutTouchingAnyNode() {
        every { root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) } returns null

        val (status, body) = postInput()

        assertEquals(400, status)
        assertEquals("no_focused_input", body.getString("code"))
        verify(exactly = 0) { root.performAction(any(), any()) }
    }

    @Test
    fun focusedNodeThatIsNotATextFieldReportsNoFocusedInputWithoutTouchingIt() {
        val focused = focusedNode(acceptsText = false, editable = false)

        val (status, body) = postInput()

        assertEquals(400, status)
        assertEquals("no_focused_input", body.getString("code"))
        verify(exactly = 0) { focused.performAction(any(), any()) }
    }

    @Test
    fun focusedNodeAdvertisingSetTextIsWrittenEvenWhenNotEditable() {
        val focused = focusedNode(acceptsText = true, editable = false)
        // The SDK stub's AccessibilityAction carries no id on the JVM.
        val setText = mockk<AccessibilityNodeInfo.AccessibilityAction>()
        every { setText.id } returns AccessibilityNodeInfo.ACTION_SET_TEXT
        every { focused.actionList } returns listOf(setText)

        val (status, _) = postInput()

        assertEquals(200, status)
        verify(exactly = 1) { focused.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, any()) }
    }

    @Test
    fun focusedNodeRefusingSetTextReportsInputRejected() {
        val focused = focusedNode(acceptsText = false)

        val (status, body) = postInput()

        assertEquals(400, status)
        assertEquals("input_rejected", body.getString("code"))
        verify(exactly = 1) { focused.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, any()) }
    }

    @Test
    fun focusedNodeAcceptingSetTextSucceeds() {
        focusedNode(acceptsText = true)

        val (status, body) = postInput()

        assertEquals(200, status)
        assertEquals("success", body.getString("status"))
    }
}
