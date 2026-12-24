@file:OptIn(com.google.mlkit.genai.common.ExperimentalGenAiApi::class)

package com.manukj.edge_gen_ai

import com.google.mlkit.genai.common.FunctionArgValue
import com.google.mlkit.genai.common.FunctionCall
import com.google.mlkit.genai.schema.tools.FunctionType
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith

internal class NativeToolsTest {
    private val tool = EdgeGenAIToolDefinition("add", "Add items", """
        {"type":"object","properties":{"amounts":{"type":"array","minItems":1,
        "items":{"type":"integer","minimum":0}}},"required":["amounts"]}
    """.trimIndent())

    @Test
    fun nativeArgumentsUseTheSameValidationAsFallbackCalls() {
        val schema = tool.declaration().parameters!!
        assertEquals(FunctionType.ARRAY, schema.properties!!.getValue("amounts").type)
        fun call(n: Int) = FunctionCall("add", mapOf(
            "amounts" to FunctionArgValue.ListValue(listOf(FunctionArgValue.IntValue(n)))
        ), "call1").toDecision()
        assertEquals("""{"amounts":[2]}""", call(2).toolCall(listOf(tool))!!.argumentsJson)
        assertFailsWith<IllegalArgumentException> { call(-1).toolCall(listOf(tool)) }
        assertFailsWith<IllegalArgumentException> { call(2).toolCall(emptyList()) }
    }
}
