import 'edge_gen_ai_availability.dart';
import 'edge_gen_ai_download_progress.dart';
import 'edge_gen_ai_platform_interface.dart';
import 'src/capabilities.dart';

/// The on-device text summarization feature.
///
/// Backed by ML Kit GenAI's Summarization API on Android and by a
/// task-specific Foundation Models prompt on iOS.
class EdgeSummarizer {
  /// Checks whether the on-device summarization feature is available.
  Future<EdgeAvailability> checkAvailability() {
    return EdgeFeature.summarization.checkAvailability();
  }

  /// Triggers the summarization model download (if one is needed) and
  /// streams progress updates until it completes or fails.
  ///
  /// On iOS, Apple Intelligence must be enabled by the person in Settings —
  /// there's nothing for the app to trigger, so this immediately completes.
  Stream<EdgeDownloadProgress> downloadModel() {
    return EdgeFeature.summarization.downloadModel();
  }

  /// Summarizes [text] and returns the summary as bullet points.
  Future<String> summarize(String text) async {
    await requireAvailable(EdgeFeature.summarization);
    return EdgePlatform.instance.summarize(text);
  }
}
