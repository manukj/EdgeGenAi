package com.manukj.edge_gen_ai

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking

class ToolTurnTest {
    private val tools = listOf(EdgeToolDefinition("getWeather", "weather",
        """{"type":"object","properties":{"city":{"type":"string"}},"required":["city"]}"""))
    private val decision = ToolDecisionParser.parse(
        """{"action":"tool","tool":"getWeather","arguments":{"city":"London"}}""")

    @Test
    fun managedTurnUsesResultOnceAndRetainsItForFollowUps() = runBlocking {
        val turn = ToolTurn(tools)
        var calls = 0
        val text = turn.run(true, { history ->
            if (history.isEmpty()) decision else {
                assertTrue(history.contains("21°C"))
                ToolDecision("answer", "", "{}", "Sunny")
            }
        }) {
            calls++
            assertEquals("getWeather", it.toolName)
            "London 21°C"
        }
        assertEquals("Sunny", text)
        assertTrue(turn.transcript.contains("London 21°C"))
        assertEquals(1, calls)
    }

    @Test
    fun callbackErrorsAndRepeatedDecisionsNeverReplayActions() = runBlocking {
        var calls = 0
        assertFailsWith<IllegalStateException> {
            ToolTurn(tools).run(true, { decision }) { calls++; "done" }
        }
        assertEquals(1, calls)
        assertFailsWith<IllegalStateException> {
            ToolTurn(tools).run(true, { decision }) { calls++; error("fixture failure") }
        }
        assertEquals(2, calls)
    }

    @Test
    fun promptReturnsNativeResultDirectly() = runBlocking {
        val turn = ToolTurn(tools)
        assertEquals("sunny", turn.run(false, { decision }) { "sunny" })
        assertEquals("", turn.transcript)
    }
}
