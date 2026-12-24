import 'dart:convert';

import '../edge_gen_ai_tool.dart';
import 'messages.g.dart';

/// Receives tool calls from the platform side and runs the matching Dart
/// tool implementation.
class SessionToolExecutor extends EdgeToolExecutorApi {
  SessionToolExecutor(this._toolsBySession);

  final Map<String, Map<String, EdgeTool>> _toolsBySession;

  @override
  Future<String> callTool(
    String sessionId,
    String toolName,
    String argumentsJson,
  ) async {
    final tool = _toolsBySession[sessionId]?[toolName];
    if (tool == null) {
      throw ArgumentError(
        'No tool named "$toolName" is registered for session "$sessionId".',
      );
    }
    return tool.onCall(_decodeArguments(argumentsJson));
  }

  static Map<String, Object?> _decodeArguments(String argumentsJson) {
    final decoded = jsonDecode(argumentsJson);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Tool arguments must be an object.');
    }
    return decoded;
  }
}
