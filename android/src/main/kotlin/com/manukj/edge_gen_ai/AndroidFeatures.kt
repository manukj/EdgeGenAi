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
    FeatureStatus.AVAILABLE -> EdgeAvailability.AVAILABLE
    FeatureStatus.DOWNLOADABLE, FeatureStatus.DOWNLOADING -> EdgeAvailability.DOWNLOADABLE
    else -> EdgeAvailability.UNAVAILABLE
}

internal suspend fun Flow<DownloadStatus>.awaitDownload() {
    collect { if (it is DownloadStatus.DownloadFailed) throw it.e }
}

internal class AndroidFeatures(
    private val context: Context,
    private val scope: CoroutineScope,
    private val model: GenerativeModel,
    events: EdgeSpeechEvents,
    private val agentEvents: EdgeAgentEvents,
    private val messenger: io.flutter.plugin.common.BinaryMessenger,
) : EdgeAndroidApi {
    private var activeTurn: EdgeAppFunctionBridge.Turn? = null

    fun detach() {
        activeTurn?.let { EdgeAppFunctionBridge.detach(it) }
        activeTurn = null
    }

    private val speech = SpeechFeatures(events)
    private val jobs = mutableMapOf<String, Job>()

    suspend fun status(feature: EdgeFeature): Int = when (feature) {
        EdgeFeature.EMBEDDINGS -> withEmbedding { it?.checkStatus() ?: FeatureStatus.UNAVAILABLE }
        EdgeFeature.DECISIONS -> DecisionMaking.getClient().use { it.checkStatus() }
        EdgeFeature.SPEECH_RECOGNITION, EdgeFeature.TEXT_TO_SPEECH,
        EdgeFeature.SPEECH_TRANSLATION -> speech.status(feature, "en-US", "es-ES")
        else -> {
            val status = model.checkStatus()
            if (status != FeatureStatus.AVAILABLE) status
            else {
                val features = model.getAvailableFeatures()
                val available = when (feature) {
                    EdgeFeature.SYSTEM_INSTRUCTIONS -> Feature.SYSTEM_PROMPT in features
                    EdgeFeature.THINKING_MODE -> Feature.THINKING_MODE in features
                    EdgeFeature.AGENT -> true
                    EdgeFeature.NATIVE_FUNCTION_CALLING ->
                        Feature.FUNCTION_CALLING in features
                    EdgeFeature.APP_FUNCTIONS ->
                        Feature.FUNCTION_CALLING in features && discover().isNotEmpty()
                    else -> false
                }
                if (available) FeatureStatus.AVAILABLE else FeatureStatus.UNAVAILABLE
            }
        }
    }

    override fun download(feature: EdgeFeature, locale: String?, target: String?,
                          callback: (Result<Unit>) -> Unit) = scope.launchWithResult(callback) {
        when (feature) {
            EdgeFeature.EMBEDDINGS -> withEmbedding { requireNotNull(it).download().awaitDownload() }
            EdgeFeature.DECISIONS -> DecisionMaking.getClient().use { it.download().awaitDownload() }
            EdgeFeature.AGENT -> model.download().awaitDownload()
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

    override fun decide(kind: EdgeDecisionKind, text: String, question: String,
                        labels: List<String>, callback: (Result<EdgeDecisionResult>) -> Unit) =
        scope.launchWithResult(callback) {
            DecisionMaking.getClient().use { client ->
                when (kind) {
                    EdgeDecisionKind.BOOLEAN -> {
                        val r = client.decide(text, BooleanQuestion("boolean", question))
                        val p = r.probabilityTrue.toDouble()
                        EdgeDecisionResult(r.confidence.toDouble(), value = r.value,
                            probabilities = listOf(1 - p, p))
                    }
                    EdgeDecisionKind.CHOICE -> {
                        val options = labels.map { ChoiceQuestion.Option(it) }
                        val r = client.decide(text, ChoiceQuestion("choice", question, options))
                        EdgeDecisionResult(r.confidence.toDouble(), label = r.selectedLabel,
                            probabilities = labels.map { r.probabilities.getValue(it).toDouble() })
                    }
                    EdgeDecisionKind.SCORE -> {
                        val levels = labels.map { ScoreQuestion.Level(it) }
                        val r = client.decide(text, ScoreQuestion("score", question, levels))
                        EdgeDecisionResult(r.confidence.toDouble(), score = r.score.toDouble(),
                            probabilities = r.probabilities.map { it.toDouble() })
                    }
                }
            }
        }

    override fun speechStatus(feature: EdgeFeature, locale: String, target: String?,
                              callback: (Result<EdgeAvailability>) -> Unit) =
        scope.launchWithResult(callback) { availability(speech.status(feature, locale, target)) }

    override fun transcribe(locale: String, pcm: ByteArray, callback: (Result<EdgeTranscript>) -> Unit) =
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
                          functionIds: List<String>, maxTurns: Long?, compactAfterTurns: Long?,
                          snapshot: String?, callback: (Result<EdgeAgentReply>) -> Unit) =
        scope.launchWithResult(callback) {
            check(sessionId !in jobs) { "Agent session is busy." }
            val turn = if (functionIds.isEmpty()) null
                else EdgeAppFunctionBridge.turn(messenger, sessionId, functionIds)
            if (turn != null) {
                EdgeAppFunctionBridge.attach(turn)
                activeTurn = turn
            }
            jobs[sessionId] = currentCoroutineContext()[Job]!!
            try {
                val store = SnapshotStore(snapshot)
                val builder = Agent.builder().setName("EdgeAgent").setInstructions(instructions)
                    .setSessionStore(store)
                if (maxTurns != null) {
                    require(maxTurns in 1..Int.MAX_VALUE.toLong())
                    builder.setMaxTurns(maxTurns.toInt())
                }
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
                    session.runAsync(input).textTokens().collect { token ->
                        result.append(token)
                        agentEvents.text(sessionId, result.toString()) { }
                    }
                    EdgeAgentReply(result.toString(), checkNotNull(store.value))
                }
            } finally {
                if (turn != null && activeTurn === turn) detach()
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
