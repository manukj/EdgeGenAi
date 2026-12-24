import 'package:flutter/foundation.dart';

import '../edge_gen_ai_platform_interface.dart';
import 'messages.g.dart';

/// Check each capability separately, even on devices that support prompts.
extension EdgeCapabilities on EdgeFeature {
  bool get androidOnly => switch (this) {
    EdgeFeature.thinkingMode ||
    EdgeFeature.agent ||
    EdgeFeature.appFunctions ||
    EdgeFeature.embeddings ||
    EdgeFeature.decisions ||
    EdgeFeature.speechRecognition ||
    EdgeFeature.textToSpeech ||
    EdgeFeature.speechTranslation => true,
    _ => false,
  };

  /// Download the feature with its default locale, where applicable.
  Stream<EdgeDownloadProgress> downloadModel() async* {
    await requireAvailable(this, downloading: true);
    yield* EdgePlatform.instance.downloadModel(this);
  }

  Future<EdgeAvailability> checkAvailability() async {
    if (androidOnly && defaultTargetPlatform != TargetPlatform.android) {
      return EdgeAvailability.unavailable;
    }
    return EdgePlatform.instance.checkAvailability(this);
  }
}

Future<void> requireAvailable(
  EdgeFeature feature, {
  Future<EdgeAvailability> Function()? check,
  bool downloading = false,
}) async {
  final status = await (check ?? feature.checkAvailability)();
  if (status == EdgeAvailability.unavailable) {
    throw UnsupportedError('${feature.name} is unavailable on this device.');
  }
  if (status != EdgeAvailability.available &&
      !(downloading && status == EdgeAvailability.downloadable)) {
    throw EdgeModelSetupError(feature, status);
  }
}

/// The device supports the feature, but its model still needs setup.
class EdgeModelSetupError extends StateError {
  EdgeModelSetupError(this.feature, this.status)
    : super('${feature.name} is ${status.name}.');
  final EdgeFeature feature;
  final EdgeAvailability status;
}

/// Generation was stopped before a final answer became available.
class EdgeCancelledError extends StateError {
  EdgeCancelledError() : super('Generation cancelled.');
}
