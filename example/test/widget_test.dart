import 'package:edge_ai_example/function_calling_page.dart';
import 'package:edge_ai_example/main.dart';
import 'package:edge_gen_ai/edge_gen_ai.dart';
import 'package:edge_gen_ai/edge_gen_ai_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Features extends EdgeGenAIPlatform {
  final hidden = <EdgeGenAIFeature>{};

  @override
  Future<EdgeGenAIAvailability> checkAvailability(
    EdgeGenAIFeature feature,
  ) async => hidden.contains(feature)
      ? EdgeGenAIAvailability.unavailable
      : EdgeGenAIAvailability.available;

  @override
  Future<int> getContextSize() async => 8192;
}

void main() {
  final original = EdgeGenAIPlatform.instance;
  late _Features platform;
  setUp(() {
    platform = _Features();
    EdgeGenAIPlatform.instance = platform;
  });
  tearDown(() => EdgeGenAIPlatform.instance = original);

  testWidgets(
    'Apple only shows common features and hides unavailable image controls',
    (tester) async {
      platform.hidden.add(EdgeGenAIFeature.imageDescription);
      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();
      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('8192 tokens'), findsOneWidget);
      expect(find.byTooltip('Manage conversation'), findsOneWidget);
      for (final label in [
        'Thinking',
        'Describe image',
        'Agent',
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
    platform.hidden.addAll([
      EdgeGenAIFeature.embeddings,
      EdgeGenAIFeature.thinkingMode,
    ]);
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

  testWidgets('renders the feature tabs', (WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();

    expect(find.text('Chat'), findsOneWidget);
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
