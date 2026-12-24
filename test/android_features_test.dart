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
    final codec = EdgeGenAIAndroidApi.pigeonChannelCodec;
    messenger.setMockMessageHandler(name, (message) async {
      final args = codec.decodeMessage(message) as List<Object?>?;
      return codec.encodeMessage([handler(args ?? [])]);
    });
    addTearDown(() => messenger.setMockMessageHandler(name, null));
  }

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  for (final os in [TargetPlatform.iOS, TargetPlatform.macOS]) {
    test('Android-only APIs on $os fail before sending native calls', () async {
      debugDefaultTargetPlatformOverride = os;
      for (final feature in EdgeGenAIFeature.values.where(
        (f) => f.androidOnly,
      )) {
        expect(
          await feature.checkAvailability(),
          EdgeGenAIAvailability.unavailable,
        );
      }
      await expectLater(
        const EdgeGenAIEmbedder().embed('hi'),
        throwsUnsupportedError,
      );
      await expectLater(
        const EdgeGenAIDecision().ask('a', 'b'),
        throwsUnsupportedError,
      );
      await expectLater(
        EdgeGenAIAgent(instructions: 'help').run('a'),
        throwsUnsupportedError,
      );
      await expectLater(
        const EdgeGenAIAppFunctions().discover(),
        throwsUnsupportedError,
      );
      await expectLater(
        EdgeGenAITextToSpeech().speak('Hi'),
        throwsUnsupportedError,
      );
      await expectLater(
        const EdgeGenAISpeechRecognizer().transcribe(Uint8List(2)),
        throwsUnsupportedError,
      );
      await expectLater(
        const EdgeGenAISpeechTranslator(
          source: 'en-US',
          target: 'es-ES',
        ).translate(Uint8List(2)),
        throwsUnsupportedError,
      );
      await expectLater(
        EdgeGenAIPrompt().generateContent(
          'hi',
          options: EdgeGenAIGenerationOptions(thinkingMode: true),
        ),
        emitsError(isA<UnsupportedError>()),
      );
    });
  }

  test(
    'unsupported Android model and downloadable model are distinct',
    () async {
      mock(
        'EdgeGenAIHostApi.checkAvailability',
        (args) => args.first == EdgeGenAIFeature.embeddings
            ? EdgeGenAIAvailability.unavailable
            : EdgeGenAIAvailability.downloadable,
      );
      await expectLater(
        const EdgeGenAIEmbedder().embed('a'),
        throwsUnsupportedError,
      );
      await expectLater(
        const EdgeGenAIDecision().ask('a', 'b'),
        throwsStateError,
      );
    },
  );

  test(
    'speech timing and read-aloud word ranges stay with their request',
    () async {
      mock(
        'EdgeGenAIAndroidApi.speechStatus',
        (_) => EdgeGenAIAvailability.available,
      );
      mock(
        'EdgeGenAIAndroidApi.transcribe',
        (_) => EdgeGenAITranscript(
          text: 'Hello',
          words: [EdgeGenAIWord(text: 'Hello', timestampMs: 120)],
        ),
      );
      final result = await const EdgeGenAISpeechRecognizer().transcribe(
        Uint8List(2),
      );
      expect(result.words.single.timestampMs, 120);
      const channel = '${prefix}EdgeGenAIAndroidApi.speak';
      final codec = EdgeGenAIAndroidApi.pigeonChannelCodec;
      messenger.setMockMessageHandler(channel, (message) async {
        final args = codec.decodeMessage(message) as List<Object?>;
        final id = args.last as int;
        for (final key in [id + 1, id]) {
          await messenger.handlePlatformMessage(
            '${prefix}EdgeGenAISpeechEvents.wordStarted',
            codec.encodeMessage([key, 0, 5]),
            (_) {},
          );
        }
        return codec.encodeMessage([null]);
      });
      addTearDown(() => messenger.setMockMessageHandler(channel, null));
      final words = <String>[];
      await EdgeGenAITextToSpeech().speak(
        'Hello world',
        onWord: (start, end) => words.add('Hello world'.substring(start, end)),
      );
      expect(words, ['Hello']);
    },
  );

  test(
    'stopping an agent while checking availability prevents tool dispatch',
    () async {
      mock(
        'EdgeGenAIHostApi.checkAvailability',
        (_) => EdgeGenAIAvailability.available,
      );
      mock('EdgeGenAIAndroidApi.stopAgent', (_) => null);
      final agent = EdgeGenAIAgent(instructions: 'help');
      final pending = expectLater(agent.run('start'), throwsStateError);
      await agent.stop();
      await pending;
      expect(agent.saveConversation(), isNull);
    },
  );

  test('locale pair and audio bytes reach the translator', () async {
    mock('EdgeGenAIAndroidApi.speechStatus', (args) {
      expect(args, [EdgeGenAIFeature.speechTranslation, 'en-US', 'es-ES']);
      return EdgeGenAIAvailability.available;
    });
    mock('EdgeGenAIAndroidApi.translateSpeech', (args) {
      expect(args.last, [1, 0]);
      return 'Hola';
    });
    const translator = EdgeGenAISpeechTranslator(
      source: 'en-US',
      target: 'es-ES',
    );
    await expectLater(translator.translate(Uint8List(1)), throwsArgumentError);
    expect(await translator.translate(Uint8List.fromList([1, 0])), 'Hola');
  });

  test('embedding dimensions and probabilities round trip', () async {
    mock(
      'EdgeGenAIHostApi.checkAvailability',
      (_) => EdgeGenAIAvailability.available,
    );
    mock('EdgeGenAIAndroidApi.embed', (args) {
      expect(args, ['hello', 2]);
      return [0.4, 0.6];
    });
    mock('EdgeGenAIAndroidApi.countEmbeddingTokens', (_) => 5);
    mock('EdgeGenAIAndroidApi.decide', (args) {
      expect(args.first, EdgeGenAIDecisionKind.choice);
      expect(args.last, ['food', 'other']);
      return EdgeGenAIDecisionResult(
        confidence: 0.9,
        probabilities: [0.9, 0.1],
        label: 'food',
      );
    });
    const model = EdgeGenAIEmbedder();
    expect(await model.embed('hello', dimensions: 2), [0.4, 0.6]);
    expect(await model.countTokens('hello'), 5);
    await expectLater(model.embed('hello', dimensions: 0), throwsArgumentError);
    const decisions = EdgeGenAIDecision();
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
    mock(
      'EdgeGenAIHostApi.checkAvailability',
      (_) => EdgeGenAIAvailability.available,
    );
    final seen = <Object?>[];
    mock('EdgeGenAIAndroidApi.runAgent', (args) {
      seen.add(args.last);
      expect(args[3], ['getLocalDate']);
      return EdgeGenAIAgentReply(text: 'done', snapshot: 'state');
    });
    final agent = EdgeGenAIAgent(
      instructions: 'help',
      appFunctions: ['getLocalDate'],
    );
    expect(await agent.run('hello'), 'done');
    final snapshot = agent.saveConversation()!;
    await agent.run('next');
    agent.resetConversation();
    await agent.run('new');
    agent.restoreConversation(snapshot);
    await agent.run('restored');
    expect(seen, [null, 'state', null, 'state']);
  });
}
