import 'dart:async';

import 'package:edge_ai_example/weather_tool.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<List<Object?>> invoke(
    String args, {
    String name = 'getWeather',
  }) async {
    const codec = StandardMessageCodec();
    final response = Completer<ByteData?>();
    await messenger.handlePlatformMessage(
      'dev.flutter.pigeon.edge_gen_ai.EdgeGenAIToolExecutorApi.callTool.demoWeather',
      codec.encodeMessage(['demoWeather', name, args]),
      response.complete,
    );
    return codec.decodeMessage(await response.future) as List<Object?>;
  }

  tearDown(() => WeatherExecutor.register(null));

  test(
    'AppFunction and Swift tool share one Dart lookup per request',
    () async {
      final calls = <String>[];
      final tool = weatherTool(
        lookup: (city) async {
          calls.add(city);
          return getWeather(city);
        },
      );
      WeatherExecutor.register(WeatherExecutor(tool));
      expect(await invoke('{"city":"London"}'), [
        'Demo weather in London: sunny, 21°C',
      ]);
      expect(calls, ['London']);
      expect(
        await tool.onCall({'city': 'Paris'}),
        'Demo weather in Paris: sunny, 21°C',
      );
      expect(calls, ['London', 'Paris']);
    },
  );

  test(
    'rejects malformed calls and propagates a Dart failure without retry',
    () async {
      var calls = 0;
      WeatherExecutor.register(
        WeatherExecutor(
          weatherTool(
            lookup: (_) async {
              calls++;
              throw StateError('fixture failure');
            },
          ),
        ),
      );
      for (final args in [
        '{}',
        '[]',
        'bad',
        '{"city":42}',
        '{"city":" "}',
        '{"city":"A","extra":1}',
      ]) {
        expect((await invoke(args)).first, 'error');
      }
      expect((await invoke('{"city":"Dublin"}', name: 'other')).first, 'error');
      expect(calls, 0);
      expect(
        (await invoke('{"city":"Dublin"}'))[1],
        contains('fixture failure'),
      );
      expect(calls, 1);
    },
  );
}
