import 'dart:typed_data';

import 'package:edge_ai_example/function_calling_page.dart';
import 'package:edge_ai_example/main.dart';
import 'package:edge_ai_example/device_features.dart';
import 'package:edge_gen_ai/edge_gen_ai.dart';
import 'package:edge_gen_ai/edge_gen_ai_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Features extends EdgePlatform {
  bool failVoice = false;
  @override
  Stream<EdgeDownloadProgress> downloadModel(EdgeFeature feature) async* {
    throw Exception('END_REASON_DOWNLOAD_ERROR Stacktrace: native details');
  }

  final hidden = <EdgeFeature>{};
  final toolCalls = <String>[];

  @override
  Future<void> resetConversation(String sessionId) async {}

  @override
  Stream<String> generateContent(
    String sessionId,
    String prompt, {
    EdgeGenerationOptions? options,
    bool useMemory = false,
    Uint8List? image,
    List<EdgeTool> tools = const [],
  }) async* {
    expect(useMemory, isTrue);
    if (tools.isEmpty) {
      yield 'Plain chat';
      return;
    }
    final tool = tools.singleWhere((t) => t.name == 'getWeather');
    toolCalls.add(tool.name);
    yield await tool.onCall({'city': 'London'});
  }

  @override
  Future<EdgeAvailability> checkAvailability(EdgeFeature feature) async =>
      failVoice && feature == EdgeFeature.textToSpeech
      ? EdgeAvailability.downloadable
      : hidden.contains(feature)
      ? EdgeAvailability.unavailable
      : EdgeAvailability.available;

  @override
  Future<int> getContextSize() async => 8192;
}

void main() {
  final original = EdgePlatform.instance;
  late _Features platform;
  setUp(() {
    platform = _Features();
    EdgePlatform.instance = platform;
  });
  tearDown(() => EdgePlatform.instance = original);

  testWidgets(
    'voice download failure offers retry without native stack trace',
    (tester) async {
      platform.failVoice = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ModelSetup(
              feature: EdgeFeature.textToSpeech,
              status: EdgeAvailability.downloadable,
              onRefresh: () async {},
            ),
          ),
        ),
      );
      await tester.tap(find.text('Download model'));
      await tester.pumpAndSettle();
      expect(find.textContaining('English (US)'), findsOneWidget);
      expect(find.textContaining('Stacktrace'), findsNothing);
      expect(find.text('Retry download'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Apple only shows common features and hides unavailable image controls',
    (tester) async {
      platform.hidden.add(EdgeFeature.imageDescription);
      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();
      expect(find.text('Prompt'), findsOneWidget);
      expect(find.text('Agent'), findsOneWidget);
      expect(find.text('8192 tokens'), findsOneWidget);
      expect(find.text('Memory'), findsNothing);
      for (final label in [
        'Thinking',
        'Describe image',
        'Read aloud',
        'Embeddings',
        'Decisions',
        'Translate speech',
        'Transcribe',
      ]) {
        expect(find.text(label), findsNothing);
      }
      expect(find.byTooltip('Attach image'), findsNothing);
    },
    variant: TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.macOS}),
  );

  testWidgets('Android hides individual unavailable features and refreshes', (
    tester,
  ) async {
    platform.hidden.addAll([EdgeFeature.embeddings, EdgeFeature.thinkingMode]);
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    expect(find.text('Embeddings'), findsNothing);
    expect(find.text('Thinking'), findsNothing);
    expect(find.text('Decisions'), findsOneWidget);
    platform.hidden.clear();
    await tester.tap(find.byTooltip('Recheck features'));
    await tester.pumpAndSettle();
    expect(find.text('Embeddings'), findsOneWidget);
    expect(find.text('Thinking'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    'Pixel with Prompt but no native tools still shows managed Agent',
    (tester) async {
      platform.hidden.addAll([
        EdgeFeature.nativeFunctionCalling,
        EdgeFeature.appFunctions,
      ]);
      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Agent'));
      await tester.pumpAndSettle();
      expect(find.text('Backend: androidManaged'), findsOneWidget);
      expect(find.text('List AppFunctions'), findsNothing);
      expect(find.text('Run agent'), findsOneWidget);
      await tester.tap(find.text('Run agent'));
      await tester.pumpAndSettle();
      expect(platform.toolCalls, ['getWeather']);
      expect(find.textContaining('21°C'), findsOneWidget);
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      expect(find.textContaining('21°C'), findsNothing);
      await tester.tap(find.text('Weather and date tools'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).hitTestable().first,
        'Hello',
      );
      await tester.tap(find.text('Run agent'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Plain chat'), findsOneWidget);
      expect(platform.toolCalls, ['getWeather']);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('renders the feature tabs', (WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();

    expect(find.text('Prompt'), findsOneWidget);
    expect(find.text('Function calling'), findsOneWidget);
    expect(find.text('Summarize'), findsOneWidget);
    expect(find.text('Proofread'), findsOneWidget);
    expect(find.text('Rewrite'), findsOneWidget);
    expect(find.text('Describe image'), findsOneWidget);
    expect(find.text('Example'), findsOneWidget);
  });

  testWidgets('function hint pre-fills its prompt', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FunctionCallingPage(
            onThemeChanged: ({required mode, required color}) {},
          ),
        ),
      ),
    );

    await tester.tap(find.text('set_theme'));

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Use dark mode with a red accent.',
    );
  });
}
