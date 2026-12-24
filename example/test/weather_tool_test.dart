import 'package:edge_ai_example/weather_tool.edge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final weather = edgeTools.singleWhere((t) => t.name == 'getWeather');
  final date = edgeTools.singleWhere((t) => t.name == 'getLocalDate');

  test('generated registry routes both functions', () async {
    expect(
      await weather.onCall({'city': 'London'}),
      'Demo weather in London: sunny, 21°C',
    );
    expect(await date.onCall({}), matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
  });

  test('bad arguments and fixture exceptions fail', () async {
    for (final args in <Map<String, Object?>>[
      {},
      {'city': 42},
      {'city': '  '},
      {'city': 'A', 'extra': 1},
    ]) {
      await expectLater(weather.onCall(args), throwsArgumentError);
    }
    await expectLater(date.onCall({'city': 'London'}), throwsArgumentError);
  });
}
