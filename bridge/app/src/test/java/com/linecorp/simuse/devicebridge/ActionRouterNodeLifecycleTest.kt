// SPDX-License-Identifier: Apache-2.0
package com.linecorp.simuse.devicebridge

import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.content.Context
import android.os.PowerManager
import android.util.Base64
import android.view.WindowManager
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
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
 * AccessibilityNodeInfo lifecycle contracts on the router paths that
 * borrow the active-window root:
 *
 *  - `/a11y_tree_full` must read everything it needs from the root
 *    (notably `windowId` for the secondary-window merge) BEFORE
 *    `TreeHandler.buildTree` recycles it. On API 30-32 a recycled
 *    node's fields are cleared, so a post-recycle `windowId` read
 *    silently drops every popup/dialog window from the tree.
 *  - `/keyboard/input` owns the root it borrows and must recycle it
 *    exactly like `/paste` does; `InputHandler` only recycles the
 *    focused child it finds.
 *
 * The recycled-root mock throws on post-recycle field access, which is
 * stricter than API 30-32 (cleared fields) — either behaviour is a bug
 * we want to fail loudly here.
 */
class ActionRouterNodeLifecycleTest {

    private val token = "test-token-1234"
    private lateinit var authManager: AuthManager
    private val keyguard = mockk<KeyguardManager>()
    private lateinit var power: PowerManager
    private lateinit var service: AccessibilityService

    @Before
    fun setUp() {
        authManager = mockk()
        every { authManager.getOrCreateToken() } returns token
        service = mockk(relaxed = true)
        every { service.windows } returns emptyList()
        // Relaxed getSystemService returns a plain Object; computeDisplay
        // casts it to WindowManager, so stub a typed mock explicitly.
        every { service.getSystemService(Context.WINDOW_SERVICE) } returns mockk<WindowManager>(relaxed = true)
        every { service.getSystemService(Context.KEYGUARD_SERVICE) } returns keyguard
        every { keyguard.isKeyguardLocked } returns false
        power = mockk()
        every { service.getSystemService(Context.POWER_SERVICE) } returns power
        every { power.isInteractive } returns true
    }

    @After
    fun tearDown() {
        unmockkStatic(Base64::class)
    }

    private fun authed(): Map<String, String> = mapOf("authorization" to "Bearer $token")

    private fun makeLifecycleTrackedRoot(windowId: Int): Pair<AccessibilityNodeInfo, () -> Boolean> {
        var recycled = false
        val root = mockk<AccessibilityNodeInfo>(relaxed = true)
        every { root.recycle() } answers { recycled = true }
        every { root.childCount } returns 0
        every { root.windowId } answers {
            check(!recycled) { "windowId read after recycle()" }
            windowId
        }
        return root to { recycled }
    }

    @Test
    fun treeHandlerReadsWindowIdBeforeRootIsRecycled() {
        val (root, _) = makeLifecycleTrackedRoot(windowId = 42)
        every { service.rootInActiveWindow } returns root
        val router = ActionRouter(serviceProvider = { service }, authManager = authManager)

        val resp = router.route("GET", "/a11y_tree_full", emptyMap(), authed())

        assertEquals(
            "windowId must be captured before buildTree recycles the root; body=${resp.body}",
            200,
            resp.statusCode,
        )
        assertEquals("success", JSONObject(resp.body).getString("status"))
    }

    private fun window(id: Int, layer: Int, parentId: Int?): AccessibilityWindowInfo = mockk(relaxed = true) {
        every { this@mockk.id } returns id
        every { this@mockk.layer } returns layer
        every { parent } returns parentId?.let { window(it, 0, null) }
        every { root } answers { namedRoot(id) }
    }

    private fun namedRoot(id: Int): AccessibilityNodeInfo {
        val (root, _) = makeLifecycleTrackedRoot(id)
        every { root.className } returns "window$id"
        return root
    }

    /** The class names of the page and its popups, or of the only window. */
    private fun treeWith(activeId: Int, vararg windows: AccessibilityWindowInfo): List<String> {
        every { service.windows } returns windows.toList()
        every { service.rootInActiveWindow } returns namedRoot(activeId)
        val router = ActionRouter(serviceProvider = { service }, authManager = authManager)
        val result = JSONObject(router.route("GET", "/a11y_tree_full", emptyMap(), authed()).body).getJSONObject("result")
        if (result.getString("className") != "__simuse:multi_window__") return listOf(result.getString("className"))
        val children = result.getJSONArray("children")
        return (0 until children.length()).map { children.getJSONObject(it).getString("className") }
    }

    @Test
    fun popupsFollowTheirPageWhicheverWindowIsActive() {
        val page = window(1, 0, null)
        val popup = window(2, 1, 1)
        val upper = window(3, 2, 1)
        assertEquals(listOf("window1", "window2", "window3"), treeWith(1, upper, popup, page))
        assertEquals(listOf("window1", "window2", "window3"), treeWith(2, upper, popup, page))
    }

    @Test
    fun aWindowWithoutAListedPageStaysAlone() {
        assertEquals(listOf("window2"), treeWith(2, window(2, 1, null), window(9, 0, null)))
        assertEquals(listOf("window2"), treeWith(2, window(2, 1, 1), window(9, 0, null)))
    }

    @Test
    fun aParentIsRecycledWhenTheNextOneCannotBeRead() {
        val broken = mockk<AccessibilityWindowInfo>(relaxed = true) {
            every { parent } throws IllegalStateException("window is gone")
        }
        val popup = mockk<AccessibilityWindowInfo>(relaxed = true) { every { parent } returns broken }
        every { service.windows } returns listOf(popup)
        every { service.rootInActiveWindow } returns namedRoot(1)
        val router = ActionRouter(serviceProvider = { service }, authManager = authManager)

        router.route("GET", "/a11y_tree_full", emptyMap(), authed())

        verify(exactly = 1) { broken.recycle() }
        verify(exactly = 1) { popup.recycle() }
    }

    @Test
    fun keyguardDuringEitherEndOfAReadCannotProveAbsence() {
        val router = ActionRouter({ service }, authManager)
        for (states in listOf(listOf(true, false), listOf(false, true))) {
            val (root, _) = makeLifecycleTrackedRoot(windowId = 42)
            every { service.rootInActiveWindow } returns root
            every { keyguard.isKeyguardLocked } returnsMany states
            val response = router.route("GET", "/a11y_tree_full", emptyMap(), authed())
            assertEquals(true, JSONObject(response.body).getBoolean("keyguard"))
        }
    }

    @Test
    fun sleepDuringReadDoesNotPublishTheTree() {
        val (root, wasRecycled) = makeLifecycleTrackedRoot(windowId = 42)
        every { service.rootInActiveWindow } returns root
        every { power.isInteractive } returnsMany listOf(true, false)
        val response = ActionRouter({ service }, authManager).route("GET", "/a11y_tree_full", emptyMap(), authed())
        assertEquals("device_locked", JSONObject(response.body).optString("code"))
        assertEquals(true, wasRecycled())
    }

    @Test
    fun inputHandlerRouteRecyclesBorrowedRoot() {
        // android.util.Base64 is an SDK stub on the JVM (returns null),
        // so bridge it to java.util.Base64 for a real decode.
        mockkStatic(Base64::class)
        every { Base64.decode(any<String>(), any()) } answers {
            java.util.Base64.getDecoder().decode(firstArg<String>())
        }

        val (root, wasRecycled) = makeLifecycleTrackedRoot(windowId = 42)
        every { service.rootInActiveWindow } returns root
        val router = ActionRouter(serviceProvider = { service }, authManager = authManager)

        val b64 = java.util.Base64.getEncoder().encodeToString("hello".toByteArray())
        router.route("POST", "/keyboard/input", mapOf("base64_text" to b64), authed())

        verify(exactly = 1) { root.recycle() }
        assertEquals(true, wasRecycled())
    }
}
