import 'dart:convert';

import 'package:edge_gen_ai/edge_gen_ai.dart';
// shortcut: example-only prototype until the generator owns this binding.
// ignore: implementation_imports
import 'package:edge_gen_ai/src/messages.g.dart' show EdgeGenAIToolExecutorApi;

Future<String> getWeather(String city) async =>
    'Demo weather in $city: sunny, 21°C';

EdgeGenAITool weatherTool({
  Future<String> Function(String) lookup = getWeather,
}) => EdgeGenAITool(
  name: 'getWeather',
  description: 'Get simulated weather for a city.',
  parameters: [EdgeGenAIToolParameter(name: 'city', description: 'City name')],
  onCall: (args) async {
    final city = args['city'];
    if (args.length != 1 || city is! String || city.trim().isEmpty) {
      throw ArgumentError('Expected one non-empty city name.');
    }
    return lookup(city.trim());
  },
);

class WeatherExecutor implements EdgeGenAIToolExecutorApi {
  WeatherExecutor(this.tool);
  final EdgeGenAITool tool;

  static void register(WeatherExecutor? executor) {
    EdgeGenAIToolExecutorApi.setUp(
      executor,
      messageChannelSuffix: 'demoWeather',
    );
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
