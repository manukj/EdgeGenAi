import 'package:edge_gen_ai/edge_gen_ai.dart';
import 'package:flutter/foundation.dart';

@EdgeFunction(description: 'Get simulated weather for a city.')
Future<String> getWeather(String city) async {
  if (city.trim().isEmpty) throw ArgumentError('City is required.');
  if (kDebugMode) debugPrint('[EdgeTool] getWeather');
  return 'Demo weather in ${city.trim()}: sunny, 21°C';
}

@EdgeFunction(description: 'Return the local calendar date in ISO format.')
String getLocalDate() {
  if (kDebugMode) debugPrint('[EdgeTool] getLocalDate');
  return DateTime.now().toIso8601String().split('T').first;
}
