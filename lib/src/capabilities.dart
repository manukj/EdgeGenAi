import 'package:flutter/foundation.dart';

import '../edge_gen_ai_platform_interface.dart';
import 'messages.g.dart';

/// Check each capability separately, even on devices that support prompts.
extension EdgeGenAICapabilities on EdgeGenAIFeature {
  bool get androidOnly => switch (this) {
    EdgeGenAIFeature.thinkingMode ||
    EdgeGenAIFeature.agent ||
    EdgeGenAIFeature.appFunctions ||
    EdgeGenAIFeature.embeddings ||
    EdgeGenAIFeature.decisions ||
    EdgeGenAIFeature.speechRecognition ||
    EdgeGenAIFeature.textToSpeech ||
    EdgeGenAIFeature.speechTranslation => true,
    _ => false,
  };

  /// Download the feature with its default locale, where applicable.
  Stream<EdgeGenAIDownloadProgress> downloadModel() async* {
    await requireAvailable(this, downloading: true);
    yield* EdgeGenAIPlatform.instance.downloadModel(this);
  }

  Future<EdgeGenAIAvailability> checkAvailability() async {
    if (androidOnly && defaultTargetPlatform != TargetPlatform.android) {
      return EdgeGenAIAvailability.unavailable;
    }
    return EdgeGenAIPlatform.instance.checkAvailability(this);
  }
}

Future<void> requireAvailable(
  EdgeGenAIFeature feature, {
  Future<EdgeGenAIAvailability> Function()? check,
  bool downloading = false,
}) async {
  final status = await (check ?? feature.checkAvailability)();
  if (status == EdgeGenAIAvailability.unavailable) {
    throw UnsupportedError('${feature.name} is unavailable on this device.');
  }
  if (status != EdgeGenAIAvailability.available &&
      !(downloading && status == EdgeGenAIAvailability.downloadable)) {
    throw StateError('${feature.name} is ${status.name}.');
  }
}
