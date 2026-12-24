package com.manukj.edge_gen_ai

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlinx.coroutines.runBlocking
import org.json.JSONObject

class BridgeTest {
    @Test
    fun allowlistAndDetach() = runBlocking {
        val bridge = EdgeAppFunctionBridge
        val args = JSONObject().put("city", "London")
        var count = 0
        val turn = EdgeAppFunctionBridge.Turn(setOf("getWeather")) { name, json ->
            assertEquals("getWeather", name)
            assertEquals("London", JSONObject(json).getString("city"))
            count++
            "sunny"
        }
        bridge.attach(turn)
        try {
            assertFailsWith<IllegalStateException> { bridge.attach(turn) }
            assertFailsWith<IllegalArgumentException> { bridge.call("other", args) }
            assertEquals("sunny", bridge.call("getWeather", args))
        } finally {
            bridge.detach(turn)
        }
        assertFailsWith<IllegalStateException> { bridge.call("getWeather", args) }
        assertEquals(1, count)
    }
}
