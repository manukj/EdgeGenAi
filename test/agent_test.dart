import 'dart:async';
import 'dart:convert';

import 'package:edge_gen_ai/edge_gen_ai.dart';
import 'package:edge_gen_ai/edge_gen_ai_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _Model extends EdgePlatform {
  final history = <String, String>{};
  final requests = <String>[];
  bool available = true;
  bool native = false;
  bool? memory;
  EdgeGenerationOptions? options;
  StreamController<String>? responses;

  @override
  Future<EdgeAvailability> checkAvailability(EdgeFeature feature) async {
    if (!available ||
        (feature == EdgeFeature.nativeFunctionCalling && !native)) {
      return EdgeAvailability.unavailable;
    }
    return EdgeAvailability.available;
  }

  @override
  Stream<String> generateContent(
    String sessionId,
    String prompt, {
    EdgeGenerationOptions? options,
    bool useMemory = false,
    Uint8List? image,
    List<EdgeTool> tools = const [],
  }) async* {
    requests.add(prompt);
    memory = useMemory;
    this.options = options;
    if (responses != null) {
      yield* responses!.stream;
      return;
    }
    final previous = history[sessionId] ?? '';
    if (useMemory) history[sessionId] = prompt;
    yield previous;
    yield '$previous/$prompt';
  }

  @override
  Future<void> stopGeneration(String sessionId) async {
    await responses?.close();
  }

  @override
  Future<void> resetConversation(String sessionId) async {
    history.remove(sessionId);
  }

  @override
  Future<Uint8List> saveConversation(String id) async =>
      utf8.encode(history[id]!);
  @override
  Future<void> restoreConversation(String id, Uint8List snapshot) async {
    history[id] = utf8.decode(snapshot);
  }
}

void main() {
  final original = EdgePlatform.instance;
  late _Model model;
  setUp(() {
    model = _Model();
    EdgePlatform.instance = model;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });
  tearDown(() {
    EdgePlatform.instance = original;
    debugDefaultTargetPlatformOverride = null;
  });

  for (final os in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
  ]) {
    test('isolates, recalls, resets and disposes on $os', () async {
      debugDefaultTargetPlatformOverride = os;
      final first = EdgeAgent(instructions: 'brief');
      final second = EdgeAgent();
      expect(await first.run('London'), '/London');
      expect(model.options!.systemInstructions, 'brief');
      expect(
        first.backend,
        os == TargetPlatform.android
            ? EdgeAgentBackend.androidManaged
            : EdgeAgentBackend.appleNative,
      );
      model.native = true;
      expect(await first.run('where'), 'London/where');
      model.native = false;
      expect(await second.run('where'), '/where');
      await first.resetConversation();
      expect(await first.run('again'), '/again');
      await first.dispose();
      await second.dispose();
      expect(model.history, isEmpty);
      await expectLater(first.run('closed'), throwsStateError);
    });
  }

  test(
    'unsupported model and native-only options fail before generation',
    () async {
      model.available = false;
      await expectLater(EdgeAgent().run('x'), throwsUnsupportedError);
      model.available = true;
      await expectLater(
        EdgeAgent(appFunctions: ['private']).run('x'),
        throwsUnsupportedError,
      );
      expect(model.requests, isEmpty);
    },
  );
}
