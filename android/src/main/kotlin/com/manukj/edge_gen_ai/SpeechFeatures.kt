package com.manukj.edge_gen_ai

import android.media.AudioAttributes
import android.os.ParcelFileDescriptor
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.common.audio.AudioSource
import com.google.mlkit.genai.speechrecognition.*
import com.google.mlkit.genai.speechtranslation.*
import com.google.mlkit.genai.texttospeech.*
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch

internal class SpeechFeatures(private val events: EdgeSpeechEvents) {
    private val playback = mutableMapOf<Long, SpeechSynthesizer>()

    private fun recognizer(locale: String) = SpeechRecognition.getClient(
        speechRecognizerOptions {
            this.locale = Locale.forLanguageTag(locale)
            preferredMode = SpeechRecognizerOptions.Mode.MODE_ADVANCED
        }
    )

    private fun translator(source: String, target: String) = SpeechTranslation.getClient(
        SpeechTranslatorOptions.Builder(Locale.forLanguageTag(source), Locale.forLanguageTag(target)).build()
    )

    // genai-text-to-speech 1.0.0-alpha2 ships without Kotlin default-argument bridges
    // (NoSuchMethodError at runtime), so never rely on its defaults; pass every argument.
    private fun synthesizer(locale: String) =
        SpeechSynthesis.getClient(SpeechSynthesizerOptions.Builder(Locale.forLanguageTag(locale)).build())

    private suspend fun SpeechSynthesizer.voice(locale: String): VoiceInfo? {
        val voices = getSupportedVoices(Locale.forLanguageTag(locale))
        return voices.firstOrNull { checkStatus(it).status == FeatureStatus.AVAILABLE }
            ?: voices.firstOrNull { checkStatus(it).status != FeatureStatus.UNAVAILABLE }
    }

    suspend fun status(feature: EdgeFeature, locale: String, target: String?,
                       download: Boolean = false): Int = when (feature) {
        EdgeFeature.SPEECH_RECOGNITION -> recognizer(locale).use {
            if (download) it.download().awaitDownload()
            it.checkStatus()
        }
        EdgeFeature.SPEECH_TRANSLATION -> translator(locale, requireNotNull(target)).use {
            if (download) it.download().awaitDownload()
            it.checkStatus()
        }
        EdgeFeature.TEXT_TO_SPEECH -> synthesizer(locale).use {
            val voice = it.voice(locale) ?: return@use FeatureStatus.UNAVAILABLE
            val status = it.checkStatus(voice).status
            if (!download || status != FeatureStatus.DOWNLOADABLE) return@use status
            it.download(voice).awaitDownload()
            it.checkStatus(voice).status
        }
        else -> error("Expected a speech feature.")
    }

    suspend fun transcribe(locale: String, pcm: ByteArray): EdgeTranscript = coroutineScope {
        val segments = mutableListOf<String>()
        val words = mutableListOf<EdgeWord>()
        recognizer(locale).use { client ->
            // ML Kit requires a streaming source for word timings, even for recorded PCM.
            val (read, write) = ParcelFileDescriptor.createPipe()
            val writer = launch(Dispatchers.IO) {
                ParcelFileDescriptor.AutoCloseOutputStream(write).use { it.write(pcm) }
            }
            try {
                AudioSource.fromPfd(read, AudioSource.Mode.STREAMING).use { source ->
                    val request = speechRecognizerRequest {
                        audioSource = source
                        recognitionOptions { enableWordTiming = true }
                    }
                    client.startRecognition(request).collect { event ->
                        when (event) {
                            is SpeechRecognizerResponse.FinalTextResponse -> {
                                segments.add(event.text)
                                event.wordTimings.forEach { words.add(EdgeWord(it.text, it.timestampMs)) }
                            }
                            is SpeechRecognizerResponse.ErrorResponse -> throw event.e
                            else -> Unit
                        }
                    }
                }
            } finally {
                read.close()
                writer.cancel()
                write.close()
            }
        }
        EdgeTranscript(segments.joinToString(" "), words)
    }

    suspend fun translate(locale: String, target: String, pcm: ByteArray): String =
        translator(locale, target).use { client ->
            val source = Locale.forLanguageTag(locale)
            val chunks = flow {
                for (offset in pcm.indices step 3200) {
                    emit(TranslationAudio(source, pcm.copyOfRange(offset, minOf(offset + 3200, pcm.size))))
                }
            }
            val result = mutableListOf<String>()
            val request = SpeechTranslatorRequest.Builder(chunks).build()
            client.startTranslation(request).collect { event ->
                when (event) {
                    is SpeechTranslatorResponse.Text -> result.add(event.translatedText)
                    is SpeechTranslatorResponse.ErrorResponse -> throw event.e
                    else -> Unit
                }
            }
            result.joinToString(" ")
        }

    suspend fun speak(locale: String, text: String, id: Long) {
        synthesizer(locale).use { client ->
            playback[id] = client
            try {
                val voice = requireNotNull(client.voice(locale)) { "No available voice." }
                if (playback[id] !== client) return
                val request = SpeechSynthesizerRequest(
                    input = SpeechSynthesizerRequest.Input.Text(text, voice),
                    audioAttributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build(),
                    queueMode = SpeechSynthesizerRequest.QueueMode.QUEUE_ADD,
                )
                client.synthesize(request).collect { event ->
                    when (event) {
                        is SpeechSynthesizerResponse.RangeStart ->
                            events.wordStarted(id, event.start.toLong(), event.end.toLong()) {}
                        is SpeechSynthesizerResponse.Error -> error("Speech error ${event.errorCode}")
                        else -> Unit
                    }
                }
            } finally {
                playback.remove(id)
            }
        }
    }

    fun stop(id: Long) { playback.remove(id)?.stop() }
}
