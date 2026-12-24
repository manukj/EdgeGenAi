import 'dart:io';
import 'package:edge_gen_ai_generator/edge_gen_ai_generator.dart';
import 'package:path/path.dart' as p;

void main(List<String> args) {
  if (args.length != 2) {
    stderr.writeln(
      'Usage: edge_gen_ai_generator lib/tools.dart com.example.app',
    );
    exitCode = 64;
    return;
  }
  final input = File(args.first);
  final package = args.last;
  final result = generateBindings(
    input.readAsStringSync(),
    p.basename(input.path),
    package,
  );
  final dart = File(p.setExtension(input.path, '.edge.dart'));
  final kotlin = File(
    p.join(
      'android/app/src/main/kotlin',
      package.replaceAll('.', '/'),
      'EdgeTools.kt',
    ),
  );
  for (final file in [dart, kotlin]) {
    if (file.existsSync() && !file.readAsStringSync().startsWith(header)) {
      throw StateError('Refusing to replace ${file.path}');
    }
  }
  kotlin.parent.createSync(recursive: true);
  kotlin.writeAsStringSync(result.kotlin);
  dart.writeAsStringSync(result.dart);
  final formatted = Process.runSync(Platform.resolvedExecutable, [
    'format',
    dart.path,
  ]);
  if (formatted.exitCode != 0) throw StateError(formatted.stderr.toString());
}
