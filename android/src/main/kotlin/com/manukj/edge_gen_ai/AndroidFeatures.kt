@file:OptIn(com.google.mlkit.genai.common.ExperimentalGenAiApi::class)

package com.manukj.edge_gen_ai

import android.content.Context
import android.os.Build
import com.google.mlkit.genai.agent.*
import com.google.mlkit.genai.common.DownloadStatus
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.decision.BooleanQuestion
import com.google.mlkit.genai.decision.ChoiceQuestion
import com.google.mlkit.genai.decision.DecisionMaking
import com.google.mlkit.genai.decision.ScoreQuestion
import com.google.mlkit.genai.embedding.*
import com.google.mlkit.genai.prompt.Feature
import com.google.mlkit.genai.prompt.GenerativeModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.flow.Flow

internal fun availability(status: Int) = when (status) {
    FeatureStatus.AVAILABLE -> EdgeGenAIAvailability.AVAILABLE
    FeatureStatus.DOWNLOADABLE, FeatureStatus.DOWNLOADING -> EdgeGenAIAvailability.DOWNLOADABLE
    else -> EdgeGenAIAvailability.UNAVAILABLE
}

internal suspend fun Flow<DownloadStatus>.awaitDownload() {
    collect { if (it is DownloadStatus.DownloadFailed) throw it.e }
}

internal class AndroidFeatures(
    private val context: Context,
    private val scope: CoroutineScope,
    private val model: GenerativeModel,
    events: EdgeGenAISpeechEvents,
) : EdgeGenAIAndroidApi {
    private val speech = SpeechFeatures(events)
    private val jobs = mutableMapOf<String, Job>()

    suspend fun status(feature: EdgeGenAIFeature): Int = when (feature) {
        EdgeGenAIFeature.EMBEDDINGS -> withEmbedding { it?.checkStatus() ?: FeatureStatus.UNAVAILABLE }
        EdgeGenAIFeature.DECISIONS -> DecisionMaking.getClient().use { it.checkStatus() }
        EdgeGenAIFeature.SPEECH_RECOGNITION, EdgeGenAIFeature.TEXT_TO_SPEECH,
        EdgeGenAIFeature.SPEECH_TRANSLATION -> speech.status(feature, "en-US", "es-ES")
        else -> {
            val status = model.checkStatus()
            if (status != FeatureStatus.AVAILABLE) status
            else {
                val features = model.getAvailableFeatures()
                val available = when (feature) {
                    EdgeGenAIFeature.SYSTEM_INSTRUCTIONS -> Feature.SYSTEM_PROMPT in features
                    EdgeGenAIFeature.THINKING_MODE -> Feature.THINKING_MODE in features
                    EdgeGenAIFeature.NATIVE_FUNCTION_CALLING, EdgeGenAIFeature.AGENT ->
                        Feature.FUNCTION_CALLING in features
                    EdgeGenAIFeature.APP_FUNCTIONS ->
                        Feature.FUNCTION_CALLING in features && discover().isNotEmpty()
                    else -> false
                }
                if (available) FeatureStatus.AVAILABLE else FeatureStatus.UNAVAILABLE
            }
        }
    }

    override fun download(feature: EdgeGenAIFeature, locale: String?, target: String?,
                          callback: (Result<Unit>) -> Unit) = scope.launchWithResult(callback) {
        when (feature) {
            EdgeGenAIFeature.EMBEDDINGS -> withEmbedding { requireNotNull(it).download().awaitDownload() }
            EdgeGenAIFeature.DECISIONS -> DecisionMaking.getClient().use { it.download().awaitDownload() }
            EdgeGenAIFeature.AGENT -> model.download().awaitDownload()
            else -> speech.status(feature, requireNotNull(locale), target, download = true)
        }
        Unit
    }

    private suspend fun <T> withEmbedding(block: suspend (EmbeddingModel?) -> T): T {
        val models = EmbeddingGeneration.getEmbeddingModels()
        try {
            val selected = models.firstOrNull { it.checkStatus() == FeatureStatus.AVAILABLE }
                ?: models.firstOrNull { it.checkStatus() != FeatureStatus.UNAVAILABLE }
            return block(selected)
        } finally {
            models.forEach { it.close() }
        }
    }

    override fun embed(text: String, dimensions: Long?, callback: (Result<List<Double>>) -> Unit) =
        scope.launchWithResult(callback) {
            withEmbedding { client ->
                requireNotNull(client)
                val builder = EmbeddingRequest.Builder(Content(listOf(TextPart(text))))
                if (dimensions != null) {
                    require(dimensions in 1..Int.MAX_VALUE.toLong())
                    builder.setOutputDimension(dimensions.toInt())
                }
                client.generateEmbedding(builder.build()).embedding.vector.map { it.toDouble() }
            }
        }

    override fun countEmbeddingTokens(text: String, callback: (Result<Long>) -> Unit) =
        scope.launchWithResult(callback) {
            withEmbedding { client ->
                val request = EmbeddingRequest(Content(listOf(TextPart(text))))
                requireNotNull(client).countTokens(request).totalTokens.toLong()
            }
        }

    override fun decide(kind: EdgeGenAIDecisionKind, text: String, question: String,
                        labels: List<String>, callback: (Result<EdgeGenAIDecisionResult>) -> Unit) =
        scope.launchWithResult(callback) {
            DecisionMaking.getClient().use { client ->
                when (kind) {
                    EdgeGenAIDecisionKind.BOOLEAN -> {
                        val r = client.decide(text, BooleanQuestion("boolean", question))
                        val p = r.probabilityTrue.toDouble()
                        EdgeGenAIDecisionResult(r.confidence.toDouble(), value = r.value,
                            probabilities = listOf(1 - p, p))
                    }
                    EdgeGenAIDecisionKind.CHOICE -> {
                        val options = labels.map { ChoiceQuestion.Option(it) }
                        val r = client.decide(text, ChoiceQuestion("choice", question, options))
                        EdgeGenAIDecisionResult(r.confidence.toDouble(), label = r.selectedLabel,
                            probabilities = labels.map { r.probabilities.getValue(it).toDouble() })
                    }
                    EdgeGenAIDecisionKind.SCORE -> {
                        val levels = labels.map { ScoreQuestion.Level(it) }
                        val r = client.decide(text, ScoreQuestion("score", question, levels))
                        EdgeGenAIDecisionResult(r.confidence.toDouble(), score = r.score.toDouble(),
                            probabilities = r.probabilities.map { it.toDouble() })
                    }
                }
            }
        }

    override fun speechStatus(feature: EdgeGenAIFeature, locale: String, target: String?,
                              callback: (Result<EdgeGenAIAvailability>) -> Unit) =
        scope.launchWithResult(callback) { availability(speech.status(feature, locale, target)) }

    override fun transcribe(locale: String, pcm: ByteArray, callback: (Result<EdgeGenAITranscript>) -> Unit) =
        scope.launchWithResult(callback) { speech.transcribe(locale, pcm) }

    override fun translateSpeech(locale: String, target: String, pcm: ByteArray,
                                 callback: (Result<String>) -> Unit) =
        scope.launchWithResult(callback) { speech.translate(locale, target, pcm) }

    override fun speak(locale: String, text: String, requestId: Long, callback: (Result<Unit>) -> Unit) =
        scope.launchWithResult(callback) { speech.speak(locale, text, requestId) }

    override fun stopSpeech(requestId: Long) = speech.stop(requestId)

    // AppFunctions is optional. Hosts without declared services can still use agents.
    private suspend fun discover(): List<AgentTool> = try {
        if (Build.VERSION.SDK_INT < 36) emptyList() else AppFunctionAgentTools.discover(context)
    } catch (_: NoClassDefFoundError) {
        emptyList()
    } catch (_: UnsupportedOperationException) {
        emptyList()
    }

    override fun appFunctions(callback: (Result<List<String>>) -> Unit) =
        scope.launchWithResult(callback) { discover().map { it.name } }

    override fun runAgent(sessionId: String, prompt: String, instructions: String,
                          functionIds: List<String>, maxTurns: Long, compactAfterTurns: Long?,
                          snapshot: String?, callback: (Result<EdgeGenAIAgentReply>) -> Unit) =
        scope.launchWithResult(callback) {
            check(sessionId !in jobs) { "Agent session is busy." }
            jobs[sessionId] = currentCoroutineContext()[Job]!!
            try {
                require(maxTurns in 1..Int.MAX_VALUE.toLong())
                val store = SnapshotStore(snapshot)
                val builder = Agent.builder().setName("EdgeAgent").setInstructions(instructions)
                    .setMaxTurns(maxTurns.toInt()).setSessionStore(store)
                if (functionIds.isNotEmpty()) {
                    val available = discover()
                    val tools = functionIds.distinct().map { name ->
                        requireNotNull(available.singleOrNull { it.name == name }) {
                            "Unknown or ambiguous AppFunction: $name"
                        }
                    }
                    builder.addTools(tools)
                }
                if (compactAfterTurns != null) {
                    require(compactAfterTurns in 1..Int.MAX_VALUE.toLong())
                    builder.setCompactionConfig(AgentCompactionConfig.withTurnInterval(compactAfterTurns.toInt()))
                }
                AgentRunner(context, builder.build()).use { runner ->
                    // A runner owns just this turn. The opaque store survives in the Dart instance.
                    val session = runner.getOrCreateSession("conversation")
                    val input = com.google.mlkit.genai.prompt.Content.builder().text(prompt).build()
                    val result = StringBuilder()
                    session.runAsync(input).textTokens().collect { result.append(it) }
                    EdgeGenAIAgentReply(result.toString(), checkNotNull(store.value))
                }
            } finally {
                jobs.remove(sessionId)
            }
        }

    override fun stopAgent(sessionId: String) {
        jobs[sessionId]?.cancel(CancellationException("Agent stopped"))
    }
}

private class SnapshotStore(@Volatile var value: String?) : AgentSessionStore {
    override suspend fun read(sessionId: String) = value
    override suspend fun write(sessionId: String, serializedSession: String) { value = serializedSession }
    override suspend fun delete(sessionId: String) { value = null }
    override suspend fun clear() { value = null }
}
