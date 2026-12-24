import 'dart:typed_data';

import 'edge_gen_ai_availability.dart';
import 'edge_gen_ai_download_progress.dart';
import 'edge_gen_ai_generation_options.dart';
import 'edge_gen_ai_platform_interface.dart';
import 'edge_gen_ai_tool.dart';
import 'src/capabilities.dart';

/// The general-purpose on-device prompt feature: send free-form prompts
/// (optionally with an image) and stream the model's response.
///
/// Backed by ML Kit GenAI's Prompt API (Gemini Nano) on Android and by
/// Apple's Foundation Models on iOS.
class EdgePrompt {
  /// Each generation is independent. Tools require native function calling.
  EdgePrompt({this.tools = const [], this.systemInstructions})
    : _sessionId = 'prompt-${_nextSessionId++}';

  /// Backs the per-instance session ids; a simple incrementing counter is
  /// enough because ids only need to be unique within this app process.
  static int _nextSessionId = 0;

  /// Identifies this instance's request on the platform side.
  final String _sessionId;

  /// Instructions fixed when creating this prompt, including across turns.
  final String? systemInstructions;

  /// The tools (functions) the model may call while generating. See
  /// [EdgeTool] for how tool calling differs per platform.
  final List<EdgeTool> tools;

  /// Checks whether the on-device prompt feature is available.
  ///
  /// This does not download or enable the model — it only reports the
  /// current state so the app can decide what UI to show.
  Future<EdgeAvailability> checkAvailability() {
    return EdgeFeature.prompt.checkAvailability();
  }

  /// Triggers the on-device model download (if one is needed) and streams
  /// progress updates until it completes or fails.
  ///
  /// On iOS, Apple Intelligence must be enabled by the person in Settings —
  /// there's nothing for the app to trigger, so this immediately completes.
  Stream<EdgeDownloadProgress> downloadModel() {
    return EdgeFeature.prompt.downloadModel();
  }

  /// Sends [prompt] to the on-device model and streams its generated text.
  ///
  /// Pass [image] (encoded image bytes, for example PNG or JPEG) to include
  /// a single image alongside the prompt. Both platforms support at most
  /// one image per call.
  ///
  /// Each event is the full response text generated so far, not just the
  /// newly-added chunk, so UI code can simply display the latest event.
  Stream<String> generateContent(
    String prompt, {
    EdgeGenerationOptions? options,
    Uint8List? image,
  }) async* {
    if (options?.thinkingMode == true) {
      await requireAvailable(EdgeFeature.thinkingMode);
    }
    final instructions = systemInstructions ?? options?.systemInstructions;
    if (tools.isNotEmpty) {
      await requireAvailable(EdgeFeature.nativeFunctionCalling);
    }
    if (instructions != null) {
      await requireAvailable(EdgeFeature.systemInstructions);
      options = EdgeGenerationOptions(
        temperature: options?.temperature,
        maxOutputTokens: options?.maxOutputTokens,
        thinkingMode: options?.thinkingMode,
        systemInstructions: instructions,
      );
    }
    if (instructions == null && options?.thinkingMode != true) {
      await requireAvailable(EdgeFeature.prompt);
    }
    yield* EdgePlatform.instance.generateContent(
      _sessionId,
      prompt,
      options: options,
      image: image,
      tools: tools,
    );
  }

  /// Total model context in tokens, shared by input and output.
  Future<int> getContextSize() async {
    await requireAvailable(EdgeFeature.prompt);
    return EdgePlatform.instance.getContextSize();
  }

  /// Stops the active response.
  Future<void> stop() {
    return EdgePlatform.instance.stopGeneration(_sessionId);
  }
}
