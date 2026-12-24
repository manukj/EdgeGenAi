import 'dart:async';
import 'package:edge_gen_ai/edge_gen_ai.dart';
import 'package:edge_gen_ai/src/messages.g.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const prefix = 'dev.flutter.pigeon.edge_gen_ai.';

  void mock(String method, Object? Function(List<Object?> args) handler) {
    final name = '$prefix$method';
    final codec = EdgeAndroidApi.pigeonChannelCodec;
    messenger.setMockMessageHandler(name, (message) async {
      final args = codec.decodeMessage(message) as List<Object?>?;
      return codec.encodeMessage([handler(args ?? [])]);
    });
    addTearDown(() => messenger.setMockMessageHandler(name, null));
  }

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('unavailable and setup states remain distinguishable', () async {
    var status = EdgeAvailability.unavailable;
    mock('EdgeHostApi.checkAvailability', (_) => status);
    await expectLater(EdgeSummarizer().summarize('x'), throwsUnsupportedError);
    for (status in [
      EdgeAvailability.downloadable,
      EdgeAvailability.notYetReady,
    ]) {
      await expectLater(
        EdgeSummarizer().summarize('x'),
        throwsA(
          isA<EdgeModelSetupError>().having((e) => e.status, 'status', status),
        ),
      );
    }
  });

  for (final os in [TargetPlatform.iOS, TargetPlatform.macOS]) {
    test('Android-only APIs on $os fail before sending native calls', () async {
      debugDefaultTargetPlatformOverride = os;
      for (final feature in EdgeFeature.values.where((f) => f.androidOnly)) {
        expect(await feature.checkAvailability(), EdgeAvailability.unavailable);
      }
      await expectLater(
        const EdgeEmbedder().embed('hi'),
        throwsUnsupportedError,
      );
      await expectLater(
        const EdgeDecision().ask('a', 'b'),
        throwsUnsupportedError,
      );
      await expectLater(
        const EdgeAppFunctions().discover(),
        throwsUnsupportedError,
      );
      await expectLater(EdgeTextToSpeech().speak('Hi'), throwsUnsupportedError);
      await expectLater(
        const EdgeSpeechRecognizer().transcribe(Uint8List(2)),
        throwsUnsupportedError,
      );
      await expectLater(
        const EdgeSpeechTranslator(
          source: 'en-US',
          target: 'es-ES',
        ).translate(Uint8List(2)),
        throwsUnsupportedError,
      );
      await expectLater(
        EdgePrompt().generateContent(
          'hi',
          options: EdgeGenerationOptions(thinkingMode: true),
        ),
        emitsError(isA<UnsupportedError>()),
      );
    });
  }

  test(
    'unsupported Android model and downloadable model are distinct',
    () async {
      mock(
        'EdgeHostApi.checkAvailability',
        (args) => args.first == EdgeFeature.embeddings
            ? EdgeAvailability.unavailable
            : EdgeAvailability.downloadable,
      );
      await expectLater(
        const EdgeEmbedder().embed('a'),
        throwsUnsupportedError,
      );
      await expectLater(const EdgeDecision().ask('a', 'b'), throwsStateError);
    },
  );

  test(
    'speech timing and read-aloud word ranges stay with their request',
    () async {
      mock('EdgeAndroidApi.speechStatus', (_) => EdgeAvailability.available);
      mock(
        'EdgeAndroidApi.transcribe',
        (_) => EdgeTranscript(
          text: 'Hello',
          words: [EdgeWord(text: 'Hello', timestampMs: 120)],
        ),
      );
      final result = await const EdgeSpeechRecognizer().transcribe(
        Uint8List(2),
      );
      expect(result.words.single.timestampMs, 120);
      const channel = '${prefix}EdgeAndroidApi.speak';
      final codec = EdgeAndroidApi.pigeonChannelCodec;
      messenger.setMockMessageHandler(channel, (message) async {
        final args = codec.decodeMessage(message) as List<Object?>;
        final id = args.last as int;
        for (final key in [id + 1, id]) {
          await messenger.handlePlatformMessage(
            '${prefix}EdgeSpeechEvents.wordStarted',
            codec.encodeMessage([key, 0, 5]),
            (_) {},
          );
        }
        return codec.encodeMessage([null]);
      });
      addTearDown(() => messenger.setMockMessageHandler(channel, null));
      final words = <String>[];
      await EdgeTextToSpeech().speak(
        'Hello world',
        onWord: (start, end) => words.add('Hello world'.substring(start, end)),
      );
      expect(words, ['Hello']);
    },
  );

  test(
    'stopping an agent while checking availability prevents tool dispatch',
    () async {
      mock('EdgeHostApi.checkAvailability', (_) => EdgeAvailability.available);
      mock('EdgeAndroidApi.stopAgent', (_) => null);
      final agent = EdgeAgent(instructions: 'help');
      final pending = expectLater(agent.run('start'), throwsStateError);
      await agent.stop();
      await pending;
      await expectLater(agent.saveConversation(), throwsStateError);
    },
  );

  test('locale pair and audio bytes reach the translator', () async {
    mock('EdgeAndroidApi.speechStatus', (args) {
      expect(args, [EdgeFeature.speechTranslation, 'en-US', 'es-ES']);
      return EdgeAvailability.available;
    });
    mock('EdgeAndroidApi.translateSpeech', (args) {
      expect(args.last, [1, 0]);
      return 'Hola';
    });
    const translator = EdgeSpeechTranslator(source: 'en-US', target: 'es-ES');
    await expectLater(translator.translate(Uint8List(1)), throwsArgumentError);
    expect(await translator.translate(Uint8List.fromList([1, 0])), 'Hola');
  });

  test('embedding dimensions and probabilities round trip', () async {
    mock('EdgeHostApi.checkAvailability', (_) => EdgeAvailability.available);
    mock('EdgeAndroidApi.embed', (args) {
      expect(args, ['hello', 2]);
      return [0.4, 0.6];
    });
    mock('EdgeAndroidApi.countEmbeddingTokens', (_) => 5);
    mock('EdgeAndroidApi.decide', (args) {
      expect(args.first, EdgeDecisionKind.choice);
      expect(args.last, ['food', 'other']);
      return EdgeDecisionResult(
        confidence: 0.9,
        probabilities: [0.9, 0.1],
        label: 'food',
      );
    });
    const model = EdgeEmbedder();
    expect(await model.embed('hello', dimensions: 2), [0.4, 0.6]);
    expect(await model.countTokens('hello'), 5);
    await expectLater(model.embed('hello', dimensions: 0), throwsArgumentError);
    const decisions = EdgeDecision();
    await expectLater(
      decisions.classify('x', 'y', ['same', 'same']),
      throwsArgumentError,
    );
    final result = await decisions.classify('pizza', 'Topic?', [
      'food',
      'other',
    ]);
    expect(result.label, 'food');
    expect(result.probabilities, [0.9, 0.1]);
  });

  test('agent scopes allowed functions and snapshots to its session', () async {
    mock('EdgeHostApi.checkAvailability', (_) => EdgeAvailability.available);
    final seen = <Object?>[];
    mock('EdgeAndroidApi.runAgent', (args) {
      seen.add(args.last);
      expect(args[3], ['getLocalDate']);
      expect(args.sublist(4, 6), [7, 3]);
      return EdgeAgentReply(text: 'done', snapshot: 'state');
    });
    final agent = EdgeAgent(
      instructions: 'help',
      android: AndroidAgentOptions(
        appFunctions: ['getLocalDate'],
        maxTurns: 7,
        compactAfterTurns: 3,
      ),
    );
    expect(await agent.run('hello'), 'done');
    final snapshot = await agent.saveConversation();
    await agent.run('next');
    await agent.resetConversation();
    await agent.run('new');
    await agent.restoreConversation(snapshot);
    await agent.run('restored');
    expect(seen, [null, 'state', null, 'state']);
  });

  test('omitted settings preserve ML Kit defaults', () async {
    mock('EdgeHostApi.checkAvailability', (_) => EdgeAvailability.available);
    mock('EdgeAndroidApi.runAgent', (args) {
      expect(args.sublist(3, 6), [[], null, null]);
      return EdgeAgentReply(text: 'done', snapshot: 'state');
    });
    expect(await EdgeAgent().run('x'), 'done');
    expect(() => AndroidAgentOptions(maxTurns: 0), throwsRangeError);
  });

  test('native AppFunction callbacks are scoped to one active turn', () async {
    mock('EdgeHostApi.checkAvailability', (_) => EdgeAvailability.available);
    const channel = '${prefix}EdgeAndroidApi.runAgent';
    final codec = EdgeAndroidApi.pigeonChannelCodec;
    var calls = 0;
    messenger.setMockMessageHandler(channel, (message) async {
      final args = codec.decodeMessage(message) as List;
      final id = args.first;
      expect(args[3], ['getWeather']);
      final reply = Completer<ByteData?>();
      await messenger.handlePlatformMessage(
        '${prefix}EdgeToolExecutorApi.callTool.$id',
        codec.encodeMessage([id, 'getWeather', '{"city":"London"}']),
        reply.complete,
      );
      expect(codec.decodeMessage(await reply.future), ['London']);
      await messenger.handlePlatformMessage(
        '${prefix}EdgeAgentEvents.text',
        codec.encodeMessage([id, 'Lon']),
        (_) {},
      );
      return codec.encodeMessage([
        EdgeAgentReply(text: 'London', snapshot: 'saved'),
      ]);
    });
    addTearDown(() => messenger.setMockMessageHandler(channel, null));
    final agent = EdgeAgent(
      tools: [
        EdgeTool(
          name: 'getWeather',
          description: 'weather',
          onCall: (args) async {
            calls++;
            return args['city'] as String;
          },
        ),
      ],
    );
    final events = await agent.runStream('weather').toList();
    expect(events.whereType<EdgeAgentText>().map((e) => e.text), [
      'Lon',
      'London',
    ]);
    expect(events.last, isA<EdgeAgentCompleted>());
    expect(calls, 1);
  });
}
