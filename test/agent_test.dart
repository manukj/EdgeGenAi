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

  test('reusing Prompt never sends history or a JSON tool request', () async {
    final prompt = EdgePrompt();
    await prompt.generateContent('London').drain<void>();
    expect(await prompt.generateContent('where').last, '/where');
    expect(model.memory, false);
    final withTools = EdgePrompt(
      tools: [
        EdgeTool(
          name: 'weather',
          description: 'weather',
          onCall: (_) async => 'sun',
        ),
      ],
    );
    await expectLater(
      withTools.generateContent('x').last,
      throwsUnsupportedError,
    );
    expect(model.requests, ['London', 'where']);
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
        EdgeAgent(
          android: AndroidAgentOptions(appFunctions: ['private']),
        ).run('x'),
        throwsUnsupportedError,
      );
      expect(model.requests, isEmpty);
    },
  );

  test('cumulative text matches the only terminal answer', () async {
    final agent = EdgeAgent();
    final events = await agent.runStream('first').toList();
    expect(events.whereType<EdgeAgentText>().last.text, '/first');
    expect((events.last as EdgeAgentCompleted).text, '/first');
    expect(events.where((e) => e is! EdgeAgentText), hasLength(1));
    model.available = false;
    final failure = await agent.runStream('x').single as EdgeAgentFailure;
    expect(failure.error, isA<UnsupportedError>());
  });

  test('stop finishes an active stream with one cancellation', () async {
    final agent = EdgeAgent();
    final controller = model.responses = StreamController<String>();
    final subscribed = Completer<void>();
    controller.onListen = subscribed.complete;
    final events = agent.runStream('go').toList();
    await subscribed.future;
    await expectLater(agent.run('busy'), throwsStateError);
    await agent.stop();
    expect((await events).single, isA<EdgeAgentCancelled>());
    await agent.dispose();
  });

  test(
    'snapshot survives recreation and rejects corruption and mismatches',
    () async {
      final a = EdgeAgent();
      await a.run('London');
      final saved = await a.saveConversation();
      await a.dispose();
      final b = EdgeAgent();
      await b.restoreConversation(saved);
      final corrupt = jsonDecode(utf8.decode(saved)) as Map;
      corrupt['data'] = 'YWJj';
      await expectLater(
        b.restoreConversation(utf8.encode(jsonEncode(corrupt))),
        throwsFormatException,
      );
      await expectLater(
        b.restoreConversation(Uint8List(0)),
        throwsFormatException,
      );
      expect(await b.run('where'), 'London/where');
      model.native = true;
      await expectLater(
        EdgeAgent().restoreConversation(saved),
        throwsFormatException,
      );
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await expectLater(
        EdgeAgent().restoreConversation(saved),
        throwsFormatException,
      );
    },
  );

  test('Apple ignores native Android options', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final agent = EdgeAgent(
      android: AndroidAgentOptions(appFunctions: ['private'], maxTurns: 2),
    );
    expect(await agent.run('x'), '/x');
    expect(agent.backend, EdgeAgentBackend.appleNative);
  });
}
