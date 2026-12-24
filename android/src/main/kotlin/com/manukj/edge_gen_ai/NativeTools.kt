@file:OptIn(com.google.mlkit.genai.common.ExperimentalGenAiApi::class)

package com.manukj.edge_gen_ai

import com.google.mlkit.genai.common.FunctionArgValue
import com.google.mlkit.genai.common.FunctionCall
import com.google.mlkit.genai.schema.tools.FunctionDeclaration
import com.google.mlkit.genai.schema.tools.FunctionSchema
import com.google.mlkit.genai.schema.tools.FunctionType
import org.json.JSONArray
import org.json.JSONObject

internal fun EdgeGenAIToolDefinition.declaration() =
    FunctionDeclaration(name, descriptionText, JSONObject(parametersSchemaJson).schema())

private fun JSONObject.strings(key: String) = optJSONArray(key)?.let { array ->
    List(array.length()) { array.getString(it) }
} ?: emptyList()

private fun JSONObject.schema(): FunctionSchema {
    val fields = optJSONObject("properties")
    return FunctionSchema(
        type = when (getString("type")) {
            "object" -> FunctionType.OBJECT
            "array" -> FunctionType.ARRAY
            "number" -> FunctionType.NUMBER
            "integer" -> FunctionType.INTEGER
            "string" -> FunctionType.STRING
            "boolean" -> FunctionType.BOOLEAN
            else -> error("Unsupported tool parameter type")
        },
        description = optString("description"),
        properties = fields?.keys()?.asSequence()?.associateWith { fields.getJSONObject(it).schema() }
            ?: emptyMap(),
        required = strings("required"),
        `enum` = strings("enum"),
        items = optJSONObject("items")?.schema(),
        minItems = if (has("minItems")) getLong("minItems") else null,
        maxItems = if (has("maxItems")) getLong("maxItems") else null,
        minimum = if (has("minimum")) getDouble("minimum") else null,
        maximum = if (has("maximum")) getDouble("maximum") else null,
    )
}

private fun FunctionArgValue.toJsonValue(): Any = when (this) {
    is FunctionArgValue.BoolValue -> value
    is FunctionArgValue.StringValue -> value
    is FunctionArgValue.IntValue -> value
    is FunctionArgValue.LongValue -> value
    is FunctionArgValue.DoubleValue -> value
    is FunctionArgValue.ListValue -> JSONArray(values.map { it.toJsonValue() })
    is FunctionArgValue.MapValue -> JSONObject(map.mapValues { it.value.toJsonValue() })
}

// All routes share name lookup and validation before running a Dart callback.
internal fun FunctionCall.toDecision() = ToolDecision(
    action = "tool",
    tool = name,
    argumentsJson = JSONObject(arguments.mapValues { it.value.toJsonValue() }).toString(),
    answer = ""
)
