import 'edge_gen_ai_availability.dart';
import 'edge_gen_ai_download_progress.dart';
import 'edge_gen_ai_platform_interface.dart';
import 'src/capabilities.dart';
import 'edge_gen_ai_rewrite_style.dart';

/// The on-device text rewriting feature: rewrites text in a chosen
/// [EdgeRewriteStyle].
///
/// Backed by ML Kit GenAI's Rewriting API on Android and by a
/// task-specific Foundation Models prompt on iOS.
class EdgeRewriter {
  /// Checks whether the on-device rewriting feature is available.
  Future<EdgeAvailability> checkAvailability() {
    return EdgeFeature.rewriting.checkAvailability();
  }

  /// Triggers the rewriting model download (if one is needed) and streams
  /// progress updates until it completes or fails.
  ///
  /// On iOS, Apple Intelligence must be enabled by the person in Settings —
  /// there's nothing for the app to trigger, so this immediately completes.
  Stream<EdgeDownloadProgress> downloadModel() {
    return EdgeFeature.rewriting.downloadModel();
  }

  /// Rewrites [text] in the given [style] and returns the rewritten text.
  Future<String> rewrite(String text, {required EdgeRewriteStyle style}) async {
    await requireAvailable(EdgeFeature.rewriting);
    return EdgePlatform.instance.rewrite(text, style: style);
  }
}
