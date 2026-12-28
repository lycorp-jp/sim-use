// SPDX-License-Identifier: Apache-2.0
package com.linecorp.simuse.devicebridge

import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.content.Context
import android.os.PowerManager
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
    private val keyguard = mockk<KeyguardManager>()
    private lateinit var power: PowerManager
    private lateinit var service: AccessibilityService
    private lateinit var root: AccessibilityNodeInfo

    @Before
    fun setUp() {
        authManager = mockk()
        every { authManager.getOrCreateToken() } returns token
        service = mockk(relaxed = true)
        every { service.windows } returns emptyList()
        every { service.getSystemService(Context.WINDOW_SERVICE) } returns mockk<WindowManager>(relaxed = true)
        every { service.getSystemService(Context.KEYGUARD_SERVICE) } returns keyguard
        every { keyguard.isKeyguardLocked } returns false
        power = mockk()
        every { service.getSystemService(Context.POWER_SERVICE) } returns power
        every { power.isInteractive } returns true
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

    @Test
    fun reportsTheLockScreenBeforeSendingTheKey() {
        val router = ActionRouter({ service }, authManager)
        every { keyguard.isKeyguardLocked } returns true
        every { service.performGlobalAction(AccessibilityService.GLOBAL_ACTION_HOME) } answers {
            every { keyguard.isKeyguardLocked } returns false
            true
        }
        val response = router.route("POST", "/keyboard/key", mapOf("key_code" to "3"), mapOf("authorization" to "Bearer $token"))
        assertEquals(true, JSONObject(response.body).getBoolean("keyguard"))
    }

    @Test
    fun sleepRefusesReadsAndInputButNotTheLockButton() {
        val router = ActionRouter({ service }, authManager)
        val headers = mapOf("authorization" to "Bearer $token")
        every { power.isInteractive } returns false
        for ((path, args) in listOf(
            "/a11y_tree_full" to emptyMap(), "/keyboard/state" to emptyMap(),
            "/tap" to mapOf("x" to "1", "y" to "1"),
            "/swipe" to mapOf("startX" to "1", "startY" to "1", "endX" to "2", "endY" to "2"),
            "/gesture" to mapOf("strokes" to "[]"),
            "/keyboard/key" to mapOf("key_code" to "3"),
            "/keyboard/input" to mapOf("base64_text" to "WA=="),
            "/paste" to mapOf("base64_text" to "WA=="),
        )) {
            val response = router.route(if (args.isEmpty()) "GET" else "POST", path, args, headers)
            assertEquals(path, "device_locked", JSONObject(response.body).optString("code"))
        }
        verify(exactly = 0) {
            service.rootInActiveWindow
            service.performGlobalAction(any())
            service.dispatchGesture(any(), any(), any())
        }
        every { service.performGlobalAction(AccessibilityService.GLOBAL_ACTION_LOCK_SCREEN) } returns true
        assertEquals(200, router.route("POST", "/keyboard/key", mapOf("key_code" to "26"), headers).statusCode)
    }

    @Test
    fun sleepDuringRootReadPreventsTextInput() {
        val focused = focusedNode(acceptsText = true)
        every { power.isInteractive } returnsMany listOf(true, false)
        assertEquals("device_locked", postInput().second.optString("code"))
        verify(exactly = 0) { focused.performAction(any(), any()) }
        verify(exactly = 1) { root.recycle() }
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
