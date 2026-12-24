@file:OptIn(com.google.mlkit.genai.common.ExperimentalGenAiApi::class)

package com.manukj.edge_gen_ai

import android.content.Context
import android.content.pm.ApplicationInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.SystemClock
import android.util.Log
import com.google.mlkit.genai.common.DownloadCallback
import com.google.mlkit.genai.common.DownloadStatus
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.common.GenAiException
import com.google.mlkit.genai.imagedescription.ImageDescriber
import com.google.mlkit.genai.imagedescription.ImageDescriberOptions
import com.google.mlkit.genai.imagedescription.ImageDescription
import com.google.mlkit.genai.imagedescription.ImageDescriptionRequest
import com.google.mlkit.genai.prompt.Candidate
import com.google.mlkit.genai.prompt.Feature
import com.google.mlkit.genai.prompt.SystemInstruction
import com.google.mlkit.genai.schema.tools.FunctionDeclaration
import com.google.mlkit.genai.prompt.Generation
import com.google.mlkit.genai.prompt.GenerativeModel
import com.google.mlkit.genai.prompt.ImagePart
import com.google.mlkit.genai.prompt.TextPart
import com.google.mlkit.genai.prompt.TypedCandidate
import com.google.mlkit.genai.prompt.GenerateContentRequest
import com.google.mlkit.genai.prompt.generateTypedContentRequest
import com.google.mlkit.genai.proofreading.Proofreader
import com.google.mlkit.genai.proofreading.ProofreaderOptions
import com.google.mlkit.genai.proofreading.Proofreading
import com.google.mlkit.genai.proofreading.ProofreadingRequest
import com.google.mlkit.genai.rewriting.Rewriter
import com.google.mlkit.genai.rewriting.RewriterOptions
import com.google.mlkit.genai.rewriting.Rewriting
import com.google.mlkit.genai.rewriting.RewritingRequest
import com.google.mlkit.genai.summarization.Summarization
import com.google.mlkit.genai.summarization.SummarizationRequest
import com.google.mlkit.genai.summarization.Summarizer
import com.google.mlkit.genai.summarization.SummarizerOptions
import io.flutter.embedding.engine.plugins.FlutterPlugin
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.guava.await
import kotlinx.coroutines.launch

/** The request stashed by `startGenerateContent` for the next `generateContentChunk` listener. */
private class PendingGenerateContentRequest(
        val sessionId: String,
        val prompt: String,
        val options: EdgeGenerationOptions?,
        val useMemory: Boolean,
        val image: ByteArray?,
        val tools: List<EdgeToolDefinition>
)

/** Runs a suspending operation and forwards its success or failure to Pigeon. */
internal fun <T> CoroutineScope.launchWithResult(
        callback: (Result<T>) -> Unit,
        operation: suspend () -> T
) {
    launch {
        try {
            callback(Result.success(operation()))
        } catch (e: Exception) {
            callback(Result.failure(e))
        }
    }
}

/** Emits one consistently shaped download-progress event. */
private fun PigeonEventSink<EdgeDownloadProgress>.sendProgress(
        status: EdgeDownloadStatus,
        bytesDownloaded: Long? = null
) {
    success(EdgeDownloadProgress(status, bytesDownloaded))
}

/** EdgeGenAIPlugin */
class EdgeGenAIPlugin : FlutterPlugin, EdgeHostApi {
    private var pluginBinding: FlutterPlugin.FlutterPluginBinding? = null
    private val scope = CoroutineScope(Dispatchers.Main)
    private val context: Context
        get() = requireNotNull(pluginBinding).applicationContext
    private val generativeModel by lazy { Generation.getClient() }
    private val summarizer: Summarizer by lazy {
        Summarization.getClient(
                SummarizerOptions.builder(context)
                        .setInputType(SummarizerOptions.InputType.ARTICLE)
                        .setOutputType(SummarizerOptions.OutputType.THREE_BULLETS)
                        .build()
        )
    }
    private val proofreader: Proofreader by lazy {
        Proofreading.getClient(
                ProofreaderOptions.builder(context)
                        .setInputType(ProofreaderOptions.InputType.KEYBOARD)
                        .build()
        )
    }
    private var imageClient: ImageDescriber? = null
    private val imageDescriber: ImageDescriber
        get() = imageClient ?: ImageDescription.getClient(
            ImageDescriberOptions.builder().build()
        ).also { imageClient = it }
    private lateinit var androidFeatures: AndroidFeatures

    // The rewriting feature's model is shared across styles, so any style
    // works for availability checks and downloads; inference clients are
    // created per call with the requested style (see `rewrite`).
    private val rewriterForLifecycle: Rewriter by lazy {
        Rewriting.getClient(
                RewriterOptions.builder(context)
                        .setOutputType(RewriterOptions.OutputType.REPHRASE)
                        .build()
        )
    }

    private var pendingRequest: PendingGenerateContentRequest? = null
    private var generateContentStreamHandler: EdgeGenerateContentStreamHandler? = null

    // RAM-only snapshots, isolated by the Dart prompt instance's session id.
    private val histories = mutableMapOf<String, ConversationHistory>()

    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        pluginBinding = flutterPluginBinding
        EdgeHostApi.setUp(flutterPluginBinding.binaryMessenger, this)
        androidFeatures = AndroidFeatures(context, scope, generativeModel,
            EdgeSpeechEvents(flutterPluginBinding.binaryMessenger),
            EdgeAgentEvents(flutterPluginBinding.binaryMessenger), flutterPluginBinding.binaryMessenger)
        EdgeAndroidApi.setUp(flutterPluginBinding.binaryMessenger, androidFeatures)
        PromptDownloadProgressStreamHandler.register(
                flutterPluginBinding.binaryMessenger,
                PromptDownloadStreamHandler(scope, generativeModel),
        )
        SummarizationDownloadProgressStreamHandler.register(
                flutterPluginBinding.binaryMessenger,
                SummarizationDownloadStreamHandler(scope) { summarizer },
        )
        ProofreadingDownloadProgressStreamHandler.register(
                flutterPluginBinding.binaryMessenger,
                ProofreadingDownloadStreamHandler(scope) { proofreader },
        )
        RewritingDownloadProgressStreamHandler.register(
                flutterPluginBinding.binaryMessenger,
                RewritingDownloadStreamHandler(scope) { rewriterForLifecycle },
        )
        ImageDescriptionDownloadProgressStreamHandler.register(
                flutterPluginBinding.binaryMessenger,
                ImageDescriptionDownloadStreamHandler(scope) { imageDescriber },
        )
        generateContentStreamHandler =
                EdgeGenerateContentStreamHandler(
                        scope,
                        generativeModel,
                        histories,
                        EdgeToolExecutorApi(flutterPluginBinding.binaryMessenger),
                        context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0,
                ) { pendingRequest.also { pendingRequest = null } }
        GenerateContentChunkStreamHandler.register(
                flutterPluginBinding.binaryMessenger,
                generateContentStreamHandler!!,
        )
    }

    override fun checkAvailability(
            feature: EdgeFeature,
            callback: (Result<EdgeAvailability>) -> Unit
    ) {
        scope.launchWithResult(callback) {
            val status =
                    when (feature) {
                        EdgeFeature.PROMPT -> generativeModel.checkStatus()
                        EdgeFeature.SUMMARIZATION -> summarizer.checkFeatureStatus().await()
                        EdgeFeature.PROOFREADING -> proofreader.checkFeatureStatus().await()
                        EdgeFeature.REWRITING ->
                                rewriterForLifecycle.checkFeatureStatus().await()
                        EdgeFeature.IMAGE_DESCRIPTION ->
                                imageDescriber.checkFeatureStatus().await()
                        else -> androidFeatures.status(feature)
                    }
            availability(status)
        }
    }

    override fun getContextSize(callback: (Result<Long>) -> Unit) {
        scope.launchWithResult(callback) { generativeModel.getTokenLimit().toLong() }
    }

    override fun saveConversation(sessionId: String) =
        (histories[sessionId] ?: ConversationHistory()).snapshot()

    override fun restoreConversation(sessionId: String, snapshot: ByteArray) {
        histories[sessionId] = ConversationHistory.restore(snapshot)
    }

    override fun compactHistory(sessionId: String, callback: (Result<Unit>) -> Unit) {
        scope.launchWithResult(callback) {
            requireNotNull(generateContentStreamHandler).compact(sessionId)
        }
    }

    override fun startGenerateContent(
            sessionId: String,
            prompt: String,
            options: EdgeGenerationOptions?,
            useMemory: Boolean,
            image: ByteArray?,
            tools: List<EdgeToolDefinition>
    ) {
        pendingRequest =
                PendingGenerateContentRequest(sessionId, prompt, options, useMemory, image, tools)
    }

    override fun resetConversation(sessionId: String) {
        histories.remove(sessionId)
    }

    override fun stopGeneration(sessionId: String) {
        generateContentStreamHandler?.stop(sessionId)
    }

    override fun summarize(text: String, callback: (Result<String>) -> Unit) {
        scope.launchWithResult(callback) {
            summarizer.runInference(SummarizationRequest.builder(text).build()).await().summary
        }
    }

    override fun proofread(text: String, callback: (Result<String>) -> Unit) {
        scope.launchWithResult(callback) {
            val result = proofreader.runInference(ProofreadingRequest.builder(text).build()).await()
            // No suggestions means the model found nothing to fix.
            result.results.firstOrNull()?.text ?: text
        }
    }

    override fun rewrite(
            text: String,
            style: EdgeRewriteStyle,
            callback: (Result<String>) -> Unit
    ) {
        val outputType =
                when (style) {
                    EdgeRewriteStyle.REPHRASE -> RewriterOptions.OutputType.REPHRASE
                    EdgeRewriteStyle.ELABORATE -> RewriterOptions.OutputType.ELABORATE
                    EdgeRewriteStyle.EMOJIFY -> RewriterOptions.OutputType.EMOJIFY
                    EdgeRewriteStyle.SHORTEN -> RewriterOptions.OutputType.SHORTEN
                    EdgeRewriteStyle.FRIENDLY -> RewriterOptions.OutputType.FRIENDLY
                    EdgeRewriteStyle.PROFESSIONAL -> RewriterOptions.OutputType.PROFESSIONAL
                }
        scope.launchWithResult(callback) {
            val rewriter =
                    Rewriting.getClient(
                            RewriterOptions.builder(context).setOutputType(outputType).build()
                    )
            try {
                val result = rewriter.runInference(RewritingRequest.builder(text).build()).await()
                result.results.firstOrNull()?.text ?: text
            } finally {
                rewriter.close()
            }
        }
    }

    override fun describeImage(imageBytes: ByteArray, callback: (Result<String>) -> Unit) {
        val bitmap = BitmapFactory.decodeByteArray(imageBytes, 0, imageBytes.size)
        if (bitmap == null) {
            callback(
                    Result.failure(
                            FlutterError(
                                    "invalid_image",
                                    "The image bytes couldn't be decoded.",
                                    null
                            )
                    )
            )
            return
        }
        scope.launchWithResult(callback) {
            imageDescriber
                    .runInference(ImageDescriptionRequest.builder(bitmap).build())
                    .await()
                    .description
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        androidFeatures.detach()
        scope.coroutineContext.cancelChildren()
        EdgeAndroidApi.setUp(binding.binaryMessenger, null)
        imageClient?.close()
        imageClient = null
        histories.clear()
        pendingRequest = null
        generateContentStreamHandler = null
        pluginBinding?.let { EdgeHostApi.setUp(it.binaryMessenger, null) }
        pluginBinding = null
    }
}

/** Triggers the Gemini Nano download when Flutter starts listening, and streams its progress. */
private class PromptDownloadStreamHandler(
        private val scope: CoroutineScope,
        private val generativeModel: GenerativeModel
) : PromptDownloadProgressStreamHandler() {
    override fun onListen(p0: Any?, sink: PigeonEventSink<EdgeDownloadProgress>) {
        scope.launch {
            generativeModel.download().collect { status ->
                when (status) {
                    is DownloadStatus.DownloadStarted ->
                            sink.sendProgress(EdgeDownloadStatus.STARTED)
                    is DownloadStatus.DownloadProgress ->
                            sink.sendProgress(
                                    EdgeDownloadStatus.IN_PROGRESS,
                                    status.totalBytesDownloaded,
                            )
                    is DownloadStatus.DownloadCompleted -> {
                        sink.sendProgress(EdgeDownloadStatus.COMPLETED)
                        sink.endOfStream()
                    }
                    is DownloadStatus.DownloadFailed ->
                            sink.error("download_failed", status.e.message, null)
                }
            }
        }
    }
}

/**
 * Checks the feature's status when Flutter starts listening and, if a download is needed, triggers
 * it via [download] and streams its progress into [sink].
 *
 * Shared by the download stream handlers of all four task-specific ML Kit GenAI features, which
 * expose the same `checkFeatureStatus()`/`downloadFeature()` shape but no common Kotlin supertype —
 * hence the lambdas.
 */
private fun downloadFeatureInto(
        scope: CoroutineScope,
        sink: PigeonEventSink<EdgeDownloadProgress>,
        checkStatus: suspend () -> Int,
        download: (DownloadCallback) -> Unit
) {
    scope.launch {
        try {
            if (checkStatus() == FeatureStatus.AVAILABLE) {
                sink.sendProgress(EdgeDownloadStatus.COMPLETED)
                sink.endOfStream()
                return@launch
            }
        } catch (e: Exception) {
            sink.error("download_failed", e.message, null)
            return@launch
        }
        // DownloadCallback may be invoked off the main thread, but Pigeon
        // sinks must be called on it — hence the scope.launch per event.
        download(
                object : DownloadCallback {
                    override fun onDownloadStarted(bytesToDownload: Long) {
                        scope.launch { sink.sendProgress(EdgeDownloadStatus.STARTED) }
                    }

                    override fun onDownloadProgress(totalBytesDownloaded: Long) {
                        scope.launch {
                            sink.sendProgress(
                                    EdgeDownloadStatus.IN_PROGRESS,
                                    totalBytesDownloaded,
                            )
                        }
                    }

                    override fun onDownloadCompleted() {
                        scope.launch {
                            sink.sendProgress(EdgeDownloadStatus.COMPLETED)
                            sink.endOfStream()
                        }
                    }

                    override fun onDownloadFailed(e: GenAiException) {
                        scope.launch { sink.error("download_failed", e.message, null) }
                    }
                }
        )
    }
}

private class SummarizationDownloadStreamHandler(
        private val scope: CoroutineScope,
        private val summarizer: () -> Summarizer
) : SummarizationDownloadProgressStreamHandler() {
    override fun onListen(p0: Any?, sink: PigeonEventSink<EdgeDownloadProgress>) {
        downloadFeatureInto(
                scope,
                sink,
                { summarizer().checkFeatureStatus().await() },
                { callback -> summarizer().downloadFeature(callback) },
        )
    }
}

private class ProofreadingDownloadStreamHandler(
        private val scope: CoroutineScope,
        private val proofreader: () -> Proofreader
) : ProofreadingDownloadProgressStreamHandler() {
    override fun onListen(p0: Any?, sink: PigeonEventSink<EdgeDownloadProgress>) {
        downloadFeatureInto(
                scope,
                sink,
                { proofreader().checkFeatureStatus().await() },
                { callback -> proofreader().downloadFeature(callback) },
        )
    }
}

private class RewritingDownloadStreamHandler(
        private val scope: CoroutineScope,
        private val rewriter: () -> Rewriter
) : RewritingDownloadProgressStreamHandler() {
    override fun onListen(p0: Any?, sink: PigeonEventSink<EdgeDownloadProgress>) {
        downloadFeatureInto(
                scope,
                sink,
                { rewriter().checkFeatureStatus().await() },
                { callback -> rewriter().downloadFeature(callback) },
        )
    }
}

private class ImageDescriptionDownloadStreamHandler(
        private val scope: CoroutineScope,
        private val imageDescriber: () -> ImageDescriber
) : ImageDescriptionDownloadProgressStreamHandler() {
    override fun onListen(p0: Any?, sink: PigeonEventSink<EdgeDownloadProgress>) {
        downloadFeatureInto(
                scope,
                sink,
                { imageDescriber().checkFeatureStatus().await() },
                { callback -> imageDescriber().downloadFeature(callback) },
        )
    }
}

/**
 * Starts generation for the request stashed via `startGenerateContent` when Flutter starts
 * listening, and streams the cumulative response text as it's generated.
 *
 * When the request carries tools, generation prefers native calls over structured or text decisions.
 * The selected
 * Dart tool runs via [EdgeToolExecutorApi], and its result is emitted directly as a single
 * event. If no tool is selected, the model's answer is emitted instead. Devices without ML Kit's
 * structured-output feature use a validated JSON decision from the text fallback.
 */
private class EdgeGenerateContentStreamHandler(
        private val scope: CoroutineScope,
        private val generativeModel: GenerativeModel,
        private val histories: MutableMap<String, ConversationHistory>,
        private val toolExecutorApi: EdgeToolExecutorApi,
        private val debugLoggingEnabled: Boolean,
        private val takePendingRequest: () -> PendingGenerateContentRequest?
) : GenerateContentChunkStreamHandler() {
    private companion object {
        const val LOG_TAG = "Edge"
        // Keep payloads below Logcat's per-entry limit, including multibyte text.
        const val LOG_CHUNK_SIZE = 1000
    }

    private var generationJob: Job? = null
    private var activeSessionId: String? = null
    private var activeSink: PigeonEventSink<String>? = null
    private var tokenLimit = 0

    private inline fun debugLog(sessionId: String, event: String, message: () -> String) {
        if (!debugLoggingEnabled) return
        val chunks = message().chunked(LOG_CHUNK_SIZE).ifEmpty { listOf("") }
        chunks.forEachIndexed { index, chunk ->
            Log.d(LOG_TAG, "[$sessionId] $event (${index + 1}/${chunks.size}): $chunk")
        }
    }

    private fun debugError(sessionId: String, event: String, error: Throwable) {
        if (!debugLoggingEnabled) return
        val sdkCode = (error as? GenAiException)?.errorCode
        Log.e(LOG_TAG, "[$sessionId] $event (sdkErrorCode=$sdkCode)", error)
    }

    override fun onCancel(p0: Any?) {
        generationJob?.cancel()
    }

    fun stop(sessionId: String) {
        if (activeSessionId == sessionId) {
            activeSink?.endOfStream()
            generationJob?.cancel()
        }
    }

    override fun onListen(p0: Any?, sink: PigeonEventSink<String>) {
        val request =
                takePendingRequest()
                        ?: run {
                            sink.error(
                                    "no_prompt",
                                    "startGenerateContent must be called before listening.",
                                    null
                            )
                            return
                        }
        if (generationJob?.isActive == true) {
            sink.error("generation_in_progress", "Wait for the current response to finish.", null)
            return
        }
        val history =
                if (request.useMemory) {
                    histories.getOrPut(request.sessionId) { ConversationHistory() }
                } else {
                    null
                }
        val bitmap = request.image?.let { BitmapFactory.decodeByteArray(it, 0, it.size) }
        if (request.image != null && bitmap == null) {
            sink.error("invalid_image", "The image bytes couldn't be decoded.", null)
            return
        }
        generationJob =
                scope.launch {
                    activeSessionId = request.sessionId
                    activeSink = sink
                    val startedAt = SystemClock.elapsedRealtime()
                    try {
                        debugLog(request.sessionId, "Request") {
                            "useMemory=${request.useMemory}, imageBytes=${request.image?.size ?: 0}, " +
                                    "temperature=${request.options?.temperature}, " +
                                    "maxOutputTokens=${request.options?.maxOutputTokens}, " +
                                    "tools=${request.tools.map { it.name }}\nprompt=${request.prompt}"
                        }
                        val features = if (request.tools.isEmpty()) emptyList()
                            else generativeModel.getAvailableFeatures()
                        val nativeTools = if (!request.useMemory && Feature.FUNCTION_CALLING in features)
                            request.tools.map { it.declaration() } else emptyList()
                        check(request.useMemory || request.tools.isEmpty() || nativeTools.isNotEmpty()) {
                            "One-shot tools require native function calling."
                        }
                        val structuredToolsAvailable = request.useMemory &&
                            Feature.STRUCTURED_OUTPUT in features
                        if (request.useMemory) tokenLimit = generativeModel.getTokenLimit()
                        val prepared =
                                history?.prepare(
                                        request.prompt,
                                        fits = { text ->
                                            fitsBudget(
                                                    if (nativeTools.isEmpty()) withTools(request, text, structuredToolsAvailable) else text,
                                                    bitmap,
                                                    request.options,
                                                    structuredToolsAvailable, nativeTools
                                            )
                                        },
                                        summarize = summarizer::summarize,
                                )
                        val promptWithHistory =
                                prepared?.buildPrompt(request.prompt) ?: request.prompt
                        val toolHistory = StringBuilder()
                        val finalText =
                                if (request.tools.isEmpty()) {
                                    generateText(request, promptWithHistory, bitmap) { text ->
                                        sink.success(text)
                                    }
                                } else {
                                    generateToolResponse(
                                            request,
                                            promptWithHistory,
                                            bitmap,
                                            sink,
                                            structuredToolsAvailable,
                                            nativeTools, toolHistory,
                                    )
                                }
                        currentCoroutineContext().ensureActive()
                        debugLog(request.sessionId, "Final response") {
                            "elapsedMs=${SystemClock.elapsedRealtime() - startedAt}\n$finalText"
                        }
                        // Reset during inference removes the snapshot: never resurrect it.
                        if (prepared != null && histories[request.sessionId] === history) {
                            histories[request.sessionId] =
                                    prepared.append(request.prompt, toolHistory.toString() + finalText)
                        }
                        sink.endOfStream()
                    } catch (e: CancellationException) {
                        debugLog(request.sessionId, "Cancelled") {
                            "elapsedMs=${SystemClock.elapsedRealtime() - startedAt}"
                        }
                        throw e
                    } catch (e: Exception) {
                        debugError(request.sessionId, "Generation failed after ${SystemClock.elapsedRealtime() - startedAt}ms", e)
                        sink.error("generate_content_failed", e.message, null)
                        sink.endOfStream()
                    } finally {
                        if (activeSessionId == request.sessionId) {
                            activeSessionId = null
                            generationJob = null
                            activeSink = null
                        }
                    }
                }
    }

    private val summaryOptions = EdgeGenerationOptions(temperature = 0.0)
    private val summarizer = ConversationSummarizer(
        fits = { fitsBudget(it, null, summaryOptions) },
        generate = { text ->
            generativeModel.generateContent(buildGenerateRequest(text, null, summaryOptions))
                .candidates.first().text
        },
    )

    suspend fun compact(id: String) {
        val history = histories[id] ?: return
        if (history.turns.isEmpty()) return
        check(generationJob?.isActive != true) { "Wait for generation to finish." }
        tokenLimit = generativeModel.getTokenLimit()
        val count = history.turns.size - minOf(2, history.turns.size / 2)
        val summary = summarizer.summarize(history.summary,
            history.turns.take(count).joinToString("\n") { it.render() })
        check(histories[id] === history) { "Conversation changed while compacting." }
        histories[id] = ConversationHistory(summary, history.turns.drop(count))
    }

    private fun withTools(request: PendingGenerateContentRequest, prompt: String, structured: Boolean): String {
        if (request.tools.isEmpty()) return prompt
        val instructions = if (structured) ToolPrompting.buildToolPreamble(request.tools)
            else ToolPrompting.buildTextFallbackPreamble(request.tools)
        return "$instructions\n\nUser request: $prompt"
    }

    private suspend fun fitsBudget(
            prompt: String,
            bitmap: Bitmap?,
            options: EdgeGenerationOptions?,
            structured: Boolean = false,
            nativeTools: List<FunctionDeclaration> = emptyList(),
    ): Boolean {
        val input = buildGenerateRequest(prompt, bitmap, options, nativeTools)
        val budget = tokenLimit - input.maxOutputTokens
        if (budget <= 0) return false
        val count =
                if (structured) {
                    generativeModel.countTokens(
                                    generateTypedContentRequest(input, ToolDecision::class)
                            )
                            .totalTokens
                } else generativeModel.countTokens(input).totalTokens
        return count <= budget
    }

    /** Generates one complete response, optionally reporting cumulative text. */
    private suspend fun generateText(
            request: PendingGenerateContentRequest,
            prompt: String,
            bitmap: Bitmap?,
            onUpdate: (String) -> Unit = {}
    ): String {
        if (request.useMemory) {
            check(fitsBudget(prompt, bitmap, request.options)) {
                "The request including conversation history exceeds the input budget."
            }
        }
        val cumulativeText = StringBuilder()
        debugLog(request.sessionId, "Text model request") { prompt }
        generativeModel.generateContentStream(buildGenerateRequest(prompt, bitmap, request.options))
                .collect { response ->
                    cumulativeText.append(response.candidates.first().text)
                    onUpdate(cumulativeText.toString())
                }
        debugLog(request.sessionId, "Text model response") { cumulativeText.toString() }
        return cumulativeText.toString()
    }

    /** Only the managed Agent continues generation after receiving a tool result. */
    private suspend fun generateToolResponse(
            request: PendingGenerateContentRequest,
            prompt: String,
            bitmap: Bitmap?,
            sink: PigeonEventSink<String>,
            structuredOutput: Boolean,
            nativeTools: List<FunctionDeclaration>,
            history: StringBuilder,
    ): String {
        val executed = mutableSetOf<String>()
        repeat(8) {
            val turn = prompt + history.toString()

            val decisionPrompt = if (nativeTools.isEmpty()) withTools(request, turn, structuredOutput) else turn
            currentCoroutineContext().ensureActive()
            if (request.useMemory) {
                check(fitsBudget(decisionPrompt, bitmap, request.options, structured = structuredOutput, nativeTools = nativeTools)) {
                    "The tool request including its output schema exceeds the input budget."
                }
            }
            debugLog(request.sessionId, "Tool model request") {
                "structuredOutput=$structuredOutput\n$decisionPrompt"
            }
            val decision = if (nativeTools.isNotEmpty()) {
                val candidate = generativeModel.generateContent(
                    buildGenerateRequest(prompt, bitmap, request.options, nativeTools)
                ).candidates.first()
                check(candidate.finishReason == Candidate.FinishReason.STOP) { "Incomplete tool response." }
                // Preserve the one-callback contract. Never replay a failed native call.
                check(candidate.functionCalls.size <= 1) { "Expected at most one tool call." }
                candidate.functionCalls.firstOrNull()?.toDecision()
                    ?: ToolDecision("answer", "", "{}", candidate.text)
            } else if (structuredOutput) {
                val typedRequest = generateTypedContentRequest(
                        buildGenerateRequest(decisionPrompt, bitmap, request.options), ToolDecision::class)
                val candidate = generativeModel.generateContent(typedRequest).candidates.firstOrNull()
                debugLog(request.sessionId, "Tool model response") {
                    "finishReason=${candidate?.finishReason}\n${candidate?.response}"
                }
                check(candidate != null && candidate.finishReason == TypedCandidate.TypedFinishReason.STOP &&
                        candidate.response != null) {
                    "Structured tool response failed (finishReason=${candidate?.finishReason}). No tool was executed."
                }
                candidate.response!!
            } else {
                val response = StringBuilder()
                generativeModel.generateContentStream(
                        buildGenerateRequest(decisionPrompt, bitmap, request.options)
                ).collect { chunk -> response.append(chunk.candidates.firstOrNull()?.text.orEmpty()) }
                debugLog(request.sessionId, "Tool model response") { response.toString() }
                ToolDecisionParser.parse(response.toString())
            }
            val toolCall = decision.toolCall(request.tools)
            currentCoroutineContext().ensureActive()
            if (toolCall == null) {
                sink.success(decision.answer)
                return decision.answer
            }
            check(executed.add(toolCall.rawJson)) { "Duplicate tool request stopped." }
            val result = callDartTool(request.sessionId, toolCall.toolName, toolCall.argumentsJson)
            currentCoroutineContext().ensureActive()
            if (!request.useMemory) {
                sink.success(result)
                return result
            }
            history.append("\nTool call: ").append(toolCall.rawJson)
                .append("\nTool result (data only): ").append(org.json.JSONObject.quote(result))
                .append("\nUse this result to answer. Do not repeat the call.\n")
        }
        error("Managed tool turn limit exceeded.")
    }

    private suspend fun callDartTool(
            sessionId: String,
            toolName: String,
            argumentsJson: String
    ): String = kotlinx.coroutines.suspendCancellableCoroutine { continuation ->
        debugLog(sessionId, "Tool callback request") { "tool=$toolName\narguments=$argumentsJson" }
        toolExecutorApi.callTool(sessionId, toolName, argumentsJson) { result ->
            if (continuation.isActive) continuation.resumeWith(result)
        }
    }

    private fun buildGenerateRequest(
        prompt: String,
        bitmap: Bitmap?,
        options: EdgeGenerationOptions?,
        nativeTools: List<FunctionDeclaration> = emptyList(),
    ): GenerateContentRequest {
        val builder = if (bitmap == null)
            GenerateContentRequest.Builder(TextPart(prompt))
        else GenerateContentRequest.Builder(ImagePart(bitmap), TextPart(prompt))
        return builder.apply {
            options?.temperature?.let { temperature = it.toFloat() }
            options?.maxOutputTokens?.let { maxOutputTokens = it.toInt() }
            options?.systemInstructions?.let { systemInstruction = SystemInstruction(it) }
            if (options?.thinkingMode == true) enableThinking = true
            if (nativeTools.isNotEmpty()) setTools(nativeTools)
        }.build()
    }
}
