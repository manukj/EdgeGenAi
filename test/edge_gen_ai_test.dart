import 'dart:typed_data';

import 'package:edge_gen_ai/edge_gen_ai.dart';
import 'package:edge_gen_ai/edge_gen_ai_method_channel.dart';
import 'package:edge_gen_ai/edge_gen_ai_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class MockEdgePlatform with MockPlatformInterfaceMixin implements EdgePlatform {
  @override
  Future<int> getContextSize() async => 8192;
  @override
  Future<Uint8List> saveConversation(String id) async =>
      Uint8List.fromList([1]);
  @override
  Future<void> restoreConversation(String id, Uint8List snapshot) async {}
  @override
  Future<void> compactHistory(String id) async {}
  EdgeGenerationOptions? receivedOptions;
  final List<String> generateContentSessionIds = [];
  final List<String> resetConversationSessionIds = [];
  final List<List<EdgeTool>> generateContentTools = [];

  @override
  Future<EdgeAvailability> checkAvailability(EdgeFeature feature) =>
      Future.value(EdgeAvailability.available);

  @override
  Stream<EdgeDownloadProgress> downloadModel(EdgeFeature feature) =>
      Stream.value(EdgeDownloadProgress(status: EdgeDownloadStatus.completed));

  @override
  Stream<String> generateContent(
    String sessionId,
    String prompt, {
    EdgeGenerationOptions? options,
    bool useMemory = false,
    Uint8List? image,
    List<EdgeTool> tools = const [],
  }) {
    receivedOptions = options;
    generateContentSessionIds.add(sessionId);
    generateContentTools.add(tools);
    return Stream.value('a generated response');
  }

  @override
  Future<void> resetConversation(String sessionId) {
    resetConversationSessionIds.add(sessionId);
    return Future.value();
  }

  @override
  Future<String> summarize(String text) => Future.value('a summary');

  @override
  Future<void> stopGeneration(String sessionId) => Future.value();

  @override
  Future<String> proofread(String text) => Future.value('a corrected text');

  @override
  Future<String> rewrite(String text, {required EdgeRewriteStyle style}) =>
      Future.value('a rewritten text');

  @override
  Future<String> describeImage(Uint8List imageBytes) =>
      Future.value('an image description');
}

void main() {
  final EdgePlatform initialPlatform = EdgePlatform.instance;

  test('$MethodChannelEdge is the default instance', () {
    expect(initialPlatform, isInstanceOf<MethodChannelEdge>());
  });

  late MockEdgePlatform fakePlatform;

  setUp(() {
    fakePlatform = MockEdgePlatform();
    EdgePlatform.instance = fakePlatform;
  });

  test(
    'system instructions are bound to the prompt without modifying caller options',
    () async {
      final prompt = EdgePrompt(
        useMemory: true,
        systemInstructions: 'Be brief.',
      );
      final options = EdgeGenerationOptions(
        temperature: 0.3,
        maxOutputTokens: 123,
      );
      await prompt.generateContent('Hi', options: options).drain<void>();
      expect(fakePlatform.receivedOptions!.systemInstructions, 'Be brief.');
      expect(fakePlatform.receivedOptions!.temperature, 0.3);
      expect(fakePlatform.receivedOptions!.maxOutputTokens, 123);
      expect(options.systemInstructions, isNull);
      expect(await prompt.getContextSize(), 8192);
      final snapshot = await prompt.saveConversation();
      await prompt.restoreConversation(snapshot);
      await prompt.compactHistory();
      await expectLater(
        prompt.restoreConversation(Uint8List(0)),
        throwsArgumentError,
      );
      await expectLater(EdgePrompt().saveConversation(), throwsStateError);
    },
  );

  test('similarity validates lengths and zero vectors', () {
    expect(EdgeEmbedder.similarity([1, 0], [0, 1]), 0);
    expect(EdgeEmbedder.similarity([1, 0], [-2, 0]), -1);
    expect(() => EdgeEmbedder.similarity([1], [1, 2]), throwsArgumentError);
    expect(() => EdgeEmbedder.similarity([0], [1]), throwsArgumentError);
  });

  test('checkAvailability', () async {
    expect(await EdgePrompt().checkAvailability(), EdgeAvailability.available);
  });

  test('downloadModel', () async {
    await expectLater(
      EdgePrompt().downloadModel(),
      emits(EdgeDownloadProgress(status: EdgeDownloadStatus.completed)),
    );
  });

  test('generateContent', () async {
    await expectLater(
      EdgePrompt().generateContent('a prompt'),
      emits('a generated response'),
    );
  });

  test('each EdgePrompt instance has its own session', () async {
    final first = EdgePrompt(useMemory: true);
    final second = EdgePrompt(useMemory: true);

    await first.generateContent('a prompt').drain<void>();
    await second.generateContent('a prompt').drain<void>();
    await first.resetConversation();

    expect(fakePlatform.generateContentSessionIds, hasLength(2));
    expect(
      fakePlatform.generateContentSessionIds.toSet(),
      hasLength(2),
      reason: 'instances must not share a session id',
    );
    expect(fakePlatform.resetConversationSessionIds, [
      fakePlatform.generateContentSessionIds.first,
    ]);
  });

  test('generateContent passes the instance tools to the platform', () async {
    final tool = EdgeTool(
      name: 'get_weather',
      description: 'Gets the weather.',
      parameters: [EdgeToolParameter(name: 'city', description: 'The city.')],
      onCall: (_) async => 'sunny',
    );

    await EdgePrompt(tools: [tool]).generateContent('a prompt').drain<void>();

    expect(fakePlatform.generateContentTools.single.single.name, 'get_weather');
  });

  test('EdgeTool builds a full JSON Schema for its arguments', () {
    final tool = EdgeTool(
      name: 'create_reminders',
      description: 'Creates reminders.',
      parameters: [
        EdgeToolParameter(
          name: 'reminders',
          description: 'The reminders to create.',
          schema: EdgeToolSchema.array(
            minItems: 1,
            items: EdgeToolSchema.object(
              properties: {
                'title': EdgeToolSchema.string(
                  description: 'The reminder title.',
                ),
                'priority': EdgeToolSchema.string(
                  enumValues: ['low', 'medium', 'high'],
                ),
                'minutesFromNow': EdgeToolSchema.integer(minimum: 1),
              },
              optionalProperties: ['priority'],
            ),
          ),
        ),
        EdgeToolParameter(
          name: 'note',
          description: 'An optional note.',
          isRequired: false,
        ),
      ],
      onCall: (_) async => 'done',
    );

    expect(tool.argumentsJsonSchema(), {
      'type': 'object',
      'properties': {
        'reminders': {
          'type': 'array',
          'minItems': 1,
          'items': {
            'type': 'object',
            'properties': {
              'title': {'type': 'string', 'description': 'The reminder title.'},
              'priority': {
                'type': 'string',
                'enum': ['low', 'medium', 'high'],
              },
              'minutesFromNow': {'type': 'integer', 'minimum': 1},
            },
            'required': ['title', 'minutesFromNow'],
          },
          'description': 'The reminders to create.',
        },
        'note': {'type': 'string', 'description': 'An optional note.'},
      },
      'required': ['reminders'],
    });
  });

  test('summarize', () async {
    expect(await EdgeSummarizer().summarize('a text'), 'a summary');
  });

  test('proofread', () async {
    expect(await EdgeProofreader().proofread('a text'), 'a corrected text');
  });

  test('rewrite', () async {
    expect(
      await EdgeRewriter().rewrite(
        'a text',
        style: EdgeRewriteStyle.professional,
      ),
      'a rewritten text',
    );
  });

  test('describeImage', () async {
    expect(
      await EdgeImageDescriber().describeImage(Uint8List.fromList([1])),
      'an image description',
    );
  });
}
