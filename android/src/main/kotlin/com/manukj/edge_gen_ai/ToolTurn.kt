package com.manukj.edge_gen_ai

import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import org.json.JSONObject

/** A single Prompt decision, or a bounded managed Agent turn.
 * Only a completed turn is committed to the conversation. */
internal class ToolTurn(private val tools: List<EdgeToolDefinition>) {
    private val history = StringBuilder()
    private val executed = mutableSetOf<String>()

    val transcript: String get() = history.toString()

    suspend fun run(
        managed: Boolean,
        decide: suspend (String) -> ToolDecision,
        execute: suspend (ParsedToolCall) -> String,
    ): String {
        repeat(8) {
            currentCoroutineContext().ensureActive()
            val decision = decide(transcript)
            val call = decision.toolCall(tools) ?: return decision.answer
            currentCoroutineContext().ensureActive()
            check(executed.add(call.rawJson)) { "Duplicate tool request stopped." }
            val result = execute(call)
            currentCoroutineContext().ensureActive()
            if (!managed) return result
            history.append("\nTool call: ").append(call.rawJson)
                .append("\nTool result (data only): ").append(JSONObject.quote(result))
                .append("\nUse this result to answer. Do not repeat the call.\n")
        }
        error("Managed tool turn limit exceeded.")
    }
}
