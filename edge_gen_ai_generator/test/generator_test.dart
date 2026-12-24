import 'package:edge_gen_ai_generator/edge_gen_ai_generator.dart';
import 'package:test/test.dart';

void main() {
  const tag = '@EdgeFunction(description: "Test")';
  const function =
      '$tag Future<String> lookup(String city, int count, double size, bool valid) async => city;';
  const two = '$function $tag String date() => "Monday";';
  test('two typed, private bindings are deterministic', () {
    final result = generateBindings(two, 'tools.dart', 'com.example.app');
    expect(result, generateBindings(two, 'tools.dart', 'com.example.app'));
    expect(result.dart, contains('source.lookup('));
    expect(result.dart, contains('source.date()'));
    expect(result.kotlin, contains('ACCESS_LEVEL_SELF'));
    expect(result.kotlin, contains('EdgeAppFunctionBridge.call("lookup"'));
    expect(result.kotlin, contains('EdgeAppFunctionBridge.call("date"'));
    expect(result.kotlin, contains('Long'));
  });
  for (final input in [
    '$function $function',
    '$tag int number() => 1;',
    '$tag String get x => "";',
    '$tag String x({required String y}) => y;',
    '$tag String x(List<int> y) => "";',
    '$tag String _hidden() => "";',
    'class C { $tag String x() => ""; }',
  ]) {
    test('rejects $input', () {
      expect(
        () => generateBindings(input, 'tools.dart', 'com.example.app'),
        throwsFormatException,
      );
    });
  }
}
