import 'dart:convert';

import 'package:edge_gen_ai/edge_gen_ai.dart';
// shortcut: example-only prototype until the generator owns this binding.
// ignore: implementation_imports
import 'package:edge_gen_ai/src/messages.g.dart' show EdgeToolExecutorApi;

Future<String> getWeather(String city) async =>
    'Demo weather in $city: sunny, 21°C';

EdgeTool weatherTool({Future<String> Function(String) lookup = getWeather}) =>
    EdgeTool(
      name: 'getWeather',
      description: 'Get simulated weather for a city.',
      parameters: [EdgeToolParameter(name: 'city', description: 'City name')],
      onCall: (args) async {
        final city = args['city'];
        if (args.length != 1 || city is! String || city.trim().isEmpty) {
          throw ArgumentError('Expected one non-empty city name.');
        }
        return lookup(city.trim());
      },
    );

class WeatherExecutor implements EdgeToolExecutorApi {
  WeatherExecutor(this.tool);
  final EdgeTool tool;

  static void register(WeatherExecutor? executor) {
    EdgeToolExecutorApi.setUp(executor, messageChannelSuffix: 'demoWeather');
  }

  @override
  Future<String> callTool(
    String sessionId,
    String toolName,
    String argumentsJson,
  ) async {
    if (sessionId != 'demoWeather' || toolName != tool.name) {
      throw UnsupportedError('Unknown demo tool');
    }
    final args = jsonDecode(argumentsJson);
    if (args is! Map<String, Object?>) {
      throw const FormatException('Expected an object');
    }
    return tool.onCall(args);
  }
}
