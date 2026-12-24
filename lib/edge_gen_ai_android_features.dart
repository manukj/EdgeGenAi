import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'src/capabilities.dart';
import 'src/messages.g.dart';

final _api = EdgeGenAIAndroidApi();

/// Each model is checked independently. Speech availability is locale-specific.
abstract class _Client {
  const _Client(this._feature, [this._locale, this._target]);
  final EdgeGenAIFeature _feature;
  final String? _locale;
  final String? _target;

  Future<EdgeGenAIAvailability> checkAvailability() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return EdgeGenAIAvailability.unavailable;
    }
    if (_locale == null) return _feature.checkAvailability();
    return _api.speechStatus(_feature, _locale, _target);
  }

  Future<void> _ready() => requireAvailable(_feature, check: checkAvailability);

  /// Wait for the device to finish downloading this model.
  Future<void> downloadModel() async {
    await requireAvailable(
      _feature,
      check: checkAvailability,
      downloading: true,
    );
    await _api.download(_feature, _locale, _target);
  }
}

/// Android text embeddings. Compare vectors from the same model and dimensions.
class EdgeGenAIEmbedder extends _Client {
  const EdgeGenAIEmbedder() : super(EdgeGenAIFeature.embeddings);

  Future<List<double>> embed(String text, {int? dimensions}) async {
    await _ready();
    if (dimensions != null && dimensions <= 0) {
      throw ArgumentError.value(dimensions, 'dimensions');
    }
    return _api.embed(text, dimensions);
  }

  Future<int> countTokens(String text) async {
    await _ready();
    return _api.countEmbeddingTokens(text);
  }

  /// Cosine similarity for ranking locally stored embeddings.
  static double similarity(List<double> a, List<double> b) {
    if (a.length != b.length) throw ArgumentError('Vector lengths differ.');
    double dot = 0, aa = 0, bb = 0;
    for (var i = 0; i < a.length; i++) {
      dot += a[i] * b[i];
      aa += a[i] * a[i];
      bb += b[i] * b[i];
    }
    final length = math.sqrt(aa * bb);
    if (length == 0 || !length.isFinite) throw ArgumentError('Invalid vector.');
    return dot / length;
  }
}

/// Android Decisions API. Score levels are supplied from low to high.
class EdgeGenAIDecision extends _Client {
  const EdgeGenAIDecision() : super(EdgeGenAIFeature.decisions);

  Future<EdgeGenAIDecisionResult> ask(String text, String question) =>
      _decide(EdgeGenAIDecisionKind.boolean, text, question, const []);

  Future<EdgeGenAIDecisionResult> classify(
    String text,
    String question,
    List<String> choices,
  ) => _decide(EdgeGenAIDecisionKind.choice, text, question, choices);

  Future<EdgeGenAIDecisionResult> score(
    String text,
    String question,
    List<String> levels,
  ) => _decide(EdgeGenAIDecisionKind.score, text, question, levels);

  Future<EdgeGenAIDecisionResult> _decide(
    EdgeGenAIDecisionKind kind,
    String text,
    String question,
    List<String> labels,
  ) async {
    await _ready();
    if (kind != EdgeGenAIDecisionKind.boolean &&
        (labels.length < 2 ||
            labels.toSet().length != labels.length ||
            labels.any((label) => label.trim().isEmpty))) {
      throw ArgumentError('Provide at least two distinct, non-empty labels.');
    }
    return _api.decide(kind, text, question, labels);
  }
}

/// Transcribe raw little-endian 16-bit mono PCM at 16 kHz on Android.
class EdgeGenAISpeechRecognizer extends _Client {
  const EdgeGenAISpeechRecognizer({String locale = 'en-US'})
    : super(EdgeGenAIFeature.speechRecognition, locale);

  Future<EdgeGenAITranscript> transcribe(Uint8List pcm) async {
    await _ready();
    _checkPcm(pcm);
    return _api.transcribe(_locale!, pcm);
  }
}

/// Translate raw 16-bit mono PCM at 16 kHz into text on Android.
class EdgeGenAISpeechTranslator extends _Client {
  const EdgeGenAISpeechTranslator({
    required String source,
    required String target,
  }) : super(EdgeGenAIFeature.speechTranslation, source, target);

  Future<String> translate(Uint8List pcm) async {
    await _ready();
    _checkPcm(pcm);
    return _api.translateSpeech(_locale!, _target!, pcm);
  }
}

void _checkPcm(Uint8List pcm) {
  if (pcm.isEmpty || pcm.length.isOdd) {
    throw ArgumentError('Expected complete, non-empty 16-bit PCM samples.');
  }
}

class _SpeechEvents extends EdgeGenAISpeechEvents {
  final callbacks = <int, void Function(int, int)>{};
  @override
  void wordStarted(int requestId, int start, int end) =>
      callbacks[requestId]?.call(start, end);
}

/// Android speech playback with UTF-16 word ranges (end exclusive).
class EdgeGenAITextToSpeech extends _Client {
  EdgeGenAITextToSpeech({String locale = 'en-US'})
    : super(EdgeGenAIFeature.textToSpeech, locale);
  static final _events = _SpeechEvents();
  static int _next = 0;
  int? _active;

  Future<void> speak(
    String text, {
    void Function(int start, int end)? onWord,
  }) async {
    if (_active != null) throw StateError('Speech is already active.');
    final id = ++_next;
    _active = id;
    try {
      await _ready();
      if (_active != id) return;
      EdgeGenAISpeechEvents.setUp(_events);
      if (onWord != null) _events.callbacks[id] = onWord;
      await _api.speak(_locale!, text, id);
    } finally {
      _events.callbacks.remove(id);
      if (_active == id) _active = null;
    }
  }

  Future<void> stop() async {
    final id = _active;
    if (id == null) return;
    _active = null;
    _events.callbacks.remove(id);
    if (defaultTargetPlatform == TargetPlatform.android) {
      await _api.stopSpeech(id);
    }
  }
}

/// Android AppFunctions registered by the host app.
class EdgeGenAIAppFunctions {
  const EdgeGenAIAppFunctions();
  Future<EdgeGenAIAvailability> checkAvailability() =>
      EdgeGenAIFeature.appFunctions.checkAvailability();

  Future<List<String>> discover() async {
    await requireAvailable(EdgeGenAIFeature.appFunctions);
    return _api.appFunctions();
  }
}

/// Android agent with optional, explicitly allowed in-app functions.
/// Only allow functions safe to execute automatically.
class EdgeGenAIAgent extends _Client {
  EdgeGenAIAgent({
    required this.instructions,
    List<String> appFunctions = const [],
    this.maxTurns = 10,
    this.compactAfterTurns = 8,
  }) : appFunctions = List.unmodifiable(appFunctions),
       super(EdgeGenAIFeature.agent);
  final String instructions;
  final List<String> appFunctions;
  final int maxTurns;
  final int? compactAfterTurns;
  static int _next = 0;
  final String _id = 'agent-${_next++}';
  String? _snapshot;
  bool _running = false;
  bool _stopped = false;

  void _checkIdle() {
    if (_running) throw StateError('An agent turn is already running.');
  }

  Future<String> run(String prompt) async {
    _checkIdle();
    _running = true;
    _stopped = false;
    try {
      await _ready();
      if (appFunctions.isNotEmpty) {
        await requireAvailable(EdgeGenAIFeature.appFunctions);
      }
      if (_stopped) throw StateError('Agent stopped before execution.');
      final reply = await _api.runAgent(
        _id,
        prompt,
        instructions,
        appFunctions,
        maxTurns,
        compactAfterTurns,
        _snapshot,
      );
      _snapshot = reply.snapshot;
      return reply.text;
    } finally {
      _running = false;
    }
  }

  Future<void> stop() async {
    if (!_running) return;
    _stopped = true;
    if (defaultTargetPlatform == TargetPlatform.android) {
      await _api.stopAgent(_id);
    }
  }

  /// Serialized ML Kit session. Keep private and restore with the same tools.
  String? saveConversation() => _snapshot;
  void restoreConversation(String snapshot) {
    _checkIdle();
    if (snapshot.isEmpty) throw ArgumentError('Empty agent snapshot.');
    _snapshot = snapshot;
  }

  void resetConversation() {
    _checkIdle();
    _snapshot = null;
  }
}
